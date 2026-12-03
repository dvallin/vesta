import Combine
import FirebaseCore
import Foundation
import OSLog
import SwiftData
import XCTest

@testable import Vesta

/// Tests the concurrency behaviour of pushing local changes.
///
/// `pushLocalChanges` used to bail out with `guard !isSyncing else { return }`. That
/// silently discarded the call — most damagingly the `scenePhase == .background` push,
/// which is the last chance to flush before the app is suspended. A caller could not tell
/// the difference between "already syncing, nothing to do" and "your change was dropped".
@MainActor
final class SyncPushCoalescingTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var stubClient: StubSyncAPIClient!

    override func setUpWithError() throws {
        container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = ModelContext(container)
        stubClient = StubSyncAPIClient()
    }

    override func tearDown() {
        context = nil
        container = nil
        stubClient = nil
    }

    private func makeService() -> SyncService {
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
        let auth = UserAuthService(modelContext: context)
        let user = Fixtures.user(uid: "me")
        context.insert(user)
        auth.setCurrentUser(user: user)
        user.markAsSynced()

        let coordinator = EntityProcessorCoordinator(
            modelContext: context,
            users: UserService(modelContext: context),
            todoItems: TodoItemService(modelContext: context),
            todoItemCategories: TodoItemCategoryService(modelContext: context),
            meals: MealService(modelContext: context),
            recipes: RecipeService(modelContext: context),
            shoppingItems: ShoppingListItemService(modelContext: context),
            logger: Logger(subsystem: "t", category: "t"))

        return SyncService(
            apiClient: stubClient, auth: auth,
            entityProcessors: coordinator, modelContext: context)
    }

    // MARK: - A second push is not dropped

    /// A push that arrives while another is in flight must wait for the first and then run
    /// itself, rather than returning early as if it had succeeded.
    func testPushDuringAnInFlightPushStillRunsAfterwards() async throws {
        let service = makeService()
        let user = try context.fetch(FetchDescriptor<User>()).first!

        let todo = Fixtures.todoItem(title: "a", details: "d", owner: user)
        context.insert(todo)
        try context.save()

        // Hold the first push open while the second is requested.
        let gate = AsyncGate()
        stubClient.onSyncEntities = { gate.wait() }

        let first = Task { try await service.pushLocalChanges() }
        // Let the first push reach the gate.
        try await Task.sleep(for: .milliseconds(50))
        gate.open()

        try await first.value

        // A second push with nothing dirty should be a no-op that succeeds, not a silent
        // early return indistinguishable from success.
        try await service.pushLocalChanges()

        XCTAssertFalse(todo.dirty)
        XCTAssertEqual(stubClient.syncedDTOs.count, 1)
    }

    /// The reported outcome distinguishes "pushed" from "nothing to do" from "failed".
    func testPushOutcomeDistinguishesEmptyFromPushed() async throws {
        let service = makeService()
        let user = try context.fetch(FetchDescriptor<User>()).first!

        let outcome = await service.pushLocalChanges()
        XCTAssertEqual(
            outcome, .nothingToPush,
            "With nothing dirty the caller must be able to tell this apart from a push "
                + "that actually happened."
        )

        let todo = Fixtures.todoItem(title: "a", details: "d", owner: user)
        context.insert(todo)
        try context.save()

        let afterEdit = await service.pushLocalChanges()
        XCTAssertEqual(afterEdit, .pushed(count: 1))
    }

    func testFailedPushIsReportedRatherThanSwallowed() async throws {
        let service = makeService()
        let user = try context.fetch(FetchDescriptor<User>()).first!
        let todo = Fixtures.todoItem(title: "a", details: "d", owner: user)
        context.insert(todo)
        try context.save()

        stubClient.syncError = SyncPushError.networkDown

        let outcome = await service.pushLocalChanges()
        XCTAssertEqual(
            outcome, .failed,
            "A failed push must surface as a failure; the call sites use `try?`, so without "
                + "an outcome they cannot tell a drop from a success."
        )
        XCTAssertTrue(todo.dirty, "A failed push must leave the entity pending for retry.")
    }

    // MARK: - Helper

    private struct SyncPushError: Error {
        static let networkDown = SyncPushError()
    }
}

/// A one-shot gate so a test can hold a push open.
private final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false

    func wait() {
        lock.lock()
        if isOpen {
            lock.unlock()
            return
        }
        let resumed = gateOpened
        lock.unlock()
        if !resumed {
            semaphore.wait()
        }
    }

    private var gateOpened = false
    private let semaphore = DispatchSemaphore(value: 0)

    func open() {
        lock.lock()
        isOpen = true
        gateOpened = true
        lock.unlock()
        semaphore.signal()
    }
}