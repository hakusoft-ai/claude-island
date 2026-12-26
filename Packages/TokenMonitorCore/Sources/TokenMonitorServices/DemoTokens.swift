import Foundation
import TokenMonitorCore

/// Made-up token figures for a demo run (mockups/token-usage.html, variant A): two running sessions in invented projects, and
/// today / 5-hour / weekly totals. Never read from a log; a demo run has no token reader.
public struct DemoTokens: Sendable, Equatable {
    /// Whether the popover opens with the Tokens row unfolded.
    public var expanded: Bool

    public init(expanded: Bool) { self.expanded = expanded }

    /// The tally at `now`: totals for Today, the 5-hour window and the week, in that order.
    public func tally(now: Date) -> TokenTally {
        let northwind = TokenSession(id: "demo-northwind-web", project: "northwind-web", model: "claude-opus-4-5",
                                     lastTurnAt: now.addingTimeInterval(-40), newTokens: 139_400,
                                     contextTokens: 76_600, contextWindow: nil)   // Claude logs carry no window size, so the real row has no bar
        let atlas = TokenSession(id: "demo-atlas-api", project: "atlas-api", model: "claude-sonnet-4-5",
                                 lastTurnAt: now.addingTimeInterval(-130), newTokens: 58_200,
                                 contextTokens: 31_200, contextWindow: nil)   // Claude logs carry no window size, so the real row has no bar
        let today = TokenTotals(newInput: 270_000, output: 142_000, cached: 9_840_000)
        return TokenTally(
            totals: [today,
                     TokenTotals(newInput: 160_000, output: 76_000, cached: 5_120_000),
                     TokenTotals(newInput: 2_300_000, output: 980_000, cached: 71_400_000)],
            activeSessions: [northwind, atlas], lastSession: northwind,
            lastUsed: northwind.lastTurnAt, lastUsedDay: today)
    }
}
