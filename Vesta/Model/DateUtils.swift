import Foundation

struct DateUtils {
    static let calendar = Calendar.current

    static func setTime(hour: Int, minute: Int, for date: Date? = nil) -> Date? {
        let baseDate = date ?? Date()
        var components = calendar.dateComponents([.year, .month, .day], from: baseDate)
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)
    }

    static func preserveTime(from sourceDate: Date?, applying newDate: Date) -> Date? {
        guard let sourceDate = sourceDate else { return newDate }
        let timeComponents = calendar.dateComponents([.hour, .minute], from: sourceDate)
        return setTime(
            hour: timeComponents.hour ?? 0, minute: timeComponents.minute ?? 0, for: newDate)
    }

    static func todayStartOfday() -> Date {
        let calendar = Calendar.current
        return calendar.startOfDay(for: Date())
    }

    /// Start of tomorrow.
    static func tomorrow() -> Date {
        let today = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: 1, to: today)!
    }

    /// Start of the coming Saturday ("this weekend"): `date` itself when it's
    /// a Saturday, otherwise the next Saturday.
    static func thisWeekendSaturday(after date: Date = Date()) -> Date {
        let day = calendar.startOfDay(for: date)
        if calendar.component(.weekday, from: day) == 7 {  // Saturday
            return day
        }
        return nextWeekday(7, strictlyAfter: day)
    }

    /// Start of next week's Monday — strictly after `date`, so on a Monday
    /// this means the Monday of next week.
    static func nextWeekMonday(after date: Date = Date()) -> Date {
        nextWeekday(2, strictlyAfter: calendar.startOfDay(for: date))
    }

    private static func nextWeekday(_ weekday: Int, strictlyAfter date: Date) -> Date {
        let match = calendar.nextDate(
            after: date,
            matching: DateComponents(weekday: weekday),
            matchingPolicy: .nextTime,
            direction: .forward
        )!
        return calendar.startOfDay(for: match)
    }

    static func mealTime(for mealType: MealType) -> (hour: Int, minute: Int) {
        switch mealType {
        case .breakfast: return (8, 0)
        case .lunch: return (12, 0)
        case .dinner: return (18, 0)
        }
    }

    static func formattedDuration(_ duration: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: duration) ?? ""
    }
}
