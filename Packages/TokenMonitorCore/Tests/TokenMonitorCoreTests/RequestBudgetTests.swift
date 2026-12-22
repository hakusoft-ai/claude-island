import Foundation
import Testing
@testable import TokenMonitorCore

/// final-plan §3.7 rules a–g, every trigger x every rule, plus the scenarios §6 names.
@Suite("RequestBudget: trigger x rule table")
struct RequestBudgetTests {
    static let now = refNow

    static func budget(_ minutesAgo: [Double], retryIn: Double? = nil, trigger: RefreshTrigger = .scheduled) -> RequestBudget {
        RequestBudget(
            log: minutesAgo.map { RequestRecord(at: now.plus(minutes: -$0), trigger: trigger, status: 200) },
            retryAt: retryIn.map { now.plus(minutes: $0) }
        )
    }

    // a: persisted retryAt in the future denies every trigger, manual and authRetry included.
    @Test(arguments: RefreshTrigger.allCases)
    func ruleA_retryAtDeniesAll(trigger: RefreshTrigger) {
        let decision = Self.budget([20], retryIn: 10).decide(trigger, now: Self.now, block: nil)
        #expect(decision == .deny(.retryAt, until: Self.now.plus(minutes: 10)))
    }

    // a beats b
    @Test(arguments: RefreshTrigger.allCases)
    func ruleA_beatsBlocked(trigger: RefreshTrigger) {
        let decision = Self.budget([20], retryIn: 10).decide(trigger, now: Self.now, block: .offline)
        #expect(decision == .deny(.retryAt, until: Self.now.plus(minutes: 10)))
    }

    // b: each blocked state denies each trigger.
    @Test(arguments: RefreshTrigger.allCases, GateBlock.allCases)
    func ruleB_blockedStatesDeny(trigger: RefreshTrigger, block: GateBlock) {
        let decision = Self.budget([20]).decide(trigger, now: Self.now, block: block)
        #expect(decision == .deny(.blocked, until: nil))
    }

    // c: inside the floor. Manual uses the 60 s cooldown instead (g); authRetry and keepAlive
    // (both only ever sent inside one 401 ladder) are exempt but still capped by d.
    @Test(arguments: RefreshTrigger.allCases)
    func ruleC_floor(trigger: RefreshTrigger) {
        let decision = Self.budget([5]).decide(trigger, now: Self.now, block: nil)
        switch trigger {
        case .manual, .authRetry, .keepAlive:
            #expect(decision == .allow)
        default:
            #expect(decision == .deny(.floor, until: Self.now.plus(minutes: 10)))
        }
    }

    // g: manual inside 60 s of any request.
    @Test(arguments: RefreshTrigger.allCases)
    func ruleG_manualCooldown(trigger: RefreshTrigger) {
        let decision = Self.budget([0.5]).decide(trigger, now: Self.now, block: nil)
        switch trigger {
        case .manual: #expect(decision == .deny(.manualCooldown, until: Self.now.plus(minutes: 0.5)))
        case .authRetry, .keepAlive: #expect(decision == .allow)
        default: #expect(decision == .deny(.floor, until: Self.now.plus(minutes: 14.5)))
        }
    }

    // d: 4 requests in the last hour (spaced so c passes) deny every trigger until the oldest leaves.
    @Test(arguments: RefreshTrigger.allCases)
    func ruleD_hourlyCap(trigger: RefreshTrigger) {
        let decision = Self.budget([59, 45, 30, 16]).decide(trigger, now: Self.now, block: nil)
        #expect(decision == .deny(.hourlyCap, until: Self.now.plus(minutes: 1)))
    }

    // c before d when both apply (first match wins); manual reports g before d.
    @Test(arguments: RefreshTrigger.allCases)
    func spacingBeforeCap(trigger: RefreshTrigger) {
        let decision = Self.budget([50, 40, 30, 0.5]).decide(trigger, now: Self.now, block: nil)
        switch trigger {
        case .manual: #expect(decision == .deny(.manualCooldown, until: Self.now.plus(minutes: 0.5)))
        case .authRetry, .keepAlive: #expect(decision == .deny(.hourlyCap, until: Self.now.plus(minutes: 10)))
        default: #expect(decision == .deny(.floor, until: Self.now.plus(minutes: 14.5)))
        }
    }

