import Foundation
import OSLog
import SwiftData

class UserEntityProcessor: BaseEntityProcessor, EntityProcessor {
    var users: UserService
    var todoItemCategories: TodoItemCategoryService

    init(
        modelContext: ModelContext,
        logger: Logger,
        users: UserService,
        todoItemCategories: TodoItemCategoryService? = nil
    ) {
        self.users = users
        self.todoItemCategories =
            todoItemCategories ?? TodoItemCategoryService(modelContext: modelContext)
        super.init(modelContext: modelContext, logger: logger)
    }

    @MainActor
    func process(entities: [[String: Any]]) async throws {
        self.logger.info("Processing \(entities.count) User entities")

        for data in entities {
            guard let uid = data["uid"] as? String else {
                self.logger.warning("Skipping User entity without UID")
                continue
            }

            // Check if entity exists or create a new one
            let user: User
            if let existingUser = try users.fetchUnique(withUID: uid) {
                user = existingUser
                self.logger.debug("Found existing User with UID: \(uid)")
            } else {
                // For new users, we need just the UID - the rest will be updated
                user = User(uid: uid)
                modelContext.insert(user)
                // Built from a remote document, not from a local edit: nothing to push back.
                user.markAsCreatedFromRemote(revision: SyncConflictResolution.revision(of: data))
                self.logger.debug("Created new User with UID: \(uid)")
            }

            // Update properties
            let decision = user.applyIfNewer(data)
            if decision == .ignore {
                self.logger.debug("Ignoring stale User document: \(uid)")
                continue
            }

            // Owner — self-ownership (ownerId == uid) resolves naturally because
            // the user was inserted above and is fetchable by its own UID.
            reconcileRef(\.owner, of: user, from: data, key: "ownerId", fetch: users.fetchUnique)

            reconcileMany(\.friends, of: user, from: data, key: "friendIds", fetchMany: users.fetchMany)

            // Reconcile category metadata (color, isFreezable) before resolving shared categories
            if let categoriesDTOs = data["categories"] as? [[String: Any]] {
                todoItemCategories.reconcileCategories(from: categoriesDTOs)
            } else if let sharedCategoriesDTOs = data["sharedCategories"] as? [[String: Any]] {
                todoItemCategories.reconcileCategories(from: sharedCategoriesDTOs)
            }

            // Reconcile shared todo item categories by name
            if let sharedCategoryNames = data["shareTodoItemCategoryNames"] as? [String] {
                user.shareTodoItemCategories = sharedCategoryNames.compactMap { name in
                    todoItemCategories.fetchOrCreate(named: name)
                }
            }

            // If this User document belongs to a friend (not the primary signed-in user
            // when they have sharing preferences in the payload), prune any locally cached
            // entities owned by this user that are no longer shared according to their
            // updated sharing preferences. This handles unsharing without needing an
            // unfiltered full-collection snapshot listener on the friend's entities.
            let hasSharingPreferenceKeys =
                data.keys.contains("shareMeals")
                || data.keys.contains("shareShoppingItems")
                || data.keys.contains("shareTodoItemCategoryNames")
            if hasSharingPreferenceKeys {
                pruneUnsharedEntitiesOwnedByFriend(user)
            }

            // The pending state is deliberately NOT cleared here. Only the push that
            // carried a revision may acknowledge it — see `SyncConflictResolution`.
            self.logger.debug("Successfully processed User: \(uid)")
        }
    }

    /// Removes locally cached entities owned by a friend that no longer match that friend's
    /// sharing preferences (`shareMeals`, `shareShoppingItems`, `shareTodoItemCategories`).
    /// Never deletes entities owned by the signed-in user (`user.dirty` or own user).
    @MainActor
    private func pruneUnsharedEntitiesOwnedByFriend(_ user: User) {
        // Only prune for friend users (a friend's entities are foreign copies; our own
        // entities are never pruned). A friend user is one that appears in another local
        // user's `friends` list and has no outgoing/incoming invites or self-dirty edits.
        let allUsers = (try? users.fetchAll()) ?? []
        let isFriendOfLocalUser = allUsers.contains { other in
            other.uid != user.uid && other.friends.contains(where: { $0.uid == user.uid })
        }
        guard isFriendOfLocalUser else { return }

        let shareMeals = user.shareMeals ?? false
        let shareShopping = user.shareShoppingItems ?? false
        let sharedCategoryNames = Set(user.shareTodoItemCategories.map(\.name))

        if !shareMeals {
            if let meals = try? MealService(modelContext: modelContext).fetchByOwnerId(user.uid) {
                for meal in meals { modelContext.delete(meal) }
            }
            if let recipes = try? RecipeService(modelContext: modelContext).fetchByOwnerId(user.uid)
            {
                for recipe in recipes { modelContext.delete(recipe) }
            }
        }

        if !shareShopping {
            if let shopping = try? ShoppingListItemService(modelContext: modelContext)
                .fetchByOwnerId(user.uid)
            {
                for item in shopping { modelContext.delete(item) }
            }
        }

        if let todos = try? TodoItemService(modelContext: modelContext).fetchByOwnerId(user.uid) {
            for todo in todos {
                let categoryShared =
                    todo.category != nil && sharedCategoryNames.contains(todo.category!.name)
                let mealShared = todo.meal != nil && shareMeals
                let shoppingShared = todo.shoppingListItem != nil && shareShopping
                if !(categoryShared || mealShared || shoppingShared) {
                    modelContext.delete(todo)
                }
            }
        }
    }
}
