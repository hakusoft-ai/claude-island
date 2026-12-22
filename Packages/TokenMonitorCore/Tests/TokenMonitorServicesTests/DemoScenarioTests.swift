import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

/// Proves the `--fixture <id>` demo path reaches every final-plan §7.2 state through the real
/// FetchCycle and UsageStore (fakes only at the Keychain/CLI/network edges).
@MainActor
@Suite("Demo scenarios (§7.2 inventory)")
struct DemoScenarioTests {
    @Test func everyStateRowHasAScenario() {
        let covered = Set(DemoScenario.all.flatMap(\.rows))
        #expect(covered == Set(1...26), "missing rows: \(Set(1...26).subtracting(covered).sorted())")
        #expect(Set(DemoScenario.all.map(\.id)).count == DemoScenario.all.count)
    }

    @Test(arguments: DemoScenario.all.map(\.id))
    func scenarioReachesItsPhase(id: String) async throws {
        let scenario = try #require(DemoScenario.named(id))
        let (store, _) = await scenario.makeStore()
        #expect(PhaseTag(store.phase) == scenario.expected, "\(id): \(store.phase)")
    }

    @Test func creditScenariosCarryABalanceAndATrailThatForecastsOrNot() async throws {
        let spending = try #require(DemoScenario.named("on-credits"))
        let (store, clock) = await spending.makeStore()
        let credits = try #require(store.snapshot?.credits)
        #expect(credits.remainingMinor == 9125 && credits.grantedMinor == 10_000)
        let forecast = try #require(CreditForecast.make(samples: spending.demoCreditSamples, remainingMinor: credits.remainingMinor, readAt: clock.now(), now: clock.now()))
        #expect(abs(forecast.minorPerHour - 840) < 0.001)
        let idle = try #require(DemoScenario.named("credits-idle"))
        let (idleStore, idleClock) = await idle.makeStore()
        #expect(idleStore.snapshot?.credits?.remainingMinor == 9125)
        #expect(CreditForecast.make(samples: idle.demoCreditSamples, remainingMinor: 9125, readAt: idleClock.now(), now: idleClock.now()) == nil)
    }

    @Test func staleKeepsFiguresFrom47MinutesAgo() async throws {
        let (store, clock) = await DemoScenario.named("stale-offline")!.makeStore()
        let snapshot = try #require(store.snapshot)
        #expect(clock.now().timeIntervalSince(snapshot.fetchedAt) == 47 * 60)
        #expect(store.phase.dimsValues)
    }

    @Test func throttledNextUpdateIs341pm() async throws {
        let (store, _) = await DemoScenario.named("throttled")!.makeStore()
        #expect(store.phase == .throttled(until: Fixtures.referenceNow.addingTimeInterval(6900)))
        #expect(!store.isManualRefreshAllowed)
    }

    @Test func resetRefreshingWindowHasPassedItsReset() async throws {
        let (store, clock) = await DemoScenario.named("reset-refreshing")!.makeStore()
        let session = try #require(store.snapshot?.window(id: "session"))
        #expect(session.hasReset(now: clock.now()))
        #expect(BindingWindow.select(from: store.snapshot!.windows, choice: nil, now: clock.now())?.id != "session")
    }

    @Test func accountChangedShowsTheNewEmail() async {
        let (store, _) = await DemoScenario.named("account-changed")!.makeStore()
        #expect(store.notice == .accountChanged(email: "j.rivera@northwind.studio"))
    }

    @Test func noLimitsIsOkWithNothingToShow() async {
        let (store, _) = await DemoScenario.named("no-limits")!.makeStore()
        #expect(store.snapshot?.reportsNoLimits == true)
    }
}
