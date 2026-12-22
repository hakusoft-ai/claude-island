import Foundation

/// The numbers every request is held to (final-plan §3.7). One place, so the invariant test
/// and the UI copy read the same values.
public enum RefreshLimits {
    public static let floor: TimeInterval = 15 * 60          // minimum offered option, rule c
    public static let hourlyCap = 4                          // rule d; 60 / 15
    public static let capWindow: TimeInterval = 3600
    public static let manualCooldown: TimeInterval = 60      // rule g
    public static let penaltyBox: TimeInterval = 30 * 60     // Retry-After >= this sets the flag
    public static let maxRetryAfter: TimeInterval = 6 * 3600 // persisted garbage protection
    public static let idleAfter: TimeInterval = 2 * 3600
    public static let batteryMultiplier = 2.0
    public static let maxJitter = 0.10
    public static let resetGrace: TimeInterval = 60
    public static let backoffSteps: [TimeInterval] = [15 * 60, 30 * 60, 60 * 60]
    public static let logRetention: TimeInterval = 30 * 86_400
}

public enum Cadence: Hashable, Sendable, Codable {
    case every(minutes: Int)
    case manual

    public var interval: TimeInterval? {
        if case .every(let minutes) = self { return TimeInterval(minutes * 60) }
        return nil
    }

    public var title: String {
        switch self {
        case .manual: return "Manual"
        case .every(let minutes) where minutes % 60 == 0: return "\(minutes / 60) h"
        case .every(let minutes): return "\(minutes) min"
        }
    }
}

public struct RefreshSettings: Hashable, Sendable, Codable {
    public static let sessionOptions: [Cadence] = [.every(minutes: 15), .every(minutes: 30), .every(minutes: 60), .manual]
    public static let weeklyOptions: [Cadence] = [
        .every(minutes: 15), .every(minutes: 30), .every(minutes: 60),
        .every(minutes: 180), .every(minutes: 360), .every(minutes: 1440), .manual,
    ]
    public static let thresholdRange: ClosedRange<Double> = 50...95

    public var session: Cadence
    public var weekly: Cadence
    public var nearLimitEnabled: Bool
    public var nearLimitThreshold: Double
    public var followActivity: Bool
    public var stretchOnBattery: Bool
    public var refreshOnWake: Bool
    public var refreshOnNetworkReturn: Bool
    public var refreshOnPopoverOpen: Bool

    public init(
        session: Cadence = .every(minutes: 15), weekly: Cadence = .every(minutes: 60),
        nearLimitEnabled: Bool = true, nearLimitThreshold: Double = 80, followActivity: Bool = true,
        stretchOnBattery: Bool = true, refreshOnWake: Bool = true, refreshOnNetworkReturn: Bool = true,
        refreshOnPopoverOpen: Bool = true
    ) {
        self.session = session
        self.weekly = weekly
        self.nearLimitEnabled = nearLimitEnabled
        self.nearLimitThreshold = nearLimitThreshold
        self.followActivity = followActivity
        self.stretchOnBattery = stretchOnBattery
        self.refreshOnWake = refreshOnWake
        self.refreshOnNetworkReturn = refreshOnNetworkReturn
        self.refreshOnPopoverOpen = refreshOnPopoverOpen
    }

    /// Persisted or hand-edited values snap UP to an offered option; the threshold is clamped.
    public func validated() -> RefreshSettings {
        var copy = self
        copy.session = Self.snap(session, to: Self.sessionOptions)
        copy.weekly = Self.snap(weekly, to: Self.weeklyOptions)
        copy.nearLimitThreshold = min(max(nearLimitThreshold, Self.thresholdRange.lowerBound), Self.thresholdRange.upperBound)
        return copy
    }

    static func snap(_ cadence: Cadence, to options: [Cadence]) -> Cadence {
        guard let wanted = cadence.interval else { return .manual }
        let timed = options.filter { $0.interval != nil }
        return timed.first { ($0.interval ?? 0) >= wanted } ?? timed.last ?? .manual
    }
}
