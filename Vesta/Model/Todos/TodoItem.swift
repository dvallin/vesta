import Foundation
import SwiftData
import SwiftUI

enum RecurrenceFrequency: String, Codable, CaseIterable {
    case daily, weekly, monthly, yearly

    var displayName: String {
        switch self {
        case .daily:
            return String(
                localized: "todos.recurrence-frequency.daily")
        case .weekly:
            return String(
                localized: "todos.recurrence-frequency.weekly")
        case .monthly:
            return String(
                localized: "todos.recurrence-frequency.monthly")
        case .yearly:
            return String(
                localized: "todos.recurrence-frequency.yearly")
        }
    }
}

enum RecurrenceType: String, Codable, CaseIterable {
    case fixed, flexible

    var displayName: String {
        switch self {
        case .fixed:
            return String(localized: "todos.recurrence-type.fixed")
        case .flexible:
            return String(localized: "todos.recurrence-type.flexible")
        }
    }
}

enum DayOfWeek: String, Codable, CaseIterable {
    case sunday, monday, tuesday, wednesday, thursday, friday, saturday

    var displayName: String {
        switch self {
        case .sunday:
            return String(localized: "todos.day-of-week.sunday")
        case .monday:
            return String(localized: "todos.day-of-week.monday")
        case .tuesday:
            return String(localized: "todos.day-of-week.tuesday")
        case .wednesday:
            return String(localized: "todos.day-of-week.wednesday")
        case .thursday:
            return String(localized: "todos.day-of-week.thursday")
        case .friday:
            return String(localized: "todos.day-of-week.friday")
        case .saturday:
            return String(localized: "todos.day-of-week.saturday")
        }
    }
}

@Model
class TodoItem: SyncableEntity {
    @Attribute(.unique) var uid: String

    var title: String
    var details: String
    var dueDate: Date?
    var rescheduleDate: Date?
    var isCompleted: Bool
    var recurrenceFrequency: RecurrenceFrequency?
    var recurrenceType: RecurrenceType?
    var recurrenceInterval: Int?
    var repeatOn: [DayOfWeek]?
    var ignoreTimeComponent: Bool
    var priority: Int

    var isShared: Bool = false
    var dirty: Bool = true

    var deletedAt: Date? = nil
    var expireAt: Date? = nil
    var lastDirtiedAt: Date? = nil
    var localRevision: Int = 0

    @Relationship(deleteRule: .nullify)
    var owner: User?

    @Relationship(deleteRule: .cascade)
    var meal: Meal?

    @Relationship(deleteRule: .cascade)
    var shoppingListItem: ShoppingListItem?

    @Relationship(deleteRule: .nullify)
    var category: TodoItemCategory?

    @Relationship(deleteRule: .cascade)
    var events: [TodoEvent] = []

    init(
        title: String,
        details: String,
        dueDate: Date? = nil,
        rescheduleDate: Date? = nil,
        isCompleted: Bool = false,
        recurrenceFrequency: RecurrenceFrequency? = nil,
        recurrenceType: RecurrenceType? = nil,
        recurrenceInterval: Int? = nil,
        repeatOn: [DayOfWeek]? = nil,
        ignoreTimeComponent: Bool = true,
        priority: Int = 4,
        meal: Meal? = nil,
        shoppingListItem: ShoppingListItem? = nil,
        category: TodoItemCategory? = nil,
        owner: User?
    ) {
        self.uid = UUID().uuidString
        self.title = title
        self.details = details
        self.dueDate = dueDate
        self.rescheduleDate = rescheduleDate
        self.isCompleted = isCompleted
        self.recurrenceFrequency = recurrenceFrequency
        self.repeatOn = repeatOn
        self.recurrenceType = recurrenceType
        self.recurrenceInterval = recurrenceInterval
        self.ignoreTimeComponent = ignoreTimeComponent
        self.priority = priority
        self.meal = meal
        self.shoppingListItem = shoppingListItem
        self.category = category
        self.owner = owner
        if let owner = owner {
            let categoryShared =
                category != nil
                && owner.shareTodoItemCategories.contains { $0.name == category?.name }
            let mealShared = meal != nil && (owner.shareMeals ?? false)
            let shoppingShared = shoppingListItem != nil && (owner.shareShoppingItems ?? false)
            self.isShared = categoryShared || mealShared || shoppingShared
        }
    }

