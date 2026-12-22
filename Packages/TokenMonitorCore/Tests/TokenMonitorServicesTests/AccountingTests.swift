import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Synthesis decisions (impl-C): retry accounting under the 4/h cap (A1), the local-credential
/// exit from paused / signed-out phases, and single-flight hand-over.
@MainActor
@Suite("Request accounting and local exits")
struct AccountingTests {
    /// A1: a 401 whose token did NOT rotate costs exactly one request. The ladder never re-sends
    /// the same token, so repeated failing cycles cannot exhaust the hourly cap.
    @Test func failingLadderWithUnchangedTokenCostsOneRequest() async {
        let cli = FakeCLI(loggedIn: true, hasKeepAlive: true)   // keep-alive runs but rotates nothing
        let rig = Rig(cli: cli, script: [ScriptedSource.body("unauthorized_401", status: 401)])
        let result = await rig.run()
        guard case .dataPaused = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(rig.source.callCount == 1)
        #expect(result.context.budget.log.map(\.trigger) == [.scheduled])
        #expect(cli.keepAliveRuns == 1)
    }

    /// A1 worst case: the token rotates on both re-reads. Three requests, all logged; authRetry is
    /// exempt from the floor (c) but counted by the cap (d), so the next scheduled one is denied.
    @Test func worstCaseLadderIsThreeLoggedRequestsAndCountsTowardTheCap() async {
        let holder = KeychainHolder()
        let cli = FakeCLI(onKeepAlive: { holder.rig?.rotate(to: "tok-3") })
        let rig = Rig(cli: cli, script: [
            ScriptedSource.body("unauthorized_401", status: 401),
            ScriptedSource.body("unauthorized_401", status: 401),
            ScriptedSource.body("max_with_fable"),
        ])
        holder.rig = rig
        _ = await rig.provider.current()
        rig.rotate(to: "tok-2")
        let prior = RequestBudget(log: [RequestRecord(at: t0.addingTimeInterval(-40 * 60), trigger: .scheduled, status: 200)])
        let result = await rig.run(budget: prior)
        guard case .success = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(rig.source.tokens == ["tok-1", "tok-2", "tok-3"])
        #expect(result.context.budget.requestsInWindow(now: t0) == 4)
        rig.clock.advance(minutes: 16)
        if case .deny(.hourlyCap, _) = result.context.budget.decide(.scheduled, now: rig.clock.now(), block: nil) {} else {
            Issue.record("expected the cap to deny")
        }
    }

    /// A cap-denied retry falls through to classification instead of spending a 5th request.
    @Test func authRetryDeniedByTheCapMakesNoRequest() async {
        let rig = Rig(cli: FakeCLI(hasKeepAlive: false), script: [ScriptedSource.body("unauthorized_401", status: 401)])
        _ = await rig.provider.current()
        rig.rotate(to: "tok-2")
        let full = RequestBudget(log: [55, 45, 35].map { RequestRecord(at: t0.addingTimeInterval(-$0 * 60), trigger: .scheduled) })
        let result = await rig.run(budget: full)
        #expect(rig.source.callCount == 1)
        guard case .dataPaused = result.outcome else { Issue.record("\(result.outcome)"); return }
    }

