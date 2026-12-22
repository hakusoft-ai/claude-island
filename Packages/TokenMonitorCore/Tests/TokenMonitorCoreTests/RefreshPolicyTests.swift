import Foundation
import Testing
@testable import TokenMonitorCore

@Suite("RefreshPolicy.nextDue")
struct RefreshPolicyTests {
    static let last = refNow
    static let both = [window(.session, 30), window(.weeklyAll, 40), window(.weeklyScoped(model: "fable"), 50)]
    static let weeklyOnly = [window(.weeklyAll, 40), window(.weeklyScoped(model: "fable"), 50)]

    static func input(
        _ windows: [UsageWindow] = both, settings: RefreshSettings = RefreshSettings(), activity: Date? = nil,
        battery: Bool = false, failures: Int = 0, feed: Bool = false, jitter: Double = 0, success: Date? = last
    ) -> PolicyInput {
        PolicyInput(
            now: last, settings: settings, windows: windows, lastRequestAt: last, lastSuccessAt: success,
            lastActivityAt: activity, onBatteryOrLowPower: battery, consecutiveFailures: failures,
            liveFeedFresh: feed, jitter: jitter
        )
    }

    static func minutes(_ due: Due) -> Double? {
        due.at.map { $0.timeIntervalSince(last) / 60 }
    }

    @Test func bothCadencesSoonestWins() {
        let due = RefreshPolicy.nextDue(Self.input())
        #expect(Self.minutes(due) == 15)
        #expect(due.reason == .sessionCadence)
    }

    @Test func sessionCadenceAloneWhenWeeklyManual() {
        let due = RefreshPolicy.nextDue(Self.input(settings: RefreshSettings(session: .every(minutes: 30), weekly: .manual)))
        #expect(Self.minutes(due) == 30)
        #expect(due.reason == .sessionCadence)
    }

    @Test func weeklyCadenceAloneWhenSessionManual() {
        let due = RefreshPolicy.nextDue(Self.input(settings: RefreshSettings(session: .manual, weekly: .every(minutes: 180))))
        #expect(Self.minutes(due) == 180)
        #expect(due.reason == .weeklyCadence)
    }

    @Test func weeklyOnlySnapshotIgnoresSessionCadence() {
        let due = RefreshPolicy.nextDue(Self.input(Self.weeklyOnly))
        #expect(Self.minutes(due) == 60)
        #expect(due.reason == .weeklyCadence)
    }

    @Test func bothManualMeansNoAutomaticFetch() {
        let due = RefreshPolicy.nextDue(Self.input(settings: RefreshSettings(session: .manual, weekly: .manual)))
        #expect(due.at == nil)
        #expect(due.reason == .manualOnly)
    }

    @Test func nearLimitShortensToFloor() {
        let windows = [window(.session, 20), window(.weeklyAll, 40), window(.weeklyScoped(model: "fable"), 81)]
        let settings = RefreshSettings(session: .every(minutes: 60), weekly: .every(minutes: 360))
        let due = RefreshPolicy.nextDue(Self.input(windows, settings: settings))
        #expect(Self.minutes(due) == 15)
        #expect(due.reason == .nearLimit)
    }

    @Test func nearLimitRespectsThresholdAndToggle() {
        let windows = [window(.weeklyAll, 79)]
        #expect(RefreshPolicy.nextDue(Self.input(windows)).reason == .weeklyCadence)
        let off = RefreshSettings(nearLimitEnabled: false)
        #expect(RefreshPolicy.nextDue(Self.input([window(.weeklyAll, 99)], settings: off)).reason == .weeklyCadence)
        let ninety = RefreshSettings(nearLimitThreshold: 90)
        #expect(RefreshPolicy.nextDue(Self.input([window(.weeklyAll, 89)], settings: ninety)).reason == .weeklyCadence)
    }

    @Test func nearLimitNeverOverridesManual() {
        let settings = RefreshSettings(session: .manual, weekly: .manual)
        let due = RefreshPolicy.nextDue(Self.input([window(.session, 99)], settings: settings))
        #expect(due.at == nil)
    }

    @Test func idleRaisesToWeeklyCadence() {
        let due = RefreshPolicy.nextDue(Self.input(activity: Self.last.plus(minutes: -121)))
        #expect(Self.minutes(due) == 60)
        #expect(due.reason == .idle)
    }

