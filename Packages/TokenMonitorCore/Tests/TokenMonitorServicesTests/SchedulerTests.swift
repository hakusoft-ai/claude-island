import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@MainActor
@Suite("RefreshScheduler")
struct RefreshSchedulerTests {
    static func scheduler(_ rig: Rig, store: UsageStore, settings: RefreshSettings = RefreshSettings(), limit: Int = 4,
                          signals: SchedulerSignals = SchedulerSignals()) -> (RefreshScheduler, FakeSleeper) {
        let sleeper = FakeSleeper(clock: rig.clock, limit: limit)
        let clock = rig.clock
        let scheduler = RefreshScheduler(store: store, settings: settings, sleeper: sleeper, now: { clock.now() }, signals: { signals })
        scheduler.jitter = { 0 }
        return (scheduler, sleeper)
    }

    @Test func firstPlanIsImmediateThenCadence() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        let (scheduler, _) = Self.scheduler(rig, store: store)
        #expect(scheduler.plan().deadline == t0)
        await store.refresh(.scheduled)
        let next = scheduler.plan()
        #expect(next.deadline == t0.addingTimeInterval(15 * 60))
        #expect(scheduler.reason == .sessionCadence)
        #expect(next.trigger == .scheduled)
    }

    @Test func loopFetchesOnCadenceAndEveryFetchIsAllowed() async {
        let rig = Rig(script: [ScriptedSource.body("ultra_weekly_only")])
        let store = rig.store()
        let (scheduler, sleeper) = Self.scheduler(rig, store: store, limit: 4)
        await scheduler.run()
        #expect(rig.source.callCount == 4)
        let gaps = zip(sleeper.recorded.dropFirst(), sleeper.recorded).map { $0.timeIntervalSince($1) }
        #expect(gaps.prefix(2).allSatisfy { $0 == 3600 })  // weekly-only: 60 min
        #expect(store.device.budget.log.allSatisfy { $0.status == 200 })
    }

    @Test func nearLimitTriggerAndManualOnly() async {
        let rig = Rig(script: [ScriptedSource.body("max_near_limit")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let (scheduler, _) = Self.scheduler(rig, store: store, settings: RefreshSettings(session: .every(minutes: 60)))
        #expect(scheduler.plan().trigger == .nearLimit)
        let (manual, _) = Self.scheduler(rig, store: store, settings: RefreshSettings(session: .manual, weekly: .manual))
        #expect(manual.plan().deadline == nil)
    }

    @Test func offlineBlocksPlanningUntilNetworkReturns() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let (scheduler, _) = Self.scheduler(rig, store: store)
        await scheduler.handle(.networkDown)
        #expect(scheduler.plan().deadline == nil)
        rig.clock.advance(minutes: 20)
        await scheduler.handle(.networkUp)
        #expect(rig.source.callCount == 2)
        scheduler.stop()
    }

    @Test func pausedPhasePollsCredentialEveryThreeMinutes() async {
        let rig = Rig(cli: FakeCLI(hasKeepAlive: false), script: [ScriptedSource.body("unauthorized_401", status: 401)])
        let store = rig.store()
        await store.refresh(.scheduled)
        let (scheduler, _) = Self.scheduler(rig, store: store)
        #expect(scheduler.plan().deadline == t0.addingTimeInterval(180))
    }

    @Test func wakeInsideRetryAtMakesNoRequest() async {
        let rig = Rig(script: [ScriptedSource.body("throttled_429_retry0", status: 429, retryAfter: "3600")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let (scheduler, _) = Self.scheduler(rig, store: store)
        rig.clock.advance(minutes: 40)
        await scheduler.handle(.wake)
        #expect(rig.source.callCount == 1)
        #expect(scheduler.plan().deadline == t0.addingTimeInterval(3600))
        scheduler.stop()
    }

    @Test func popoverOpenOnlyWhenOlderThanHalfCadence() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let (scheduler, _) = Self.scheduler(rig, store: store)
        rig.clock.advance(minutes: 5)
        await scheduler.handle(.popoverOpened)
        #expect(rig.source.callCount == 1)
        rig.clock.advance(minutes: 11)
        await scheduler.handle(.popoverOpened)
        #expect(rig.source.callCount == 2)
        scheduler.stop()
    }

    @Test func freshLiveFeedSkipsSessionCadence() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let (scheduler, _) = Self.scheduler(rig, store: store, signals: SchedulerSignals(liveFeedFresh: true))
        #expect(scheduler.plan().deadline == t0.addingTimeInterval(3600))
    }
}
