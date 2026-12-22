import Foundation

/// `Retry-After` as delta-seconds or an HTTP date. Missing, `0`, unparseable or past means the
/// floor (a 429 with `Retry-After: 0` has been observed). Capped so a bad value cannot park the
/// app for days through the persisted `retryAt`.
public enum RetryAfter {
    public static func retryAt(
        header: String?, now: Date,
        floor: TimeInterval = RefreshLimits.floor, cap: TimeInterval = RefreshLimits.maxRetryAfter
    ) -> Date {
        let fallback = now.addingTimeInterval(floor)
        guard let text = header?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return fallback }
        let candidate: Date?
        if let seconds = Double(text) {
            candidate = seconds > 0 ? now.addingTimeInterval(seconds) : nil
        } else {
            candidate = httpDate(text).flatMap { $0 > now ? $0 : nil }
        }
        guard let candidate else { return fallback }
        return min(candidate, now.addingTimeInterval(cap))
    }

    /// The UI words a long wait differently ("Claude asked us to wait").
    public static func isPenaltyBox(retryAt: Date, now: Date) -> Bool {
        retryAt.timeIntervalSince(now) >= RefreshLimits.penaltyBox
    }

    static func httpDate(_ text: String) -> Date? {
        let formats = ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
