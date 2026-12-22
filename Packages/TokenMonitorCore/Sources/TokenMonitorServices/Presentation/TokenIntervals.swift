import Foundation
import TokenMonitorCore

/// A labelled span the Tokens row totals over.
public struct TokenInterval: Equatable, Sendable {
    public let label: String
    public let interval: DateInterval

    public init(label: String, interval: DateInterval) {
        self.label = label
        self.interval = interval
    }
}

/// Which spans the Tokens row shows: Today first, then one per usage window the plan has
/// (start = reset time minus the window's length, end = now), labelled as in `mockups/token-usage.html`.
public enum TokenIntervals {
    public static func today(now: Date, calendar: Calendar = .autoupdatingCurrent) -> TokenInterval {
        let start = calendar.startOfDay(for: now)
        return TokenInterval(label: "Today", interval: DateInterval(start: start, end: max(start, now)))
    }

    /// Claude: `windows` as shown (the caller passes the visible ones, or use `hidden`). A window without a reset time, or one
    /// that has already reset, is skipped. Windows with the same label count once (all weekly windows share one week).
    public static func claude(windows: [UsageWindow], hidden: Set<String> = [], now: Date, calendar: Calendar = .autoupdatingCurrent) -> [TokenInterval] {
        let spans = WindowVisibility.visible(windows, hidden: hidden).map { window -> (Date?, TimeInterval) in
            let length = window.nominalDuration ?? (window.cadenceGroup == .session ? UsageWindow.sessionDuration : UsageWindow.weekDuration)
            return (window.resetsAt, length)
        }
        return [today(now: now, calendar: calendar)] + windowIntervals(spans, now: now)
    }

    /// Codex: a window without a length or reset time is skipped.
    public static func codex(windows: [CodexWindow], now: Date, calendar: Calendar = .autoupdatingCurrent) -> [TokenInterval] {
        let spans = windows.map { window -> (Date?, TimeInterval) in
            (window.resetsAt, TimeInterval((window.windowMinutes ?? 0) * 60))
        }
        return [today(now: now, calendar: calendar)] + windowIntervals(spans, now: now)
    }

    static func label(forLength length: TimeInterval) -> String {
        let hours = Int((length / 3_600).rounded())
        if length == UsageWindow.weekDuration { return "This week" }
        if hours >= 48, hours % 24 == 0 { return "\(hours / 24)-day window" }
        return "\(hours)-hour window"
    }

    private static func windowIntervals(_ spans: [(Date?, TimeInterval)], now: Date) -> [TokenInterval] {
        var seen = Set<String>()
        var result: [TokenInterval] = []
        for (reset, length) in spans {
            guard let reset, reset > now, length > 0 else { continue }
            let name = label(forLength: length)
            guard seen.insert(name).inserted else { continue }
            let start = reset.addingTimeInterval(-length)
            result.append(TokenInterval(label: name, interval: DateInterval(start: min(start, now), end: now)))
        }
        return result
    }
}
