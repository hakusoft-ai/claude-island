import Foundation
import TokenMonitorCore
import TokenMonitorFixtures

/// Which surface the app opens for a `--fixture` screenshot.
public enum DemoSurface: Sendable, Equatable {
    case popover(style: String = "pace")          // "pace" | "bars" | "rings"
    case onboarding(step: String)                 // "missing" | "signedOut" | "signingIn" | "success"
    case notch(variant: String)                   // compact | expanded | pill | hidden
    case settings(section: SettingsSection, query: String = "")
    case history(empty: Bool)
}

public enum PhaseTag: String, Sendable {
    case claudeCodeMissing, signedOut, signingIn, loading, ok, stale, throttled
    case dataPaused, needsSignIn, sourceRejected, unrecognizedSchema, disconnected

    public init(_ phase: UsagePhase) {
        switch phase {
        case .claudeCodeMissing: self = .claudeCodeMissing
        case .signedOut: self = .signedOut
        case .signingIn: self = .signingIn
        case .loading: self = .loading
        case .ok: self = .ok
        case .stale: self = .stale
        case .throttled: self = .throttled
        case .dataPaused: self = .dataPaused
        case .needsSignIn: self = .needsSignIn
        case .sourceRejected: self = .sourceRejected
        case .unrecognizedSchema: self = .unrecognizedSchema
        case .disconnected: self = .disconnected
        }
    }
}

public struct DemoStep: Sendable {
    public let minutesBeforeNow: Double
    public let response: FixtureStep
    public var cli: DemoCLI.Mode? = nil
    public var accountB = false
}

/// Local sample readings for dual-window and weekly-only Codex plans.
public struct DemoCodex: Sendable, Equatable {
    public var minutesOld: Double
    private var weeklyOnly = false
    private var awaitingResetReading = false
    private var primaryUsed = 94

    public static let earlyWeekly = DemoCodex(minutesOld: 0, weeklyOnly: true)

    public static let afterReset = DemoCodex(minutesOld: 2, weeklyOnly: true, awaitingResetReading: true)
    public static let fresh = DemoCodex(minutesOld: 6)
    /// Both windows well inside their limits: the README hero, where nothing should glow or warn.
    public static let calm = DemoCodex(minutesOld: 6, primaryUsed: 31)
    public static let stale = DemoCodex(minutesOld: 3 * 1440 + 37)   // three days old: the age reads "3d"

    public func reading(now: Date) -> CodexReading {
        if weeklyOnly {
            // A quarter of the allowance used 10 h 30 min into a seven-day window.
            let reset = now.addingTimeInterval(awaitingResetReading ? -60 : UsageWindow.weekDuration - 10.5 * 3600)
            let weekly = CodexWindow(id: CodexWindow.primaryId, windowMinutes: 10_080,
                                     usedPercent: awaitingResetReading ? 100 : 25, resetsAt: reset)
            return CodexReading(windows: [weekly], planType: "prolite", takenAt: now.addingTimeInterval(-minutesOld * 60))
        }
        return CodexReading(
            windows: [
                CodexWindow(id: CodexWindow.primaryId, windowMinutes: 300, usedPercent: Double(primaryUsed), resetsAt: now.addingTimeInterval(3 * 3600)),
                CodexWindow(id: CodexWindow.secondaryId, windowMinutes: 10_080, usedPercent: 15, resetsAt: now.addingTimeInterval(5 * 86_400)),
            ],
            planType: "plus", takenAt: now.addingTimeInterval(-minutesOld * 60))
    }
}

public enum DemoAction: Sendable { case none, disconnect, beginSignIn }

/// The live-feed state a `live-feed-*` scenario renders: on and fresh, on but quiet for a while (idle), or off.
public enum LiveFeedDemo: Sendable, Equatable { case live, idle, off }

/// One row (or more) of final-plan §7.2, reproducible with `--fixture <id>`.
public struct DemoScenario: Sendable, Identifiable {
    public let id: String
    public let rows: [Int]
    public let surface: DemoSurface
    public let expected: PhaseTag
    let cli: DemoCLI.Mode
    let credential: Bool
    let steps: [DemoStep]
    var action: DemoAction = .none
    var networkReachable = true
    var clockMinutesAfterNow: Double = 0
    public var liveFeed: LiveFeedDemo? = nil
    /// Snapshot only: shows the menu bar update arrow for this version (update-indicator.html 2).
    public var previewUpdateVersion: String? = nil
    /// The prepaid balance the demo credits endpoint reports (nil: no credits source), and the balance
    /// trail seeded into the demo credit history. Only read when the usage fixture has `spend` enabled.
    public var demoCredits: CreditBalance? = nil
    public var demoCreditSamples: [CreditSample] = []
    /// The fake organizations behind the popover's API keys groups; non-nil turns the feature on for this demo.
    public var demoAPIKeys: DemoAPIKeys? = nil
    /// A fake Codex reading, in memory only: a demo never reads the real `~/.codex`. Non-nil turns Codex on for this demo.
    public var demoCodex: DemoCodex? = nil
    /// Made-up Claude token figures for the popover's Tokens row, in memory only. Non-nil shows the row (folded or open).
    public var demoTokens: DemoTokens? = nil

