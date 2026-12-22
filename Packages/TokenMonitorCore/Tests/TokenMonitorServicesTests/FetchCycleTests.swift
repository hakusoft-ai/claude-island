import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// final-plan §6 "App" list: 200; 401 -> re-read -> 200; 401 -> keep-alive -> 200; expired + CLI
/// signed out -> needsSignIn; expired, no refresher -> dataPaused; 403 valid -> sourceRejected;
/// 429 -> throttled, no source switch; offline/5xx never expiry.
@Suite("FetchCycle")
struct FetchCycleTests {
    @Test func okBuildsSnapshotWithIdentityPlanAndLogsTheRequest() async throws {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let result = await rig.run()
        guard case .success(let snapshot) = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(snapshot.accountId == "11111111-2222-4333-8444-555555555555")
        #expect(snapshot.accountEmail == "a@example.com")
        #expect(snapshot.plan == PlanBadge(label: "Ultra", family: .ultra))
        #expect(snapshot.windows.count == 4)
        #expect(snapshot.fetchedAt == t0)
        #expect(result.context.budget.log.map(\.status) == [200])
        #expect(rig.source.tokens == ["tok-1"])
    }

    @Test func gateDenialMakesNoCredentialReadAndNoRequest() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let budget = RequestBudget(log: [RequestRecord(at: t0.addingTimeInterval(-60), trigger: .scheduled)])
        let result = await rig.run(budget: budget)
        #expect(result.outcome == .skipped(.floor, until: t0.addingTimeInterval(840)))
        #expect(rig.keychain.readCount == 0)
        #expect(rig.source.callCount == 0)
    }

    @Test func unauthorizedThenRotatedTokenThenOK() async {
        let rig = Rig(script: [ScriptedSource.body("unauthorized_401", status: 401), ScriptedSource.body("max_with_fable")])
        _ = await rig.provider.current()          // warm the cache with tok-1
        rig.rotate(to: "tok-2")                   // Claude Code rotated it meanwhile
        let result = await rig.run()
        guard case .success = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(rig.source.tokens == ["tok-1", "tok-2"])
        #expect(result.context.budget.log.map(\.trigger) == [.scheduled, .authRetry])
        #expect(rig.cli?.keepAliveRuns == 0)
    }

    @Test func unauthorizedThenKeepAliveThenOK() async {
        let holder = KeychainHolder()
        let cli = FakeCLI(onKeepAlive: { holder.rig?.rotate(to: "tok-3") })
        let rig = Rig(cli: cli, script: [ScriptedSource.body("unauthorized_401", status: 401), ScriptedSource.body("max_with_fable")])
        holder.rig = rig
        let result = await rig.run()
        guard case .success = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(cli.keepAliveRuns == 1)
        #expect(rig.source.tokens == ["tok-1", "tok-3"])
        #expect(result.context.lastKeepAliveAt == t0)
    }

    @Test func keepAliveAtMostOncePer30Minutes() async {
        let cli = FakeCLI()
        let rig = Rig(cli: cli, script: [ScriptedSource.body("unauthorized_401", status: 401)])
        let result = await rig.run(lastKeepAlive: t0.addingTimeInterval(-10 * 60))
        #expect(cli.keepAliveRuns == 0)
        #expect(result.outcome == .dataPaused(fingerprint: try! CredentialDecoder.decode(credentialJSON("tok-1")).fingerprint))
    }

    @Test func keepAliveThatUsesTheBackendPassesTheGate() async {
        let cli = FakeCLI(usesBackend: true)
        let rig = Rig(cli: cli, script: [ScriptedSource.body("unauthorized_401", status: 401)])
        let full = RequestBudget(log: [50, 40, 30].map { RequestRecord(at: t0.addingTimeInterval(-$0 * 60), trigger: .scheduled) })
        let result = await rig.run(budget: full)
        #expect(cli.keepAliveRuns == 0)  // the gate (floor, then cap) denies a backend keep-alive here
        #expect(result.context.budget.log.count == 4)
    }

    @Test func expiredTokenAndCLISignedOutNeedsSignIn() async {
        let rig = Rig(expiresAt: t0.addingTimeInterval(-60), cli: FakeCLI(loggedIn: false, hasKeepAlive: false),
                      script: [ScriptedSource.body("unauthorized_401", status: 401)])
        guard case .needsSignIn = (await rig.run()).outcome else { Issue.record("expected needsSignIn"); return }
    }

    @Test func expiredTokenNoRefresherIsDataPaused() async {
        let rig = Rig(expiresAt: t0.addingTimeInterval(-60), cli: FakeCLI(loggedIn: true, hasKeepAlive: false),
                      script: [ScriptedSource.body("unauthorized_401", status: 401)])
        guard case .dataPaused = (await rig.run()).outcome else { Issue.record("expected dataPaused"); return }
    }

    @Test func forbiddenWithValidTokenIsSourceRejectedNotReauth() async {
        let cli = FakeCLI(loggedIn: false, hasKeepAlive: false)
        let rig = Rig(cli: cli, script: [ScriptedSource.body("forbidden_403", status: 403)])
        #expect((await rig.run()).outcome == .sourceRejected)
        #expect(cli.statusCalls == 0)  // never asks about sign-in
    }

    @Test func forbiddenWithExpiredTokenIsNotSourceRejected() async {
        let rig = Rig(expiresAt: t0.addingTimeInterval(-60), cli: FakeCLI(hasKeepAlive: false),
                      script: [ScriptedSource.body("forbidden_403", status: 403)])
        guard case .dataPaused = (await rig.run()).outcome else { Issue.record("expected dataPaused"); return }
    }

    @Test func throttledSetsRetryAtAndNeverSwitchesSource() async {
        let rig = Rig(script: [ScriptedSource.body("throttled_429_retry0", status: 429, retryAfter: "3600")])
        let result = await rig.run()
        #expect(result.outcome == .throttled)
        #expect(result.context.budget.retryAt == t0.addingTimeInterval(3600))
        #expect(rig.source.callCount == 1)
        rig.clock.advance(minutes: 30)
        let again = await rig.run(.manual, budget: result.context.budget)
        #expect(again.outcome == .skipped(.retryAt, until: t0.addingTimeInterval(3600)))
        #expect(rig.source.callCount == 1)
    }

    @Test func throttledWithRetryAfterZeroUsesTheFloor() async {
        let rig = Rig(script: [ScriptedSource.body("throttled_429_retry0", status: 429, retryAfter: "0")])
        #expect((await rig.run()).context.budget.retryAt == t0.addingTimeInterval(15 * 60))
    }

    @Test(arguments: [
        (Result<RawUsage, UsageFetchError>.failure(.offline), CycleOutcome.failed(.offline)),
        (.failure(.timeout), .failed(.timeout)),
        (ScriptedSource.body("max_with_fable", status: 503), .failed(.server(503))),
    ])
    func offlineTimeoutAndServerErrorsAreNeverExpiry(response: Result<RawUsage, UsageFetchError>, expected: CycleOutcome) async {
        let cli = FakeCLI(loggedIn: false)
        let rig = Rig(cli: cli, script: [response])
        #expect((await rig.run()).outcome == expected)
        #expect(cli.statusCalls == 0)
    }

    @Test func offlineDuringTheLadderRetryStaysOffline() async {
        let rig = Rig(script: [ScriptedSource.body("unauthorized_401", status: 401), .failure(.offline)])
        _ = await rig.provider.current()
        rig.rotate(to: "tok-2")
        #expect((await rig.run()).outcome == .failed(.offline))
    }

    @Test(arguments: ["unrecognized_schema", "not_json"])
    func unrecognisedBody(name: String) async {
        let rig = Rig(script: [ScriptedSource.body(name)])
        guard case .unrecognized = (await rig.run()).outcome else { Issue.record("expected unrecognized"); return }
    }

    @Test func missingCredential() async {
        #expect((await Rig(token: nil, cli: nil, script: [ScriptedSource.body("empty_account")]).run()).outcome == .claudeCodeMissing)
        #expect((await Rig(token: nil, cli: FakeCLI(loggedIn: false), script: [ScriptedSource.body("empty_account")]).run()).outcome == .signedOut)
        #expect((await Rig(token: nil, cli: FakeCLI(loggedIn: true), script: [ScriptedSource.body("empty_account")]).run()).outcome == .dataPaused(fingerprint: nil))
    }
}

final class KeychainHolder: @unchecked Sendable {
    var rig: Rig?
}
