import Foundation

extension TodoEvent {
    /// Converts the TodoEvent to a DTO (dictionary) for syncing
    func toDTO() -> [String: Any] {
        var dto: [String: Any] = [
            "uid": uid,
            "eventType": eventType.rawValue,
            "completedAt": completedAt,
        ]
        dto["previousDueDate"] = previousDueDate as Any
        dto["previousRescheduleDate"] = previousRescheduleDate as Any
        return dto
    }

    /// Creates a TodoEvent from a DTO (Data Transfer Object).
    ///
    /// Strict parsing: events with an unknown `eventType` or a missing
    /// `completedAt` are rejected instead of being completed with fabricated
    /// defaults — events feed the streak logic, so invented timestamps or
    /// misclassified types would corrupt it.
    static func fromDTO(_ data: [String: Any], todoItem: TodoItem?) -> TodoEvent? {
        guard let eventTypeRaw = data["eventType"] as? String,
            let eventType = TodoEventType(rawValue: eventTypeRaw),
            let completedAt = data["completedAt"] as? Date
        else { return nil }

        return TodoEvent(
            eventType: eventType,
            completedAt: completedAt,
            todoItem: todoItem,
            previousDueDate: data["previousDueDate"] as? Date,
            previousRescheduleDate: data["previousRescheduleDate"] as? Date
        )
    }
}
