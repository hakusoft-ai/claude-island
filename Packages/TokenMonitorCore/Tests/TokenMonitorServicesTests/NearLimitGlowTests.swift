import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Approved mockup "Near-Limit Glow": island A (halo), menu bar A (ring breathes).
struct NearLimitGlowTests {
    static func weekly(_ used: Double) -> UsageSnapshot {
        let window = UsageWindow(kind: .weeklyAll, group: "weekly", label: "Weekly", usedPercent: used,
                                 resetsAt: t0.addingTimeInterval(3 * 86_400), nominalDuration: UsageWindow.weekDuration)
        return UsageSnapshot(accountId: "a", accountEmail: nil, windows: [window], spend: nil, plan: nil,
                             source: .fixture, fetchedAt: t0, schemaWarnings: [])
    }

    @Test func nothingGlowsBelowTheThreshold() {
        #expect(NearLimitGlow.make(usedPercent: 79.4, threshold: 80) == nil)
        #expect(NearLimitGlow.make(usedPercent: 0, threshold: 80) == nil)
    }

    @Test func intensityClimbsFromTheThresholdToTheLimit() throws {
        let start = try #require(NearLimitGlow.make(usedPercent: 80, threshold: 80))
        #expect(start.intensity == 0 && !start.atLimit && start.period == 2.6)
        let mid = try #require(NearLimitGlow.make(usedPercent: 90, threshold: 80))
        #expect(mid.intensity == 0.5 && abs(mid.period - (2.6 - 2.6 / 3)) < 1e-9)
        let limit = try #require(NearLimitGlow.make(usedPercent: 104, threshold: 80))
        #expect(limit.intensity == 1 && limit.atLimit && limit.period == 1.2)
    }

    @Test func theGlowTurnsRedAtNinetyPercent() throws {
        #expect(try #require(NearLimitGlow.make(usedPercent: 80, threshold: 80)).red == false)
        #expect(try #require(NearLimitGlow.make(usedPercent: 89.4, threshold: 80)).red == false)
        let ninety = try #require(NearLimitGlow.make(usedPercent: 90, threshold: 80))
        #expect(ninety.red && !ninety.atLimit)          // red, but still the slower near-limit breath
        #expect(try #require(NearLimitGlow.make(usedPercent: 100, threshold: 80)).red)
        // A threshold above 90 starts red straight away.
        #expect(try #require(NearLimitGlow.make(usedPercent: 95, threshold: 95)).red)
    }

    @Test func aCustomThresholdRescalesTheRamp() throws {
        let glow = try #require(NearLimitGlow.make(usedPercent: 95, threshold: 90))
        #expect(glow.intensity == 0.5)
        #expect(NearLimitGlow.make(usedPercent: 99.4, threshold: 100) == nil)
    }

    @Test func theGlowFollowsTheRoundedPercentOnScreen() throws {
        #expect(NearLimitGlow.make(usedPercent: 79.4, threshold: 80) == nil)          // reads "79%"
        #expect(NearLimitGlow.make(usedPercent: 79.6, threshold: 80) != nil)          // reads "80%"
        #expect(try #require(NearLimitGlow.make(usedPercent: 89.6, threshold: 80)).red)   // reads "90%": red
        #expect(try #require(NearLimitGlow.make(usedPercent: 89.4, threshold: 80)).red == false)
    }

    @Test func thePeriodIsQuantizedToFourSteps() {
        let periods = Set((0...99).compactMap { NearLimitGlow.make(usedPercent: 80 + Double($0) * 0.19, threshold: 80) }
            .filter { !$0.atLimit }.map(\.period))
        #expect(periods.count == 4)
        #expect(periods.max() == 2.6 && abs(periods.min()! - 1.3) < 1e-9)
        // A one-point move inside a band keeps the breath's period.
        #expect(NearLimitGlow.make(usedPercent: 81, threshold: 80)?.period == NearLimitGlow.make(usedPercent: 82, threshold: 80)?.period)
    }

    @Test func aPeriodChangeKeepsThePhase() {
        var clock = BreathClock()
        #expect(clock.level(at: t0, period: 2) == 0)
        #expect(abs(clock.level(at: t0.addingTimeInterval(1), period: 2) - 1) < 1e-9)      // half a period: brightest
        // Retime right at the peak: still at the peak, then eases down over the new period.
        #expect(abs(clock.level(at: t0.addingTimeInterval(1), period: 4) - 1) < 1e-9)
        #expect(abs(clock.level(at: t0.addingTimeInterval(3), period: 4) - 0) < 1e-9)
        #expect(clock.level(at: t0, period: 0) == 0)
    }

    @Test func islandAndMenuBarCarryTheGlowOnlyNearALimit() {
        func island(_ used: Double) -> NearLimitGlow? {
            IslandContent.make(phase: .ok, snapshot: Self.weekly(used), choice: nil, threshold: 80, now: t0).compact.glow
        }
        func menuBar(_ used: Double, phase: UsagePhase = .ok) -> NearLimitGlow? {
            StatusItemModel.make(phase: phase, snapshot: Self.weekly(used), style: .ring, choice: nil, threshold: 80, now: t0).glow
        }
        #expect(island(72) == nil && menuBar(72) == nil)
        #expect(island(84)?.intensity == menuBar(84)?.intensity)
        #expect(abs((island(84)?.intensity ?? 0) - 0.2) < 1e-9)
        #expect(island(100)?.atLimit == true && menuBar(100)?.atLimit == true)
        #expect(menuBar(84, phase: .stale(.offline)) == nil)   // a dimmed item doesn't glow
    }
}
