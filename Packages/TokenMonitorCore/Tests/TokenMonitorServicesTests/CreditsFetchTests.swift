import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// The prepaid balance rides along with a successful usage fetch and can never change its outcome.
@Suite("FetchCycle credits")
struct CreditsFetchTests {
    func snapshot(_ result: FetchCycle.Result) -> UsageSnapshot? {
        if case .success(let snapshot) = result.outcome { return snapshot }
        return nil
    }

    @Test func spendEnabledWithOrgIdAttachesTheBalance() async throws {
        let credits = ScriptedCreditsSource.balance()
        let rig = Rig(script: [ScriptedSource.body("spend_enabled")], credits: credits)
        let snap = try #require(snapshot(await rig.run()))
        #expect(snap.credits == CreditBalance(remainingMinor: 9125, grantedMinor: 10_000, currency: "USD", exponent: 2,
                                              organizationId: "00000000-0000-4000-8000-0000000000aa"))
        #expect(credits.organizationIds == ["00000000-0000-4000-8000-0000000000aa"])
    }

    @Test(arguments: [
        Result<RawUsage, UsageFetchError>.failure(.offline),
        .success(RawUsage(status: 500, body: Data())),
        .success(RawUsage(status: 403, body: Data(#"{"error":"oauth_token_not_accepted"}"#.utf8))),
        .success(RawUsage(status: 200, body: Data("<html>".utf8))),
    ])
    func aFailingCreditsFetchLeavesTheCycleSuccessfulWithoutCredits(response: Result<RawUsage, UsageFetchError>) async throws {
        let rig = Rig(script: [ScriptedSource.body("spend_enabled")], credits: ScriptedCreditsSource(response))
        let result = await rig.run()
        let snap = try #require(snapshot(result))
        #expect(snap.credits == nil)
        #expect(snap.spend != nil)
    }

    @Test func spendNotEnabledNeverCallsTheCreditsSource() async throws {
        let credits = ScriptedCreditsSource.balance()
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")], credits: credits)
        let snap = try #require(snapshot(await rig.run()))
        #expect(snap.spend == nil)
        #expect(snap.credits == nil)
        #expect(credits.callCount == 0)
    }

    @Test func noOrganizationIdNeverCallsTheCreditsSource() async throws {
        let identity = Data(#"{"oauthAccount":{"accountUuid":"11111111-2222-4333-8444-555555555555","emailAddress":"a@example.com"}}"#.utf8)
        let credits = ScriptedCreditsSource.balance()
        let rig = Rig(script: [ScriptedSource.body("spend_enabled")], credits: credits, identity: identity)
        let snap = try #require(snapshot(await rig.run()))
        #expect(snap.credits == nil)
        #expect(credits.callCount == 0)
    }

    @Test func budgetAndBodyAreIdenticalWithAndWithoutACreditsSource() async {
        let with = Rig(script: [ScriptedSource.body("spend_enabled")], credits: ScriptedCreditsSource.balance())
        let without = Rig(script: [ScriptedSource.body("spend_enabled")])
        let a = await with.run()
        let b = await without.run()
        #expect(a.context.budget == b.context.budget)
        #expect(a.context.budget.log.count == 1)
        #expect(a.lastBody == b.lastBody)
    }

    @Test func authRetrySuccessAlsoCarriesCredits() async throws {
        let rig = Rig(script: [ScriptedSource.body("unauthorized_401", status: 401), ScriptedSource.body("spend_enabled")],
                      credits: ScriptedCreditsSource.balance())
        _ = await rig.provider.current()
        rig.rotate(to: "tok-2")
        let snap = try #require(snapshot(await rig.run()))
        #expect(snap.credits?.remainingMinor == 9125)
    }

    @Test func creditsURLAcceptsOnlyHexAndDashes() {
        #expect(UsageEndpoint.creditsURL(organizationId: "00000000-0000-4000-8000-0000000000aa")?.absoluteString
                == "https://api.anthropic.com/api/oauth/organizations/00000000-0000-4000-8000-0000000000aa/prepaid/credits")
        #expect(UsageEndpoint.creditsURL(organizationId: "../x") == nil)
        #expect(UsageEndpoint.creditsURL(organizationId: "ab/cd") == nil)
        #expect(UsageEndpoint.creditsURL(organizationId: "") == nil)
    }

    @Test func oldSnapshotJSONWithoutCreditsStillDecodes() throws {
        let json = #"{"accountId":"a","windows":[],"source":"fixture","fetchedAt":0,"schemaWarnings":[]}"#
        let snap = try JSONDecoder().decode(UsageSnapshot.self, from: Data(json.utf8))
        #expect(snap.credits == nil)
    }
}