    static func create(
        title: String, details: String,
        dueDate: Date? = nil,
        rescheduleDate: Date? = nil,
        recurrenceFrequency: RecurrenceFrequency? = nil,
        recurrenceType: RecurrenceType? = nil,
        repeatOn: [DayOfWeek]? = nil,
        recurrenceInterval: Int? = nil,
        ignoreTimeComponent: Bool = true,
        priority: Int = 4,
        meal: Meal? = nil,
        shoppingListItem: ShoppingListItem? = nil,
        category: TodoItemCategory? = nil,
        owner: User
    ) -> TodoItem {
        let item = TodoItem(
            title: title, details: details, dueDate: dueDate, rescheduleDate: rescheduleDate,
            recurrenceFrequency: recurrenceFrequency, recurrenceType: recurrenceType,
            recurrenceInterval: recurrenceInterval, repeatOn: repeatOn,
            ignoreTimeComponent: ignoreTimeComponent, priority: priority, meal: meal,
            shoppingListItem: shoppingListItem, category: category,
            owner: owner)
        return item
    }

    var isFrozen: Bool {
        guard let category = category, let owner = owner else { return false }
        return category.isFreezable && owner.isOnHoliday
    }

    var isToday: Bool {
        self.isToday(referenceDate: Date())
    }

    /// `isToday` evaluated against an explicit reference day instead of "now".
    ///
    /// The reference date is only used for day-granularity comparisons. The
    /// view model passes its observable `currentDay` so that views re-render
    /// when the day rolls over (see `TodoListViewModel.currentDay`).
    func isToday(referenceDate: Date) -> Bool {
        guard let dueDate = rescheduleDate ?? dueDate else { return false }
        return Calendar.current.isDate(dueDate, inSameDayAs: referenceDate)
    }

    var isCurrentWeek: Bool {
        guard let dueDate = rescheduleDate ?? dueDate else { return false }
        return Calendar.current.isDate(dueDate, equalTo: Date(), toGranularity: .weekOfYear)
    }

    var isNext3Days: Bool {
        self.isNext3Days(referenceDate: Date())
    }

    /// `isNext3Days` evaluated against an explicit reference day (see
    /// `isToday(referenceDate:)`).
    func isNext3Days(referenceDate: Date) -> Bool {
        guard let dueDate = rescheduleDate ?? dueDate else { return false }
        let referenceDay = Calendar.current.startOfDay(for: referenceDate)
        let dueDateDay = Calendar.current.startOfDay(for: dueDate)
        guard
            let dayOffset = Calendar.current.dateComponents(
                [.day], from: referenceDay, to: dueDateDay
            ).day
        else {
            return false
        }
        return (0...2).contains(dayOffset)
    }

    var isOverdue: Bool {
        self.isOverdue(referenceDate: Date())
    }

    /// `isOverdue` evaluated against an explicit reference day.
    ///
    /// All-day items compare calendar days against the reference day, while
    /// items with a time component stay wall-clock (`Date()`) so that a cached
    /// reference day can never hide a deadline that just passed mid-session.
    func isOverdue(referenceDate: Date) -> Bool {
        if self.isFrozen {
            return false
        }

        if ignoreTimeComponent {
            guard let dueDate = rescheduleDate ?? dueDate else { return false }
            let dueDay = Calendar.current.startOfDay(for: dueDate)
            let referenceDay = Calendar.current.startOfDay(for: referenceDate)
            return !self.isCompleted && dueDay < referenceDay
        } else {
            return !self.isCompleted && self.isInThePast
        }
    }

    var isInThePast: Bool {
        guard let dueDate = rescheduleDate ?? dueDate else { return false }
        return dueDate < Date()
    }

    var needsReschedule: Bool {
        self.needsReschedule(referenceDate: Date())
    }

    /// `needsReschedule` evaluated against an explicit reference day (see
    /// `isToday(referenceDate:)`).
    func needsReschedule(referenceDate: Date) -> Bool {
        self.isOverdue(referenceDate: referenceDate)
            && !self.isToday(referenceDate: referenceDate)
    }