    // e: allow.
    @Test(arguments: RefreshTrigger.allCases)
    func ruleE_allow(trigger: RefreshTrigger) {
        #expect(Self.budget([16]).decide(trigger, now: Self.now, block: nil) == .allow)
        #expect(RequestBudget().decide(trigger, now: Self.now, block: nil) == .allow)
    }

    @Test func requestExactlySixtyMinutesOldHasLeftTheWindow() {
        let budget = Self.budget([60, 45, 30, 15])
        #expect(budget.requestsInWindow(now: Self.now) == 3)
        #expect(budget.decide(.scheduled, now: Self.now, block: nil) == .allow)
    }

    @Test func manualCountsTowardLaterFloorAndCap() {
        let afterManual = Self.budget([20]).recording(RequestRecord(at: Self.now, trigger: .manual))
        #expect(afterManual.decide(.scheduled, now: Self.now.plus(minutes: 5), block: nil)
            == .deny(.floor, until: Self.now.plus(minutes: 15)))
        let burst = (0..<4).reduce(RequestBudget()) { budget, index in
            budget.recording(RequestRecord(at: Self.now.plus(minutes: Double(index) * 2), trigger: .manual))
        }
        #expect(burst.decide(.manual, now: Self.now.plus(minutes: 7), block: nil)
            == .deny(.hourlyCap, until: Self.now.plus(minutes: 60)))
    }

    @Test func keepAliveIsCounted() {
        let budget = RequestBudget().recording(RequestRecord(at: Self.now, trigger: .keepAlive))
        #expect(budget.decide(.scheduled, now: Self.now.plus(minutes: 1), block: nil)
            == .deny(.floor, until: Self.now.plus(minutes: 15)))
    }

    @Test func relaunchWithPersistedRetryAt() throws {
        let throttled = Self.budget([1]).throttled(retryAfterHeader: "3600", now: Self.now)
        let restored = try JSONDecoder().decode(RequestBudget.self, from: JSONEncoder().encode(throttled))
        #expect(restored == throttled)
        #expect(restored.decide(.scheduled, now: Self.now.plus(minutes: 30), block: nil)
            == .deny(.retryAt, until: Self.now.plus(minutes: 60)))
        #expect(restored.isPenaltyBox)
    }

    @Test func wakeAfterSleepInsideRetryAt() {
        let throttled = RequestBudget().recording(RequestRecord(at: Self.now, trigger: .scheduled))
            .throttled(retryAfterHeader: "3600", now: Self.now)
        // Mac slept 40 min; on wake the trigger is still inside retryAt.
        #expect(throttled.decide(.wake, now: Self.now.plus(minutes: 40), block: nil)
            == .deny(.retryAt, until: Self.now.plus(minutes: 60)))
        #expect(throttled.decide(.wake, now: Self.now.plus(minutes: 61), block: nil) == .allow)
    }

    @Test func retryAfterZeroMeansTheFloor() {
        let throttled = RequestBudget().recording(RequestRecord(at: Self.now, trigger: .scheduled))
            .throttled(retryAfterHeader: "0", now: Self.now)
        #expect(throttled.retryAt == Self.now.plus(minutes: 15))
        #expect(!throttled.isPenaltyBox)
    }

    @Test func earliestAllowedMatchesDecide() {
        let budget = Self.budget([59, 45, 30, 16])
        let earliest = budget.earliestAllowed(.scheduled, now: Self.now)
        #expect(earliest == Self.now.plus(minutes: 1))
        #expect(budget.decide(.scheduled, now: earliest, block: nil) == .allow)
        #expect(budget.decide(.scheduled, now: earliest.addingTimeInterval(-1), block: nil) != .allow)
    }

    @Test func logKeepsThirtyDaysAndCompletesLastRecord() {
        let old = RequestBudget(log: [RequestRecord(at: Self.now.plus(minutes: -31 * 1440), trigger: .scheduled)])
        let next = old.recording(RequestRecord(at: Self.now, trigger: .manual))
            .completingLast(status: 429, retryAfter: "0", outcome: "throttled")
        #expect(next.log.count == 1)
        #expect(next.log[0].status == 429)
        #expect(next.log[0].retryAfter == "0")
    }

    @Test func prunedDropsExpiredRetryAt() {
        let budget = RequestBudget(retryAt: Self.now.plus(minutes: -1)).pruned(now: Self.now)
        #expect(budget.retryAt == nil)
    }
}

