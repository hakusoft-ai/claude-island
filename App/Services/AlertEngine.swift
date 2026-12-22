import Foundation
import Observation
import TokenMonitorCore
import TokenMonitorServices
import UserNotifications

/// What macOS currently allows this app to post (D-22). Observable, so the Alerts pane shows the
/// "Notifications are off" row as soon as a post or a refresh sees `.denied`.
@MainActor
@Observable
final class NotificationPermission {
    static let shared = NotificationPermission()
    private(set) var status: UNAuthorizationStatus?

    var isDenied: Bool { status == .denied }

    func record(_ status: UNAuthorizationStatus) { self.status = status }

    /// Re-reads the setting. Outside an app bundle (tests, command line) there is nothing to ask.
    func refresh() async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

/// Step 8: turns store events into notifications. Dedupe lives in `AlertRules` (per window per
/// reset period) and in `UsageStore.pause` (once per pause); this type only posts.
@MainActor
final class AlertEngine {
    private let center = UNUserNotificationCenter.current()
    var settings = AlertSettings()
    /// Failures to post (permission off, add failed) go here; the app routes it to the debug log.
    var log: @Sendable (String) -> Void = { _ in }

    func handle(_ event: StoreEvent) {
        guard let content = Self.content(for: event, settings: settings) else { return }
        Task { await post(content, id: Self.identifier(for: event)) }
    }

    /// A Codex alert (mockups/codex-alerts-age.html 3). Its copy is built in the package, where it is tested.
    func handle(_ alert: CodexAlert, now: Date) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body(now: now)
        Task { await post(content, id: alert.identifier) }
    }

    // MARK: Codex "available again" (scheduled, so it arrives at the reset and not on the next time Codex is used)

    /// Hands the system the notifications for the moment each used-up Codex window opens. Scheduling is by identifier (window and
    /// period): one already pending stays, an older period's is replaced, so nothing is ever scheduled twice.
    func scheduleCodexResets(_ plan: (schedule: [CodexScheduledReset], clear: [String]), now: Date) {
        guard !plan.schedule.isEmpty || !plan.clear.isEmpty else { return }
        Task {
            let pending = await center.pendingNotificationRequests().map(\.identifier)
                .filter { $0.hasPrefix(CodexScheduledReset.identifierPrefix) }
            let wanted = Set(plan.schedule.map(\.identifier))
            let windows = Set(plan.clear + plan.schedule.map(\.alert.windowId))
            let stale = pending.filter { id in
                !wanted.contains(id) && windows.contains { id.hasPrefix(CodexScheduledReset.identifierPrefix + $0 + ".") }
            }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
            for item in plan.schedule where !pending.contains(item.identifier) {
                let content = UNMutableNotificationContent()
                content.title = item.alert.title
                content.body = item.alert.body(now: item.fireAt)
                guard await permitted() else { log("scheduled \(item.identifier) dropped: permission is off"); continue }
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.fireAt)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                do { try await center.add(UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger)) }
                catch { log("scheduling \(item.identifier) failed: \(error)") }
            }
        }
    }

    /// Codex or its reset alerts turned off: nothing may fire later.
    func cancelCodexResets() {
        Task {
            let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(CodexScheduledReset.identifierPrefix) }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
    }

    static func content(for event: StoreEvent, settings: AlertSettings) -> UNMutableNotificationContent? {
        let content = UNMutableNotificationContent()
        switch event {
        case .alert(.threshold(_, let label, let threshold, let used)):
            content.title = threshold >= 100 ? "\(label) limit reached" : "\(label) at \(Int(used.rounded())) %"
            content.body = threshold >= 100 ? "Usage is over the limit until the window resets." : "Passed your \(threshold) % alert."
        case .alert(.windowReset(_, let label)):
            content.title = "\(label) is available again"
            content.body = "The window has reset."
        case .signInNeeded:
            guard settings.signInNotification else { return nil }
            content.title = "Sign-in needed"
            content.body = "Claude Code is no longer signed in on this Mac."
        case .dataPaused:
            guard settings.dataPausedNotification else { return nil }
            content.title = "Data paused"
            content.body = "Open Claude Code or sign in again to resume updates."
        case .accountChanged:
            return nil  // shown in the popover, not as a notification
        }
        return content
    }

    static func identifier(for event: StoreEvent) -> String {
        switch event {
        case .alert(.threshold(let id, _, let threshold, _)): return "threshold.\(id).\(threshold)"
        case .alert(.windowReset(let id, _)): return "reset.\(id)"
        case .signInNeeded: return "signin"
        case .dataPaused: return "paused"
        case .accountChanged: return "account"
        }
    }

    /// Re-reads the permission (D-22), asking once if it was never decided.
    private func permitted() async -> Bool {
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch { log("notification permission request failed: \(error)") }
            status = await center.notificationSettings().authorizationStatus
        }
        NotificationPermission.shared.record(status)
        return status == .authorized || status == .provisional
    }

    private func post(_ content: UNMutableNotificationContent, id: String) async {
        // Re-read the permission before every post: the user can change it in System Settings at any time (D-22).
        guard await permitted() else {
            log("notification \(id) dropped: permission is off")
            return
        }
        do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) } catch {
            log("notification \(id) failed: \(error)")
        }
    }
}
