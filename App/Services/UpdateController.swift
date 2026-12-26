import AppKit
import Foundation
import Observation
import OSLog
import Sparkle
import TokenMonitorServices
import UserNotifications

/// Sparkle wrapper (plan `.dev/plans/updates.md`). A background app, so Sparkle's scheduled reminders are
/// ours to show: a popover row, a dot on the gear, one notification per version. Sparkle's own window
/// (notes, Skip / Remind Me Later / Install) opens only when the user asks for it.
@MainActor @Observable
final class UpdateController: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate, UNUserNotificationCenterDelegate {
    private(set) var phase: UpdatePhase = .idle(lastChecked: nil)
    let current: String
    /// "Updated to X" note after an automatic relaunch; cleared when the popover closes.
    private(set) var justUpdated: String?
    @ObservationIgnored private var driver: SPUStandardUpdaterController!
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private static let lastNotifiedKey = "updates.lastNotifiedVersion"
    @ObservationIgnored private static let notificationPrefix = "update-"
    @ObservationIgnored private static let autoInstalledKey = "updates.autoInstalledVersion"
    @ObservationIgnored private static let installChoiceKey = "updates.installAutomatically"
    @ObservationIgnored private static let updatedShownKey = "updates.updatedNoteShownVersion"
    @ObservationIgnored private let identity: InstallIdentity
    @ObservationIgnored private var gate = AutoInstallGate()
    @ObservationIgnored private var pendingInstall: (() -> Void)?
    /// A version whose automatic install failed: it goes through the manual "is available" flow.
    @ObservationIgnored private var autoFailedVersion: String?
    /// One 60 s retry at a time while a modal window holds a ready install back.
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// True while our own code writes Sparkle's settings, so the defaults observer ignores those writes.
    @ObservationIgnored private var applyingSettings = false
    @ObservationIgnored private var sparkleFlagObserver: NSKeyValueObservation?

    private var updater: SPUUpdater { driver.updater }

    init(log: @escaping (String) -> Void = { _ in }, defaults: UserDefaults = .standard) {
        self.log = log
        self.defaults = defaults
        identity = InstallIdentity(defaults: defaults)
        current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        super.init()
        // An automatic install that never landed (still on an older version) must not later read as "Installed automatically".
        if let installed = defaults.string(forKey: Self.autoInstalledKey), installed != current {
            defaults.removeObject(forKey: Self.autoInstalledKey)
        }
        justUpdated = UpdateCopy.updatedVersionToShow(installed: defaults.string(forKey: Self.autoInstalledKey), current: current,
                                                      lastShown: defaults.string(forKey: Self.updatedShownKey))
        driver = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        phase = .idle(lastChecked: updater.lastUpdateCheckDate)
    }

    func start() {
        UNUserNotificationCenter.current().delegate = self
        syncSparkleInstall()
        observeSparkleCheckbox()
        do { try updater.start() } catch { log("updater failed to start: \(error)") }
    }

    var automaticChecks: Bool {
        get { access(keyPath: \.automaticChecks); return updater.automaticallyChecksForUpdates }
        set {
            applyingSettings = true
            defer { applyingSettings = false }
            withMutation(keyPath: \.automaticChecks) { updater.automaticallyChecksForUpdates = newValue }
            automaticSettingsChanged()
        }
    }

    /// "Send an anonymous ID with update checks" (default on). Off deletes the ID on this Mac at once.
    var sendInstallID: Bool {
        get { access(keyPath: \.sendInstallID); return identity.sends }
        set { withMutation(keyPath: \.sendInstallID) { identity.setSends(newValue) } }
    }

    /// The stored "Install updates automatically" choice, kept apart from Sparkle's flag (which only ever gets the
    /// effective value, so Check Now with checks off never downloads silently). Absent means on.
    var automaticInstall: Bool {
        get {
            access(keyPath: \.automaticInstall)
            return defaults.object(forKey: Self.installChoiceKey) == nil ? true : defaults.bool(forKey: Self.installChoiceKey)
        }
        set {
            applyingSettings = true
            defer { applyingSettings = false }
            withMutation(keyPath: \.automaticInstall) { defaults.set(newValue, forKey: Self.installChoiceKey) }
            automaticSettingsChanged()
        }
    }

    private func syncSparkleInstall() {
        let effective = automaticInstallEffective
        guard updater.automaticallyDownloadsUpdates != effective else { return }
        let wasApplying = applyingSettings
        applyingSettings = true
        defer { applyingSettings = wasApplying }
        updater.automaticallyDownloadsUpdates = effective
    }

