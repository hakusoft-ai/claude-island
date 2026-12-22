import Foundation
import TokenMonitorCore

extension CodexReading {
    /// Keep the original dual-window keys stable for preferences, deduplication and
    /// pending notifications. A weekly limit can occupy either slot in the log.
    public var alertWindows: [CodexWindow] {
        let mapped = windows.map { window in
            let id: String
            switch window.windowMinutes {
            case 300: id = CodexWindow.primaryId
            case 10_080: id = CodexWindow.secondaryId
            default: id = window.id
            }
            return CodexWindow(id: id, windowMinutes: window.windowMinutes,
                               usedPercent: window.usedPercent, resetsAt: window.resetsAt)
        }
        // Do not merge distinct limits if Codex reports an unfamiliar layout.
        return Set(mapped.map(\.id)).count == mapped.count ? mapped : windows
    }

    var weeklyPrimaryOnly: Bool {
        windows.count == 1 && windows.first?.id == CodexWindow.primaryId && windows.first?.windowMinutes == 10_080
    }
}

/// A notification Codex's readings call for (mockups/codex-alerts-age.html 3). Copy is built here, pure and testable.
public struct CodexAlert: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case threshold(Int, usedPercent: Double)
        case reset
    }

    public let kind: Kind
    public let windowId: String
    /// "5-hour", "Weekly".
    public let windowLabel: String
    public let resetsAt: Date?

    /// "Codex 5-hour at 91 %" / "Codex 5-hour limit reached" / "Codex 5-hour is available again".
    public var title: String {
        switch kind {
        case .threshold(let level, let used): return level >= 100 ? "Codex \(windowLabel) limit reached" : "Codex \(windowLabel) at \(Int(min(max(used, 0), 100).rounded())) %"
        case .reset: return "Codex \(windowLabel) is available again"
        }
    }

    /// "Passed your 90 % alert." / "Usage is over the limit until the window resets at 2:15 pm." / "The window has reset."
    public func body(now: Date, format: UsageFormat = UsageFormat()) -> String {
        switch kind {
        case .threshold(let level, _):
            guard level >= 100 else { return "Passed your \(level) % alert." }
            guard let resetsAt else { return "Usage is over the limit until the window resets." }
            let when = format.calendar.isDate(resetsAt, inSameDayAs: now) ? "at \(format.clock(resetsAt))" : "\(format.weekday(resetsAt)) \(format.clock(resetsAt))"
            return "Usage is over the limit until the window resets \(when)."
        case .reset: return "The window has reset."
        }
    }

    /// One notification per window and kind: a newer one replaces an older one still on screen.
    public var identifier: String {
        switch kind {
        case .threshold(let level, _): return "codex.threshold.\(windowId).\(level)"
        case .reset: return "codex.reset.\(windowId)"
        }
    }
}

/// Codex's alert state: the same dedupe ledger Claude uses, plus the timestamp of the last reading looked at.
/// Device-wide (Codex has no account here), stored apart from Claude's per-account `state.json`.
public struct CodexAlertState: Codable, Sendable, Equatable {
    public var ledger: AlertLedger
    public var lastTakenAt: Date?
    // Absent in pre-0.3.3 ledgers, where a weekly-only plan used the primary key.
    var usesDurationKeys: Bool?

    public init(ledger: AlertLedger = AlertLedger(), lastTakenAt: Date? = nil) {
        self.ledger = ledger
        self.lastTakenAt = lastTakenAt
    }
}

extension CodexAlertState {
    fileprivate func legacyWeeklyPrimary(_ reading: CodexReading) -> Bool {
        guard usesDurationKeys != true else { return false }
        guard let lastTakenAt, let reset = ledger.previous["codex|" + CodexWindow.primaryId]?.resetsAt else {
            return reading.weeklyPrimaryOnly
        }
        // A five-hour limit cannot have more than five hours remaining.
        if reset.timeIntervalSince(lastTakenAt) > UsageWindow.sessionDuration + AlertRules.periodTolerance { return true }
        return reading.weeklyPrimaryOnly && AlertRules.samePeriod(reset, reading.windows.first?.resetsAt)
    }

