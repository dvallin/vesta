import Foundation
import SwiftData
import os

/// Represents a soft-deleted item in the trash bin
struct SoftDeletedItem: Identifiable {
    var id: String { uid }
    let uid: String
    let entityType: String
    let displayName: String
    let deletedAt: Date
    let daysUntilCleanup: Int
    let isEligibleForCleanup: Bool

    init<T: SyncableEntity>(entity: T, cleanupThreshold: TimeInterval) {
        self.uid = entity.uid
        self.entityType = String(describing: type(of: entity))
        self.deletedAt = entity.deletedAt ?? Date()

        let daysSinceDeleted = Int(-self.deletedAt.timeIntervalSinceNow / (24 * 60 * 60))
        let thresholdDays = Int(cleanupThreshold / (24 * 60 * 60))
        self.daysUntilCleanup = max(0, thresholdDays - daysSinceDeleted)
        self.isEligibleForCleanup = daysSinceDeleted >= thresholdDays

        // Set display name based on entity type
        switch entity {
        case let meal as Meal:
            let recipeName = meal.recipe?.title ?? meal.cachedRecipeTitle ?? "Meal"
            self.displayName = "\(recipeName) (\(meal.mealType.displayName))"
        case let recipe as Recipe:
            self.displayName = recipe.title
        case let todoItem as TodoItem:
            self.displayName = todoItem.title
        case let shoppingItem as ShoppingListItem:
            self.displayName = shoppingItem.name
        case let user as User:
            self.displayName = user.displayName ?? user.email ?? "Unknown User"
        default:
            self.displayName = "Unknown Item"
        }
    }
}

/// Service responsible for cleaning up soft-deleted entities that are older than a specified threshold.
/// Performs hard deletion of entities that have been soft-deleted for an extended period.
@MainActor
class CleanupService: ObservableObject {
    private let modelContext: ModelContext
    private let userAuth: UserAuthService
    private let syncService: SyncService
    private let logger = Logger(subsystem: "com.app.Vesta", category: "Cleanup")

    /// Default threshold for cleaning up deleted entities (30 days)
    /// Note: This matches the TTL set in Firestore via expireAt field
    let defaultCleanupThreshold: TimeInterval = 30 * 24 * 60 * 60  // 30 days in seconds

    /// Threshold for auto-soft-deleting completed todo items (90 days)
    private let completedTodoThreshold: TimeInterval = 90 * 24 * 60 * 60  // 90 days in seconds

    /// Timer for periodic cleanup
    private var cleanupTimer: Timer?

    /// Cleanup interval (24 hours by default)
    private let cleanupInterval: TimeInterval = 24 * 60 * 60  // 24 hours in seconds

    init(modelContext: ModelContext, userAuth: UserAuthService, syncService: SyncService) {
        self.modelContext = modelContext
        self.userAuth = userAuth
        self.syncService = syncService
    }

    // MARK: - Public Methods

    /// Start automatic periodic cleanup
    func startPeriodicCleanup() {
        logger.info("Starting periodic cleanup service")

        // Stop any existing timer
        stopPeriodicCleanup()

        // Schedule periodic cleanup
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: cleanupInterval, repeats: true) {
            [weak self] _ in
            Task {
                await self?.performCleanup()
            }
        }

