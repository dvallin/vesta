import Foundation
import SwiftData

@Model
class ShoppingListItem: SyncableEntity {
    @Attribute(.unique) var uid: String

    var name: String
    var quantity: Double?
    var unit: Unit?

    @Relationship(deleteRule: .noAction)
    var owner: User?

    var isShared: Bool = false
    var dirty: Bool = true

    var deletedAt: Date? = nil
    var expireAt: Date? = nil
    var lastDirtiedAt: Date? = nil
    var localRevision: Int = 0

    @Relationship(deleteRule: .nullify, inverse: \TodoItem.shoppingListItem)
    var todoItem: TodoItem?

    @Relationship(deleteRule: .nullify)
    var meals: [Meal]

    var isPurchased: Bool {
        // Orphaned legacy items must not remain stuck in the active shopping list.
        guard let todoItem = todoItem else { return true }
        return todoItem.isCompleted
    }

    init(
        name: String, quantity: Double? = nil, unit: Unit? = nil,
        todoItem: TodoItem?, owner: User?
    ) {
        self.uid = UUID().uuidString
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.todoItem = todoItem
        self.meals = []
        self.owner = owner
        self.isShared = owner?.shareShoppingItems ?? false
        self.dirty = true
    }

    func setQuantity(newQuantity: Double?, currentUser: User) {
        self.quantity = newQuantity
        self.markAsDirty()
    }

    func setUnit(newUnit: Unit?, currentUser: User) {
        self.unit = newUnit
        self.markAsDirty()
    }

    // MARK: - Soft Delete Operations

    func softDelete(currentUser: User) {
        guard self.deletedAt == nil else { return }

        self.deletedAt = Date()
        self.setExpiration()
        self.markAsDirty()
        self.todoItem?.softDelete(currentUser: currentUser)
    }

    func restore(currentUser: User) {
        // Early return if not soft deleted
        guard self.deletedAt != nil else { return }

        self.deletedAt = nil
        self.clearExpiration()
        self.markAsDirty()
        self.todoItem?.restore(currentUser: currentUser)
    }
}