    /// Move an unambiguous legacy override once. Preserve an explicit weekly
    /// preference if both keys already exist.
    public func migratedSettings(_ settings: AlertSettings, for reading: CodexReading) -> AlertSettings {
        guard legacyWeeklyPrimary(reading), settings.thresholds[CodexWindow.secondaryId] == nil,
              let thresholds = settings.thresholds[CodexWindow.primaryId] else { return settings }
        var result = settings
        result.thresholds[CodexWindow.secondaryId] = thresholds
        result.thresholds.removeValue(forKey: CodexWindow.primaryId)
        return result
    }
}

/// A notification the system delivers at the moment a used-up Codex window opens again (the app need not be running, and
/// Codex need not be in use: a log reading only arrives once you use it again).
public struct CodexScheduledReset: Equatable, Sendable {
    public let alert: CodexAlert
    public let fireAt: Date
    /// One per window and period: scheduling it again replaces, never duplicates.
    public let identifier: String

    /// Every scheduled reset notification's identifier starts with this, so they can be listed and cancelled together.
    public static let identifierPrefix = "codex.reset."
}

/// Threshold crossings from Codex's log readings. Same rules as `AlertRules`, with `codex|<windowId>|<period>|<threshold>` keys,
/// where the period is the reset time as first seen (its 2 to 7 s drift between events of one window is ignored).
/// Only a NEW reading (its timestamp moved forward) that is not stale is looked at, so launching with old logs never sends a burst;
/// and the first reading ever seen (or the first after Codex was switched on) only records what it has already passed.
public enum CodexAlertRules {
    public static func evaluate(
        reading: CodexReading, settings: AlertSettings, state: CodexAlertState, now: Date
    ) -> (alerts: [CodexAlert], state: CodexAlertState) {
        var state = state
        if let last = state.lastTakenAt, last.timeIntervalSince(now) > CodexReading.clockTolerance {
            // Do not let one bad timestamp silence the tracker until that future date.
            state.ledger = AlertLedger()
            state.lastTakenAt = .distantPast
        }
        if let last = state.lastTakenAt, reading.takenAt <= last { return ([], state) }
        guard !reading.isStale(now: now) else { return ([], state) }      // an old reading is not news; the next fresh one is
        let silent = state.lastTakenAt == nil
        var fired = state.ledger.fired
        var previous = state.ledger.previous
        var alerts: [CodexAlert] = []
        if state.legacyWeeklyPrimary(reading) {
            let primary = "codex|" + CodexWindow.primaryId
            let secondary = "codex|" + CodexWindow.secondaryId
            if let mark = previous.removeValue(forKey: primary) {
                previous[secondary] = mark
                let prefix = primary + "|" + period(mark.resetsAt, takenAt: state.lastTakenAt) + "|"
                for key in fired where key.hasPrefix(prefix) {
                    fired.insert(secondary + key.dropFirst(primary.count))
                }
            }
        }
        for window in reading.alertWindows {
            let markKey = "codex|\(window.id)"
            let anchor = AlertRules.anchored(window.resetsAt, before: previous[markKey])
            if window.hasReset(now: now) {
                // The logged figure belongs to the window that just ended; its "available again" notice was scheduled for the reset.
                previous[markKey] = AlertLedger.Mark(percent: 0, resetsAt: anchor)
                continue
            }
            let stamp = period(anchor, takenAt: reading.takenAt)
            let crossed = settings.enabled(for: window.id)
                .filter { Double($0) <= window.usedPercent }
                .filter { !fired.contains(key(window, $0, period: stamp)) }
            if let highest = crossed.max() {
                if !silent {
                    alerts.append(alert(.threshold(highest, usedPercent: window.usedPercent), window, resetsAt: window.resetsAt))
                }
                crossed.forEach { fired.insert(key(window, $0, period: stamp)) }
            }
            previous[markKey] = AlertLedger.Mark(percent: window.usedPercent, resetsAt: anchor)
        }
        let ledger = AlertLedger(fired: AlertRules.prune(fired, now: now), previous: previous)
        state.ledger = ledger
        state.lastTakenAt = reading.takenAt
        state.usesDurationKeys = true
        return (alerts, state)
    }

    /// `codex|codex.primary|1733000000|90`: once per window per reset period. `period` comes from `period(_:takenAt:)`.
    public static func key(_ window: CodexWindow, _ threshold: Int, period: String? = nil) -> String {
        "codex|\(window.id)|\(period ?? Self.period(window.resetsAt, takenAt: nil))|\(threshold)"
    }

