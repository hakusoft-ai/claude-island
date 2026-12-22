import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

struct AlertsPane: View {
    @Bindable var preferences: Preferences
    let windows: [UsageWindow]
    /// The Codex windows to offer thresholds for: the newest reading's, or 5-hour and Weekly before there is one.
    var codexWindows: [(id: String, label: String)] = AlertsPane.defaultCodexWindows
    private var showsCodex: Bool { preferences.codexEnabled }
    static let defaultCodexWindows: [(id: String, label: String)] = [(CodexWindow.primaryId, "5-hour"), (CodexWindow.secondaryId, "Weekly")]
    private var permission: NotificationPermission { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "Alerts", lede: "Notifications per usage window. Thresholds are percentages of each window.")
            if permission.isDenied {
                SettingsGroup {
                    SettingRow(title: SettingsCopy.notificationsOffTitle, caption: SettingsCopy.notificationsOffDetail) {
                        Button("Open System Settings", action: Self.openNotificationSettings).buttonStyle(GhostButtonStyle())
                    }
                }
            }
            SettingsGroup(name: "Claude thresholds", anchor: "Alert thresholds", dot: Theme.claudeService) {
                SettingsBlock {
                    thresholdGrid(windows.map { ($0.id, $0.label, $0.label) })
                }
                if windows.isEmpty {
                    SettingRow(title: SettingsCopy.noWindowsTitle, caption: SettingsCopy.noWindowsDetail) { EmptyView() }
                }
            }
            if showsCodex {
                SettingsGroup(name: "Codex thresholds", anchor: "Codex alert thresholds", dot: Theme.codexService) {
                    SettingsBlock {
                        thresholdGrid(codexWindows.map { ($0.id, $0.label, "Codex \($0.label)") })
                    }
                    SwitchRow(title: "Codex reset notifications", caption: "Tell me when a Codex window I had used up becomes available again.",
                              isOn: $preferences.alerts.codexResetAlerts)
                    SettingsBlock {
                        Text("Codex alerts fire when a new Codex reading crosses a threshold, which happens while you're using Codex.")
                            .font(.system(size: 11)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            SettingsGroup(name: "Also notify") {
                SwitchRow(title: "Reset notifications", caption: "Tell me when a window I had used up becomes available again.",
                          isOn: $preferences.alerts.resetNotification)
                SwitchRow(title: "Sign-in needed", caption: "Tell me when Claude Code needs you to sign in again.",
                          isOn: $preferences.alerts.signInNotification)
                SwitchRow(title: "Data paused", caption: "Tell me once when updates pause. Sent once per pause, not repeated.",
                          isOn: $preferences.alerts.dataPausedNotification)
            }
        }
        .task { await permission.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permission.refresh() }      // the user may have just allowed it in System Settings
        }
    }

    private static func openNotificationSettings() {
        // Deep link to Notifications; the plain Settings app opens if macOS ever drops the pane id.
        let urls = ["x-apple.systempreferences:com.apple.Notifications-Settings.extension", "x-apple.systempreferences:"]
        for text in urls { if let url = URL(string: text), NSWorkspace.shared.open(url) { return } }
    }

    /// The 50 / 75 / 90 / 100 % grid: one row per window (id, name shown, name spoken).
    private func thresholdGrid(_ rows: [(id: String, label: String, spoken: String)]) -> some View {
        Grid(alignment: .center, horizontalSpacing: 18, verticalSpacing: 10) {
            GridRow {
                Text("Window").font(Theme.mono(10)).foregroundStyle(Theme.ink3).gridColumnAlignment(.leading)
                ForEach(AlertSettings.availableThresholds, id: \.self) {
                    Text("\($0)%").font(Theme.mono(10)).foregroundStyle(Theme.ink3)
                }
            }
            ForEach(rows, id: \.id) { row in
                GridRow {
                    Text(row.label).font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                    ForEach(AlertSettings.availableThresholds, id: \.self) { level in
                        Toggle("\(row.spoken) at \(level)%", isOn: binding(row.id, level)).labelsHidden()
                    }
                }
            }
        }
    }

    private func binding(_ id: String, _ level: Int) -> Binding<Bool> {
        Binding(
            get: { preferences.alerts.enabled(for: id).contains(level) },
            set: { on in
                var set = preferences.alerts.enabled(for: id)
                if on { set.insert(level) } else { set.remove(level) }
                preferences.alerts.thresholds[id] = set
            })
    }
}
