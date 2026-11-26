import SwiftData
import SwiftUI

@Observable class MealPlanViewModel {
    private var auth: UserAuthService?
    private var syncService: SyncService?
    private var modelContext: ModelContext?

    var selectedMeal: Meal?
    var isPresentingAddMealView = false
    var isPresentingShoppingListGenerator = false
    var toastMessages: [ToastMessage] = []
    var filterMode: MealPlanFilterMode = .all

    func configureContext(
        _ context: ModelContext, _ auth: UserAuthService, syncService: SyncService? = nil
    ) {
        self.modelContext = context
        self.auth = auth
        self.syncService = syncService
    }

    func activeMeals(from meals: [Meal]) -> [Meal] {
        return meals.filter { !$0.isDone }
    }

    func sortedMeals(from meals: [Meal]) -> [Meal] {
        return meals.sorted {
            let dateA = $0.todoItem?.dueDate ?? Date.distantFuture
            let dateB = $1.todoItem?.dueDate ?? Date.distantFuture
            if dateA != dateB {
                return dateA < dateB
            }
            let titleA = $0.recipe?.title ?? ""
            let titleB = $1.recipe?.title ?? ""
            return titleA.localizedCaseInsensitiveCompare(titleB) == .orderedAscending
        }
    }

    func activeSortedMeals(from meals: [Meal]) -> [Meal] {
        return sortedMeals(from: activeMeals(from: meals))
    }

    func filteredMeals(from meals: [Meal]) -> [Meal] {
        let calendar = Calendar.current
        let now = Date()

        let filteredMeals: [Meal]

        switch filterMode {
        case .all:
            filteredMeals = activeMeals(from: meals)

        case .currentWeek:
            let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
            let endOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.end ?? now
            filteredMeals = meals.filter { meal in
                guard let dueDate = meal.todoItem?.dueDate else { return false }
                return dueDate >= startOfWeek && dueDate < endOfWeek
            }

        case .lastWeek:
            let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: now) ?? now
            let startOfLastWeek =
                calendar.dateInterval(of: .weekOfYear, for: lastWeek)?.start ?? now
            let endOfLastWeek = calendar.dateInterval(of: .weekOfYear, for: lastWeek)?.end ?? now
            filteredMeals = meals.filter { meal in
                guard let dueDate = meal.todoItem?.dueDate else { return false }
                return dueDate >= startOfLastWeek && dueDate < endOfLastWeek
            }

        case .nextWeek:
            let nextWeek = calendar.date(byAdding: .weekOfYear, value: 1, to: now) ?? now
            let startOfNextWeek =
                calendar.dateInterval(of: .weekOfYear, for: nextWeek)?.start ?? now
            let endOfNextWeek = calendar.dateInterval(of: .weekOfYear, for: nextWeek)?.end ?? now
            filteredMeals = meals.filter { meal in
                guard let dueDate = meal.todoItem?.dueDate else { return false }
                return dueDate >= startOfNextWeek && dueDate < endOfNextWeek
            }
        }

