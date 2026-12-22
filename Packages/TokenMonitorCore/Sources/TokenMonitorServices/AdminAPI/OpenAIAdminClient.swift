import Foundation

/// The OpenAI Admin API, read-only: the organization's projects, each project's API keys (with their own spend limits),
/// and what each key cost and used. Needs an Admin key (`sk-admin-…`); a project key is refused. One instance per key;
/// it makes no request until a method is called. Endpoints verified against developers.openai.com (December 2026):
///
/// - `GET /v1/organization/projects` (`limit` 1-100, `after`, `has_more`, `last_id`)
/// - `GET /v1/organization/projects/{id}/api_keys` (`limit` 1-100, `after`, `status=active|inactive|all`)
/// - `GET /v1/organization/costs` (`bucket_width=1d` only, `limit` 1-180, `group_by=api_key_id`, `page` / `next_page`)
/// - `GET /v1/organization/usage/completions` (`bucket_width=1d`, `limit` 1-31, `group_by=api_key_id`, `page` / `next_page`)
public struct OpenAIAdminClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let baseURL = "https://api.openai.com"
    static let maxPages = 20
    /// More projects than this are ignored rather than fetched one by one without end.
    static let maxProjects = 100

    private let transport: HTTPTransport
    private let key: String
    private let userAgent: String

    public init(transport: HTTPTransport, key: String, userAgent: String) {
        self.transport = transport
        self.key = key
        self.userAgent = userAgent
    }

    // The key must never reach a log through string interpolation or a debugger dump.
    public var description: String { "OpenAIAdminClient" }
    public var debugDescription: String { "OpenAIAdminClient" }

    // MARK: endpoints

    /// What Save checks: the projects list with `limit=1`. A project key is refused here with 401/403.
    public func probe() async throws {
        _ = try await getObject(path: "/v1/organization/projects", query: [URLQueryItem(name: "limit", value: "1")])
    }

    /// `GET /v1/organization/projects`, every page: id and name of each active project.
    public func projects() async throws -> [(id: String, name: String)] {
        let items = try await cursorPages(path: "/v1/organization/projects", extra: [])
        return items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Project"
            return (id, name)
        }
    }

    /// `GET /v1/organization/projects/{id}/api_keys`, every page, active and inactive.
    public func keys(projectId: String, projectName: String) async throws -> [APIKeyInfo] {
        let encoded = projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId
        let items = try await cursorPages(path: "/v1/organization/projects/\(encoded)/api_keys",
                                          extra: [URLQueryItem(name: "status", value: "all")])
        return items.compactMap { Self.parseKey($0, projectId: projectId, projectName: projectName) }
    }

    /// `GET /v1/organization/costs` grouped by API key over `[from, to)`: cents per key (fractional), every bucket and page.
    /// The API reports `amount.value` as a plain number in dollars next to `currency: "usd"`.
    public func costByKey(from: Date, to: Date) async throws -> [String: Double] {
        let results = try await bucketResults(path: "/v1/organization/costs", from: from, to: to, limit: 31)
        var totals: [String: Double] = [:]
        for row in results {
            guard let id = row["api_key_id"] as? String,
                  let dollars = (row["amount"] as? [String: Any])?["value"] as? NSNumber, dollars.doubleValue.isFinite,
                  dollars.doubleValue >= 0 else { continue }
            totals[id, default: 0] += dollars.doubleValue * 100
        }
        return totals
    }

    /// `GET /v1/organization/usage/completions` grouped by API key: input (cached included) plus output tokens, and requests.
    /// Completions only: embeddings, images and audio have their own usage endpoints and are not counted.
    public func usageByKey(from: Date, to: Date) async throws -> [String: KeyUsage] {
        let results = try await bucketResults(path: "/v1/organization/usage/completions", from: from, to: to, limit: 31)
        var tokens: [String: Int] = [:]
        var requests: [String: Int] = [:]
        for row in results {
            guard let id = row["api_key_id"] as? String else { continue }
            func number(_ name: String) -> Int { max((row[name] as? NSNumber)?.intValue ?? 0, 0) }
            tokens[id, default: 0] += number("input_tokens") + number("output_tokens")
            requests[id, default: 0] += number("num_model_requests")
        }
        return tokens.reduce(into: [:]) { $0[$1.key] = KeyUsage(tokens: $1.value, requests: requests[$1.key]) }
    }

    /// Keys of every project with their spend and tokens. A failed key list fails the report; a failed cost call only costs the
    /// amounts (`spendUnavailable`); a failed usage call only costs the tokens.
    public func report(period: APIKeyPeriod, now: Date) async throws -> APIKeySpendReport {
        let range = period.range(now: now)
        async let cost = costResult(from: range.start, to: range.end)
        async let usage = usageResult(from: range.start, to: range.end)
        let list: [APIKeyInfo]
        do { list = try await allKeys() } catch {
            _ = await cost; _ = await usage          // never leave a child task running
            throw error
        }
        let tokens = await usage
        switch await cost {
        case .success(let spend):
            return APIKeySpendReport(keys: list, costMinorByKey: spend, refreshedAt: nil, periodStart: range.start,
                                     periodEnd: range.end, fetchedAt: now, usageByKey: tokens)
        case .failure(let error):
            return APIKeySpendReport(keys: list, costMinorByKey: [:], refreshedAt: nil, periodStart: range.start,
                                     periodEnd: range.end, fetchedAt: now, spendUnavailable: SpendUnavailable(error), usageByKey: tokens)
        }
    }

    private func allKeys() async throws -> [APIKeyInfo] {
        var keys: [APIKeyInfo] = []
        for project in try await projects().prefix(Self.maxProjects) {
            keys += try await self.keys(projectId: project.id, projectName: project.name)
        }
        return keys
    }

    private func costResult(from: Date, to: Date) async -> Result<[String: Double], AdminAPIError> {
        guard to > from else { return .success([:]) }
        do { return .success(try await costByKey(from: from, to: to)) } catch {
            return .failure(error as? AdminAPIError ?? .transport)
        }
    }

    private func usageResult(from: Date, to: Date) async -> [String: KeyUsage] {
        guard to > from else { return [:] }
        return (try? await usageByKey(from: from, to: to)) ?? [:]
    }

    // MARK: parsing

    static func parseKey(_ object: [String: Any], projectId: String, projectName: String) -> APIKeyInfo? {
        guard let id = object["id"] as? String else { return nil }
        let name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Unnamed key"
        let status: APIKeyStatus
        if let deleted = object["deleted_at"] as? NSNumber, deleted.doubleValue > 0 { status = .archived }
        else if object["status"] as? String == "active" { status = .active }
        else { status = .inactive }
        let expires = (object["expires_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        var limit: ProviderLimit?
        if let spend = object["spend_limit"] as? [String: Any], let threshold = (spend["threshold_amount"] as? NSNumber)?.intValue,
           threshold > 0 {
            let enforcing = (spend["enforcement"] as? [String: Any])?["status"] as? String == "enforcing"
            limit = ProviderLimit(thresholdMinor: threshold, enforcing: enforcing)
        }
        return APIKeyInfo(id: id, name: name, status: status, hint: APIKeyInfo.shortHint(object["redacted_value"] as? String),
                          workspaceId: projectId, workspaceName: projectName, provider: .openai, expiresAt: expires, limit: limit)
    }

    // MARK: transport

    func request(path: String, query: [URLQueryItem]) -> URLRequest? {
        guard var components = URLComponents(string: Self.baseURL + path) else { return nil }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

    private func getObject(path: String, query: [URLQueryItem]) async throws -> [String: Any] {
        guard let request = request(path: path, query: query) else { throw AdminAPIError.transport }
        let data: Data
        let response: HTTPURLResponse
        do { (data, response) = try await transport.send(request) } catch is CancellationError { throw CancellationError() } catch { throw AdminAPIError.transport }
        guard (200..<300).contains(response.statusCode) else { throw AdminAPIError.forStatus(response.statusCode) }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AdminAPIError.malformed }
        return object
    }

    /// Follows `has_more` / `last_id` (`after`). A repeated cursor or running out of pages is `malformed`.
    private func cursorPages(path: String, extra: [URLQueryItem]) async throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        var after: String?
        var seen: Set<String> = []
        for _ in 0..<Self.maxPages {
            var query = [URLQueryItem(name: "limit", value: "100")] + extra
            if let after { query.append(URLQueryItem(name: "after", value: after)) }
            let object = try await getObject(path: path, query: query)
            guard let page = object["data"] as? [[String: Any]] else { throw AdminAPIError.malformed }
            items += page
            guard object["has_more"] as? Bool == true else { return items }
            guard let last = object["last_id"] as? String, !last.isEmpty, seen.insert(last).inserted else { throw AdminAPIError.malformed }
            after = last
        }
        throw AdminAPIError.malformed
    }

    /// Every result of every daily bucket in `[from, to)`, following `next_page`.
    private func bucketResults(path: String, from: Date, to: Date, limit: Int) async throws -> [[String: Any]] {
        var results: [[String: Any]] = []
        var page: String?
        var seen: Set<String> = []
        for _ in 0..<Self.maxPages {
            var query = [
                URLQueryItem(name: "start_time", value: String(Int(from.timeIntervalSince1970))),
                URLQueryItem(name: "end_time", value: String(Int(to.timeIntervalSince1970))),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "group_by", value: "api_key_id"),
                URLQueryItem(name: "limit", value: String(limit)),
            ]
            if let page { query.append(URLQueryItem(name: "page", value: page)) }
            let object = try await getObject(path: path, query: query)
            guard let buckets = object["data"] as? [[String: Any]] else { throw AdminAPIError.malformed }
            for bucket in buckets { results += (bucket["results"] as? [[String: Any]]) ?? [] }
            guard object["has_more"] as? Bool == true else { return results }
            guard let next = object["next_page"] as? String, !next.isEmpty, seen.insert(next).inserted else { throw AdminAPIError.malformed }
            page = next
        }
        throw AdminAPIError.malformed
    }
}
