import Foundation

public struct PaceInfo: Equatable, Sendable {
    public let windowStart: Date
    public let resetsAt: Date
    public let elapsedFraction: Double   // 0...1, the "even pace" tick
    public let projectedAtReset: Double  // percent at reset if the current rate holds
    public let runoutAt: Date?           // set only when the limit is reached before the reset
}

/// Pace uses only the current window (five hours or seven days).
/// The raw estimate also drives elapsed-time ticks, even before a forecast is useful.
public enum Pace {
    public static let minimumElapsed = 0.10
    /// Running out less than this before the reset is not worth a warning ("then wait 0 min").
    public static let minimumGap: TimeInterval = 5 * 60

    public static func info(for window: UsageWindow, now: Date) -> PaceInfo? {
        if case .unknown = window.kind { return nil }
        guard let duration = window.nominalDuration, duration > 0, let resetsAt = window.resetsAt else { return nil }
        let start = resetsAt.addingTimeInterval(-duration)
        let elapsed = now.timeIntervalSince(start) / duration
        guard elapsed > 0, elapsed <= 1 else { return nil }
        let used = window.usedPercent / 100
        let projected = used / elapsed
        var runout: Date?
        if used > 0, used < 1, projected > 1 {
            runout = start.addingTimeInterval(duration * (elapsed / used))
        }
        return PaceInfo(
            windowStart: start, resetsAt: resetsAt, elapsedFraction: elapsed,
            projectedAtReset: projected * 100, runoutAt: runout
        )
    }

    /// Normally wait for 10% of the window. For a week that would hide a fast
    /// burn for 16h 48m. Allow an early warning after the same 30-minute warmup
    /// as a session if at least a tenth of the weekly allowance is already gone.
    public static func projection(for window: UsageWindow, now: Date, observedAt: Date? = nil) -> PaceInfo? {
        // The average ends at the observation. Redrawing a card is not a new sample.
        let measured = min(now, observedAt ?? now)
        guard window.usedPercent < 100, !window.hasReset(now: now),
              let info = info(for: window, now: measured),
              info.runoutAt.map({ $0 > now }) ?? true else { return nil }
        if info.elapsedFraction >= minimumElapsed { return info }
        switch window.kind {
        case .weeklyAll, .weeklyScoped:
            guard measured.timeIntervalSince(info.windowStart) >= 30 * 60, window.usedPercent >= 10 else { return nil }
            return warningIfEarlyRunout(info)
        case .session, .unknown:
            return nil
        }
    }

    public static func hint(for window: UsageWindow, now: Date, observedAt: Date? = nil) -> PaceInfo? {
        projection(for: window, now: now, observedAt: observedAt).flatMap(warningIfEarlyRunout)
    }

    private static func warningIfEarlyRunout(_ info: PaceInfo) -> PaceInfo? {
        guard let runout = info.runoutAt, info.resetsAt.timeIntervalSince(runout) >= minimumGap else { return nil }
        return info
    }

    /// The pace hint is shown on one meter: the one that runs out earliest.
    public static func hintedWindowId(_ windows: [UsageWindow], now: Date, observedAt: Date? = nil) -> String? {
        windows
            .compactMap { window in hint(for: window, now: now, observedAt: observedAt).flatMap { info in info.runoutAt.map { (window.id, $0) } } }
            .min { $0.1 < $1.1 }?
            .0
    }
}
