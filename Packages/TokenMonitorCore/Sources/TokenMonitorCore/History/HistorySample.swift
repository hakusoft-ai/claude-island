import Foundation

/// One line of `history.jsonl`. No secrets.
public struct HistorySample: Codable, Sendable, Equatable {
    public let ts: Date
    public let windowId: String
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(ts: Date, windowId: String, usedPercent: Double, resetsAt: Date?) {
        self.ts = ts
        self.windowId = windowId
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    public static func samples(from snapshot: UsageSnapshot) -> [HistorySample] {
        snapshot.windows.map {
            HistorySample(ts: snapshot.fetchedAt, windowId: $0.id, usedPercent: $0.usedPercent, resetsAt: $0.resetsAt)
        }
    }
}

/// Raw for 14 days, hourly max beyond, nothing older than 90 days.
public enum Downsampler {
    public static let rawDays = 14.0
    public static let capDays = 90.0

    public static func compact(_ samples: [HistorySample], now: Date) -> [HistorySample] {
        let rawSince = now.addingTimeInterval(-rawDays * 86_400)
        let capSince = now.addingTimeInterval(-capDays * 86_400)
        let kept = samples.filter { $0.ts >= capSince }
        let recent = kept.filter { $0.ts >= rawSince }
        let older = Dictionary(grouping: kept.filter { $0.ts < rawSince }) { sample in
            "\(sample.windowId)|\(Int(sample.ts.timeIntervalSince1970 / 3600))"
        }
        let hourlyMax = older.values.compactMap { group in group.max { $0.usedPercent < $1.usedPercent } }
        return (hourlyMax + recent).sorted { ($0.ts, $0.windowId) < ($1.ts, $1.windowId) }
    }
}
