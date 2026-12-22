import Foundation

public struct PolicyInput: Sendable, Equatable {
    public var now: Date
    public var settings: RefreshSettings
    public var windows: [UsageWindow]   // shown windows of the last good snapshot
    public var hasSnapshot: Bool
    public var lastRequestAt: Date?
    public var lastSuccessAt: Date?
    public var lastActivityAt: Date?    // nil = unknown, never treated as idle
    public var onBatteryOrLowPower: Bool
    public var consecutiveFailures: Int // non-429 failures since the last success
    public var liveFeedFresh: Bool      // status-line feed updated < 2 min ago (Step 9b)
    public var jitter: Double           // a random draw in 0...1, scaled to +0–10 %

    public init(
        now: Date, settings: RefreshSettings = RefreshSettings(), windows: [UsageWindow] = [],
        hasSnapshot: Bool = true, lastRequestAt: Date? = nil, lastSuccessAt: Date? = nil,
        lastActivityAt: Date? = nil, onBatteryOrLowPower: Bool = false, consecutiveFailures: Int = 0,
        liveFeedFresh: Bool = false, jitter: Double = 0
    ) {
        self.now = now
        self.settings = settings
        self.windows = windows
        self.hasSnapshot = hasSnapshot
        self.lastRequestAt = lastRequestAt
        self.lastSuccessAt = lastSuccessAt
        self.lastActivityAt = lastActivityAt
        self.onBatteryOrLowPower = onBatteryOrLowPower
        self.consecutiveFailures = consecutiveFailures
        self.liveFeedFresh = liveFeedFresh
        self.jitter = jitter
    }
}

public enum DueReason: String, Sendable, Codable {
    case initial, sessionCadence, weeklyCadence, nearLimit, idle, backoff, resetBoundary, manualOnly
}

public struct Due: Equatable, Sendable {
    public let at: Date?           // nil = no automatic fetch (Manual)
    public let reason: DueReason
    public let interval: TimeInterval?
}

/// `RefreshPolicy.nextDue` (pure, final-plan §3.7): soonest applicable cadence; near-limit
/// shortens automatic cadences to the floor; idle raises to the weekly cadence; battery x2;
/// clamp to the floor; jitter +0–10 %; backoff 15/30/60 min capped at the cadence; reset boundary
/// at `resetsAt + 60 s`. The gate (`RequestBudget`) is applied afterwards by `nextUpdate`.
public enum RefreshPolicy {
    public static func nextDue(_ input: PolicyInput) -> Due {
        guard input.hasSnapshot else { return Due(at: input.now, reason: .initial, interval: nil) }
        guard let (interval, reason) = effectiveInterval(input) else {
            return Due(at: nil, reason: .manualOnly, interval: nil)
        }
        let base = input.lastRequestAt ?? input.now
        var due = Due(at: base.addingTimeInterval(interval), reason: reason, interval: interval)
        if input.consecutiveFailures > 0 {
            let step = RefreshLimits.backoffSteps[min(input.consecutiveFailures, 3) - 1]
            due = Due(at: base.addingTimeInterval(min(step, interval)), reason: .backoff, interval: interval)
        }
        if let boundary = resetBoundary(input), let at = due.at, boundary < at {
            due = Due(at: boundary, reason: .resetBoundary, interval: interval)
        }
        return due
    }

    /// Interval after near-limit, idle, battery, floor and jitter. nil = every cadence is Manual.
    public static func effectiveInterval(_ input: PolicyInput) -> (TimeInterval, DueReason)? {
        let near = isNearLimit(windows: input.windows, settings: input.settings)
        var candidates: [(TimeInterval, DueReason)] = []
        let groups = Set(input.windows.map(\.cadenceGroup))
        if groups.contains(.session), !input.liveFeedFresh, let value = input.settings.session.interval {
            candidates.append((near ? RefreshLimits.floor : value, near ? .nearLimit : .sessionCadence))
        }
        if groups.contains(.weekly) || input.windows.isEmpty, let value = input.settings.weekly.interval {
            candidates.append((near ? RefreshLimits.floor : value, near ? .nearLimit : .weeklyCadence))
        }
        guard var (interval, reason) = candidates.min(by: { $0.0 < $1.0 }) else { return nil }
        if !near, isIdle(input), let weekly = input.settings.weekly.interval, weekly > interval {
            (interval, reason) = (weekly, .idle)
        }
        if input.settings.stretchOnBattery, input.onBatteryOrLowPower {
            interval *= RefreshLimits.batteryMultiplier
        }
        interval = max(interval, RefreshLimits.floor)
        interval *= 1 + RefreshLimits.maxJitter * min(max(input.jitter, 0), 1)
        return (interval, reason)
    }

    public static func isNearLimit(windows: [UsageWindow], settings: RefreshSettings) -> Bool {
        settings.nearLimitEnabled && windows.contains { $0.usedPercent >= settings.nearLimitThreshold }
    }

    static func isIdle(_ input: PolicyInput) -> Bool {
        guard input.settings.followActivity, let last = input.lastActivityAt else { return false }
        return input.now.timeIntervalSince(last) >= RefreshLimits.idleAfter
    }

    /// Earliest `resetsAt + 60 s` not yet covered by a successful fetch.
    static func resetBoundary(_ input: PolicyInput) -> Date? {
        let since = input.lastSuccessAt ?? .distantPast
        return input.windows
            .compactMap { $0.resetsAt?.addingTimeInterval(RefreshLimits.resetGrace) }
            .filter { $0 > since }
            .min()
    }

    /// Popover-open fetches only if the snapshot is older than half the cadence (still gated).
    public static func shouldFetchOnPopoverOpen(_ input: PolicyInput) -> Bool {
        guard input.settings.refreshOnPopoverOpen else { return false }
        guard input.hasSnapshot, let fetched = input.lastSuccessAt else { return true }
        guard let (interval, _) = effectiveInterval(input) else { return false }
        return input.now.timeIntervalSince(fetched) > interval / 2
    }

    /// Final time of the next automatic request: policy due, pushed back by the gate.
    public static func nextUpdate(due: Due, budget: RequestBudget, now: Date) -> Date? {
        guard let at = due.at else { return nil }
        let trigger: RefreshTrigger = due.reason == .resetBoundary ? .resetBoundary : .scheduled
        return max(at, budget.earliestAllowed(trigger, now: now))
    }
}