    /// Signed out (no credential, CLI logged out). Rule b blocks every request; a sign-in done in
    /// Terminal is picked up by the local poll, which then makes exactly one gated fetch.
    @Test func signedOutResumesWhenACredentialAppears() async {
        let rig = Rig(token: nil, cli: FakeCLI(loggedIn: false, hasKeepAlive: false),
                      script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        #expect(store.phase == .signedOut)
        #expect(store.waitsForLocalCredential)
        await store.resumeIfCredentialChanged()
        #expect(store.phase == .signedOut)
        #expect(rig.source.callCount == 0)
        rig.rotate(to: "tok-new")
        rig.clock.advance(minutes: 3)
        await store.resumeIfCredentialChanged()
        #expect(store.phase == .ok)
        #expect(rig.source.callCount == 1)
    }

    @Test func signedOutSchedulerPollsLocallyAndPublishesNoNextUpdate() async {
        let rig = Rig(token: nil, cli: FakeCLI(loggedIn: false, hasKeepAlive: false), script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let (scheduler, _) = RefreshSchedulerTests.scheduler(rig, store: store)
        #expect(scheduler.plan().deadline == t0.addingTimeInterval(RefreshScheduler.pausedPollInterval))
        #expect(scheduler.nextUpdate == nil)
    }

    /// Round 4 (B 3.1), discriminating: A starts, B joins A; inside A's continuation C starts
    /// synchronously and D (spawned just before) joins C. Exactly two requests; the log never
    /// holds two requests closer than the floor.
    @Test func joinersNeverClearANewerFlight() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")], delay: .milliseconds(30))
        let store = rig.store()
        let a = Task { @MainActor in
            _ = await store.refresh(.scheduled)
            rig.clock.advance(minutes: 16)
            let d = Task { @MainActor in await store.refresh(.popoverOpen) }
            _ = await store.refresh(.scheduled)                     // C: starts before D runs
            _ = await d.value
        }
        let b = Task { @MainActor in await store.refresh(.manual) }  // joins A
        _ = await (a.value, b.value)
        #expect(rig.source.callCount == 2)
        let times = store.device.budget.log.map(\.at)
        #expect(times.count == 2)
        #expect(zip(times.dropFirst(), times).allSatisfy { $0.timeIntervalSince($1) >= RefreshLimits.floor })
    }

    /// Keep-alive accounting (A concern 5): when the keep-alive command calls the backend, its
    /// record stays in the log even if the CLI throws.
    @Test func keepAliveRecordSurvivesACLIError() async {
        let cli = FakeCLI(usesBackend: true)
        cli.throwsOnKeepAlive = true
        let rig = Rig(cli: cli, script: [ScriptedSource.body("unauthorized_401", status: 401)])
        let result = await rig.run()
        #expect(result.context.budget.log.map(\.trigger) == [.scheduled, .keepAlive])
        #expect(result.context.lastKeepAliveAt == t0)
        #expect(cli.keepAliveRuns == 1)
        guard case .dataPaused = result.outcome else { Issue.record("\(result.outcome)"); return }
    }

    /// Round 4 (B 3.2): the scheduler re-plans by itself when the phase leaves a blocked state;
    /// closing the sign-in window without calling start() still leads to a fetch.
    @Test func schedulerResumesAfterSignInWithoutAManualStart() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store(initialPhase: .signingIn)
        let (scheduler, sleeper) = RefreshSchedulerTests.scheduler(rig, store: store, limit: 1)
        scheduler.start()
        for _ in 0..<5 { await Task.yield() }
        #expect(rig.source.callCount == 0)
        #expect(scheduler.plan().deadline == nil)
        store.endSignIn(success: true)
        for _ in 0..<200 where rig.source.callCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(rig.source.callCount == 1)
        #expect(sleeper.recorded.first == t0)
        #expect(store.phase == .ok)
        scheduler.stop()
    }

    /// A concern 3: the local poll is bounded — one Keychain read per 3-minute tick, no request,
    /// and it is serialized by the scheduler loop (each read has SecurityCLI's 10 s timeout).
    @Test func localPollIsOneKeychainReadPerTickAndNoRequest() async {
        let rig = Rig(token: nil, cli: FakeCLI(loggedIn: false, hasKeepAlive: false), script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let before = rig.keychain.readCount
        let (scheduler, sleeper) = RefreshSchedulerTests.scheduler(rig, store: store, limit: 4)
        await scheduler.run()
        #expect(rig.keychain.readCount - before == 4)
        #expect(rig.source.callCount == 0)
        let gaps = zip(sleeper.recorded.dropFirst(), sleeper.recorded).map { $0.timeIntervalSince($1) }
        #expect(gaps.allSatisfy { $0 == RefreshScheduler.pausedPollInterval })
    }

    /// After a joined flight completes, the next refresh starts a fresh request (inFlight cleared
    /// only for the task that owned it).
    @Test func refreshAfterAJoinedFlightStartsANewRequest() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")], delay: .milliseconds(20))
        let store = rig.store()
        async let first = store.refresh(.scheduled)
        async let second = store.refresh(.popoverOpen)
        _ = await (first, second)
        rig.clock.advance(minutes: 16)
        await store.refresh(.scheduled)
        #expect(rig.source.callCount == 2)
    }
}

