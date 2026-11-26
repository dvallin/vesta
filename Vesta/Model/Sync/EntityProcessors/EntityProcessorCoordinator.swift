import Foundation
import OSLog
import SwiftData

class EntityProcessorCoordinator {
    let userProcessor: UserEntityProcessor
    let todoItemProcessor: TodoItemEntityProcessor
    let recipeProcessor: RecipeEntityProcessor
    let mealProcessor: MealEntityProcessor
    let shoppingListItemProcessor: ShoppingListItemEntityProcessor

    let logger: Logger

    init(
        modelContext: ModelContext,
        users: UserService,
        todoItems: TodoItemService,
        todoItemCategories: TodoItemCategoryService,
        meals: MealService,
        recipes: RecipeService,
        shoppingItems: ShoppingListItemService,
        logger: Logger
    ) {
        self.logger = logger

        self.userProcessor = UserEntityProcessor(
            modelContext: modelContext,
            logger: logger,
            users: users,
            todoItemCategories: todoItemCategories
        )

        self.todoItemProcessor = TodoItemEntityProcessor(
            modelContext: modelContext,
            logger: logger,
            todoItems: todoItems,
            users: users,
            meals: meals,
            shoppingItems: shoppingItems,
            todoItemCategories: todoItemCategories
        )

        self.recipeProcessor = RecipeEntityProcessor(
            modelContext: modelContext,
            logger: logger,
            recipes: recipes,
            users: users,
            meals: meals
        )

        self.mealProcessor = MealEntityProcessor(
            modelContext: modelContext,
            logger: logger,
            meals: meals,
            users: users,
            todoItems: todoItems,
            recipes: recipes,
            shoppingItems: shoppingItems
        )

        self.shoppingListItemProcessor = ShoppingListItemEntityProcessor(
            modelContext: modelContext,
            logger: logger,
            shoppingItems: shoppingItems,
            users: users,
            todoItems: todoItems,
            meals: meals
        )
    }

    /// Processes pulled entities, keyed by their `entityType` names
    /// ("User", "TodoItem", "Recipe", "Meal", "ShoppingListItem") as emitted by
    /// the API client. Processing order matters for resolving cross-entity
    /// references (e.g. meals reference recipes and todo items).
    @MainActor
    func processEntities(_ entityData: [String: [[String: Any]]]) async throws {
        self.logger.info("Processing entities from received data")

        // Process users first since other entities might reference them
        if let userEntities = entityData["User"] {
            try await userProcessor.process(entities: userEntities)
        }

        // Process recipes before meals because meals can reference recipes
        if let recipeEntities = entityData["Recipe"] {
            try await recipeProcessor.process(entities: recipeEntities)
        }

        // Process todoItems and meals before shopping items as they might be referenced
        if let todoItemEntities = entityData["TodoItem"] {
            try await todoItemProcessor.process(entities: todoItemEntities)
        }

        if let mealEntities = entityData["Meal"] {
            try await mealProcessor.process(entities: mealEntities)
        }

        // Process shopping items last since they can reference everything else
        if let shoppingListItemEntities = entityData["ShoppingListItem"] {
            try await shoppingListItemProcessor.process(entities: shoppingListItemEntities)
        }

        let knownKeys: Set<String> = ["User", "Recipe", "TodoItem", "Meal", "ShoppingListItem"]
        for key in entityData.keys where !knownKeys.contains(key) {
            self.logger.warning("Unknown entity type: \(key)")
        }

        self.logger.info("Entity processing completed successfully")
    }
}
