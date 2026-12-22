import Foundation
import TokenMonitorCore
import TokenMonitorFixtures

/// The fake organizations behind the `api-keys` demo scenarios (mockups/api-keys-grouped.html): no network, no Keychain.
public struct DemoAPIKeys: Sendable {
    /// One provider's connection: a made-up key in the real shape (so Settings shows a masked "stored" key) and its report.
    public struct Connection: Sendable {
        public let report: APIKeySpendReport
        public let organizationName: String?
        public let adminKey: String
    }

    public let anthropic: Connection
    public let openAI: Connection
    public let budgets: [String: Int]
    /// Whether the Anthropic group starts unfolded (the `api-keys-open` scenario).
    public var anthropicExpanded = false

    public var opened: DemoAPIKeys {
        var copy = self
        copy.anthropicExpanded = true
        return copy
    }

    public static let standard: DemoAPIKeys = {
        let now = Fixtures.referenceNow
        let day: TimeInterval = 86_400
        func claude(_ id: String, _ name: String, _ hint: String, _ workspace: String = "Default", status: APIKeyStatus = .active,
                    expires: Date? = nil) -> APIKeyInfo {
            APIKeyInfo(id: "apikey_demo_\(id)", name: name, status: status, hint: hint, workspaceId: "wrkspc_demo_\(workspace)",
                       workspaceName: workspace, expiresAt: expires)
        }
        let quiet = [("api", "Docs search", "…Q1AA"), ("ci", "CI runner", "…m3AA"), ("stg", "Staging", "…Rr0c"), ("lap", "Claude Code (laptop)", "…bE4x"),
                     ("bat", "Batch jobs", "…7fTn"), ("eval", "Eval harness", "…c9AA"), ("play", "Playground", "…pLAA"),
                     ("bot", "Support bot", "…bTAA"), ("old", "Old prototype", "…9vLm")]
        let keys = [
            claude("atlas", "atlas-2026-10", "…Hq7e"), claude("website", "northwind.studio", "…Lm2t"), claude("recipes", "recipe-bot", "…Vd8k"),
            claude("trivia", "Trivia night", "…Ra3w"),
            claude("audit", "Security audit", "…Gx5n", status: .expired, expires: AdminAPIClient.date("2026-11-01T00:00:00Z")),
            claude("puzzle", "Puzzle prototype", "…Ke9s", expires: now.addingTimeInterval(3 * day)),
        ] + quiet.map { claude($0.0, $0.1, $0.2) }
        let range = APIKeyPeriod.calendarMonth.range(now: now)
        let anthropic = APIKeySpendReport(
            keys: keys,
            costMinorByKey: ["apikey_demo_atlas": 6_140, "apikey_demo_website": 4_215, "apikey_demo_recipes": 404,
                             "apikey_demo_trivia": 1, "apikey_demo_audit": 5],
            refreshedAt: now.addingTimeInterval(-3.5 * 3600), periodStart: range.start, periodEnd: range.end, fetchedAt: now,
            usageByKey: ["apikey_demo_atlas": KeyUsage(tokens: 2_100_000, requests: 1_840), "apikey_demo_website": KeyUsage(tokens: 1_400_000, requests: 960),
                         "apikey_demo_recipes": KeyUsage(tokens: 96_000, requests: 120), "apikey_demo_trivia": KeyUsage(tokens: 310, requests: 2),
                         "apikey_demo_audit": KeyUsage(tokens: 4_800, requests: 9)])

        func openai(_ id: String, _ name: String, _ hint: String, limit: ProviderLimit?) -> APIKeyInfo {
            APIKeyInfo(id: "key_demo_\(id)", name: name, status: .active, hint: hint, workspaceId: "proj_demo", workspaceName: "Default project",
                       provider: .openai, limit: limit)
        }
        let openAI = APIKeySpendReport(
            keys: [openai("notes", "notes-reader", "…Tz4p", limit: ProviderLimit(thresholdMinor: 2_000, enforcing: true)),
                   openai("scraper", "scraper-batch", "…k2Lm", limit: ProviderLimit(thresholdMinor: 5_000, enforcing: false))],
            costMinorByKey: ["key_demo_notes": 2_000, "key_demo_scraper": 830],
            refreshedAt: nil, periodStart: range.start, periodEnd: range.end, fetchedAt: now,
            usageByKey: ["key_demo_notes": KeyUsage(tokens: 6_300_000, requests: 4_100), "key_demo_scraper": KeyUsage(tokens: 880_000, requests: 530)])
        return DemoAPIKeys(
            anthropic: Connection(report: anthropic, organizationName: "Northwind Studio", adminKey: "sk-ant-api03-DEMO-not-a-real-key-v7Qa"),
            openAI: Connection(report: openAI, organizationName: nil, adminKey: "sk-admin-DEMO-not-a-real-key-Zk4"),
            budgets: ["apikey_demo_atlas": 6_000, "apikey_demo_website": 5_000, "apikey_demo_recipes": 2_500])
    }()
}
