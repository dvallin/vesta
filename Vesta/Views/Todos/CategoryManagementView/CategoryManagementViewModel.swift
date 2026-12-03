import Foundation
import SwiftData
import SwiftUI
import os

@Observable class CategoryManagementViewModel {
    var modelContext: ModelContext?
    private var auth: UserAuthService?
    private var syncService: SyncService?
    private let logger = Logger(subsystem: "com.app.Vesta", category: "CategoryManagement")

    // UI State
    var categoryToEdit: TodoItemCategory?
    var newCategoryName: String = ""
    var showingEditAlert = false
    var showingDeleteAlert = false
    var showingCannotDeleteAlert = false
    var categoryToDelete: TodoItemCategory?

    func configureContext(
        _ context: ModelContext,
        auth: UserAuthService? = nil,
        syncService: SyncService? = nil
    ) {
        self.modelContext = context
        self.auth = auth
        self.syncService = syncService
    }

    func editCategory(_ category: TodoItemCategory, newName: String) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        category.name = trimmedName
        for item in category.todoItems {
            item.markAsDirty()
        }
        auth?.currentUser?.markAsDirty()

        if let context = modelContext {
            saveContext(context)
        }
    }

    func deleteCategory(_ category: TodoItemCategory) {
        guard let context = modelContext else { return }
        context.delete(category)
        auth?.currentUser?.markAsDirty()
        saveContext(context)
    }

    func deleteCategories(categories: [TodoItemCategory], at offsets: IndexSet) {
        guard let context = modelContext else { return }
        for index in offsets {
            let category = categories[index]
            if canDeleteCategory(category) {
                context.delete(category)
            }
        }
        auth?.currentUser?.markAsDirty()

        saveContext(context)
    }

    func showCannotDeleteAlert(category: TodoItemCategory) {
        // Set the categoryToDelete for reference but show can't delete alert instead
        self.categoryToDelete = category
        self.showingCannotDeleteAlert = true
    }

    func canDeleteCategory(_ category: TodoItemCategory) -> Bool {
        return category.todoItems.isEmpty
    }

    func toggleFreezable(category: TodoItemCategory, isFreezable: Bool) {
        guard let context = modelContext else { return }
        category.isFreezable = isFreezable
        auth?.currentUser?.markAsDirty()
        saveContext(context)
    }

    private func saveContext(_ context: ModelContext) {
        do {
            try context.save()
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
        } catch {
            logger.error("Failed to save context: \(error.localizedDescription)")
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .error)
        }
    }
}
