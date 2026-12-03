import FirebaseCore
import Foundation
import OSLog
import SwiftData
import XCTest

@testable import Vesta

@MainActor
class SyncServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var auth: UserAuthService!
    var stubClient: StubSyncAPIClient!
    var syncService: SyncService!
    var currentUser: User!

    override func setUp() async throws {
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }

        container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = ModelContext(container)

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

        currentUser = User(uid: "sync-user", email: "sync@example.com", displayName: "Sync User")
        context.insert(currentUser)
        auth.setCurrentUser(user: currentUser)
        currentUser.markAsSynced()  // start from a clean, synced state
        try context.save()
    }

    override func tearDown() async throws {
        container = nil
        context = nil
        auth = nil
        stubClient = nil
        syncService = nil
        currentUser = nil
    }

    // MARK: - Push

    func testPushWithNoDirtyEntitiesDoesNotCallAPI() async throws {
        await syncService.pushLocalChanges()

        XCTAssertTrue(stubClient.syncedDTOs.isEmpty)
    }

    func testPushSendsDirtyEntitiesAndClearsDirtyFlag() async throws {
        // Given a dirty todo item (entities are dirty on creation)
        let todo = Fixtures.todoItem(title: "Push me", details: "Details", owner: currentUser)
        context.insert(todo)
        try context.save()

        // When pushing local changes
        await syncService.pushLocalChanges()

        // Then the DTO was sent and the entity is no longer dirty
        XCTAssertTrue(stubClient.syncedDTOs.contains { ($0["uid"] as? String) == todo.uid })
        XCTAssertFalse(todo.dirty)
    }

    func testPushFailureKeepsDirtyFlag() async throws {
        let todo = Fixtures.todoItem(title: "Push me", details: "Details", owner: currentUser)
        context.insert(todo)
        try context.save()

        stubClient.syncError = NSError(domain: "test", code: 500)

        let outcome = await syncService.pushLocalChanges()

        XCTAssertEqual(
            outcome, .failed,
            "A push failure has to be reported, not swallowed: the callers used `try?`, so "
                + "throwing made the drop invisible."
        )
        XCTAssertTrue(todo.dirty, "A failed push must leave the entity pending for retry.")
    }

    func testPushDoesNotClearDirtyFlagOfEntityEditedMidPush() async throws {
        // Given a dirty todo item
        let todo = Fixtures.todoItem(title: "Original", details: "Details", owner: currentUser)
        context.insert(todo)
        try context.save()

        // And an edit that happens while the push is in flight
        stubClient.onSyncEntities = { [weak self] in
            guard let self else { return }
            todo.setTitle(title: "Edited during push", currentUser: self.currentUser)
        }

        // When pushing local changes
        await syncService.pushLocalChanges()

        // Then the pushed DTO contains the old value but the entity is STILL dirty,
        // so the edit will be included in the next push
        XCTAssertTrue(
            stubClient.syncedDTOs.contains { ($0["title"] as? String) == "Original" })
        XCTAssertTrue(todo.dirty)

        // And the next push picks up the edit
        stubClient.onSyncEntities = nil
        await syncService.pushLocalChanges()
        XCTAssertTrue(
            stubClient.syncedDTOs.contains { ($0["title"] as? String) == "Edited during push" })
        XCTAssertFalse(todo.dirty)
    }

    func testPushReconcilesSharingStatusForNewlyCreatedEntities() async throws {
        // Ensure auth.currentUser is still set after any async listener fire from setUp
        auth.setCurrentUser(user: currentUser)

        // Given the current user has meal sharing enabled
        currentUser.shareMeals = true
        let sharedCategory = TodoItemCategory(name: "Household", color: "#00FF00", isFreezable: true)
        context.insert(sharedCategory)
        currentUser.shareTodoItemCategories = [sharedCategory]
        currentUser.markAsSynced()
        try context.save()

        // When a recipe and a todo item are created (even if isShared was manually false)
        let recipe = Recipe(title: "Shared Pasta", details: "Yum", owner: currentUser)
        recipe.isShared = false
        let todo = TodoItem.create(
            title: "Clean kitchen", details: "", category: sharedCategory, owner: currentUser)
        todo.isShared = false
        context.insert(recipe)
        context.insert(todo)
        try context.save()

        await syncService.pushLocalChanges()

        // Then both entities are updated to isShared == true and pushed with isShared == true
        XCTAssertTrue(recipe.isShared)
        XCTAssertTrue(todo.isShared)

        let pushedRecipe = stubClient.syncedDTOs.first { ($0["uid"] as? String) == recipe.uid }
        XCTAssertEqual(pushedRecipe?["isShared"] as? Bool, true)

        let pushedTodo = stubClient.syncedDTOs.first { ($0["uid"] as? String) == todo.uid }
        XCTAssertEqual(pushedTodo?["isShared"] as? Bool, true)
    }

    // MARK: - Pull

    func testPullAppliesEntitiesKeyedByEntityType() async throws {
        // Given the API client returns a todo item keyed by its entityType name
        let todoDTO: [String: Any] = [
            "uid": "pulled-todo",
            "entityType": "TodoItem",
            "ownerId": currentUser.uid,
            "title": "Pulled Todo",
            "details": "Created on another device",
            "isCompleted": false,
            // What the writing device had pushed. Absent on documents from clients that
            // predate the revision field, which is the legacy case the processors handle.
            "localRevision": 1,
        ]
        stubClient.entitiesToReturn = ["TodoItem": [todoDTO]]

        // When pulling changes
        try await syncService.pullChanges()

        // Then the todo item exists locally and is not dirty
        let todo = try context.fetch(
            FetchDescriptor<TodoItem>(predicate: #Predicate { $0.uid == "pulled-todo" })
        ).first
        XCTAssertNotNil(todo)
        XCTAssertEqual(todo?.title, "Pulled Todo")
        XCTAssertEqual(todo?.owner?.uid, currentUser.uid)
        XCTAssertFalse(todo!.dirty)
    }

    func testPullWithNoUpdatesDoesNothing() async throws {
        stubClient.entitiesToReturn = [:]

        try await syncService.pullChanges()

        XCTAssertEqual(stubClient.fetchCallCount, 1)
        XCTAssertTrue(try context.fetch(FetchDescriptor<TodoItem>()).isEmpty)
    }

    func testStartSyncIsIdempotentWhenAlreadyRunningForCurrentUser() {
        syncService.startSync()
        syncService.startSync()

        // Calling startSync a second time for the same user should not tear down or fail
        syncService.stopSync()
    }

    // MARK: - Helpers

    private func XCTAssertThrowsErrorAsync(
        _ expression: @autoclosure () async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await expression()
            XCTFail("Expected error to be thrown", file: file, line: line)
        } catch {
            // expected
        }
    }
}
