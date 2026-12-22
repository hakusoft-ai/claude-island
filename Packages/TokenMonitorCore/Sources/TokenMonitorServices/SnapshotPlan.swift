import Foundation

/// A surface the offscreen `--snapshot` mode can render to PNG. The raw value is the file-name part.
public enum SnapshotSurface: String, Sendable, CaseIterable {
    case popover
    case codexPopover = "codex-popover"
    case statusItem = "status-item"
    case notchCompact = "notch-compact"
    case notchExpanded = "notch-expanded"
    case onboarding
    case settings
    /// Settings › Alerts, for the scenarios where Codex adds a group there.
    case settingsAlerts = "alerts"
    case history
}

extension DemoScenario {
    /// Which surfaces `--snapshot` renders for this scenario, following its final-plan §7.2 rows:
    /// onboarding rows get the onboarding card, settings and history rows get the settings window
    /// at the right pane, and every other row gets the popover, status-item label and both island sizes.
    public var snapshotSurfaces: [SnapshotSurface] {
        if previewUpdateVersion != nil { return [.statusItem] }   // update-available: the menu bar item only
        if demoAPIKeys != nil { return [.popover, .settings] }   // api-keys*: the groups, and the Settings page behind them
        if demoCodex != nil { return [.popover, .codexPopover, .statusItem, .notchCompact, .notchExpanded, .settings, .settingsAlerts] }   // claude-and-codex, codex-stale
        if liveFeed != nil { return [.popover, .notchCompact, .settings] }   // live-feed-*: the three places it shows
        switch surface {
        case .onboarding: return [.onboarding, .statusItem]
        case .settings: return [.settings]
        case .history: return [.history]
        case .popover, .notch: return [.popover, .statusItem, .notchCompact, .notchExpanded]
        }
    }
}
