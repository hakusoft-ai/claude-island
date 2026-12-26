import Foundation

public enum SettingsSection: String, CaseIterable, Sendable, Codable {
    case general, appearance, display, refresh, alerts, apiKeys, history, account, advanced, about

    public var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .account: return "Account"
        case .refresh: return "Refresh"
        case .display: return "Menu bar & island"
        case .alerts: return "Alerts"
        case .apiKeys: return "API keys"
        case .history: return "History"
        case .advanced: return "Advanced"
        case .about: return "About"
        }
    }
}

public struct SettingDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let keywords: [String]
    public let section: SettingsSection
}

/// Search is a filter over this list, nothing more (final-plan Step 1, feedback A1).
public enum SettingsRegistry {
    public static let all: [SettingDescriptor] = [
        .init(id: "general.codex", title: "Codex", keywords: ["openai", "services", "logs", "sessions", "track", "claude"], section: .general),
        .init(id: "general.menuBarServices", title: "Menu bar shows", keywords: ["services", "claude", "codex", "both", "menu bar item"], section: .general),
        .init(id: "general.launchAtLogin", title: "Launch at login", keywords: ["startup", "login item"], section: .general),
        .init(id: "appearance.theme", title: "Appearance", keywords: ["system", "theme", "light", "dark", "mode"], section: .appearance),
        .init(id: "appearance.popoverStyle", title: "Popover style", keywords: ["rings", "bars", "pace charts", "meter"], section: .appearance),
        .init(id: "appearance.usedRemaining", title: "Show used or remaining", keywords: ["percent", "left"], section: .appearance),
        .init(id: "general.updateAutomatic", title: "Check for updates automatically", keywords: ["update", "version", "sparkle", "daily"], section: .general),
        .init(id: "general.updateInstallID", title: "Send an anonymous ID with update checks", keywords: ["privacy", "anonymous", "ID", "count", "telemetry", "analytics"], section: .general),
        .init(id: "general.updateVersion", title: "Check Now", keywords: ["update", "version", "new version", "upgrade"], section: .general),
        .init(id: "general.windows", title: "Windows to show", keywords: ["session", "weekly", "fable", "opus", "meters"], section: .general),
        .init(id: "account.email", title: "Signed-in account", keywords: ["email", "plan", "ultra", "max"], section: .account),
        .init(id: "account.reauth", title: "Sign in again", keywords: ["re-authenticate", "login", "expired"], section: .account),
        .init(id: "account.disconnect", title: "Disconnect", keywords: ["stop", "sign out"], section: .account),
        .init(id: "account.signOutClaude", title: "Sign out of Claude Code too", keywords: ["logout", "sign out"], section: .account),
        .init(id: "refresh.session", title: "Session window", keywords: ["5-hour", "cadence", "interval", "frequency"], section: .refresh),
        .init(id: "refresh.weekly", title: "Weekly windows", keywords: ["7-day", "fable", "cadence", "interval"], section: .refresh),
        .init(id: "refresh.nearLimit", title: "Faster near a limit", keywords: ["threshold", "adaptive"], section: .refresh),
        .init(id: "refresh.activity", title: "Follow activity", keywords: ["idle", "smart"], section: .refresh),
        .init(id: "refresh.battery", title: "Stretch on battery or Low Power Mode", keywords: ["power", "energy"], section: .refresh),
        .init(id: "refresh.wake", title: "Refresh on wake", keywords: ["sleep"], section: .refresh),
        .init(id: "refresh.network", title: "Refresh when the network returns", keywords: ["offline", "wifi"], section: .refresh),
        .init(id: "refresh.popover", title: "Refresh when the popover opens", keywords: ["open"], section: .refresh),
        .init(id: "refresh.liveFeed", title: "Live numbers from Claude Code", keywords: ["status line", "statusline", "feed"], section: .refresh),
        .init(id: "refresh.liveSpeed", title: "How live should it feel?", keywords: ["live", "speed", "real-time", "seconds", "preset", "balanced"], section: .refresh),
        .init(id: "refresh.log", title: "Request log", keywords: ["throttle", "429", "requests"], section: .refresh),
        .init(id: "display.menuBarStyle", title: "Menu bar style", keywords: ["icon", "percent", "countdown", "status item", "display"], section: .display),
        .init(id: "display.menuBarWindow", title: "Menu bar window", keywords: ["binding", "auto"], section: .display),
        .init(id: "display.tint", title: "Tint at thresholds", keywords: ["color", "colour"], section: .display),
        .init(id: "display.island", title: "Show Dynamic Island", keywords: ["notch", "island", "pill", "on", "off", "clamshell", "external"], section: .display),
        .init(id: "display.islandMeter", title: "Island meter", keywords: ["notch", "window"], section: .display),
        .init(id: "display.expandOnHover", title: "Expand on hover", keywords: ["notch", "click"], section: .display),
        .init(id: "display.fullscreen", title: "Hide over fullscreen apps", keywords: ["notch", "video"], section: .display),
        .init(id: "display.pulse", title: "Pulse near limits", keywords: ["animation", "reduce motion"], section: .display),
        .init(id: "alerts.thresholds", title: "Alert thresholds", keywords: ["notification", "75", "90", "100", "50"], section: .alerts),
        .init(id: "alerts.codexThresholds", title: "Codex alert thresholds", keywords: ["notification", "75", "90", "100", "50", "openai"], section: .alerts),
        .init(id: "alerts.codexReset", title: "Codex reset notifications", keywords: ["available", "openai"], section: .alerts),
        .init(id: "alerts.reset", title: "Reset notifications", keywords: ["available"], section: .alerts),
        .init(id: "alerts.signIn", title: "Sign-in needed", keywords: ["expired", "notification"], section: .alerts),
        .init(id: "alerts.paused", title: "Data paused", keywords: ["notification", "stale"], section: .alerts),
        .init(id: "apiKeys.enabled", title: "Show API key spend", keywords: ["anthropic", "openai", "console", "cost", "disconnect"], section: .apiKeys),
        .init(id: "apiKeys.visible", title: "Show in popover", keywords: ["hide", "api keys", "groups"], section: .apiKeys),
        .init(id: "apiKeys.anthropic", title: "Anthropic connection", keywords: ["keychain", "organization", "claude", "console", "connect", "remove"], section: .apiKeys),
        .init(id: "apiKeys.openai", title: "OpenAI connection", keywords: ["keychain", "sk-admin", "codex", "connect", "remove"], section: .apiKeys),
        .init(id: "apiKeys.period", title: "Period", keywords: ["month", "30 days", "reset"], section: .apiKeys),
        .init(id: "apiKeys.inactive", title: "Show inactive keys", keywords: ["archived", "expired"], section: .apiKeys),
        .init(id: "apiKeys.budgets", title: "Monthly budget per key", keywords: ["limit", "spend", "dollars"], section: .apiKeys),
        .init(id: "history.keep", title: "Keep history", keywords: ["samples", "chart"], section: .history),
        .init(id: "history.export", title: "Export CSV", keywords: ["download", "csv"], section: .history),
        .init(id: "history.clear", title: "Clear history", keywords: ["delete", "remove"], section: .history),
        .init(id: "advanced.cliPath", title: "Claude Code path", keywords: ["cli", "locate", "binary"], section: .advanced),
        .init(id: "advanced.configDir", title: "Config folder", keywords: ["CLAUDE_CONFIG_DIR", "directory"], section: .advanced),
        .init(id: "advanced.debugLog", title: "Debug log", keywords: ["redacted", "logging"], section: .advanced),
        .init(id: "advanced.diagnostics", title: "Copy diagnostics", keywords: ["bug report", "support"], section: .advanced),
        .init(id: "advanced.reset", title: "Reset app data", keywords: ["erase", "clear"], section: .advanced),
        .init(id: "about.version", title: "Version", keywords: ["about", "licences", "licenses", "build"], section: .about),
        .init(id: "about.website", title: "Hakusoft website", keywords: ["about", "website", "hakusoft"], section: .about),
        .init(id: "about.source", title: "Source code", keywords: ["about", "github", "open source", "licence", "license"], section: .about),
        .init(id: "about.privacy", title: "Privacy", keywords: ["about", "anonymous", "ID", "telemetry", "data"], section: .about),
        .init(id: "about.releaseNotes", title: "Release notes", keywords: ["about", "changelog", "what's new"], section: .about),
        .init(id: "about.issue", title: "Report an issue", keywords: ["about", "github", "bug", "feedback"], section: .about),
    ]

    /// Case- and diacritic-insensitive match on title, keywords and section title. Empty query = all.
    public static func search(_ query: String, in items: [SettingDescriptor] = all) -> [SettingDescriptor] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return items }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return items.filter { item in
            ([item.title, item.section.title] + item.keywords).contains { $0.range(of: needle, options: options) != nil }
        }
    }
}