        return sortedMeals(from: filteredMeals)
    }

    func groupMealsByDay(_ meals: [Meal]) -> (undated: [Meal], dated: [Date: [Meal]]) {
        let calendar = Calendar.current
        var undated: [Meal] = []
        var dated: [Date: [Meal]] = [:]
        for meal in meals {
            guard let dueDate = meal.todoItem?.dueDate else {
                undated.append(meal)
                continue
            }
            dated[calendar.startOfDay(for: dueDate), default: []].append(meal)
        }
        return (undated, dated)
    }

    func datesInFilterRange() -> [Date] {
        let calendar = Calendar.current
        let now = Date()

        let dateRange: (start: Date, end: Date)?

        switch filterMode {
        case .all:
            // For "all" mode, we don't show empty days
            return []

        case .currentWeek:
            if let interval = calendar.dateInterval(of: .weekOfYear, for: now) {
                dateRange = (interval.start, interval.end)
            } else {
                dateRange = nil
            }

        case .lastWeek:
            let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: now) ?? now
            if let interval = calendar.dateInterval(of: .weekOfYear, for: lastWeek) {
                dateRange = (interval.start, interval.end)
            } else {
                dateRange = nil
            }

        case .nextWeek:
            let nextWeek = calendar.date(byAdding: .weekOfYear, value: 1, to: now) ?? now
            if let interval = calendar.dateInterval(of: .weekOfYear, for: nextWeek) {
                dateRange = (interval.start, interval.end)
            } else {
                dateRange = nil
            }
        }

        guard let range = dateRange else { return [] }

        var dates: [Date] = []
        var current = range.start
        while current < range.end {
            dates.append(current)
            current = calendar.date(byAdding: .day, value: 1, to: current) ?? range.end
        }
        return dates
    }

    /// Groups meals by day, returning an array of (Date, [Meal]) tuples sorted by date
    func mealsGroupedByDay(from meals: [Meal]) -> [(date: Date, meals: [Meal])] {
        let calendar = Calendar.current

        // Group meals by the start of their due date
        var grouped: [Date: [Meal]] = [:]

        for meal in meals {
            guard let dueDate = meal.todoItem?.dueDate else { continue }
            let startOfDay = calendar.startOfDay(for: dueDate)
            grouped[startOfDay, default: []].append(meal)
        }

        // Sort each group by meal time, then return sorted by date
        return grouped.map { (date: $0.key, meals: sortedMeals(from: $0.value)) }
            .sorted { $0.date < $1.date }
    }

    func selectMeal(_ meal: Meal) {
        selectedMeal = meal
    }

    func nextUpcomingMeal(meals: [Meal]) -> Meal? {
        let now = Date()
        return meals.filter { meal in
            guard let dueDate = meal.todoItem?.dueDate else { return false }
            return dueDate > now
        }.min { a, b in
            guard let dateA = a.todoItem?.dueDate, let dateB = b.todoItem?.dueDate else {
                return false
            }
            return dateA < dateB
        }
    }

    func presentAddMealView() {
        HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
        isPresentingAddMealView = true
    }

    func deleteMeal(_ meal: Meal, undoAction: @escaping (Meal, UUID) -> Void) {
        guard let currentUser = auth?.currentUser else { return }

        if let todoItem = meal.todoItem {
            NotificationManager.shared.cancelNotification(for: todoItem)
        }

        meal.todoItem?.softDelete(currentUser: currentUser)

        if saveContext() {
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .heavy)

            let id = UUID()
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "%@ deleted", comment: "Toast message for deleting meal"),
                    meal.recipe?.title ?? "Meal"
                ),
                undoAction: {
                    undoAction(meal, id)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    func markMealAsDone(_ meal: Meal) {
        guard let currentUser = auth?.currentUser,
            let todoItem = meal.todoItem
        else { return }

        todoItem.markAsDone(currentUser: currentUser)

        if saveContext() {
            NotificationManager.shared.scheduleNotification(for: todoItem)
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)

            let id = UUID()
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "%@ marked as done", comment: "Toast message for marking meal as done"),
                    meal.recipe?.title ?? "Meal"
                ),
                undoAction: { [weak self] in
                    self?.undoMealCompletion(meal, id: id)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    func undoMealDeletion(_ meal: Meal, id: UUID) {
        guard let currentUser = auth?.currentUser else { return }

        // Undo deletion
        meal.restore(currentUser: currentUser)

        if let todoItem = meal.todoItem {
            NotificationManager.shared.scheduleNotification(for: todoItem)
        }

        toastMessages.removeAll { $0.id == id }

        if saveContext() {
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
        }
    }

    func undoMealCompletion(_ meal: Meal, id: UUID) {
        // Undo completion
        if let todoItem = meal.todoItem {
            todoItem.undoLastEvent()
            NotificationManager.shared.scheduleNotification(for: todoItem)
        }

        toastMessages.removeAll { $0.id == id }

        if saveContext() {
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
        }
    }

    private func saveContext() -> Bool {
        do {
            try modelContext?.save()
            return true
        } catch {
            return false
        }
    }
}
