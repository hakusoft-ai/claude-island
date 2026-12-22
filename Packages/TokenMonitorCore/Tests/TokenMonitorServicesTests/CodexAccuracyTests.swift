import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@Suite("Codex usage accuracy")
struct CodexAccuracyTests {
    typealias Tree = CodexLogReaderTests.Tree
    private static let day = "2026/12/16"
    private static let now = Date(timeIntervalSince1970: 1_797_470_607) // Dec 16 at 17:23:27 Pacific
    private static let reset = 1_798_037_463

    private func line(_ percent: Int, after seconds: Double = 0, reset: Int = Self.reset, plan: String = "prolite") -> String {
        let timestamp = ISO8601DateFormatter().string(from: Self.now.addingTimeInterval(seconds))
        return CodexLogTests.line(stamp: timestamp,
            primary: #"{"used_percent":\#(percent),"window_minutes":10080,"resets_at":\#(reset)}"#,
            secondary: nil, plan: plan)
    }

    @Test func whitespaceDoesNotChangeTheLimitFilter() {
        func spaced(_ value: String) -> String {
            value.replacingOccurrences(of: #""limit_id":"#, with: #""limit_id" :  "#)
        }
        #expect(CodexLogParser.parse(line: spaced(line(26))) == CodexLogParser.parse(line: line(26)))
        #expect(CodexLogParser.parse(line: spaced(CodexLogTests.line(limit: "premium"))) == nil)
    }

    @Test func simultaneousSessionsDoNotReverseUsageOrDelayAConfirmedCorrection() throws {
        for confirmed in [25, 26] {
            let tree = try Tree()
            let reader = tree.reader()
            try tree.write(Self.day, "a.jsonl", lines: [line(26)], modified: Self.now)
            let first = reader.scan(now: Self.now)
            let later = Self.now.addingTimeInterval(9)
            try tree.write(Self.day, "b.jsonl", lines: [line(25, after: 9, reset: Self.reset + 2)], modified: later)
            let held = reader.scan(previous: first, now: later)
            #expect(held.reading == first.reading)
            #expect(reader.scan(now: later).reading == first.reading)
            #expect(reader.scan(previous: held, now: later.addingTimeInterval(30)).reading?.windows.first?.usedPercent == 25)
            let next = Self.now.addingTimeInterval(26)
            try tree.write(Self.day, "c.jsonl", lines: [line(confirmed, after: 26)], modified: next)
            let latest = reader.scan(previous: held, now: next)
            #expect(latest.reading?.takenAt == next)
            #expect(latest.reading?.windows.first?.usedPercent == Double(confirmed))
        }
    }

    @Test func confirmedDropCannotBounceBackToAnOlderSession() throws {
        let tree = try Tree()
        let reader = tree.reader()
        try tree.write(Self.day, "a.jsonl", lines: [line(26)], modified: Self.now)
        var previous = reader.scan(now: Self.now)
        for i in 1...3 {
            let later = Self.now.addingTimeInterval(Double(i))
            try tree.write(Self.day, "b.jsonl", lines: (1...i).map { line(25, after: Double($0)) }, modified: later)
            previous = reader.scan(previous: previous, now: later)
            #expect(previous.reading?.windows.first?.usedPercent == (i == 1 ? 26 : 25))
        }
    }

    @Test func planOrPeriodChangeAcceptsALowerReadingImmediately() throws {
        for lower in [line(2, after: 1, plan: "plus"), line(2, after: 1, reset: Self.reset + 3600)] {
            let tree = try Tree()
            try tree.write(Self.day, "a.jsonl", lines: [line(26)], modified: Self.now)
            try tree.write(Self.day, "b.jsonl", lines: [lower], modified: Self.now.addingTimeInterval(1))
            #expect(tree.reader().scan(now: Self.now.addingTimeInterval(1)).reading?.windows.first?.usedPercent == 2)
        }
    }

    @Test func coldScanSkipsUnrelatedFilesAndLooksBehindALargeAppend() throws {
        let tree = try Tree()
        let padding = String(repeating: "x", count: 270_000)
        try tree.write(Self.day, "usage.jsonl", lines: [line(26), #"{"pad":"\#(padding)"}"#], modified: Self.now)
        for index in 1...4 {
            try tree.write(Self.day, "\(index).jsonl", lines: ["{}"], modified: Self.now.addingTimeInterval(Double(index)))
        }
        #expect(tree.reader().scan(now: Self.now).reading?.windows.first?.usedPercent == 26)
    }

    @Test func appendBeyondBudgetKeepsTimestampButDeletionDropsTheSource() throws {
        let tree = try Tree()
        var reader = tree.reader()
        reader.tailBytes = 1024
        try tree.write(Self.day, "a.jsonl", lines: [line(25, after: -90)], modified: Self.now.addingTimeInterval(-90))
        let url = try tree.write(Self.day, "b.jsonl", lines: [line(26)], modified: Self.now)
        let first = reader.scan(now: Self.now)
        #expect(first.reading?.takenAt == Self.now)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 120, count: 5000))
        try handle.close()
        let older = Self.now.addingTimeInterval(1900)
        let next = reader.scan(previous: first, now: older)
        #expect(next.reading == first.reading)
        #expect(next.reading?.isStale(now: older) == true)
        try FileManager.default.removeItem(at: url)
        #expect(reader.scan(previous: next, now: older).reading?.windows.first?.usedPercent == 25)
    }

    @Test func completeRecordAtFirstByteOfTailSurvives() throws {
        let tree = try Tree()
        let record = line(26)
        try tree.write(Self.day, "a.jsonl", lines: ["{}", record], modified: Self.now)
        var reader = tree.reader()
        reader.tailBytes = record.utf8.count + 1
        #expect(reader.scan(now: Self.now).reading?.windows.first?.usedPercent == 26)
        reader.tailBytes -= 1
        #expect(reader.scan(now: Self.now).reading == nil)
    }

    @Test func futureEventDoesNotHideEarlierDataOrPoisonAlerts() throws {
        let tree = try Tree()
        let bad = line(99, after: 365 * 86400)
        try tree.write(Self.day, "a.jsonl", lines: [line(95), bad], modified: Self.now)
        let valid = try #require(tree.reader().scan(now: Self.now).reading)
        #expect(valid.windows.first?.usedPercent == 95)
        let future = try #require(CodexLogParser.parse(line: bad))
        #expect(!future.isUsable(now: Self.now))
        #expect(CodexLogParser.parse(line: line(26, after: 15))?.isUsable(now: Self.now) == true)
        let state = CodexAlertState(lastTakenAt: future.takenAt)
        let recovered = CodexAlertRules.evaluate(reading: valid, settings: AlertSettings(), state: state, now: Self.now)
        #expect(recovered.alerts.count == 1)
        #expect(recovered.state.lastTakenAt == Self.now)
        let ignored = CodexAlertRules.evaluate(reading: future, settings: AlertSettings(), state: recovered.state, now: Self.now)
        #expect(ignored.alerts.isEmpty && ignored.state == recovered.state)
    }

    @Test func forecastDoesNotMoveOrWarmUpBetweenObservations() throws {
        let reading = try #require(CodexLogParser.parse(line: line(26)))
        let windows = reading.overviewWindows
        let first = try #require(UsageOverview(windows, now: Self.now, observedAt: Self.now).projection?.runoutAt)
        let later = Self.now.addingTimeInterval(29 * 60)
        let next = UsageOverview(windows, now: later, observedAt: Self.now)
        #expect(next.projection?.runoutAt == first)
        #expect(Pace.hint(for: windows[0], now: later, observedAt: Self.now)?.runoutAt == first)
        #expect(Pace.hint(for: windows[0], now: first, observedAt: Self.now) == nil)
        let start = Date(timeIntervalSince1970: Double(Self.reset) - UsageWindow.weekDuration)
        let warm = start.addingTimeInterval(1800)
        let early = UsageOverview(windows, now: warm, observedAt: start.addingTimeInterval(120))
        #expect(early.hinted == nil && early.projection == nil)
        #expect(UsageOverview(windows, now: warm, observedAt: warm).hinted == "weekly")
    }

    @Test func resetWaitsForActualReadingAndAnActiveZeroWins() throws {
        let reading = try #require(CodexLogParser.parse(line: line(100, reset: Int(Self.now.timeIntervalSince1970))))
        for remaining in [true, false] {
            let section = try #require(CodexSection.make(reading: reading, threshold: 80, showRemaining: remaining, now: Self.now))
            #expect(section.binding.valueText == "–")
            #expect(section.accessibilityValue.contains("waiting for Codex"))
            let island = IslandContent.make(phase: .signedOut, snapshot: nil, choice: nil, showRemaining: remaining,
                                            threshold: 80, now: Self.now, codex: section)
            #expect(island.compact.wings?.right.value == "–")
            #expect(island.compact.wings?.right.fraction == nil)
            let menu = StatusItemModel.make(phase: .signedOut, snapshot: nil, style: .percent, choice: nil, threshold: 80,
                                            now: Self.now, showRemaining: remaining, codex: section, servicesChoice: .codexOnly)
            #expect(menu.services.first?.text == "–")
            let active = CodexWindow(id: CodexWindow.secondaryId, windowMinutes: 300, usedPercent: 0, resetsAt: Self.now.addingTimeInterval(600))
            let mixed = CodexReading(windows: reading.windows + [active], planType: nil, takenAt: Self.now)
            let card = CodexSection.make(reading: mixed, threshold: 80, showRemaining: remaining, now: Self.now)?.binding
            #expect(card?.id == active.id)
            #expect(card?.valueText == (remaining ? "100%" : "0%"))
        }
    }

    @Test func weeklyOverridesAndDedupFollowTheWindowInBothDirections() throws {
        let settings = AlertSettings(thresholds: [CodexWindow.primaryId: [], CodexWindow.secondaryId: [50]])
        let single = try #require(CodexLogParser.parse(line: line(55)))
        let session = CodexWindow(id: CodexWindow.primaryId, windowMinutes: 300, usedPercent: 90,
                                  resetsAt: Self.now.addingTimeInterval(600))
        func dual(_ seconds: Double, _ used: Double) -> CodexReading {
            let weekly = CodexWindow(id: CodexWindow.secondaryId, windowMinutes: 10_080, usedPercent: used,
                                     resetsAt: Date(timeIntervalSince1970: Double(Self.reset + 2)))
            return CodexReading(windows: [session, weekly], planType: "plus", takenAt: Self.now.addingTimeInterval(seconds))
        }
        let initial = CodexAlertRules.evaluate(reading: dual(-60, 40), settings: settings, state: CodexAlertState(), now: Self.now)
        let changed = CodexAlertRules.evaluate(reading: single, settings: settings, state: initial.state, now: Self.now)
        #expect(changed.alerts.map(\.kind) == [.threshold(50, usedPercent: 55)])
        #expect(changed.alerts.first?.windowLabel == "Weekly")
        let restored = CodexAlertRules.evaluate(reading: dual(5, 58), settings: settings, state: changed.state,
                                               now: Self.now.addingTimeInterval(5))
        #expect(restored.alerts.isEmpty)
        let unknown = CodexWindow(id: CodexWindow.secondaryId, windowMinutes: 10_080, usedPercent: 60, resetsAt: nil)
        let duplicate = CodexReading(windows: single.windows + [unknown], planType: nil, takenAt: Self.now)
        #expect(duplicate.alertWindows.map(\.id) == duplicate.windows.map(\.id))
    }

    @Test func weeklyOnlySettingsAndLedgerSurviveUpgrade() throws {
        let old = try #require(CodexLogParser.parse(line: line(55, after: -120)))
        let weekly = old.windows[0]
        let mark = AlertLedger.Mark(percent: 55, resetsAt: weekly.resetsAt)
        let ledger = AlertLedger(fired: [CodexAlertRules.key(weekly, 50)], previous: ["codex|codex.primary": mark])
        let oldState = CodexAlertState(ledger: ledger, lastTakenAt: old.takenAt)
        let restored = try JSONDecoder().decode(CodexAlertState.self, from: JSONEncoder().encode(oldState))
        let reading = try #require(CodexLogParser.parse(line: line(60)))
        let settings = AlertSettings(thresholds: [CodexWindow.primaryId: [50]])
        let migrated = restored.migratedSettings(settings, for: reading)
        #expect(migrated.thresholds == [CodexWindow.secondaryId: [50]])
        let result = CodexAlertRules.evaluate(reading: reading, settings: migrated, state: restored, now: Self.now)
        #expect(result.alerts.isEmpty)
        #expect(result.state.ledger.fired.contains(CodexAlertRules.key(reading.alertWindows[0], 50)))
        #expect(result.state.migratedSettings(settings, for: reading) == settings)
        let both = AlertSettings(thresholds: [CodexWindow.primaryId: [50], CodexWindow.secondaryId: [90]])
        #expect(restored.migratedSettings(both, for: reading) == both)
    }

    @MainActor @Test func resetSchedulingClearsRetiredSlotsButRejectsOlderObservations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tracker = CodexAlertTracker(root: root)
        let settings = AlertSettings()
        let full = try #require(CodexLogParser.parse(line: line(100, after: -10)))
        _ = tracker.ingest(full, settings: settings, now: Self.now)
        let plan = tracker.resetPlan(for: full, settings: settings, now: Self.now)
        #expect(plan.clear == [CodexWindow.primaryId])
        #expect(plan.schedule.map(\.alert.windowId) == [CodexWindow.secondaryId])
        let lower = try #require(CodexLogParser.parse(line: line(12)))
        _ = tracker.ingest(lower, settings: settings, now: Self.now)
        let cleared = tracker.resetPlan(for: lower, settings: settings, now: Self.now)
        #expect(Set(cleared.clear) == [CodexWindow.primaryId, CodexWindow.secondaryId])
        let late = tracker.resetPlan(for: full, settings: settings, now: Self.now)
        #expect(late.schedule.isEmpty && late.clear.isEmpty)
        let partial = CodexReading(windows: lower.alertWindows, planType: "plus", takenAt: Self.now)
        let keep = CodexAlertRules.resetPlan(reading: partial, settings: settings, anchors: [:], now: Self.now)
        #expect(keep.clear == [CodexWindow.secondaryId])
    }
}
