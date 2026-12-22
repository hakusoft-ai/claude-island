import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorServices

@Suite("Usage overview")
struct UsageOverviewTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(_ kind: WindowKind, _ percent: Double, left: Double = 0.5) -> UsageWindow {
        let duration = kind == .session ? UsageWindow.sessionDuration : UsageWindow.weekDuration
        return UsageWindow(kind: kind, group: nil, label: kind.windowId, usedPercent: percent,
                           resetsAt: now.addingTimeInterval(duration * left), nominalDuration: duration)
    }

    @Test func earlyCodexWeekWarnsInBarsAndPaceWithoutHistory() throws {
        let now = Date(timeIntervalSince1970: 1_797_470_460) // Wed Dec 16, 5:21 pm Pacific
        let reading = DemoCodex.earlyWeekly.reading(now: now)
        let windows = reading.overviewWindows
        let overview = UsageOverview(windows, now: now, forecasts: !reading.isStale(now: now))
        #expect(overview.hinted == "weekly") // Bars and Rings
        #expect(overview.series == nil)
        let projection = try #require(overview.projection)
        #expect(projection.elapsedFraction == 0.0625)
        #expect(projection.projectedAtReset == 400)
        let deadline = try #require(projection.runoutAt)
        #expect(deadline == now.addingTimeInterval(31.5 * 3600))
        let format = UsageFormat(timeZone: try #require(TimeZone(identifier: "America/Los_Angeles")), hourCycle: .h12)
        let parts = PaceForecast.cardParts(resetsAt: projection.resetsAt, runout: deadline, now: now, format: format)
        #expect(parts.deadline == "12:51 am on Friday")
        let stale = UsageOverview(windows, now: now, forecasts: false)
        #expect(stale.hinted == nil)
        #expect(stale.projection == nil)
    }

    @Test func weeklyOnlyAndDistinctResets() {
        let weekly = window(.weeklyAll, 20)
        let fable = window(.weeklyScoped(model: "fable"), 70)
        let weeklyOnly = UsageOverview([fable, weekly], now: now)
        #expect(weeklyOnly.lead == weekly)
        #expect(weeklyOnly.others == [fable])
        #expect(weeklyOnly.hinted == fable.id)
        #expect(weeklyOnly.projection?.projectedAtReset == 40)
        let session = window(.session, 38)
        let all = UsageOverview([weekly, fable, session], now: now)
        #expect(all.lead == session)
        #expect(all.sharedWeeklyReset == weekly.resetsAt)
        let split = UsageOverview([session, fable, window(.weeklyAll, 20, left: 0.2)], now: now)
        #expect(split.sharedWeeklyReset == nil)
    }

    @Test func projectionRequiresFreshActiveWindowAndEnoughTime() {
        let stale = UsageOverview([window(.session, 95)], now: now, forecasts: false)
        #expect(stale.hinted == nil)
        #expect(stale.projection == nil)
        #expect(UsageOverview([], now: now).lead == nil)
        for w in [window(.session, 12, left: 0.96), window(.session, 35, left: 0), window(.weeklyAll, 105)] {
            #expect(UsageOverview([w], now: now).projection == nil)
        }
    }

    @Test func chartRejectsOtherLimitsOldWindowsAndSparseReadings() throws {
        let session = window(.session, 25)
        let reset = try #require(session.resetsAt)
        func sample(age: Double, id: String = "session", offset: Double = 0) -> HistorySample {
            HistorySample(ts: now.addingTimeInterval(-age), windowId: id, usedPercent: 10, resetsAt: reset.addingTimeInterval(offset))
        }
        let unrelated = [sample(age: 4500, id: "weekly"), sample(age: 4600, offset: -3600),
                         sample(age: 9100), sample(age: -600)]
        #expect(UsageOverview([session], now: now, samples: unrelated).series == nil)
        #expect(UsageOverview([session], now: now, samples: [sample(age: 1)]).series == nil)
        let valid = unrelated + [sample(age: 4500)]
        #expect(UsageOverview([session], now: now, forecasts: false, samples: valid).series == nil)
        let chart = try #require(UsageOverview([session], now: now, samples: valid).series)
        #expect(chart.points == [CGPoint(x: 0.25, y: 0.1), CGPoint(x: 0.5, y: 0.25)])
        #expect(chart.reading(at: 0.1) == nil)
        #expect(chart.reading(at: 0.31) == chart.points.first)
        #expect(chart.reading(at: 0.75) == CGPoint(x: 0.75, y: 0.375))
        #expect(chart.date(at: 1) == reset)
    }

    @Test func forecastStopsAtRunoutAndDoesNotExtendEarlyReadings() throws {
        let session = window(.session, 80)
        let sample = HistorySample(ts: now.addingTimeInterval(-500), windowId: session.id, usedPercent: 8, resetsAt: nil)
        let chart = try #require(UsageOverview([session], now: now, samples: [sample]).series)
        #expect(chart.projection == CGPoint(x: 0.625, y: 1))
        #expect(chart.reading(at: 0.626) == nil)
        let early = try #require(UsageOverview([window(.session, 17, left: 0.95)], now: now, samples: [sample]).series)
        #expect(early.projection == nil)
        #expect(early.reading(at: 0.06) == nil)
    }

    @Test func codexUsesReportedDurationsAndKeepsUniqueIdentifiers() {
        func limit(_ id: String, _ minutes: Int) -> CodexWindow {
            CodexWindow(id: id, windowMinutes: minutes, usedPercent: 40, resetsAt: now.addingTimeInterval(3600))
        }
        let reading = CodexReading(windows: [limit("a", 10080), limit("b", 300), limit("c", 300), limit("d", 90)],
                                   planType: nil, takenAt: now)
        let values = reading.overviewWindows
        #expect(values.map(\.kind) == [.weeklyAll, .session, .unknown("c"), .unknown("d")])
        #expect(values[1].nominalDuration == UsageWindow.sessionDuration)
        #expect(UsageOverview(values, now: now).lead == values[1])
    }
}
