import XCTest

@testable import Vesta

/// Tests for `TodoItem.reschedule(to:)` — occurrence-level rescheduling that
/// leaves the recurrence schedule (dueDate) intact.
final class TodoItemRescheduleTests: XCTestCase {
    private let calendar = DateUtils.calendar
    private var user: User!

    override func setUp() {
        super.setUp()
        user = Fixtures.createUser()
        user.uid = "reschedule-tests-user"
    }

    override func tearDown() {
        user = nil
        super.tearDown()
    }

    private func day(_ offset: Int, hour: Int = 0, minute: Int = 0) -> Date {
        let start = calendar.startOfDay(for: Date())
        let day = calendar.date(byAdding: .day, value: offset, to: start)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    func testRescheduleTimedTaskPreservesTime() {
        let item = TodoItem(
            title: "Timed", details: "", dueDate: day(-2, hour: 14, minute: 30),
            ignoreTimeComponent: false, owner: user)
        let originalDueDate = item.dueDate

        item.reschedule(to: day(1), currentUser: user)

        // Occurrence moved to tomorrow at the same time; schedule untouched
        XCTAssertEqual(item.dueDate, originalDueDate)
        XCTAssertEqual(item.rescheduleDate, day(1, hour: 14, minute: 30))
        XCTAssertTrue(item.dirty)
    }

    func testRescheduleAllDayTaskLandsOnStartOfDay() {
        let item = TodoItem(
            title: "All day", details: "", dueDate: day(-2),
            ignoreTimeComponent: true, owner: user)

        item.reschedule(to: day(1), currentUser: user)

        XCTAssertEqual(item.rescheduleDate, day(1))
    }

    func testRescheduledOverdueTaskIsNoLongerOverdue() {
        let item = TodoItem(
            title: "Overdue", details: "", dueDate: day(-2),
            ignoreTimeComponent: true, owner: user)
        XCTAssertTrue(item.needsReschedule)

        item.reschedule(to: day(0), currentUser: user)

        XCTAssertFalse(item.needsReschedule)
        XCTAssertFalse(item.isOverdue)
        XCTAssertTrue(item.isToday)
    }

    func testRescheduleToFutureLeavesTodayView() {
        let item = TodoItem(
            title: "Overdue", details: "", dueDate: day(-2),
            ignoreTimeComponent: true, owner: user)

        item.reschedule(to: day(3), currentUser: user)

        XCTAssertFalse(item.isToday)
        XCTAssertFalse(item.isOverdue)
    }

    func testRescheduleRecurringTaskKeepsScheduleIntact() {
        let item = TodoItem(
            title: "Recurring", details: "", dueDate: day(-1, hour: 9),
            recurrenceFrequency: .weekly, recurrenceType: .fixed,
            ignoreTimeComponent: false, owner: user)
        let originalDueDate = item.dueDate

        item.reschedule(to: day(2), currentUser: user)

        // Only the occurrence moved; the weekly schedule is anchored on dueDate
        XCTAssertEqual(item.dueDate, originalDueDate)
        XCTAssertEqual(item.recurrenceFrequency, .weekly)
        XCTAssertEqual(item.rescheduleDate, day(2, hour: 9, minute: 0))
    }

    func testRescheduleTaskWithoutDueDateSchedulesIt() {
        let item = TodoItem(title: "No date", details: "", dueDate: nil, owner: user)

        item.reschedule(to: day(1), currentUser: user)

        // Scheduling, not rescheduling: dueDate is set, no rescheduleDate
        XCTAssertEqual(item.dueDate, day(1))
        XCTAssertNil(item.rescheduleDate)
    }

    func testRescheduleToTodayClearsBannerEligibility() {
        let item = TodoItem(
            title: "Overdue", details: "", dueDate: day(-5), owner: user)
        XCTAssertTrue(item.needsReschedule)

        item.reschedule(to: DateUtils.todayStartOfday(), currentUser: user)

        XCTAssertFalse(item.needsReschedule)
    }
}
