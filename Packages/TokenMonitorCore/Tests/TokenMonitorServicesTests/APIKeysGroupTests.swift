import Foundation
import Testing
import TokenMonitorFixtures
@testable import TokenMonitorServices

/// The groups' copy, order, flags and visibility (mockups/api-keys-grouped.html, variant A).
@Suite("API keys group")
struct APIKeysGroupTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)
    static let now = Fixtures.referenceNow                       // 2026-11-19T21:46:00Z
    static let demo = DemoAPIKeys.standard

    static func group(_ provider: APIKeyProvider = .anthropic, _ state: APIKeysGroup.State, budgets: [String: Int] = [:],
                      showInactive: Bool = false, showAll: Bool = false) -> APIKeysGroup {
        APIKeysGroup.make(provider: provider, state: state, budgets: budgets, showInactive: showInactive, showAll: showAll,
                          now: now, format: format)
    }

    static func claude(_ report: APIKeySpendReport) -> APIKeysGroup { group(.anthropic, .ready(report), budgets: demo.budgets) }
    static var openAI: APIKeysGroup { group(.openai, .ready(demo.openAI.report)) }

    static func info(_ id: String, status: APIKeyStatus = .active, expires: Date? = nil, limit: ProviderLimit? = nil,
                     provider: APIKeyProvider = .anthropic) -> APIKeyInfo {
        APIKeyInfo(id: id, name: id, status: status, hint: nil, workspaceId: nil, workspaceName: "Default", provider: provider, expiresAt: expires, limit: limit)
    }

    static func report(_ keys: [APIKeyInfo], _ cost: [String: Double]) -> APIKeySpendReport {
        APIKeySpendReport(keys: keys, costMinorByKey: cost, refreshedAt: nil, periodStart: now, periodEnd: now, fetchedAt: now)
    }

    // MARK: the folded line

    @Test func anthropicFoldedLineNamesCountSpendAndTheWorstFlag() {
        let group = Self.claude(Self.demo.anthropic.report)
        #expect(group.title == "API keys")
        #expect(group.summary == "15 · $107.65 this month")
        #expect(group.flag == .init(text: "● 1 not working", tone: .crit))      // PenTest (expired with spend) outranks the over-budget key
        #expect(group.hasCriticalIssue && group.folds && !group.opensSettings)
    }

    @Test func openAIFoldedLineIsOutOfFunds() {
        let group = Self.openAI
        #expect(group.summary == "2 · $28.30 this month")
        #expect(group.flag == .init(text: "● 1 out of funds", tone: .crit))
        #expect(group.hasCriticalIssue)
        #expect(group.lagNote == nil)
    }

    @Test func quietKeysShowAQuietCheck() {
        let report = Self.report([Self.info("a"), Self.info("b")], ["a": 100])
        let group = Self.claude(report)
        #expect(group.flag == .init(text: "✓ all fine", tone: .normal))
        #expect(!group.hasCriticalIssue)
        #expect(group.summary == "2 · $1.00 this month")
    }

    @Test func foldedFlagShowsTheWorstKindAndItsCount() {
        let soon = Self.now.addingTimeInterval(2 * 86_400)
        let amber = Self.report([Self.info("a", expires: soon), Self.info("b", expires: soon)], [:])
        #expect(Self.claude(amber).flag == .init(text: "● 2 expires soon", tone: .warn))
        let dead = Self.report([Self.info("a", status: .expired), Self.info("b", status: .inactive), Self.info("c", expires: soon)], ["a": 5, "b": 9])
        #expect(Self.claude(dead).flag == .init(text: "● 2 not working", tone: .crit))
    }

    // MARK: issues

    @Test func everyIssueKindWithItsRowCopy() throws {
        let all = Self.group(.anthropic, .ready(Self.demo.anthropic.report), budgets: Self.demo.budgets, showAll: true).rows
        func row(_ id: String) throws -> APIKeysGroup.Row { try #require(all.first { $0.id == "apikey_demo_\(id)" }) }
        let atlas = try row("atlas")
        #expect(atlas.right == "$1.40 over" && atlas.tone == .crit && atlas.barFraction == 1 && atlas.issue == .overBudget)
        #expect(atlas.meta == "Over budget · $61.40 of $60.00 · 2.1M tokens")
        let website = try row("website")
        #expect(website.right == "$7.85 left" && website.tone == .warn && website.issue == .nearLimit)
        #expect(website.meta == "Near limit · $42.15 of $50.00 · 1.4M tokens")
        let recipes = try row("recipes")
        #expect(recipes.right == "$20.96 left" && recipes.tone == .normal && recipes.issue == nil)
        #expect(recipes.meta == "$4.04 of $25.00 · 96K tokens")
        let trivia = try row("trivia")
        #expect(trivia.right == "$0.01" && trivia.barFraction == nil && trivia.meta == "no budget · 310 tokens")
        let audit = try row("audit")
        #expect(audit.right == "expired" && audit.tone == .crit && audit.issue == .notWorking && audit.barFraction == nil)
        #expect(audit.meta == "Expired Nov 1 · requests with it are refused")
        let puzzle = try row("puzzle")
        #expect(puzzle.right == "in 3 days" && puzzle.tone == .warn && puzzle.issue == .expiresSoon)
        #expect(puzzle.meta == "Expires Nov 22 · make a new key before then")
    }

    @Test func openAIOutOfFundsAndItsOwnLimit() throws {
        let rows = Self.group(.openai, .ready(Self.demo.openAI.report)).rows
        let notes = try #require(rows.first)
        #expect(notes.name == "notes-reader" && notes.issue == .outOfFunds && notes.tone == .crit)
        #expect(notes.right == "$0.00 left")
        #expect(notes.meta == "Out of funds · hit its $20 OpenAI limit, blocked until Dec 1")
        let scraper = try #require(rows.last)
        #expect(scraper.right == "$41.70 left" && scraper.meta == "$8.30 of $50.00 · 880K tokens" && scraper.issue == nil)
    }

    @Test func enforcingBelowTheLimitIsNotOutOfFunds() {
        let key = Self.info("k", limit: ProviderLimit(thresholdMinor: 2000, enforcing: true), provider: .openai)
        #expect(APIKeysGroup.Judged(key: key, spent: 1999, budget: nil, now: Self.now).issue == .nearLimit)
        #expect(APIKeysGroup.Judged(key: key, spent: 2000, budget: nil, now: Self.now).issue == .outOfFunds)
        let soft = Self.info("k", limit: ProviderLimit(thresholdMinor: 2000, enforcing: false), provider: .openai)
        #expect(APIKeysGroup.Judged(key: soft, spent: 2500, budget: nil, now: Self.now).issue == .overBudget)
    }

    @Test func aUserBudgetAppliesToOpenAIKeysWithoutTheirOwnLimit() {
        let plain = Self.info("k", provider: .openai)
        #expect(APIKeysGroup.Judged(key: plain, spent: 7000, budget: 5000, now: Self.now).issue == .overBudget)
        let limited = Self.info("k", limit: ProviderLimit(thresholdMinor: 100_000, enforcing: false), provider: .openai)
        #expect(APIKeysGroup.Judged(key: limited, spent: 7000, budget: 5000, now: Self.now).issue == nil)   // its own limit wins
    }

    @Test func longDeadKeysStayQuietAndNearLimitStartsAtEightyPercent() {
        #expect(APIKeysGroup.Judged(key: Self.info("k", status: .expired), spent: 0, budget: nil, now: Self.now).issue == nil)
        #expect(APIKeysGroup.Judged(key: Self.info("k", status: .archived), spent: 0.5, budget: nil, now: Self.now).issue == .notWorking)
        #expect(APIKeysGroup.Judged(key: Self.info("k"), spent: 7999, budget: 10_000, now: Self.now).issue == nil)
        #expect(APIKeysGroup.Judged(key: Self.info("k"), spent: 8000, budget: 10_000, now: Self.now).issue == .nearLimit)
        #expect(APIKeysGroup.Judged(key: Self.info("k"), spent: 10_000, budget: 10_000, now: Self.now).issue == .nearLimit)
        #expect(APIKeysGroup.Judged(key: Self.info("k"), spent: 10_001, budget: 10_000, now: Self.now).issue == .overBudget)
    }

    @Test func expiryWindowIsSevenDaysAndAPastExpiryOnAnActiveKeyIsDead() {
        let edge = Self.now.addingTimeInterval(7 * 86_400)
        #expect(APIKeysGroup.Judged(key: Self.info("k", expires: edge), spent: 0, budget: nil, now: Self.now).issue == .expiresSoon)
        #expect(APIKeysGroup.Judged(key: Self.info("k", expires: edge.addingTimeInterval(1)), spent: 0, budget: nil, now: Self.now).issue == nil)
        let lapsed = Self.info("k", expires: Self.now.addingTimeInterval(-3600), provider: .openai)
        #expect(APIKeysGroup.Judged(key: lapsed, spent: 3, budget: nil, now: Self.now).issue == .notWorking)
        #expect(APIKeysGroup.Judged(key: lapsed, spent: 0, budget: nil, now: Self.now).issue == nil)
    }

    // MARK: the opened list

    @Test func problemsSortFirstThenAmberThenBySpend() {
        let rows = Self.group(.anthropic, .ready(Self.demo.anthropic.report), budgets: Self.demo.budgets, showAll: true).rows
        #expect(rows.prefix(4).map(\.issue) == [.notWorking, .overBudget, .nearLimit, .expiresSoon])
        #expect(rows.dropFirst(4).first?.name == "recipe-bot")           // the most spent among the quiet keys
        #expect(rows.count == 15)
    }

    @Test func fiveRowsThenShowAllExpandsInPlace() {
        let folded = Self.group(.anthropic, .ready(Self.demo.anthropic.report), budgets: Self.demo.budgets)
        #expect(folded.rows.count == 5 && folded.toggle == "Show all 15 keys")
        let all = Self.group(.anthropic, .ready(Self.demo.anthropic.report), budgets: Self.demo.budgets, showAll: true)
        #expect(all.rows.count == 15 && all.toggle == "Show fewer")
        #expect(folded.lagNote == "Anthropic costs run ~4 h behind")
        #expect(Self.openAI.toggle == nil)
    }

    @Test func inactiveKeysAreHiddenUnlessAsked() {
        let report = Self.report([Self.info("live"), Self.info("off", status: .inactive), Self.info("dead", status: .expired)], ["dead": 50])
        let hidden = Self.group(.anthropic, .ready(report))
        #expect(Set(hidden.rows.map(\.id)) == ["live", "dead"])              // a dead key with spend still nags
        let shown = Self.group(.anthropic, .ready(report), showInactive: true)
        #expect(shown.rows.count == 3)
    }

    @Test func tokenText() {
        #expect(APIKeysGroup.tokenText(0) == "0 tokens" && APIKeysGroup.tokenText(1) == "1 token" && APIKeysGroup.tokenText(310) == "310 tokens")
        #expect(APIKeysGroup.tokenText(1_500) == "1.5K tokens" && APIKeysGroup.tokenText(96_000) == "96K tokens")
        #expect(APIKeysGroup.tokenText(999_700) == "1M tokens" && APIKeysGroup.tokenText(2_100_000) == "2.1M tokens")
        #expect(APIKeysGroup.tokenText(15_000_000) == "15M tokens")
    }

    // MARK: group states

    @Test func staleKeepsRowsAndSaysWhen() {
        let group = Self.group(.anthropic, .stale(Self.demo.anthropic.report, .failed))
        #expect(group.summary == "15 · as of 1:46 pm")
        #expect(group.staleNote == "The last update failed. Showing the numbers from 1:46 pm.")
        let quiet = Self.group(.anthropic, .stale(Self.report([Self.info("a")], [:]), .throttled))
        #expect(quiet.flag == .init(text: "● couldn't update", tone: .warn))
        #expect(!quiet.hasCriticalIssue)
    }

    @Test func messageStates() {
        let rejected = Self.group(.anthropic, .rejected)
        #expect(rejected.summary == "Anthropic refused the connection key" && rejected.flag == .init(text: "● fix in Settings", tone: .crit))
        #expect(rejected.hasCriticalIssue && rejected.opensSettings && !rejected.folds)
        #expect(Self.group(.openai, .rejected).summary == "OpenAI refused the connection key")
        let loading = Self.group(.openai, .loading)
        #expect(loading.summary == "Loading keys…" && loading.flag == nil && !loading.folds)
        let failed = Self.group(.anthropic, .unavailable(.failed))
        #expect(failed.flag == .init(text: "● couldn't update", tone: .warn) && failed.opensSettings)
        let none = Self.group(.openai, .notConnected)
        #expect(none.connectText == "No OpenAI keys connected" && none.connectButton == "Connect in Settings ›")
        #expect(Self.group(.anthropic, .notConnected).connectText == "No Anthropic keys connected")
    }

    @Test func spendUnavailableStillListsKeys() {
        let report = APIKeySpendReport(keys: [Self.info("a")], costMinorByKey: [:], refreshedAt: nil, periodStart: Self.now, periodEnd: Self.now,
                                       fetchedAt: Self.now, spendUnavailable: .rejected)
        let group = Self.group(.anthropic, .ready(report))
        #expect(group.summary == "1 · spend unavailable" && group.flag?.tone == .warn)
        #expect(group.rows.first?.meta == "spend unavailable")
        #expect(group.lagNote == nil)
    }

    // MARK: visibility

    @Test func placementFollowsTheSwitchTheHideSettingAndConnection() {
        let ready = APIKeysGroup.State.ready(Self.demo.anthropic.report)
        #expect(APIKeysGroup.placement(enabled: true, visibleInPopover: true, state: ready) == .group)
        #expect(APIKeysGroup.placement(enabled: true, visibleInPopover: true, state: .notConnected) == .connect)
        #expect(APIKeysGroup.placement(enabled: true, visibleInPopover: true, state: .rejected) == .group)
        #expect(APIKeysGroup.placement(enabled: true, visibleInPopover: false, state: ready) == .hidden)
        #expect(APIKeysGroup.placement(enabled: true, visibleInPopover: false, state: .notConnected) == .hidden)   // no "not connected" rows either
        #expect(APIKeysGroup.placement(enabled: false, visibleInPopover: true, state: ready) == .hidden)
        #expect(APIKeysGroup.placement(enabled: false, visibleInPopover: true, state: .notConnected) == .hidden)
    }

    @Test func demoHoldsFifteenAndTwoKeys() {
        #expect(Self.demo.anthropic.report.keys.count == 15 && Self.demo.openAI.report.keys.count == 2)
        #expect(Self.demo.opened.anthropicExpanded && !Self.demo.anthropicExpanded)
        #expect(DemoScenario.named("api-keys-open")?.demoAPIKeys?.anthropicExpanded == true)
        #expect(DemoScenario.named("api-keys")?.demoCodex != nil)
        #expect(DemoScenario.named("api-keys")?.snapshotSurfaces == [.popover, .settings])
    }
}

