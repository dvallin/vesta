import SwiftData
import XCTest

@testable import Vesta

/// Tests for the strict, unified streak definition:
/// on-time rule (whole-day vs. timed), consecutive counting, gap detection and break-on-skip.
final class TodoItemStreakTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var user: User!

    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: Date()) }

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

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: today)!
    }

    private func makeDailyFixedItem(dueDate: Date? = nil) -> TodoItem {
        let item = TodoItem(
            title: "Habit",
            details: "",
            dueDate: dueDate ?? today,
            recurrenceFrequency: .daily,
            recurrenceType: .fixed,
            recurrenceInterval: 1,
            ignoreTimeComponent: true,
            owner: user!
        )
        context.insert(item)
        return item
    }

    @discardableResult
    private func addEvent(
        to item: TodoItem, type: TodoEventType, completedAt: Date, previousDueDate: Date?,
        previousRescheduleDate: Date? = nil
    ) -> TodoEvent {
        let event = TodoEvent(
            eventType: type,
            completedAt: completedAt,
            todoItem: item,
            previousDueDate: previousDueDate,
            previousRescheduleDate: previousRescheduleDate
        )
        item.events.append(event)
        return event
    }

    /// Noon of the given day offset (an on-time completion for a whole-day item due that day).
    private func noon(_ dayOffset: Int) -> Date {
        day(dayOffset).addingTimeInterval(12 * 3600)
    }

    // MARK: - On-time rule (whole-day)

    func testIsCompletedOnTimeWholeDay() throws {
        let item = makeDailyFixedItem()
        let dueDate = day(-1)

        // Same calendar day counts
        XCTAssertTrue(item.isCompletedOnTime(completedAt: noon(-1), for: dueDate))
        // Early completion counts
        XCTAssertTrue(item.isCompletedOnTime(completedAt: noon(-3), for: dueDate))
        // Next day does not count
        XCTAssertFalse(item.isCompletedOnTime(completedAt: noon(0), for: dueDate))
        // Exactly at the next day's start boundary does not count
        XCTAssertFalse(item.isCompletedOnTime(completedAt: day(0), for: dueDate))
    }

    // MARK: - On-time rule (timed, keeps +8h tolerance)

    func testIsCompletedOnTimeTimed() throws {
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = 20
        components.minute = 0
        let dueDate = calendar.date(from: components)!

        let item = TodoItem(
            title: "Evening Habit",
            details: "",
            dueDate: dueDate,
            recurrenceFrequency: .daily,
            recurrenceType: .fixed,
            recurrenceInterval: 1,
            ignoreTimeComponent: false,
            owner: user!
        )
        context.insert(item)

        // Within tolerance: deadline is max(end of day, dueDate + 8h) = 4am next day
        XCTAssertTrue(
            item.isCompletedOnTime(completedAt: dueDate.addingTimeInterval(4 * 3600), for: dueDate))
        // Past the tolerance
        XCTAssertFalse(
            item.isCompletedOnTime(
                completedAt: dueDate.addingTimeInterval(20 * 3600), for: dueDate))
    }

    // MARK: - currentStreak

    func testCurrentStreakCountsConsecutiveOnTimeCompletions() throws {
        let item = makeDailyFixedItem()
        addEvent(to: item, type: .completed, completedAt: noon(-3), previousDueDate: day(-3))
        addEvent(to: item, type: .completed, completedAt: noon(-2), previousDueDate: day(-2))
        addEvent(to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-1))

        XCTAssertEqual(item.currentStreak, 3)
        XCTAssertEqual(item.bestStreak, 3)
    }

    func testCurrentStreakBreaksOnLateCompletion() throws {
        let item = makeDailyFixedItem()
        addEvent(to: item, type: .completed, completedAt: noon(-5), previousDueDate: day(-5))
        addEvent(to: item, type: .completed, completedAt: noon(-4), previousDueDate: day(-4))
        addEvent(to: item, type: .completed, completedAt: noon(-3), previousDueDate: day(-3))
        // Late: due on day -2, completed on day -1
        addEvent(to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-2))
        addEvent(to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-1))

        XCTAssertEqual(
            item.currentStreak, 1, "Only completions after the late one should count")
        XCTAssertEqual(item.bestStreak, 3, "Best streak keeps the longest clean run")
    }

    func testCurrentStreakBreaksOnMissedOccurrence() throws {
        let item = makeDailyFixedItem()
        addEvent(to: item, type: .completed, completedAt: noon(-4), previousDueDate: day(-4))
        addEvent(to: item, type: .completed, completedAt: noon(-3), previousDueDate: day(-3))
        // day -2 passed with no event at all (missed occurrence)
        addEvent(to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-1))

        XCTAssertEqual(
            item.currentStreak, 1,
            "A gap with no event must break the streak, leaving only the latest completion")
        XCTAssertEqual(item.bestStreak, 2, "Best streak keeps the run before the gap")
    }

    func testCurrentStreakBreaksOnSkippedOccurrence() throws {
        let item = makeDailyFixedItem()
        addEvent(to: item, type: .completed, completedAt: noon(-3), previousDueDate: day(-3))
        addEvent(to: item, type: .skipped, completedAt: noon(-2), previousDueDate: day(-2))
        addEvent(to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-1))

        // The skip at day -2 broke the run, so only the completion after the
        // skip counts towards the current streak.
        XCTAssertEqual(
            item.currentStreak, 1,
            "A skipped occurrence must break the streak")
        XCTAssertEqual(
            item.bestStreak, 1,
            "The completion before and after the skip are separate runs")
    }

    func testCurrentStreakIsZeroWhenCurrentOccurrenceMissed() throws {
        // Current due date is 3 days in the past, so its streak deadline has passed
        let item = makeDailyFixedItem(dueDate: day(-3))
        addEvent(to: item, type: .completed, completedAt: noon(-5), previousDueDate: day(-5))
        addEvent(to: item, type: .completed, completedAt: noon(-4), previousDueDate: day(-4))

        XCTAssertEqual(
            item.currentStreak, 0, "Pending occurrence past its deadline zeroes the streak")
        XCTAssertEqual(item.bestStreak, 2, "Best streak is unaffected by the pending miss")
    }

    func testCurrentStreakFlexibleRecurrenceIgnoresGaps() throws {
        // Flexible recurrence anchors to completion time, so gaps are impossible by design
        let item = TodoItem(
            title: "Flexible Habit",
            details: "",
            dueDate: today,
            recurrenceFrequency: .daily,
            recurrenceType: .flexible,
            recurrenceInterval: 1,
            ignoreTimeComponent: true,
            owner: user!
        )
        context.insert(item)

        // Due dates 3 days apart (would be a gap for a fixed recurrence)
        addEvent(to: item, type: .completed, completedAt: noon(-4), previousDueDate: day(-4))
        addEvent(to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-1))

        XCTAssertEqual(item.currentStreak, 2, "Flexible recurrence must not apply gap detection")
        XCTAssertEqual(item.bestStreak, 2)
    }

    // MARK: - Rescheduled completions

    func testRescheduledCompletionIsLate() throws {
        let item = makeDailyFixedItem()
        // Completed on the due day, but the occurrence was moved a day later
        addEvent(
            to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-1),
            previousRescheduleDate: day(0))

        XCTAssertEqual(item.currentStreak, 0, "A rescheduled completion must count as late")
    }

    func testCompletionRescheduledBeforeDueCountsAsOnTime() throws {
        let item = makeDailyFixedItem()
        // Finished early: the occurrence due tomorrow was rescheduled to two days ago
        addEvent(
            to: item, type: .completed, completedAt: noon(-2), previousDueDate: day(0),
            previousRescheduleDate: day(-2))

        XCTAssertEqual(
            item.currentStreak, 1,
            "Finishing an occurrence before its due date keeps the streak")
    }

    func testRescheduleToSameDayDoesNotBreakStreak() throws {
        let item = makeDailyFixedItem()
        addEvent(
            to: item, type: .completed, completedAt: noon(-1), previousDueDate: day(-1),
            previousRescheduleDate: day(-1))

        XCTAssertEqual(item.currentStreak, 1, "A reschedule to the same date is a no-op")
    }

    func testRescheduledCompletionIsLateDespiteStreakTolerance() throws {
        let item = TodoItem(
            title: "Evening Habit",
            details: "",
            dueDate: today,
            recurrenceFrequency: .daily,
            recurrenceType: .fixed,
            recurrenceInterval: 1,
            ignoreTimeComponent: false,
            owner: user!
        )
        context.insert(item)

        let dueDate = day(-1).addingTimeInterval(20 * 3600)  // yesterday 20:00
        // Today 02:00 - inside the +8h tolerance of the original due date
        let completedAt = dueDate.addingTimeInterval(6 * 3600)
        addEvent(
            to: item, type: .completed, completedAt: completedAt, previousDueDate: dueDate,
            previousRescheduleDate: day(0).addingTimeInterval(20 * 3600))

        XCTAssertEqual(
            item.currentStreak, 0,
            "Rescheduling must make the completion late even inside the tolerance")
    }
}
