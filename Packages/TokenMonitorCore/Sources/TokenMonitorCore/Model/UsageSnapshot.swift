import Foundation

public enum SourceKind: String, Sendable, Codable {
    case oauthUsage
    case fixture
    case statusLine
}

/// One successful read of the account's limits. All persisted state is keyed by `accountId`.
public struct UsageSnapshot: Sendable, Codable, Equatable {
    public let accountId: String?
    public let accountEmail: String?
    public let windows: [UsageWindow]
    public let spend: Spend?
    public let plan: PlanBadge?
    public let source: SourceKind
    public let fetchedAt: Date
    public let schemaWarnings: [String]
    /// Prepaid extra-usage balance; nil when extra usage is off or the balance could not be read.
    public let credits: CreditBalance?
    /// When `credits` was read. nil = `fetchedAt`. Differs only when the balance was carried over from an earlier fetch.
    public let creditsReadAt: Date?

    public init(
        accountId: String?, accountEmail: String?, windows: [UsageWindow], spend: Spend?,
        plan: PlanBadge?, source: SourceKind, fetchedAt: Date, schemaWarnings: [String],
        credits: CreditBalance? = nil, creditsReadAt: Date? = nil
    ) {
        self.accountId = accountId
        self.accountEmail = accountEmail
        self.windows = windows
        self.spend = spend
        self.plan = plan
        self.source = source
        self.fetchedAt = fetchedAt
        self.schemaWarnings = schemaWarnings
        self.credits = credits
        self.creditsReadAt = creditsReadAt
    }

    /// The reading time of `credits`.
    public var creditsReadTime: Date { creditsReadAt ?? fetchedAt }

    /// A failed balance read must not flip every surface back to the limit view: when this snapshot has no
    /// balance, the previous one (same account) had one under `maxAge` old, and extra usage is still on
    /// (`spend` present), the previous balance is carried forward with its own reading time.
    public func carryingCredits(from previous: UsageSnapshot?, maxAge: TimeInterval = 2 * 3600) -> UsageSnapshot {
        guard credits == nil, spend != nil, let previous, let old = previous.credits,
              previous.accountId == accountId,
              fetchedAt.timeIntervalSince(previous.creditsReadTime) < maxAge else { return self }
        return UsageSnapshot(
            accountId: accountId, accountEmail: accountEmail, windows: windows, spend: spend, plan: plan,
            source: source, fetchedAt: fetchedAt, schemaWarnings: schemaWarnings,
            credits: old, creditsReadAt: previous.creditsReadTime
        )
    }

    /// "No limits reported" is a valid state and is never rendered as 0 %.
    public var reportsNoLimits: Bool { windows.isEmpty && spend == nil }

    public func window(id: String) -> UsageWindow? {
        windows.first { $0.id == id }
    }
}

public enum BindingWindow {
    /// The window the status item and the compact notch track.
    /// `choice` nil or missing from the snapshot = Auto: highest percent, tie by earliest reset.
    /// Windows already past their reset are skipped (their number is stale).
    public static func select(from windows: [UsageWindow], choice: String?, now: Date) -> UsageWindow? {
        let live = windows.filter { !$0.hasReset(now: now) }
        if let choice, let chosen = live.first(where: { $0.id == choice }) { return chosen }
        return live.min { lhs, rhs in
            if lhs.usedPercent != rhs.usedPercent { return lhs.usedPercent > rhs.usedPercent }
            return (lhs.resetsAt ?? .distantFuture) < (rhs.resetsAt ?? .distantFuture)
        }
    }
}
