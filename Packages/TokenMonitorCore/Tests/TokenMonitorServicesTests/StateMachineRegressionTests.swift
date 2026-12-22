import Darwin
import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

private let account1 = "11111111-2222-4333-8444-555555555555"

private func thresholdEvents(_ events: [StoreEvent]) -> [StoreEvent] {
    events.filter { if case .alert(.threshold) = $0 { true } else { false } }
}

/// Advances the clock to each deadline, records it, and lets the test react after each sleep.
final class SteppingSleeper: Sleeper, @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Date] = []
    let clock: MutableClock
    let limit: Int
    let onSleep: @Sendable (Int) -> Void
    init(clock: MutableClock, limit: Int, onSleep: @escaping @Sendable (Int) -> Void = { _ in }) {
        self.clock = clock
        self.limit = limit
        self.onSleep = onSleep
    }
    var deadlines: [Date] { lock.withLock { list } }
    func sleep(until deadline: Date) async throws {
        let count = lock.withLock { () -> Int in list.append(deadline); return list.count }
        guard count <= limit else { throw CancellationError() }
        clock.set(deadline)
        onSleep(count)
    }
}

private struct FailingLoginCLI: ClaudeCLIControlling {
    let result: ProcessResult
    var keepAliveUsesBackend: Bool { false }
    func authStatus() async throws -> AuthStatus { AuthStatus(loggedIn: false, authMethod: nil, subscriptionType: nil, planTier: nil) }
    func authLogin() async throws -> ProcessResult { result }
    func authLogout() async throws -> ProcessResult { ProcessResult(status: 0) }
    func keepAlive() async throws -> Bool { false }
}

private func processThreadCount() -> Int {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS else { return -1 }
    if let list {
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    }
    return Int(count)
}

@MainActor
@Suite("Store state machine regressions", .serialized)
struct StoreStateMachineRegressionTests {
    // D-05
    @Test func disconnectDuringAFetchIsNotUndoneWhenItLands() async throws {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")], delay: .milliseconds(100))
        let store = rig.store()
        let running = Task { await store.refresh(.scheduled) }
        try await Task.sleep(for: .milliseconds(20))
        store.disconnect()
        await running.value
        #expect(store.phase == .disconnected)
        #expect(store.snapshot == nil)
        #expect(store.device.budget.log.count == 1)   // the request still counts against the budget
    }

    // D-05
    @Test func beginSignInDuringAFetchDropsItsOutcome() async throws {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")], delay: .milliseconds(100))
        let store = rig.store()
        let running = Task { await store.refresh(.scheduled) }
        try await Task.sleep(for: .milliseconds(20))
        store.beginSignIn()
        await running.value
        #expect(store.phase == .signingIn)
        #expect(store.snapshot == nil)
    }

    // D-58
    @Test func reconnectAfterDisconnectDoesNotRefireAlertsAlreadySent() async {
        let state = InMemoryStateStore()
        let rig = Rig(script: [ScriptedSource.body("max_near_limit")])
        let first = rig.store(state: state)
        var firstEvents: [StoreEvent] = []
        first.onEvent = { firstEvents.append($0) }
        await first.refresh(.scheduled)
        #expect(!thresholdEvents(firstEvents).isEmpty)
        let snap = first.snapshot!
        let other = UsageSnapshot(accountId: "other-account", accountEmail: "b@example.com", windows: snap.windows, spend: nil,
                                  plan: nil, source: snap.source, fetchedAt: snap.fetchedAt, schemaWarnings: [])
        state.saveAccount(AccountState(snapshot: other, alerts: AlertLedger()), accountId: "other-account")
        rig.clock.advance(minutes: 20)
        let store = rig.store(state: state)   // holds the other account's snapshot and ledger
        var events: [StoreEvent] = []
        store.onEvent = { events.append($0) }
        store.disconnect()
        await store.reconnect()
        #expect(store.snapshot?.accountId == account1)
        #expect(thresholdEvents(events).isEmpty)
    }

