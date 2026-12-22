import Foundation

/// Live 5-hour and 7-day numbers from Claude Code's documented status-line `rate_limits`
/// (Step 9b). No per-model data: Fable always comes from the endpoint.
public struct LiveLimits: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let usedPercent: Double
        public let resetsAt: Date?
    }

    public static let freshFor: TimeInterval = 120

    public let fiveHour: Entry?
    public let sevenDay: Entry?
    public let receivedAt: Date
    /// Account that was signed in when Claude Code wrote the feed (`account_uuid`, stamped by the wrapper); nil for older feeds.
    public let accountId: String?

    public init(fiveHour: Entry?, sevenDay: Entry?, receivedAt: Date, accountId: String? = nil) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.receivedAt = receivedAt
        self.accountId = accountId
    }

    public func isFresh(now: Date) -> Bool {
        now.timeIntervalSince(receivedAt) < Self.freshFor && now >= receivedAt
    }

    /// Accepts the full status-line payload or just its `rate_limits` object.
    /// `accountId` overrides the stamp inside the file.
    public static func parse(_ data: Data, receivedAt: Date, accountId: String? = nil) -> LiveLimits? {
        guard let root = JSONValue.parse(data) else { return nil }
        let limits = root["rate_limits"] ?? root
        let five = entry(limits["five_hour"])
        let seven = entry(limits["seven_day"])
        guard five != nil || seven != nil else { return nil }
        let stamp = limits["account_uuid"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        return LiveLimits(fiveHour: five, sevenDay: seven, receivedAt: receivedAt, accountId: accountId ?? stamp)
    }

    static func entry(_ value: JSONValue?) -> Entry? {
        guard let value, let percent = value["used_percentage"]?.double else { return nil }
        return Entry(usedPercent: NumberRange.percent(percent), resetsAt: LenientDate.parse(value["resets_at"]))
    }
}
