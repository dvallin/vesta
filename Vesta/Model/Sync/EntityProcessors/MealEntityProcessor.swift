import Foundation
import OSLog
import SwiftData

class MealEntityProcessor: BaseEntityProcessor, EntityProcessor {
    var meals: MealService
    var users: UserService
    var todoItems: TodoItemService
    var recipes: RecipeService
    var shoppingItems: ShoppingListItemService

    init(
        modelContext: ModelContext,
        logger: Logger,
        meals: MealService,
        users: UserService,
        todoItems: TodoItemService,
        recipes: RecipeService,
        shoppingItems: ShoppingListItemService
    ) {
        self.meals = meals
        self.users = users
        self.todoItems = todoItems
        self.recipes = recipes
        self.shoppingItems = shoppingItems
        super.init(modelContext: modelContext, logger: logger)
    }

    @MainActor
    func process(entities: [[String: Any]]) async throws {
        self.logger.info("Processing \(entities.count) Meal entities")

        for data in entities {
            guard let uid = data["uid"] as? String else {
                self.logger.warning("Skipping Meal entity without UID")
                continue
            }

            // Check if entity exists or create a new one
            let meal: Meal
            if let existingMeal = try meals.fetchUnique(withUID: uid) {
                meal = existingMeal
                self.logger.debug("Found existing Meal with UID: \(uid)")
            } else {
                guard let scalingFactor = data["scalingFactor"] as? Double,
                    let mealTypeRaw = data["mealType"] as? String,
                    let mealType = MealType(rawValue: mealTypeRaw)
                else {
                    self.logger.warning("Skipping Meal without required properties: \(uid)")
                    continue
                }

                meal = Meal(
                    scalingFactor: scalingFactor,
                    todoItem: nil,  // Will be reconciled below
                    recipe: nil,  // Will be reconciled below
                    mealType: mealType,
                    owner: nil  // Will be reconciled below
                )
                meal.uid = uid
                modelContext.insert(meal)
                // Built from a remote document, not from a local edit: nothing to push back.
                meal.markAsCreatedFromRemote(revision: SyncConflictResolution.revision(of: data))
                self.logger.debug("Created new Meal with UID: \(uid), type: \(mealType.rawValue)")
            }

            // Update properties
            let decision = meal.applyIfNewer(data)
            if decision == .ignore {
                self.logger.debug("Ignoring stale Meal document: \(uid)")
                continue
            }

            // Reconcile relationships
            reconcileRef(\.owner, of: meal, from: data, key: "ownerId", fetch: users.fetchUnique)
            reconcileRef(\.recipe, of: meal, from: data, key: "recipeId", fetch: recipes.fetchUnique)
            reconcileRef(
                \.todoItem, of: meal, from: data, key: "todoItemId", fetch: todoItems.fetchUnique)
            reconcileMany(
                \.shoppingListItems, of: meal, from: data, key: "shoppingListItemIds",
                fetchMany: shoppingItems.fetchMany)

            // The pending state is deliberately NOT cleared here. Only the push that
            // carried a revision may acknowledge it — see `SyncConflictResolution`.
            self.logger.debug("Successfully processed Meal: \(uid)")
        }
    }
}
