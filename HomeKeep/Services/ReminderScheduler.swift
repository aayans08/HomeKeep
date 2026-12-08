import Foundation
import SwiftData
import UserNotifications

/// Schedules a local notification for each upkeep task's next due date.
@MainActor
final class ReminderScheduler {
    static let shared = ReminderScheduler()
    private let center = UNUserNotificationCenter.current()
    private let prefix = "homekeep.task."

    private init() {}

    /// Asks for permission the first time; returns whether reminders are allowed.
    @discardableResult
    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func isAuthorized() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    /// Clears HomeKeep's pending reminders and schedules one per active task.
    func refreshAll(in context: ModelContext) async {
        guard await isAuthorized() else { return }
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)

        let tasks = (try? context.fetch(FetchDescriptor<UpkeepTask>())) ?? []
        for task in tasks where task.remindersOn && task.item?.removedAt == nil {
            schedule(task)
        }
    }

    func schedule(_ task: UpkeepTask) {
        let id = prefix + task.uuid.uuidString
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard task.remindersOn, task.nextDue > .now else { return }

        let content = UNMutableNotificationContent()
        let place = [task.item?.spot?.room?.name, task.item?.spot?.name].compactMap { $0 }.joined(separator: " · ")
        content.title = task.title
        content.body = place.isEmpty ? "Due today" : "Due today · \(place)"
        content.sound = .default

        var parts = Calendar.current.dateComponents([.year, .month, .day], from: task.nextDue)
        parts.hour = 9
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
