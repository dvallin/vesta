import FirebaseCore
import Foundation
import OSLog
import SwiftData
import XCTest

@testable import Vesta

@MainActor
class CleanupServiceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var auth: UserAuthService!
    var stubClient: StubSyncAPIClient!
    var syncService: SyncService!
    var cleanupService: CleanupService!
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
        cleanupService = CleanupService(
            modelContext: context, userAuth: auth, syncService: syncService)

        currentUser = User(uid: "cleanup-user", email: "cleanup@example.com", displayName: "Cleanup")
        context.insert(currentUser)
        auth.setCurrentUser(user: currentUser)
        try context.save()
    }

    override func tearDown() async throws {
        try await container.mainContext.delete(model: User.self)
        try await container.mainContext.delete(model: TodoItem.self)
        try await container.mainContext.delete(model: Meal.self)
        try await container.mainContext.delete(model: Recipe.self)
        try await container.mainContext.delete(model: ShoppingListItem.self)
    }

    // MARK: - Threshold behavior

    func testPerformCleanupRespectsCustomThreshold() async throws {
        // Given a meal soft-deleted 10 days ago whose Firestore TTL (30 days)
        // has NOT expired yet
        let meal = Fixtures.dinner(owner: currentUser)
        context.insert(meal)
        meal.softDelete(currentUser: currentUser)
        meal.deletedAt = Date().addingTimeInterval(-10 * 24 * 60 * 60)
        try context.save()

        // When cleaning up with a custom 7-day threshold
        let deleted = await cleanupService.performCleanup(afterDays: 7)

        // Then the meal must be hard deleted even though expireAt is in the future
        XCTAssertEqual(deleted, 1)
        XCTAssertNil(try fetchMeal(uid: meal.uid))
    }

    func testPerformCleanupKeepsRecentlyDeletedEntities() async throws {
        // Given a meal soft-deleted yesterday
        let meal = Fixtures.dinner(owner: currentUser)
        context.insert(meal)
        meal.softDelete(currentUser: currentUser)
        meal.deletedAt = Date().addingTimeInterval(-24 * 60 * 60)
        try context.save()

        // When cleaning up with the default 30-day threshold
        let deleted = await cleanupService.performCleanup()

        // Then the meal is kept
        XCTAssertEqual(deleted, 0)
        XCTAssertNotNil(try fetchMeal(uid: meal.uid))
    }

    func testPerformCleanupCleansLegacyEntityWithoutExpireAt() async throws {
        // Given a recipe soft-deleted 40 days ago without an expireAt timestamp
        // (legacy data from before TTL was introduced)
        let recipe = Fixtures.curry(owner: currentUser)
        context.insert(recipe)
        recipe.softDelete(currentUser: currentUser)
        recipe.deletedAt = Date().addingTimeInterval(-40 * 24 * 60 * 60)
        recipe.expireAt = nil
        try context.save()

        // When cleaning up with the default threshold
        let deleted = await cleanupService.performCleanup()

        // Then the legacy entity is cleaned up as well
        XCTAssertEqual(deleted, 1)
        XCTAssertNil(try fetchRecipe(uid: recipe.uid))
    }

    // MARK: - Push behavior

    func testRestoreItemPushesToServer() async throws {
        // Given a soft-deleted meal
        let meal = Fixtures.dinner(owner: currentUser)
        context.insert(meal)
        meal.softDelete(currentUser: currentUser)
        try context.save()
        XCTAssertTrue(stubClient.syncedDTOs.isEmpty)

        // When restoring it
        let restored = await cleanupService.restoreItem(uid: meal.uid, currentUser: currentUser)

        // Then the restore is pushed to the server (this used to be a silent
        // no-op because the cold publisher was never subscribed to)
        XCTAssertTrue(restored)
        XCTAssertTrue(
            stubClient.syncedDTOs.contains { ($0["uid"] as? String) == meal.uid },
            "Restored meal should have been pushed to the server")
    }

    // MARK: - Linked deletion lifecycle

    func testShoppingDeleteUndoRestoresLinkedTodo() throws {
        let todoItem = Fixtures.todoItem(title: "Buy Milk", details: "", owner: currentUser)
        let shoppingItem = Fixtures.shoppingListItem(
            name: "Milk", todoItem: todoItem, owner: currentUser)
        context.insert(todoItem)
        context.insert(shoppingItem)
        try context.save()
        let viewModel = ShoppingListViewModel()
        viewModel.configureContext(context, auth, syncService)

        viewModel.deleteItem(shoppingItem) { _, _ in }
        XCTAssertNotNil(shoppingItem.deletedAt)
        XCTAssertNotNil(todoItem.deletedAt)

        viewModel.undoDeleteItem(shoppingItem, id: UUID())

        XCTAssertNil(shoppingItem.deletedAt)
        XCTAssertNil(todoItem.deletedAt)
    }

    func testMealDeleteUndoRestoresLinkedTodo() throws {
        let todoItem = Fixtures.todoItem(title: "Cook Dinner", details: "", owner: currentUser)
        let meal = Fixtures.dinner(todoItem: todoItem, owner: currentUser)
        context.insert(todoItem)
        context.insert(meal)
        try context.save()
        let viewModel = MealPlanViewModel()
        viewModel.configureContext(context, auth, syncService: syncService)

        viewModel.deleteMeal(meal) { _, _ in }
        XCTAssertNotNil(meal.deletedAt)
        XCTAssertNotNil(todoItem.deletedAt)

        viewModel.undoMealDeletion(meal, id: UUID())

        XCTAssertNil(meal.deletedAt)
        XCTAssertNil(todoItem.deletedAt)
    }

    func testShoppingDeleteWithoutTodoSoftDeletesItem() throws {
        let shoppingItem = Fixtures.shoppingListItem(
            name: "Milk", todoItem: nil, owner: currentUser)
        context.insert(shoppingItem)
        try context.save()
        let viewModel = ShoppingListViewModel()
        viewModel.configureContext(context, auth, syncService)

        viewModel.deleteItem(shoppingItem) { _, _ in }

        XCTAssertNotNil(shoppingItem.deletedAt)
    }

    func testMealDeleteWithoutTodoSoftDeletesMeal() throws {
        let meal = Fixtures.dinner(todoItem: nil, owner: currentUser)
        context.insert(meal)
        try context.save()
        let viewModel = MealPlanViewModel()
        viewModel.configureContext(context, auth, syncService: syncService)

        viewModel.deleteMeal(meal) { _, _ in }

        XCTAssertNotNil(meal.deletedAt)
    }

    func testRestoreShoppingItemAlsoRestoresLinkedTodo() async throws {
        let todoItem = Fixtures.todoItem(title: "Buy Milk", details: "", owner: currentUser)
        let shoppingItem = Fixtures.shoppingListItem(
            name: "Milk", todoItem: todoItem, owner: currentUser)
        todoItem.deletedAt = Date()
        shoppingItem.deletedAt = Date()
        context.insert(todoItem)
        context.insert(shoppingItem)
        try context.save()

        let restored = await cleanupService.restoreItem(
            uid: shoppingItem.uid, currentUser: currentUser)

        XCTAssertTrue(restored)
        XCTAssertNil(shoppingItem.deletedAt)
        XCTAssertNil(todoItem.deletedAt)
    }

    // MARK: - Helpers

    private func fetchMeal(uid: String) throws -> Meal? {
        try context.fetch(FetchDescriptor<Meal>(predicate: #Predicate { $0.uid == uid })).first
    }

    private func fetchRecipe(uid: String) throws -> Recipe? {
        try context.fetch(FetchDescriptor<Recipe>(predicate: #Predicate { $0.uid == uid })).first
    }
}
