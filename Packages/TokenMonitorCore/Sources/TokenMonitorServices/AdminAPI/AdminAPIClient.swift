import Foundation

/// Why an Admin API call failed. Never carries the key, a URL or a response body.
public enum AdminAPIError: Error, Equatable, Sendable {
    /// 401 or 403: revoked, or not an Admin key or an organization-scoped key.
    case rejected
    /// 429: back off.
    case throttled
    /// 400, 404, 405 or 422: Anthropic understood us and said no. Retrying the same request cannot help.
    case unsupported(Int)
    /// 5xx and anything else unexpected: worth trying again later.
    case server(Int)
    /// No answer: offline, timed out, or not an HTTP reply.
    case transport
    /// A 2xx reply that is not the JSON shape the docs describe.
    case malformed
}

extension AdminAPIError {
    /// Anthropic refused the connection key: almost always a key that belongs to one workspace.
    public static let rejectedAdvice = "That key belongs to one workspace, so it can't see your other keys. Make a key with Scope: Organization and paste that one."
    /// OpenAI refused the connection key: a project key instead of an Admin key.
    public static let openAIRejectedAdvice = "OpenAI refused this key. It needs an Admin key (sk-admin-…); project keys can't see usage."

    /// What Settings shows after Save fails, and what the card shows when there is nothing else to show (Anthropic).
    public var message: String { message(for: .anthropic) }

    public func message(for provider: APIKeyProvider) -> String {
        let name = provider.name
        switch self {
        case .rejected: return provider == .anthropic ? Self.rejectedAdvice : Self.openAIRejectedAdvice
        case .throttled: return "\(name) is busy. Try again in a minute."
        case .unsupported(let code): return "\(name) didn't accept the request (HTTP \(code))."
        case .server(let code): return "\(name) had a problem (HTTP \(code)). Trying again in a few minutes."
        case .transport, .malformed: return "Couldn't reach \(name). Check your connection."
        }
    }

    static func forStatus(_ code: Int) -> AdminAPIError {
        switch code {
        case 401, 403: return .rejected
        case 429: return .throttled
        case 400, 404, 405, 422: return .unsupported(code)
        default: return .server(code)
        }
    }
}

public struct AdminOrganization: Equatable, Sendable {
    public let id: String?
    public let name: String?
}

