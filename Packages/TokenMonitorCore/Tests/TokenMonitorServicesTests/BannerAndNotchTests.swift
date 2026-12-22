import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

@Suite("Banner copy and notch visibility")
struct BannerAndNotchTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)

    static func snapshot(_ percents: [Double] = [40], fetched: Date = t0.addingTimeInterval(-47 * 60), reset: Date? = nil) -> UsageSnapshot {
        let windows = percents.enumerated().map { index, used in
            UsageWindow(kind: index == 0 ? .weeklyAll : .weeklyScoped(model: "m\(index)"), group: "weekly", label: "W\(index)",
                        usedPercent: used, resetsAt: reset ?? t0.addingTimeInterval(86_400), nominalDuration: UsageWindow.weekDuration)
        }
        return UsageSnapshot(accountId: "a", accountEmail: "a@example.com", windows: windows, spend: nil, plan: nil,
                             source: .fixture, fetchedAt: fetched, schemaWarnings: [])
    }

    static func banner(_ phase: UsagePhase, snapshot: UsageSnapshot? = snapshot(), notice: StoreEvent? = nil, penalty: Bool = false) -> Banner? {
        Banner.make(phase: phase, snapshot: snapshot, notice: notice, penaltyBox: penalty, now: t0, format: format)
    }

    @Test func okAndLoadingHaveNoBannerUnlessTheAccountChanged() {
        #expect(Self.banner(.ok) == nil)
        #expect(Self.banner(.loading, snapshot: nil) == nil)
        let changed = Self.banner(.ok, notice: .accountChanged(email: "b@example.com"))
        #expect(changed?.title == "Now signed in as b@example.com")
        #expect(changed?.actions == [.dismiss])
    }

    @Test func offlineShowsAgeAndThrottledShowsNextUpdate() {
        #expect(Self.banner(.stale(.offline))?.message == "Showing figures from 47 min ago. Updates resume when the connection returns.")
        #expect(Self.banner(.stale(.server(503)))?.title == "Couldn't update")
        let until = t0.addingTimeInterval(55 * 60)
        let throttled = Self.banner(.throttled(until: until))
        #expect(throttled?.title == "Claude is limiting how often usage can be checked")
        #expect(throttled?.message == "Next update \(Self.format.clock(until)). Manual refresh is off until then.")
        #expect(Self.banner(.throttled(until: until), penalty: true)?.title == "Claude asked us to wait")
    }

    /// final-plan §7.2 rows 17, 18, 19: paused offers sign-in; rejected NEVER offers re-auth.
    @Test func pausedNeedsSignInAndRejectedAreDistinct() {
        #expect(Self.banner(.dataPaused)?.title == "Data paused — open Claude Code or sign in again")
        #expect(Self.banner(.needsSignIn)?.actions == [.signIn])
        let rejected = Self.banner(.sourceRejected)
        #expect(rejected?.title == "Anthropic refused this request")
        #expect(rejected?.actions.contains(.signIn) == false)
        #expect(rejected?.actions == [.copyDiagnostics, .tryAgain])
        #expect(Self.banner(.unrecognizedSchema)?.actions == [.copyDiagnostics])
    }

    @Test func setupPhasesUseThePlanCopy() {
        #expect(Self.banner(.claudeCodeMissing)?.actions == [.install, .locate, .relaunch])   // B 3.8
        let signedOut = Self.banner(.signedOut, snapshot: nil)
        #expect(signedOut?.message == "Opens Anthropic's sign-in in your browser. Claude Island never sees your password.")
        #expect(Self.banner(.disconnected)?.actions == [.reconnect])
    }

    @Test func notableRules() {
        #expect(!NotchVisibility.isNotable(phase: .ok, snapshot: Self.snapshot([50]), threshold: 80, now: t0))
        #expect(NotchVisibility.isNotable(phase: .ok, snapshot: Self.snapshot([50, 80]), threshold: 80, now: t0))
        #expect(NotchVisibility.isNotable(phase: .ok, snapshot: Self.snapshot([104]), threshold: 80, now: t0))
        #expect(NotchVisibility.isNotable(phase: .ok, snapshot: Self.snapshot([5], reset: t0.addingTimeInterval(-1)), threshold: 80, now: t0))
        #expect(NotchVisibility.isNotable(phase: .throttled(until: t0), snapshot: Self.snapshot([5]), threshold: 80, now: t0))
        #expect(NotchVisibility.isNotable(phase: .needsSignIn, snapshot: nil, threshold: 80, now: t0))
        #expect(!NotchVisibility.isNotable(phase: .loading, snapshot: nil, threshold: 80, now: t0))
    }

    @Test(arguments: [
        (IslandMode.off, false, true, false, true, true, IslandPlacement.hidden),
        (.always, false, true, false, true, false, .notch),
        (.notable, false, true, false, true, false, .hidden),
        (.notable, false, true, false, true, true, .notch),
        (.always, false, false, false, true, true, .hidden),   // no notch: hidden by default
        (.always, true, false, false, true, true, .pill),      // ... unless the pill was accepted
        (.always, false, true, true, true, true, .hidden),     // hidden over fullscreen by default
        (.always, false, true, true, false, true, .notch),
    ])
    func placementTable(_ row: (IslandMode, Bool, Bool, Bool, Bool, Bool, IslandPlacement)) {
        #expect(NotchVisibility.placement(mode: row.0, pillWithoutNotch: row.1, hasNotch: row.2, fullscreenActive: row.3,
                                          hideOverFullscreen: row.4, notable: row.5) == row.6)
    }
}
