import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Composition root (replaces the Step 0.5 scaffold). Live wiring, or `--fixture <id>` demo
/// wiring on fakes with a pinned clock, which opens exactly the surface the scenario names.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Demo and snapshot launches get their own suite so they never write the real preferences (D-31).
    static let demoSuite = "ai.hakusoft.claudeisland.demo"
    /// Preferences for `--data-root` QA launches (DEBUG only); never the real domain.
    static let scratchSuite = "ai.hakusoft.claudeisland.scratch"
    private let isIsolated = LaunchOptions().isIsolated
    let preferences: Preferences
    private let debugLog: DebugLog
    private let isDemoLaunch: Bool
    private var demoScenarioId: String?
    private let events = SystemEvents()
    private let alerts = AlertEngine()
    private var environment: AppEnvironment?
    var statusItem: StatusItemController?
    var updates: UpdateController?                    // live runs only: Sparkle never starts for demo, isolated or snapshot runs
    var notch: NotchPresenter?                  // Step 7 (see AppDelegate+Surfaces.swift)
    var settingsWindow: SettingsWindowController?     // Step 6
    var onboardingWindow: OnboardingWindowController?   // Step 5
    var signIn: SignInFlow?

    override init() {
        let demo = LaunchOptions().isDemoLaunch
        let defaults: UserDefaults
        if demo {
            Preferences.discardSuite(Self.demoSuite)      // every demo run starts from defaults
            defaults = UserDefaults(suiteName: Self.demoSuite) ?? .standard
        } else if LaunchOptions().isIsolated {
            defaults = UserDefaults(suiteName: Self.scratchSuite) ?? .standard
        } else {
            // Rename: carry the old app's preferences over once (the old domain is left untouched).
            if let id = Bundle.main.bundleIdentifier { RenameMigration.copyPreferences(from: RenameMigration.legacyBundleId, to: id) }
            defaults = .standard
        }
        isDemoLaunch = demo
        preferences = Preferences(defaults: defaults)
        debugLog = DebugLog(fileURL: DebugLog.defaultURL(), isEnabled: { !demo && UserDefaults.standard.bool(forKey: "debugLog") })
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MartianMono.register(fileURL: Bundle.main.url(forResource: "MartianMono-Variable", withExtension: "ttf"))
        let options = LaunchOptions()
        if let id = options.fixture, let message = DemoScenario.fixtureError(for: id) {
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(2)
        }
        if options.fixture == "list" { LaunchOptions.printScenarioList(); exit(0) }
        if !isDemoLaunch, !isIsolated, activateRunningInstance() { exit(0) }
        demoScenarioId = options.scenario?.id
        if let outDir = options.snapshotDir {
            Task { await SnapshotRenderer.run(outDir: outDir, fixture: options.fixture) }
            return
        }
        Task { await boot(options) }
    }

    private func boot(_ options: LaunchOptions) async {
        let env = if let scenario = options.scenario {
            await AppEnvironment.demo(scenario, preferences: preferences)
        } else {
            await AppEnvironment.live(preferences: preferences, events: events,
                                      dataRoot: LaunchOptions().dataRoot.map { URL(fileURLWithPath: $0, isDirectory: true) })
        }
        environment = env
        alerts.settings = preferences.alerts
        let log = debugLog
        alerts.log = { log.log($0) }
        debugLog.log("launch \(AppEnvironment.version), phase \(env.store.phase)")
        env.store.onRefreshed = { [weak self] trigger, outcome in
            self?.debugLog.log("refresh \(trigger) → \(outcome.logSummary)")
        }
        env.store.onEvent = { [weak self] event in
            self?.debugLog.log("event \(event)")
            self?.alerts.handle(event)
        }
        if let cli = env.cli, let credentials = env.credentials { signIn = SignInFlow(cli: cli, credentials: credentials) }
        let actions = makeActions(env)
        if options.scenario == nil, !isIsolated {
            let controller = UpdateController(log: { [log] in log.log($0) })
            controller.start()
            updates = controller
        }
        let popover = NSHostingController(rootView: PopoverView(env: env, preferences: preferences, actions: actions, updates: updates))
        statusItem = StatusItemController(store: env.store, monitor: env.liveMonitor, preferences: preferences, now: env.now, updates: updates, credits: env.credits,
                                          codex: env.codex, content: popover)
        statusItem?.onPopoverOpened = { [weak self] in
            self?.debugLog.log("popover opened")
            // Demo clock is pinned in the past: handle() re-plans, and a past deadline never sleeps (a 100 % CPU spin).
            if env.demo == nil { Task { await env.scheduler.handle(.popoverOpened) } }
            if self?.preferences.apiKeysEnabled == true, self?.preferences.apiKeysVisibleInPopover == true {
                env.apiKeys.refreshIfStale(); env.openAIKeys.refreshIfStale()
            }
            env.codex.refresh()          // Codex's own logs, off the main thread
        }
        syncAppearance()
        notch = makeNotch(env)
        notch?.start()
        if let demo = env.demo {
            // Let AppKit finish placing the status button before it anchors a fixture popover.
            try? await Task.sleep(for: .milliseconds(200))
            present(demo.surface, env: env)
            return
        }
        if let account = env.store.snapshot?.accountId {
            do { _ = try env.history.compactIfDue(accountId: account, now: env.now()) }   // D-56/D-73: never wipes on a read error
            catch { debugLog.log("history compaction skipped: \(error)") }
        }
        do { if try env.liveFeed.refreshWrapperIfInstalled() { debugLog.log("live-feed wrapper updated") } }
        catch { debugLog.log("live-feed wrapper refresh failed: \(error)") }
        // Codex alerts: each new reading from Codex's logs goes through the threshold rules; state lives in codex-alerts.json.
        let codexAlerts = CodexAlertTracker(root: env.dataRoot)
        env.codex.onReading = { [weak self] reading in
            guard let self, self.preferences.codexEnabled else { return }
            let now = env.now()
            let settings = codexAlerts.state.migratedSettings(self.preferences.alerts, for: reading)
            if settings != self.preferences.alerts { self.preferences.alerts = settings }
            for alert in codexAlerts.ingest(reading, settings: self.preferences.alerts, now: now) {
                self.debugLog.log("event codex \(alert.identifier)")
                self.alerts.handle(alert, now: now)
            }
            // "Available again" is scheduled for the reset itself; a reading only shows up once Codex is used again.
            self.alerts.scheduleCodexResets(codexAlerts.resetPlan(for: reading, settings: self.preferences.alerts, now: now), now: now)
        }
        syncCodexAlerts(codexAlerts)
        env.codex.start()
        recordHistory(env)
        syncPreferences(env)
        syncAPIKeys(env)
        events.onEvent = { event in Task { await env.scheduler.handle(event) } }
        events.start()
        await env.store.refresh(.scheduled)     // first fetch (gated), then the timer takes over
        env.scheduler.start()
        // D-11: alerts and the near-limit cadence follow the live numbers every surface shows.
        env.liveMonitor.onReading = { limits in
            env.store.updateLive(limits)
            env.scheduler.replan()
        }
        env.store.updateLive(env.liveMonitor.isEnabled ? env.liveMonitor.liveLimits : nil)
        if [.signedOut, .claudeCodeMissing].contains(env.store.phase) { showOnboarding(env) }
    }

    // Keep the menu bar under macOS control and the notch black. Only the
    // app’s own panels follow the override, including ones already on screen.
    private func syncAppearance() {
        let appearance = withObservationTracking {
            preferences.appearance.override
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncAppearance() }
        }
        statusItem?.setAppearance(appearance)
        settingsWindow?.window?.appearance = appearance
        onboardingWindow?.window?.appearance = appearance
    }

    /// App menu › Settings… (⌘,) (D-29).
    func openSettingsFromMenu() {
        guard let env = environment else { return }
        showSettings(env, section: .appearance, query: "")
    }

    private func present(_ surface: DemoSurface, env: AppEnvironment) {
        switch surface {
        case .popover(let style):
            preferences.popoverStyle = Preferences.PopoverStyle(rawValue: style) ?? .pace
            statusItem?.show()
        case .onboarding(let step):
            let state: SignInFlow.State? = switch step {
            case "signingIn": .waiting
            case "success": .succeeded(email: env.store.snapshot?.accountEmail, plan: env.store.snapshot?.plan?.label)
            default: nil
            }
            showOnboarding(env, demoState: state)
        case .notch(let variant): notch?.forceDemo(variant: variant)
        case .settings(let section, let query): showSettings(env, section: section, query: query)
        case .history(let empty): showSettings(env, section: .history, query: "", demoHistoryEmpty: empty)
        }
    }

    func makeActions(_ env: AppEnvironment) -> PopoverActions {
        PopoverActions(
            refresh: { Task { await env.scheduler.handle(.manual) } },
            openSettings: { [weak self] in self?.showSettings(env, section: .appearance, query: "") },
            openAPIKeysSettings: { [weak self] in self?.showSettings(env, section: .apiKeys, query: "") },
            quit: { NSApp.terminate(nil) },
            signIn: { [weak self] in self?.showOnboarding(env) },
            reconnect: { [weak self] in
                self?.preferences.disconnected = false
                Task { await env.store.reconnect(); env.scheduler.start() }
            },
            tryAgain: { Task { await env.store.retryAfterRejection(); env.scheduler.start() } },
            copyDiagnostics: {
                let report = Diagnostics.report(version: AppEnvironment.version, phase: env.store.phase, snapshot: env.store.snapshot,
                                                lastBody: env.store.lastBody, log: env.store.device.budget.log, now: env.now())
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report, forType: .string)
                Self.announce("Diagnostics copied")
            },
            install: { NSWorkspace.shared.open(URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!) },
            locate: { [weak self] in self?.locateClaude() },
            relaunch: { Self.relaunch() },
            dismissNotice: { env.store.dismissNotice() },
            resetAppData: { [weak self] in try self?.resetAppData(env) }
        )
    }

    /// VoiceOver announcement for a change that has no other cue (D-40).
    static func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// One instance only: a second launch of the same bundle id brings the first forward and quits (D-77).
    /// `Self.relaunch()` passes `--relaunched`, because the old instance is still quitting at that moment.
    private func activateRunningInstance() -> Bool {
        guard !CommandLine.arguments.contains(Self.relaunchedFlag), let id = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard let other = others.first else { return false }
        other.activate()
        return true
    }

    /// Reset app data (D-01, D-18). Stop everything that writes, put the user's status line back, and
    /// only then delete and relaunch. If the status line cannot be restored nothing is deleted and the
    /// scheduler and live monitor are restarted, so the app carries on as before.
    private func resetAppData(_ env: AppEnvironment) throws {
        // A demo run only ever resets its own throwaway data, never the real App Support or defaults.
        if let demo = env.demo {
            env.scheduler.stop()
            AppEnvironment.removeDemoScratch(demo.id)
            Preferences.discardSuite(Self.demoSuite)
            NSApp.terminate(nil)
            return
        }
        env.scheduler.stop()
        env.liveMonitor.apply(enabled: false, speed: preferences.liveUpdateSpeed)
        do {
            try env.liveFeed.uninstallIfInstalled()
        } catch {
            env.liveMonitor.apply(enabled: preferences.liveFeed, speed: preferences.liveUpdateSpeed)
            env.scheduler.start()
            debugLog.log("reset aborted: \(error)")
            throw error
        }
        do { try FileManager.default.removeItem(at: env.dataRoot) } catch {
            debugLog.log("reset: could not remove app data: \(error)")
        }
        if isIsolated {                      // QA launch: clear only the scratch suite, and never relaunch onto real data
            Preferences.discardSuite(Self.scratchSuite)
            NSApp.terminate(nil)
            return
        }
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        Self.relaunch()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let id = demoScenarioId { AppEnvironment.removeDemoScratch(id) }      // D-37
        if isDemoLaunch { Preferences.discardSuite(Self.demoSuite) }
    }

    /// "Locate…": choose the `claude` binary; takes effect on next launch (the CLI is resolved once).
    private func locateClaude() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.message = "Choose the claude executable"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        preferences.claudePathOverride = url.path
    }

    /// "Relaunch": Claude Code was installed or located while running; the CLI path is resolved
    /// once at launch, so start a fresh instance and quit this one.
    static let relaunchedFlag = "--relaunched"

    static func relaunch() {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", Bundle.main.bundlePath, "--args", relaunchedFlag]
        do { try open.run() } catch {
            FileHandle.standardError.write(Data("relaunch failed: \(error)\n".utf8))
        }
        NSApp.terminate(nil)
    }

    /// Append one HistorySample per window whenever a new snapshot arrives (Step 9).
    private func recordHistory(_ env: AppEnvironment) {
        withObservationTracking { _ = env.store.snapshot } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.preferences.keepHistory, let snap = env.store.snapshot, let account = snap.accountId {
                    try? env.history.append(HistorySample.samples(from: snap), accountId: account)
                }
                if let snap = env.store.snapshot { env.credits.record(snap, keepHistory: self.preferences.keepHistory) }
                self.recordHistory(env)
            }
        }
    }

    /// Settings edits reach the store, the alert engine and the scheduler (which re-plans).
    /// The API keys feature follows its switch, its popover visibility and the period: on starts each provider's 15-minute loop,
    /// hidden pauses them (keys stay saved), off stops them and forgets both connection keys.
    private func syncAPIKeys(_ env: AppEnvironment) {
        for model in [env.apiKeys, env.openAIKeys] {
            model.apply(enabled: preferences.apiKeysEnabled, visible: preferences.apiKeysVisibleInPopover, period: preferences.apiKeyPeriod)
        }
        withObservationTracking {
            _ = (preferences.apiKeysEnabled, preferences.apiKeysVisibleInPopover, preferences.apiKeyPeriod)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.syncAPIKeys(env)
            }
        }
    }

    /// Switching Codex on starts its alerts silently (what the first reading has already passed is recorded, not announced);
    /// switching Codex or its reset alerts off cancels every pending "available again" notification.
    private func syncCodexAlerts(_ tracker: CodexAlertTracker, wasEnabled: Bool? = nil) {
        let enabled = preferences.codexEnabled
        if wasEnabled == false, enabled { tracker.startSilently() }
        if !enabled || !preferences.alerts.codexResetAlerts { alerts.cancelCodexResets() }
        withObservationTracking {
            _ = (preferences.codexEnabled, preferences.alerts)
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncCodexAlerts(tracker, wasEnabled: enabled) }
        }
    }

    private func syncPreferences(_ env: AppEnvironment) {
        env.liveMonitor.apply(enabled: preferences.liveFeed, speed: preferences.liveUpdateSpeed)
        withObservationTracking {
            _ = (preferences.refresh, preferences.alerts, preferences.liveFeed, preferences.liveUpdateSpeed)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                env.store.alertSettings = self.preferences.alerts
                self.alerts.settings = self.preferences.alerts
                env.scheduler.settings = self.preferences.refresh.validated()
                env.scheduler.start()
                self.syncPreferences(env)
            }
        }
    }
}