    /// The period stamp: the reset time in whole seconds, or `d<day>` (UTC days since 1970) for a window with no reset time,
    /// so it can fire again on another day instead of once forever.
    static func period(_ resetsAt: Date?, takenAt: Date?) -> String {
        if let resetsAt { return String(Int(resetsAt.timeIntervalSince1970.rounded(.down))) }
        let day = Int(((takenAt ?? Date()).timeIntervalSince1970 / 86_400).rounded(.down))
        return "d\(day)"
    }

    /// What to hand the system after a reading: the "available again" notifications to schedule (one per used-up window that has not
    /// reset yet, for the moment it does) and the windows whose pending ones must go (a fresh reading below 100 %: the period ended early).
    /// A stale reading changes nothing: Codex sitting unused is exactly when a scheduled reset must stay scheduled.
    /// `anchors` are the periods the ledger knows (`state.ledger.previous`), so the identifier survives the reset-time drift.
    public static func resetPlan(
        reading: CodexReading, settings: AlertSettings, anchors: [String: AlertLedger.Mark], now: Date
    ) -> (schedule: [CodexScheduledReset], clear: [String]) {
        guard settings.codexResetAlerts else { return ([], []) }      // the app cancels every pending one when the setting goes off
        guard !reading.isStale(now: now) else { return ([], []) }
        var schedule: [CodexScheduledReset] = []
        // A weekly primary replaces the five-hour slot. A lone secondary, on
        // the other hand, could just be a partial dual-window observation.
        var clear: [String] = reading.weeklyPrimaryOnly ? [CodexWindow.primaryId] : []
        for window in reading.alertWindows {
            guard window.usedPercent >= 100, let raw = window.resetsAt, raw > now else { clear.append(window.id); continue }
            let anchor = AlertRules.anchored(raw, before: anchors["codex|\(window.id)"]) ?? raw
            let fireAt = max(raw, anchor)                     // a drifting estimate must not announce a window a few seconds from open
            schedule.append(CodexScheduledReset(
                alert: alert(.reset, window, resetsAt: nil), fireAt: fireAt,
                identifier: CodexScheduledReset.identifierPrefix + "\(window.id).\(Int(anchor.timeIntervalSince1970))"))
        }
        return (schedule, clear)
    }

    public static func scheduledResets(
        reading: CodexReading, settings: AlertSettings, anchors: [String: AlertLedger.Mark], now: Date
    ) -> [CodexScheduledReset] {
        resetPlan(reading: reading, settings: settings, anchors: anchors, now: now).schedule
    }

    private static func alert(_ kind: CodexAlert.Kind, _ window: CodexWindow, resetsAt: Date?) -> CodexAlert {
        CodexAlert(kind: kind, windowId: window.id, windowLabel: window.label, resetsAt: resetsAt)
    }
}

/// Holds Codex's alert state across readings and relaunches (`codex-alerts.json`, 0600, no secrets).
@MainActor
public final class CodexAlertTracker {
    private let store: FileStateStore
    private let url: URL
    public private(set) var state: CodexAlertState

    public init(root: URL) {
        store = FileStateStore(root: root)
        url = root.appendingPathComponent("codex-alerts.json")
        state = store.read(CodexAlertState.self, at: url) ?? CodexAlertState()
    }

    /// Codex was just switched on: whatever its next reading has already passed is recorded, not announced.
    public func startSilently() {
        guard state.lastTakenAt != nil else { return }
        state.lastTakenAt = nil
        store.write(state, to: url)
    }

    /// The reset notifications this reading calls for (call after `ingest`, which anchors the periods).
    public func resetPlan(for reading: CodexReading, settings: AlertSettings, now: Date) -> (schedule: [CodexScheduledReset], clear: [String]) {
        guard state.lastTakenAt == reading.takenAt else { return ([], []) }
        return CodexAlertRules.resetPlan(reading: reading, settings: settings, anchors: state.ledger.previous, now: now)
    }

    /// Looks at a reading the Codex scan just produced; returns what to notify and remembers it.
    public func ingest(_ reading: CodexReading, settings: AlertSettings, now: Date) -> [CodexAlert] {
        let result = CodexAlertRules.evaluate(reading: reading, settings: settings, state: state, now: now)
        if result.state != state {
            state = result.state
            store.write(state, to: url)
        }
        return result.alerts
    }
}
