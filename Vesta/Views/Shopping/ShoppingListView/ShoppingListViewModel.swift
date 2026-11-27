import SwiftData
import SwiftUI

@Observable class ShoppingListViewModel {
    private var modelContext: ModelContext?
    private var auth: UserAuthService?
    private var syncService: SyncService?

    var toastMessages: [ToastMessage] = []

    var showPurchased: Bool = false

    var selectedShoppingItem: ShoppingListItem? = nil

    var isPresentingAddShoppingItemView = false

    init(showPurchased: Bool = false) {
        self.showPurchased = showPurchased
    }

    func configureContext(
        _ context: ModelContext, _ auth: UserAuthService,
        _ syncService: SyncService
    ) {
        self.modelContext = context
        self.auth = auth
        self.syncService = syncService
    }

    func saveContext() -> Bool {
        guard let modelContext = modelContext else { return false }
        do {
            try modelContext.save()
            return true
        } catch {
            return false
        }
    }

    func togglePurchased(
        _ item: ShoppingListItem, undoAction: @escaping (ShoppingListItem, UUID) -> Void
    ) {
        guard let currentUser = auth?.currentUser else { return }
        guard let todoItem = item.todoItem else { return }
        todoItem.markAsDone(currentUser: currentUser)

        if saveContext() {
            HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
            Task { await syncService?.pushLocalChanges() }

            let id = UUID()
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "%@ marked as %@",
                        comment: "Toast message for marking item as purchased/not purchased"
                    ),
                    item.name,
                    item.isPurchased
                        ? NSLocalizedString("purchased", comment: "Purchased status")
                        : NSLocalizedString("not purchased", comment: "Not purchased status")
                ),
                undoAction: {
                    undoAction(item, id)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    func undoTogglePurchased(_ item: ShoppingListItem, id: UUID) {
        guard let currentUser = auth?.currentUser else { return }
        guard let todoItem = item.todoItem else { return }

        todoItem.setIsCompleted(isCompleted: false, currentUser: currentUser)
        if saveContext() {
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
            Task { await syncService?.pushLocalChanges() }
            toastMessages.removeAll { $0.id == id }
        }
    }

    func deleteItem(
        _ item: ShoppingListItem, undoAction: @escaping (ShoppingListItem, UUID) -> Void
    ) {
        guard let currentUser = auth?.currentUser else { return }
        item.todoItem?.softDelete(currentUser: currentUser)

        if saveContext() {
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .heavy)

            let id = UUID()
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "%@ deleted", comment: "Toast message for deleting shopping item"),
                    item.name
                ),
                undoAction: {
                    undoAction(item, id)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    func undoDeleteItem(_ item: ShoppingListItem, id: UUID) {
        guard let currentUser = auth?.currentUser else { return }
        item.restore(currentUser: currentUser)
        toastMessages.removeAll { $0.id == id }

        if saveContext() {
            HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
            Task { await syncService?.pushLocalChanges() }
        }
    }

    func filterItems(shoppingItems: [ShoppingListItem]) -> [ShoppingListItem] {
        return shoppingItems.filter { item in
            let matchesPurchased = showPurchased || !item.isPurchased

            return matchesPurchased
        }
        .sorted { first, second in
            // First sort by purchased status (non-purchased first)
            if first.isPurchased != second.isPurchased {
                return !first.isPurchased
            }

            // Then sort by due date if available
            if let firstDate = first.todoItem?.dueDate,
                let secondDate = second.todoItem?.dueDate
            {
                return firstDate < secondDate
            } else if first.todoItem?.dueDate != nil {
                return true
            } else if second.todoItem?.dueDate != nil {
                return false
            }

            // Finally sort by name
            return first.name < second.name
        }
    }
}
