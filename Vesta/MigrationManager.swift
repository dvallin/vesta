import SwiftData
import SwiftUI
import UserNotifications
import os

struct MigrationManager {
    private static let logger = Logger(subsystem: "com.app.Vesta", category: "MigrationManager")

    static func migrate(in context: ModelContext, currentUser: User) {
        reconcileLinkedDeletionStates(in: context, currentUser: currentUser)
        #if DEBUG
            validateRelationshipIntegrity(in: context)
        #endif
        refreshAllNotifications(in: context)
        backfillCachedRecipeTitles(in: context)
    }

    /// Keeps linked todo and child entities in the same trash state. The child's
    /// visibility is authoritative when older undo/restore paths left them mismatched.
    static func reconcileLinkedDeletionStates(in context: ModelContext, currentUser: User) {
        do {
            var repairedCount = 0
            let meals = try context.fetch(FetchDescriptor<Meal>())
            for meal in meals {
                if reconcileDeletionState(of: meal, currentUser: currentUser) {
                    repairedCount += 1
                }
            }

            let shoppingItems = try context.fetch(FetchDescriptor<ShoppingListItem>())
            for item in shoppingItems {
                if reconcileDeletionState(of: item, currentUser: currentUser) {
                    repairedCount += 1
                }
            }

            if repairedCount > 0 {
                try context.save()
                logger.info("Reconciled deletion state for \(repairedCount) linked entity pairs")
            }
        } catch {
            logger.error("Failed to reconcile linked deletion states: \(error.localizedDescription)")
        }
    }

    private static func reconcileDeletionState(
        of child: SyncableEntity, currentUser: User
    ) -> Bool {
        let todoItem: TodoItem?
        switch child {
        case let meal as Meal:
            todoItem = meal.todoItem
        case let shoppingItem as ShoppingListItem:
            todoItem = shoppingItem.todoItem
        default:
            return false
        }

        guard let todoItem = todoItem else { return false }
        if child.deletedAt == nil && todoItem.deletedAt != nil {
            todoItem.restore(currentUser: currentUser)
            return true
        }
        if child.deletedAt != nil && todoItem.deletedAt == nil {
            todoItem.softDelete(currentUser: currentUser)
            return true
        }
        return false
    }
    
    /// Backfills cachedRecipeTitle for existing meals that don't have it yet
    static func backfillCachedRecipeTitles(in context: ModelContext) {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let descriptor = FetchDescriptor<Meal>()
        
        do {
            let allMeals = try context.fetch(descriptor)
            let meals = allMeals.filter { $0.cachedRecipeTitle == nil }
            var updatedCount = 0
            for meal in meals {
                if let recipe = meal.recipe {
                    meal.cachedRecipeTitle = recipe.title
                    updatedCount += 1
                }
            }
            if updatedCount > 0 {
                try context.save()
                logger.info("Backfilled cachedRecipeTitle for \(updatedCount) meals")
            }
        } catch {
            logger.error("Failed to backfill cached recipe titles: \(error.localizedDescription)")
        }
    }

    static func refreshAllNotifications(in context: ModelContext) {
        // Remove all pending notifications and re-schedule from current data
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()

        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let descriptor = FetchDescriptor<TodoItem>()
        do {
            let allTodoItems = try context.fetch(descriptor)
            let todoItems = allTodoItems.filter { !$0.isCompleted && $0.deletedAt == nil }
            for item in todoItems {
                // Maintenance path: never trigger the permission prompt here.
                NotificationManager.shared.scheduleNotification(for: item, promptIfNeeded: false)
            }
            logger.info("Refreshed notifications for \(todoItems.count) active todo items")
        } catch {
            logger.error("Error refreshing notifications: \(error.localizedDescription)")
        }
    }

    #if DEBUG
    static func validateRelationshipIntegrity(in context: ModelContext) {
        logger.debug("Starting relationship integrity validation...")

        validateTodoItemRelationships(in: context)
        validateMealRelationships(in: context)
        validateShoppingListItemRelationships(in: context)
        validateRecipeRelationships(in: context)

        logger.debug("Relationship integrity validation completed")
    }