    @Test func idleIgnoredNearLimitWhenUnknownOrFollowOff() {
        let near = [window(.session, 95), window(.weeklyAll, 10)]
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input(near, activity: Self.last.plus(minutes: -500)))) == 15)
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input(activity: nil))) == 15)
        let off = RefreshSettings(followActivity: false)
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input(settings: off, activity: Self.last.plus(minutes: -500)))) == 15)
    }

    @Test func idleWithWeeklyManualKeepsCurrentInterval() {
        let settings = RefreshSettings(session: .every(minutes: 30), weekly: .manual)
        let due = RefreshPolicy.nextDue(Self.input(settings: settings, activity: Self.last.plus(minutes: -500)))
        #expect(Self.minutes(due) == 30)
    }

    @Test func batteryDoubles() {
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input(battery: true))) == 30)
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input(Self.weeklyOnly, battery: true))) == 120)
        let off = RefreshSettings(stretchOnBattery: false)
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input(settings: off, battery: true))) == 15)
    }

    @Test func clampToFloorEvenForAnUnofferedValue() {
        let tampered = RefreshSettings(session: .every(minutes: 5), weekly: .every(minutes: 5))
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input(settings: tampered))) == 15)
    }

    @Test(arguments: [(0.0, 15.0), (0.5, 15.75), (1.0, 16.5), (7.0, 16.5), (-3.0, 15.0)])
    func jitterIsPlusZeroToTenPercentNeverBelowFloor(jitter: Double, expected: Double) {
        let value = Self.minutes(RefreshPolicy.nextDue(Self.input(jitter: jitter)))!
        #expect(abs(value - expected) < 0.0001)
    }

    @Test(arguments: [(1, 15.0), (2, 30.0), (3, 60.0), (9, 60.0)])
    func backoffStepsCappedAtCadence(failures: Int, expected: Double) {
        let weekly = RefreshPolicy.nextDue(Self.input(Self.weeklyOnly, failures: failures))
        #expect(Self.minutes(weekly) == expected)
        #expect(weekly.reason == .backoff)
        let session = RefreshPolicy.nextDue(Self.input(failures: failures))
        #expect(Self.minutes(session) == 15)  // capped at the 15-min cadence
    }

    @Test func resetBoundaryRequestsOneFetchAfterGrace() {
        let windows = [window(.session, 70, resets: Self.last.plus(minutes: 5)), window(.weeklyAll, 40, resets: Self.last.plus(minutes: 3000))]
        let due = RefreshPolicy.nextDue(Self.input(windows))
        #expect(Self.minutes(due) == 6)
        #expect(due.reason == .resetBoundary)
        // ...but it still goes through the gate: last request was "now", so the floor wins.
        let budget = RequestBudget(log: [RequestRecord(at: Self.last, trigger: .scheduled)])
        #expect(RefreshPolicy.nextUpdate(due: due, budget: budget, now: Self.last) == Self.last.plus(minutes: 15))
    }

    @Test func resetAlreadyCoveredIsIgnored() {
        let windows = [window(.session, 5, resets: Self.last.plus(minutes: -10))]
        let due = RefreshPolicy.nextDue(Self.input(windows, success: Self.last))
        #expect(due.reason == .sessionCadence)
    }

    @Test func noSnapshotFetchesNow() {
        let due = RefreshPolicy.nextDue(PolicyInput(now: refNow, hasSnapshot: false))
        #expect(due.at == refNow)
        #expect(due.reason == .initial)
    }

    @Test func noLimitsReportedKeepsCheckingWeekly() {
        #expect(Self.minutes(RefreshPolicy.nextDue(Self.input([]))) == 60)
    }

    @Test func freshLiveFeedSkipsSessionCadence() {
        let due = RefreshPolicy.nextDue(Self.input(feed: true))
        #expect(Self.minutes(due) == 60)
        #expect(due.reason == .weeklyCadence)
    }

    @Test func popoverOpenOnlyWhenOlderThanHalfCadence() {
        var input = Self.input(success: Self.last.plus(minutes: -8))
        #expect(RefreshPolicy.shouldFetchOnPopoverOpen(input))
        input.lastSuccessAt = Self.last.plus(minutes: -7)
        #expect(!RefreshPolicy.shouldFetchOnPopoverOpen(input))
        input.settings.refreshOnPopoverOpen = false
        input.lastSuccessAt = Self.last.plus(minutes: -500)
        #expect(!RefreshPolicy.shouldFetchOnPopoverOpen(input))
    }

    @Test func retryAtPushesNextUpdate() {
        let due = RefreshPolicy.nextDue(Self.input())
        let budget = RequestBudget(log: [RequestRecord(at: Self.last, trigger: .scheduled)], retryAt: Self.last.plus(minutes: 40))
        #expect(RefreshPolicy.nextUpdate(due: due, budget: budget, now: Self.last) == Self.last.plus(minutes: 40))
    }

    @Test func settingsValidationSnapsUp() {
        let tampered = RefreshSettings(session: .every(minutes: 5), weekly: .every(minutes: 90), nearLimitThreshold: 20)
        let valid = tampered.validated()
        #expect(valid.session == .every(minutes: 15))
        #expect(valid.weekly == .every(minutes: 180))
        #expect(valid.nearLimitThreshold == 50)
        #expect(RefreshSettings(session: .every(minutes: 9999)).validated().session == .every(minutes: 60))
    }
}

@Suite("Retry-After")
struct RetryAfterTests {
    @Test(arguments: [
        ("120", 2.0), ("0", 15.0), ("", 15.0), ("-5", 15.0), ("soon", 15.0), ("3600", 60.0), ("86400", 360.0),
    ])
    func seconds(header: String, minutes: Double) {
        #expect(RetryAfter.retryAt(header: header, now: refNow) == refNow.plus(minutes: minutes))
    }

    @Test func missingMeansFloor() {
        #expect(RetryAfter.retryAt(header: nil, now: refNow) == refNow.plus(minutes: 15))
    }

    @Test func httpDateFutureAndPast() {
        // refNow = Thu, 19 Nov 2026 21:46:00 GMT
        #expect(RetryAfter.retryAt(header: "Thu, 19 Nov 2026 22:16:00 GMT", now: refNow) == refNow.plus(minutes: 30))
        #expect(RetryAfter.retryAt(header: "Thu, 19 Nov 2026 21:00:00 GMT", now: refNow) == refNow.plus(minutes: 15))
    }

    @Test func penaltyBoxAtThirtyMinutes() {
        #expect(RetryAfter.isPenaltyBox(retryAt: refNow.plus(minutes: 60), now: refNow))
        #expect(RetryAfter.isPenaltyBox(retryAt: refNow.plus(minutes: 30), now: refNow))
        #expect(!RetryAfter.isPenaltyBox(retryAt: refNow.plus(minutes: 15), now: refNow))
    }
}
