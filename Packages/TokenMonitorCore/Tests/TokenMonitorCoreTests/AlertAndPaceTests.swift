import Foundation
import Testing
@testable import TokenMonitorCore

@Suite("AlertRules")
struct AlertRulesTests {
    static let reset1 = refNow.plus(minutes: 120)
    static let reset2 = refNow.plus(minutes: 420)

    static func run(_ percents: [Double], resets: [Date]? = nil, account: String = "acct-1",
                    settings: AlertSettings = AlertSettings(), ledger: AlertLedger = AlertLedger())
        -> (events: [[AlertEvent]], ledger: AlertLedger) {
        var current = ledger
        var all: [[AlertEvent]] = []
        for (index, percent) in percents.enumerated() {
            let reset = resets?[index] ?? reset1
            let snap = snapshot([window(.session, percent, resets: reset, label: "Session")], account: account)
            let result = AlertRules.evaluate(snapshot: snap, settings: settings, ledger: current, now: refNow)
            all.append(result.events)
            current = result.ledger
        }
        return (all, current)
    }

    static func thresholds(_ events: [AlertEvent]) -> [Int] {
        events.compactMap { if case .threshold(_, _, let value, _) = $0 { return value } else { return nil } }
    }

    @Test("76 -> 91 -> 101 % gives exactly three notifications (manual check, automated)")
    func threeCrossingsThreeNotifications() {
        let result = Self.run([76, 91, 101])
        #expect(result.events.map(Self.thresholds) == [[75], [90], [100]])
    }

    @Test func staysAboveDoesNotRefire() {
        let result = Self.run([76, 80, 85, 89])
        #expect(result.events.flatMap(Self.thresholds) == [75])
    }

    @Test func jumpAcrossSeveralFiresOnlyTheHighest() {
        let result = Self.run([10, 101, 101])
        #expect(result.events.map(Self.thresholds) == [[], [100], []])
    }

    @Test func newResetsAtReArms() {
        let result = Self.run([80, 80], resets: [Self.reset1, Self.reset2])
        #expect(result.events.map(Self.thresholds) == [[75], [75]])
    }

    @Test func fiftyIsAvailableButOffByDefault() {
        #expect(Self.run([55]).events.flatMap(Self.thresholds).isEmpty)
        let fifty = AlertSettings(defaults: [50, 75, 90, 100])
        #expect(Self.run([55], settings: fifty).events.flatMap(Self.thresholds) == [50])
        let perWindow = AlertSettings(thresholds: ["session": [90]])
        #expect(Self.run([80, 95], settings: perWindow).events.map(Self.thresholds) == [[], [90]])
    }

    @Test func accountChangeIsolatesState() {
        let first = Self.run([80], account: "acct-1")
        let second = Self.run([80], account: "acct-2", ledger: first.ledger)
        #expect(second.events.flatMap(Self.thresholds) == [75])
        let back = Self.run([80], account: "acct-1", ledger: second.ledger)
        #expect(back.events.flatMap(Self.thresholds).isEmpty)
    }

    @Test func windowResetEventWhenUsedUpWindowReturns() {
        let result = Self.run([100, 3], resets: [Self.reset1, Self.reset2])
        #expect(result.events[1].contains(.windowReset(windowId: "session", label: "Session")))
        let off = Self.run([100, 3], resets: [Self.reset1, Self.reset2], settings: AlertSettings(resetNotification: false))
        #expect(!off.events[1].contains(.windowReset(windowId: "session", label: "Session")))
    }

    /// Anthropic's `resets_at` jitters under a second ("17:59:59.809242" then "18:00:00.454097" for one window): one period.
    @Test func subSecondResetJitterIsOnePeriod() {
        let reset = Date(timeIntervalSince1970: 1_796_000_000)
        let jitter = [reset.addingTimeInterval(-0.19), reset.addingTimeInterval(0.45), reset.addingTimeInterval(-0.4), reset.addingTimeInterval(1.2)]
        let result = Self.run([80, 82, 84, 86], resets: jitter)
        #expect(result.events.map(Self.thresholds) == [[75], [], [], []])
        // The same ledger one real period later (5 h) fires again.
        let next = Self.run([80], resets: [reset.addingTimeInterval(5 * 3600)], ledger: result.ledger)
        #expect(next.events.map(Self.thresholds) == [[75]])
    }

    @Test func jitterDoesNotFakeAWindowReset() {
        let reset = Date(timeIntervalSince1970: 1_796_000_000)
        let result = Self.run([100, 99], resets: [reset.addingTimeInterval(-0.2), reset.addingTimeInterval(0.6)])
        #expect(!result.events.flatMap { $0 }.contains(.windowReset(windowId: "session", label: "Session")))
        // A real new period still does.
        let real = Self.run([100, 3], resets: [reset, reset.addingTimeInterval(5 * 3600)])
        #expect(real.events[1].contains(.windowReset(windowId: "session", label: "Session")))
    }

