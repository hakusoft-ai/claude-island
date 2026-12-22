import Foundation

/// Every reason the app may contact the usage endpoint. All pass through `RequestBudget`.
public enum RefreshTrigger: String, Sendable, Codable, CaseIterable {
    case scheduled, nearLimit, wake, networkUp, resetBoundary, popoverOpen, manual, keepAlive
    /// The single retry inside one cycle after a 401/403 and a re-read credential.
    case authRetry
}

/// Rule b: states in which nothing is requested.
public enum GateBlock: String, Sendable, Codable, CaseIterable {
    case signedOut, disconnected, needsSignIn, sourceRejected, offline
}

public enum DenyRule: String, Sendable, Codable {
    case retryAt        // a
    case blocked        // b
    case floor          // c
    case hourlyCap      // d
    case manualCooldown // g
}

public enum BudgetDecision: Equatable, Sendable {
    case allow
    case deny(DenyRule, until: Date?)
}

public struct RequestRecord: Codable, Sendable, Equatable {
    public let at: Date
    public let trigger: RefreshTrigger
    public var status: Int?
    public var retryAfter: String?
    public var outcome: String?

    public init(at: Date, trigger: RefreshTrigger, status: Int? = nil, retryAfter: String? = nil, outcome: String? = nil) {
        self.at = at
        self.trigger = trigger
        self.status = status
        self.retryAfter = retryAfter
        self.outcome = outcome
    }
}

/// `RequestBudget.decide(trigger, now)` — first match wins (final-plan §3.7):
/// a retryAt in future denies all · b blocked state denies · c floor since last request
/// (manual: 60 s cooldown instead, rule g; authRetry exempt) · d rolling hourly cap · e allow.
/// Immutable: every change returns a new value. Persisted (no secrets) by StateStore.
public struct RequestBudget: Codable, Sendable, Equatable {
    public private(set) var log: [RequestRecord]
    public private(set) var retryAt: Date?

    public init(log: [RequestRecord] = [], retryAt: Date? = nil) {
        self.log = log.sorted { $0.at < $1.at }
        self.retryAt = retryAt
    }

    public var lastRequestAt: Date? { log.last?.at }

    /// Slack for a clock that is slightly ahead of the one that wrote the log.
    public static let clockSkew: TimeInterval = 60

    public func decide(_ trigger: RefreshTrigger, now: Date, block: GateBlock?) -> BudgetDecision {
        let budget = effective(now: now)
        if budget.log.count != log.count || budget.retryAt != retryAt {
            return budget.decide(trigger, now: now, block: block)
        }
        if let retryAt, retryAt > now { return .deny(.retryAt, until: retryAt) }
        if block != nil { return .deny(.blocked, until: nil) }
        if let spacing = spacingRule(trigger, now: now) { return spacing }
        if let release = capRelease(now: now) { return .deny(.hourlyCap, until: release) }
        return .allow
    }

    /// The earliest time `trigger` would be allowed, ignoring rule b. Drives "Next update hh:mm".
    public func earliestAllowed(_ trigger: RefreshTrigger, now: Date) -> Date {
        let budget = effective(now: now)
        if budget.log.count != log.count || budget.retryAt != retryAt {
            return budget.earliestAllowed(trigger, now: now)
        }
        var candidates = [now]
        if let retryAt { candidates.append(retryAt) }
        if let last = lastRequestAt, let gap = minimumGap(trigger) { candidates.append(last.addingTimeInterval(gap)) }
        if let release = capRelease(now: now) { candidates.append(release) }
        return candidates.max() ?? now
    }

    public var isPenaltyBox: Bool {
        guard let retryAt, let last = lastRequestAt else { return false }
        return retryAt.timeIntervalSince(last) >= RefreshLimits.penaltyBox
    }

    /// Requests in the rolling hour ending at `now` (a request exactly 60 min old has left it).
    public func requestsInWindow(now: Date) -> Int {
        log.filter { $0.at > now.addingTimeInterval(-RefreshLimits.capWindow) && $0.at <= now }.count
    }

    // MARK: transitions

    public func recording(_ record: RequestRecord) -> RequestBudget {
        let horizon = record.at.addingTimeInterval(-RefreshLimits.logRetention)
        let kept = log.filter { $0.at >= horizon }
        return RequestBudget(log: kept + [record], retryAt: retryAt)
    }

    /// Fills in the result of the most recent request.
    public func completingLast(status: Int?, retryAfter: String?, outcome: String) -> RequestBudget {
        guard var last = log.last else { return self }
        last.status = status
        last.retryAfter = retryAfter
        last.outcome = outcome
        return RequestBudget(log: Array(log.dropLast()) + [last], retryAt: retryAt)
    }

    public func throttled(retryAfterHeader: String?, now: Date) -> RequestBudget {
        RequestBudget(log: log, retryAt: RetryAfter.retryAt(header: retryAfterHeader, now: now))
    }

    /// Drops an expired `retryAt` so a relaunch reads clean state.
    public func pruned(now: Date) -> RequestBudget {
        guard let retryAt, retryAt <= now else { return self }
        return RequestBudget(log: log, retryAt: nil)
    }

    /// For decisions: ignores log entries from the future (clock moved back) and caps `retryAt`.
    /// Not persisted, and it never slides: a future entry is simply not counted.
    func effective(now: Date) -> RequestBudget {
        let limit = now.addingTimeInterval(Self.clockSkew)
        let past = log.filter { $0.at <= limit }
        return RequestBudget(log: past, retryAt: cappedRetryAt(now: now))
    }

    /// For loading persisted state: a future entry is treated as "now", `retryAt` is capped.
    public func clamped(now: Date) -> RequestBudget {
        let limit = now.addingTimeInterval(Self.clockSkew)
        let fixed = log.map { record -> RequestRecord in
            guard record.at > limit else { return record }
            return RequestRecord(
                at: now, trigger: record.trigger, status: record.status,
                retryAfter: record.retryAfter, outcome: record.outcome)
        }
        return RequestBudget(log: fixed, retryAt: cappedRetryAt(now: now))
    }

    private func cappedRetryAt(now: Date) -> Date? {
        guard let retryAt else { return nil }
        return min(retryAt, now.addingTimeInterval(RefreshLimits.maxRetryAfter))
    }

    // MARK: rules

    func minimumGap(_ trigger: RefreshTrigger) -> TimeInterval? {
        switch trigger {
        case .manual: return RefreshLimits.manualCooldown
        case .authRetry, .keepAlive: return nil   // inside one ladder: exempt from c, still capped by d
        default: return RefreshLimits.floor
        }
    }

    func spacingRule(_ trigger: RefreshTrigger, now: Date) -> BudgetDecision? {
        guard let last = lastRequestAt, let gap = minimumGap(trigger) else { return nil }
        let until = last.addingTimeInterval(gap)
        guard now < until else { return nil }
        return .deny(trigger == .manual ? .manualCooldown : .floor, until: until)
    }

    /// When the cap is reached, the time the oldest counted request leaves the window.
    func capRelease(now: Date) -> Date? {
        let windowStart = now.addingTimeInterval(-RefreshLimits.capWindow)
        let inWindow = log.filter { $0.at > windowStart && $0.at <= now }
        guard inWindow.count >= RefreshLimits.hourlyCap else { return nil }
        let excess = inWindow.count - RefreshLimits.hourlyCap
        return inWindow[excess].at.addingTimeInterval(RefreshLimits.capWindow)
    }
}
