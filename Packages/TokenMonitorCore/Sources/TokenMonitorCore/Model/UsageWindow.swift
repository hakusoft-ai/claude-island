import Foundation

public enum WindowKind: Hashable, Sendable, Codable {
    case session
    case weeklyAll
    case weeklyScoped(model: String)  // canonical key via ModelAlias, e.g. "fable"
    case unknown(String)              // raw server kind, rendered generically

    /// Fixed display order: session, weekly all, scoped (server order), unknown.
    public var sortRank: Int {
        switch self {
        case .session: return 0
        case .weeklyAll: return 1
        case .weeklyScoped: return 2
        case .unknown: return 3
        }
    }

    public var windowId: String {
        switch self {
        case .session: return "session"
        case .weeklyAll: return "weekly"
        case .weeklyScoped(let model): return "model.\(model)"
        case .unknown(let raw): return "kind.\(raw)"
        }
    }
}

/// Which refresh cadence a window follows.
public enum CadenceGroup: String, Sendable, Codable {
    case session
    case weekly
}

public struct UsageWindow: Identifiable, Hashable, Sendable, Codable {
    public static let sessionDuration: TimeInterval = 5 * 3600
    public static let weekDuration: TimeInterval = 7 * 86_400

    public let id: String
    public let kind: WindowKind
    public let group: String?
    public let label: String
    public let usedPercent: Double      // may exceed 100
    public let resetsAt: Date?
    public let nominalDuration: TimeInterval?
    public let severity: String?        // passthrough; never relied on
    public let isActive: Bool?          // passthrough

    public init(
        kind: WindowKind, group: String?, label: String, usedPercent: Double, resetsAt: Date?,
        nominalDuration: TimeInterval?, severity: String? = nil, isActive: Bool? = nil
    ) {
        self.id = kind.windowId
        self.kind = kind
        self.group = group
        self.label = label
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.nominalDuration = nominalDuration
        self.severity = severity
        self.isActive = isActive
    }

    /// Session kind or a server group of "session" uses the session cadence; everything else weekly.
    public var cadenceGroup: CadenceGroup {
        if case .session = kind { return .session }
        return group?.lowercased() == "session" ? .session : .weekly
    }

    /// True once `resetsAt` has passed: the UI shows "Reset · refreshing", never a number.
    public func hasReset(now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

extension UsageWindow {
    /// Decodes persisted windows with the same percent clamp the normaliser applies, so a value saved
    /// before that clamp existed can't crash a later `Int(Double)` conversion (QA D-04).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(WindowKind.self, forKey: .kind)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        label = try c.decode(String.self, forKey: .label)
        usedPercent = NumberRange.percent(try c.decode(Double.self, forKey: .usedPercent))
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        nominalDuration = try c.decodeIfPresent(TimeInterval.self, forKey: .nominalDuration)
        severity = try c.decodeIfPresent(String.self, forKey: .severity)
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive)
    }
}
