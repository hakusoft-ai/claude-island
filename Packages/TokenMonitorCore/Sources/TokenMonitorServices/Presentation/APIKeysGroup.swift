import Foundation
import TokenMonitorCore

/// Everything one provider's "API keys" group in the popover draws (mockups/api-keys-grouped.html, variant A), as plain
/// values so the copy, the order, the flags and the tones are asserted by tests. The view only lays these out.
public struct APIKeysGroup: Equatable, Sendable {
    public enum StaleReason: Equatable, Sendable {
        case throttled, failed
        /// The provider said no to the request (400, 404, 405, 422): not retried on its own.
        case unsupported(Int)
        /// A 5xx reply.
        case server(Int)
    }

    public enum State: Equatable, Sendable {
        case notConnected
        case loading
        case rejected
        case ready(APIKeySpendReport)
        /// The last update failed; the report is the last good one.
        case stale(APIKeySpendReport, StaleReason)
        /// The first update failed, so there is no report to keep showing.
        case unavailable(StaleReason)
    }

    public enum Tone: Equatable, Sendable { case normal, warn, crit }

    /// What can be wrong with a key, worst first. The first three are red, the last two amber.
    public enum Issue: Int, Comparable, Sendable, CaseIterable {
        case outOfFunds, notWorking, overBudget, nearLimit, expiresSoon

        public static func < (a: Issue, b: Issue) -> Bool { a.rawValue < b.rawValue }

        public var tone: Tone { rawValue <= Issue.overBudget.rawValue ? .crit : .warn }
        /// The tail of the folded flag: "● 2 not working".
        public var phrase: String {
            switch self {
            case .outOfFunds: return "out of funds"
            case .notWorking: return "not working"
            case .overBudget: return "over budget"
            case .nearLimit: return "near limit"
            case .expiresSoon: return "expires soon"
            }
        }
    }

    /// The pill on the right of the header: "● 1 out of funds", "✓ all fine", "● couldn't update".
    public struct Flag: Equatable, Sendable {
        public let text: String
        /// `.normal` is the quiet green check.
        public let tone: Tone
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let hint: String?
        public let workspace: String
        /// "$1.40 over", "$7.85 left", "$0.01", "expired", "in 3 days".
        public let right: String
        /// "Over budget · $61.40 of $60.00 · 2.1M tokens", "no budget · 310 tokens".
        public let meta: String
        /// 0...1 of the limit or budget used; nil without one (and for keys that are not working).
        public let barFraction: Double?
        public let tone: Tone
        public let issue: Issue?
        public let isInactive: Bool
        public let spoken: String
    }

    /// Where a group goes in the popover.
    public enum Placement: Equatable, Sendable {
        case hidden
        /// The folding group.
        case group
        /// The dashed "No Anthropic keys connected · Connect in Settings ›" row.
        case connect
    }

    public var title: String { "API keys" }
    /// "15 · $107.60 this month", "15 · as of 9:42 am", "Anthropic refused the connection key", "Loading keys…".
    public let summary: String
    /// nil while loading.
    public let flag: Flag?
    /// A red flag exists: the group's border turns red.
    public let hasCriticalIssue: Bool
    /// The header folds and unfolds the list. False for the message states, where a click opens Settings instead.
    public let folds: Bool
    /// Clicking the header opens Settings (a refused key, a first failure).
    public let opensSettings: Bool
    /// Shown only when unfolded.
    public let rows: [Row]
    /// "Show all 15 keys" / "Show fewer"; only with more than five keys.
    public let toggle: String?
    /// "Anthropic costs run ~4 h behind"; only for Anthropic with a report.
    public let lagNote: String?
    public let emptyText: String?
    /// "Spend unavailable: …"; only when the cost call failed.
    public let spendNote: String?
    /// "The last update failed. …"; only on the stale state.
    public let staleNote: String?
    /// The not-connected row: "No Anthropic keys connected" and its button.
    public let connectText: String?
    public let connectButton: String?
    public let spoken: String

