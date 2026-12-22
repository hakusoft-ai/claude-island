import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Approved mockups: `app-name.html` (menu bar A, island 1) and `island-header.html` variant 1 "Verdict + live"
/// (2026-11-20): the expanded header leads with the app name; the right wing is a coloured verdict about the
/// island's window plus its value. t0 is Thu 2026-11-19 1:46 pm, Los Angeles.
struct AppNameTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)

    static func header(_ percent: Double, reset: Date, threshold: Double = 80) -> IslandContent.Header {
        IslandContent.make(phase: .ok, snapshot: BannerAndNotchTests.snapshot([percent], reset: reset), choice: nil,
                           threshold: threshold, now: t0, format: format).expandedHeader
    }

    @Test func theNameIsClaudeIsland() {
        #expect(AppIdentity.name == "Claude Island")
    }

    @Test func comfortableIsOnPaceWithTheValue() {
        let header = Self.header(34, reset: t0.addingTimeInterval(86_400))
        #expect(header.title == "Claude Island")
        #expect(header.verdict == IslandContent.Verdict(text: "On pace", tone: .good))
        #expect(header.value == "34%")
    }

    @Test func burningFasterThanTheWindowAllowsSaysWhenItRunsOut() throws {
        let header = Self.header(70, reset: t0.addingTimeInterval(3 * 86_400))
        let verdict = try #require(header.verdict)
        #expect(verdict.text == "Over pace")
        #expect(verdict.tone == .warn)
        #expect(header.value == "70%")
    }

    @Test func nearTheThresholdSaysNearLimit() {
        let header = Self.header(91, reset: t0.addingTimeInterval(86_400))
        #expect(header.verdict == IslandContent.Verdict(text: "Near limit", tone: .warn))
        #expect(header.value == "91%")
    }

    @Test func atTheLimitSaysWhenItComesBackAndDropsTheValue() {
        let today = Self.header(100, reset: t0.addingTimeInterval(42 * 60))
        #expect(today.verdict == IslandContent.Verdict(text: "Limit · back 2:28 pm", tone: .crit))
        #expect(today.value == nil)
        let later = Self.header(100, reset: t0.addingTimeInterval(3 * 86_400))
        #expect(later.verdict?.text == "Limit · back Sun")
    }

    @Test func statesWithoutAWindowHaveOnlyTheNameAndTheirWord() {
        let signedOut = IslandContent.make(phase: .signedOut, snapshot: nil, choice: nil, threshold: 80, now: t0).expandedHeader
        #expect(signedOut.title == "Claude Island")
        #expect(signedOut.verdict == nil)
        #expect(signedOut.value == "Sign in")
    }
}
