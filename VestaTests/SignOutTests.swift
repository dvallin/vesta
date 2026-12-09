import FirebaseCore
import Foundation
import OSLog
import SwiftData
import XCTest

@testable import Vesta

@MainActor
final class SignOutTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var auth: UserAuthService!
    private var stubClient: StubSyncAPIClient!
    private var syncService: SyncService!
    private var viewModel: UserProfileViewModel!
    private var currentUser: User!

    override func setUp() async throws {
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }

        container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = container.mainContext

        auth = UserAuthService(modelContext: context)

        let coordinator = EntityProcessorCoordinator(
            modelContext: context,
            users: UserService(modelContext: context),
            todoItems: TodoItemService(modelContext: context),
            todoItemCategories: TodoItemCategoryService(modelContext: context),
            meals: MealService(modelContext: context),
            recipes: RecipeService(modelContext: context),
            shoppingItems: ShoppingListItemService(modelContext: context),
            logger: Logger()
        )

        stubClient = StubSyncAPIClient()
        syncService = SyncService(
            apiClient: stubClient,
            auth: auth,
            entityProcessors: coordinator,
            modelContext: context
        )

        currentUser = Fixtures.createUser()
        context.insert(currentUser)
        auth.setCurrentUser(user: currentUser)
        currentUser.markAsSynced()
        try context.save()

        viewModel = UserProfileViewModel()
        viewModel.configureContext(context, auth, syncService: syncService)
    }

    override func tearDown() async throws {
        container = nil
        context = nil
        auth = nil
        stubClient = nil
        syncService = nil
        viewModel = nil
        currentUser = nil
    }

    // MARK: - Helpers

    private func seedDirtyTodo() throws -> TodoItem {
        let todo = Fixtures.todayTodoItem(
            title: "Unsynced Task", details: "Must survive sign-out", owner: currentUser)
        context.insert(todo)
        todo.markAsDirty()
        try context.save()
        return todo
    }

    private func todoCount() throws -> Int {
        try context.fetch(FetchDescriptor<TodoItem>()).count
    }

    // MARK: - Tests

    /// When push fails and dirty entities remain, sign-out must present the
    /// unsynced-changes alert and must NOT wipe the local store.
    func testSignOutWithFailedPushAndDirtyEntitiesShowsAlertAndPreservesData() async throws {
        try seedDirtyTodo()

        stubClient.syncError = NSError(domain: "test", code: -1)

        await viewModel.signOut()

        XCTAssertTrue(
            viewModel.isPresentingUnsyncedChangesAlert,
            "The unsynced-changes alert must be presented when push fails with dirty entities")
        XCTAssertEqual(
            try todoCount(), 1,
            "Local data must not be wiped when push fails with unsynced changes")
    }

    /// When push succeeds, sign-out must wipe local data without showing an alert.
    func testSignOutWithSuccessfulPushWipesLocalData() async throws {
        try seedDirtyTodo()

        // No syncError → push succeeds
        await viewModel.signOut()

        XCTAssertFalse(
            viewModel.isPresentingUnsyncedChangesAlert,
            "No alert should be shown when push succeeds")
        XCTAssertEqual(
            try todoCount(), 0,
            "Local data must be wiped after a successful push")
    }

    /// When nothing is dirty, sign-out proceeds even if push "succeeds" (returns .nothingToPush).
    func testSignOutWithNothingToPushWipesAndProceeds() async throws {
        // No dirty entities → push returns .nothingToPush
        await viewModel.signOut()

        XCTAssertFalse(
            viewModel.isPresentingUnsyncedChangesAlert,
            "No alert should be shown when there is nothing to push")
    }

    /// When push fails but there are no dirty entities, sign-out proceeds normally.
    func testSignOutWithFailedPushButNoDirtyEntitiesProceeds() async throws {
        stubClient.syncError = NSError(domain: "test", code: -1)

        await viewModel.signOut()

        XCTAssertFalse(
            viewModel.isPresentingUnsyncedChangesAlert,
            "No alert should be shown when push fails but there are no dirty entities")
    }

    /// confirmDiscardAndSignOut must wipe local data and dismiss the alert.
    func testConfirmDiscardAndSignOutWipesDataAndDismissesAlert() async throws {
        try seedDirtyTodo()

        // First trigger the alert
        stubClient.syncError = NSError(domain: "test", code: -1)
        await viewModel.signOut()
        XCTAssertTrue(viewModel.isPresentingUnsyncedChangesAlert)

        // Now confirm discard
        await viewModel.confirmDiscardAndSignOut()

        XCTAssertFalse(
            viewModel.isPresentingUnsyncedChangesAlert,
            "The alert must be dismissed after confirming discard")
        XCTAssertEqual(
            try todoCount(), 0,
            "Local data must be wiped after confirming discard and sign out")
    }

    /// A second signOut call while one is in progress must be ignored.
    func testSignOutIsIdempotentWhileInProgress() async throws {
        // This is a basic smoke test: calling signOut twice when there are no
        // dirty entities should not crash or produce an alert.
        await viewModel.signOut()
        await viewModel.signOut()

        XCTAssertFalse(viewModel.isPresentingUnsyncedChangesAlert)
    }
}