    public static let collapsedRows = 5
    public static let connectButtonText = "Connect in Settings ›"

    // MARK: visibility

    /// Whether a group is drawn at all: nothing unless the feature is on and the user has not hidden it from the popover; a
    /// provider that was never connected gets only the "connect" row.
    public static func placement(enabled: Bool, visibleInPopover: Bool, state: State) -> Placement {
        guard enabled, visibleInPopover else { return .hidden }
        if case .notConnected = state { return .connect }
        return .group
    }

    // MARK: make

    public static func make(provider: APIKeyProvider, state: State, budgets: [String: Int], period: APIKeyPeriod = .calendarMonth,
                            showInactive: Bool, showAll: Bool, now: Date, format: UsageFormat = UsageFormat(),
                            locale: Locale = Locale(identifier: "en_US")) -> APIKeysGroup {
        let name = provider.name
        switch state {
        case .notConnected:
            return message(summary: "", flag: nil, connect: "No \(name) keys connected", spoken: "No \(name) keys connected. Connect in Settings.")
        case .loading:
            return message(summary: "Loading keys…", flag: nil, spoken: "API keys. Loading keys.")
        case .rejected:
            return message(summary: "\(name) refused the connection key", flag: Flag(text: "● fix in Settings", tone: .crit),
                           critical: true, opensSettings: true, spoken: "API keys. \(name) refused the connection key. Fix it in Settings.")
        case .unavailable:
            return message(summary: "Couldn't load keys", flag: Flag(text: "● couldn't update", tone: .warn), opensSettings: true,
                           spoken: "API keys. Couldn't load keys.")
        case .ready(let report):
            return list(provider, report, stale: nil, budgets: budgets, period: period, showInactive: showInactive, showAll: showAll,
                        now: now, format: format, locale: locale)
        case .stale(let report, let reason):
            return list(provider, report, stale: reason, budgets: budgets, period: period, showInactive: showInactive, showAll: showAll,
                        now: now, format: format, locale: locale)
        }
    }

    private static func message(summary: String, flag: Flag?, critical: Bool = false, opensSettings: Bool = false, connect: String? = nil,
                                spoken: String) -> APIKeysGroup {
        APIKeysGroup(summary: summary, flag: flag, hasCriticalIssue: critical, folds: false, opensSettings: opensSettings, rows: [],
                     toggle: nil, lagNote: nil, emptyText: nil, spendNote: nil, staleNote: nil, connectText: connect,
                     connectButton: connect == nil ? nil : connectButtonText, spoken: spoken)
    }

    // MARK: the list

