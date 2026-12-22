import Foundation
import TokenMonitorCore

/// Token number format and folded summary text (mockup `token-usage.html`, sections 3 and 4).
public enum TokenFormat {
    /// Under 1,000 exact; 1,000 to 999,949 one decimal + "k" without a trailing ".0"; from 999,950 up to two decimals + "M"; from 999,995,000 the same with "B" (trailing zeros dropped).
    public static func count(_ value: Int) -> String {
        let n = max(0, value)
        if n < 1_000 { return String(n) }
        if n < 999_950 {
            let tenths = (n + 50) / 100   // thousands, in tenths
            return tenths % 10 == 0 ? "\(tenths / 10)k" : "\(tenths / 10).\(tenths % 10)k"
        }
        let millions = (n + 5_000) / 10_000   // hundredths of a million
        if millions < 100_000 { return scaled(millions, "M") }
        return scaled((n + 5_000_000) / 10_000_000, "B")
    }

    /// `hundredths` of a unit, up to two decimals, trailing zeros dropped: 269 -> "2.69M", 300 -> "3M", 7140 -> "71.4M".
    private static func scaled(_ hundredths: Int, _ unit: String) -> String {
        let fraction = hundredths % 100
        if fraction == 0 { return "\(hundredths / 100)\(unit)" }
        return fraction % 10 == 0 ? "\(hundredths / 100).\(fraction / 10)\(unit)"
                                  : "\(hundredths / 100).\(String(format: "%02d", fraction))\(unit)"
    }

    /// "42 min ago", "3 h ago", "2 d ago" (the idle session line).
    public static func age(since date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 60 { return "\(max(1, minutes)) min ago" }
        if minutes < 24 * 60 { return "\(minutes / 60) h ago" }
        return "\(minutes / (24 * 60)) d ago"
    }

    /// cached ÷ (cached + new), whole percent; nil when both are 0.
    public static func cacheShare(cached: Int, new: Int) -> Int? {
        let all = cached + new
        guard all > 0 else { return nil }
        return Int((Double(cached) / Double(all) * 100).rounded())
    }

    /// `totals[0]` must be today's. Never says "today" for figures from an earlier day.
    public static func foldedSummary(_ tally: TokenTally, now: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        if let today = tally.totals.first, today.new > 0 || today.cached > 0 {
            var text = "\(count(today.new)) new today"
            if let share = cacheShare(cached: today.cached, new: today.new) { text += " · \(share)% cached" }
            return text
        }
        guard let last = tally.lastUsed, !calendar.isDate(last, inSameDayAs: now) else { return "No tokens yet today" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMM d"
        let day = formatter.string(from: last)
        guard let that = tally.lastUsedDay else { return "Last used \(day)" }
        return "Last used \(day) · \(count(that.new)) new that day"
    }
}
