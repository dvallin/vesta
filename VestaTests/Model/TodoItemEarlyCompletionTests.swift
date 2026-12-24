import SwiftData
import XCTest

@testable import Vesta

/// Tests for how completing a recurring item advances its schedule when the
/// occurrence date (`dueDate` / `rescheduleDate`) and the actual completion
/// time differ.
final class TodoItemEarlyCompletionTests: XCTestCase {
    private let calendar = DateUtils.calendar
    private var container: ModelContainer!
    private var context: ModelContext!
    private var user: User!

    override func setUp() {
        super.setUp()
        container = try! ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = ModelContext(container)
        user = Fixtures.createUser()
    }

    override func tearDown() {
        container = nil
        context = nil
        user = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Start of day `offset` days from today at the given wall-clock time.
    private func day(_ offset: Int, hour: Int = 0, minute: Int = 0) -> Date {
        let start = calendar.startOfDay(for: Date())
        let date = calendar.date(byAdding: .day, value: offset, to: start)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
    }

    private func timedItem(
        dueDate: Date, recurrenceFrequency: RecurrenceFrequency = .daily,
        recurrenceType: RecurrenceType = .fixed, recurrenceInterval: Int = 1,
        repeatOn: [DayOfWeek]? = nil
    ) -> TodoItem {
        let item = TodoItem(
            title: "Task", details: "", dueDate: dueDate,
            recurrenceFrequency: recurrenceFrequency, recurrenceType: recurrenceType,
            recurrenceInterval: recurrenceInterval, repeatOn: repeatOn,
            ignoreTimeComponent: false, owner: user)
        context.insert(item)
        return item
    }

    // MARK: - Event history

    func testCompletionEventRecordsInjectedCompletionTime() {
        // Arrange
        let item = TodoItem(title: "Task", details: "", dueDate: day(0, hour: 21), owner: user)
        context.insert(item)
        let completedAt = day(0, hour: 20)

        // Act
        item.markAsDone(currentUser: user, completedAt: completedAt)

        // Assert
        XCTAssertEqual(item.events.last?.completedAt, completedAt)
    }

    // MARK: - Fixed recurrence

    func testFixedRescheduledOccurrenceCompletedEarlySchedulesNextOccurrence() {
        // Arrange - daily 21:00 task; yesterday's occurrence rescheduled to today
        let item = timedItem(dueDate: day(-1, hour: 21), recurrenceType: .fixed)
        item.reschedule(to: day(0), currentUser: user)

        // Act - completed an hour early
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 20))

        // Assert - today's occurrence was the one completed, it must not come back
        XCTAssertEqual(item.dueDate, day(1, hour: 21))
    }

    func testFixedFutureRescheduledOccurrenceCompletedEarlySkipsIt() {
        // Arrange - daily 21:00 task rescheduled from today to tomorrow
        let item = timedItem(dueDate: day(0, hour: 21), recurrenceType: .fixed)
        item.reschedule(to: day(1), currentUser: user)

        // Act - completed early, today
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 20))

        // Assert - tomorrow's occurrence was completed, so the next one is the day after
        XCTAssertEqual(item.dueDate, day(2, hour: 21))
    }

    func testFixedRescheduledOccurrenceKeepsWeeklyCadence() {
        // Arrange - weekly 21:00 task due a week ago, rescheduled to today
        let item = timedItem(
            dueDate: day(-7, hour: 21), recurrenceFrequency: .weekly, recurrenceType: .fixed)
        item.reschedule(to: day(0), currentUser: user)

        // Act
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 20))

        // Assert - the next occurrence follows the original weekly cadence
        XCTAssertEqual(item.dueDate, day(7, hour: 21))
    }

    // MARK: - Flexible recurrence

    func testFlexibleRescheduledOccurrenceUsesRescheduleTime() {
        // Arrange - flexible daily task due yesterday 18:00, rescheduled to today 21:00
        let item = timedItem(
            dueDate: day(-1, hour: 18), recurrenceType: .flexible)
        item.setRescheduleDate(rescheduleDate: day(0, hour: 21), currentUser: user)

        // Act
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 20))

        // Assert - next occurrence keeps the rescheduled time of day
        XCTAssertEqual(item.dueDate, day(1, hour: 21))
    }

    func testFlexibleFutureRescheduledOccurrenceAnchorsOnCompletionDay() {
        // Arrange - flexible daily task rescheduled from today to tomorrow 21:00
        let item = timedItem(dueDate: day(0, hour: 21), recurrenceType: .flexible)
        item.reschedule(to: day(1), currentUser: user)

        // Act - completed today, a day early
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 10))

        // Assert - anchored on the completion day, keeping the occurrence time
        XCTAssertEqual(item.dueDate, day(1, hour: 21))
    }

    // MARK: - Regression guards

    func testFixedOverdueOccurrenceCompletedEarlyKeepsTodaysOccurrence() {
        // Arrange - daily 21:00 task overdue since yesterday, not rescheduled
        let item = timedItem(dueDate: day(-1, hour: 21), recurrenceType: .fixed)

        // Act - yesterday's occurrence completed today at 20:00
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 20))

        // Assert - today's occurrence is still upcoming and must remain
        XCTAssertEqual(item.dueDate, day(0, hour: 21))
    }

    func testFixedAllDayRescheduledOccurrenceCompletedSameDaySchedulesNextDay() {
        // Arrange - all-day daily task due yesterday, rescheduled to today
        let item = TodoItem(
            title: "Task", details: "", dueDate: day(-1),
            recurrenceFrequency: .daily, recurrenceType: .fixed, recurrenceInterval: 1,
            ignoreTimeComponent: true, owner: user)
        context.insert(item)
        item.reschedule(to: day(0), currentUser: user)

        // Act
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 12))

        // Assert
        XCTAssertEqual(item.dueDate, day(1))
    }

    func testFlexibleWithoutDueDateSchedulesFromCompletion() {
        // Arrange - flexible task without a due date
        let item = TodoItem(
            title: "Task", details: "",
            recurrenceFrequency: .daily, recurrenceType: .flexible, recurrenceInterval: 1,
            ignoreTimeComponent: false, owner: user)
        context.insert(item)

        // Act
        item.markAsDone(currentUser: user, completedAt: day(0, hour: 20))

        // Assert - the next occurrence steps from the completion time
        XCTAssertEqual(item.dueDate, day(1, hour: 20))
    }
}
