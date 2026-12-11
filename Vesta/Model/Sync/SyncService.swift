import Combine
import Foundation
import OSLog
import SwiftData

/// Service responsible for synchronizing entities marked as dirty to the backend.
///
/// All mutation of SwiftData happens on the MainActor. The public surface is
/// deliberately small:
/// - `startSync()`/`stopSync()` manage the lifecycle (initial pull, real-time
///   subscription, periodic push).
/// - `pushLocalChanges()` uploads dirty entities and clears their dirty flag
///   (unless they were edited again mid-flight — see `markAsSynced(ifNotDirtiedSince:)`).
/// - `pullChanges()` fetches remote changes and applies them via the entity
///   processor coordinator.
@MainActor
class SyncService: ObservableObject {
    private let modelContext: ModelContext
    private let auth: UserAuthService
    private let apiClient: SyncAPIClient
    private let entityProcessors: EntityProcessorCoordinator
    private let entitySharingService: EntitySharingService?

    private var syncTask: Task<Void, Never>?
    private var realTimeSubscription: AnyCancellable?
    private var activeSyncUserId: String?
    /// The push currently in flight, so a concurrent caller can wait for it instead of
    /// having its push discarded.
    private var currentPushTask: Task<SyncPushOutcome, Never>?

    private let logger = Logger(subsystem: "com.app.Vesta", category: "Synchronization")
    private let pushInterval: Duration = .seconds(60)  // push local changes every minute
    private let initialPullDelay: Duration = .seconds(2)  // let the app finish loading first

    init(
        apiClient: SyncAPIClient = FirebaseAPIClient(),
        auth: UserAuthService,
        entityProcessors: EntityProcessorCoordinator,
        modelContext: ModelContext,
        entitySharingService: EntitySharingService? = nil
    ) {
        self.apiClient = apiClient
        self.auth = auth
        self.entityProcessors = entityProcessors
        self.modelContext = modelContext
        self.entitySharingService =
            entitySharingService
            ?? EntitySharingService(
                modelContext: modelContext,
                todoItemService: TodoItemService(modelContext: modelContext),
                mealService: MealService(modelContext: modelContext),
                recipeService: RecipeService(modelContext: modelContext),
                shoppingItemService: ShoppingListItemService(modelContext: modelContext)
            )
    }

