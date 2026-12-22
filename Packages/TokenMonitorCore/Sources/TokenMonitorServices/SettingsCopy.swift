import Foundation
import TokenMonitorCore

/// Copy and small decisions behind the Settings panes (CP7 batch B3). Text is the approved copy in
/// mockups/fixes-batch-b.html, verbatim; the panes only lay it out.
public enum SettingsCopy {
    // MARK: Refresh cadence (D-39, D-47, D-43)

    /// "every 15 min", "every 30 min (doubled on battery)", "only when you refresh": how often Anthropic
    /// is actually checked, from the shortest applicable cadence.
    public static func cadenceInEffect(_ settings: RefreshSettings, hasSessionWindow: Bool, onBattery: Bool) -> String {
        guard let minutes = shortestMinutes(settings, hasSessionWindow: hasSessionWindow) else { return "only when you refresh" }
        var effective = max(minutes, Int(RefreshLimits.floor / 60))
        let doubled = settings.stretchOnBattery && onBattery
        if doubled { effective = Int(Double(effective) * RefreshLimits.batteryMultiplier) }
        let text = "every \(minutesTitle(effective))"
        return doubled ? "\(text) (doubled on battery)" : text
    }

    /// "15 min", "60 min", "3 h": the interval names the Refresh pane's segments use.
    public static func minutesTitle(_ minutes: Int) -> String {
        minutes >= 180 && minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min"
    }

    public static func liveNumbersCaption(cadence: String) -> String {
        "Session and weekly update as you work. Anthropic is still checked \(cadence), on your Refresh schedule."
    }

    /// "24 / day at this cadence · up to 96 near a limit". The ceiling only appears when near-limit checks can
    /// raise the rate above the base cadence.
    public static func requestEstimate(_ settings: RefreshSettings, hasSessionWindow: Bool) -> String {
        guard let minutes = shortestMinutes(settings, hasSessionWindow: hasSessionWindow) else { return "Manual only" }
        let ceiling = Int(RefreshLimits.capWindow / RefreshLimits.floor) * 24            // 4 per hour, 96 per day
        let base = min(1440 / max(minutes, Int(RefreshLimits.floor / 60)), ceiling)
        let text = "\(base) / day at this cadence"
        return settings.nearLimitEnabled && base < ceiling ? "\(text) · up to \(ceiling) near a limit" : text
    }

    private static func shortestMinutes(_ settings: RefreshSettings, hasSessionWindow: Bool) -> Int? {
        [hasSessionWindow ? settings.session : .manual, settings.weekly].compactMap { cadence -> Int? in
            if case .every(let minutes) = cadence { return minutes }
            return nil
        }.min()
    }

    public static let nearLimitChoices: [Double] = [70, 80, 90]

    /// The offered threshold closest to a stored one (a persisted 75 or 95 still shows a selected choice).
    /// A tie goes to the higher choice.
    public static func nearLimitChoice(for stored: Double) -> Double {
        nearLimitChoices.min { abs($0 - stored) < abs($1 - stored) || (abs($0 - stored) == abs($1 - stored) && $0 > $1) } ?? 80
    }

    public static let nearLimitCaption = "Checks every 15 min once a window passes this, and colours it amber. Choose 70, 80 or 90 %."

    // MARK: Live feed (D-66, D-30, D-20)

    /// The sentence to show when turning Live numbers on or off failed, or nil when it counts as success
    /// (already installed when turning on, not installed when turning off).
    public static func liveFeedFailure(_ error: Error, turningOn: Bool) -> String? {
        if let feed = error as? StatusLineFeed.FeedError {
            switch feed {
            case .alreadyInstalled where turningOn: return nil
            case .notInstalled where !turningOn: return nil
            case .alreadyInstalled, .notInstalled:
                return "Live numbers are in an unexpected state. Turn them off and on again."
            case .malformedSettings:
                return "Claude Code's settings.json isn't valid JSON, so it wasn't changed. Fix the file and try again."
            case .unsupportedStatusLine:
                return "Your status line isn't a command, so it can't be kept alongside live numbers. Nothing was changed."
            case .changedSinceInstall:
                return "Someone changed your status line since it was set up, so it was left alone."
            }
        }
        return "Couldn't change the status line: \(fileFailureReason(error))."
    }

