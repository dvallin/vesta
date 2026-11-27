import SwiftData
import SwiftUI

enum FilterMode: String, CaseIterable {
    case all
    case todayAndOverdue
    case next3Days
    case noDueDate
    case completed

    var displayName: String {
        switch self {
        case .all:
            return String(localized: "todos.filter-mode.all")
        case .todayAndOverdue:
            return String(localized: "todos.filter-mode.today")
        case .next3Days:
            return String(localized: "todos.filter-mode.next-three")
        case .noDueDate:
            return String(localized: "todos.filter-mode.no-due-date")
        case .completed:
            return String(localized: "todos.filter-mode.completed")
        }
    }

    /// Whether new tasks created in this mode should default to today's date.
    var presetsTodayDueDate: Bool {
        self == .todayAndOverdue
    }

    /// Whether the overdue banner offers the bulk reschedule action directly.
    /// Only the default view surfaces overdue tasks in the list.
    var showsRescheduleAction: Bool {
        self == .todayAndOverdue
    }
}

@Observable class TodoListViewModel {
    private var modelContext: ModelContext?
    private var categoryService: TodoItemCategoryService?
    private var auth: UserAuthService?
    private var syncService: SyncService?

    /// The reference "now" for all date-dependent list logic (today / overdue
    /// / next-3-days membership, row overdue color, reschedule banner).
    ///
    /// It is observable and read by `filterItems` / `hasRescheduleOverdueTasks`
    /// (and by the rows via `item.isOverdue(referenceDate:)`), so bumping it
    /// re-renders those views. That is what keeps the list correct after a
    /// warm resume or a midnight rollover: SwiftUI cannot observe `Date()`,
    /// so without this bump the views keep showing the stale evaluation from
    /// before the app was backgrounded.
    var currentDay: Date = Date()
    var toastMessages: [ToastMessage] = []

    var filterMode: FilterMode = .todayAndOverdue
    var selectedPriority: Int? = nil
    var selectedCategory: TodoItemCategory? = nil
    var showNoCategory: Bool = false
    var searchText: String = ""

    var selectedTodoItem: TodoItem? = nil

    // Individual reschedule flow state
    var rescheduleTarget: TodoItem? = nil
    var customRescheduleItem: TodoItem? = nil
    var customRescheduleDate: Date = DateUtils.tomorrow()

    var isPresentingAddTodoItemView = false
    var isPresentingCategoryManagementView = false

    func configureContext(
        _ context: ModelContext, _ auth: UserAuthService,
        _ syncService: SyncService
    ) {
        self.modelContext = context
        self.categoryService = TodoItemCategoryService(modelContext: context)
        self.auth = auth
        self.syncService = syncService
    }

