import Foundation
import Testing
@testable import TokenMonitorServices

/// Replays canned replies in order and records every request. Fakes only: no network, no Keychain.
final class ScriptedAdminTransport: HTTPTransport, @unchecked Sendable {
    enum Reply { case body(String, status: Int = 200), fail }
    private let lock = NSLock()
    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    /// Answers by path instead of by order, for calls that run in parallel.
    var byPath: [String: [Reply]] = [:]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply = lock.withLock {
            requests.append(request)
            let path = request.url?.path ?? ""
            if var queue = byPath[path], !queue.isEmpty {
                let next = queue.removeFirst()
                byPath[path] = queue
                return next
            }
            return replies.isEmpty ? .body("{}", status: 404) : replies.removeFirst()
        }
        switch reply {
        case .fail: throw URLError(.notConnectedToInternet)
        case .body(let text, let status):
            return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func requests(for path: String) -> [URLRequest] { requests.filter { $0.url?.path == path } }
}

func queryValues(_ request: URLRequest, _ name: String) -> [String] {
    URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == name }.compactMap(\.value) ?? []
}

@Suite("Admin API client")
struct AdminAPIClientTests {
    static let fakeKey = "sk-ant-admin01-FAKEFAKEFAKE-test"
    static let now = Date(timeIntervalSince1970: 1_795_124_760)   // 2026-11-19T21:46:00Z

    func client(_ transport: ScriptedAdminTransport) -> AdminAPIClient {
        AdminAPIClient(transport: transport, key: Self.fakeKey, userAgent: "ClaudeIsland/9.9.9")
    }

    // MARK: parsers

    @Test func keysParseBothScopeShapes() async throws {
        let body = """
        {"data":[
         {"id":"apikey_1","name":"Prod","status":"active","partial_key_hint":"sk-ant-api03-R2D...igAA","scope":{"type":"workspace","workspace_id":"wrkspc_a"}},
         {"id":"apikey_2","name":"Org","status":"expired","partial_key_hint":null,"scope":{"type":"organization"}},
         {"id":"apikey_3","name":"Old","status":"active","workspace_id":null},
         {"id":"apikey_4","name":"Odd","status":"frobnicated","partial_key_hint":"xy","workspace_id":"wrkspc_b"}
        ],"has_more":false,"last_id":"apikey_4"}
        """
        let keys = try await client(ScriptedAdminTransport([.body(body)])).apiKeys()
        #expect(keys.map(\.id) == ["apikey_1", "apikey_2", "apikey_3", "apikey_4"])
        #expect(keys[0].hint == "…igAA")
        #expect(keys[0].workspaceId == "wrkspc_a")
        #expect(keys[1].status == .expired)
        #expect(keys[1].hint == nil)
        #expect(keys[1].workspaceName == "Organization")
        #expect(keys[2].workspaceId == nil)                      // legacy top-level null = Default workspace
        #expect(keys[3].status == .inactive)                     // unknown status is inactive-like
        #expect(keys[3].workspaceId == "wrkspc_b")
    }

    @Test func keysWithMissingFieldsAreTolerated() async throws {
        let body = #"{"data":[{"id":"apikey_1"},{"name":"no id"},{"id":"apikey_3","name":"","status":null}],"has_more":false}"#
        let keys = try await client(ScriptedAdminTransport([.body(body)])).apiKeys()
        #expect(keys.map(\.id) == ["apikey_1", "apikey_3"])
        #expect(keys[0].name == "Unnamed key")
        #expect(keys[0].status == .inactive)
    }

    @Test func keysFollowThePaginationCursor() async throws {
        let page1 = #"{"data":[{"id":"apikey_1","name":"A","status":"active"}],"has_more":true,"last_id":"apikey_1"}"#
        let page2 = #"{"data":[{"id":"apikey_2","name":"B","status":"active"}],"has_more":false,"last_id":"apikey_2"}"#
        let transport = ScriptedAdminTransport([.body(page1), .body(page2)])
        let keys = try await client(transport).apiKeys()
        #expect(keys.map(\.id) == ["apikey_1", "apikey_2"])
        #expect(queryValues(transport.requests[0], "after_id").isEmpty)
        #expect(queryValues(transport.requests[1], "after_id") == ["apikey_1"])
        #expect(queryValues(transport.requests[0], "limit") == ["1000"])
    }