    // MARK: Sign out of Claude Code (D-16)

    public enum SignOutFailure: Equatable, Sendable {
        case cliMissing
        case timedOut
        case exited(Int32)
        case stillSignedIn
    }

    /// nil means the sign-out worked: the command ran, exited 0 in time, and no credential is left.
    public static func signOutOutcome(cliFound: Bool, status: Int32?, timedOut: Bool, credentialStillPresent: Bool) -> SignOutFailure? {
        guard cliFound else { return .cliMissing }
        if timedOut { return .timedOut }
        if let status, status != 0 { return .exited(status) }
        return credentialStillPresent ? .stillSignedIn : nil
    }

    public static func signOutFailure(_ failure: SignOutFailure) -> String {
        switch failure {
        case .cliMissing: return "Claude Code isn't installed, so it couldn't be signed out. Nothing changed."
        case .timedOut: return "Claude Code is still signed in (claude auth logout timed out). Nothing changed."
        case .exited(let status): return "Claude Code is still signed in (claude auth logout exited with \(status)). Nothing changed."
        case .stillSignedIn: return "Claude Code is still signed in. Nothing changed."
        }
    }

    // MARK: Claude Code path (D-44)

    public enum ClaudePathState: Equatable, Sendable {
        case automatic
        case inUse(String)
        case pendingRelaunch(String)
        case unusable(String)

        public var caption: String {
            switch self {
            case .automatic: return "Found automatically"
            case .inUse(let path): return path
            case .pendingRelaunch: return "Takes effect after relaunch."
            case .unusable: return "This file can't be run. Using the automatic path instead."
            }
        }
    }

    /// `active` is the path this launch resolved; the override is only read at launch.
    public static func claudePathState(override: String?, active: String?, isExecutable: (String) -> Bool) -> ClaudePathState {
        guard let override, !override.isEmpty else { return .automatic }
        guard isExecutable(override) else { return .unusable(override) }
        return override == active ? .inUse(override) : .pendingRelaunch(override)
    }

    // MARK: Window pickers (D-68, QA-300, D-42)

    public struct WindowChoice: Equatable, Sendable {
        /// The value the picker shows: the stored window when it is reported, otherwise nil (Auto).
        public let selection: String?
        public let caption: String
    }

    public static func windowChoice(stored: String?, windows: [UsageWindow], defaultCaption: String) -> WindowChoice {
        if windows.isEmpty {
            return WindowChoice(selection: nil, caption: "Your windows appear here after the first update. Until then, Auto.")
        }
        guard let stored else { return WindowChoice(selection: nil, caption: defaultCaption) }
        if windows.contains(where: { $0.id == stored }) { return WindowChoice(selection: stored, caption: defaultCaption) }
        return WindowChoice(selection: nil, caption: "\(readableWindow(stored)) isn't reported any more, so Auto is used.")
    }