    func fetchCategories() -> [TodoItemCategory] {
        return categoryService?.fetchAllCategories() ?? []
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

    func reset() {
        currentDay = Date()
        filterMode = .todayAndOverdue
        selectedPriority = nil
        selectedCategory = nil
        showNoCategory = false
        searchText = ""
    }

    /// Re-anchors the reference day (see `currentDay`). Call when the app
    /// becomes active and on significant time changes (midnight); bumping
    /// this observable property is what invalidates the date-dependent views.
    func updateCurrentDay() {
        currentDay = Date()
    }

    func markAsDone(_ item: TodoItem, undoAction: @escaping (TodoItem, UUID) -> Void) {
        guard let currentUser = auth?.currentUser else { return }
        item.markAsDone(currentUser: currentUser)

        if saveContext() {
            NotificationManager.shared.scheduleNotification(for: item)

            Task { await syncService?.pushLocalChanges() }

            // Streak-aware haptic feedback
            let streak = item.currentStreak
            if streak > 0 && item.isPersonalBest && streak >= 7 {
                // Major milestone: double tap for "leveling up" feel
                HapticFeedbackManager.shared.generateImpactFeedback(style: .heavy)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    HapticFeedbackManager.shared.generateImpactFeedback(style: .heavy)
                }
            } else if streak > 0
                && (streak == 3 || streak == 7 || streak == 14 || streak == 21 || streak % 10 == 0)
            {
                // Milestone streaks: strong single tap
                HapticFeedbackManager.shared.generateImpactFeedback(style: .heavy)
            } else {
                HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
            }

            let id = UUID()
            let streakText = streak > 0 ? " \u{1F525} \(streak)" : ""
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "%@ marked as done", comment: "Toast message for marking todo as done"),
                    item.title
                ) + streakText,
                undoAction: {
                    undoAction(item, id)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    func skip(_ item: TodoItem, undoAction: @escaping (TodoItem, UUID) -> Void) {
        guard let currentUser = auth?.currentUser else { return }
        guard item.recurrenceFrequency != nil else { return }
        item.skip(currentUser: currentUser)

        if saveContext() {
            NotificationManager.shared.scheduleNotification(for: item)

            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .warning)

            let id = UUID()
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "%@ skipped", comment: "Toast message for skipping todo"),
                    item.title
                ),
                undoAction: {
                    undoAction(item, id)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    func undoLastEvent(_ item: TodoItem, id: UUID) {
        item.undoLastEvent()
        toastMessages.removeAll { $0.id == id }

        if saveContext() {
            NotificationManager.shared.scheduleNotification(for: item)

            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
        }
    }

    func deleteItem(_ item: TodoItem, undoAction: @escaping (TodoItem, UUID) -> Void) {
        guard let currentUser = auth?.currentUser else { return }
        item.softDelete(currentUser: currentUser)

        if saveContext() {
            NotificationManager.shared.cancelNotification(for: item)
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .heavy)

            let id = UUID()
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "%@ deleted", comment: "Toast message for deleting todo item"),
                    item.title
                ),
                undoAction: {
                    undoAction(item, id)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    func undoDeleteItem(_ item: TodoItem, id: UUID) {
        guard let currentUser = auth?.currentUser else { return }
        item.restore(currentUser: currentUser)
        toastMessages.removeAll { $0.id == id }

        if saveContext() {
            NotificationManager.shared.scheduleNotification(for: item)
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
        }
    }

    func hasRescheduleOverdueTasks(todoItems: [TodoItem]) -> Bool {
        // Evaluated against the observable `currentDay` so the banner updates
        // together with the list when the day rolls over.
        todoItems.contains { item in item.needsReschedule(referenceDate: currentDay) }
    }

    func rescheduleOverdueTasks(todoItems: [TodoItem]) {
        guard let currentUser = auth?.currentUser else { return }
        let today = DateUtils.calendar.startOfDay(for: Date())

        for item in todoItems {
            if item.isOverdue && !item.isCompleted {
                if let dueDate = item.dueDate {
                    let newDueDate = DateUtils.preserveTime(from: dueDate, applying: today)
                    item.setRescheduleDate(rescheduleDate: newDueDate, currentUser: currentUser)
                }
            }
        }

        if saveContext() {
            Task { await syncService?.pushLocalChanges() }
            // Stay in a view that shows the rescheduled items: the overdue triage
            // view would otherwise be left empty.
            filterMode = .todayAndOverdue

            for item in todoItems {
                NotificationManager.shared.scheduleNotification(for: item)
            }

            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
        }
    }

    // MARK: - Individual Rescheduling

    /// Quick-reschedules a single task to the given target date
    /// (occurrence-level; the recurrence schedule is untouched). Offers undo
    /// via toast, mirroring the done/skip/delete pattern.
    func rescheduleItem(_ item: TodoItem, to targetDate: Date) {
        guard let currentUser = auth?.currentUser else { return }

        let previousDueDate = item.dueDate
        let previousRescheduleDate = item.rescheduleDate

        item.reschedule(to: targetDate, currentUser: currentUser)

        if saveContext() {
            NotificationManager.shared.scheduleNotification(for: item)
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)

            let id = UUID()
            let toastMessage = ToastMessage(
                id: id,
                message: String(
                    format: NSLocalizedString(
                        "Rescheduled to %@", comment: "Toast after rescheduling a task"),
                    targetDate.formatted(date: .abbreviated, time: .omitted)
                ),
                undoAction: {
                    self.undoReschedule(
                        item, id: id,
                        dueDate: previousDueDate, rescheduleDate: previousRescheduleDate)
                }
            )
            toastMessages.append(toastMessage)
        }
    }

