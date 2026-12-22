import Foundation

/// One line of `credits-history.jsonl`: the prepaid balance at a moment. No secrets.
public struct CreditSample: Codable, Hashable, Sendable {
    public let ts: Date
    public let remainingMinor: Int
    /// The organization the balance belongs to; nil on lines written before it was recorded.
    public let org: String?

    public init(ts: Date, remainingMinor: Int, org: String? = nil) {
        self.ts = ts
        self.remainingMinor = remainingMinor
        self.org = org
    }
}

public enum CreditSamples {
    public static let keepDays = 14.0

    /// Drops samples older than 14 days and sorts oldest first. The balance moves slowly and is
    /// sampled once per usage fetch, so there is nothing to downsample.
    public static func compact(_ samples: [CreditSample], now: Date) -> [CreditSample] {
        let since = now.addingTimeInterval(-keepDays * 86_400)
        return samples.filter { $0.ts >= since }.sorted { $0.ts < $1.ts }
    }
}