    /// A name for a window id the account no longer reports ("model.opus" is "Weekly Opus").
    static func readableWindow(_ id: String) -> String {
        func words(_ text: Substring) -> String {
            text.split(whereSeparator: { "._-".contains($0) }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        if id.hasPrefix("model.") { return "Weekly " + words(id.dropFirst("model.".count)) }
        if id.hasPrefix("kind.") { return words(id.dropFirst("kind.".count)) }
        return words(Substring(id))
    }

    // MARK: History (D-70, D-74, D-46)

    public static func keepHistoryCaption(keep: Bool, stored: Int) -> String {
        if keep { return "Store usage samples on this Mac so the chart and forecasts improve over time." }
        guard stored > 0 else { return "Off — new samples aren't saved." }
        return stored == 1 ? "Off — new samples aren't saved. The 1 already stored stays until you clear it."
                           : "Off — new samples aren't saved. The \(stored) already stored stay until you clear them."
    }

    public enum HistoryPanel: Equatable {
        case samples([HistorySample])
        case empty
        case unreadable(title: String, detail: String)
    }

    public static func historyPanel(for result: Result<[HistorySample], Error>) -> HistoryPanel {
        switch result {
        case .success(let samples): return samples.isEmpty ? .empty : .samples(samples)
        case .failure:
            return .unreadable(title: "Couldn't read your history",
                               detail: "The history file is damaged or unreadable. New samples are still saved.")
        }
    }

    /// "the disk is full", "the volume is read-only", … for the failures people actually hit.
    public static func fileFailureReason(_ error: Error) -> String {
        let code = (error as? CocoaError)?.code ?? CocoaError.Code(rawValue: (error as NSError).code)
        switch code {
        case .fileWriteOutOfSpace: return "the disk is full"
        case .fileWriteVolumeReadOnly: return "the volume is read-only"
        case .fileWriteNoPermission: return "you don't have permission to write there"
        default:
            let text = error.localizedDescription
            return text.last == "." ? String(text.dropLast()) : text
        }
    }

    public static func exportFailure(fileName: String, error: Error) -> String {
        "Couldn't save “\(fileName)”: \(fileFailureReason(error))."
    }

    public static func clearFailure(_ error: Error) -> String { "Couldn't clear history: \(fileFailureReason(error))." }

    public static let launchAtLoginNeedsApproval = "macOS needs you to allow this in Login Items."

    public static func launchAtLoginFailure(_ error: Error) -> String {
        "Couldn't change Launch at login: \(fileFailureReason(error))."
    }

    // MARK: Reset (D-17)

    public static let resetTitle = "Reset Claude Island?"
    public static let resetBullets = [
        "Deletes history, alerts and the request log for every account",
        "Restores your settings to their defaults",
        "Turns off Live numbers and puts back your own Claude Code status line",
        "Doesn't sign you out of Claude Code",
    ]
    public static let resetRelaunchNote = "The app relaunches when it's done."
    public static let resetFailure =
        "Couldn't restore your Claude Code status line, so nothing was deleted. Turn off Live numbers in Refresh, then try again."

    public static let hiddenWindowsCaption = "Hidden from the popover, menu bar and island. Alerts for it still fire."
    public static let menuBarWindowCaption = "Pick one, or follow whichever is closest to running out."
    public static let islandMeterCaption = "Which window the compact pill tracks."

    // MARK: Empty states (D-23, D-22)

    public static let noWindowsTitle = "No windows yet"
    public static let noWindowsDetail = "Thresholds appear for each window your plan reports, after the first update."
    public static let noRequestsTitle = "No requests yet"
    public static let noRequestsDetail = "Each check this app makes to Anthropic is listed here, with the reason and the result."
    public static let notificationsOffTitle = "Notifications are off for Claude Island"
    public static let notificationsOffDetail = "Alerts below won't appear until you allow them."

    // MARK: Services (mockups/claude-and-codex.html 4)

    /// A caption and whether it is good news (drawn green) or muted.
    public struct ServiceCaption: Equatable, Sendable {
        public let text: String
        public let isGood: Bool
    }

    public static func claudeServiceCaption(phase: UsagePhase) -> ServiceCaption {
        switch phase {
        case .claudeCodeMissing: return ServiceCaption(text: "Claude Code isn't installed", isGood: false)
        case .signedOut, .signingIn, .needsSignIn: return ServiceCaption(text: "Not signed in to Claude Code", isGood: false)
        case .disconnected: return ServiceCaption(text: "Disconnected in Settings › Account", isGood: false)
        default: return ServiceCaption(text: "Signed in through Claude Code", isGood: true)
        }
    }

    /// `sessionsPath` is already abbreviated ("~/.codex/sessions"). `hasRecent`: a reading from the last 7 days exists.
    public static func codexServiceCaption(found: Bool, hasRecent: Bool, sessionsPath: String) -> ServiceCaption {
        guard found else { return ServiceCaption(text: "Not found on this Mac", isGood: false) }
        guard hasRecent else { return ServiceCaption(text: "Found on this Mac · no Codex use in the last 7 days", isGood: false) }
        return ServiceCaption(text: "Found on this Mac · reads \(sessionsPath)", isGood: true)
    }

    public static let menuBarServicesCaption = "Which services appear in the menu bar item."
    public static let servicesFooter =
        "Codex figures come from Codex's own logs, so they only update while you use Codex. Nothing is sent anywhere."
}