    private static func list(_ provider: APIKeyProvider, _ report: APIKeySpendReport, stale: StaleReason?, budgets: [String: Int],
                             period: APIKeyPeriod, showInactive: Bool, showAll: Bool, now: Date, format: UsageFormat,
                             locale: Locale) -> APIKeysGroup {
        let wording = Wording(period: period)
        let spendKnown = report.spendUnavailable == nil
        // Every key is judged, shown or not, so the folded flag never disagrees with the opened list.
        let judged = report.keys.map { key in
            Judged(key: key, spent: spendKnown ? (report.costMinorByKey[key.id] ?? 0) : nil, budget: budgets[key.id], now: now)
        }
        let visible = judged.filter { showInactive || $0.effectiveStatus(now).isActive || $0.issue == .notWorking }
        let ordered = sorted(visible, spend: report.costMinorByKey)
        let rows = ordered.map { row(for: $0, report: report, wording: wording, now: now, locale: locale, spendKnown: spendKnown) }
        let shown = showAll ? rows : Array(rows.prefix(collapsedRows))
        let totalMinor = report.keys.reduce(0.0) { $0 + (report.costMinorByKey[$1.id] ?? 0) }

        let worst = judged.compactMap(\.issue).min()
        let issueFlag = worst.map { kind in
            Flag(text: "● \(judged.filter { $0.issue == kind }.count) \(kind.phrase)", tone: kind.tone)
        }
        let flag: Flag
        let summary: String
        if stale != nil {
            summary = "\(visible.count) · as of \(format.clock(report.fetchedAt))"
            flag = issueFlag.flatMap { $0.tone == .crit ? $0 : nil } ?? Flag(text: "● couldn't update", tone: .warn)
        } else {
            summary = spendKnown ? "\(visible.count) · \(money(totalMinor, locale: locale)) \(wording.span)" : "\(visible.count) · spend unavailable"
            flag = issueFlag ?? (spendKnown ? Flag(text: "✓ all fine", tone: .normal) : Flag(text: "● spend unavailable", tone: .warn))
        }
        let critical = worst.map { $0.tone == .crit } ?? false
        let staleNote = stale.map { reason -> String in
            let when = format.clock(report.fetchedAt)
            switch reason {
            case .throttled: return "\(provider.name) asked us to slow down. Showing the numbers from \(when)."
            case .failed: return "The last update failed. Showing the numbers from \(when)."
            case .unsupported(let code): return "\(AdminAPIError.unsupported(code).message(for: provider)) Showing the numbers from \(when)."
            case .server(let code): return "\(provider.name) had a problem (HTTP \(code)). Showing the numbers from \(when)."
            }
        }
        let spendNote = report.spendUnavailable.map { "Spend unavailable: \($0.reason)" }
        return APIKeysGroup(
            summary: summary, flag: flag, hasCriticalIssue: critical, folds: true, opensSettings: false, rows: shown,
            toggle: rows.count > collapsedRows ? (showAll ? "Show fewer" : "Show all \(rows.count) keys") : nil,
            lagNote: provider == .anthropic && spendKnown ? "Anthropic costs run ~4 h behind" : nil,
            emptyText: rows.isEmpty ? "No API keys found." : nil, spendNote: spendNote, staleNote: staleNote,
            connectText: nil, connectButton: nil,
            spoken: "API keys, \(summary). \(flag.text.replacingOccurrences(of: "●", with: "").replacingOccurrences(of: "✓", with: "").trimmingCharacters(in: .whitespaces))")
    }

    // MARK: judging a key

    /// A key with its spend, its limit or budget and the one thing wrong with it, if anything.
    struct Judged {
        let key: APIKeyInfo
        /// Cents; nil when the cost call failed (spend unknown, not zero).
        let spent: Double?
        /// The limit the bar and the flags measure against: OpenAI's own, else the user's budget. Cents.
        let limitMinor: Double?
        let issue: Issue?

        init(key: APIKeyInfo, spent: Double?, budget: Int?, now: Date) {
            self.key = key
            self.spent = spent
            let own = key.limit.map { Double($0.thresholdMinor) }
            let mine = budget.flatMap { $0 > 0 ? Double($0) : nil }
            limitMinor = own ?? mine
            issue = Self.issue(key: key, spent: spent, limit: own ?? mine, now: now)
        }

        func effectiveStatus(_ now: Date) -> APIKeyStatus { Self.effectiveStatus(key, now) }

        /// An "active" key whose expiry has passed is expired (OpenAI reports no expired status).
        static func effectiveStatus(_ key: APIKeyInfo, _ now: Date) -> APIKeyStatus {
            if key.status == .active, let expires = key.expiresAt, expires <= now { return .expired }
            return key.status
        }

        static func issue(key: APIKeyInfo, spent: Double?, limit: Double?, now: Date) -> Issue? {
            let status = effectiveStatus(key, now)
            if let spent {
                if let own = key.limit, own.enforcing, spent >= Double(own.thresholdMinor) { return .outOfFunds }
                // Long-dead keys stay quiet: only a key that was still in use this period nags.
                if !status.isActive, spent > 0 { return .notWorking }
                if status.isActive, let limit {
                    if spent > limit { return .overBudget }
                    if spent >= limit * 0.8 { return .nearLimit }
                }
            }
            if status.isActive, let expires = key.expiresAt, expires > now, expires.timeIntervalSince(now) <= 7 * 86_400 { return .expiresSoon }
            return nil
        }
    }

