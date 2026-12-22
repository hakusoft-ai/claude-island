import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Approved mockup "Run-out forecast copy", island variant A. t0 is Thu 2026-11-19 1:46 pm, Los Angeles.
struct PaceForecastTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)

    static func session(_ used: Double, resetIn: TimeInterval) -> UsageWindow {
        UsageWindow(kind: .session, group: "session", label: "Session", usedPercent: used,
                    resetsAt: t0.addingTimeInterval(resetIn), nominalDuration: 5 * 3600)
    }

    static func weekly(_ used: Double, resetIn: TimeInterval) -> UsageWindow {
        UsageWindow(kind: .weeklyAll, group: "weekly", label: "Weekly", usedPercent: used,
                    resetsAt: t0.addingTimeInterval(resetIn), nominalDuration: UsageWindow.weekDuration)
    }

    static func content(_ window: UsageWindow, threshold: Double = 80) -> IslandContent {
        let snapshot = UsageSnapshot(accountId: "a", accountEmail: nil, windows: [window], spend: nil, plan: nil,
                                     source: .fixture, fetchedAt: t0, schemaWarnings: [])
        return IslandContent.make(phase: .ok, snapshot: snapshot, choice: nil, threshold: threshold, now: t0, format: format)
    }

    @Test func weeklyOverPaceNamesTheDay() throws {
        let content = Self.content(Self.weekly(70, resetIn: 3 * 86_400))
        #expect(content.verdict?.text == "Over pace")
        let forecast = try #require(content.forecast)
        #expect(forecast.text == "At this rate, you will run out of weekly tokens by 6:54 am on Saturday.")
        #expect(forecast.detail == "then wait 1d 7h")   // Sat 6:54 am to Sun 1:46 pm, about 31 hours
    }

    @Test func sessionOverPaceRunsOutToday() throws {
        let content = Self.content(Self.session(70, resetIn: 2 * 3600))
        #expect(content.verdict?.text == "Over pace")
        let forecast = try #require(content.forecast)
        // 3 of 5 hours gone at 70 %: out at 3:03 pm, 43 minutes before the 3:46 pm reset.
        #expect(forecast.text == "At this rate, you will run out of session tokens by 3:03 pm today.")
        #expect(forecast.detail == "then wait 43 min")
    }

    @Test func onPaceNearAndAtLimitHaveNoForecast() {
        #expect(Self.content(Self.weekly(34, resetIn: 86_400)).forecast == nil)
        #expect(Self.content(Self.weekly(91, resetIn: 86_400)).forecast == nil)
        #expect(Self.content(Self.weekly(100, resetIn: 86_400)).forecast == nil)
    }

    @Test func expandedHeightMakesRoomForTheForecast() {
        let over = Self.content(Self.weekly(70, resetIn: 3 * 86_400))
        #expect(over.forecast != nil)
        var plain = over
        plain.forecast = nil
        #expect(over.expandedHeight == plain.expandedHeight + 24)
    }

    @Test func cardUsesLocalClockAndSwitchesDayAtMidnight() {
        let format = UsageFormat(timeZone: Self.format.calendar.timeZone, hourCycle: .h24)
        let midnight = format.calendar.startOfDay(for: t0.addingTimeInterval(86_400))
        #expect(PaceForecast.short(runout: midnight.addingTimeInterval(-60), now: t0, format: format)
                == "At this rate, you will run out of tokens by 23:59 today")
        #expect(PaceForecast.short(runout: midnight, now: t0, format: format)
                == "At this rate, you will run out of tokens by 00:00 on Friday")
    }

    @Test func cardSentenceNamesTheWaitForTheReset() {
        let runout = t0.addingTimeInterval(86_400), reset = t0.addingTimeInterval(86_400 + 20 * 3600)
        let parts = PaceForecast.cardParts(resetsAt: reset, runout: runout, now: t0, format: Self.format)
        #expect(parts.deadline == "1:46 pm on Friday")
        #expect(PaceForecast.wait(resetsAt: reset, runout: runout) == "then wait 20h")
        #expect(PaceForecast.card(resetsAt: reset, runout: runout, now: t0, format: Self.format)
                == "At this rate, you will run out of tokens by 1:46 pm on Friday, then wait 20h for the reset.")
    }

    /// A wait of 3 d 11 h used to read "3 days", which lands half a day short of the reset.
    @Test func waitsOfADayOrMoreKeepTheHours() {
        #expect(UsageFormat.gap(20 * 3600) == "20h")
        #expect(UsageFormat.gap(2 * 3600 + 14 * 60) == "2h 14m")
        #expect(UsageFormat.gap(24 * 3600) == "1 day")
        #expect(UsageFormat.gap(31 * 3600) == "1d 7h")
        #expect(UsageFormat.gap(3 * 86_400 + 11 * 3600) == "3d 11h")
        #expect(UsageFormat.gap(3 * 86_400 + 10 * 60) == "3 days")
        let runout = t0, reset = t0.addingTimeInterval(3 * 86_400 + 11 * 3600)
        #expect(PaceForecast.wait(resetsAt: reset, runout: runout) == "then wait 3d 11h")
    }

    @Test func whenAtSaysTodayOrTheWeekday() {
        let today = t0.addingTimeInterval(3600)
        let later = t0.addingTimeInterval(2 * 86_400)
        #expect(Self.format.whenAt(today, now: t0) == "today at \(Self.format.clock(today))")
        #expect(Self.format.whenAt(later, now: t0) == "\(Self.format.weekday(later)) at \(Self.format.clock(later))")
        #expect(Self.format.whenAt(later, now: t0).hasPrefix("Sat at "))
    }

    @Test func headlinePaceTitleAndDetail() {
        let window = Self.weekly(70, resetIn: 3 * 86_400)
        let headline = Headline.make([window], threshold: 80, now: t0, format: Self.format)
        #expect(headline.mood == .pace)
        #expect(headline.title == "At this rate, you will run out of weekly tokens by 6:54 am on Saturday.")
        #expect(headline.detail == "That is 1d 7h before the limit resets Sun at 1:46 pm.")   // gap = reset - runout, not a countdown
    }

    /// Running out a couple of minutes before the reset is not worth a warning, and never reads "then wait 0 min".
    @Test func aRunoutJustBeforeTheResetIsNotForecast() {
        // 5 h session, 4 h 59 m gone, 99.8 %: out well under 5 min before the reset.
        let window = UsageWindow(kind: .session, group: "session", label: "Session", usedPercent: 99.8,
                                 resetsAt: t0.addingTimeInterval(60), nominalDuration: 5 * 3600)
        #expect(Pace.info(for: window, now: t0)?.runoutAt != nil)
        #expect(Pace.hint(for: window, now: t0) == nil)
        let content = Self.content(window)
        #expect(content.forecast == nil)
        #expect(content.verdict?.text != "Over pace")
        #expect(!Headline.make([window], threshold: 80, now: t0, format: Self.format).detail.contains("before the limit resets"))
        // Ten minutes early still warns.
        let early = UsageWindow(kind: .session, group: "session", label: "Session", usedPercent: 96,
                                resetsAt: t0.addingTimeInterval(1_200), nominalDuration: 5 * 3600)
        #expect(Pace.hint(for: early, now: t0) != nil)
    }

    @Test func staleIslandSuppressesEarlyWeeklyForecast() {
        let window = Self.weekly(25, resetIn: UsageWindow.weekDuration - 10.5 * 3600)
        #expect(Self.content(window).forecast != nil)
        let snapshot = UsageSnapshot(accountId: "a", accountEmail: nil, windows: [window], spend: nil, plan: nil,
                                     source: .fixture, fetchedAt: t0.addingTimeInterval(-3600), schemaWarnings: [])
        let stale = IslandContent.make(phase: .stale(.offline), snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format)
        #expect(stale.forecast == nil)
    }

    @Test func aStaleIslandNeverGlows() {
        let snapshot = UsageSnapshot(accountId: "a", accountEmail: nil, windows: [Self.weekly(95, resetIn: 86_400)], spend: nil, plan: nil,
                                     source: .fixture, fetchedAt: t0, schemaWarnings: [])
        let stale = IslandContent.make(phase: .stale(.offline), snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format)
        #expect(stale.compact.dimmed && stale.compact.glow == nil)
        #expect(IslandContent.make(phase: .ok, snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format).compact.glow != nil)
    }
}