    static func ok(_ id: String, rows: [Int], _ fixture: String, surface: DemoSurface = .popover()) -> DemoScenario {
        DemoScenario(id: id, rows: rows, surface: surface, expected: .ok, cli: .signedIn, credential: true,
                     steps: [DemoStep(minutesBeforeNow: 0.2, response: .named(fixture))])
    }

    /// update-indicator.html 2: the populated status item with the update arrow. Covers no §7.2 row.
    static func updateAvailableScenario() -> DemoScenario {
        var scenario = ok("update-available", rows: [], "max_with_fable")
        scenario.previewUpdateVersion = "0.2.6"
        return scenario
    }

    /// A prepaid-credit scenario: one sample every 15 min for the 90 min before the scenario's now, the
    /// balance falling `dropPerSample` each time and ending at `remaining` (0 = a flat, idle balance).
    static func creditsScenario(_ id: String, _ fixture: String, remaining: Int = 9125, granted: Int = 10_000,
                                dropPerSample: Int) -> DemoScenario {
        var scenario = ok(id, rows: [], fixture)
        scenario.demoCredits = CreditBalance(remainingMinor: remaining, grantedMinor: granted, currency: "USD", exponent: 2)
        scenario.demoCreditSamples = (0...6).map { index in
            let back = 6 - index
            return CreditSample(
                ts: Fixtures.referenceNow.addingTimeInterval(-Double(back) * 15 * 60),
                remainingMinor: remaining + back * dropPerSample)
        }
        return scenario
    }

    /// mockups/api-keys-grouped.html: an API keys group under Claude and under Codex (both folded, or Claude's unfolded), and
    /// the Settings page behind them. Codex is on, so both services show.
    static func apiKeysScenario(_ id: String, keys: DemoAPIKeys) -> DemoScenario {
        var scenario = codexScenario(id, .fresh)
        scenario.demoAPIKeys = keys
        return scenario
    }

    static func codexScenario(_ id: String, _ codex: DemoCodex, style: String = "pace") -> DemoScenario {
        var scenario = ok(id, rows: [], "ultra_weekly_low", surface: .popover(style: style))
        scenario.demoCodex = codex
        return scenario
    }

    /// mockups/readme-screenshots.html shot 5: a Max account with the Tokens row showing two made-up sessions.
    static func tokensScenario(_ id: String, expanded: Bool) -> DemoScenario {
        var scenario = ok(id, rows: [], "max_with_fable")
        scenario.demoTokens = DemoTokens(expanded: expanded)
        return scenario
    }

    /// README hero: a Max account, the Codex picker on, and a folded Tokens row.
    static func readmeHeroScenario() -> DemoScenario {
        var scenario = tokensScenario("readme-hero", expanded: false)
        scenario.demoCodex = .calm
        return scenario
    }

    static func liveFeedScenario(_ id: String, _ mode: LiveFeedDemo) -> DemoScenario {
        var scenario = ok(id, rows: [23, 24], "max_with_fable")
        if mode == .idle {   // the snapshot must be older than the 12 min feed so the feed still wins
            scenario = DemoScenario(id: id, rows: [23, 24], surface: .popover(), expected: .ok, cli: .signedIn, credential: true,
                                    steps: [DemoStep(minutesBeforeNow: 30, response: .named("max_with_fable"))])
        }
        scenario.liveFeed = mode
        return scenario
    }

    /// What the demo feed file holds: newer than the snapshot and 7 s old (live), 12 min old (idle), or nothing (off).
    public var demoLiveLimits: LiveLimits? {
        let age: TimeInterval
        switch liveFeed {
        case .live: age = 7
        case .idle: age = 12 * 60
        case .off, nil: return nil
        }
        let json = #"{"five_hour":{"used_percentage":41},"seven_day":{"used_percentage":42}}"#
        return LiveLimits.parse(Data(json.utf8), receivedAt: Fixtures.referenceNow.addingTimeInterval(-age))
    }

    static let maxOK = DemoStep(minutesBeforeNow: 47, response: .named("max_with_fable"))
}

extension DemoScenario {
    /// nil when `id` is a valid `--fixture` value (a scenario id, or `list`); otherwise the stderr
    /// message that names the valid ids.
    public static func fixtureError(for id: String) -> String? {
        if id == "list" || named(id) != nil { return nil }
        return "unknown fixture: \(id)\nvalid fixtures: \(all.map(\.id).joined(separator: ", "))"
    }
}