        // Perform initial cleanup
        Task {
            await performCleanup()
        }
    }

    /// Stop automatic periodic cleanup
    func stopPeriodicCleanup() {
        logger.info("Stopping periodic cleanup service")
        cleanupTimer?.invalidate()
        cleanupTimer = nil
    }

    /// Perform a manual cleanup operation
    /// - Parameter customThreshold: Optional custom threshold for deletion. If nil, uses default threshold
    /// - Returns: The total number of entities that were hard deleted and soft deleted
    func performCleanup(customThreshold: TimeInterval? = nil) async -> Int {
        let threshold = customThreshold ?? defaultCleanupThreshold
        let cutoffDate = Date().addingTimeInterval(-threshold)

        logger.info("Starting cleanup of entities deleted before \(cutoffDate)")

        // Hard-delete entities soft-deleted longer than the threshold.
        // Firestore copies are removed automatically via TTL on expireAt.
        var totalDeleted = 0
        totalDeleted += cleanupEntities(of: Meal.self, deletedBefore: cutoffDate)
        totalDeleted += cleanupEntities(of: Recipe.self, deletedBefore: cutoffDate)
        totalDeleted += cleanupEntities(of: ShoppingListItem.self, deletedBefore: cutoffDate)
        totalDeleted += cleanupEntities(of: TodoItem.self, deletedBefore: cutoffDate)
        totalDeleted += cleanupEntities(of: User.self, deletedBefore: cutoffDate)

        // Auto-soft-delete completed todo items after 90 days
        let totalSoftDeleted = autoSoftDeleteCompletedTodos()

        if totalDeleted + totalSoftDeleted > 0 {
            do {
                try modelContext.save()
                logger.info(
                    "Cleanup completed. Hard deleted \(totalDeleted), soft deleted \(totalSoftDeleted) entities."
                )
            } catch {
                logger.error("Failed to save cleanup changes: \(error.localizedDescription)")
            }
        }

        // Only the soft-deleted entities need pushing; hard-deleted entities are
        // gone locally and expire remotely via Firestore TTL.
        if totalSoftDeleted > 0 {
            await syncService.pushLocalChanges()
        }

        return totalDeleted + totalSoftDeleted
    }

    /// Get all soft-deleted items (both eligible for cleanup and recently deleted)
    /// - Parameter customThreshold: Optional custom threshold for deletion. If nil, uses default threshold
    /// - Returns: Array of SoftDeletedItem objects
    func getAllSoftDeletedItems(customThreshold: TimeInterval? = nil) async -> [SoftDeletedItem] {
        let threshold = customThreshold ?? defaultCleanupThreshold
        var items: [SoftDeletedItem] = []

        items += getSoftDeletedItems(of: Meal.self, cleanupThreshold: threshold)
        items += getSoftDeletedItems(of: Recipe.self, cleanupThreshold: threshold)
        items += getSoftDeletedItems(of: TodoItem.self, cleanupThreshold: threshold)
        items += getSoftDeletedItems(of: ShoppingListItem.self, cleanupThreshold: threshold)
        items += getSoftDeletedItems(of: User.self, cleanupThreshold: threshold)

        // Sort by deletion date (newest first)
        return items.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// Convenience method to perform cleanup with a custom threshold in days
    /// - Parameter daysThreshold: Number of days after which deleted entities should be hard deleted
    /// - Returns: The total number of entities that were hard deleted
    func performCleanup(afterDays daysThreshold: Int) async -> Int {
        let threshold = TimeInterval(daysThreshold * 24 * 60 * 60)
        return await performCleanup(customThreshold: threshold)
    }

    /// Convenience method to get all soft-deleted items with a custom threshold in days
    /// - Parameter daysThreshold: Number of days after which deleted entities should be hard deleted
    /// - Returns: Array of SoftDeletedItem objects
    func getAllSoftDeletedItems(afterDays daysThreshold: Int) async -> [SoftDeletedItem] {
        let threshold = TimeInterval(daysThreshold * 24 * 60 * 60)
        return await getAllSoftDeletedItems(customThreshold: threshold)
    }

    /// Restore multiple items by their UIDs
    /// - Parameters:
    ///   - itemUIDs: Array of UIDs to restore
    ///   - currentUser: The user performing the restore operation
    /// - Returns: The number of items successfully restored
    func bulkRestore(itemUIDs: [String], currentUser: User) async -> Int {
        var restoredCount = 0

        for uid in itemUIDs {
            if restoreEntity(uid: uid, currentUser: currentUser) {
                restoredCount += 1
            }
        }

        if restoredCount > 0 {
            do {
                try modelContext.save()
                await syncService.pushLocalChanges()
                logger.info("Successfully restored \(restoredCount) items")
            } catch {
                logger.error("Failed to save restore changes: \(error.localizedDescription)")
            }
        }

        return restoredCount
    }

    /// Hard delete multiple items by their UIDs
    /// - Parameter itemUIDs: Array of UIDs to permanently delete
    /// - Returns: The number of items successfully deleted
    func bulkDelete(itemUIDs: [String]) async -> Int {
        var deletedCount = 0

        for uid in itemUIDs {
            if hardDeleteEntity(uid: uid) {
                deletedCount += 1
            }
        }

        if deletedCount > 0 {
            do {
                try modelContext.save()
                logger.info("Successfully hard deleted \(deletedCount) items")
            } catch {
                logger.error("Failed to save hard delete changes: \(error.localizedDescription)")
            }
        }

        return deletedCount
    }

    /// Restore a single item by its UID
    /// - Parameters:
    ///   - uid: The UID of the item to restore
    ///   - currentUser: The user performing the restore operation
    /// - Returns: True if the item was found and restored, false otherwise
    func restoreItem(uid: String, currentUser: User) async -> Bool {
        let result = restoreEntity(uid: uid, currentUser: currentUser)
        if result {
            do {
                try modelContext.save()
                await syncService.pushLocalChanges()
            } catch {
                logger.error("Failed to save restore changes: \(error.localizedDescription)")
                return false
            }
        }
        return result
    }

    /// Hard delete a single item by its UID
    /// - Parameter uid: The UID of the item to permanently delete
    /// - Returns: True if the item was found and deleted, false otherwise
    func hardDeleteItem(uid: String) async -> Bool {
        let result = hardDeleteEntity(uid: uid)
        if result {
            do {
                try modelContext.save()
            } catch {
                logger.error("Failed to save hard delete changes: \(error.localizedDescription)")
                return false
            }
        }
        return result
    }

    // MARK: - Private Methods

    /// Hard-delete entities of a specific type that were soft-deleted before the cutoff date.
    /// This only handles local SwiftData cleanup - Firestore cleanup is automatic via TTL.
    private func cleanupEntities<T: PersistentModel & SyncableEntity>(
        of type: T.Type,
        deletedBefore cutoffDate: Date
    ) -> Int {
        do {
            // Fetch all entities and filter in memory to avoid SwiftData predicate issues
            // with optional property comparisons in Release builds
            let descriptor = FetchDescriptor<T>()
            let allEntities = try modelContext.fetch(descriptor)
            
            let expired = allEntities.filter { entity in
                guard let deletedAt = entity.deletedAt else { return false }
                return deletedAt < cutoffDate
            }

            guard !expired.isEmpty else { return 0 }

            logger.debug(
                "Hard deleting \(expired.count) \(String(describing: type)) entities soft-deleted before \(cutoffDate)"
            )
            for entity in expired {
                modelContext.delete(entity)
            }
            return expired.count
        } catch {
            logger.error(
                "Error cleaning up \(String(describing: type)) entities: \(error.localizedDescription)"
            )
            return 0
        }
    }

    /// Auto-soft-delete completed todo items that have been completed for more than 90 days
    /// - Returns: The number of todo items that were soft deleted
    private func autoSoftDeleteCompletedTodos() -> Int {
        do {
            let cutoffDate = Date().addingTimeInterval(-completedTodoThreshold)

            // Get current user from auth service for performing the soft delete operation
            guard let currentUser = userAuth.currentUser else {
                logger.warning("No current user available for auto-soft-delete operation")
                return 0
            }

            // Fetch all todos and filter in memory to avoid SwiftData predicate issues
            // with optional property comparisons in Release builds
            let descriptor = FetchDescriptor<TodoItem>()
            let allTodos = try modelContext.fetch(descriptor)
            
            // Filter completed todos that are not already soft deleted
            let completedTodos = allTodos.filter { todo in
                todo.isCompleted && todo.deletedAt == nil
            }

            // Filter todos that have been completed for more than 90 days
            let todosToSoftDelete = completedTodos.filter { todo in
                let recentCompletionEvents = todo.events.filter { event in
                    event.eventType == .completed && event.completedAt >= cutoffDate
                }
                return recentCompletionEvents.isEmpty
            }

            guard !todosToSoftDelete.isEmpty else { return 0 }

            logger.debug("Found \(todosToSoftDelete.count) completed TodoItems to auto-soft-delete")
            for todo in todosToSoftDelete {
                todo.softDelete(currentUser: currentUser)
            }
            return todosToSoftDelete.count
        } catch {
            logger.error("Error auto-soft-deleting completed todos: \(error.localizedDescription)")
            return 0
        }
    }

    /// Get soft-deleted items of a specific type
    private func getSoftDeletedItems<T: PersistentModel & SyncableEntity>(
        of type: T.Type,
        cleanupThreshold: TimeInterval
    ) -> [SoftDeletedItem] {
        do {
            // Fetch all entities and filter in memory to avoid SwiftData predicate issues
            // with optional property comparisons in Release builds
            let descriptor = FetchDescriptor<T>()
            let allEntities = try modelContext.fetch(descriptor)
            
            let softDeleted = allEntities.filter { entity in
                entity.deletedAt != nil
            }

            return softDeleted.map { entity in
                SoftDeletedItem(entity: entity, cleanupThreshold: cleanupThreshold)
            }
        } catch {
            logger.error(
                "Error fetching soft-deleted \(String(describing: type)) items: \(error.localizedDescription)"
            )
            return []
        }
    }

    /// Restore a soft-deleted entity of any type by its UID. Does not save or sync.
    private func restoreEntity(uid: String, currentUser: User) -> Bool {
        if restoreEntity(of: Meal.self, uid: uid, currentUser: currentUser) { return true }
        if restoreEntity(of: Recipe.self, uid: uid, currentUser: currentUser) { return true }
        if restoreEntity(of: TodoItem.self, uid: uid, currentUser: currentUser) { return true }
        if restoreEntity(of: ShoppingListItem.self, uid: uid, currentUser: currentUser) {
            return true
        }
        if restoreEntity(of: User.self, uid: uid, currentUser: currentUser) { return true }

        logger.warning("Item with UID \(uid) not found for restore")
        return false
    }

    private func restoreEntity<T: PersistentModel & SyncableEntity>(
        of type: T.Type, uid: String, currentUser: User
    ) -> Bool {
        do {
            // Fetch all entities and filter in memory to avoid SwiftData predicate issues
            // with optional property comparisons in Release builds
            let descriptor = FetchDescriptor<T>()
            let allEntities = try modelContext.fetch(descriptor)
            
            if let entity = allEntities.first(where: { entity in
                entity.uid == uid && entity.deletedAt != nil
            }) {
                entity.restore(currentUser: currentUser)
                logger.debug("Restored \(String(describing: type)) with UID \(uid)")
                return true
            }

            return false
        } catch {
            logger.error(
                "Error restoring \(String(describing: type)) with UID \(uid): \(error.localizedDescription)"
            )
            return false
        }
    }

    /// Hard delete a soft-deleted entity of any type by its UID. Does not save.
    private func hardDeleteEntity(uid: String) -> Bool {
        if hardDeleteEntity(of: Meal.self, uid: uid) { return true }
        if hardDeleteEntity(of: Recipe.self, uid: uid) { return true }
        if hardDeleteEntity(of: TodoItem.self, uid: uid) { return true }
        if hardDeleteEntity(of: ShoppingListItem.self, uid: uid) { return true }
        if hardDeleteEntity(of: User.self, uid: uid) { return true }

        logger.warning("Item with UID \(uid) not found for hard delete")
        return false
    }

    private func hardDeleteEntity<T: PersistentModel & SyncableEntity>(
        of type: T.Type, uid: String
    ) -> Bool {
        do {
            // Fetch all entities and filter in memory to avoid SwiftData predicate issues
            // with optional property comparisons in Release builds
            let descriptor = FetchDescriptor<T>()
            let allEntities = try modelContext.fetch(descriptor)
            
            if let entity = allEntities.first(where: { entity in
                entity.uid == uid && entity.deletedAt != nil
            }) {
                modelContext.delete(entity)
                logger.debug("Hard deleted \(String(describing: type)) with UID \(uid)")
                return true
            }

            return false
        } catch {
            logger.error(
                "Error hard deleting \(String(describing: type)) with UID \(uid): \(error.localizedDescription)"
            )
            return false
        }
    }
}