    /// Sparkle's update window has its own "Automatically download and install updates" checkbox, which writes
    /// Sparkle's flag directly. Treat a change from there as the user's choice, so the switch and Sparkle agree.
    /// Observed on the updater itself (KVO-compliant), so it fires only after Sparkle's cached value has changed.
    private func observeSparkleCheckbox() {
        guard sparkleFlagObserver == nil else { return }
        sparkleFlagObserver = updater.observe(\.automaticallyDownloadsUpdates, options: []) { [weak self] _, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.sparkleFlagMayHaveChanged() }
            } else {
                DispatchQueue.main.async { self?.sparkleFlagMayHaveChanged() }
            }
        }
    }

    private func sparkleFlagMayHaveChanged() {
        guard !applyingSettings else { return }
        let sparkle = updater.automaticallyDownloadsUpdates
        guard sparkle != automaticInstallEffective else { return }
        record("install-automatically changed in Sparkle's window: \(sparkle)")
        automaticInstall = sparkle          // stores the choice; Sparkle is then set back to the effective value
    }

    /// One of the two switches changed: Sparkle gets the effective value, and a download or install already under
    /// way goes back to the manual flow when it is no longer effective (Sparkle still installs on quit).
    private func automaticSettingsChanged() {
        syncSparkleInstall()
        if automaticInstallEffective {
            // Switched back on while a demoted install is still held in Sparkle's open session: hand it back to the gate.
            if case .available(let version) = phase, pendingInstall != nil, updater.sessionInProgress {
                autoFailedVersion = nil
                set(.ready(version: version))
                if gate.arm() { runPendingInstall() }
            }
            return
        }
        guard let version = UpdateCopy.versionToDemote(phase: phase) else { return }
        // The held install stays: Sparkle's session is still open, so "Update…" (and the notification) run it.
        cancelGate()
        autoFailedVersion = version
        found(version)
    }

    /// What the switch shows and what runs: installing needs checking. With checks off the stored value is kept.
    var automaticInstallEffective: Bool { automaticChecks && automaticInstall }

    /// "Restart Now": install and relaunch at once, whatever is open.
    func restartNow() {
        guard case .ready(let version) = phase, let install = heldInstall(for: version) else { return }
        cancelGate()
        runInstall(version: version, automatic: true, install)
    }

    private func cancelGate() {
        gate.cancel()
        retryTask?.cancel()
        retryTask = nil
    }

    /// The popover or the Settings window opened or closed. A waiting install runs when the last one closes.
    func surface(_ surface: AutoInstallGate.Surface, open: Bool) {
        if gate.set(surface, open: open) { runPendingInstall() }
        if surface == .popover, !open, let shown = justUpdated,
           UpdateCopy.updatedNoteVisible(phase: phase, current: current, justUpdated: shown) {
            justUpdated = nil
            defaults.set(shown, forKey: Self.updatedShownKey)
        }
    }

    /// The held install block, but only while Sparkle's session that made it is still open. Otherwise the version goes
    /// back to the manual flow (a stale block would silently do nothing).
    private func heldInstall(for version: String) -> (() -> Void)? {
        guard let install = pendingInstall else { return nil }
        guard updater.sessionInProgress else {
            dropHeldInstall(version)
            return nil
        }
        return install
    }

    private func dropHeldInstall(_ version: String) {
        autoFailedVersion = version
        pendingInstall = nil
        cancelGate()
        defaults.removeObject(forKey: Self.autoInstalledKey)
        found(version)
    }

    private func runPendingInstall() {
        guard case .ready(let version) = phase, let install = heldInstall(for: version) else { return }
        if NSApp.modalWindow != nil {           // a modal panel is up: stay pending, try again later
            gate.requeue()
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { return }
                self.retryTask = nil
                if self.gate.poll() { self.runPendingInstall() }
            }
            return
        }
        runInstall(version: version, automatic: true, install)
    }

    private func runInstall(version: String, automatic: Bool, _ install: () -> Void) {
        pendingInstall = nil
        if automatic { defaults.set(version, forKey: Self.autoInstalledKey) }   // read on the next launch for the "Updated to" note
        else { defaults.removeObject(forKey: Self.autoInstalledKey) }
        record("installing \(version) and relaunching (\(automatic ? "automatic" : "by hand"))")
        install()
    }

    /// 0.2.2 bug: the probe (`checkForUpdateInformation`) silently does nothing while a Sparkle session is open,
    /// so Check Now could claim "Up to date" with a newer release live. It now runs the background check — the
    /// path that reliably found 0.2.2 — and a check that never answers falls back after a minute.
    func checkNow() {
        switch UpdateCopy.checkNowAction(sessionInProgress: updater.sessionInProgress, phase: phase) {
        case .keepAvailable:
            record("check now: update already found (\(phase))")
        case .showSession:
            record("check now: Sparkle session in progress, showing it")
            showUpdate()
        case .startBackgroundCheck:
            set(.checking)
            updater.checkForUpdatesInBackground()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(UpdateCopy.checkTimeout))
                guard let self, self.phase == .checking else { return }
                self.record("check now: no answer after \(Int(UpdateCopy.checkTimeout)) s")
                self.set(.failed(lastChecked: self.updater.lastUpdateCheckDate))
            }
        }
    }

    /// Always in the unified log (`log show --predicate 'subsystem == "ai.hakusoft.claudeisland"'`), and in the
    /// debug log when that is on.
    private func record(_ message: String) {
        Self.logger.notice("\(message, privacy: .public)")
        log(message)
    }

    @ObservationIgnored private static let logger = Logger(subsystem: "ai.hakusoft.claudeisland", category: "updates")

    func showUpdate() {
        // A downloaded install held from the automatic path keeps Sparkle's session open, which would swallow
        // checkForUpdates(); run the held install instead.
        if let version = UpdateCopy.heldVersion(phase: phase), pendingInstall != nil, let install = heldInstall(for: version) {
            cancelGate()
            runInstall(version: version, automatic: false, install)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        updater.checkForUpdates()
    }

    private func set(_ new: UpdatePhase) {
        guard new != phase else { return }
        phase = new
        record("update phase \(new)")
    }

    private func found(_ version: String) {
        if UpdateCopy.downloadsQuietly(effective: automaticInstallEffective, failedVersion: autoFailedVersion, version: version) {
            // Quiet: Sparkle downloads it, then asks to install (willInstallUpdateOnQuit). Nothing for the user to do yet.
            if case .ready = phase { return }
            set(.downloading(version: version))
            return
        }
        set(.available(version: version))
        notifyIfNeeded(version)
    }

    private func notifyIfNeeded(_ version: String) {
        guard UpdateCopy.shouldNotify(version: version, lastNotified: defaults.string(forKey: Self.lastNotifiedKey)) else { return }
        defaults.set(version, forKey: Self.lastNotifiedKey)
        let copy = UpdateCopy.notification(version: version)
        let content = UNMutableNotificationContent()
        content.title = copy.title
        content.body = copy.body
        let request = UNNotificationRequest(identifier: Self.notificationPrefix + version, content: content, trigger: nil)
        let log = log
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }   // never asks for permission
            do { try await center.add(request) } catch { log("update notification failed: \(error)") }
        }
    }

    // MARK: SPUUpdaterDelegate (Sparkle calls these on the main thread)

    /// The anonymous ID rides on every check, scheduled or Check Now; nothing else is added. Debug builds send nothing,
    /// so development runs are not counted.
    nonisolated func feedParameters(for updater: SPUUpdater, sendingSystemProfile sendingProfile: Bool) -> [[String: String]] {
        #if DEBUG
        return []
        #else
        MainActor.assumeIsolated { identity.feedParameters() }
        #endif
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { record("found update \(version)"); found(version) }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        let info = (error as NSError).userInfo
        let reason = info[SPUNoUpdateFoundReasonKey].map { "\($0)" } ?? "unknown"
        let latest = (info[SPULatestAppcastItemFoundKey] as? SUAppcastItem)?.displayVersionString ?? "none"
        MainActor.assumeIsolated {
            record("no update found: reason \(reason), latest in feed \(latest)")
            set(.idle(lastChecked: Date()))
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString
        // `immediateInstallHandler` is only called on the main thread, from our own gate.
        nonisolated(unsafe) let install = immediateInstallHandler
        return MainActor.assumeIsolated {
            guard automaticInstallEffective else {      // not ours to hold: Sparkle ends its session and installs on quit
                autoFailedVersion = version
                found(version)
                return false
            }
            record("update \(version) downloaded, waiting for a quiet moment")
            pendingInstall = install
            set(.ready(version: version))
            if gate.arm() { runPendingInstall() }
            return true
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        let code = (error as NSError).code
        let text = "\((error as NSError).domain) \(code): \(error.localizedDescription)"
        MainActor.assumeIsolated {
            record("update check ended: \(text)")
            if case .ready(let version) = phase {   // the held session ended, whatever the code: back to the manual flow
                dropHeldInstall(version)
                return
            }
            pendingInstall = nil                    // the session is over; a held install block can no longer run
            // "Couldn't reach the update server" only for feed/download failures (SUAppcastParseError 1000,
            // SUAppcastError 1002, SUDownloadError 2001) or a failure of a check the user started. Not for
            // SUNoUpdateError 1001 (updaterDidNotFindUpdate handles it) or a cancelled install (4007).
            let feedOrNetwork = [1000, 1002, 2001].contains(code)
            let userCheckFailed = phase == .checking && ![1001, 4007].contains(code)
            if let version = UpdateCopy.versionToFallBack(phase: phase, errorCode: code) {
                autoFailedVersion = version         // fall back to today's flow for this version
                pendingInstall = nil
                cancelGate()
                defaults.removeObject(forKey: Self.autoInstalledKey)
                found(version)
                return
            }
            guard feedOrNetwork || userCheckFailed else { return }
            set(.failed(lastChecked: updater.lastUpdateCheckDate))
        }
    }

    // MARK: SPUStandardUserDriverDelegate

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                                          andInImmediateFocus immediateFocus: Bool) -> Bool {
        false       // the popover row and the notification stand in for a window
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                               state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        // A user-driver reminder means Sparkle has left the silent path for this version: never show "Downloading" again.
        MainActor.assumeIsolated { autoFailedVersion = version; found(version) }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            guard case .available = phase else { return }
            set(.idle(lastChecked: updater.lastUpdateCheckDate))
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier.hasPrefix("update-") else { return }
        await MainActor.run { showUpdate() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix("update-") ? [.banner, .list] : []
    }
}