    static func validateTodoItemRelationships(in context: ModelContext) {
        let todoDescriptor = FetchDescriptor<TodoItem>()
        do {
            let todoItems = try context.fetch(todoDescriptor)

            for todoItem in todoItems {
                if let meal = todoItem.meal {
                    if meal.todoItem != todoItem {
                        logger.warning("Meal \(meal.uid) has incorrect todoItem back-reference")
                    }
                }
                if let shoppingListItem = todoItem.shoppingListItem {
                    if shoppingListItem.todoItem != todoItem {
                        logger.warning(
                            "ShoppingListItem \(shoppingListItem.uid) has incorrect todoItem back-reference"
                        )
                    }
                }
            }

        } catch {
            logger.error("Error validating TodoItem relationships: \(error.localizedDescription)")
        }
    }

    static func validateMealRelationships(in context: ModelContext) {
        let mealDescriptor = FetchDescriptor<Meal>()
        do {
            let meals = try context.fetch(mealDescriptor)

            for meal in meals {
                if let todoItem = meal.todoItem {
                    if todoItem.meal != meal {
                        logger.warning("TodoItem \(todoItem.uid) has incorrect meal back-reference")
                    }
                }
                if let recipe = meal.recipe {
                    if !recipe.meals.contains(where: { $0 === meal }) {
                        logger.warning(
                            "Recipe \(recipe.uid) doesn't contain meal \(meal.uid) in its meals array"
                        )
                    }
                }
                for shoppingListItem in meal.shoppingListItems {
                    if !shoppingListItem.meals.contains(where: { $0 === meal }) {
                        logger.warning(
                            "ShoppingListItem \(shoppingListItem.uid) doesn't contain meal \(meal.uid)"
                        )
                    }
                }
            }

        } catch {
            logger.error("Error validating Meal relationships: \(error.localizedDescription)")
        }
    }

    static func validateShoppingListItemRelationships(in context: ModelContext) {
        let shoppingDescriptor = FetchDescriptor<ShoppingListItem>()
        do {
            let shoppingListItems = try context.fetch(shoppingDescriptor)

            for shoppingListItem in shoppingListItems {
                if let todoItem = shoppingListItem.todoItem {
                    if todoItem.shoppingListItem != shoppingListItem {
                        logger.warning(
                            "TodoItem \(todoItem.uid) has incorrect shoppingListItem back-reference"
                        )
                    }
                }

                for meal in shoppingListItem.meals {
                    if !meal.shoppingListItems.contains(where: { $0 === shoppingListItem }) {
                        logger.warning(
                            "Meal \(meal.uid) doesn't contain shoppingListItem \(shoppingListItem.uid)"
                        )
                    }
                }
            }

        } catch {
            logger.error("Error validating ShoppingListItem relationships: \(error.localizedDescription)")
        }
    }

    static func validateRecipeRelationships(in context: ModelContext) {
        let recipeDescriptor = FetchDescriptor<Recipe>()
        do {
            let recipes = try context.fetch(recipeDescriptor)

            for recipe in recipes {
                for meal in recipe.meals {
                    if meal.recipe != recipe {
                        logger.warning("Meal \(meal.uid) has incorrect recipe back-reference")
                    }
                }
                for ingredient in recipe.ingredients {
                    if ingredient.recipe != recipe {
                        logger.warning(
                            "Ingredient \(ingredient.name) has incorrect recipe back-reference"
                        )
                    }
                }
                for step in recipe.steps {
                    if step.recipe != recipe {
                        logger.warning(
                            "RecipeStep \(step.instruction) has incorrect recipe back-reference"
                        )
                    }
                }
            }
        } catch {
            logger.error("Error validating Recipe relationships: \(error.localizedDescription)")
        }
    }
    #endif
}
