import AppKit
import Observation
import TokenMonitorCore
import TokenMonitorServices

/// Every user setting, persisted in UserDefaults. No secrets. Setting ids match `SettingsRegistry`.
@MainActor
@Observable
final class Preferences {
    enum Appearance: String, CaseIterable {
        case light, dark, system

        var override: NSAppearance? {
            switch self {
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            case .system: nil
            }
        }
    }

    enum PopoverStyle: String, CaseIterable { case pace, bars, rings }

    @ObservationIgnored private let defaults: UserDefaults

    var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var refresh: RefreshSettings { didSet { save(refresh, "refresh") } }
    var alerts: AlertSettings { didSet { save(alerts, "alerts") } }
    var menuBarStyle: MenuBarStyle { didSet { defaults.set(menuBarStyle.rawValue, forKey: "menuBarStyle") } }
    var bindingWindow: String? { didSet { defaults.set(bindingWindow, forKey: "bindingWindow") } }
    var popoverStyle: PopoverStyle { didSet { defaults.set(popoverStyle.rawValue, forKey: "popoverStyle") } }
    var showRemaining: Bool { didSet { defaults.set(showRemaining, forKey: "showRemaining") } }
    var hiddenWindows: Set<String> { didSet { defaults.set(Array(hiddenWindows), forKey: "hiddenWindows") } }
    var tintAtThresholds: Bool { didSet { defaults.set(tintAtThresholds, forKey: "tint") } }
    var islandMode: IslandMode { didSet { defaults.set(islandMode.rawValue, forKey: "islandMode") } }
    var islandWindow: String? { didSet { defaults.set(islandWindow, forKey: "islandWindow") } }
    var expandOnHover: Bool { didSet { defaults.set(expandOnHover, forKey: "expandOnHover") } }
    /// No setting: with the island on, a display without a notch always gets the floating pill.
    var pillWithoutNotch: Bool { true }
    /// The island is simply on or off (user decision 2026-11-19); "When notable" is no longer offered.
    var showIsland: Bool {
        get { islandMode != .off }
        set { islandMode = newValue ? .always : .off }
    }
    var hideOverFullscreen: Bool { didSet { defaults.set(hideOverFullscreen, forKey: "hideFullscreen") } }
    var pulse: Bool { didSet { defaults.set(pulse, forKey: "pulse") } }
    var liveFeed: Bool { didSet { defaults.set(liveFeed, forKey: "liveFeed") } }
    var liveUpdateSpeed: LiveSpeed { didSet { defaults.set(liveUpdateSpeed.rawValue, forKey: "liveUpdateSpeed") } }
    var keepHistory: Bool { didSet { defaults.set(keepHistory, forKey: "keepHistory") } }
    var disconnected: Bool { didSet { defaults.set(disconnected, forKey: "disconnected") } }
    var claudePathOverride: String? { didSet { defaults.set(claudePathOverride, forKey: "claudePath") } }
    var debugLog: Bool { didSet { defaults.set(debugLog, forKey: "debugLog") } }
    /// Opt-in API key spend (mockups/api-keys.html). Off by default; the Admin key itself lives in the Keychain, never here.
    var apiKeysEnabled: Bool { didSet { defaults.set(apiKeysEnabled, forKey: "apiKeysEnabled") } }
    /// Monthly budget per API key id, in cents. A key without an entry has no budget.
    var apiKeyBudgets: [String: Int] { didSet { save(apiKeyBudgets, "apiKeyBudgets") } }
    var apiKeysShowInactive: Bool { didSet { defaults.set(apiKeysShowInactive, forKey: "apiKeysShowInactive") } }
    var apiKeyPeriod: APIKeyPeriod { didSet { defaults.set(apiKeyPeriod.rawValue, forKey: "apiKeyPeriod") } }
    /// Hides the API key groups from the popover without disconnecting: keys, budgets and connections stay saved, and nothing is fetched.
    var apiKeysVisibleInPopover: Bool { didSet { defaults.set(apiKeysVisibleInPopover, forKey: "apiKeysVisibleInPopover") } }
    /// Whether each provider's API keys group is unfolded in the popover (folded by default).
    var anthropicKeysExpanded: Bool { didSet { defaults.set(anthropicKeysExpanded, forKey: "anthropicKeysExpanded") } }
    var openAIKeysExpanded: Bool { didSet { defaults.set(openAIKeysExpanded, forKey: "openAIKeysExpanded") } }
    /// Whether each service's Tokens row is unfolded in the popover (folded by default).
    var claudeTokensExpanded: Bool { didSet { defaults.set(claudeTokensExpanded, forKey: "claudeTokensExpanded") } }
    var codexTokensExpanded: Bool { didSet { defaults.set(codexTokensExpanded, forKey: "codexTokensExpanded") } }
    /// Codex tracking from Codex's own local session logs (mockups/claude-and-codex.html). Off until the user turns it on in
    /// Settings › General › Services: Codex being installed on the Mac is not the same as wanting it in the menu bar.
    var codexEnabled: Bool { didSet { defaults.set(codexEnabled, forKey: "codexEnabled") } }
    /// Which services the menu bar item shows when Codex is available.
    var menuBarServices: MenuBarServices { didSet { defaults.set(menuBarServices.rawValue, forKey: "menuBarServices") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        refresh = (Self.load(RefreshSettings.self, "refresh", defaults) ?? RefreshSettings()).validated()
        alerts = Self.load(AlertSettings.self, "alerts", defaults) ?? AlertSettings()
        menuBarStyle = MenuBarStyle.migrated(defaults.string(forKey: "menuBarStyle"))   // retired Pace → live ring
        bindingWindow = defaults.string(forKey: "bindingWindow")
        popoverStyle = PopoverStyle(rawValue: defaults.string(forKey: "popoverStyle") ?? "") ?? .pace
        showRemaining = defaults.bool(forKey: "showRemaining")
        hiddenWindows = Set(defaults.stringArray(forKey: "hiddenWindows") ?? [])
        tintAtThresholds = defaults.object(forKey: "tint") as? Bool ?? false
        let storedMode = IslandMode(rawValue: defaults.string(forKey: "islandMode") ?? "") ?? .always
        islandMode = storedMode == .notable ? .always : storedMode   // migrate the retired mode
        islandWindow = defaults.string(forKey: "islandWindow")
        expandOnHover = defaults.object(forKey: "expandOnHover") as? Bool ?? true
        hideOverFullscreen = defaults.object(forKey: "hideFullscreen") as? Bool ?? true
        pulse = defaults.object(forKey: "pulse") as? Bool ?? true
        liveFeed = defaults.bool(forKey: "liveFeed")
        liveUpdateSpeed = LiveSpeed(rawValue: defaults.string(forKey: "liveUpdateSpeed") ?? "") ?? .default
        keepHistory = defaults.object(forKey: "keepHistory") as? Bool ?? true
        disconnected = defaults.bool(forKey: "disconnected")
        claudePathOverride = defaults.string(forKey: "claudePath")
        debugLog = defaults.bool(forKey: "debugLog")
        apiKeysEnabled = defaults.bool(forKey: "apiKeysEnabled")
        apiKeyBudgets = Self.load([String: Int].self, "apiKeyBudgets", defaults) ?? [:]
        apiKeysShowInactive = defaults.bool(forKey: "apiKeysShowInactive")
        apiKeyPeriod = APIKeyPeriod(rawValue: defaults.string(forKey: "apiKeyPeriod") ?? "") ?? .calendarMonth
        apiKeysVisibleInPopover = defaults.object(forKey: "apiKeysVisibleInPopover") as? Bool ?? true
        anthropicKeysExpanded = defaults.bool(forKey: "anthropicKeysExpanded")
        openAIKeysExpanded = defaults.bool(forKey: "openAIKeysExpanded")
        claudeTokensExpanded = defaults.bool(forKey: "claudeTokensExpanded")
        codexTokensExpanded = defaults.bool(forKey: "codexTokensExpanded")
        codexEnabled = defaults.bool(forKey: "codexEnabled")
        menuBarServices = MenuBarServices.migrated(defaults.string(forKey: "menuBarServices"))
    }

    /// Removes a throwaway suite and its plist (an emptied domain still leaves the file behind).
    static func discardSuite(_ name: String) {
        UserDefaults.standard.removePersistentDomain(forName: name)
        let plist = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(name).plist")
        guard FileManager.default.fileExists(atPath: plist.path) else { return }
        do { try FileManager.default.removeItem(at: plist) } catch {
            FileHandle.standardError.write(Data("could not remove \(plist.path): \(error)\n".utf8))
        }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
