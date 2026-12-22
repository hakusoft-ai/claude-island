import Foundation

/// Which company's keys a list, a report or a group belongs to.
public enum APIKeyProvider: String, Codable, Sendable, CaseIterable {
    case anthropic, openai

    public var name: String { self == .anthropic ? "Anthropic" : "OpenAI" }
}

/// An OpenAI project key's own monthly hard limit (`spend_limit`): cents, and whether OpenAI is blocking requests right now.
public struct ProviderLimit: Codable, Sendable, Equatable {
    public let thresholdMinor: Int
    public let enforcing: Bool

    public init(thresholdMinor: Int, enforcing: Bool) { self.thresholdMinor = thresholdMinor; self.enforcing = enforcing }
}

/// What a key used in the period: tokens (input and output, cached included) and, when the API says, requests.
public struct KeyUsage: Codable, Sendable, Equatable {
    public let tokens: Int
    public let requests: Int?

    public init(tokens: Int, requests: Int? = nil) { self.tokens = tokens; self.requests = requests }
}

public enum APIKeyStatus: String, Codable, Sendable, Equatable {
    case active, inactive, expired, archived

    /// An unknown or missing status counts as inactive: better to hide a key than to show a dead one as live.
    public init(raw: String?) { self = raw.flatMap(Self.init(rawValue:)) ?? .inactive }

    public var isActive: Bool { self == .active }
}

public struct APIKeyInfo: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let status: APIKeyStatus
    /// "…igAA": the last four visible characters of Anthropic's partial key hint; nil when it gave none.
    public let hint: String?
    public let workspaceId: String?
    /// The workspace (Anthropic) or project (OpenAI) the key belongs to.
    public let workspaceName: String
    public let provider: APIKeyProvider
    /// When the key stops working, if it has an expiry date.
    public let expiresAt: Date?
    /// OpenAI only: the key's own spend limit.
    public let limit: ProviderLimit?

    public init(id: String, name: String, status: APIKeyStatus, hint: String?, workspaceId: String?, workspaceName: String,
                provider: APIKeyProvider = .anthropic, expiresAt: Date? = nil, limit: ProviderLimit? = nil) {
        self.id = id; self.name = name; self.status = status; self.hint = hint
        self.workspaceId = workspaceId; self.workspaceName = workspaceName
        self.provider = provider; self.expiresAt = expiresAt; self.limit = limit
    }

    func with(workspaceName: String) -> APIKeyInfo {
        APIKeyInfo(id: id, name: name, status: status, hint: hint, workspaceId: workspaceId, workspaceName: workspaceName,
                   provider: provider, expiresAt: expiresAt, limit: limit)
    }

    /// "sk-ant-api03-R2D...igAA" becomes "…igAA".
    static func shortHint(_ hint: String?) -> String? {
        guard let hint else { return nil }
        let trimmed = hint.trimmingCharacters(in: .whitespaces)
        let tail = trimmed.suffix(4)
        return tail.isEmpty ? nil : "…" + tail
    }
}

/// Why the cost call failed while the key and workspace lists loaded: the report then shows no amounts.
public enum SpendUnavailable: Codable, Sendable, Equatable {
    case rejected, throttled, unreachable
    case unsupported(Int)
    case server(Int)

    init(_ error: AdminAPIError) {
        switch error {
        case .rejected: self = .rejected
        case .throttled: self = .throttled
        case .unsupported(let code): self = .unsupported(code)
        case .server(let code): self = .server(code)
        case .transport, .malformed: self = .unreachable
        }
    }

    /// The tail of "Spend unavailable: …".
    public var reason: String {
        switch self {
        case .rejected: return "this key can list keys but not read spend"
        case .throttled: return "the provider asked us to slow down"
        case .unreachable: return "couldn't reach the provider"
        case .unsupported(let code): return "the provider didn't accept the request (HTTP \(code))"
        case .server(let code): return "the provider had a problem (HTTP \(code))"
        }
    }
}

public struct APIKeySpendReport: Codable, Sendable, Equatable {
    public let keys: [APIKeyInfo]
    /// What each key spent in the period, in cents (fractional: Anthropic reports six decimals).
    public let costMinorByKey: [String: Double]
    /// When Anthropic's export last refreshed (`data_refreshed_at`); nil when it had no data yet.
    public let refreshedAt: Date?
    public let periodStart: Date
    public let periodEnd: Date
    public let fetchedAt: Date
    /// Set when the cost call failed but the key list loaded: amounts are unknown, not zero.
    public let spendUnavailable: SpendUnavailable?
    /// Tokens (and requests) per key. A key missing here has none known; the whole map is empty when the usage call failed.
    public let usageByKey: [String: KeyUsage]

