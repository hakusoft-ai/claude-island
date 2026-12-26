import Foundation

/// Where the update check stands. Display version strings only; Sparkle's own types stay in the app target.
public enum UpdatePhase: Equatable, Sendable {
    case idle(lastChecked: Date?)     // last check found nothing (or never checked)
    case checking
    case available(version: String)   // display version, e.g. "0.2.0"
    case downloading(version: String) // automatic install is fetching it in the background
    case ready(version: String)       // downloaded; installs and relaunches once no window is open
    case failed(lastChecked: Date?)
}

public enum UpdateTone: Sendable, Equatable { case muted, signal, warn }

/// Copy for every update surface (mockup `updates.html`, variant A): popover row, Settings group, notification.
public enum UpdateCopy {
    public static func automaticCaption(automatic: Bool) -> String {
        automatic ? "Looks for a new version once a day." : "Off. Use Check Now to look for a new version."
    }

    /// Caption under "Send an anonymous ID with update checks" (mockup `usage-count-switch.html`); "Learn more" follows it.
    public static func installIDCaption(sending: Bool) -> String {
        sending
            ? "A random ID, so Hakusoft can count how many people use \(AppIdentity.name). It carries no name, account or usage data."
            : "Off. Update checks send no ID, and the one on this Mac was deleted."
    }

    public static let privacyURL = URL(string: "https://github.com/hakusoft-ai/claude-island#privacy")!

    /// Caption under "Install updates automatically" (mockup `auto-install-updates.html`).
    public static func installCaption(automaticInstall: Bool, checksOn: Bool) -> String {
        guard checksOn else { return "Turn on automatic checks to use this." }
        return automaticInstall
            ? "New versions download in the background, then \(AppIdentity.name) restarts to install them. It never restarts while you have it open."
            : "Off. You'll see when a new version is out and choose when to install it."
    }

    /// Release notes of one version, on the public releases repo.
    public static func releaseNotesURL(version: String) -> URL {
        URL(string: "https://github.com/hakusoft-ai/claude-island-releases/releases/tag/v\(version)")!
    }

    public static func versionTitle(current: String) -> String { "\(AppIdentity.name) \(current)" }

    public static func statusCaption(phase: UpdatePhase, automatic: Bool, now: Date,
                                     format: UsageFormat) -> (text: String, tone: UpdateTone) {
        switch phase {
        case .idle(let last):
            guard let last else { return ("Not checked yet", .muted) }
            if automatic { return ("Up to date · checked \(UsageFormat.duration(now.timeIntervalSince(last))) ago", .muted) }
            let month = format.calendar.shortMonthSymbols[format.calendar.component(.month, from: last) - 1]
            return ("Last checked \(month) \(format.calendar.component(.day, from: last))", .muted)
        case .checking:
            return ("Checking…", .muted)
        case .available(let version):
            return ("\(version) is available", .signal)
        case .downloading(let version):
            return ("Downloading \(version)…", .muted)
        case .ready(let version):
            return ("\(version) is ready · installs when you close this window", .signal)
        case .failed:
            let base = "Couldn't reach the update server"
            return (automatic ? "\(base) · will try again tomorrow" : base, .warn)
        }
    }

    public static func settingsButton(phase: UpdatePhase) -> (title: String, enabled: Bool, prominent: Bool) {
        switch phase {
        case .idle: ("Check Now", true, false)
        case .checking: ("Check Now", false, false)
        case .available: ("Update…", true, true)
        case .downloading: ("Check Now", false, false)
        case .ready: ("Restart Now", true, true)
        case .failed: ("Try Again", true, false)
        }
    }

    public static func popoverRow(phase: UpdatePhase, current: String) -> (title: String, subtitle: String)? {
        switch phase {
        case .available(let version): return ("\(AppIdentity.name) \(version) is available", "You have \(current)")
        case .ready(let version): return ("\(AppIdentity.name) \(version) is ready", "Installs when you close this")
        case .idle, .checking, .downloading, .failed: return nil
        }
    }

    /// The popover row's button: Update for a found version, Restart Now for a downloaded one.
    public static func popoverRowButton(phase: UpdatePhase) -> String? {
        switch phase {
        case .available: "Update"
        case .ready: "Restart Now"
        case .idle, .checking, .downloading, .failed: nil
        }
    }

    /// One-time row after an automatic relaunch. No button.
    public static func updatedRow(version: String) -> (title: String, subtitle: String) {
        ("Updated to \(AppIdentity.name) \(version)", "Installed automatically")
    }

    public static func showsGearDot(phase: UpdatePhase) -> Bool {
        if case .available = phase { return true }
        return false
    }