    /// Problems first (red, amber), then active keys, then the most spent, then by name so the order never flickers.
    static func sorted(_ keys: [Judged], spend: [String: Double]) -> [Judged] {
        func rank(_ item: Judged) -> Int {
            guard let issue = item.issue else { return 2 }
            return issue.tone == .crit ? 0 : 1
        }
        return keys.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if let x = a.issue, let y = b.issue, x != y { return x < y }
            let (sa, sb) = (spend[a.key.id] ?? 0, spend[b.key.id] ?? 0)
            if sa != sb { return sa > sb }
            let order = a.key.name.localizedCaseInsensitiveCompare(b.key.name)
            return order == .orderedSame ? a.key.id < b.key.id : order == .orderedAscending
        }
    }

    // MARK: rows

    private static func row(for item: Judged, report: APIKeySpendReport, wording: Wording, now: Date, locale: Locale,
                            spendKnown: Bool) -> Row {
        let key = item.key
        let status = item.effectiveStatus(now)
        let tokens = report.usageByKey[key.id].map { tokenText($0.tokens) }
        let tail = tokens.map { " · \($0)" } ?? ""
        func make(right: String, meta: String, bar: Double? = nil, tone: Tone = .normal, spoken: String) -> Row {
            Row(id: key.id, name: key.name, hint: key.hint, workspace: key.workspaceName, right: right, meta: meta, barFraction: bar,
                tone: tone, issue: item.issue, isInactive: !status.isActive, spoken: "\(key.name), \(spoken)")
        }
        func expiring(bar: Double?) -> Row {
            let expires = key.expiresAt ?? now
            let days = max(Int((expires.timeIntervalSince(now) / 86_400).rounded(.up)), 0)
            let right = days == 0 ? "today" : (days == 1 ? "tomorrow" : "in \(days) days")
            return make(right: right, meta: "Expires \(dayText(expires)) · make a new key before then", bar: bar, tone: .warn,
                        spoken: "expires \(right)")
        }
        guard let spent = item.spent else {
            if item.issue == .expiresSoon { return expiring(bar: nil) }
            return make(right: status.isActive ? "—" : "inactive", meta: "spend unavailable", spoken: "spend unavailable")
        }
        let limit = item.limitMinor
        let used = limit.map { spent / $0 }
        switch item.issue {
        case .outOfFunds:
            let cap = key.limit.map { wholeDollars(Double($0.thresholdMinor), locale: locale) } ?? ""
            return make(right: "$0.00 left", meta: "Out of funds · hit its \(cap) OpenAI limit, blocked until \(dayText(nextMonthStart(now)))",
                        bar: 1, tone: .crit, spoken: "out of funds, hit its \(cap) limit")
        case .notWorking:
            let label = status == .expired ? "Expired" : (status == .archived ? "Deleted" : "Turned off")
            let date = status == .expired ? key.expiresAt.map { " \(dayText($0))" } ?? "" : ""
            return make(right: status == .expired ? "expired" : (status == .archived ? "deleted" : "turned off"),
                        meta: "\(label)\(date) · requests with it are refused", tone: .crit, spoken: "\(label.lowercased()), requests with it are refused")
        case .overBudget:
            let limit = limit ?? 0
            let word = key.limit == nil ? "Over budget" : "Over limit"
            return make(right: "\(money(spent - limit, locale: locale)) over",
                        meta: "\(word) · \(money(spent, locale: locale)) of \(money(limit, locale: locale))\(tail)", bar: 1, tone: .crit,
                        spoken: "\(spokenMoney(spent - limit)) over \(key.limit == nil ? "budget" : "limit") of \(spokenMoney(limit))")
        case .nearLimit:
            let limit = limit ?? 0
            return make(right: "\(money(limit - spent, locale: locale)) left",
                        meta: "Near limit · \(money(spent, locale: locale)) of \(money(limit, locale: locale))\(tail)",
                        bar: min(used ?? 0, 1), tone: .warn, spoken: "near limit, \(spokenMoney(limit - spent)) left of \(spokenMoney(limit))")
        case .expiresSoon:
            return expiring(bar: used.map { min($0, 1) })
        case nil: break
        }
        if !status.isActive {
            let meta = spent > 0 ? "\(money(spent, locale: locale)) spent \(wording.when)" : "No spend \(wording.when)"
            return make(right: status == .expired ? "expired" : "inactive", meta: meta, spoken: "inactive")
        }
        guard let limit, let used else {
            return make(right: money(spent, locale: locale), meta: "no budget\(tail)", spoken: "\(spokenMoney(spent)) spent, no budget set")
        }
        return make(right: "\(money(limit - spent, locale: locale)) left",
                    meta: "\(money(spent, locale: locale)) of \(money(limit, locale: locale))\(tail)", bar: min(used, 1),
                    spoken: "\(spokenMoney(limit - spent)) left of \(spokenMoney(limit))")
    }

    // MARK: wording, dates and money

    private struct Wording {
        /// "this month" / "in the last 30 days"
        let when: String
        /// "this month" / "last 30 days": after the total in the folded line.
        let span: String

        init(period: APIKeyPeriod) {
            switch period {
            case .calendarMonth: (when, span) = ("this month", "this month")
            case .last30Days: (when, span) = ("in the last 30 days", "last 30 days")
            }
        }
    }

    private static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = APIKeyPeriod.utc
        formatter.timeZone = TimeZone(identifier: "UTC")     // dates are the providers' (UTC) dates
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "MMM d"
        return formatter
    }

    /// "Dec 7"
    public static func dayText(_ date: Date) -> String { dayFormatter().string(from: date) }

    /// 00:00 UTC on the 1st of next month: when a monthly limit lifts.
    static func nextMonthStart(_ now: Date) -> Date {
        APIKeyPeriod.utc.dateInterval(of: .month, for: now)?.end ?? now
    }

    /// "2.1M tokens", "96K tokens", "310 tokens", "1 token".
    public static func tokenText(_ count: Int) -> String {
        let n = max(count, 0)
        func trimmed(_ value: Double, _ unit: String) -> String {
            let text = String(format: "%.1f", value)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit
        }
        let body: String
        switch n {
        case 0..<1_000: body = "\(n)"
        case 1_000..<10_000: body = trimmed(Double(n) / 1_000, "K")
        case 10_000..<999_500: body = "\(Int((Double(n) / 1_000).rounded()))K"
        case 999_500..<10_000_000: body = trimmed(Double(n) / 1_000_000, "M")
        case 10_000_000..<999_500_000: body = "\(Int((Double(n) / 1_000_000).rounded()))M"
        default: body = trimmed(Double(n) / 1_000_000_000, "B")
        }
        return "\(body) token" + (n == 1 ? "" : "s")
    }

    /// "$364.45": USD, two decimals. `minor` is in cents.
    public static func money(_ minor: Double, locale: Locale) -> String {
        let value = (minor.isFinite ? minor : 0) / 100
        let style = Decimal.FormatStyle.Currency(code: "USD", locale: locale)
        return Decimal((value * 100).rounded() / 100).formatted(style.precision(.fractionLength(2)))
    }

    /// "$20" for a whole-dollar limit, "$20.50" otherwise.
    static func wholeDollars(_ minor: Double, locale: Locale) -> String {
        let cents = Int(minor.rounded())
        return cents % 100 == 0 ? "$\(cents / 100)" : money(minor, locale: locale)
    }

    /// "115 dollars 80", "300 dollars", "0 dollars 5": the way VoiceOver should say an amount.
    public static func spokenMoney(_ minor: Double) -> String {
        let cents = Int((minor.isFinite ? max(minor, 0) : 0).rounded())
        let dollars = cents / 100, rest = cents % 100
        let unit = dollars == 1 ? "dollar" : "dollars"
        return rest == 0 ? "\(dollars) \(unit)" : "\(dollars) \(unit) \(rest)"
    }
}
