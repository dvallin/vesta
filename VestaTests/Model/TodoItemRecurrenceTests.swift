import SwiftData
import XCTest

@testable import Vesta

/// Tests for recurrence scheduling edge cases, in particular weekly `repeatOn`
/// catch-up behavior when the due date is far in the past.
final class TodoItemRecurrenceTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var user: User!

    override func setUp() {
        super.setUp()
        container = try! ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = ModelContext(container)
        user = Fixtures.createUser()
    }

    override func tearDown() {
        container = nil
        context = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Returns start-of-day on the given weekday (1 = Sunday ... 7 = Saturday),
    /// `weeksAgo` weeks before the most recent such weekday (>= 1 to guarantee past).
    private func dateOnWeekday(
        _ weekday: Int, weeksAgo: Int, from reference: Date = Date()
    ) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: reference)
        let current = calendar.component(.weekday, from: today)
        let delta = (current - weekday + 7) % 7
        let lastOccurrence = calendar.date(byAdding: .day, value: -delta, to: today)!
        return calendar.date(byAdding: .weekOfYear, value: -weeksAgo, to: lastOccurrence)!
    }

    private func dayOfWeek(forWeekday weekday: Int) -> DayOfWeek {
        switch weekday {
        case 1: return .sunday
        case 2: return .monday
        case 3: return .tuesday
        case 4: return .wednesday
        case 5: return .thursday
        case 6: return .friday
        default: return .saturday
        }
    }

    // MARK: - Weekly repeatOn catch-up

    func testWeeklyRepeatOnCatchUpFromMonthsAgo() throws {
        // Arrange - due on a Monday 12 weeks ago, repeats every Mon+Wed
        let base = dateOnWeekday(2, weeksAgo: 12)
        let todoItem = TodoItem(
            title: "Gym",
            details: "",
            dueDate: base,
            recurrenceFrequency: .weekly,
            recurrenceType: .fixed,
            recurrenceInterval: 1,
            repeatOn: [.monday, .wednesday],
            owner: user!
        )
        context.insert(todoItem)

        // Act
        todoItem.markAsDone(currentUser: user)

        // Assert
        let newDueDate = try XCTUnwrap(todoItem.dueDate)
        XCTAssertTrue(
            newDueDate > Date(),
            "Due date must catch up to the future, got \(newDueDate)")
        let weekday = Calendar.current.component(.weekday, from: newDueDate)
        XCTAssertTrue(
            [2, 4].contains(weekday),
            "Due date must land on a repeatOn weekday (Mon/Wed), got weekday \(weekday)")
    }

    func testWeeklyRepeatOnCatchUpRespectsInterval() throws {
        // Arrange - due on a Friday 10 weeks ago, repeats every 2 weeks on Friday
        let base = dateOnWeekday(6, weeksAgo: 10)
        let todoItem = TodoItem(
            title: "Biweekly Report",
            details: "",
            dueDate: base,
            recurrenceFrequency: .weekly,
            recurrenceType: .fixed,
            recurrenceInterval: 2,
            repeatOn: [.friday],
            owner: user!
        )
        context.insert(todoItem)

        // Act
        todoItem.markAsDone(currentUser: user)

        // Assert
        let newDueDate = try XCTUnwrap(todoItem.dueDate)
        XCTAssertTrue(newDueDate > Date(), "Due date must catch up to the future")
        let weekday = Calendar.current.component(.weekday, from: newDueDate)
        XCTAssertEqual(weekday, 6, "Due date must remain a Friday")
        let weeksSinceBase =
            Calendar.current.dateComponents([.weekOfYear], from: base, to: newDueDate).weekOfYear
        XCTAssertNotNil(weeksSinceBase)
        XCTAssertEqual(
            weeksSinceBase! % 2, 0,
            "Due date must stay aligned to the 2-week interval (got \(weeksSinceBase!) weeks)")
    }

    func testWeeklyRepeatOnDueTodaySchedulesFutureOccurrence() throws {
        // Arrange - due today, and today is a repeatOn weekday
        let calendar = Calendar.current
        let todayWeekday = calendar.component(.weekday, from: Date())
        let today = calendar.startOfDay(for: Date())
        let todoItem = TodoItem(
            title: "Daily Standup Day",
            details: "",
            dueDate: today,
            recurrenceFrequency: .weekly,
            recurrenceType: .fixed,
            recurrenceInterval: 1,
            repeatOn: [dayOfWeek(forWeekday: todayWeekday)],
            owner: user!
        )
        context.insert(todoItem)

        // Act
        todoItem.markAsDone(currentUser: user)

        // Assert - next occurrence is one week later, not today
        let newDueDate = try XCTUnwrap(todoItem.dueDate)
        let expected = calendar.date(byAdding: .weekOfYear, value: 1, to: today)!
        XCTAssertTrue(newDueDate > Date(), "Due date must be in the future")
        XCTAssertEqual(
            calendar.startOfDay(for: newDueDate), calendar.startOfDay(for: expected),
            "Next occurrence should be exactly one week after the missed day")
    }

    func testWeeklyRepeatOnDueYesterdaySchedulesNextMatchingWeekday() throws {
        // Arrange - due yesterday; repeatOn includes a weekday later this week or next
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date()))!
        let yesterdayWeekday = calendar.component(.weekday, from: yesterday)
        let todoItem = TodoItem(
            title: "Chore",
            details: "",
            dueDate: yesterday,
            recurrenceFrequency: .weekly,
            recurrenceType: .fixed,
            recurrenceInterval: 1,
            repeatOn: [dayOfWeek(forWeekday: yesterdayWeekday)],
            owner: user!
        )
        context.insert(todoItem)

        // Act
        todoItem.markAsDone(currentUser: user)

        // Assert
        let newDueDate = try XCTUnwrap(todoItem.dueDate)
        let expected = calendar.date(byAdding: .weekOfYear, value: 1, to: yesterday)!
        XCTAssertTrue(newDueDate > Date(), "Due date must be in the future")
        XCTAssertEqual(
            calendar.startOfDay(for: newDueDate), calendar.startOfDay(for: expected))
    }
}