    @Test func aKeyFromBeforeTheChangeStillDedups() {
        let window = window(.session, 80, resets: Self.reset1, label: "Session")
        let old = AlertLedger(fired: [AlertRules.key("acct-1", window, 75)],
                              previous: ["acct-1|session": .init(percent: 80, resetsAt: Self.reset1)])
        let result = Self.run([81], resets: [Self.reset1.addingTimeInterval(0.4)], ledger: old)
        #expect(result.events.flatMap(Self.thresholds).isEmpty)
    }

    @Test func windowsPastTheirResetAreSkipped() {
        let snap = snapshot([window(.session, 99, resets: refNow.plus(minutes: -1))])
        #expect(AlertRules.evaluate(snapshot: snap, settings: AlertSettings(), ledger: AlertLedger(), now: refNow).events.isEmpty)
    }

    @Test func ledgerPrunesOldKeys() {
        let old = "acct-1|session|\(Int(refNow.plus(minutes: -9 * 1440).timeIntervalSince1970))|75"
        let fresh = "acct-1|session|\(Int(Self.reset1.timeIntervalSince1970))|75"
        let ledger = AlertLedger(fired: [old, fresh])
        let result = AlertRules.evaluate(snapshot: snapshot([]), settings: AlertSettings(), ledger: ledger, now: refNow)
        #expect(result.ledger.fired == [fresh])
    }
}

@Suite("Pace")
struct PaceTests {
    // session: 5 h ending 2 h from now -> 60 % elapsed
    static let sessionReset = refNow.plus(minutes: 120)

    @Test func sessionOverPaceRunsOutBeforeReset() throws {
        let info = try #require(Pace.hint(for: window(.session, 80, resets: Self.sessionReset), now: refNow))
        #expect(abs(info.elapsedFraction - 0.6) < 1e-9)
        #expect(abs(info.projectedAtReset - 133.333) < 0.01)
        // runout fraction = elapsed / used = 0.6 / 0.8 = 0.75 of 5 h after start
        let start = Self.sessionReset.plus(minutes: -300)
        #expect(info.runoutAt == start.plus(minutes: 225))
    }

    @Test func onPaceHasInfoButNoHint() throws {
        let underPace = window(.session, 40, resets: Self.sessionReset)
        #expect(Pace.hint(for: underPace, now: refNow) == nil)
        let info = try #require(Pace.info(for: underPace, now: refNow))
        #expect(info.runoutAt == nil)
        #expect(abs(info.projectedAtReset - 66.667) < 0.01)
    }

    @Test func weeklyLengthIsSevenDays() throws {
        // 7 d window ending 3.5 d from now -> 50 % elapsed
        let reset = refNow.plus(minutes: 3.5 * 1440)
        let info = try #require(Pace.hint(for: window(.weeklyScoped(model: "fable"), 75, resets: reset), now: refNow))
        #expect(abs(info.elapsedFraction - 0.5) < 1e-9)
    }

    @Test func earlyWeeklyWarningRequiresTimeAndMeaningfulUsage() {
        let start = refNow.plus(minutes: -30)
        let reset = start.addingTimeInterval(UsageWindow.weekDuration)
        for kind in [WindowKind.weeklyAll, .weeklyScoped(model: "fable")] {
            let fast = window(kind, 10, resets: reset)
            #expect(Pace.hint(for: fast, now: refNow.addingTimeInterval(-1)) == nil)
            #expect(Pace.hint(for: fast, now: refNow) != nil)
            let small = window(kind, 9, resets: reset)
            #expect(Pace.projection(for: small, now: refNow) == nil)
            let regular = start.addingTimeInterval(UsageWindow.weekDuration * 0.1)
            #expect(Pace.projection(for: small, now: regular) != nil)
            #expect(Pace.hint(for: small, now: regular) == nil)
            #expect(Pace.hint(for: window(kind, 100, resets: reset), now: refNow) == nil)
        }
    }

    @Test func sessionUnderTenPercentElapsedGivesNoHint() {
        // 5 h window ending 4 h 35 min from now -> 8.3 % elapsed, heavily over pace
        #expect(Pace.hint(for: window(.session, 50, resets: refNow.plus(minutes: 275)), now: refNow) == nil)
    }

    @Test func noResetsAtOrUnknownKindGivesNone() {
        #expect(Pace.info(for: window(.session, 50, resets: nil), now: refNow) == nil)
        #expect(Pace.info(for: window(.unknown("monthly"), 50, resets: Self.sessionReset), now: refNow) == nil)
    }

    @Test func passedResetOrLimitHitGivesNoHint() {
        #expect(Pace.info(for: window(.session, 50, resets: refNow.plus(minutes: -1)), now: refNow) == nil)
        #expect(Pace.hint(for: window(.session, 104, resets: Self.sessionReset), now: refNow) == nil)
    }

    @Test func hintOnOneMeterOnlyTheEarliestRunout() {
        let weeklyReset = refNow.plus(minutes: 3.5 * 1440)
        let windows = [
            window(.session, 80, resets: Self.sessionReset),
            window(.weeklyScoped(model: "fable"), 75, resets: weeklyReset),
            window(.weeklyAll, 20, resets: weeklyReset),
        ]
        #expect(Pace.hintedWindowId(windows, now: refNow) == "session")
        #expect(Pace.hintedWindowId([windows[2]], now: refNow) == nil)
    }
}