    // D-11
    @Test func liveReadingCrossingAThresholdFiresTheAlert() async throws {
        let rig = Rig(script: [ScriptedSource.body("pro_session_weekly")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let session = try #require(store.snapshot?.windows.first { $0.kind == .session })
        #expect(session.usedPercent < 90)
        store.alertSettings = AlertSettings(thresholds: [session.id: [90]], defaults: [], resetNotification: false)
        var events: [StoreEvent] = []
        store.onEvent = { events.append($0) }
        rig.clock.advance(minutes: 5)
        let reset = Int(try #require(session.resetsAt).timeIntervalSince1970)
        let live = LiveLimits.parse(Data(#"{"five_hour":{"used_percentage":96,"resets_at":\#(reset)}}"#.utf8), receivedAt: rig.clock.now())
        store.updateLive(live)
        #expect(thresholdEvents(events) == [.alert(.threshold(windowId: session.id, label: session.label, threshold: 90, usedPercent: 96))])
        store.updateLive(live)   // same reading again: nothing new
        #expect(thresholdEvents(events).count == 1)
    }

    // D-11
    @Test func liveReadingNearTheLimitMakesTheSchedulerUseTheShortCadence() async throws {
        let rig = Rig(script: [ScriptedSource.body("pro_session_weekly")])
        let store = rig.store()
        await store.refresh(.scheduled)
        let session = try #require(store.snapshot?.windows.first { $0.kind == .session })
        let clock = rig.clock
        let scheduler = RefreshScheduler(store: store, settings: RefreshSettings(), sleeper: SteppingSleeper(clock: clock, limit: 0), now: { clock.now() })
        scheduler.jitter = { 0 }
        #expect(scheduler.plan().trigger == .scheduled)
        rig.clock.advance(minutes: 1)
        let reset = Int(try #require(session.resetsAt).timeIntervalSince1970)
        store.updateLive(LiveLimits.parse(Data(#"{"five_hour":{"used_percentage":96,"resets_at":\#(reset)}}"#.utf8), receivedAt: rig.clock.now()))
        #expect(scheduler.plan().trigger == .nearLimit)
    }

    // D-28
    @Test func skippedFirstFetchWithNoSnapshotCarriesTheNextUpdateDate() async {
        let rig = Rig(script: [.failure(.timeout)])
        let state = InMemoryStateStore()
        let first = rig.store(state: state)
        await first.refresh(.scheduled)
        rig.clock.advance(minutes: 2)
        let relaunched = rig.store(state: state)
        #expect(relaunched.phase == .loading)
        _ = await relaunched.refresh(.scheduled)
        #expect(relaunched.snapshot == nil)
        #expect(relaunched.phase == .throttled(until: t0.addingTimeInterval(15 * 60)))
    }

    // D-57
    @Test func goingOfflineWithASnapshotShowsStaleOfflineAndComingBackClearsIt() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        store.networkReachable = false
        #expect(store.phase == .stale(.offline))
        #expect(store.phase.dimsValues)
        store.networkReachable = true
        #expect(store.phase == .ok)
    }

    // D-57
    @Test func goingOfflineWithoutASnapshotStaysLoading() {
        let store = Rig(script: [ScriptedSource.body("max_with_fable")]).store()
        store.networkReachable = false
        #expect(store.phase == .loading)
    }

    // D-59
    @Test func cancellingSignInRestoresThePhaseAndLastFigures() async {
        let state = InMemoryStateStore()
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        await rig.store(state: state).refresh(.scheduled)
        let store = rig.store(state: state, initialPhase: .dataPaused)
        #expect(store.snapshot != nil)
        store.beginSignIn()
        #expect(store.phase == .signingIn)
        store.endSignIn(success: false)
        #expect(store.phase == .dataPaused)
        #expect(store.snapshot != nil)
    }

    // D-59
    @Test func cancellingSignInFromSignedOutStaysSignedOut() {
        let store = Rig(script: [ScriptedSource.body("max_with_fable")]).store(initialPhase: .signedOut)
        store.beginSignIn()
        store.endSignIn(success: false)
        #expect(store.phase == .signedOut)
    }
}

@MainActor
@Suite("Scheduler regressions")
struct SchedulerRegressionTests {
    // D-10
    @Test func idleSleepIsReplannedSoResumedActivityShortensIt() async throws {
        let rig = Rig(script: [ScriptedSource.body("pro_session_weekly")])
        let session = UsageWindow(kind: .session, group: "session", label: "Session", usedPercent: 40,
                                  resetsAt: t0.addingTimeInterval(4 * 3600), nominalDuration: UsageWindow.sessionDuration)
        let weekly = UsageWindow(kind: .weeklyAll, group: "weekly", label: "Weekly", usedPercent: 50,
                                 resetsAt: t0.addingTimeInterval(5 * 86_400), nominalDuration: UsageWindow.weekDuration)
        let state = InMemoryStateStore(device: DeviceState(budget: RequestBudget(log: [RequestRecord(at: t0, trigger: .scheduled, status: 200)])))
        state.saveAccount(AccountState(snapshot: UsageSnapshot(accountId: account1, accountEmail: "a@example.com", windows: [session, weekly],
                                                               spend: nil, plan: nil, source: .oauthUsage, fetchedAt: t0, schemaWarnings: [])),
                          accountId: account1)
        let store = rig.store(state: state)
        let clock = rig.clock
        nonisolated(unsafe) var lastActivity: Date? = t0.addingTimeInterval(-3 * 3600)
        let sleeper = SteppingSleeper(clock: clock, limit: 3) { count in
            if count == 1 { lastActivity = clock.now() }   // the user is back in Claude Code
        }
        let settings = RefreshSettings(session: .every(minutes: 15), weekly: .every(minutes: 180))
        let scheduler = RefreshScheduler(store: store, settings: settings, sleeper: sleeper, now: { clock.now() }) {
            SchedulerSignals(lastActivityAt: lastActivity)
        }
        scheduler.jitter = { 0 }
        await scheduler.run()
        #expect(sleeper.deadlines.first == t0.addingTimeInterval(15 * 60))   // idle plan capped at the session cadence
        #expect(rig.source.callCount >= 1)                                   // and the replan fetched at the short cadence
    }
}

@MainActor
@Suite("SignInFlow regressions")
struct SignInFlowRegressionTests {
    private func provider(_ keychain: FakeKeychain, _ clock: MutableClock) -> CredentialProvider {
        CredentialProvider(keychain: keychain, files: FakeFiles(files: ["/home/u/.claude.json": identityJSON]),
                           env: [:], home: "/home/u", now: { clock.now() })
    }

    // D-09
    @Test func resetReturnsAFinishedFlowToIdle() async {
        let clock = MutableClock()
        let keychain = FakeKeychain()
        let flow = SignInFlowTests.flow(keychain: keychain, cli: FakeCLI(loggedIn: true), clock: clock) { poll in
            if poll == 1 { keychain.set("Claude Code-credentials", credentialJSON("new")) }
        }
        flow.start()
        await flow.finished()
        guard case .succeeded = flow.state else { Issue.record("no success"); return }
        flow.reset()
        #expect(flow.state == .idle)
    }

    // D-60
    @Test func loginExitingWithAnErrorEndsWithTheCLIMessage() async {
        let clock = MutableClock()
        let cli = FailingLoginCLI(result: ProcessResult(status: 1, stderr: Data("error: unknown command 'auth'\n".utf8)))
        let flow = SignInFlow(cli: cli, credentials: provider(FakeKeychain(), clock),
                              sleeper: PollingSleeper(clock: clock, onPoll: { _ in }), now: { clock.now() })
        flow.start()
        await flow.finished()
        #expect(flow.state == .failed(message: "error: unknown command 'auth'"))
    }
}

@Suite("ProcessRunner regressions")
struct ProcessRunnerRegressionTests {
    // D-61
    @Test func aFailedLaunchDoesNotLeakDrainThreads() async throws {
        let runner = SystemProcessRunner()
        let before = processThreadCount()
        for _ in 0..<30 {
            await #expect(throws: (any Error).self) {
                _ = try await runner.run("/nonexistent/claude-\(UUID().uuidString)", [], environment: nil, stdin: nil, timeout: 5)
            }
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(processThreadCount() - before < 20)   // 30 leaks would add 60
    }
}