    @Test func workspacesMapIdToNameAndAskForTheDefault() async throws {
        let body = #"{"data":[{"id":"wrkspc_a","name":"Data"},{"id":"wrkspc_d","name":"Default"},{"id":"x"}],"has_more":false}"#
        let transport = ScriptedAdminTransport([.body(body)])
        let names = try await client(transport).workspaces()
        #expect(names == ["wrkspc_a": "Data", "wrkspc_d": "Default"])
        #expect(queryValues(transport.requests[0], "include_default") == ["true"])
    }

    @Test func meReadsTheOrganizationName() async throws {
        let org = try await client(ScriptedAdminTransport([.body(#"{"id":"org_1","name":"Northwind Studio","type":"organization"}"#)])).me()
        #expect(org.name == "Northwind Studio")
        let anonymous = try await client(ScriptedAdminTransport([.body(#"{"id":"org_1"}"#)])).me()
        #expect(anonymous.name == nil)
    }

    @Test(arguments: ["not json", "[]", "{\"data\":\"nope\"}", ""])
    func garbageIsAnErrorNotACrash(body: String) async {
        await #expect(throws: AdminAPIError.malformed) { try await client(ScriptedAdminTransport([.body(body)])).apiKeys() }
        await #expect(throws: AdminAPIError.malformed) { try await client(ScriptedAdminTransport([.body(body)])).costByKey(from: Self.now, to: Self.now) }
    }

    // MARK: cost

    @Test func costStringsBecomeCentsAndNullKeysAreIgnored() async throws {
        let body = """
        {"data":[
         {"cost":{"amount":"41280.000000","currency":"USD"},"group":{"api_key_id":"apikey_1"}},
         {"cost":{"amount":"0.500000","currency":"USD"},"group":{"api_key_id":"apikey_1"}},
         {"cost":{"amount":"99.000000","currency":"USD"},"group":{"api_key_id":null}},
         {"cost":{"amount":"junk"},"group":{"api_key_id":"apikey_2"}},
         {"cost":{"amount":"-5"},"group":{"api_key_id":"apikey_3"}},
         {"cost":{"amount":"12.250000"},"group":{"api_key_id":"apikey_4"}}
        ],"data_refreshed_at":"2026-11-19T20:00:00Z","has_more":false,"next_page":null}
        """
        let result = try await client(ScriptedAdminTransport([.body(body)])).costByKey(from: Self.now, to: Self.now)
        #expect(result.costMinorByKey == ["apikey_1": 41_280.5, "apikey_4": 12.25])
        #expect(result.refreshedAt == AdminAPIClient.date("2026-11-19T20:00:00Z"))
    }

    @Test func costFollowsNextPageAndAcceptsFractionalTimestamps() async throws {
        let page1 = #"{"data":[{"cost":{"amount":"100.000000"},"group":{"api_key_id":"a"}}],"data_refreshed_at":"2026-11-19T16:00:00Z","has_more":true,"next_page":"CURSOR=="}"#
        let page2 = #"{"data":[{"cost":{"amount":"50.000000"},"group":{"api_key_id":"a"}}],"data_refreshed_at":"2026-11-19T20:00:00.250Z","has_more":false,"next_page":null}"#
        let transport = ScriptedAdminTransport([.body(page1), .body(page2)])
        let result = try await client(transport).costByKey(from: Self.now, to: Self.now)
        #expect(result.costMinorByKey == ["a": 150])
        #expect(queryValues(transport.requests[1], "page") == ["CURSOR=="])
        #expect(queryValues(transport.requests[0], "page").isEmpty)
        #expect(result.refreshedAt != nil)
    }

    @Test func nullRefreshStampMeansNoDate() async throws {
        let result = try await client(ScriptedAdminTransport([.body(#"{"data":[],"data_refreshed_at":null,"has_more":false}"#)]))
            .costByKey(from: Self.now, to: Self.now)
        #expect(result.refreshedAt == nil)
        #expect(result.costMinorByKey.isEmpty)
    }

    // MARK: errors

    @Test(arguments: [(401, AdminAPIError.rejected), (403, .rejected), (429, .throttled), (500, .server(500)), (503, .server(503)), (404, .unsupported(404)),
                         (400, .unsupported(400)), (405, .unsupported(405)), (422, .unsupported(422)), (408, .server(408))])
    func statusMapsToATypedError(status: Int, expected: AdminAPIError) async {
        await #expect(throws: expected) { try await client(ScriptedAdminTransport([.body("{}", status: status)])).me() }
    }

    @Test func transportFailureIsTyped() async {
        await #expect(throws: AdminAPIError.transport) { try await client(ScriptedAdminTransport([.fail])).me() }
    }

    @Test func theKeyNeverAppearsInDescriptionsOrErrors() async {
        let c = client(ScriptedAdminTransport([.body("{}", status: 401)]))
        #expect(!"\(c)".contains("FAKEFAKE"))
        #expect(!String(reflecting: c).contains("FAKEFAKE"))
        do { _ = try await c.me() } catch { #expect(!"\(error)".contains("FAKEFAKE")) }
    }

    // MARK: requests

    @Test func everyRequestCarriesTheKeyVersionAndUserAgent() async throws {
        let transport = ScriptedAdminTransport([.body(#"{"data":[],"has_more":false}"#), .body(#"{"data":[],"has_more":false}"#),
                                                .body(#"{"name":"x"}"#), .body(#"{"data":[],"has_more":false}"#)])
        let c = client(transport)
        _ = try await c.apiKeys(); _ = try await c.workspaces(); _ = try await c.me(); _ = try await c.costByKey(from: Self.now, to: Self.now)
        #expect(transport.requests.count == 4)
        for request in transport.requests {
            #expect(request.value(forHTTPHeaderField: "x-api-key") == Self.fakeKey)
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "ClaudeIsland/9.9.9")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.httpMethod == "GET")
            #expect(request.url?.host == "api.anthropic.com")
        }
        #expect(transport.requests.map(\.url?.path) == ["/v1/organizations/api_keys", "/v1/organizations/workspaces",
                                                         "/v1/organizations/me", "/v1/organizations/analytics/cost"])
        #expect(transport.requests.map { $0.value(forHTTPHeaderField: "anthropic-beta") } == [nil, nil, nil, "analytics-usage-cost-2026-08-24"])
    }

    @Test func theCostCallGroupsByKeyWithoutATimeBucket() async throws {
        let transport = ScriptedAdminTransport([.body(#"{"data":[],"has_more":false}"#)])
        let from = AdminAPIClient.date("2026-11-01T08:00:00Z")!
        _ = try await client(transport).costByKey(from: from, to: Self.now)
        let request = try #require(transport.requests.first)
        #expect(queryValues(request, "group_by[]") == ["api_key_id"])
        #expect(queryValues(request, "starting_at") == ["2026-11-01T08:00:00Z"])
        #expect(queryValues(request, "ending_at") == ["2026-11-19T21:46:00Z"])
        #expect(queryValues(request, "limit") == ["1000"])
        #expect(queryValues(request, "time_bucket_width").isEmpty)
        #expect(!(request.url?.absoluteString.contains("time_bucket_width") ?? true))
    }

    // MARK: the whole report

    @Test func reportJoinsKeysWorkspacesAndCost() async throws {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organizations/api_keys": [.body(#"{"data":[{"id":"k1","name":"Prod","status":"active","partial_key_hint":"sk-ant-api03-x...k2Qa","scope":{"type":"workspace","workspace_id":"w1"}},{"id":"k2","name":"Lone","status":"active","workspace_id":null}],"has_more":false}"#)],
            "/v1/organizations/workspaces": [.body(#"{"data":[{"id":"w1","name":"Data"}],"has_more":false}"#)],
            "/v1/organizations/analytics/cost": [.body(#"{"data":[{"cost":{"amount":"18420.000000"},"group":{"api_key_id":"k1"}}],"data_refreshed_at":"2026-11-19T18:00:00Z","has_more":false}"#)],
        ]
        let report = try await client(transport).report(period: .calendarMonth, now: Self.now)
        #expect(report.keys.map(\.workspaceName) == ["Data", "Default"])
        #expect(report.keys[0].hint == "…k2Qa")
        #expect(report.costMinorByKey == ["k1": 18_420])
        #expect(report.fetchedAt == Self.now)
        #expect(report.periodStart == AdminAPIClient.date("2026-11-01T00:00:00Z"))   // the UTC month
        #expect(report.periodEnd == AdminAPIClient.date("2026-11-19T21:00:00Z"))     // 21:00Z, the hour below now
    }

    @Test func aFailingWorkspaceListOnlyCostsTheNames() async throws {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organizations/api_keys": [.body(#"{"data":[{"id":"k1","name":"Prod","status":"active","scope":{"type":"workspace","workspace_id":"w1"}}],"has_more":false}"#)],
            "/v1/organizations/workspaces": [.body("{}", status: 500)],
            "/v1/organizations/analytics/cost": [.body(#"{"data":[],"has_more":false}"#)],
        ]
        let report = try await client(transport).report(period: .last30Days, now: Self.now)
        #expect(report.keys.first?.workspaceName == "Workspace")   // a key with a workspace id is never labelled "Default"
    }

    @Test func aRejectedKeyFailsTheWholeReport() async {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organizations/api_keys": [.body("{}", status: 403)],
            "/v1/organizations/workspaces": [.body("{}", status: 403)],
            "/v1/organizations/analytics/cost": [.body("{}", status: 403)],
        ]
        await #expect(throws: AdminAPIError.rejected) { try await client(transport).report(period: .calendarMonth, now: Self.now) }
    }

    // MARK: pagination

    @Test func aRepeatedCursorIsMalformedNotDoubleCounted() async {
        let page = #"{"data":[{"cost":{"amount":"100"},"group":{"api_key_id":"k1"}}],"has_more":true,"next_page":"p2"}"#
        let transport = ScriptedAdminTransport([.body(page), .body(page), .body(page)])
        await #expect(throws: AdminAPIError.malformed) { try await client(transport).costByKey(from: Self.now, to: Self.now) }
    }

    @Test func aRepeatedListCursorIsMalformed() async {
        let page = #"{"data":[{"id":"k1","name":"A","status":"active"}],"has_more":true,"last_id":"k1"}"#
        let transport = ScriptedAdminTransport([.body(page), .body(page), .body(page)])
        await #expect(throws: AdminAPIError.malformed) { try await client(transport).apiKeys() }
    }

    @Test func runningOutOfPagesWithMoreToComeIsMalformed() async {
        let replies = (0..<AdminAPIClient.maxPages + 2).map {
            ScriptedAdminTransport.Reply.body(#"{"data":[],"has_more":true,"next_page":"p\#($0)"}"#)
        }
        await #expect(throws: AdminAPIError.malformed) { try await client(ScriptedAdminTransport(replies)).costByKey(from: Self.now, to: Self.now) }
    }

    @Test func distinctCursorsAreFollowedAndSummed() async throws {
        let transport = ScriptedAdminTransport([
            .body(#"{"data":[{"cost":{"amount":"100"},"group":{"api_key_id":"k1"}}],"has_more":true,"next_page":"p2"}"#),
            .body(#"{"data":[{"cost":{"amount":"50"},"group":{"api_key_id":"k1"}}],"has_more":false}"#),
        ])
        let result = try await client(transport).costByKey(from: Self.now, to: Self.now)
        #expect(result.costMinorByKey == ["k1": 150])
    }

    // MARK: partial reports

    @Test func aFailingCostCallStillListsTheKeys() async throws {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organizations/api_keys": [.body(#"{"data":[{"id":"k1","name":"Prod","status":"active","workspace_id":null}],"has_more":false}"#)],
            "/v1/organizations/workspaces": [.body(#"{"data":[],"has_more":false}"#)],
            "/v1/organizations/analytics/cost": [.body("{}", status: 403)],
        ]
        let report = try await client(transport).report(period: .calendarMonth, now: Self.now)
        #expect(report.keys.map(\.id) == ["k1"])
        #expect(report.spendUnavailable == .rejected)
        #expect(report.costMinorByKey.isEmpty)
    }

    @Test func theFirstHourOfAMonthSkipsTheCostCall() async throws {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organizations/api_keys": [.body(#"{"data":[{"id":"k1","name":"Prod","status":"active"}],"has_more":false}"#)],
            "/v1/organizations/workspaces": [.body(#"{"data":[],"has_more":false}"#)],
        ]
        let report = try await client(transport).report(period: .calendarMonth, now: AdminAPIClient.date("2026-12-01T00:20:00Z")!)
        #expect(transport.requests(for: "/v1/organizations/analytics/cost").isEmpty)
        #expect(report.costMinorByKey.isEmpty)
        #expect(report.spendUnavailable == nil)
    }

    @Test func workspaceLabelsFollowTheKeysOwnId() {
        let none = APIKeyInfo(id: "a", name: "A", status: .active, hint: nil, workspaceId: nil, workspaceName: "Default")
        let unknown = APIKeyInfo(id: "b", name: "B", status: .active, hint: nil, workspaceId: "w9", workspaceName: "Default")
        #expect(AdminAPIClient.workspaceName(for: none, names: [:]) == "Default")
        #expect(AdminAPIClient.workspaceName(for: unknown, names: [:]) == "Workspace")
        #expect(AdminAPIClient.workspaceName(for: unknown, names: ["w9": "Data"]) == "Data")
    }

    // MARK: copy

    @Test func errorMessages() {
        #expect(AdminAPIError.unsupported(400).message == "Anthropic didn't accept the request (HTTP 400).")
        #expect(AdminAPIError.server(503).message == "Anthropic had a problem (HTTP 503). Trying again in a few minutes.")
        #expect(AdminAPIError.transport.message == "Couldn't reach Anthropic. Check your connection.")
        #expect(AdminAPIError.rejected.message == "That key belongs to one workspace, so it can't see your other keys. Make a key with Scope: Organization and paste that one.")
        #expect(AdminAPIError.rejected.message(for: .openai) == "OpenAI refused this key. It needs an Admin key (sk-admin-…); project keys can't see usage.")
        #expect(AdminAPIError.throttled.message(for: .openai) == "OpenAI is busy. Try again in a minute.")
    }

    // MARK: usage and validation

    @Test func usageSumsTotalTokensPerKeyAndKeepsRequests() async throws {
        let page1 = #"{"data":[{"group":{"api_key_id":"a"},"usage":{"total_tokens":1000,"requests":3}},{"group":{"api_key_id":null},"usage":{"total_tokens":99}}],"has_more":true,"next_page":"P2"}"#
        let page2 = #"{"data":[{"group":{"api_key_id":"a"},"usage":{"total_tokens":500,"requests":2}},{"group":{"api_key_id":"b"},"usage":{"uncached_input_tokens":10,"output_tokens":5,"cache_read_input_tokens":100,"cache_creation":{"ephemeral_1h_input_tokens":1,"ephemeral_5m_input_tokens":2}}}],"has_more":false}"#
        let transport = ScriptedAdminTransport([.body(page1), .body(page2)])
        let usage = try await client(transport).usageByKey(from: Self.now, to: Self.now)
        #expect(usage == ["a": KeyUsage(tokens: 1500, requests: 5), "b": KeyUsage(tokens: 118, requests: nil)])
        #expect(transport.requests.map(\.url?.path) == ["/v1/organizations/analytics/usage", "/v1/organizations/analytics/usage"])
        #expect(transport.requests[0].value(forHTTPHeaderField: "anthropic-beta") == "analytics-usage-cost-2026-08-24")
        #expect(queryValues(transport.requests[0], "group_by[]") == ["api_key_id"])
        #expect(queryValues(transport.requests[1], "page") == ["P2"])
    }

    @Test func usageRepeatedCursorIsMalformed() async {
        let page = #"{"data":[],"has_more":true,"next_page":"SAME"}"#
        await #expect(throws: AdminAPIError.malformed) {
            try await client(ScriptedAdminTransport([.body(page), .body(page), .body(page)])).usageByKey(from: Self.now, to: Self.now)
        }
    }

    @Test func aFailingUsageCallNeverFailsTheReport() async throws {
        let transport = ScriptedAdminTransport([])
        transport.byPath = [
            "/v1/organizations/api_keys": [.body(#"{"data":[{"id":"apikey_1","name":"A","status":"active","expires_at":"2026-11-22T00:00:00Z"}],"has_more":false}"#)],
            "/v1/organizations/workspaces": [.body(#"{"data":[],"has_more":false}"#)],
            "/v1/organizations/analytics/cost": [.body(#"{"data":[{"cost":{"amount":"250.0"},"group":{"api_key_id":"apikey_1"}}],"has_more":false}"#)],
            "/v1/organizations/analytics/usage": [.body("{}", status: 500)],
        ]
        let report = try await client(transport).report(period: .calendarMonth, now: Self.now)
        #expect(report.costMinorByKey == ["apikey_1": 250])
        #expect(report.usageByKey.isEmpty)
        #expect(report.spendUnavailable == nil)
        #expect(report.keys.first?.expiresAt == AdminAPIClient.date("2026-11-22T00:00:00Z"))
    }

    @Test func saveValidationUsesTheKeyListNotMe() async throws {
        let transport = ScriptedAdminTransport([.body(#"{"data":[],"has_more":false}"#)])
        try await client(transport).probeKeyList()
        #expect(transport.requests.map(\.url?.path) == ["/v1/organizations/api_keys"])
        #expect(queryValues(transport.requests[0], "limit") == ["1"])
        await #expect(throws: AdminAPIError.rejected) { try await client(ScriptedAdminTransport([.body("{}", status: 401)])).probeKeyList() }
    }
}
