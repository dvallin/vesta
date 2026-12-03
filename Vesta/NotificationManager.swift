import UserNotifications
import os

class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    private static let logger = Logger(subsystem: "com.app.Vesta", category: "NotificationManager")

    private override init() {
        super.init()
    }

    /// Configures the notification center delegate. Must be called at launch so
    /// notification taps (deep links) and foreground banners work. Never prompts.
    func setUp() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Requests authorization if the status is undetermined and returns whether
    /// notifications are authorized. This is where the system permission prompt
    /// is shown — lazily, at the first moment a reminder would be scheduled.
    private func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                let granted = try await center.requestAuthorization(options: [
                    .alert, .badge, .sound,
                ])
                if granted {
                    Self.logger.info("Notification permission granted")
                }
                return granted
            } catch {
                Self.logger.error("Notification permission error: \(error.localizedDescription)")
                return false
            }
        @unknown default:
            return false
        }
    }

    /// Whether notifications are authorized, without prompting.
    private func isAuthorized() async -> Bool {
        switch await UNUserNotificationCenter.current().notificationSettings()
            .authorizationStatus
        {
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
    }

    func scheduleNotification(for item: TodoItem, promptIfNeeded: Bool = true) {
        // Cancel any existing notification for this item
        cancelNotification(for: item)

        // Use rescheduleDate if present, otherwise dueDate
        let effectiveDueDate = item.rescheduleDate ?? item.dueDate
        guard let dueDate = effectiveDueDate, !item.isCompleted else { return }

        // Don't notify all-day items
        guard !item.ignoreTimeComponent else { return }

        // For time-specific items, notify 15 minutes before
        let triggerDate = dueDate.addingTimeInterval(-15 * 60)

        // Only schedule if the trigger time is in the future
        guard triggerDate > Date() else { return }

        // Extract Sendable values before going async — TodoItem is a
        // main-actor SwiftData model and must not cross into the Task.
        let identifier = notificationIdentifier(for: item)
        let title = Self.notificationTitle(for: dueDate)
        let body = Self.notificationBody(for: item)
        let uid = item.uid

        Task {
            let authorized =
                promptIfNeeded
                ? await requestAuthorizationIfNeeded()
                : await isAuthorized()
            guard authorized else { return }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.userInfo = ["todoItemUID": uid]

            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: triggerDate)
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: components, repeats: false)
            let request = UNNotificationRequest(
                identifier: identifier, content: content, trigger: trigger)

            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                Self.logger.error("Error scheduling notification: \(error.localizedDescription)")
            }
        }
    }

    private func notificationIdentifier(for item: TodoItem) -> String {
        return "todo_\(item.uid)"
    }

    // Helper to generate a concise notification title.
    private static func notificationTitle(for dueDate: Date) -> String {
        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short
        let timeString = timeFormatter.string(from: dueDate)
        
        return String(
            format: NSLocalizedString("Due in 15 min at %@", comment: "Notification title with due time"),
            timeString
        )
    }

    // Helper to generate a concise, informative notification body.
    // Note: This is computed at scheduling time (which may be days before delivery),
    // so we avoid relative time like "In X minutes" and show static info instead.
    private static func notificationBody(for item: TodoItem) -> String {
        var lines: [String] = []

        // Start with the todo item title
        lines.append(item.title)

        // Show category if present
        if let category = item.category?.name, !category.isEmpty {
            lines.append(category)
        }

        // Show details if present (truncated to keep notification concise)
        let trimmedDetails = item.details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDetails.isEmpty {
            let maxLength = 80
            let truncated =
                trimmedDetails.count > maxLength
                ? String(trimmedDetails.prefix(maxLength)) + "\u{2026}"
                : trimmedDetails
            lines.append(truncated)
        }

        return lines.joined(separator: "\n")
    }

    func cancelNotification(for item: TodoItem) {
        let identifier = notificationIdentifier(for: item)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            identifier
        ])
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if let todoItemUID = userInfo["todoItemUID"] as? String {
            DispatchQueue.main.async {
                DeepLinkManager.shared.pendingTodoItemUID = todoItemUID
            }
        }
        completionHandler()
    }

    // Handle notifications when app is in the foreground
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
