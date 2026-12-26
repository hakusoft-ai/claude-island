import Foundation
import TokenMonitorCore
import TokenMonitorFixtures
import TokenMonitorServices

/// Composition root: the live wiring, or the `--fixture` demo wiring on fakes with a pinned clock.
@MainActor
struct AppEnvironment {
    let store: UsageStore
    let scheduler: RefreshScheduler
    let cli: ClaudeCLIControlling?
    let claudePath: String?
    let credentials: CredentialProvider?
    let activity: ActivityProbe?
    let liveFeed: StatusLineFeed
    let liveMonitor: LiveFeedMonitor
    let history: HistoryStore
    let creditHistory: CreditHistoryStore
    /// Recent credit-balance readings in memory, for the run-out forecast.
    let credits: CreditsModel
    /// The opt-in API keys groups: one connection per provider (key, last report, refresh loop). Idle while the feature is off.
    let apiKeys: APIKeysModel
    let openAIKeys: APIKeysModel
    /// Codex's rate limits, read from its own local session logs (never the network).
    let codex: CodexModel
    let now: @Sendable () -> Date
    let demo: DemoScenario?
    /// The resolved Claude config folder (shown in Settings > Advanced).
    var configDir = ""
    /// Where this run keeps its files: App Support, or a `--data-root` scratch folder (DEBUG QA runs).
    var dataRoot = FileStateStore.defaultRoot()
    /// Token tallies from the local Claude Code and Codex logs. Demo runs have no readers, so no row.
    var claudeTokens = TokensModel()
    var codexTokens = TokensModel()

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static func live(preferences: Preferences, events: SystemEvents, dataRoot: URL? = nil) async -> AppEnvironment {
        let processEnv = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        let runner = SystemProcessRunner()
        // One login-shell call yields PATH and CLAUDE_CONFIG_DIR (a Finder launch has neither from the profile).
        let login = await LoginShell.capture(runner: runner, shell: processEnv["SHELL"] ?? "/bin/zsh")
        let loginPath = login.path
        let configEnv = ClaudeConfigEnvironment.resolve(processEnv: processEnv, loginConfigDir: login.configDir)
        let nvmBin = ClaudeLocator.newestNvmBin(home: home, listDirectory: ClaudeLocator.listDirectoryNames)
        let claudePath = ClaudeLocator.locate(loginPath: loginPath, home: home, override: preferences.claudePathOverride,
                                              configDir: configEnv[ConfigDirHash.envKey], nvmBin: nvmBin)
        let childEnv = ChildEnvironment.make(base: processEnv, loginPath: loginPath, configDir: configEnv[ConfigDirHash.envKey])
        let cli = claudePath.map { ClaudeCLI.live(executable: $0, environment: childEnv, runner: runner) }
        let credentials = CredentialProvider(keychain: SecurityCLI(runner: runner), env: configEnv, home: home)
        let source = OAuthUsageSource(userAgent: UsageEndpoint.userAgent(version: version))
        let creditsSource = OAuthCreditsSource(userAgent: UsageEndpoint.userAgent(version: version))
        let cycle = FetchCycle(credentials: credentials, source: source, cli: cli, creditsSource: creditsSource, now: Date.init)
        let configDir = IdentityParser.configDir(env: configEnv, home: home)
        let settingsPath = (configDir as NSString).appendingPathComponent("settings.json")
        let root = dataRoot ?? FileStateStore.defaultRoot()
        // Rename: move ~/Library/Application Support/ClaudeTokenMonitor here once, re-pointing the live feed.
        let migration: RenameMigration.Result = dataRoot != nil ? .nothingToDo : RenameMigration.moveAppSupport(
            from: root.deletingLastPathComponent().appendingPathComponent(RenameMigration.legacyFolderName),
            to: root, settingsPath: settingsPath)
        if migration != .nothingToDo { NSLog("Claude Island migration: %@", String(describing: migration)) }
        let store = UsageStore(cycle: cycle, credentials: credentials, state: FileStateStore(root: root),
                               initialPhase: preferences.disconnected ? .disconnected : nil, now: Date.init)
        store.alertSettings = preferences.alerts
        let activity = ActivityProbe(projects: URL(fileURLWithPath: configDir).appendingPathComponent("projects"))
        activity.startWatching()
        let feed = StatusLineFeed(settingsPath: settingsPath,
                                  feedDir: root.appendingPathComponent("live-feed").path)
        let monitor = LiveFeedMonitor(read: { feed.latest() }, now: Date.init)
        let scheduler = RefreshScheduler(store: store, settings: preferences.refresh, now: Date.init) {
            let live = feed.latest()
            let fresh = live?.isFresh(now: Date()) ?? false
            return SchedulerSignals(
                lastActivityAt: [activity.latestActivity(), fresh ? live?.receivedAt : nil].compactMap { $0 }.max(),
                onBatteryOrLowPower: events.onBatteryOrLowPower, liveFeedFresh: fresh
            )
        }
        let creditHistory = CreditHistoryStore(root: root)
        let credits = CreditsModel(history: creditHistory)
        credits.prime(store.snapshot, keepHistory: preferences.keepHistory)
        // A QA launch (--data-root) never touches the real Keychain item.
        let agent = UsageEndpoint.userAgent(version: version)
        let apiKeys = APIKeysModel(provider: .anthropic, store: dataRoot != nil ? InMemoryAdminKeyStore() : KeychainAdminKeyStore(), userAgent: agent)
        let openAIKeys = APIKeysModel(provider: .openai, store: dataRoot != nil ? InMemoryAdminKeyStore()
                                      : KeychainAdminKeyStore(service: KeychainAdminKeyStore.openAIService, label: "Claude Island OpenAI Admin key"),
                                      userAgent: agent)
        let codex = CodexModel(reader: CodexLogReader(home: CodexLogReader.defaultHome(env: processEnv, userHome: home)))
        codex.isEnabled = { preferences.codexEnabled }
        let claudeTokens = TokensModel(claude: ClaudeTokenReader(projects: URL(fileURLWithPath: configDir).appendingPathComponent("projects")))
        let codexTokens = TokensModel(codex: CodexTokenReader(home: CodexLogReader.defaultHome(env: processEnv, userHome: home)))
        return AppEnvironment(store: store, scheduler: scheduler, cli: cli, claudePath: claudePath, credentials: credentials, activity: activity,
                              liveFeed: feed, liveMonitor: monitor, history: HistoryStore(root: root), creditHistory: creditHistory, credits: credits, apiKeys: apiKeys, openAIKeys: openAIKeys, codex: codex, now: Date.init, demo: nil,
                              configDir: configDir, dataRoot: root, claudeTokens: claudeTokens, codexTokens: codexTokens)
    }

