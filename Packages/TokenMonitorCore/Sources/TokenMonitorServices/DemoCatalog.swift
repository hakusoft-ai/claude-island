import Foundation
import TokenMonitorCore
import TokenMonitorFixtures

extension DemoScenario {
    /// Every §7.2 state. Row numbers refer to final-plan §7.2.
    public static let all: [DemoScenario] = [
        DemoScenario(id: "not-installed", rows: [1], surface: .onboarding(step: "missing"), expected: .claudeCodeMissing,
                     cli: .missing, credential: false, steps: [DemoStep(minutesBeforeNow: 0, response: .named("empty_account"))]),
        DemoScenario(id: "signed-out", rows: [2], surface: .onboarding(step: "signedOut"), expected: .signedOut,
                     cli: .signedOut, credential: false, steps: [DemoStep(minutesBeforeNow: 0, response: .named("empty_account"))]),
        DemoScenario(id: "signing-in", rows: [3], surface: .onboarding(step: "signingIn"), expected: .signingIn,
                     cli: .signedOut, credential: false, steps: [], action: .beginSignIn),
        ok("sign-in-success", rows: [4], "max_with_fable", surface: .onboarding(step: "success")),
        DemoScenario(id: "first-load", rows: [5], surface: .popover(), expected: .loading, cli: .signedIn, credential: true, steps: []),
        ok("pro", rows: [6], "pro_session_weekly"),
        ok("max", rows: [7], "max_with_fable"),
        ok("ultra", rows: [8], "ultra_weekly_only"),
        ok("ultra-refresh-page", rows: [8, 24], "ultra_weekly_only", surface: .settings(section: .refresh)),
        ok("team-spend", rows: [9], "spend_enabled"),
        ok("many-unknown", rows: [10], "unknown_kind"),
        ok("many-unknown-notch", rows: [10, 23], "unknown_kind", surface: .notch(variant: "expanded")),
        ok("no-limits", rows: [11], "empty_account"),
        ok("near-limit", rows: [12], "max_near_limit"),
        ok("limit-hit", rows: [13], "over_limit_105"),
        DemoScenario(id: "reset-refreshing", rows: [14], surface: .popover(), expected: .ok, cli: .signedIn, credential: true,
                     steps: [DemoStep(minutesBeforeNow: 0.2, response: .named("max_with_fable"))], clockMinutesAfterNow: 134.5),
        DemoScenario(id: "stale-offline", rows: [15], surface: .popover(), expected: .stale, cli: .signedIn, credential: true,
                     steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .offline)]),
        DemoScenario(id: "throttled", rows: [16], surface: .popover(), expected: .throttled, cli: .signedIn, credential: true,
                     steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .body("throttled_429_retry0", status: 429, retryAfter: "6900"))]),
        DemoScenario(id: "throttled-settings", rows: [16, 24], surface: .settings(section: .refresh), expected: .throttled, cli: .signedIn,
                     credential: true, steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .body("throttled_429_retry0", status: 429, retryAfter: "6900"))]),
        DemoScenario(id: "data-paused", rows: [17], surface: .popover(), expected: .dataPaused, cli: .signedIn, credential: true,
                     steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .named("unauthorized_401"))]),
        DemoScenario(id: "needs-sign-in", rows: [18], surface: .popover(), expected: .needsSignIn, cli: .signedIn, credential: true,
                     steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .named("unauthorized_401"), cli: .signedOut)]),
        DemoScenario(id: "source-rejected", rows: [19], surface: .popover(), expected: .sourceRejected, cli: .signedIn, credential: true,
                     steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .named("forbidden_403"))]),
        DemoScenario(id: "unrecognized", rows: [20], surface: .popover(), expected: .unrecognizedSchema, cli: .signedIn, credential: true,
                     steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .named("unrecognized_schema"))]),
        DemoScenario(id: "account-changed", rows: [21], surface: .popover(), expected: .ok, cli: .signedIn, credential: true,
                     steps: [maxOK, DemoStep(minutesBeforeNow: 0, response: .named("max_with_fable"), accountB: true)]),
        DemoScenario(id: "disconnected", rows: [22], surface: .popover(), expected: .disconnected, cli: .signedIn, credential: true,
                     steps: [maxOK], action: .disconnect),
        ok("notch-compact", rows: [23], "max_with_fable", surface: .notch(variant: "compact")),
        ok("notch-warning", rows: [23], "max_near_limit", surface: .notch(variant: "compact")),
        ok("notch-limit", rows: [23], "over_limit_105", surface: .notch(variant: "compact")),
        ok("notch-weekly-only", rows: [23], "ultra_weekly_only", surface: .notch(variant: "expanded")),
        ok("notch-pill", rows: [23], "max_with_fable", surface: .notch(variant: "pill")),
        ok("notch-hidden", rows: [23], "max_with_fable", surface: .notch(variant: "hidden")),
        ok("appearance", rows: [24], "max_with_fable", surface: .settings(section: .appearance)),
        ok("settings", rows: [24], "max_with_fable", surface: .settings(section: .general)),
        ok("settings-about", rows: [24], "max_with_fable", surface: .settings(section: .about)),
        ok("settings-advanced", rows: [24], "max_with_fable", surface: .settings(section: .advanced)),
        ok("settings-search", rows: [24], "max_with_fable", surface: .settings(section: .general, query: "notch")),
        ok("settings-search-empty", rows: [24], "max_with_fable", surface: .settings(section: .general, query: "zzzz")),
        ok("history", rows: [25], "max_with_fable", surface: .history(empty: false)),
        ok("history-empty", rows: [25], "max_with_fable", surface: .history(empty: true)),
        ok("rings", rows: [26], "max_with_fable", surface: .popover(style: "rings")),
        ok("bars", rows: [26], "max_with_fable", surface: .popover(style: "bars")),
        updateAvailableScenario(),
        creditsScenario("on-credits", "on_credits", dropPerSample: 210),      // $8.40 / h
        creditsScenario("credits-idle", "spend_enabled", dropPerSample: 0),   // flat: nothing being spent
        apiKeysScenario("api-keys", keys: .standard),
        apiKeysScenario("api-keys-open", keys: DemoAPIKeys.standard.opened),
        codexScenario("claude-and-codex", .fresh),
        codexScenario("codex-stale", .stale),
        codexScenario("codex-early-weekly", .earlyWeekly, style: "bars"),
        codexScenario("codex-after-reset", .afterReset, style: "bars"),
        liveFeedScenario("live-feed-live", .live),
        liveFeedScenario("live-feed-idle", .idle),
        liveFeedScenario("live-feed-off", .off),
        tokensScenario("tokens-open", expanded: true),
        readmeHeroScenario(),
    ]

    /// The plan this scenario's demo account is on: Pro, Max, Ultra or Team; everything else stays Max.
    public var planName: String {
        if id == "pro" { return "Pro" }
        if id.hasPrefix("ultra") || (demoCodex != nil && id != "readme-hero") { return "Ultra" }
        if id == "team-spend" { return "Team" }
        return "Max"
    }

    public static func named(_ id: String) -> DemoScenario? {
        all.first { $0.id == id }
    }

    /// Builds a store with fakes, plays the steps on a pinned clock, and returns it.
    /// The clock ends at `Fixtures.referenceNow` (+ `clockMinutesAfterNow`), matching the mockup.
    @MainActor
    public func makeStore() async -> (store: UsageStore, clock: DemoClock) {
        let clock = DemoClock(Fixtures.referenceNow)
        let keychain = DemoKeychain(token: credential ? "demo-token-1" : nil)
        let files = DemoFiles(account: DemoFiles.account(DemoFiles.accountA, plan: planName))
        let cliFake = DemoCLI(mode: cli)
        let source = FixtureUsageSource(steps: steps.map(\.response))
        let provider = CredentialProvider(keychain: keychain, files: files, env: [:], home: "/demo", now: { clock.now() })
        let credits = demoCredits.map { FixtureCreditsSource(balance: $0) }
        let cycle = FetchCycle(credentials: provider, source: source, cli: cliFake, creditsSource: credits, now: { clock.now() })
        let store = UsageStore(cycle: cycle, credentials: provider, state: InMemoryStateStore(), now: { clock.now() })
        store.networkReachable = networkReachable
        for step in steps {
            clock.set(Fixtures.referenceNow.addingTimeInterval(-step.minutesBeforeNow * 60))
            if let mode = step.cli { cliFake.set(mode) }
            if step.accountB { files.set(account: DemoFiles.account(DemoFiles.accountB, plan: planName)) }
            await provider.invalidate()
            await store.refresh(.scheduled)
        }
        switch action {
        case .none: break
        case .disconnect: store.disconnect()
        case .beginSignIn: store.beginSignIn()
        }
        clock.set(Fixtures.referenceNow.addingTimeInterval(clockMinutesAfterNow * 60))
        return (store, clock)
    }
}