    public init(keys: [APIKeyInfo], costMinorByKey: [String: Double], refreshedAt: Date?, periodStart: Date, periodEnd: Date, fetchedAt: Date,
                spendUnavailable: SpendUnavailable? = nil, usageByKey: [String: KeyUsage] = [:]) {
        self.keys = keys; self.costMinorByKey = costMinorByKey; self.refreshedAt = refreshedAt
        self.periodStart = periodStart; self.periodEnd = periodEnd; self.fetchedAt = fetchedAt
        self.spendUnavailable = spendUnavailable; self.usageByKey = usageByKey
    }

    public var provider: APIKeyProvider { keys.first?.provider ?? .anthropic }
}

/// The span the card adds up and the budgets apply to.
public enum APIKeyPeriod: String, Codable, Sendable, CaseIterable {
    case calendarMonth, last30Days

    public var title: String { self == .calendarMonth ? "Calendar month" : "Last 30 days" }

    /// Anthropic keeps cost data from here and rounds both ends of a range down to the hour.
    public static let earliest = Date(timeIntervalSince1970: 1_767_225_600)   // 2026-01-01T00:00:00Z
    public static let maxRange: TimeInterval = 31 * 86_400

    /// UTC, to match the Console. Calendar month: 00:00 UTC on the 1st of the current UTC month until now.
    /// Last 30 days: now minus 30 days. Both ends are whole hours, the start is never before 2026-01-01Z and the range
    /// never exceeds 31 days. In the first hour of a month both ends are the same hour: `end <= start` means
    /// "nothing to ask for yet", and callers skip the cost call.
    public func range(now: Date) -> (start: Date, end: Date) {
        let end = Self.hour(now)
        var start: Date
        switch self {
        case .calendarMonth: start = Self.utc.dateInterval(of: .month, for: now)?.start ?? end.addingTimeInterval(-30 * 86_400)
        case .last30Days: start = now.addingTimeInterval(-30 * 86_400)
        }
        start = max(Self.hour(start), Self.earliest, end.addingTimeInterval(-Self.maxRange))
        return (start, end)
    }

    public static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static func hour(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    }
}

/// A per-key monthly budget as typed in Settings: dollars in, cents out.
public enum APIKeyBudget {
    /// Dollars to cents. Accepts "300", "300.00", "$300", "300.5", "300,50", "1,200.50" and "1.200,50"; nil for
    /// empty, zero, negative or ambiguous input ("12,3,4").
    ///
    /// The last "." or "," is the decimal mark when 1 or 2 digits follow it; the other mark may only group
    /// thousands (groups of exactly 3). A single mark followed by exactly 3 digits ("1,200", "1.200") is read as
    /// grouping, so "1.200" is $1,200, not $1.20; a budget with a third decimal place is not a thing.
    public static func parse(_ text: String) -> Int? {
        let cleaned = text.filter { !"$ \t".contains($0) }
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }),
              let (whole, fraction) = split(cleaned), let dollars = Int(whole), dollars <= 10_000_000 else { return nil }
        let cents = dollars * 100 + (fraction.isEmpty ? 0 : Int(fraction)! * (fraction.count == 1 ? 10 : 1))
        return cents > 0 && cents <= 1_000_000_000 ? cents : nil
    }

    /// (digits before the decimal mark with grouping removed, digits after it), or nil when the shape is ambiguous.
    private static func split(_ text: String) -> (String, String)? {
        let marks = text.filter { $0 == "." || $0 == "," }
        guard let last = text.lastIndex(where: { $0 == "." || $0 == "," }) else { return (text, "") }
        let head = String(text[..<last]), tail = String(text[text.index(after: last)...])
        let lastMark = text[last]
        guard tail.allSatisfy(\.isNumber), !tail.isEmpty else { return nil }
        let otherMarks = head.filter { $0 == "." || $0 == "," }
        let isGrouping = tail.count == 3 && Set(marks).count == 1     // "1,200" / "1,200,000"
        if isGrouping {
            return groups(text, mark: lastMark).map { ($0, "") }
        }
        guard tail.count <= 2 else { return nil }
        if otherMarks.isEmpty { return head.isEmpty ? ("0", tail) : (head, tail) }
        // Grouping before the decimal mark must be the other mark, in groups of three.
        guard !otherMarks.contains(lastMark) else { return nil }
        return groups(head, mark: otherMarks.first!).map { ($0, tail) }
    }

    /// "1,200,000" -> "1200000"; nil unless the text is 1-3 digits then groups of exactly 3.
    private static func groups(_ text: String, mark: Character) -> String? {
        let parts = text.split(separator: mark, omittingEmptySubsequences: false)
        guard parts.count >= 2, let first = parts.first, (1...3).contains(first.count), !first.hasPrefix("0"),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              parts.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        return parts.joined()
    }

    /// "300" or "300.50": how a stored budget is shown in its text field.
    public static func text(cents: Int) -> String {
        cents % 100 == 0 ? "\(cents / 100)" : String(format: "%d.%02d", cents / 100, cents % 100)
    }
}
