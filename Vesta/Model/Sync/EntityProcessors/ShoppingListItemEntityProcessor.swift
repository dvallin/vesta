import Foundation
import OSLog
import SwiftData

class ShoppingListItemEntityProcessor: BaseEntityProcessor, EntityProcessor {
    var shoppingItems: ShoppingListItemService
    var users: UserService
    var todoItems: TodoItemService
    var meals: MealService

    init(
        modelContext: ModelContext,
        logger: Logger,
        shoppingItems: ShoppingListItemService,
        users: UserService,
        todoItems: TodoItemService,
        meals: MealService
    ) {
        self.shoppingItems = shoppingItems
        self.users = users
        self.todoItems = todoItems
        self.meals = meals
        super.init(modelContext: modelContext, logger: logger)
    }

    @MainActor
    func process(entities: [[String: Any]]) async throws {
        self.logger.info("Processing \(entities.count) ShoppingListItem entities")

        for data in entities {
            guard let uid = data["uid"] as? String else {
                self.logger.warning("Skipping ShoppingListItem entity without UID")
                continue
            }

            // Check if entity exists or create a new one
            let shoppingListItem: ShoppingListItem
            if let existingItem = try shoppingItems.fetchUnique(withUID: uid) {
                shoppingListItem = existingItem
                self.logger.debug("Found existing ShoppingListItem with UID: \(uid)")
            } else {
                guard let name = data["name"] as? String else {
                    self.logger.warning("Skipping ShoppingListItem without required name: \(uid)")
                    continue
                }

                shoppingListItem = ShoppingListItem(
                    name: name,
                    quantity: nil,  // Will be updated from data
                    unit: nil,  // Will be updated from data
                    todoItem: nil,  // Will be reconciled below
                    owner: nil  // Will be reconciled below
                )
                shoppingListItem.uid = uid
                modelContext.insert(shoppingListItem)
                // Built from a remote document, not from a local edit: nothing to push back.
                shoppingListItem.markAsCreatedFromRemote(revision: SyncConflictResolution.revision(of: data))
                self.logger.debug("Created new ShoppingListItem with UID: \(uid), name: \(name)")
            }

            // Update properties
            let decision = shoppingListItem.applyIfNewer(data)
            if decision == .ignore {
                self.logger.debug("Ignoring stale ShoppingListItem document: \(uid)")
                continue
            }

            // Reconcile relationships
            reconcileRef(\.owner, of: shoppingListItem, from: data, key: "ownerId", fetch: users.fetchUnique)
            reconcileRef(
                \.todoItem, of: shoppingListItem, from: data, key: "todoItemId",
                fetch: todoItems.fetchUnique)
            reconcileMany(
                \.meals, of: shoppingListItem, from: data, key: "mealIds",
                fetchMany: meals.fetchMany)

            // The pending state is deliberately NOT cleared here. Only the push that
            // carried a revision may acknowledge it — see `SyncConflictResolution`.
            self.logger.debug("Successfully processed ShoppingListItem: \(uid)")
        }
    }
}
