import SwiftData
import XCTest

@testable import Vesta

final class ModelIntegrityTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!

    override func setUp() {
        super.setUp()
        let container = try! ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = ModelContext(container)
    }

    override func tearDown() {
        container = nil
        context = nil
        super.tearDown()
    }

    func testDeleteRecipeCascadeToIngredients() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let ingredient = Ingredient(
            name: "Test Ingredient", order: 1, quantity: 1.0, unit: .cup, recipe: recipe)
        recipe.ingredients = [ingredient]

        context.insert(recipe)

        // Act
        context.delete(recipe)
        try context.save()

        // Assert
        let fetchDescriptor = FetchDescriptor<Ingredient>()
        let remainingIngredients = try context.fetch(fetchDescriptor)
        XCTAssertEqual(
            remainingIngredients.count, 0,
            "Ingredients should be deleted when their Recipe is deleted")
    }

    func testDeleteRecipePreservesMealAndTodo() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let todoItem = TodoItem(title: "Test Todo", details: "Test Details", owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: todoItem, recipe: recipe, owner: user)

        context.insert(recipe)
        context.insert(meal)

        // Act
        context.delete(recipe)
        try context.save()

        // Assert
        let remainingMeals = try context.fetch(FetchDescriptor<Meal>())
        let remainingTodos = try context.fetch(FetchDescriptor<TodoItem>())
        XCTAssertEqual(remainingMeals.count, 1, "Meal should be preserved")
        XCTAssertEqual(remainingTodos.count, 1, "Meal's TodoItem should be preserved")
        XCTAssertNil(meal.recipe)
        XCTAssertEqual(meal.cachedRecipeTitle, "Test Recipe")
    }

    func testComplexDeletionChain() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let todoItem = TodoItem(title: "Test Todo", details: "Test Details", owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: todoItem, recipe: recipe, owner: user)
        let item = ShoppingListItem(name: "Test Item", todoItem: todoItem, owner: user)
        item.meals = [meal]

        context.insert(recipe)
        context.insert(todoItem)

        // Act
        context.delete(todoItem)
        try context.save()

        // Assert
        let mealsFetch = FetchDescriptor<Meal>()
        let shoppingItemsFetch = FetchDescriptor<ShoppingListItem>()

        let remainingMeals = try context.fetch(mealsFetch)
        let remainingShoppingItems = try context.fetch(shoppingItemsFetch)

        XCTAssertEqual(remainingMeals.count, 0, "Meal should be deleted")
        XCTAssertEqual(remainingShoppingItems.count, 0, "ShoppingListItem should be deleted")
    }

    func testDeleteMealNullifiesTodoButPreservesRecipeAndShoppingListItems() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let mealTodoItem = TodoItem(title: "Meal Todo", details: "Test Details", owner: user)
        let shoppingTodoItem = TodoItem(
            title: "Shopping Todo", details: "Test Details", owner: user)
        let shoppingListItem = ShoppingListItem(
            name: "Test Item", todoItem: shoppingTodoItem, owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: mealTodoItem, recipe: recipe, owner: user)
        meal.shoppingListItems.append(shoppingListItem)
        shoppingListItem.meals.append(meal)

        context.insert(recipe)
        context.insert(mealTodoItem)
        context.insert(shoppingTodoItem)
        context.insert(shoppingListItem)
        context.insert(meal)

        // Act
        context.delete(meal)
        try context.save()

        // Assert
        let remainingTodoItems = try context.fetch(FetchDescriptor<TodoItem>())
        let remainingRecipes = try context.fetch(FetchDescriptor<Recipe>())
        let remainingShoppingListItems = try context.fetch(FetchDescriptor<ShoppingListItem>())
        let remainingMeals = try context.fetch(FetchDescriptor<Meal>())

        XCTAssertEqual(remainingTodoItems.count, 2, "Both TodoItems should be preserved")
        XCTAssertNil(mealTodoItem.meal, "Meal back-reference should be nullified")
        XCTAssertEqual(
            remainingRecipes.count, 1, "Recipe should not be deleted when its Meal is deleted")
        XCTAssertEqual(
            remainingShoppingListItems.count, 1,
            "ShoppingListItem should not be deleted when its Meal is deleted")
        XCTAssertEqual(remainingMeals.count, 0, "Meal should be deleted")
        XCTAssertTrue(
            shoppingListItem.meals.isEmpty, "Meal should be removed from ShoppingListItem")
    }

    func testDeleteTodoItemCascadesToShoppingItemAndEventsButPreservesCategory() throws {
        // Arrange
        let user = Fixtures.createUser()
        let category = TodoItemCategory(name: "Test Category")
        let todoItem = TodoItem(
            title: "Test Todo", details: "Test Details", category: category, owner: user)
        let shoppingListItem = ShoppingListItem(name: "Test Item", todoItem: todoItem, owner: user)
        let event = TodoEvent(
            eventType: .completed,
            completedAt: Date(),
            todoItem: todoItem,
            previousDueDate: nil,
            previousRescheduleDate: nil
        )
        todoItem.events.append(event)
        todoItem.shoppingListItem = shoppingListItem

        context.insert(user)
        context.insert(category)
        context.insert(todoItem)
        context.insert(shoppingListItem)

        // Act
        context.delete(todoItem)
        try context.save()

        // Assert
        let fetchCategories = FetchDescriptor<TodoItemCategory>()
        let fetchShoppingItems = FetchDescriptor<ShoppingListItem>()
        let fetchEvents = FetchDescriptor<TodoEvent>()

        let remainingCategories = try context.fetch(fetchCategories)
        let remainingShoppingItems = try context.fetch(fetchShoppingItems)
        let remainingEvents = try context.fetch(fetchEvents)

        XCTAssertEqual(remainingCategories.count, 1, "Category should not be deleted (nullify)")
        XCTAssertEqual(
            remainingShoppingItems.count, 0, "ShoppingListItem should be deleted (cascade)")
        XCTAssertEqual(remainingEvents.count, 0, "TodoEvents should be deleted (cascade)")
    }

    func testDeleteShoppingListItemNullifiesTodoAndMeals() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let todoItem = TodoItem(title: "Test Todo", details: "Test Details", owner: user)
        let shoppingListItem = ShoppingListItem(name: "Test Item", todoItem: todoItem, owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: nil, recipe: recipe, owner: user)

        // Set up the many-to-many relationship
        shoppingListItem.meals.append(meal)
        meal.shoppingListItems.append(shoppingListItem)

        context.insert(user)
        context.insert(recipe)
        context.insert(todoItem)
        context.insert(shoppingListItem)
        context.insert(meal)

        // Act
        context.delete(shoppingListItem)
        try context.save()

        // Assert
        let fetchTodoItems = FetchDescriptor<TodoItem>()
        let fetchMeals = FetchDescriptor<Meal>()
        let fetchShoppingItems = FetchDescriptor<ShoppingListItem>()

        let remainingTodoItems = try context.fetch(fetchTodoItems)
        let remainingMeals = try context.fetch(fetchMeals)
        let remainingShoppingItems = try context.fetch(fetchShoppingItems)

        XCTAssertEqual(remainingTodoItems.count, 1, "TodoItem should be preserved (nullify)")
        XCTAssertNil(todoItem.shoppingListItem, "ShoppingListItem back-reference should be nullified")
        XCTAssertEqual(remainingMeals.count, 1, "Meal should not be deleted (nullify)")
        XCTAssertEqual(remainingShoppingItems.count, 0, "ShoppingListItem should be deleted")
        XCTAssertTrue(
            meal.shoppingListItems.isEmpty, "ShoppingListItem reference should be removed from Meal"
        )
    }

    func testDeleteMealNullifiesTodoRecipeAndShoppingListItems() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let todoItem = TodoItem(title: "Test Todo", details: "Test Details", owner: user)
        let shoppingListItem = ShoppingListItem(name: "Test Item", todoItem: nil, owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: todoItem, recipe: recipe, owner: user)

        // Set up relationships
        meal.shoppingListItems.append(shoppingListItem)
        shoppingListItem.meals.append(meal)

        context.insert(user)
        context.insert(recipe)
        context.insert(todoItem)
        context.insert(shoppingListItem)
        context.insert(meal)

        // Act
        context.delete(meal)
        try context.save()

        // Assert
        let fetchTodoItems = FetchDescriptor<TodoItem>()
        let fetchRecipes = FetchDescriptor<Recipe>()
        let fetchShoppingItems = FetchDescriptor<ShoppingListItem>()
        let fetchMeals = FetchDescriptor<Meal>()

        let remainingTodoItems = try context.fetch(fetchTodoItems)
        let remainingRecipes = try context.fetch(fetchRecipes)
        let remainingShoppingItems = try context.fetch(fetchShoppingItems)
        let remainingMeals = try context.fetch(fetchMeals)

        XCTAssertEqual(remainingTodoItems.count, 1, "TodoItem should be preserved (nullify)")
        XCTAssertNil(todoItem.meal, "Meal back-reference should be nullified")
        XCTAssertEqual(remainingRecipes.count, 1, "Recipe should not be deleted (nullify)")
        XCTAssertEqual(
            remainingShoppingItems.count, 1, "ShoppingListItem should not be deleted (nullify)")
        XCTAssertEqual(remainingMeals.count, 0, "Meal should be deleted")
        XCTAssertTrue(
            shoppingListItem.meals.isEmpty, "Meal reference should be removed from ShoppingListItem"
        )
    }

    func testUserNoActionDeleteRules() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let todoItem = TodoItem(title: "Test Todo", details: "Test Details", owner: user)
        let shoppingListItem = ShoppingListItem(name: "Test Item", todoItem: todoItem, owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: nil, recipe: recipe, owner: user)
        let category = TodoItemCategory(name: "Test Category")

        context.insert(user)
        context.insert(recipe)
        context.insert(todoItem)
        context.insert(shoppingListItem)
        context.insert(meal)
        context.insert(category)

        // Act & Assert - attempting to delete user should fail due to noAction rules
        context.delete(user)

        do {
            try context.save()
            XCTFail(
                "Should not be able to delete User with related entities due to noAction delete rules"
            )
        } catch {
            // This is expected - the delete should fail
            XCTAssertTrue(true, "Delete correctly failed due to noAction delete rules")
        }
    }

    func testRecipeCascadeToIngredientsAndSteps() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let ingredient = Ingredient(
            name: "Test Ingredient", order: 1, quantity: 1.0, unit: .cup, recipe: recipe)
        let step = RecipeStep(
            order: 1, instruction: "Test step", type: .preparation, duration: 300, recipe: recipe)

        recipe.ingredients = [ingredient]
        recipe.steps = [step]

        context.insert(user)
        context.insert(recipe)

        // Act
        context.delete(recipe)
        try context.save()

        // Assert
        let fetchIngredients = FetchDescriptor<Ingredient>()
        let fetchSteps = FetchDescriptor<RecipeStep>()

        let remainingIngredients = try context.fetch(fetchIngredients)
        let remainingSteps = try context.fetch(fetchSteps)

        XCTAssertEqual(remainingIngredients.count, 0, "Ingredients should be deleted (cascade)")
        XCTAssertEqual(remainingSteps.count, 0, "Recipe steps should be deleted (cascade)")
    }

    func testRecipeDeletionPreservesLinkedMealAndShoppingGraph() throws {
        // Arrange
        let user = Fixtures.createUser()
        let category = TodoItemCategory(name: "Test Category")
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let ingredient = Ingredient(
            name: "Test Ingredient", order: 1, quantity: 1.0, unit: .cup, recipe: recipe)
        let step = RecipeStep(
            order: 1, instruction: "Test step", type: .preparation, duration: 300, recipe: recipe)

        // Create a meal todo item
        let mealTodoItem = TodoItem(
            title: "Cook meal", details: "Test Details", category: category, owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: mealTodoItem, recipe: recipe, owner: user)

        // Create a shopping todo item
        let shoppingTodoItem = TodoItem(
            title: "Buy ingredients", details: "Test Details", category: category, owner: user)
        let shoppingListItem = ShoppingListItem(
            name: "Test Item", todoItem: shoppingTodoItem, owner: user)

        // Link meal and shopping item
        meal.shoppingListItems.append(shoppingListItem)
        shoppingListItem.meals.append(meal)

        // Add some events
        let event1 = TodoEvent(
            eventType: .completed, completedAt: Date(), todoItem: mealTodoItem,
            previousDueDate: nil, previousRescheduleDate: nil)
        let event2 = TodoEvent(
            eventType: .completed, completedAt: Date(), todoItem: shoppingTodoItem,
            previousDueDate: nil, previousRescheduleDate: nil)
        mealTodoItem.events.append(event1)
        shoppingTodoItem.events.append(event2)

        context.insert(user)
        context.insert(category)
        context.insert(recipe)
        context.insert(mealTodoItem)
        context.insert(shoppingTodoItem)
        context.insert(meal)
        context.insert(shoppingListItem)

        // Act - Delete the recipe
        context.delete(recipe)
        try context.save()

        // Assert
        let fetchRecipes = FetchDescriptor<Recipe>()
        let fetchIngredients = FetchDescriptor<Ingredient>()
        let fetchSteps = FetchDescriptor<RecipeStep>()
        let fetchMeals = FetchDescriptor<Meal>()
        let fetchTodoItems = FetchDescriptor<TodoItem>()
        let fetchShoppingItems = FetchDescriptor<ShoppingListItem>()
        let fetchCategories = FetchDescriptor<TodoItemCategory>()
        let fetchEvents = FetchDescriptor<TodoEvent>()

        let remainingRecipes = try context.fetch(fetchRecipes)
        let remainingIngredients = try context.fetch(fetchIngredients)
        let remainingSteps = try context.fetch(fetchSteps)
        let remainingMeals = try context.fetch(fetchMeals)
        let remainingTodoItems = try context.fetch(fetchTodoItems)
        let remainingShoppingItems = try context.fetch(fetchShoppingItems)
        let remainingCategories = try context.fetch(fetchCategories)
        let remainingEvents = try context.fetch(fetchEvents)

        XCTAssertEqual(remainingRecipes.count, 0, "Recipe should be deleted")
        XCTAssertEqual(remainingIngredients.count, 0, "Ingredients should be deleted (cascade)")
        XCTAssertEqual(remainingSteps.count, 0, "Recipe steps should be deleted (cascade)")
        XCTAssertEqual(remainingMeals.count, 1, "Meal should be preserved")
        XCTAssertEqual(remainingTodoItems.count, 2, "Both TodoItems should be preserved")
        XCTAssertEqual(remainingShoppingItems.count, 1, "Shopping list item should be preserved")
        XCTAssertEqual(remainingCategories.count, 1, "Category should be preserved")
        XCTAssertEqual(remainingEvents.count, 2, "Both TodoItems' events should be preserved")
        XCTAssertNil(meal.recipe)
        XCTAssertEqual(meal.cachedRecipeTitle, "Test Recipe")
        XCTAssertTrue(meal.shoppingListItems.contains(shoppingListItem))
        XCTAssertTrue(shoppingListItem.meals.contains(meal))
    }

    func testDeleteTodoItemDoesNotLeaveOrphanedShoppingItem() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Test Todo", details: "Test Details", owner: user)
        let shoppingListItem = ShoppingListItem(name: "Test Item", todoItem: todoItem, owner: user)

        context.insert(user)
        context.insert(todoItem)
        context.insert(shoppingListItem)
        try context.save()

        context.delete(todoItem)
        try context.save()

        let fetchShoppingItems = FetchDescriptor<ShoppingListItem>()
        let remainingShoppingItems = try context.fetch(fetchShoppingItems)
        let fetchTodoItems = FetchDescriptor<TodoItem>()
        let remainingTodoItems = try context.fetch(fetchTodoItems)

        XCTAssertEqual(remainingShoppingItems.count, 0, "ShoppingListItem should be cascaded")
        XCTAssertEqual(remainingTodoItems.count, 0, "TodoItem should be deleted")
        XCTAssertNoThrow(try context.fetch(fetchShoppingItems))
        XCTAssertNoThrow(try context.fetch(fetchTodoItems))
    }

    func testDeleteRecipePreservesMealTodosAndShoppingListItems() throws {
        // Arrange
        let user = Fixtures.createUser()
        let recipe = Recipe(title: "Test Recipe", details: "Test Details", owner: user)
        let mealTodoItem = TodoItem(title: "Meal Todo", details: "Test Details", owner: user)
        let shoppingTodoItem = TodoItem(
            title: "Shopping Todo", details: "Test Details", owner: user)
        let shoppingListItem = ShoppingListItem(
            name: "Test Item", todoItem: shoppingTodoItem, owner: user)
        let meal = Meal(scalingFactor: 1.0, todoItem: mealTodoItem, recipe: recipe, owner: user)
        meal.shoppingListItems.append(shoppingListItem)
        shoppingListItem.meals.append(meal)

        context.insert(recipe)
        context.insert(shoppingTodoItem)
        context.insert(shoppingListItem)
        context.insert(meal)

        // Act
        context.delete(recipe)
        try context.save()

        // Assert
        let fetchTodoItems = FetchDescriptor<TodoItem>()
        let fetchRecipes = FetchDescriptor<Recipe>()
        let fetchShoppingListItems = FetchDescriptor<ShoppingListItem>()
        let fetchMeals = FetchDescriptor<Meal>()

        let remainingTodoItems = try context.fetch(fetchTodoItems)
        let remainingRecipes = try context.fetch(fetchRecipes)
        let remainingShoppingListItems = try context.fetch(fetchShoppingListItems)
        let remainingMeals = try context.fetch(fetchMeals)

        XCTAssertEqual(remainingTodoItems.count, 2, "Both TodoItems should be preserved")
        XCTAssertEqual(remainingRecipes.count, 0, "Recipe should be deleted")
        XCTAssertEqual(
            remainingShoppingListItems.count, 1,
            "ShoppingListItem should not be deleted when its Recipe is deleted")
        XCTAssertEqual(remainingMeals.count, 1, "Meal should be preserved")
        XCTAssertNil(meal.recipe)
        XCTAssertTrue(meal.shoppingListItems.contains(shoppingListItem))
        XCTAssertTrue(shoppingListItem.meals.contains(meal))
    }

    // MARK: - Linked Soft-Delete Lifecycle

    func testShoppingItemSoftDeleteAndRestoreKeepsTodoInSync() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Buy Milk", details: "", owner: user)
        let shoppingItem = ShoppingListItem(name: "Milk", todoItem: todoItem, owner: user)
        context.insert(user)
        context.insert(todoItem)
        context.insert(shoppingItem)
        try context.save()

        shoppingItem.softDelete(currentUser: user)

        XCTAssertNotNil(shoppingItem.deletedAt)
        XCTAssertNotNil(todoItem.deletedAt)

        let deletionDate = shoppingItem.deletedAt
        shoppingItem.softDelete(currentUser: user)
        XCTAssertEqual(shoppingItem.deletedAt, deletionDate)

        shoppingItem.restore(currentUser: user)

        XCTAssertNil(shoppingItem.deletedAt)
        XCTAssertNil(todoItem.deletedAt)
    }

    func testMealSoftDeleteAndRestoreKeepsTodoInSync() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Cook Dinner", details: "", owner: user)
        let meal = Meal(scalingFactor: 1, todoItem: todoItem, recipe: nil, owner: user)
        context.insert(user)
        context.insert(todoItem)
        context.insert(meal)
        try context.save()

        meal.softDelete(currentUser: user)

        XCTAssertNotNil(meal.deletedAt)
        XCTAssertNotNil(todoItem.deletedAt)

        let deletionDate = meal.deletedAt
        meal.softDelete(currentUser: user)
        XCTAssertEqual(meal.deletedAt, deletionDate)

        meal.restore(currentUser: user)

        XCTAssertNil(meal.deletedAt)
        XCTAssertNil(todoItem.deletedAt)
    }

    func testMigrationRestoresDeletedTodoForActiveShoppingItem() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Buy Milk", details: "", owner: user)
        let shoppingItem = ShoppingListItem(name: "Milk", todoItem: todoItem, owner: user)
        todoItem.deletedAt = Date()
        shoppingItem.deletedAt = nil
        context.insert(user)
        context.insert(todoItem)
        context.insert(shoppingItem)
        try context.save()

        MigrationManager.migrate(in: context, currentUser: user)

        XCTAssertNil(shoppingItem.deletedAt)
        XCTAssertNil(todoItem.deletedAt)
    }

    func testMigrationSoftDeletesActiveTodoForDeletedShoppingItem() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Buy Milk", details: "", owner: user)
        let shoppingItem = ShoppingListItem(name: "Milk", todoItem: todoItem, owner: user)
        todoItem.deletedAt = nil
        shoppingItem.deletedAt = Date()
        context.insert(user)
        context.insert(todoItem)
        context.insert(shoppingItem)
        try context.save()

        MigrationManager.migrate(in: context, currentUser: user)

        XCTAssertNotNil(shoppingItem.deletedAt)
        XCTAssertNotNil(todoItem.deletedAt)
    }

    func testMigrationRestoresDeletedTodoForActiveMeal() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Cook Dinner", details: "", owner: user)
        let meal = Meal(scalingFactor: 1, todoItem: todoItem, recipe: nil, owner: user)
        todoItem.deletedAt = Date()
        meal.deletedAt = nil
        context.insert(user)
        context.insert(todoItem)
        context.insert(meal)
        try context.save()

        MigrationManager.migrate(in: context, currentUser: user)

        XCTAssertNil(meal.deletedAt)
        XCTAssertNil(todoItem.deletedAt)
    }

    func testMigrationSoftDeletesActiveTodoForDeletedMeal() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Cook Dinner", details: "", owner: user)
        let meal = Meal(scalingFactor: 1, todoItem: todoItem, recipe: nil, owner: user)
        todoItem.deletedAt = nil
        meal.deletedAt = Date()
        context.insert(user)
        context.insert(todoItem)
        context.insert(meal)
        try context.save()

        MigrationManager.migrate(in: context, currentUser: user)

        XCTAssertNotNil(meal.deletedAt)
        XCTAssertNotNil(todoItem.deletedAt)
    }

    func testMigrationLeavesConsistentPairsAndOrphanedItemsUnchanged() throws {
        let user = Fixtures.createUser()
        let todoItem = TodoItem(title: "Buy Milk", details: "", owner: user)
        let shoppingItem = ShoppingListItem(name: "Milk", todoItem: todoItem, owner: user)
        let deletionDate = Date().addingTimeInterval(-3600)
        todoItem.deletedAt = deletionDate
        shoppingItem.deletedAt = deletionDate
        let orphanedItem = ShoppingListItem(name: "Bread", todoItem: nil, owner: user)
        context.insert(user)
        context.insert(todoItem)
        context.insert(shoppingItem)
        context.insert(orphanedItem)
        try context.save()

        MigrationManager.migrate(in: context, currentUser: user)

        XCTAssertEqual(todoItem.deletedAt, deletionDate)
        XCTAssertEqual(shoppingItem.deletedAt, deletionDate)
        XCTAssertNil(orphanedItem.deletedAt)
    }
}
