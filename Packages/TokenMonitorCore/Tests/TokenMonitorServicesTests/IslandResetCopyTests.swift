import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Approved mockup `mockups/island-reset-copy.html`, variant B (2026-11-20): the island's reset column says
/// when the window resets, as a clock time; a countdown only in the last hour. t0 is Thu 1:46 pm, Los Angeles.
struct IslandResetCopyTests {
    static let zone = TimeZone(identifier: "America/Los_Angeles")!
    static let h12 = UsageFormat(timeZone: zone, hourCycle: .h12)
    static let h24 = UsageFormat(timeZone: zone, hourCycle: .h24)

    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 11) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func lastHourCountsDown() {
        #expect(Self.h12.islandResetText(t0.addingTimeInterval(42 * 60), now: t0) == "Resets in 42 min")
    }

    @Test func laterTodayShowsTheClockTime() {
        #expect(Self.h12.islandResetText(t0.addingTimeInterval(3600), now: t0) == "Resets 2:46 pm")
        #expect(Self.h12.islandResetText(Self.at(19, 17), now: t0) == "Resets 5 pm")
        #expect(Self.h24.islandResetText(Self.at(19, 16, 55), now: t0) == "Resets 16:55")
    }

    @Test func anotherDayThisWeekShowsTheWeekday() {
        #expect(Self.h12.islandResetText(Self.at(20, 10), now: t0) == "Resets Fri 10 am")
        #expect(Self.h12.islandResetText(Self.at(23, 10), now: t0) == "Resets Mon 10 am")
    }

    @Test func aWeekOrMoreAwayShowsTheDate() {
        #expect(Self.h12.islandResetText(Self.at(1, 0, month: 12), now: t0) == "Resets Dec 1")
    }

    @Test func islandRowsUseTheNewCopy() {
        let snapshot = BannerAndNotchTests.snapshot([34, 14], reset: Self.at(19, 17))
        let content = IslandContent.make(phase: .ok, snapshot: snapshot, notice: nil, choice: nil, hidden: [], showRemaining: false,
                                         threshold: 80, now: t0, format: Self.h12)
        guard case .rows(_, let rows) = content.panel else { Issue.record("no rows"); return }
        #expect(rows.map(\.resetText) == ["Resets 5 pm", "Resets 5 pm"])
    }
}