    var lastCompletionDate: Date? {
        events
            .filter { $0.eventType == .completed }
            .compactMap { $0.completedAt }
            .max()
    }

    /// Calculates the streak-break deadline for a given due date.
    /// - If `ignoreTimeComponent` is false (time matters): the later of end-of-day or dueDate + 8 hours
    /// - If `ignoreTimeComponent` is true (date only): end of that day
    func streakDeadline(for targetDate: Date) -> Date {
        let calendar = Calendar.current
        let endOfDay = calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: 1, to: targetDate)!)

        if !ignoreTimeComponent {
            let plus8Hours = targetDate.addingTimeInterval(8 * 3600)
            return max(endOfDay, plus8Hours)
        } else {
            return endOfDay
        }
    }

    /// The single, globally used definition of an on-time completion:
    /// - Whole-day items (`ignoreTimeComponent`): completed on the same calendar day
    ///   as the due date, or any time before it.
    /// - Timed items: completed by the streak deadline (the later of end of the due day
    ///   or dueDate + 8 hours).
    func isCompletedOnTime(completedAt: Date, for dueDate: Date) -> Bool {
        if ignoreTimeComponent {
            return Calendar.current.isDate(completedAt, inSameDayAs: dueDate)
                || completedAt < dueDate
        }
        return completedAt <= streakDeadline(for: dueDate)
    }

    var isHabitItem: Bool {
        return self.recurrenceFrequency != nil
    }

    var streakMissed: Bool {
        if self.isFrozen {
            return false
        }
        guard let dueDate = dueDate else { return true }
        return Date() > streakDeadline(for: dueDate)
    }

    /// Counts consecutive on-time completions, walking back from the newest event
    /// until the first miss. A miss is a late completion, a skipped occurrence
    /// (which breaks the streak) or a gap (an occurrence that passed without any
    /// event).
    var currentStreak: Int {
        let sortedEvents = events.sorted { $0.completedAt < $1.completedAt }
        guard !sortedEvents.isEmpty else { return 0 }

        let measured = measureStreaks(in: sortedEvents)

        // If currently past the deadline, streak is broken
        if streakMissed {
            return 0
        }

        return measured.current
    }

    var bestStreak: Int {
        let sortedEvents = events.sorted { $0.completedAt < $1.completedAt }
        guard !sortedEvents.isEmpty else { return 0 }

        let measured = measureStreaks(in: sortedEvents)
        return max(measured.best, currentStreak)
    }

    /// Measures the current run of on-time completions (and the best run so
    /// far) from the sorted events.
    ///
    /// Breaks occur on late completions, on missed occurrences, or on skipped
    /// occurrences; an on-time completion after such a break (or after a skip)
    /// starts a new run.
    private func measureStreaks(in sortedEvents: [TodoEvent]) -> (best: Int, current: Int) {
        var best = 0
        var currentRun = 0
        var previousEvent: TodoEvent? = nil
        for event in sortedEvents {
            if event.eventType == .completed {
                let onTime = wasCompletedOnTime(event)
                let gap =
                    previousEvent.map { hasMissedOccurrence(between: $0, and: event) } ?? false
                // An on-time completion directly after a skip starts a new run —
                // the skip already broke the previous one.
                let afterSkip = previousEvent.map { $0.eventType == .skipped } ?? false
                if onTime && !gap && !afterSkip {
                    currentRun += 1
                } else if onTime {
                    // A gap or a preceding skip ends the previous run; this
                    // completion starts a new one.
                    currentRun = 1
                } else {
                    // A late completion breaks the streak without counting
                    currentRun = 0
                }
                best = max(best, currentRun)
            }
            previousEvent = event
        }
        return (best, currentRun)
    }

    /// Whether an occurrence passed without any event between two consecutive events.
    /// Only meaningful for fixed recurrences; flexible schedules anchor to the
    /// completion date, so gaps are impossible by design.
    /// Note: uses the item's *current* recurrence settings (events don't snapshot them).
    private func hasMissedOccurrence(between older: TodoEvent, and newer: TodoEvent) -> Bool {
        guard recurrenceType == .fixed, let frequency = recurrenceFrequency else { return false }
        guard let olderDue = older.previousDueDate, let newerDue = newer.previousDueDate else {
            return false
        }
        let interval = max(1, recurrenceInterval ?? 1)
        guard
            let expected = nextOccurrence(
                from: olderDue, frequency: frequency, interval: interval, repeatOn: repeatOn)
        else { return false }
        let calendar = Calendar.current
        return calendar.startOfDay(for: newerDue) > calendar.startOfDay(for: expected)
    }

    /// Whether a completion event counts as on time for the streak.
    ///
    /// Moving an occurrence to a later date forfeits the streak: a rescheduled
    /// completion is always late. Only a reschedule before the original due
    /// date (finishing early without changing the recurrence) keeps the normal
    /// on-time rule; a reschedule to the due date itself is a no-op.
    private func wasCompletedOnTime(_ event: TodoEvent) -> Bool {
        guard let dueDate = event.previousDueDate else {
            return false
        }
        if let rescheduleDate = event.previousRescheduleDate, rescheduleDate > dueDate {
            return false
        }
        return isCompletedOnTime(completedAt: event.completedAt, for: dueDate)
    }

    var isPersonalBest: Bool {
        return currentStreak > 0 && currentStreak >= bestStreak
    }

    func markAsDone(currentUser: User, completedAt: Date = Date()) {
        handleEvent(eventType: .completed, completedAt: completedAt, currentUser: currentUser)
    }

    func skip(currentUser: User, completedAt: Date = Date()) {
        guard recurrenceFrequency != nil else { return }
        handleEvent(eventType: .skipped, completedAt: completedAt, currentUser: currentUser)
    }

    private func handleEvent(
        eventType: TodoEventType, completedAt: Date, currentUser: User
    ) {
        let event = TodoEvent(
            eventType: eventType,
            completedAt: completedAt,
            todoItem: self,
            previousDueDate: self.dueDate,
            previousRescheduleDate: self.rescheduleDate
        )
        self.events.append(event)

        if let frequency = recurrenceFrequency {
            advanceRecurrence(
                for: frequency, completedAt: completedAt, currentUser: currentUser)
        } else if eventType == .completed {
            isCompleted.toggle()
        }

        self.rescheduleDate = nil
        self.markAsDirty()
    }

    /// Steps a recurring item to its next occurrence after an event.
    ///
    /// - A fixed schedule always steps from `dueDate`: rescheduling is
    ///   occurrence-level and must not move the cadence. The rescheduled
    ///   occurrence itself is excluded from the catch-up, so completing it
    ///   early never schedules it again.
    /// - A flexible schedule steps from the completion day, keeping the
    ///   occurrence's time of day: completing an occurrence due at 9pm at 8pm
    ///   advances exactly as a 9pm completion would.
    private func advanceRecurrence(
        for frequency: RecurrenceFrequency, completedAt: Date, currentUser: User
    ) {
        let baseDate: Date
        let referenceDate: Date

        if recurrenceType == .fixed {
            baseDate = dueDate ?? completedAt
            referenceDate = max(completedAt, rescheduleDate ?? completedAt)
        } else {
            baseDate =
                DateUtils.preserveTime(
                    from: rescheduleDate ?? dueDate, applying: completedAt)
                ?? completedAt
            referenceDate = completedAt
        }

        updateDueDate(
            for: frequency, basedOn: baseDate, referenceDate: referenceDate,
            currentUser: currentUser)
    }

    func unfreeze(currentUser: User) {
        let now = Date()
        let startDate = currentUser.holidayStartDate ?? now
        if let frequency = recurrenceFrequency {
            if recurrenceType == .fixed {
                let baseDate = dueDate ?? now
                updateDueDate(
                    for: frequency, basedOn: baseDate, referenceDate: now,
                    currentUser: currentUser)
            } else {
                shiftDueDateByHolidayDuration(startDate: startDate, now: now)
            }
        } else {
            shiftDueDateByHolidayDuration(startDate: startDate, now: now)
        }
        // A stale reschedule date would mask the recomputed due date
        self.rescheduleDate = nil
        self.markAsDirty()
    }

    private func shiftDueDateByHolidayDuration(startDate: Date, now: Date) {
        let daysDifference =
            Calendar.current.dateComponents([.day], from: startDate, to: now).day ?? 0
        guard let originalDueDate = dueDate else { return }
        let newDueDate =
            Calendar.current.date(
                byAdding: .day, value: daysDifference, to: originalDueDate)
            ?? originalDueDate
        self.dueDate = newDueDate
        self.markAsDirty()
    }

    func setDetails(details: String, currentUser: User) {
        self.details = details
        self.markAsDirty()
    }

    func setTitle(title: String, currentUser: User) {
        self.title = title
        self.markAsDirty()
    }

    func setDueDate(dueDate: Date?, currentUser: User) {
        self.dueDate = dueDate
        self.rescheduleDate = nil

        self.markAsDirty()
    }

    func setIsCompleted(isCompleted: Bool, currentUser: User) {
        self.isCompleted = isCompleted
        self.markAsDirty()
    }

    func setRecurrenceFrequency(
        recurrenceFrequency: RecurrenceFrequency?, currentUser: User
    ) {
        self.recurrenceFrequency = recurrenceFrequency
        self.markAsDirty()
    }

    /// A recurrence interval is valid when it is nil (defaults to 1) or a positive number.
    static func isValidRecurrenceInterval(_ interval: Int?) -> Bool {
        guard let interval = interval else { return true }
        return interval >= 1
    }

    func setRecurrenceInterval(recurrenceInterval: Int?, currentUser: User) {
        guard TodoItem.isValidRecurrenceInterval(recurrenceInterval) else { return }
        self.recurrenceInterval = recurrenceInterval
        self.markAsDirty()
    }

    func setRecurrenceType(recurrenceType: RecurrenceType?, currentUser: User) {
        self.recurrenceType = recurrenceType
        self.markAsDirty()
    }

    func setRepeatOn(repeatOn: [DayOfWeek]?, currentUser: User) {
        self.repeatOn = repeatOn
        self.markAsDirty()
    }

    func setIgnoreTimeComponent(ignoreTimeComponent: Bool, currentUser: User) {
        self.ignoreTimeComponent = ignoreTimeComponent

        if ignoreTimeComponent, let dueDate = self.dueDate {
            self.dueDate = DateUtils.calendar.startOfDay(for: dueDate)
        }

        self.markAsDirty()
    }

    func setPriority(priority: Int, currentUser: User) {
        self.priority = priority
        self.markAsDirty()
    }

    func setCategory(category: TodoItemCategory?, currentUser: User) {
        self.category = category
        self.markAsDirty()
    }

    func setRescheduleDate(rescheduleDate: Date?, currentUser: User) {
        self.rescheduleDate = rescheduleDate
        self.markAsDirty()
    }

    /// Moves the task to a new date without touching the recurrence schedule:
    /// occurrence-level via rescheduleDate (the schedule stays anchored on
    /// dueDate). Tasks without a due date get scheduled directly.
    func reschedule(to targetDate: Date, currentUser: User) {
        if dueDate == nil {
            setDueDate(dueDate: targetDate, currentUser: currentUser)
        } else {
            setRescheduleDate(
                rescheduleDate: DateUtils.preserveTime(from: dueDate, applying: targetDate),
                currentUser: currentUser
            )
        }
    }

    private func updateDueDate(
        for frequency: RecurrenceFrequency, basedOn baseDate: Date,
        referenceDate: Date, currentUser: User
    ) {
        let interval = max(1, recurrenceInterval ?? 1)

        let newDueDate: Date

        newDueDate = findNextOccurrence(
            from: baseDate, frequency: frequency, interval: interval, repeatOn: repeatOn,
            referenceDate: referenceDate)

        if ignoreTimeComponent {
            self.dueDate = DateUtils.calendar.startOfDay(for: newDueDate)
        } else {
            self.dueDate = newDueDate
        }

        self.markAsDirty()
    }

    /// Maps a `DayOfWeek` to the corresponding `Calendar` weekday (1 = Sunday ... 7 = Saturday).
    private func calendarWeekday(for dayOfWeek: DayOfWeek) -> Int {
        switch dayOfWeek {
        case .sunday: return 1
        case .monday: return 2
        case .tuesday: return 3
        case .wednesday: return 4
        case .thursday: return 5
        case .friday: return 6
        case .saturday: return 7
        }
    }

    /// Computes the single next occurrence strictly after `baseDate` according to the
    /// recurrence rule, without clamping to the current date.
    /// Returns nil only if no occurrence can be determined.
    private func nextOccurrence(
        from baseDate: Date, frequency: RecurrenceFrequency, interval: Int,
        repeatOn: [DayOfWeek]? = nil
    ) -> Date? {
        let calendar = Calendar.current

        // Weekly recurrence restricted to specific weekdays
        if frequency == .weekly, let repeatOn = repeatOn, !repeatOn.isEmpty {
            let targetWeekdays = repeatOn.map { calendarWeekday(for: $0) }

            // The next interval-aligned matching weekday is at most 7 * interval + 7 days out.
            for dayOffset in 1...(7 * interval + 7) {
                guard
                    let candidateDate = calendar.date(
                        byAdding: .day, value: dayOffset, to: baseDate)
                else { continue }
                let weekday = calendar.component(.weekday, from: candidateDate)

                guard targetWeekdays.contains(weekday) else { continue }

                // Check if this candidate respects the interval requirement
                let weeksSinceBase =
                    calendar.dateComponents([.weekOfYear], from: baseDate, to: candidateDate)
                    .weekOfYear ?? 0

                if weeksSinceBase % interval == 0 {
                    // Preserve time from original baseDate
                    return DateUtils.preserveTime(from: baseDate, applying: candidateDate)
                        ?? candidateDate
                }
            }
            return nil
        }

        // Standard recurrence: single calendar-component step
        let component: Calendar.Component = {
            switch frequency {
            case .daily: return .day
            case .weekly: return .weekOfYear
            case .monthly: return .month
            case .yearly: return .year
            }
        }()
        return calendar.date(byAdding: component, value: interval, to: baseDate)
    }

    /// Finds the next occurrence strictly after `referenceDate`: one step from
    /// `baseDate`, then catching up over as many missed occurrences as needed.
    private func findNextOccurrence(
        from baseDate: Date, frequency: RecurrenceFrequency, interval: Int,
        repeatOn: [DayOfWeek]? = nil, referenceDate: Date
    ) -> Date {
        guard var candidate = nextOccurrence(
            from: baseDate, frequency: frequency, interval: interval, repeatOn: repeatOn)
        else { return baseDate }

        // Catch up until the due date is past the reference. The bound is a safety net
        // (covers > 27 years of a daily recurrence); each step strictly advances.
        var steps = 0
        while candidate <= referenceDate && steps < 10_000 {
            guard
                let next = nextOccurrence(
                    from: candidate, frequency: frequency, interval: interval, repeatOn: repeatOn)
            else { break }
            candidate = next
            steps += 1
        }

        return candidate
    }

    // MARK: - Undo Last Event

    /// Undo the last event (mark as done, skip, etc.) by restoring previous state and removing the event.
    func undoLastEvent() {
        guard let lastEvent = events.last else { return }

        // Restore previous due/reschedule dates (assign unconditionally so nil is restored too)
        self.dueDate = lastEvent.previousDueDate
        self.rescheduleDate = lastEvent.previousRescheduleDate

        // Restore completion state if the last event was .completed
        if lastEvent.eventType == .completed {
            self.isCompleted = false
        }

        // Remove the last event
        self.events.removeLast()
        self.markAsDirty()
    }

    // MARK: - Soft Delete Operations

    func softDelete(currentUser: User) {
        // Early return if already soft deleted
        guard self.deletedAt == nil else { return }

        self.deletedAt = Date()
        self.setExpiration()
        self.markAsDirty()

        if let meal = self.meal {
            meal.softDelete(currentUser: currentUser)
        }
        if let shoppingListItem = self.shoppingListItem {
            shoppingListItem.softDelete(currentUser: currentUser)
        }
    }

    func restore(currentUser: User) {
        // Early return if not soft deleted
        guard self.deletedAt != nil else { return }

        self.deletedAt = nil
        self.clearExpiration()
        self.markAsDirty()

        if let meal = self.meal {
            meal.restore(currentUser: currentUser)
        }
        if let shoppingListItem = self.shoppingListItem {
            shoppingListItem.restore(currentUser: currentUser)
        }

    }

}
