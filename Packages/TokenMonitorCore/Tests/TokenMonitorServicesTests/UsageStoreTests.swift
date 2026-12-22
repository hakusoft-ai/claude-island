import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

@MainActor
@Suite("UsageStore")
struct UsageStoreTests {
    @Test func sourceRejectedStopsAutomaticFetching() async {
        let rig = Rig(script: [ScriptedSource.body("forbidden_403", status: 403)])
        let store = rig.store()
        await store.refresh(.scheduled)
        #expect(store.phase == .sourceRejected)
        rig.clock.advance(minutes: 120)
        for trigger in [RefreshTrigger.scheduled, .wake, .networkUp, .popoverOpen, .manual] {
            #expect(await store.refresh(trigger) == .skipped(.blocked, until: nil))
        }
        #expect(rig.source.callCount == 1)
        #expect(!store.isManualRefreshAllowed)
    }

    @Test func throttledPhaseThenRecovers() async {
        let rig = Rig(script: [ScriptedSource.body("throttled_429_retry0", status: 429, retryAfter: "1800"), ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        #expect(store.phase == .throttled(until: t0.addingTimeInterval(1800)))
        rig.clock.advance(minutes: 31)
        await store.refresh(.scheduled)
        #expect(store.phase == .ok)
    }

    @Test func relaunchWithPersistedRetryAtMakesNoRequest() async {
        let state = InMemoryStateStore(device: DeviceState(budget: RequestBudget(
            log: [RequestRecord(at: t0.addingTimeInterval(-60), trigger: .scheduled, status: 429)], retryAt: t0.addingTimeInterval(3600))))
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store(state: state)
        #expect(store.phase == .throttled(until: t0.addingTimeInterval(3600)))
        for trigger in RefreshTrigger.allCases { await store.refresh(trigger) }
        #expect(rig.source.callCount == 0)
    }

    @Test func alertFiresOnceThroughEvents() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        var alerts: [AlertEvent] = []
        store.onEvent = { if case .alert(let event) = $0 { alerts.append(event) } }
        store.alertSettings = AlertSettings(thresholds: ["model.fable": [50]], defaults: [])
        await store.refresh(.scheduled)
        rig.clock.advance(minutes: 16)
        await store.refresh(.scheduled)
        #expect(alerts == [.threshold(windowId: "model.fable", label: "Fable 5.2", threshold: 50, usedPercent: 52)])
    }

    @Test func dataPausedNotifiesOncePerPause() async {
        let rig = Rig(cli: FakeCLI(hasKeepAlive: false), script: [ScriptedSource.body("unauthorized_401", status: 401)])
        let store = rig.store()
        var events: [StoreEvent] = []
        store.onEvent = { events.append($0) }
        await store.refresh(.scheduled)
        rig.clock.advance(minutes: 16)
        await store.refresh(.scheduled)
        #expect(store.phase == .dataPaused)
        #expect(events == [.dataPaused])
    }

    @Test func pausedStoreResumesWhenClaudeCodeRotatesTheToken() async {
        let rig = Rig(cli: FakeCLI(hasKeepAlive: false), script: [ScriptedSource.body("unauthorized_401", status: 401), ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        #expect(store.phase == .dataPaused)
        rig.clock.advance(minutes: 3)
        await store.resumeIfCredentialChanged()   // same token: nothing requested
        #expect(rig.source.callCount == 1)
        rig.rotate(to: "tok-9")
        rig.clock.advance(minutes: 13)
        await store.resumeIfCredentialChanged()
        #expect(store.phase == .ok)
        #expect(rig.source.callCount == 2)
    }

    @Test func accountChangeShowsNoticeAndIsolatesAlerts() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let files = AccountFiles()
        let clock = rig.clock
        let provider = CredentialProvider(keychain: rig.keychain, files: files, env: [:], home: "/home/u", now: { clock.now() })
        let cycle = FetchCycle(credentials: provider, source: rig.source, cli: rig.cli, now: { clock.now() })
        let store = UsageStore(cycle: cycle, credentials: provider, state: InMemoryStateStore(), now: { clock.now() })
        await store.refresh(.scheduled)
        files.account = "22222222-2222-4222-8222-222222222222"
        await provider.invalidate()
        rig.clock.advance(minutes: 16)
        await store.refresh(.scheduled)
        #expect(store.notice == .accountChanged(email: "b@example.com"))
        #expect(store.snapshot?.accountId == "22222222-2222-4222-8222-222222222222")
    }

    @Test func singleFlightJoinsConcurrentRefreshes() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")], delay: .milliseconds(50))
        let store = rig.store()
        async let first = store.refresh(.manual)
        async let second = store.refresh(.popoverOpen)
        _ = await (first, second)
        #expect(rig.source.callCount == 1)
        #expect(store.device.budget.log.count == 1)
    }

    @Test func disconnectBlocksAndReconnectFetches() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        store.disconnect()
        #expect(store.snapshot == nil)
        rig.clock.advance(minutes: 20)
        #expect(await store.refresh(.scheduled) == .skipped(.blocked, until: nil))
        await store.reconnect()
        #expect(store.phase == .ok)
        #expect(rig.source.callCount == 2)
    }

    @Test func unrecognizedKeepsLastGoodSnapshot() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable"), ScriptedSource.body("unrecognized_schema")])
        let store = rig.store()
        await store.refresh(.scheduled)
        rig.clock.advance(minutes: 16)
        await store.refresh(.scheduled)
        #expect(store.phase == .unrecognizedSchema)
        #expect(store.snapshot?.windows.count == 4)
        #expect(store.phase.dimsValues)
    }

    @Test func offlinePathBlocksOnlyWhileUnreachable() async {
        let rig = Rig(script: [.failure(.offline), ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        await store.refresh(.scheduled)
        #expect(store.phase == .stale(.offline))
        #expect(store.gateBlock == nil)            // a failed fetch alone does not block
        store.networkReachable = false
        #expect(store.gateBlock == .offline)
        store.networkReachable = true
        rig.clock.advance(minutes: 16)
        await store.refresh(.networkUp)
        #expect(store.phase == .ok)
    }

    @Test func diagnosticsAreRedacted() async {
        let rig = Rig(script: [.success(RawUsage(status: 200, body: Data(#"{"limits":[],"email":"leak@example.com","token":"Bearer sk-ant-oat01-SECRET"}"#.utf8)))])
        let store = rig.store()
        await store.refresh(.scheduled)
        let report = Diagnostics.report(version: "0.1.0", phase: store.phase, snapshot: store.snapshot, lastBody: store.lastBody,
                                        log: store.device.budget.log, now: t0)
        #expect(!report.contains("leak@example.com"))
        #expect(!report.contains("SECRET"))
        #expect(!report.contains("tok-1"))
        #expect(!report.contains("11111111-2222"))
        #expect(report.contains("Requests (last 10):"))
    }
}

final class AccountFiles: FileReading, @unchecked Sendable {
    var account = "11111111-2222-4333-8444-555555555555"
    func read(_ path: String) -> Data? {
        let email = account.hasPrefix("1111") ? "a@example.com" : "b@example.com"
        return Data(#"{"oauthAccount":{"accountUuid":"\#(account)","emailAddress":"\#(email)"}}"#.utf8)
    }
}