    private func undoReschedule(
        _ item: TodoItem, id: UUID, dueDate: Date?, rescheduleDate: Date?
    ) {
        guard let currentUser = auth?.currentUser else { return }
        item.setDueDate(dueDate: dueDate, currentUser: currentUser)
        item.setRescheduleDate(rescheduleDate: rescheduleDate, currentUser: currentUser)
        toastMessages.removeAll { $0.id == id }

        if saveContext() {
            NotificationManager.shared.scheduleNotification(for: item)
            Task { await syncService?.pushLocalChanges() }
            HapticFeedbackManager.shared.generateImpactFeedback(style: .medium)
        }
    }

    /// Hands the task over to the custom date picker sheet. The presentation
    /// is deferred until the confirmation dialog has fully dismissed —
    /// otherwise iOS drops the sheet.
    func beginCustomReschedule(_ item: TodoItem) {
        customRescheduleDate = DateUtils.tomorrow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.customRescheduleItem = item
        }
    }

    func filterItems(todoItems: [TodoItem]) -> [TodoItem] {
        return todoItems.filter { item in
            let matchesPriority = selectedPriority == nil || item.priority == selectedPriority
            var matchesCategory = true
            if showNoCategory {
                // no category
                matchesCategory = item.category == nil
            } else if selectedCategory != nil {
                // exact category
                matchesCategory = item.category == selectedCategory
            }

            let matchesSearch =
                searchText.isEmpty || item.title.localizedCaseInsensitiveContains(searchText)
                || item.details.localizedCaseInsensitiveContains(searchText)

            guard matchesPriority && matchesCategory && matchesSearch else { return false }

            switch filterMode {
            case .all:
                return !item.isCompleted
            case .todayAndOverdue:
                // Overdue items are shown alongside today's (already flagged red in
                // the row) so the bulk-reschedule action has context.
                //
                // Membership is evaluated against the observable `currentDay`:
                // reading it here makes every view that calls `filterItems`
                // observe it, so bumping it (foreground/active, midnight)
                // re-renders the list with correct overdue/today membership.
                return !item.isCompleted
                    && (item.isToday(referenceDate: currentDay)
                        || item.needsReschedule(referenceDate: currentDay))
            case .next3Days:
                return !item.isCompleted && item.isNext3Days(referenceDate: currentDay)
            case .noDueDate:
                return !item.isCompleted && item.dueDate == nil
            case .completed:
                return item.isCompleted
            }
        }
    }

    // MARK: - Filter Override Methods

    /// Sets category and applies left-to-right override: resets filterMode to .all when selecting specific category
    func setCategory(_ category: TodoItemCategory?) {
        selectedCategory = category
        showNoCategory = false

        filterMode = .all
        selectedPriority = nil

        HapticFeedbackManager.shared.generateSelectionFeedback()
    }

    /// Sets showNoCategory and applies override logic
    func setShowNoCategory(_ show: Bool) {
        showNoCategory = show
        selectedCategory = nil
        filterMode = .all
        selectedPriority = nil

        HapticFeedbackManager.shared.generateSelectionFeedback()
    }

    /// Sets showAllCategories and clears category selection
    func setShowAllCategories() {
        showNoCategory = false
        filterMode = .all
        selectedCategory = nil

        HapticFeedbackManager.shared.generateSelectionFeedback()
    }

    /// Sets filter mode - no override, maintains category selection
    func setFilterMode(_ mode: FilterMode) {
        filterMode = mode
        selectedPriority = nil

        HapticFeedbackManager.shared.generateSelectionFeedback()
    }

    /// Sets priority - no override, maintains category and filter mode selection
    func setPriority(_ priority: Int?) {
        selectedPriority = priority

        HapticFeedbackManager.shared.generateSelectionFeedback()
    }

    var hasActiveFilters: Bool {
        filterMode != .todayAndOverdue || selectedCategory != nil
            || selectedPriority != nil || searchText != ""
            || showNoCategory
    }
}
