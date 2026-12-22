import Foundation

public struct AlertSettings: Hashable, Sendable, Codable {
    public static let availableThresholds = [50, 75, 90, 100]
    public static let defaultThresholds: Set<Int> = [75, 90, 100]

    /// Per-window overrides; windows not listed use `defaultThresholds`.
    public var thresholds: [String: Set<Int>]
    public var defaults: Set<Int>
    public var resetNotification: Bool
    public var signInNotification: Bool
    public var dataPausedNotification: Bool
    /// "Codex reset notifications": a Codex window that was used up is available again. Codex's per-window thresholds live
    /// in `thresholds` under their own ids (`codex.primary`, `codex.secondary`).
    public var codexResetAlerts: Bool

    public init(
        thresholds: [String: Set<Int>] = [:], defaults: Set<Int> = AlertSettings.defaultThresholds,
        resetNotification: Bool = true, signInNotification: Bool = true, dataPausedNotification: Bool = true,
        codexResetAlerts: Bool = true
    ) {
        self.thresholds = thresholds
        self.defaults = defaults
        self.resetNotification = resetNotification
        self.signInNotification = signInNotification
        self.dataPausedNotification = dataPausedNotification
        self.codexResetAlerts = codexResetAlerts
    }

    /// Settings saved before Codex alerts existed have no `codexResetAlerts`: they keep everything else and get the default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            thresholds: try c.decode([String: Set<Int>].self, forKey: .thresholds),
            defaults: try c.decode(Set<Int>.self, forKey: .defaults),
            resetNotification: try c.decode(Bool.self, forKey: .resetNotification),
            signInNotification: try c.decode(Bool.self, forKey: .signInNotification),
            dataPausedNotification: try c.decode(Bool.self, forKey: .dataPausedNotification),
            codexResetAlerts: try c.decodeIfPresent(Bool.self, forKey: .codexResetAlerts) ?? true)
    }

    public func enabled(for windowId: String) -> Set<Int> {
        (thresholds[windowId] ?? defaults).intersection(Self.availableThresholds)
    }
}

public enum AlertEvent: Equatable, Sendable {
    case threshold(windowId: String, label: String, threshold: Int, usedPercent: Double)
    case windowReset(windowId: String, label: String)
}

/// Dedupe state, persisted per account by StateStore. No secrets.
public struct AlertLedger: Codable, Sendable, Equatable {
    public struct Mark: Codable, Sendable, Equatable {
        public let percent: Double
        public let resetsAt: Date?

        public init(percent: Double, resetsAt: Date?) {
            self.percent = percent
            self.resetsAt = resetsAt
        }
    }

    public private(set) var fired: Set<String>
    public private(set) var previous: [String: Mark]

    public init(fired: Set<String> = [], previous: [String: Mark] = [:]) {
        self.fired = fired
        self.previous = previous
    }
}

/// Fires once per window per reset period: key `accountId + windowId + resetsAt + threshold`.
/// A jump across several thresholds fires only the highest and marks the lower ones.
public enum AlertRules {
    public static func evaluate(
        snapshot: UsageSnapshot, settings: AlertSettings, ledger: AlertLedger, now: Date
    ) -> (events: [AlertEvent], ledger: AlertLedger) {
        let account = snapshot.accountId ?? "unknown"
        var fired = ledger.fired
        var previous = ledger.previous
        var events: [AlertEvent] = []
        for window in snapshot.windows where !window.hasReset(now: now) {
            let markKey = "\(account)|\(window.id)"
            // The same period's reset time wobbles between readings (sub-second from Anthropic, a flip across a whole second);
            // the period is whatever the ledger first saw within `periodTolerance` of it.
            let anchor = anchored(window.resetsAt, before: previous[markKey])
            if settings.resetNotification, let reset = resetEvent(window, before: previous[markKey]) {
                events.append(reset)
            }
            let crossed = settings.enabled(for: window.id)
                .filter { Double($0) <= window.usedPercent }
                .filter { !fired.contains(key(account, window, $0, resetsAt: anchor)) }
            if let highest = crossed.max() {
                events.append(.threshold(windowId: window.id, label: window.label, threshold: highest, usedPercent: window.usedPercent))
                crossed.forEach { fired.insert(key(account, window, $0, resetsAt: anchor)) }
            }
            previous[markKey] = AlertLedger.Mark(percent: window.usedPercent, resetsAt: anchor)
        }
        return (events, AlertLedger(fired: prune(fired, now: now), previous: previous))
    }

    public static func key(_ account: String, _ window: UsageWindow, _ threshold: Int) -> String {
        key(account, window, threshold, resetsAt: window.resetsAt)
    }

    /// `resetsAt` is the period's anchor (see `anchored`), not necessarily the window's raw value.
    public static func key(_ account: String, _ window: UsageWindow, _ threshold: Int, resetsAt: Date?) -> String {
        let reset = resetsAt.map { String(Int($0.timeIntervalSince1970.rounded(.down))) } ?? "none"
        return "\(account)|\(window.id)|\(reset)|\(threshold)"
    }

    /// Reset times within this of each other are one period: Anthropic's `resets_at` jitters by under a second, Codex's by 2 to 7 s.
    public static let periodTolerance: TimeInterval = 120

    /// The period's anchor: the reset time the ledger saw first, kept while later readings stay within the tolerance of it.
    public static func anchored(_ resetsAt: Date?, before: AlertLedger.Mark?) -> Date? {
        guard let resetsAt else { return nil }
        if let known = before?.resetsAt, abs(resetsAt.timeIntervalSince(known)) <= periodTolerance { return known }
        return resetsAt
    }

    /// True when two reset times name the same period (both absent counts as the same).
    public static func samePeriod(_ lhs: Date?, _ rhs: Date?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (lhs?, rhs?): return abs(lhs.timeIntervalSince(rhs)) <= periodTolerance
        default: return false
        }
    }

    /// A window that was at or over 100 % and now has a new reset period below 100 %.
    static func resetEvent(_ window: UsageWindow, before: AlertLedger.Mark?) -> AlertEvent? {
        guard let before, before.percent >= 100, window.usedPercent < 100,
              !samePeriod(before.resetsAt, window.resetsAt) else { return nil }
        return .windowReset(windowId: window.id, label: window.label)
    }

    /// Drops keys whose reset time is more than 8 days old. A day-bucket stamp ("d20431", Codex windows with no reset time)
    /// counts as that day; a legacy "none" stamp can never match a new key, so it goes too.
    public static func prune(_ fired: Set<String>, now: Date) -> Set<String> {
        let horizon = now.timeIntervalSince1970 - 8 * 86_400
        return fired.filter { key in
            let parts = key.split(separator: "|")
            guard parts.count == 4 else { return true }
            if let reset = Double(parts[2]) { return reset >= horizon }
            if parts[2] == "none" { return key.hasPrefix("codex|") ? false : true }
            if parts[2].hasPrefix("d"), let day = Double(parts[2].dropFirst()) { return (day + 1) * 86_400 >= horizon }
            return true
        }
    }
}
