import XCTest

@testable import Vesta

/// Tests for the quick-reschedule date targets.
final class DateUtilsTests: XCTestCase {
    private let calendar = DateUtils.calendar

    /// 2026-09-28 is a Monday.
    private func makeDate(year: Int = 2026, month: Int = 9, day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testTomorrowIsStartOfNextDay() {
        let today = calendar.startOfDay(for: Date())
        let expected = calendar.date(byAdding: .day, value: 1, to: today)!
        XCTAssertEqual(DateUtils.tomorrow(), expected)
    }

    func testWeekendOnWednesdayIsComingSaturday() {
        let wednesday = makeDate(day: 30)  // 2026-09-30 is a Wednesday
        XCTAssertEqual(DateUtils.thisWeekendSaturday(after: wednesday), makeDate(month: 10, day: 3))
    }

    func testWeekendOnSaturdayIsSameDay() {
        let saturday = makeDate(month: 10, day: 3)  // 2026-10-03 is a Saturday
        XCTAssertEqual(DateUtils.thisWeekendSaturday(after: saturday), saturday)
    }

    func testWeekendOnSundayIsNextSaturday() {
        let sunday = makeDate(month: 10, day: 4)  // 2026-10-04 is a Sunday
        XCTAssertEqual(DateUtils.thisWeekendSaturday(after: sunday), makeDate(month: 10, day: 10))
    }

    func testNextWeekOnMondayIsNextWeeksMonday() {
        let monday = makeDate(day: 28)  // 2026-09-28 is a Monday
        XCTAssertEqual(DateUtils.nextWeekMonday(after: monday), makeDate(month: 10, day: 5))
    }

    func testNextWeekOnFridayIsComingMonday() {
        let friday = makeDate(month: 10, day: 2)  // 2026-10-02 is a Friday
        XCTAssertEqual(DateUtils.nextWeekMonday(after: friday), makeDate(month: 10, day: 5))
    }

    func testNextWeekOnSundayIsTomorrow() {
        let sunday = makeDate(month: 10, day: 4)  // 2026-10-04 is a Sunday
        XCTAssertEqual(DateUtils.nextWeekMonday(after: sunday), makeDate(month: 10, day: 5))
    }

    func testTargetsAreStartOfDay() {
        let evening = calendar.date(
            from: DateComponents(year: 2026, month: 9, day: 30, hour: 22, minute: 45))!
        for target in [
            DateUtils.thisWeekendSaturday(after: evening),
            DateUtils.nextWeekMonday(after: evening),
        ] {
            let components = calendar.dateComponents([.hour, .minute], from: target)
            XCTAssertEqual(components.hour, 0)
            XCTAssertEqual(components.minute, 0)
        }
    }
}