    /// update-indicator.html 2: the version behind the menu bar arrow, or nil when no update waits.
    public static func menuBarUpdateVersion(phase: UpdatePhase) -> String? {
        if case .available(let version) = phase { return version }
        return nil
    }

    public static func menuBarTooltip(version: String) -> String { "\(AppIdentity.name) \(version) is available" }

    public static func notification(version: String) -> (title: String, body: String) {
        ("\(AppIdentity.name) \(version) is available", "Click to see what's new and update.")
    }

    public enum CheckNowAction: Equatable, Sendable { case startBackgroundCheck, keepAvailable, showSession }

    /// What Check Now does. Sparkle ignores a new check while a session is open, so an open session either keeps
    /// the update already found or is brought forward; it is never reported as "Up to date".
    public static func checkNowAction(sessionInProgress: Bool, phase: UpdatePhase) -> CheckNowAction {
        guard sessionInProgress else { return .startBackgroundCheck }
        switch phase {
        case .available, .downloading, .ready: return .keepAvailable
        case .idle, .checking, .failed: return .showSession
        }
    }

    /// Seconds before an unanswered Check Now stops showing "Checking…".
    public static let checkTimeout: Double = 60

    /// The version to announce after launch: the one an automatic install was started for, once, when it is now running.
    public static func updatedVersionToShow(installed: String?, current: String, lastShown: String?) -> String? {
        guard let installed, installed == current, lastShown != current else { return nil }
        return installed
    }

    /// Quiet background download only while auto-install is effective and the version has not already left the silent path.
    public static func downloadsQuietly(effective: Bool, failedVersion: String?, version: String) -> Bool {
        effective && failedVersion != version
    }

    /// Auto-install was switched off (or checks were): a held install goes back to today's manual flow (its Update
    /// button then runs the held install). A running download is left alone: Sparkle's session stays open until it
    /// finishes, and `willInstallUpdateOnQuit` hands it to the manual flow then.
    public static func versionToDemote(phase: UpdatePhase) -> String? {
        switch phase {
        case .ready(let version): version
        case .idle, .checking, .downloading, .available, .failed: nil
        }
    }

    /// The version whose downloaded install may be held for "Update…" / Restart Now: ready, or demoted to available.
    public static func heldVersion(phase: UpdatePhase) -> String? {
        switch phase {
        case .ready(let version), .available(let version): version
        case .idle, .checking, .downloading, .failed: nil
        }
    }

    /// An abort (any error but "no update", 1001) while a silent download or install was under way: the version to
    /// hand back to the manual flow.
    public static func versionToFallBack(phase: UpdatePhase, errorCode: Int) -> String? {
        guard errorCode != 1001 else { return nil }
        switch phase {
        case .downloading(let version), .ready(let version): return version
        case .idle, .checking, .available, .failed: return nil
        }
    }

    /// The "Updated to" note is on screen only when no update row takes its place.
    public static func updatedNoteVisible(phase: UpdatePhase, current: String, justUpdated: String?) -> Bool {
        justUpdated != nil && popoverRow(phase: phase, current: current) == nil
    }

    /// One notification per version.
    public static func shouldNotify(version: String, lastNotified: String?) -> Bool { version != lastNotified }
}

/// When a downloaded update may install itself: never while the popover or the Settings window is open, so the
/// app never vanishes from under the cursor. Pure state; the controller runs the install when a call says so.
public struct AutoInstallGate: Equatable, Sendable {
    public enum Surface: Sendable { case popover, settings, signIn, notch }

    public private(set) var popoverOpen = false
    public private(set) var settingsOpen = false
    public private(set) var signInOpen = false
    public private(set) var notchOpen = false
    public private(set) var pending = false

    public init() {}

    private var anyOpen: Bool { popoverOpen || settingsOpen || signInOpen || notchOpen }

    /// An update is ready to install. True when it should run right now.
    public mutating func arm() -> Bool {
        pending = true
        return releaseIfClear()
    }

    /// A surface opened or closed. True when that was the last open one and an install was waiting.
    public mutating func set(_ surface: Surface, open: Bool) -> Bool {
        switch surface {
        case .popover: popoverOpen = open
        case .settings: settingsOpen = open
        case .signIn: signInOpen = open
        case .notch: notchOpen = open
        }
        return releaseIfClear()
    }

    /// A release was refused (a modal panel is up): keep it waiting.
    public mutating func requeue() { pending = true }

    /// Try again: true when nothing is open and an install is waiting.
    public mutating func poll() -> Bool { releaseIfClear() }

    /// The install was started by hand, or given up.
    public mutating func cancel() { pending = false }

    private mutating func releaseIfClear() -> Bool {
        guard pending, !anyOpen else { return false }
        pending = false
        return true
    }
}