/// Invariant (§3.7): the minimum offered option equals the floor, floor x cap <= 60 min, and every
/// offered option is achievable. Achievability is proven by driving the real policy + gate for
/// six simulated hours per option, not by restating the arithmetic.
@Suite("Cadence achievability invariant")
struct CadenceInvariantTests {
    static let timedOptions: [Cadence] = (RefreshSettings.sessionOptions + RefreshSettings.weeklyOptions)
        .filter { $0.interval != nil }

    @Test func minimumOptionIsTheFloorAndCapFits() {
        let minimum = Self.timedOptions.compactMap(\.interval).min()
        #expect(minimum == RefreshLimits.floor)
        #expect(RefreshLimits.floor * Double(RefreshLimits.hourlyCap) <= RefreshLimits.capWindow)
        #expect(RefreshSettings.sessionOptions.contains(.manual))
        #expect(RefreshSettings.weeklyOptions.contains(.manual))
    }

    @Test(arguments: timedOptions, [0.0, 1.0])
    func everyOptionIsHonouredByTheGate(option: Cadence, jitter: Double) {
        let settings = RefreshSettings(session: option, weekly: option, nearLimitEnabled: false, followActivity: false)
        let windows = [window(.session, 10), window(.weeklyAll, 10)]
        var budget = RequestBudget()
        var now = refNow
        let end = refNow.plus(minutes: 6 * 60)
        var fetches = 0
        while now < end {
            let input = PolicyInput(
                now: now, settings: settings, windows: windows, lastRequestAt: budget.lastRequestAt,
                lastSuccessAt: budget.lastRequestAt, jitter: jitter
            )
            let due = RefreshPolicy.nextDue(input)
            let fireAt = budget.lastRequestAt == nil ? now : (due.at ?? end)
            #expect(RefreshPolicy.nextUpdate(due: due, budget: budget, now: now) == due.at || budget.lastRequestAt == nil)
            #expect(budget.decide(.scheduled, now: fireAt, block: nil) == .allow, "\(option.title) denied at fetch \(fetches)")
            budget = budget.recording(RequestRecord(at: fireAt, trigger: .scheduled, status: 200))
            now = fireAt
            fetches += 1
        }
        let expected = Int((6 * 3600) / (option.interval! * (1 + RefreshLimits.maxJitter * jitter)))
        #expect(fetches >= expected, "\(option.title): \(fetches) fetches, expected at least \(expected)")
    }

    @Test(arguments: [0.0, 1.0])
    func nearLimitCadenceIsHonoured(jitter: Double) {
        let windows = [window(.session, 91), window(.weeklyAll, 40)]
        var budget = RequestBudget().recording(RequestRecord(at: refNow, trigger: .scheduled))
        for _ in 0..<24 {
            let input = PolicyInput(now: budget.lastRequestAt!, windows: windows, lastRequestAt: budget.lastRequestAt, jitter: jitter)
            let due = RefreshPolicy.nextDue(input)
            #expect(due.reason == .nearLimit)
            let at = try! #require(due.at)
            #expect(budget.decide(.nearLimit, now: at, block: nil) == .allow)
            budget = budget.recording(RequestRecord(at: at, trigger: .nearLimit))
        }
    }
}
