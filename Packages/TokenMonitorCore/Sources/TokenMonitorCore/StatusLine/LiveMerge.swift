import Foundation

/// Where one window's number came from.
public enum WindowSource: Equatable, Sendable {
    case liveFeed
    case anthropic
}

/// The one place the live feed and the endpoint snapshot are combined, so the popover, the
/// status item and the island always show the same numbers.
public enum LiveMerge {
    public struct Result: Equatable, Sendable {
        public let snapshot: UsageSnapshot
        public let sources: [String: WindowSource]   // keyed by window id
    }

    /// Newest wins: a live feed that arrived after the snapshot was fetched overrides the session and
    /// weekly-all usedPercent and resetsAt, however old it is (Claude Code only writes it while a session
    /// is exchanging messages, so gaps of minutes are normal). A window whose live `resetsAt` has already
    /// passed at `now` keeps the endpoint value, because that window has reset since Claude Code reported.
    /// Scoped windows (Fable, Opus, unknown) always keep the endpoint value.
    public static func merge(_ snapshot: UsageSnapshot, live: LiveLimits?, now: Date) -> Result {
        let applies = live.map { $0.receivedAt > snapshot.fetchedAt && sameAccount($0, snapshot) } ?? false
        var sources: [String: WindowSource] = [:]
        let windows = snapshot.windows.map { window -> UsageWindow in
            sources[window.id] = .anthropic
            guard applies, let live, let entry = entry(for: window, in: live),
                  (entry.resetsAt ?? .distantFuture) > now else { return window }
            sources[window.id] = .liveFeed
            return UsageWindow(
                kind: window.kind, group: window.group, label: window.label, usedPercent: entry.usedPercent,
                resetsAt: entry.resetsAt ?? window.resetsAt, nominalDuration: window.nominalDuration,
                severity: window.severity, isActive: window.isActive
            )
        }
        guard applies else { return Result(snapshot: snapshot, sources: sources) }
        let merged = UsageSnapshot(
            accountId: snapshot.accountId, accountEmail: snapshot.accountEmail, windows: windows,
            spend: snapshot.spend, plan: snapshot.plan, source: snapshot.source,
            fetchedAt: snapshot.fetchedAt, schemaWarnings: snapshot.schemaWarnings,
            credits: snapshot.credits, creditsReadAt: snapshot.creditsReadAt
        )
        return Result(snapshot: merged, sources: sources)
    }

    /// A feed stamped with another account (Claude Code was signed in elsewhere when it wrote) never
    /// merges. An unstamped feed or a snapshot without an account id cannot be told apart, so it merges.
    static func sameAccount(_ live: LiveLimits, _ snapshot: UsageSnapshot) -> Bool {
        guard let liveAccount = live.accountId, let snapshotAccount = snapshot.accountId else { return true }
        return liveAccount == snapshotAccount
    }

    private static func entry(for window: UsageWindow, in live: LiveLimits) -> LiveLimits.Entry? {
        switch window.kind {
        case .session: return live.fiveHour
        case .weeklyAll: return live.sevenDay
        default: return nil
        }
    }
}
