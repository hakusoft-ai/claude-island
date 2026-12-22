import Foundation
import TokenMonitorCore

/// Layout and forecast decisions shared by both services. Callers supply only
/// visible windows. A weekly-only plan therefore needs no special plan check.
public struct UsageOverview: Sendable {
    public let lead: UsageWindow?
    public let others: [UsageWindow]
    public let sharedWeeklyReset: Date?
    public let hinted: String?
    public let projection: PaceInfo?
    public let weeklyOnlyRows: Bool
    public let series: BurnSeries?

    public init(_ windows: [UsageWindow], now: Date, forecasts: Bool = true, observedAt: Date? = nil, samples: [HistorySample] = []) {
        let first = windows.first { $0.kind == .session } ?? windows.first { $0.kind == .weeklyAll } ?? windows.first
        let rest = windows.filter { $0.id != first?.id }
        lead = first
        others = rest
        let weekly = rest.allSatisfy {
            switch $0.kind {
            case .weeklyScoped, .weeklyAll: true
            default: false
            }
        }
        weeklyOnlyRows = weekly
        if weekly, let reset = rest.first?.resetsAt, reset > now, rest.allSatisfy({ $0.resetsAt == reset }) {
            sharedWeeklyReset = reset
        } else {
            sharedWeeklyReset = nil
        }
        hinted = forecasts ? Pace.hintedWindowId(windows, now: now, observedAt: observedAt) : nil
        if forecasts, let first {
            let estimate = Pace.projection(for: first, now: now, observedAt: observedAt)
            projection = estimate
            series = BurnSeries(window: first, samples: samples, now: now, projection: estimate)
        } else {
            projection = nil
            series = nil
        }
    }
}

extension CodexReading {
    /// Use the reported window length, never the position in the log. Only
    /// known durations can use the 5-hour and weekly chart axes.
    public var overviewWindows: [UsageWindow] {
        var seen = Set<WindowKind>()
        return windows.map { window in
            var kind: WindowKind
            switch window.windowMinutes {
            case 300: kind = .session
            case 10_080: kind = .weeklyAll
            default: kind = .unknown(window.id)
            }
            if !seen.insert(kind).inserted { kind = .unknown(window.id) }
            return UsageWindow(kind: kind, group: nil, label: kind == .session ? "Session" : window.label,
                               usedPercent: window.usedPercent, resetsAt: window.resetsAt,
                               nominalDuration: window.windowMinutes.map { Double($0) * 60 })
        }
    }
}
