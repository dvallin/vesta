import Foundation
import OSLog
import SwiftData

class TodoItemEntityProcessor: BaseEntityProcessor, EntityProcessor {
    var todoItems: TodoItemService
    var users: UserService
    var meals: MealService
    var shoppingItems: ShoppingListItemService
    var todoItemCategories: TodoItemCategoryService

    init(
        modelContext: ModelContext,
        logger: Logger,
        todoItems: TodoItemService,
        users: UserService,
        meals: MealService,
        shoppingItems: ShoppingListItemService,
        todoItemCategories: TodoItemCategoryService
    ) {
        self.todoItems = todoItems
        self.users = users
        self.meals = meals
        self.shoppingItems = shoppingItems
        self.todoItemCategories = todoItemCategories
        super.init(modelContext: modelContext, logger: logger)
    }

    @MainActor
    func process(entities: [[String: Any]]) async throws {
        self.logger.info("Processing \(entities.count) TodoItem entities")

        for data in entities {
            guard let uid = data["uid"] as? String else {
                self.logger.warning("Skipping TodoItem entity without UID")
                continue
            }

            // Check if entity exists or create a new one
            let todoItem: TodoItem
            if let existingTodoItem = try todoItems.fetchUnique(withUID: uid) {
                todoItem = existingTodoItem
                self.logger.debug("Found existing TodoItem with UID: \(uid)")
            } else {
                guard let title = data["title"] as? String,
                    let details = data["details"] as? String
                else {
                    self.logger.warning(
                        "Skipping TodoItem without required title or details: \(uid)")
                    continue
                }

                todoItem = TodoItem(title: title, details: details, owner: nil)
                todoItem.uid = uid
                modelContext.insert(todoItem)
                // Built from a remote document, not from a local edit: nothing to push back.
                todoItem.markAsCreatedFromRemote(revision: SyncConflictResolution.revision(of: data))
                self.logger.debug("Created new TodoItem with UID: \(uid), title: \(title)")
            }

            // Update properties, but only if this document is newer than what we have
            // written locally, and never as a side effect of clearing the pending state.
            let decision = todoItem.applyIfNewer(data)
            if decision == .ignore {
                self.logger.debug("Ignoring stale TodoItem document: \(uid)")
                continue
            }

            // Reconcile relationships
            reconcileRef(\.owner, of: todoItem, from: data, key: "ownerId", fetch: users.fetchUnique)
            reconcileRef(\.meal, of: todoItem, from: data, key: "mealId", fetch: meals.fetchUnique)
            reconcileRef(
                \.shoppingListItem, of: todoItem, from: data, key: "shoppingListItemId",
                fetch: shoppingItems.fetchUnique)

            // Category is matched by name, not UID, so it doesn't fit reconcileRef —
            // but the same convention applies: absent → preserve, null/empty → clear.
            if data.keys.contains("categoryName") {
                if let categoryName = data["categoryName"] as? String, !categoryName.isEmpty {
                    if categoryName != todoItem.category?.name {
                        todoItem.category = todoItemCategories.fetchOrCreate(named: categoryName)
                    }
                } else {
                    todoItem.category = nil
                }
            }

            // The pending state is deliberately NOT cleared here. Only the push that
            // carried a revision may acknowledge it — see `SyncConflictResolution`.
            self.logger.debug("Successfully processed TodoItem: \(uid)")
        }
    }
}
