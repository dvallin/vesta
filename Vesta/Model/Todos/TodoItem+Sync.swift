import Foundation
import SwiftData

extension TodoItem {
    /// Converts the TodoItem entity to a DTO (Data Transfer Object) for API syncing
    func toDTO() -> [String: Any] {
        var dto: [String: Any] = [
            "entityType": "TodoItem",
            "localRevision": localRevision,
            "uid": uid,
            "ownerId": owner?.uid ?? "",
            "isShared": isShared,

            "title": title,
            "details": details,
            "isCompleted": isCompleted,
            "ignoreTimeComponent": ignoreTimeComponent,
            "priority": priority,
            "deletedAt": deletedAt as Any,
            "expireAt": expireAt as Any,
        ]

        // Add optional properties (always include to ensure nil values are synced)
        dto["dueDate"] = dueDate as Any
        dto["rescheduleDate"] = rescheduleDate as Any
        dto["recurrenceFrequency"] = recurrenceFrequency?.rawValue as Any
        dto["recurrenceType"] = recurrenceType?.rawValue as Any
        dto["recurrenceInterval"] = recurrenceInterval as Any
        dto["repeatOn"] = repeatOn?.map { $0.rawValue } as Any

        // Add relationship references (always include to ensure nil values are synced)
        dto["categoryName"] = category?.name as Any
        dto["mealId"] = meal?.uid as Any
        dto["shoppingListItemId"] = shoppingListItem?.uid as Any

        // Add events for analytics (was completionEvents)
        dto["events"] = events.map { $0.toDTO() }

        return dto
    }

    // Method to update properties directly from a DTO during sync operations without triggering events
    func update(from dto: [String: Any]) {
        if dto.keys.contains("deletedAt") {
            self.deletedAt = dto["deletedAt"] as? Date
        }
        if dto.keys.contains("expireAt") {
            self.expireAt = dto["expireAt"] as? Date
        }
        if let isShared = dto["isShared"] as? Bool {
            self.isShared = isShared
        }

        if let title = dto["title"] as? String {
            self.title = title
        }
        if let details = dto["details"] as? String {
            self.details = details
        }
        if dto.keys.contains("dueDate") {
            self.dueDate = dto["dueDate"] as? Date
        }
        if dto.keys.contains("rescheduleDate") {
            self.rescheduleDate = dto["rescheduleDate"] as? Date
        }
        if let isCompleted = dto["isCompleted"] as? Bool {
            self.isCompleted = isCompleted
        }
        if let ignoreTimeComponent = dto["ignoreTimeComponent"] as? Bool {
            self.ignoreTimeComponent = ignoreTimeComponent
        }
        if let priority = dto["priority"] as? Int {
            self.priority = priority
        }
        if dto.keys.contains("recurrenceFrequency") {
            if let recurrenceFrequencyRaw = dto["recurrenceFrequency"] as? String {
                self.recurrenceFrequency = RecurrenceFrequency(rawValue: recurrenceFrequencyRaw)
            } else {
                self.recurrenceFrequency = nil
            }
        }
        if dto.keys.contains("recurrenceType") {
            if let recurrenceTypeRaw = dto["recurrenceType"] as? String {
                self.recurrenceType = RecurrenceType(rawValue: recurrenceTypeRaw)
            } else {
                self.recurrenceType = nil
            }
        }
        if dto.keys.contains("recurrenceInterval") {
            if let interval = dto["recurrenceInterval"] as? Int,
                TodoItem.isValidRecurrenceInterval(interval)
            {
                self.recurrenceInterval = interval
            } else {
                // Sanitize invalid (0/negative) or absent intervals coming from sync
                self.recurrenceInterval = nil
            }
        }
        if dto.keys.contains("repeatOn") {
            if let repeatOnRaw = dto["repeatOn"] as? [String] {
                self.repeatOn = repeatOnRaw.compactMap { DayOfWeek(rawValue: $0) }
            } else {
                self.repeatOn = nil
            }
        }

        // Update events from DTOs (was completionEvents)
        if let eventsDTOs = dto["events"] as? [[String: Any]] {
            self.events.removeAll()
            for eventDTO in eventsDTOs {
                if let event = TodoEvent.fromDTO(eventDTO, todoItem: self) {
                    self.events.append(event)
                }
            }
        }
    }
}
