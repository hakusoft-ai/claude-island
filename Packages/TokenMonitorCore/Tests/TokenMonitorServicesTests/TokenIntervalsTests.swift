import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@Suite("Token intervals")
struct TokenIntervalsTests {
    static let now = Date(timeIntervalSince1970: 1_797_876_000) // 2026-12-21T18:00:00Z
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func window(_ kind: WindowKind, reset: TimeInterval?, duration: TimeInterval? = nil, group: String? = nil) -> UsageWindow {
        UsageWindow(kind: kind, group: group, label: "x", usedPercent: 10,
                    resetsAt: reset.map { Self.now.addingTimeInterval($0) }, nominalDuration: duration)
    }

    @Test func claudeIsTodayThenEachWindow() {
        let intervals = TokenIntervals.claude(windows: [window(.session, reset: 7_200), window(.weeklyAll, reset: 86_400)],
                                              now: Self.now, calendar: Self.calendar)
        #expect(intervals.map(\.label) == ["Today", "5-hour window", "This week"])
        #expect(intervals[0].interval == DateInterval(start: Self.now.addingTimeInterval(-18 * 3_600), end: Self.now))
        #expect(intervals[1].interval == DateInterval(start: Self.now.addingTimeInterval(7_200 - 5 * 3_600), end: Self.now))
        #expect(intervals[2].interval == DateInterval(start: Self.now.addingTimeInterval(86_400 - 7 * 86_400), end: Self.now))
    }

    @Test func claudeSkipsHiddenResetlessAndSharedWeeks() {
        let scoped = window(.weeklyScoped(model: "fable"), reset: 90_000)
        let intervals = TokenIntervals.claude(
            windows: [window(.session, reset: nil), window(.weeklyAll, reset: 86_400), scoped],
            hidden: [], now: Self.now, calendar: Self.calendar)
        #expect(intervals.map(\.label) == ["Today", "This week"])   // no reset: skipped; scoped week is the same label
        let hidden = TokenIntervals.claude(windows: [window(.session, reset: 100), window(.weeklyAll, reset: 100)],
                                           hidden: ["weekly"], now: Self.now, calendar: Self.calendar)
        #expect(hidden.map(\.label) == ["Today", "5-hour window"])
        let past = TokenIntervals.claude(windows: [window(.session, reset: -10)], now: Self.now, calendar: Self.calendar)
        #expect(past.map(\.label) == ["Today"])
    }

    @Test func nominalDurationWins() {
        let intervals = TokenIntervals.claude(windows: [window(.unknown("x"), reset: 100, duration: 3 * 86_400)],
                                              now: Self.now, calendar: Self.calendar)
        #expect(intervals.map(\.label) == ["Today", "3-day window"])
    }

    @Test func codexUsesWindowMinutes() {
        let windows = [CodexWindow(id: CodexWindow.primaryId, windowMinutes: 300, usedPercent: 5, resetsAt: Self.now.addingTimeInterval(600)),
                       CodexWindow(id: CodexWindow.secondaryId, windowMinutes: 10_080, usedPercent: 5, resetsAt: Self.now.addingTimeInterval(600)),
                       CodexWindow(id: "codex.third", windowMinutes: nil, usedPercent: 5, resetsAt: Self.now.addingTimeInterval(600))]
        let intervals = TokenIntervals.codex(windows: windows, now: Self.now, calendar: Self.calendar)
        #expect(intervals.map(\.label) == ["Today", "5-hour window", "This week"])
        #expect(intervals[1].interval.start == Self.now.addingTimeInterval(600 - 300 * 60))
    }
}
