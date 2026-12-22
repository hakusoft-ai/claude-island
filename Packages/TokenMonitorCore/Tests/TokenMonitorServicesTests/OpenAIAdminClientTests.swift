import Foundation
import Testing
@testable import TokenMonitorServices

@Suite("OpenAI Admin API client")
struct OpenAIAdminClientTests {
    static let fakeKey = "sk-admin-FAKEFAKEFAKE-test"
    static let now = Date(timeIntervalSince1970: 1_795_124_760)   // 2026-11-19T21:46:00Z

    func client(_ transport: ScriptedAdminTransport) -> OpenAIAdminClient {
        OpenAIAdminClient(transport: transport, key: Self.fakeKey, userAgent: "ClaudeIsland/9.9.9")
    }

    @Test func requestsUseBearerAuthAndTheDocumentedPaths() async throws {
        let transport = ScriptedAdminTransport([.body(#"{"data":[],"has_more":false}"#)])
        try await client(transport).probe()
        let request = try #require(transport.requests.first)
        #expect(request.url?.host == "api.openai.com")
        #expect(request.url?.path == "/v1/organization/projects")
        #expect(queryValues(request, "limit") == ["1"])
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.fakeKey)")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "ClaudeIsland/9.9.9")
    }

    @Test func projectKeysParseLimitsStatusAndExpiry() async throws {
        let body = """
        {"object":"list","data":[
         {"id":"key_1","name":"notes-reader","redacted_value":"sk-proj-********Tz4p","created_at":1,"last_used_at":2,"status":"active","expires_at":null,
          "spend_limit":{"threshold_amount":2000,"interval":"month","currency":"USD","enforcement":{"status":"enforcing"}}},
         {"id":"key_2","name":"scraper","redacted_value":"sk-proj-********k2Lm","status":"active","expires_at":1795600000,
          "spend_limit":{"threshold_amount":5000,"interval":"month","enforcement":{"status":"inactive"}}},
         {"id":"key_3","name":null,"status":"inactive","spend_limit":null},
         {"id":"key_4","name":"gone","status":"active","deleted_at":1790000000},
         {"name":"no id"}
        ],"has_more":false,"last_id":"key_4"}
        """
        let transport = ScriptedAdminTransport([.body(body)])
        let keys = try await client(transport).keys(projectId: "proj_a", projectName: "Default project")
        #expect(keys.map(\.id) == ["key_1", "key_2", "key_3", "key_4"])
        #expect(keys[0].hint == "…Tz4p" && keys[0].provider == .openai && keys[0].workspaceName == "Default project")
        #expect(keys[0].limit == ProviderLimit(thresholdMinor: 2000, enforcing: true))
        #expect(keys[1].limit == ProviderLimit(thresholdMinor: 5000, enforcing: false))
        #expect(keys[1].expiresAt == Date(timeIntervalSince1970: 1_795_600_000))
        #expect(keys[2].status == .inactive && keys[2].name == "Unnamed key" && keys[2].limit == nil)
        #expect(keys[3].status == .archived)
        #expect(transport.requests[0].url?.path == "/v1/organization/projects/proj_a/api_keys")
        #expect(queryValues(transport.requests[0], "status") == ["all"])
        #expect(queryValues(transport.requests[0], "limit") == ["100"])
    }

    @Test func projectsFollowAfterCursorAndRepeatedCursorIsMalformed() async throws {
        let page1 = #"{"data":[{"id":"proj_1","name":"One"}],"has_more":true,"last_id":"proj_1"}"#
        let page2 = #"{"data":[{"id":"proj_2","name":null}],"has_more":false,"last_id":"proj_2"}"#
        let transport = ScriptedAdminTransport([.body(page1), .body(page2)])
        let projects = try await client(transport).projects()
        #expect(projects.map(\.id) == ["proj_1", "proj_2"] && projects.map(\.name) == ["One", "Project"])
        #expect(queryValues(transport.requests[1], "after") == ["proj_1"])
        let loop = #"{"data":[{"id":"p"}],"has_more":true,"last_id":"p"}"#
        await #expect(throws: AdminAPIError.malformed) { try await client(ScriptedAdminTransport([.body(loop), .body(loop), .body(loop)])).projects() }
    }

    @Test func costsAreDollarsConvertedToCentsPerKeyAcrossBucketsAndPages() async throws {
        let page1 = #"{"object":"page","data":[{"object":"bucket","start_time":1,"end_time":2,"results":[{"amount":{"value":12.5,"currency":"usd"},"api_key_id":"key_1"},{"amount":{"value":1,"currency":"usd"},"api_key_id":null}]}],"has_more":true,"next_page":"PG2"}"#
        let page2 = #"{"object":"page","data":[{"results":[{"amount":{"value":0.075,"currency":"usd"},"api_key_id":"key_1"},{"amount":{"value":3,"currency":"usd"},"api_key_id":"key_2"}]}],"has_more":false,"next_page":null}"#
        let transport = ScriptedAdminTransport([.body(page1), .body(page2)])
        let from = Date(timeIntervalSince1970: 1_793_491_200), to = Self.now
        let cost = try await client(transport).costByKey(from: from, to: to)
        #expect(abs((cost["key_1"] ?? 0) - 1257.5) < 0.0001)
        #expect(cost["key_2"] == 300)
        #expect(cost.count == 2)
        let first = transport.requests[0]
        #expect(first.url?.path == "/v1/organization/costs")
        #expect(queryValues(first, "start_time") == ["1793491200"] && queryValues(first, "end_time") == ["1795124760"])
        #expect(queryValues(first, "bucket_width") == ["1d"] && queryValues(first, "group_by") == ["api_key_id"] && queryValues(first, "limit") == ["31"])
        #expect(queryValues(transport.requests[1], "page") == ["PG2"])
    }

    @Test func usageSumsInputAndOutputTokensAndRequests() async throws {
        let body = #"{"data":[{"results":[{"input_tokens":1000,"output_tokens":200,"num_model_requests":4,"api_key_id":"key_1"}]},{"results":[{"input_tokens":50,"output_tokens":5,"num_model_requests":1,"api_key_id":"key_1"},{"input_tokens":9,"output_tokens":1,"num_model_requests":1,"api_key_id":null}]}],"has_more":false}"#
        let transport = ScriptedAdminTransport([.body(body)])
        let usage = try await client(transport).usageByKey(from: Self.now, to: Self.now)
        #expect(usage == ["key_1": KeyUsage(tokens: 1255, requests: 5)])
        #expect(transport.requests[0].url?.path == "/v1/organization/usage/completions")
    }

    @Test func repeatedBucketCursorIsMalformed() async {
        let page = #"{"data":[],"has_more":true,"next_page":"SAME"}"#
        await #expect(throws: AdminAPIError.malformed) {
            try await client(ScriptedAdminTransport([.body(page), .body(page), .body(page)])).costByKey(from: Self.now, to: Self.now)
        }
    }

    @Test(arguments: [(401, AdminAPIError.rejected), (403, .rejected), (429, .throttled), (400, .unsupported(400)), (404, .unsupported(404)), (500, .server(500))])
    func statusMapsToATypedError(status: Int, expected: AdminAPIError) async {
        await #expect(throws: expected) { try await client(ScriptedAdminTransport([.body("{}", status: status)])).probe() }
    }

    @Test func reportCombinesKeysCostAndTokensAndSurvivesAUsageFailure() async throws {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organization/projects": [.body(#"{"data":[{"id":"proj_a","name":"Main"}],"has_more":false}"#)],
            "/v1/organization/projects/proj_a/api_keys": [.body(#"{"data":[{"id":"key_1","name":"k","status":"active"}],"has_more":false}"#)],
            "/v1/organization/costs": [.body(#"{"data":[{"results":[{"amount":{"value":2.5},"api_key_id":"key_1"}]}],"has_more":false}"#)],
            "/v1/organization/usage/completions": [.body("{}", status: 500)],
        ]
        let report = try await client(transport).report(period: .calendarMonth, now: Self.now)
        #expect(report.keys.map(\.id) == ["key_1"] && report.provider == .openai)
        #expect(report.costMinorByKey == ["key_1": 250])
        #expect(report.usageByKey.isEmpty && report.spendUnavailable == nil)
    }

    @Test func aCostFailureKeepsTheKeysAndSaysSpendIsUnavailable() async throws {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organization/projects": [.body(#"{"data":[{"id":"proj_a","name":"Main"}],"has_more":false}"#)],
            "/v1/organization/projects/proj_a/api_keys": [.body(#"{"data":[{"id":"key_1","name":"k","status":"active"}],"has_more":false}"#)],
            "/v1/organization/costs": [.body("{}", status: 403)],
            "/v1/organization/usage/completions": [.body(#"{"data":[],"has_more":false}"#)],
        ]
        let report = try await client(transport).report(period: .calendarMonth, now: Self.now)
        #expect(report.keys.count == 1 && report.spendUnavailable == .rejected)
    }

    @Test func theKeyNeverAppearsInDescriptionsOrErrors() async {
        let c = client(ScriptedAdminTransport([.body("{}", status: 401)]))
        #expect(!"\(c)".contains("FAKEFAKE") && !String(reflecting: c).contains("FAKEFAKE"))
        do { try await c.probe() } catch { #expect(!"\(error)".contains("FAKEFAKE")) }
    }
}
