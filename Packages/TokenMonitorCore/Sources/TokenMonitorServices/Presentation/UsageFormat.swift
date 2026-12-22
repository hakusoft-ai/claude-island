import Foundation
import TokenMonitorCore

/// 12- or 24-hour clock (D-63). Words stay English either way.
public enum HourCycle: Sendable, Equatable {
    case h12, h24

    /// The Mac's own setting: the "j" skeleton resolves to the locale's preferred hour pattern, and
    /// System Settings > Time format changes the current locale's answer.
    public static func system(locale: Locale = .autoupdatingCurrent) -> HourCycle {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "h a"
        return pattern.contains("a") ? .h12 : .h24
    }
}

/// Copy formatting shared by the status item, popover and notch (mockup `dur`, `clock`, `resetText`).
public struct UsageFormat: Sendable {
    public let calendar: Calendar
    public let hourCycle: HourCycle

    public init(timeZone: TimeZone = .current, hourCycle: HourCycle = .system()) {
        self.hourCycle = hourCycle
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US")  // copy is English-only in v1
        self.calendar = calendar
    }

    public static func percent(_ value: Double) -> String { "\(clampedInt(value))%" }

    /// `Int(Double)` traps on NaN and out-of-range values; a persisted bad number must not.
    static func clampedInt(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(max(value.rounded(), -1e9), 1e9))
    }

    /// "47 min", "2h 14m", "13h", "3 days".
    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = clampedInt(max(seconds, 0) / 60)
        if minutes >= 36 * 60 { return "\(clampedInt(Double(minutes) / 1440)) days" }
        if minutes >= 60 {
            let hours = minutes / 60, rest = minutes % 60
            return rest > 0 && hours < 10 ? "\(hours)h \(rest)m" : "\(clampedInt(Double(minutes) / 60))h"
        }
        return "\(minutes) min"
    }

    /// "20h", "1d 7h", "3d 11h", "3 days": a wait between two moments. From a day up it keeps the hours, because
    /// `duration` rounds to whole days and "3 days" for 3 d 11 h lands half a day short of the reset.
    public static func gap(_ seconds: TimeInterval) -> String {
        let hours = clampedInt(max(seconds, 0) / 3600)
        guard hours >= 24 else { return duration(seconds) }
        let days = hours / 24, rest = hours % 24
        if rest == 0 { return days == 1 ? "1 day" : "\(days) days" }
        return "\(days)d \(rest)h"
    }

    /// "3:41 pm", "4 pm"; on a 24-hour Mac "15:41", "16:00".
    public func clock(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0, minute = parts.minute ?? 0
        if hourCycle == .h24 { return String(format: "%02d:%02d", hour, minute) }
        let suffix = hour >= 12 ? "pm" : "am"
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        return minute == 0 ? "\(h12) \(suffix)" : String(format: "%d:%02d %@", h12, minute, suffix)
    }

    /// Session: "resets in 2h 14m". Weekly: "resets Mon 9 am". Unknown: "resets Dec 1".
    public func resetText(_ window: UsageWindow, now: Date) -> String? {
        guard let reset = window.resetsAt else { return nil }
        switch window.kind {
        case .session:
            return "resets in \(Self.duration(reset.timeIntervalSince(now)))"
        case .weeklyAll, .weeklyScoped:
            return "resets \(weekday(reset)) \(clock(reset))"
        case .unknown:
            let month = calendar.shortMonthSymbols[calendar.component(.month, from: reset) - 1]
            return "resets \(month) \(calendar.component(.day, from: reset))"
        }
    }

    /// Island reset column (mockup island-reset-copy B): "Resets in 42 min" in the last hour, "Resets 5 pm"
    /// later today, "Resets Mon 10 am" within the week, "Resets Dec 1" beyond. Says when, not just how long.
    public func islandResetText(_ reset: Date, now: Date) -> String {
        let left = reset.timeIntervalSince(now)
        if left < 3600 { return "Resets in \(Self.duration(left))" }
        if calendar.isDate(reset, inSameDayAs: now) { return "Resets \(clock(reset))" }
        if left < 6 * 86_400 { return "Resets \(weekday(reset)) \(clock(reset))" }
        let month = calendar.shortMonthSymbols[calendar.component(.month, from: reset) - 1]
        return "Resets \(month) \(calendar.component(.day, from: reset))"
    }

    public func weekday(_ date: Date) -> String {
        calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
    }

    /// "Friday" (glance-data.html 2: the menu bar spells the day out).
    public func fullWeekday(_ date: Date) -> String {
        calendar.weekdaySymbols[calendar.component(.weekday, from: date) - 1]
    }

    /// "42m" in the last hour, "4 pm" later today, otherwise "Fri" (glance-data.html A: the island's short reset).
    public func shortResetDetail(_ reset: Date, now: Date) -> String {
        let left = reset.timeIntervalSince(now)
        if left < 3600 { return "\(Self.clampedInt(max(left, 0) / 60))m" }
        return calendar.isDate(reset, inSameDayAs: now) ? clock(reset) : weekday(reset)
    }

    /// "today 4 pm" / "Sat 9 pm" for pace and limit lines.
    public func when(_ date: Date, now: Date) -> String {
        calendar.isDate(date, inSameDayAs: now) ? "today \(clock(date))" : "\(weekday(date)) \(clock(date))"
    }

    /// "today at 4 pm" / "Sat at 9 pm" for the run-out sentence.
    public func whenAt(_ date: Date, now: Date) -> String {
        calendar.isDate(date, inSameDayAs: now) ? "today at \(clock(date))" : "\(weekday(date)) at \(clock(date))"
    }
}
