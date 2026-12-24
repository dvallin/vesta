import SwiftData
import SwiftUI

@Observable class TodoItemDetailViewModel {
    private var modelContext: ModelContext?
    private var dismiss: DismissAction?
    private var categoryService: TodoItemCategoryService?
    private var auth: UserAuthService?
    private var syncService: SyncService?

    var item: TodoItem

    // Temporary values for editing
    var tempTitle: String
    var tempDetails: String
    var tempDueDate: Date?
    var tempRescheduleDate: Date?
    var tempRecurrenceFrequency: RecurrenceFrequency?
    var tempRecurrenceInterval: Int?
    var tempRecurrenceType: RecurrenceType?
    var tempRepeatOn: [DayOfWeek]?
    var tempIgnoreTimeComponent: Bool
    var tempIsCompleted: Bool
    var tempPriority: Int
    var tempCategory: String
    var matchingCategories: [TodoItemCategory] = []

    var showingValidationAlert = false
    var validationMessage = ""
    var showingDiscardAlert = false
    var isSaving = false

    init(item: TodoItem) {
        self.item = item
        self.tempTitle = item.title
        self.tempDetails = item.details
        self.tempDueDate = item.dueDate
        self.tempRescheduleDate = item.rescheduleDate
        self.tempRecurrenceFrequency = item.recurrenceFrequency
        self.tempRecurrenceInterval = item.recurrenceInterval
        self.tempRecurrenceType = item.recurrenceType
        self.tempRepeatOn = item.repeatOn
        self.tempIgnoreTimeComponent = item.ignoreTimeComponent
        self.tempIsCompleted = item.isCompleted
        self.tempPriority = item.priority
        self.tempCategory = item.category?.name ?? ""
    }

    func configureEnvironment(
        _ context: ModelContext, _ dismiss: DismissAction, _ auth: UserAuthService,
        _ syncService: SyncService
    ) {
        self.modelContext = context
        self.categoryService = TodoItemCategoryService(modelContext: context)
        self.dismiss = dismiss
        self.auth = auth
        self.syncService = syncService
    }

    var isDirty: Bool {
        return tempTitle != item.title || tempDetails != item.details || tempDueDate != item.dueDate
            || tempRescheduleDate != item.rescheduleDate
            || tempRecurrenceFrequency != item.recurrenceFrequency
            || tempRecurrenceInterval != item.recurrenceInterval
            || tempRecurrenceType != item.recurrenceType
            || tempRepeatOn != item.repeatOn
            || tempIgnoreTimeComponent != item.ignoreTimeComponent
            || tempIsCompleted != item.isCompleted
            || tempPriority != item.priority
            || tempCategory != item.category?.name
    }

    func markAsDone() {
        guard let currentUser = auth?.currentUser else { return }
        withAnimation {
            applyReschedule(currentUser: currentUser)
            item.markAsDone(currentUser: currentUser)
            saveContext()
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
        }
    }

    func skip() {
        guard let currentUser = auth?.currentUser else { return }
        // Only allow skip if the item is recurring (skip is a no-op otherwise)
        guard item.recurrenceFrequency != nil else { return }
        withAnimation {
            applyReschedule(currentUser: currentUser)
            item.skip(currentUser: currentUser)
            saveContext()
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .warning)
        }
    }

    func save() {
        guard let currentUser = auth?.currentUser else { return }
        guard !tempTitle.isEmpty else {
            validationMessage = NSLocalizedString(
                "Please enter a todo title", comment: "Validation error for empty todo title")
            showingValidationAlert = true
            return
        }

        guard TodoItem.isValidRecurrenceInterval(tempRecurrenceInterval) else {
            validationMessage = NSLocalizedString(
                "Repeat interval must be at least 1",
                comment: "Validation error for invalid recurrence interval")
            showingValidationAlert = true
            return
        }

        guard modelContext != nil else {
            validationMessage = NSLocalizedString(
                "Environment not configured",
                comment: "Error when environment is not properly configured")
            showingValidationAlert = true
            return
        }

        if tempTitle != item.title {
            item.setTitle(title: tempTitle, currentUser: currentUser)
        }
        if tempDetails != item.details {
            item.setDetails(details: tempDetails, currentUser: currentUser)
        }
        if tempDueDate != item.dueDate {
            item.setDueDate(dueDate: tempDueDate, currentUser: currentUser)
        }
        if tempRecurrenceFrequency != item.recurrenceFrequency {
            item.setRecurrenceFrequency(
                recurrenceFrequency: tempRecurrenceFrequency, currentUser: currentUser)
        }
        if tempRecurrenceInterval != item.recurrenceInterval {
            item.setRecurrenceInterval(
                recurrenceInterval: tempRecurrenceInterval, currentUser: currentUser)
        }
        if tempRecurrenceType != item.recurrenceType {
            item.setRecurrenceType(recurrenceType: tempRecurrenceType, currentUser: currentUser)
        }
        if tempRepeatOn != item.repeatOn {
            item.repeatOn = tempRepeatOn
            item.markAsDirty()
        }
        if tempIgnoreTimeComponent != item.ignoreTimeComponent {
            item.setIgnoreTimeComponent(
                ignoreTimeComponent: tempIgnoreTimeComponent, currentUser: currentUser)
        }
        if tempIsCompleted != item.isCompleted {
            item.setIsCompleted(isCompleted: tempIsCompleted, currentUser: currentUser)
        }
        if tempPriority != item.priority {
            item.setPriority(priority: tempPriority, currentUser: currentUser)
        }
        if tempCategory != item.category?.name {
            let categoryEntity = categoryService?.fetchOrCreate(named: tempCategory)
            item.setCategory(category: categoryEntity, currentUser: currentUser)
        }
        applyReschedule(currentUser: currentUser)
        saveContext()
    }

    /// Applies the pending reschedule selection. The occurrence keeps the due
    /// date's time of day; clearing it removes the occurrence-level move.
    private func applyReschedule(currentUser: User) {
        guard tempRescheduleDate != item.rescheduleDate else { return }
        let target = tempRescheduleDate.map {
            DateUtils.preserveTime(from: tempDueDate ?? item.dueDate, applying: $0) ?? $0
        }
        item.setRescheduleDate(rescheduleDate: target, currentUser: currentUser)
    }

    private func saveContext() {
        guard let modelContext = modelContext else { return }

        isSaving = true
        do {
            try modelContext.save()

            NotificationManager.shared.scheduleNotification(for: item)

            Task { await syncService?.pushLocalChanges() }

            HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
            dismiss?()
        } catch {
            HapticFeedbackManager.shared.generateNotificationFeedback(type: .error)
            validationMessage = String(
                format: NSLocalizedString(
                    "Error saving todo item: %@",
                    comment: "Error message when saving todo item fails"),
                error.localizedDescription
            )
            showingValidationAlert = true
        }
        isSaving = false
    }

    func updateMatchingCategories(for inputText: String? = nil) {
        guard let categoryService = categoryService else { return }
        let searchText = inputText ?? tempCategory
        matchingCategories = categoryService.findMatchingCategories(startingWith: searchText)
    }

    @MainActor
    func cancel() {
        if isDirty {
            showingDiscardAlert = true
        } else {
            dismiss?()
        }
    }

    @MainActor
    func discard() {
        dismiss?()
    }
}
