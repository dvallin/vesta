import SwiftData
import SwiftUI

@Observable class MealDetailViewModel {
    private var auth: UserAuthService?
    private var syncService: SyncService?
    private var dismiss: DismissAction?
    private var modelContext: ModelContext?

    var meal: Meal

    init(meal: Meal) {
        self.meal = meal
    }

    func configureEnvironment(
        _ context: ModelContext,
        _ dismiss: DismissAction,
        _ auth: UserAuthService,
        syncService: SyncService? = nil
    ) {
        self.modelContext = context
        self.auth = auth
        self.syncService = syncService
        self.dismiss = dismiss
    }

    func save() {
        do {
            try modelContext?.save()
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)

            dismiss?()

            guard let item = meal.todoItem else { return }
            NotificationManager.shared.scheduleNotification(for: item)
        } catch {
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .error)
        }
    }

    @MainActor
    func cancel() {
        modelContext?.rollback()
        dismiss?()
    }

    func updateTodoItemDueDate(for mealType: MealType) {
        guard let currentUser = auth?.currentUser else { return }
        meal.updateTodoItemDueDate(for: mealType, currentUser: currentUser)
    }

    func setDueDate(_ date: Date) {
        guard let currentUser = auth?.currentUser else { return }
        meal.updateTodoItemDueDate(for: meal.mealType, on: date, currentUser: currentUser)
    }

    func setMealType(_ mealType: MealType) {
        guard let currentUser = auth?.currentUser else { return }
        meal.setMealType(mealType, currentUser: currentUser)
    }

    func setScalingFactor(_ newValue: Double) {
        guard let currentUser = auth?.currentUser else { return }
        meal.setScalingFactor(newValue, currentUser: currentUser)
    }

    func removeDueDate() {
        guard let currentUser = auth?.currentUser else { return }
        meal.removeDueDate(currentUser: currentUser)
    }
}
