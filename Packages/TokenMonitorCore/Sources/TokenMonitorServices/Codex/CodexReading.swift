import Foundation

/// One Codex rate-limit window as Codex's own session log reports it (`primary` or `secondary`).
public struct CodexWindow: Equatable, Sendable, Identifiable {
    public static let primaryId = "codex.primary"
    public static let secondaryId = "codex.secondary"

    public let id: String
    /// "5-hour", "Weekly", "3-day", "6h".
    public let label: String
    public let windowMinutes: Int?
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(id: String, windowMinutes: Int?, usedPercent: Double, resetsAt: Date?) {
        self.id = id
        self.windowMinutes = windowMinutes
        self.label = Self.label(forMinutes: windowMinutes)
        self.usedPercent = usedPercent.isFinite ? min(max(usedPercent, 0), 100) : 0
        self.resetsAt = resetsAt
    }

    /// True once the reset time has passed: the logged figure belongs to the old window.
    public func hasReset(now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }

    /// 0 once the window has reset (never show a stale high percentage), else the logged figure.
    public func effectivePercent(now: Date) -> Double { hasReset(now: now) ? 0 : usedPercent }

    /// 300 → "5-hour", 10080 → "Weekly"; other lengths read as "6h" / "3-day" / "90 min".
    public static func label(forMinutes minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "Limit" }
        switch minutes {
        case 300: return "5-hour"
        case 10_080: return "Weekly"
        case let m where m % 1440 == 0: return "\(m / 1440)-day"
        case let m where m % 60 == 0: return "\(m / 60)h"
        default: return "\(minutes) min"
        }
    }
}

/// The newest Codex rate-limit reading found in the session logs.
public struct CodexReading: Equatable, Sendable {
    /// Allow small differences between the logging clock and the reader.
    public static let clockTolerance: TimeInterval = 60
    /// Older readings show their age and cannot drive forecasts or alerts.
    public static let staleAfter: TimeInterval = 30 * 60
    /// Older than this and Codex is treated as unavailable: hidden everywhere.
    public static let unavailableAfter: TimeInterval = 7 * 86_400

    public let windows: [CodexWindow]
    /// Raw `plan_type`, e.g. "plus".
    public let planType: String?
    /// When Codex logged the reading.
    public let takenAt: Date

    public init(windows: [CodexWindow], planType: String?, takenAt: Date) {
        self.windows = windows
        self.planType = planType
        self.takenAt = takenAt
    }

    public func age(now: Date) -> TimeInterval { max(0, now.timeIntervalSince(takenAt)) }
    public func isPlausible(now: Date) -> Bool { takenAt.timeIntervalSince(now) <= Self.clockTolerance }
    public func isStale(now: Date) -> Bool { !isPlausible(now: now) || age(now: now) > Self.staleAfter }
    public func isUsable(now: Date) -> Bool { isPlausible(now: now) && age(now: now) <= Self.unavailableAfter }

    /// "PLUS" for the popover badge.
    public var planBadge: String? { planType.flatMap { $0.isEmpty ? nil : $0.uppercased() } }
    /// "Plus" for the island header.
    public var planTitle: String? {
        planType.flatMap { $0.isEmpty ? nil : $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
    }
}

/// Reads Codex's `token_count` events. Pure: a line in, a reading out.
public enum CodexLogParser {
    /// Cheap check on the raw line before any JSON decoding.
    static let marker = #""limit_id""#

    private struct Line: Decodable {
        struct Payload: Decodable {
            struct Limits: Decodable {
                struct Window: Decodable {
                    let used_percent: Double?
                    let window_minutes: Double?
                    let resets_at: Double?
                }
                let limit_id: String?
                let primary: Window?
                let secondary: Window?
                let plan_type: String?
            }
            let type: String?
            let rate_limits: Limits?
        }
        let timestamp: String?
        let payload: Payload?
    }

    /// nil unless the line is a `token_count` event for `limit_id` "codex" with at least one window.
    public static func parse(line: String) -> CodexReading? {
        guard line.contains(marker), line.contains("token_count") else { return nil }
        guard let line = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)),
              line.payload?.type == "token_count", let limits = line.payload?.rate_limits, limits.limit_id == "codex",
              let stamp = line.timestamp, let takenAt = date(stamp) else { return nil }
        let windows = [(CodexWindow.primaryId, limits.primary), (CodexWindow.secondaryId, limits.secondary)].compactMap { id, raw in
            raw.flatMap { window(id: id, $0) }
        }
        guard !windows.isEmpty else { return nil }
        return CodexReading(windows: windows, planType: limits.plan_type, takenAt: takenAt)
    }

    private static func window(id: String, _ raw: Line.Payload.Limits.Window) -> CodexWindow? {
        guard let used = raw.used_percent else { return nil }
        let minutes = raw.window_minutes.flatMap { $0.isFinite && abs($0) < 1e9 ? Int($0) : nil }
        let reset = raw.resets_at.flatMap(Self.resetDate)
        return CodexWindow(id: id, windowMinutes: minutes, usedPercent: used, resetsAt: reset)
    }

    /// Seconds since 1970, or milliseconds (anything past year 33658 as seconds is a millisecond stamp).
    static func resetDate(_ value: Double) -> Date? {
        guard value.isFinite, value > 0 else { return nil }
        if value >= 1e12 { return value < 1e15 ? Date(timeIntervalSince1970: value / 1000) : nil }
        return Date(timeIntervalSince1970: value)
    }

    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// The newest qualifying reading in a block of log text: scanned from the last line backwards.
    /// A partial first line (the block began mid-line) is dropped by the caller; a partial last line fails to decode and is skipped.
    public static func newest(inLines lines: some Sequence<Substring>) -> CodexReading? {
        for line in lines.reversed() {
            if let reading = parse(line: String(line)) { return reading }
        }
        return nil
    }
}
