import Foundation

/// When the API keys refresh loop looks again. It sleeps until the data is due, not for a fixed tick, so a refresh
/// that the popover triggered does not leave the next one up to a whole interval late.
public enum APIKeysSchedule {
    /// Automatic refreshes are at most this far apart.
    public static let interval: TimeInterval = 15 * 60
    /// Never spin: the shortest sleep.
    public static let minimumWait: TimeInterval = 30

    /// Seconds to sleep. `retryNotBefore == .distantFuture` means "stopped until a new key is saved" (a refused key or
    /// a request Anthropic won't accept): nothing to wake for, so it sleeps a full interval and re-checks.
    public static func wait(now: Date, lastFetchedAt: Date?, retryNotBefore: Date?) -> TimeInterval {
        if let retryNotBefore {
            if retryNotBefore == .distantFuture { return interval }
            if retryNotBefore > now { return max(retryNotBefore.timeIntervalSince(now), minimumWait) }
        }
        guard let lastFetchedAt else { return 2 * minimumWait }     // the first fetch is still in flight
        return max(lastFetchedAt.addingTimeInterval(interval).timeIntervalSince(now), minimumWait)
    }
}