    /// Start sync operations: initial pull + real-time subscription + periodic push.
    /// If sync is already active for the current user, this is a no-op to avoid
    /// tearing down and recreating Firestore listeners on view re-appearances.
    func startSync() {
        let currentUserId = auth.currentUser?.uid
        if syncTask != nil, let currentUserId, activeSyncUserId == currentUserId {
            self.logger.debug("Sync service already running for user \(currentUserId); skipping restart")
            return
        }

        stopSync()
        activeSyncUserId = currentUserId

        self.logger.info("Starting sync service")

        syncTask = Task { [weak self] in
            try? await Task.sleep(for: initialPullDelay)
            guard let self, !Task.isCancelled else { return }

            // Step 1: initial pull from Firebase
            self.logger.info("Performing initial pull from Firebase")
            do {
                try await self.pullChanges()
                self.logger.info("Initial pull completed successfully")
            } catch {
                self.logger.error("Initial pull failed: \(error.localizedDescription)")
            }

            // Step 2: real-time subscription (even if the initial pull failed)
            guard !Task.isCancelled else { return }
            self.setupRealTimeSubscription()

            // Step 3: periodic push of local changes
            while !Task.isCancelled {
                try? await Task.sleep(for: pushInterval)
                guard !Task.isCancelled else { break }
                self.logger.info("Performing scheduled push of local changes")
                do {
                    try await self.pushLocalChanges()
                    self.logger.info("Scheduled push completed successfully")
                } catch {
                    self.logger.error("Scheduled push failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Stop all sync operations.
    func stopSync() {
        self.logger.info("Stopping sync service")

        syncTask?.cancel()
        syncTask = nil
        activeSyncUserId = nil

        realTimeSubscription?.cancel()
        realTimeSubscription = nil
    }

    /// Push all dirty entities to the backend in one pass (the API client
    /// handles Firestore's per-batch operation limits internally).
    ///
    /// Returns what happened instead of throwing, because the call sites use `try?`: a
    /// thrown-and-swallowed error and a deliberate no-op look identical to the caller, so
    /// a dropped push could never be noticed. A push requested while another is in flight
    /// waits for that one and then runs itself rather than returning early.
    @discardableResult
    func pushLocalChanges() async -> SyncPushOutcome {
        // If a push is already running, wait for it to finish and then push whatever is
        // still dirty. Returning early would discard this request, which is how the
        // background flush used to be lost whenever the timer push happened to overlap it.
        if let inFlight = currentPushTask {
            await inFlight.value
        }

        let task = Task { @MainActor [weak self] in
            await self?.performPush() ?? .failed
        }
        currentPushTask = task
        let outcome = await task.value
        if currentPushTask == task {
            currentPushTask = nil
        }
        return outcome
    }

    private func performPush() async -> SyncPushOutcome {
        // Reconcile sharing flags on all user-owned entities before collecting dirty
        // items so newly created or re-categorized entities always reflect the user's
        // current sharing preferences.
        if let currentUser = auth.currentUser {
            entitySharingService?.updateEntitySharingStatus(for: currentUser)
        }

        let dirtyEntities = fetchAllDirty()

        guard !dirtyEntities.isEmpty else { return .nothingToPush }

        self.logger.info("Pushing \(dirtyEntities.count) dirty entities to Firebase")

        // Pair each entity with the revision we are actually about to send, so the
        // acknowledgement below clears exactly that revision. An edit made while the
        // push is in flight produces a higher revision and stays pending.
        let pushedRevisions = dirtyEntities.map { ($0, $0.localRevision) }

        let allCategoriesDTO = TodoItemCategoryService(modelContext: modelContext)
            .fetchAllCategories()
            .map { $0.toDTO() }
        let currentUserUid = auth.currentUser?.uid

        let dtos: [[String: Any]] = dirtyEntities.map { entity in
            var dto = entity.toDTO()
            if (dto["entityType"] as? String) == "User",
                let uid = dto["uid"] as? String,
                uid == currentUserUid
            {
                dto["categories"] = allCategoriesDTO
            }
            return dto
        }

        do {
            try await apiClient.syncEntities(dtos: dtos)
        } catch {
            // The entities stay dirty, so the next cycle retries them.
            self.logger.error("Push failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }

        for (entity, pushedRevision) in pushedRevisions {
            entity.markAsSynced(acknowledging: pushedRevision)
        }

        do {
            try modelContext.save()
        } catch {
            self.logger.error("Failed to save after push: \(error.localizedDescription)")
            return .failed
        }

        return .pushed(count: dirtyEntities.count)
    }

    /// Pull remote changes and apply them to the local database.
    func pullChanges() async throws {
        guard let currentUser = auth.currentUser else {
            self.logger.error("Cannot pull changes: user not authenticated")
            throw SyncServiceError.notAuthenticated
        }

        self.logger.info("Pulling changes from Firebase")
        let entityData = try await apiClient.fetchUpdatedEntities(userId: currentUser.uid)
        try await processReceivedEntities(entityData)
    }

    // MARK: - Private methods

    /// Collects the dirty entities of every synced type.
///
/// One list for the whole push path. It was previously spelled out inline at the call
/// site, which is why the fan-out had to be written as an unreadable chain of `+`.
private func fetchAllDirty() -> [any SyncableEntity] {
    var result: [any SyncableEntity] = []

    func collect<T: PersistentModel & SyncableEntity>(_ type: T.Type) {
        let fetched: [T] = (try? fetchDirty(type)) ?? []
        result += fetched
    }

    collect(User.self)
    collect(TodoItem.self)
    collect(Recipe.self)
    collect(Meal.self)
    collect(ShoppingListItem.self)
    return result
}

/// The synced entity types, in the order they are pushed.
///
/// Erased because Swift has no way to spell "a metatype whose instance conforms to both
/// protocols" in a collection; each element is passed straight to `fetchDirty`, which
/// re-establishes the constraints.
private static let syncedEntityTypes: [any PersistentModel.Type] = [
    User.self, TodoItem.self, Recipe.self, Meal.self, ShoppingListItem.self,
]

private func fetchDirty<T: PersistentModel & SyncableEntity>(_ type: T.Type) throws -> [T] {
        // Fetch without predicate to avoid #Predicate macro issues with generic types in Release builds
        let allEntities = try modelContext.fetch(FetchDescriptor<T>())
        return allEntities.filter { $0.dirty }
    }

    private func processReceivedEntities(_ entityData: [String: [[String: Any]]]) async throws {
        let entityCount = entityData.values.reduce(0) { $0 + $1.count }
        guard entityCount > 0 else {
            self.logger.info("No new updates from Firebase")
            return
        }

        self.logger.info("Processing \(entityCount) entities received from Firebase")
        try await entityProcessors.processEntities(entityData)
        try modelContext.save()
    }

    private func setupRealTimeSubscription() {
        guard let currentUser = auth.currentUser else {
            self.logger.error("Cannot subscribe to updates: user not authenticated")
            return
        }

        // The Firebase API client logs this at info level when the listener is attached,
        // so we deliberately do not log it here again to avoid duplicate log lines.
        realTimeSubscription = apiClient.subscribeToEntityUpdates(
            for: currentUser.uid,
            onUpdate: { [weak self] entityData in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        try await self.processReceivedEntities(entityData)
                        self.logger.debug("Real-time update processed successfully")
                    } catch {
                        self.logger.error(
                            "Error processing real-time update: \(error.localizedDescription)")
                    }
                }
            },
            onRemoval: { [weak self] removals in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    self?.applyRemovals(removals)
                }
            }
        )
    }

    /// Applies documents that left a snapshot's result set.
    ///
    /// A friend unsharing or deleting an entity reaches us as a removal, and keeping the
    /// local copy is what left ghost entities on devices with no error anywhere. Our own
    /// removals are left to the 30-day trash lifecycle.
    ///
    /// Internal rather than private so the removal path can be tested directly: driving it
    /// through `startSync` would depend on the initial-pull delay *and* on a real
    /// FirebaseAuth session, neither of which this test needs to assert the behaviour.
    func applyRemovals(_ removals: [SyncRemoval]) {
        guard let currentUser = auth.currentUser else { return }

        let resolver = SyncRemovalResolver(modelContext: modelContext)
        var deleted = 0
        for removal in removals {
            if resolver.resolve(removal, currentUser: currentUser) == .deleteLocalCopy {
                deleted += 1
            }
        }

        guard deleted > 0 else { return }
        do {
            try resolver.commit()
            self.logger.debug("Removed \(deleted) locally deleted or unshared entities")
        } catch {
            self.logger.error("Failed to apply removals: \(error.localizedDescription)")
        }
    }
}

enum SyncServiceError: Error {
    case notAuthenticated
}

/// What a push actually did.
///
/// Reported rather than thrown because every caller uses `try?`: a swallowed error and a
/// deliberate no-op are indistinguishable at the call site, so a dropped push was invisible.
enum SyncPushOutcome: Equatable {
    /// Nothing was dirty.
    case nothingToPush
    /// These entities were pushed and acknowledged.
    case pushed(count: Int)
    /// The push failed; the entities remain dirty for the next cycle.
    case failed
}
