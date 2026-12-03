import Foundation
import OSLog
import SwiftData

class RecipeEntityProcessor: BaseEntityProcessor, EntityProcessor {
    var recipes: RecipeService
    var users: UserService
    var meals: MealService

    init(
        modelContext: ModelContext,
        logger: Logger,
        recipes: RecipeService,
        users: UserService,
        meals: MealService
    ) {
        self.recipes = recipes
        self.users = users
        self.meals = meals
        super.init(modelContext: modelContext, logger: logger)
    }

    @MainActor
    func process(entities: [[String: Any]]) async throws {
        self.logger.info("Processing \(entities.count) Recipe entities")

        for data in entities {
            guard let uid = data["uid"] as? String else {
                self.logger.warning("Skipping Recipe entity without UID")
                continue
            }

            // Check if entity exists or create a new one
            let recipe: Recipe
            if let existingRecipe = try recipes.fetchUnique(withUID: uid) {
                recipe = existingRecipe
                self.logger.debug("Found existing Recipe with UID: \(uid)")
            } else {
                guard let title = data["title"] as? String,
                    let details = data["details"] as? String
                else {
                    self.logger.warning("Skipping Recipe without required title or details: \(uid)")
                    continue
                }

                recipe = Recipe(
                    title: title,
                    details: details,
                    owner: nil  // Will be reconciled below
                )
                recipe.uid = uid
                modelContext.insert(recipe)
                // Built from a remote document, not from a local edit: nothing to push back.
                recipe.markAsCreatedFromRemote(revision: SyncConflictResolution.revision(of: data))
                self.logger.debug("Created new Recipe with UID: \(uid), title: \(title)")
            }

            // Update properties
            let decision = recipe.applyIfNewer(data)
            if decision == .ignore {
                self.logger.debug("Ignoring stale Recipe document: \(uid)")
                continue
            }

            // Reconcile relationships
            reconcileRef(\.owner, of: recipe, from: data, key: "ownerId", fetch: users.fetchUnique)
            reconcileMany(\.meals, of: recipe, from: data, key: "mealIds", fetchMany: meals.fetchMany)

            // The pending state is deliberately NOT cleared here. Only the push that
            // carried a revision may acknowledge it — see `SyncConflictResolution`.
            self.logger.debug("Successfully processed Recipe: \(uid)")
        }
    }
}
