import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Approved mockup `mockups/menubar-redesign.html`, variant 1 "Live ring", as the new default (2026-11-20):
/// a ring filled with the busiest window, a tick at even pace, then "Claude Island 35% · Fri".
/// t0 is Thu 2026-11-19 1:46 pm, Los Angeles.
struct MenuBarRingTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)

    static func model(_ percent: Double, reset: Date) -> StatusItemModel {
        StatusItemModel.make(phase: .ok, snapshot: BannerAndNotchTests.snapshot([percent], reset: reset), style: .ring,
                             choice: nil, threshold: 80, now: t0, format: format)
    }

    @Test func ringFillsWithUsageAndTicksAtEvenPace() throws {
        let reset = t0.addingTimeInterval(86_400 + 20 * 3600)          // Sat 9:46 am
        let model = Self.model(35, reset: reset)
        let window = try #require(BannerAndNotchTests.snapshot([35], reset: reset).windows.first)
        #expect(model.text == "35%")
        #expect(model.ring?.fraction == 0.35)
        #expect(model.ring?.paceFraction == Pace.info(for: window, now: t0)?.elapsedFraction)
        #expect(model.detail == "Saturday")
        #expect(model.limit == "Weekly")
        #expect(model.tone == .normal)
    }

    @Test func detailIsATimeLaterTodayAndACountdownInTheLastHour() {
        #expect(Self.model(61, reset: t0.addingTimeInterval(2 * 3600 + 14 * 60)).detail == "4 pm")
        #expect(Self.model(61, reset: t0.addingTimeInterval(42 * 60)).detail == "42 min")
    }

    @Test func atTheLimitSaysLimitWithTheWayBack() {
        let model = Self.model(100, reset: t0.addingTimeInterval(42 * 60))
        #expect(model.text == "Limit")
        #expect(model.tone == .crit)
        #expect(model.ring?.fraction == 1)
        #expect(model.detail == "back in 42 min")
        #expect(Self.model(100, reset: t0.addingTimeInterval(2 * 3600 + 14 * 60)).detail == "back 4 pm")
        #expect(Self.model(100, reset: t0.addingTimeInterval(86_400 + 20 * 3600)).detail == "back Saturday")
    }

    /// glance-data.html 2: the menu bar names the limit it shows.
    @Test func limitNamesEachWindowKind() {
        func name(_ kind: WindowKind, _ label: String = "x") -> String {
            StatusItemModel.limitName(UsageWindow(kind: kind, group: "g", label: label, usedPercent: 1, resetsAt: nil, nominalDuration: nil))
        }
        #expect(name(.session) == "5-hour")
        #expect(name(.weeklyAll) == "Weekly")
        #expect(name(.weeklyScoped(model: "fable")) == "Fable")
        #expect(name(.unknown("x"), "A very long window label") == "A very long ")
    }

    @Test func fullWeekdayIsSpelledOut() {
        #expect(Self.format.fullWeekday(t0) == "Thursday")
        #expect(Self.format.shortResetDetail(t0.addingTimeInterval(86_400), now: t0) == "Fri")
        #expect(Self.format.shortResetDetail(t0.addingTimeInterval(42 * 60), now: t0) == "42m")
    }

    @Test func nearTheLimitWarns() {
        #expect(Self.model(86, reset: t0.addingTimeInterval(3 * 86_400)).tone == .warn)
    }

    @Test func otherStylesHaveNoRing() {
        let percent = StatusItemModel.make(phase: .ok, snapshot: BannerAndNotchTests.snapshot([35]), style: .percent,
                                           choice: nil, threshold: 80, now: t0, format: Self.format)
        #expect(percent.ring == nil)
        #expect(percent.detail == nil)
    }

    @Test func savedPaceStyleMovesToTheRingAndPaceIsNoLongerOffered() {
        #expect(MenuBarStyle.migrated("pace") == .ring)
        #expect(MenuBarStyle.migrated(nil) == .ring)
        #expect(MenuBarStyle.migrated("nonsense") == .ring)
        #expect(MenuBarStyle.migrated("bars") == .bars)
        #expect(MenuBarStyle.selectable == [.ring, .icon, .percent, .bars, .countdown])
    }
}