    /// Demo mode: real store and policy on fakes; the scheduler is never started (pinned clock).
    static func demo(_ scenario: DemoScenario, preferences: Preferences) async -> AppEnvironment {
        let (store, clock) = await scenario.makeStore()
        let scheduler = RefreshScheduler(store: store, settings: preferences.refresh, now: { clock.now() })
        scheduler.jitter = { 0 }
        _ = scheduler.plan()           // fills "Next update" and its reason for the settings page
        let scratch = demoScratch(scenario.id)
        removeDemoScratch(scenario.id)
        let history = HistoryStore(root: scratch)
        DemoHistory.seed(store: store, history: history, now: clock.now())
        let creditHistory = CreditHistoryStore(root: scratch)
        DemoHistory.seedCredits(store: store, scenario: scenario, history: creditHistory)
        let credits = CreditsModel(history: creditHistory)
        credits.prime(store.snapshot, keepHistory: true)   // demo trail is seeded on purpose
        // api-keys scenario: the feature on, with a fake organization and key in memory (never the Keychain or the network).
        preferences.apiKeysEnabled = scenario.demoAPIKeys != nil
        preferences.codexEnabled = scenario.demoCodex != nil
        preferences.apiKeysVisibleInPopover = true
        preferences.anthropicKeysExpanded = scenario.demoAPIKeys?.anthropicExpanded ?? false
        preferences.openAIKeysExpanded = false
        if let keys = scenario.demoAPIKeys { preferences.apiKeyBudgets = keys.budgets }
        let apiKeys = APIKeysModel(demo: scenario.demoAPIKeys?.anthropic, provider: .anthropic, now: { clock.now() })
        let openAIKeys = APIKeysModel(demo: scenario.demoAPIKeys?.openAI, provider: .openai, now: { clock.now() })
        // claude-and-codex scenarios: a fake reading in memory. Every other demo has no Codex, and none reads the real ~/.codex.
        let codex = CodexModel(demo: scenario.demoCodex?.reading(now: clock.now()))
        // tokens-open / readme-hero: made-up figures in memory. Every other demo has no Tokens row.
        preferences.claudeTokensExpanded = scenario.demoTokens?.expanded ?? false
        var claudeTokens = TokensModel()
        if let demoTokens = scenario.demoTokens {
            let now = clock.now()
            let intervals = TokenIntervals.claude(windows: store.snapshot?.windows ?? [], hidden: preferences.hiddenWindows, now: now)
            claudeTokens = TokensModel(demo: demoTokens.tally(now: now), intervals: intervals, now: now)
        }
        let demoLive = scenario.demoLiveLimits
        let monitor = LiveFeedMonitor(read: { demoLive }, now: { clock.now() }, schedules: false)
        monitor.apply(enabled: scenario.liveFeed.map { $0 != .off } ?? false, speed: preferences.liveUpdateSpeed)
        return AppEnvironment(store: store, scheduler: scheduler, cli: nil, claudePath: nil, credentials: nil, activity: nil,
                              liveFeed: StatusLineFeed(settingsPath: scratch.appendingPathComponent("settings.json").path,
                                                       feedDir: scratch.appendingPathComponent("feed").path),
                              liveMonitor: monitor, history: history, creditHistory: creditHistory, credits: credits, apiKeys: apiKeys, openAIKeys: openAIKeys, codex: codex, now: { clock.now() }, demo: scenario,
                              claudeTokens: claudeTokens)
    }

    /// Demo and snapshot runs keep their files here; removed at quit (D-37).
    static func demoScratch(_ id: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ctm-demo-\(id)")
    }

    static func removeDemoScratch(_ id: String) {
        let url = demoScratch(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { try FileManager.default.removeItem(at: url) } catch {
            FileHandle.standardError.write(Data("could not remove \(url.path): \(error)\n".utf8))
        }
    }
}