/// The Anthropic Admin API, read-only: who the key belongs to, the organization's API keys and workspaces, and
/// what each key cost. One instance per Admin key; it makes no request until a method is called.
public struct AdminAPIClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let baseURL = "https://api.anthropic.com"
    public static let version = "2026-10-21"
    public static let costBeta = "analytics-usage-cost-2026-08-24"
    static let maxPages = 20

    private let transport: HTTPTransport
    private let key: String
    private let userAgent: String

    public init(transport: HTTPTransport, key: String, userAgent: String) {
        self.transport = transport
        self.key = key
        self.userAgent = userAgent
    }

    // The key must never reach a log through string interpolation or a debugger dump.
    public var description: String { "AdminAPIClient" }
    public var debugDescription: String { "AdminAPIClient" }

    // MARK: endpoints

    /// `GET /v1/organizations/me`: validates the key and names the organization.
    public func me() async throws -> AdminOrganization {
        let object = try await getObject(path: "/v1/organizations/me", query: [])
        return AdminOrganization(id: object["id"] as? String, name: (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    /// `GET /v1/organizations/api_keys`, every page. Workspace names are not filled in here ("Default" until `report` resolves them).
    public func apiKeys() async throws -> [APIKeyInfo] {
        try await cursorPages(path: "/v1/organizations/api_keys", extra: []).compactMap(Self.parseKey)
    }

    /// `GET /v1/organizations/workspaces` (default workspace included), every page: id to name.
    public func workspaces() async throws -> [String: String] {
        let items = try await cursorPages(path: "/v1/organizations/workspaces", extra: [URLQueryItem(name: "include_default", value: "true")])
        var names: [String: String] = [:]
        for item in items {
            if let id = item["id"] as? String, let name = item["name"] as? String { names[id] = name }
        }
        return names
    }

    /// `GET /v1/organizations/analytics/cost` grouped by API key over `[from, to)`, every page.
    public func costByKey(from: Date, to: Date) async throws -> (costMinorByKey: [String: Double], refreshedAt: Date?) {
        let (rows, refreshedAt) = try await analyticsRows(path: "/v1/organizations/analytics/cost", from: from, to: to)
        var totals: [String: Double] = [:]
        for row in rows {
            guard let id = (row["group"] as? [String: Any])?["api_key_id"] as? String,    // usage without a key has no row
                  let cents = Self.cents((row["cost"] as? [String: Any])?["amount"]) else { continue }
            totals[id, default: 0] += cents
        }
        return (totals, refreshedAt)
    }

    /// `GET /v1/organizations/analytics/usage` grouped by API key over `[from, to)`, every page: `usage.total_tokens`
    /// (every token type) and `usage.requests`, summed per key.
    public func usageByKey(from: Date, to: Date) async throws -> [String: KeyUsage] {
        let (rows, _) = try await analyticsRows(path: "/v1/organizations/analytics/usage", from: from, to: to)
        var tokens: [String: Int] = [:]
        var requests: [String: Int] = [:]
        for row in rows {
            guard let id = (row["group"] as? [String: Any])?["api_key_id"] as? String,
                  let usage = row["usage"] as? [String: Any] else { continue }
            tokens[id, default: 0] += Self.tokenTotal(usage)
            if let count = (usage["requests"] as? NSNumber)?.intValue { requests[id, default: 0] += count }
        }
        return tokens.reduce(into: [:]) { $0[$1.key] = KeyUsage(tokens: $1.value, requests: requests[$1.key]) }
    }

    /// `total_tokens`, or the parts added up when a reply leaves it out.
    static func tokenTotal(_ usage: [String: Any]) -> Int {
        if let total = (usage["total_tokens"] as? NSNumber)?.intValue { return max(total, 0) }
        func number(_ value: Any?) -> Int { max((value as? NSNumber)?.intValue ?? 0, 0) }
        let creation = usage["cache_creation"] as? [String: Any]
        return number(usage["uncached_input_tokens"]) + number(usage["output_tokens"]) + number(usage["cache_read_input_tokens"])
            + number(creation?["ephemeral_1h_input_tokens"]) + number(creation?["ephemeral_5m_input_tokens"])
    }

    /// Both analytics calls share their params and paging: a repeated cursor would add the same rows twice, and running
    /// out of pages would hide the rest, so either is `malformed`.
    private func analyticsRows(path: String, from: Date, to: Date) async throws -> (rows: [[String: Any]], refreshedAt: Date?) {
        var rows: [[String: Any]] = []
        var refreshedAt: Date?
        var page: String?
        var seen: Set<String> = []
        for _ in 0..<Self.maxPages {
            var query = [
                URLQueryItem(name: "starting_at", value: Self.iso(from)),
                URLQueryItem(name: "ending_at", value: Self.iso(to)),
                URLQueryItem(name: "group_by[]", value: "api_key_id"),
                URLQueryItem(name: "limit", value: "1000"),
            ]
            if let page { query.append(URLQueryItem(name: "page", value: page)) }
            let object = try await getObject(path: path, query: query, beta: Self.costBeta)
            guard let data = object["data"] as? [[String: Any]] else { throw AdminAPIError.malformed }
            rows += data
            if let stamp = (object["data_refreshed_at"] as? String).flatMap(Self.date) { refreshedAt = max(refreshedAt ?? stamp, stamp) }
            guard object["has_more"] as? Bool == true else { return (rows, refreshedAt) }
            guard let next = object["next_page"] as? String, !next.isEmpty, seen.insert(next).inserted else { throw AdminAPIError.malformed }
            page = next
        }
        throw AdminAPIError.malformed
    }

    /// What Save checks first: the key list itself (`limit=1`). `/v1/organizations/me` accepts a workspace key, so it proves nothing.
    public func probeKeyList() async throws {
        _ = try await getObject(path: "/v1/organizations/api_keys", query: [URLQueryItem(name: "limit", value: "1")])
    }

    /// Keys, workspace names and the period's cost, fetched together. A workspace-name failure only costs the names;
    /// a cost failure only costs the amounts (`spendUnavailable`). Without the key list there is no report.
    /// Nothing is asked for the cost when the period has not begun an hour yet (first hour of a month).
    public func report(period: APIKeyPeriod, now: Date) async throws -> APIKeySpendReport {
        let range = period.range(now: now)
        async let keys = apiKeys()
        async let names = workspaces()
        async let cost = costResult(from: range.start, to: range.end)
        async let usage = usageResult(from: range.start, to: range.end)
        let list: [APIKeyInfo]
        do { list = try await keys } catch {
            _ = try? await names; _ = await cost; _ = await usage          // never leave a child task running
            throw error
        }
        let tokens = await usage
        let workspaceNames = (try? await names) ?? [:]
        let resolved = list.map { $0.with(workspaceName: Self.workspaceName(for: $0, names: workspaceNames)) }
        switch await cost {
        case .success(let spend):
            return APIKeySpendReport(keys: resolved, costMinorByKey: spend.costMinorByKey, refreshedAt: spend.refreshedAt,
                                     periodStart: range.start, periodEnd: range.end, fetchedAt: now, usageByKey: tokens)
        case .failure(let error):
            return APIKeySpendReport(keys: resolved, costMinorByKey: [:], refreshedAt: nil, periodStart: range.start,
                                     periodEnd: range.end, fetchedAt: now, spendUnavailable: SpendUnavailable(error), usageByKey: tokens)
        }
    }

    private func costResult(from: Date, to: Date) async -> Result<(costMinorByKey: [String: Double], refreshedAt: Date?), AdminAPIError> {
        guard to > from else { return .success(([:], nil)) }
        do { return .success(try await costByKey(from: from, to: to)) } catch {
            return .failure(error as? AdminAPIError ?? .transport)    // a cancelled caller discards the result anyway
        }
    }

    /// Tokens are a nicety: any failure just leaves them out, and never fails the report.
    private func usageResult(from: Date, to: Date) async -> [String: KeyUsage] {
        guard to > from else { return [:] }
        return (try? await usageByKey(from: from, to: to)) ?? [:]
    }

    // MARK: parsing

    static func parseKey(_ object: [String: Any]) -> APIKeyInfo? {
        guard let id = object["id"] as? String else { return nil }
        var workspaceId: String?
        var organizationScope = false
        if let scope = object["scope"] as? [String: Any] {
            if scope["type"] as? String == "organization" { organizationScope = true } else { workspaceId = scope["workspace_id"] as? String }
        } else {
            workspaceId = object["workspace_id"] as? String          // older API versions: null means the default workspace
        }
        let name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Unnamed key"
        return APIKeyInfo(id: id, name: name, status: APIKeyStatus(raw: object["status"] as? String),
                          hint: APIKeyInfo.shortHint(object["partial_key_hint"] as? String), workspaceId: workspaceId,
                          workspaceName: organizationScope ? "Organization" : "Default",
                          expiresAt: (object["expires_at"] as? String).flatMap(Self.date))
    }

    static func workspaceName(for key: APIKeyInfo, names: [String: String]) -> String {
        if key.workspaceName == "Organization" { return "Organization" }
        guard let workspaceId = key.workspaceId else { return "Default" }   // null means the default workspace
        return names[workspaceId] ?? "Workspace"                           // the name lookup failed or the id is new
    }

    /// "41280.000000" cents (a decimal string) or a bare number.
    static func cents(_ value: Any?) -> Double? {
        let parsed: Double?
        switch value {
        case let text as String: parsed = Double(text)
        case let number as NSNumber: parsed = number.doubleValue
        default: parsed = nil
        }
        guard let parsed, parsed.isFinite, parsed >= 0 else { return nil }
        return parsed
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) ?? fractional.date(from: text)
    }

    // MARK: transport

    func request(path: String, query: [URLQueryItem], beta: String?) -> URLRequest? {
        guard var components = URLComponents(string: Self.baseURL + path) else { return nil }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.version, forHTTPHeaderField: "anthropic-version")
        if let beta { request.setValue(beta, forHTTPHeaderField: "anthropic-beta") }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

    private func getObject(path: String, query: [URLQueryItem], beta: String? = nil) async throws -> [String: Any] {
        guard let request = request(path: path, query: query, beta: beta) else { throw AdminAPIError.transport }
        let data: Data
        let response: HTTPURLResponse
        do { (data, response) = try await transport.send(request) } catch is CancellationError { throw CancellationError() } catch { throw AdminAPIError.transport }
        switch response.statusCode {
        case 200..<300: break
        case 401, 403: throw AdminAPIError.rejected
        case 429: throw AdminAPIError.throttled
        default: throw AdminAPIError.forStatus(response.statusCode)
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AdminAPIError.malformed }
        return object
    }

    /// Follows `has_more` / `last_id` (`after_id`) and returns every `data` object.
    private func cursorPages(path: String, extra: [URLQueryItem]) async throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        var after: String?
        var seen: Set<String> = []
        for _ in 0..<Self.maxPages {
            var query = [URLQueryItem(name: "limit", value: "1000")] + extra
            if let after { query.append(URLQueryItem(name: "after_id", value: after)) }
            let object = try await getObject(path: path, query: query)
            guard let page = object["data"] as? [[String: Any]] else { throw AdminAPIError.malformed }
            items += page
            guard object["has_more"] as? Bool == true else { return items }
            guard let last = object["last_id"] as? String, !last.isEmpty, seen.insert(last).inserted else { throw AdminAPIError.malformed }
            after = last
        }
        throw AdminAPIError.malformed
    }
}