@Suite("API keys settings copy")
struct APIKeysSettingsCopyTests {
    @Test func stepsAndRefusalsMatchTheMockup() {
        #expect(APIKeysSettingsCopy.steps(.anthropic).count == 3 && APIKeysSettingsCopy.steps(.openai).count == 2)
        #expect(APIKeysSettingsCopy.steps(.anthropic)[1] == "Scope: Organization (not “Default workspace”)")
        #expect(AdminAPIError.rejected.message(for: .anthropic) == "That key belongs to one workspace, so it can't see your other keys. Make a key with Scope: Organization and paste that one.")
        #expect(AdminAPIError.rejected.message(for: .openai) == "OpenAI refused this key. It needs an Admin key (sk-admin-…); project keys can't see usage.")
        #expect(APIKeysSettingsCopy.openURL(.anthropic).absoluteString == "https://platform.claude.com/keys/api-keys")
        #expect(APIKeysSettingsCopy.openURL(.openai).absoluteString == "https://platform.openai.com/settings/organization/admin-keys")
        #expect(APIKeysSettingsCopy.placeholder(.openai) == "sk-admin-…")
        #expect(APIKeysSettingsCopy.connected(keys: 15) == "Connected · 15 keys found" && APIKeysSettingsCopy.connected(keys: 1) == "Connected · 1 key found")
        #expect(APIKeysSettingsCopy.ownLimit(2000) == "OpenAI limit $20")
        #expect(APIKeysSettingsCopy.visibleCaption == "Turn off to hide the API key groups for now. Keys, budgets and connections stay saved.")
    }
}
