import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// mockups/codex-alerts-age.html 2 and 3: Codex thresholds, resets and their copy.
@Suite("Codex alerts")
struct CodexAlertTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)
    static let reset5 = t0.addingTimeInterval(3 * 3600)
    static let resetWeek = t0.addingTimeInterval(5 * 86_400)

    static func reading(_ primary: Double, _ secondary: Double = 10, takenAgo: Double = 60, reset: Date = reset5) -> CodexReading {
        CodexReading(
            windows: [CodexWindow(id: "codex.primary", windowMinutes: 300, usedPercent: primary, resetsAt: reset),
                      CodexWindow(id: "codex.secondary", windowMinutes: 10_080, usedPercent: secondary, resetsAt: resetWeek)],
            planType: "plus", takenAt: t0.addingTimeInterval(-takenAgo))
    }

    /// A ledger that has seen readings before (the very first reading ever only records what it has passed).
    static let seen = CodexAlertState(lastTakenAt: t0.addingTimeInterval(-86_400))

    static func run(_ readings: [CodexReading], settings: AlertSettings = AlertSettings(), now: Date = t0, from start: CodexAlertState = seen) -> [[CodexAlert]] {
        var state = start
        return readings.map {
            let result = CodexAlertRules.evaluate(reading: $0, settings: settings, state: state, now: now)
            state = result.state
            return result.alerts
        }
    }

    @Test func crossingAThresholdFiresOnceForTheHighestOne() {
        let out = Self.run([Self.reading(60, takenAgo: 300), Self.reading(91, takenAgo: 200), Self.reading(93, takenAgo: 100)])
        #expect(out[0].isEmpty)
        #expect(out[1].map(\.kind) == [.threshold(90, usedPercent: 91)])
        #expect(out[2].isEmpty)
    }

    @Test func aJumpAcrossSeveralThresholdsFiresOnlyTheHighest() {
        let out = Self.run([Self.reading(100)])
        #expect(out[0].map(\.kind) == [.threshold(100, usedPercent: 100)])
    }

    @Test func onlyEnabledThresholdsFire() {
        var settings = AlertSettings()
        settings.thresholds["codex.primary"] = [50]
        let out = Self.run([Self.reading(95)], settings: settings)
        #expect(out[0].map(\.kind) == [.threshold(50, usedPercent: 95)])
    }

    @Test func theSameReadingIsNeverLookedAtTwice() {
        let reading = Self.reading(95)
        var state = Self.seen
        let first = CodexAlertRules.evaluate(reading: reading, settings: AlertSettings(), state: state, now: t0)
        state = first.state
        #expect(first.alerts.count == 1)
        // Same timestamp, even with a different ledger: nothing.
        let again = CodexAlertRules.evaluate(reading: reading, settings: AlertSettings(), state: CodexAlertState(lastTakenAt: reading.takenAt), now: t0)
        #expect(again.alerts.isEmpty)
    }

    @Test func aNewPeriodFiresAgain() {
        let nextReset = Self.reset5.addingTimeInterval(5 * 3600)
        let out = Self.run([Self.reading(95, takenAgo: 300), Self.reading(95, takenAgo: 60, reset: nextReset)])
        #expect(out[0].count == 1 && out[1].count == 1)
    }

    @Test func aStaleReadingNeverAlertsAndDoesNotAdvanceState() {
        let old = Self.reading(99, takenAgo: 31 * 60)
        let result = CodexAlertRules.evaluate(reading: old, settings: AlertSettings(), state: Self.seen, now: t0)
        #expect(result.alerts.isEmpty)
        #expect(result.state == Self.seen)
        let edge = Self.reading(99, takenAgo: 29 * 60)
        #expect(!CodexAlertRules.evaluate(reading: edge, settings: AlertSettings(), state: Self.seen, now: t0).alerts.isEmpty)
    }

    // MARK: resets are scheduled, not noticed late

    @Test func theEvaluatorNeverFiresAResetItself() {
        let next = Self.reset5.addingTimeInterval(5 * 3600)
        let out = Self.run([Self.reading(100, takenAgo: 300), Self.reading(4, takenAgo: 60, reset: next)])
        #expect(out[1].isEmpty)                  // the scheduled notification already announced it
    }

    @Test func aUsedUpWindowSchedulesItsResetForTheMomentItOpens() throws {
        let state = CodexAlertRules.evaluate(reading: Self.reading(100), settings: AlertSettings(), state: Self.seen, now: t0).state
        let plan = CodexAlertRules.scheduledResets(reading: Self.reading(100), settings: AlertSettings(), anchors: state.ledger.previous, now: t0)
        let item = try #require(plan.first)
        #expect(plan.count == 1 && item.fireAt == Self.reset5)
        #expect(item.alert.title == "Codex 5-hour is available again" && item.alert.body(now: t0) == "The window has reset.")
        #expect(item.identifier == "codex.reset.codex.primary.\(Int(Self.reset5.timeIntervalSince1970))")
        #expect(item.identifier.hasPrefix(CodexScheduledReset.identifierPrefix))
    }

    @Test func schedulingIsOncePerPeriodEvenWhenTheResetTimeDrifts() throws {
        var state = Self.seen
        var identifiers = Set<String>()
        for (index, drift) in [0.0, 3, -4, 7, -2].enumerated() {
            let reading = Self.reading(100, takenAgo: Double(300 - index * 10), reset: Self.reset5.addingTimeInterval(drift))
            state = CodexAlertRules.evaluate(reading: reading, settings: AlertSettings(), state: state, now: t0).state
            for item in CodexAlertRules.scheduledResets(reading: reading, settings: AlertSettings(), anchors: state.ledger.previous, now: t0) {
                identifiers.insert(item.identifier)
            }
        }
        #expect(identifiers.count == 1)
    }

    @Test func noScheduleBelowTheLimitOrWithResetAlertsOffOrAfterTheReset() {
        let anchors: [String: AlertLedger.Mark] = [:]
        #expect(CodexAlertRules.scheduledResets(reading: Self.reading(99), settings: AlertSettings(), anchors: anchors, now: t0).isEmpty)
        var off = AlertSettings()
        off.codexResetAlerts = false
        #expect(CodexAlertRules.scheduledResets(reading: Self.reading(100), settings: off, anchors: anchors, now: t0).isEmpty)
        #expect(CodexAlertRules.scheduledResets(reading: Self.reading(100, reset: t0.addingTimeInterval(-5)), settings: AlertSettings(), anchors: anchors, now: t0).isEmpty)
        #expect(CodexAlertRules.scheduledResets(reading: Self.reading(100, takenAgo: 40 * 60), settings: AlertSettings(), anchors: anchors, now: t0).isEmpty)   // stale
    }

    @Test func aStaleReadingNeitherSchedulesNorCancels() {
        // Codex sitting unused for an hour is exactly when a scheduled reset must stay scheduled.
        let plan = CodexAlertRules.resetPlan(reading: Self.reading(100, takenAgo: 3600), settings: AlertSettings(), anchors: [:], now: t0)
        #expect(plan.schedule.isEmpty && plan.clear.isEmpty)
    }

    @Test func aFreshReadingBelowTheLimitClearsThatWindowsPendingReset() {
        let plan = CodexAlertRules.resetPlan(reading: Self.reading(40, 100), settings: AlertSettings(), anchors: [:], now: t0)
        #expect(plan.clear == ["codex.primary"])
        #expect(plan.schedule.map(\.alert.windowId) == ["codex.secondary"])
    }

    @Test func bothWindowsUsedUpScheduleTwo() {
        let reading = Self.reading(100, 100)
        let plan = CodexAlertRules.scheduledResets(reading: reading, settings: AlertSettings(), anchors: [:], now: t0)
        #expect(plan.map(\.fireAt) == [Self.reset5, Self.resetWeek])
        #expect(Set(plan.map(\.identifier)).count == 2)
    }

    // MARK: drift

    @Test func aDriftingResetTimeFiresOnce() {
        for drift in [[0.0, 3, -3, 7, -7], [0, 2, 4, 6, 7], [0, -7, 7, -7, 7]] {
            let readings = drift.enumerated().map { Self.reading(95, takenAgo: Double(500 - $0.offset * 60), reset: Self.reset5.addingTimeInterval($0.element)) }
            #expect(Self.run(readings).map(\.count) == [1, 0, 0, 0, 0])
        }
    }

    @Test func aRealNewPeriodStillFiresAgainAfterDrift() {
        let next = Self.reset5.addingTimeInterval(5 * 3600)
        let readings = [Self.reading(95, takenAgo: 400, reset: Self.reset5), Self.reading(95, takenAgo: 300, reset: Self.reset5.addingTimeInterval(5)),
                        Self.reading(95, takenAgo: 200, reset: next), Self.reading(95, takenAgo: 100, reset: next.addingTimeInterval(-6))]
        #expect(Self.run(readings).map(\.count) == [1, 0, 1, 0])
    }

    @Test func aKeyStoredByTheOldVersionStillDedups() {
        // The old ledger kept the raw reset time in the key and in the mark.
        let window = Self.reading(1).windows[0]
        let ledger = AlertLedger(fired: [CodexAlertRules.key(window, 75), CodexAlertRules.key(window, 90)], previous: ["codex|codex.primary": .init(percent: 91, resetsAt: Self.reset5)])
        let state = CodexAlertState(ledger: ledger, lastTakenAt: t0.addingTimeInterval(-1000))
        let out = CodexAlertRules.evaluate(reading: Self.reading(92, takenAgo: 60, reset: Self.reset5.addingTimeInterval(4)), settings: AlertSettings(), state: state, now: t0)
        #expect(out.alerts.isEmpty)
    }

    // MARK: first reading and ordering

    @Test func theFirstReadingEverOnlyRecordsWhatItHasPassed() {
        let out = Self.run([Self.reading(95, takenAgo: 200), Self.reading(95, takenAgo: 100), Self.reading(100, takenAgo: 50)], from: CodexAlertState())
        #expect(out[0].isEmpty && out[1].isEmpty)                    // 75 and 90 recorded silently
        #expect(out[2].map(\.kind) == [.threshold(100, usedPercent: 100)])   // a real crossing afterwards still speaks
    }

    @Test func aMissingLedgerNeverBursts() {
        // codex-alerts.json deleted or corrupt: the tracker starts empty, so the same reading is silent.
        #expect(Self.run([Self.reading(100)], from: CodexAlertState()).allSatisfy { $0.isEmpty })
    }

    @MainActor @Test func switchingCodexOnStartsSilently() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("codex-alerts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let tracker = CodexAlertTracker(root: root)
        _ = tracker.ingest(Self.reading(10, takenAgo: 7200), settings: AlertSettings(), now: t0.addingTimeInterval(-3600))
        tracker.startSilently()
        #expect(tracker.state.lastTakenAt == nil)
        #expect(tracker.ingest(Self.reading(95, takenAgo: 60), settings: AlertSettings(), now: t0).isEmpty)
        #expect(tracker.ingest(Self.reading(100, takenAgo: 30), settings: AlertSettings(), now: t0).count == 1)
        #expect(CodexAlertTracker(root: root).state == tracker.state)
    }

    @Test func anOlderReadingNeverWins() {
        var state = Self.seen
        state = CodexAlertRules.evaluate(reading: Self.reading(50, takenAgo: 100), settings: AlertSettings(), state: state, now: t0).state
        let older = CodexAlertRules.evaluate(reading: Self.reading(95, takenAgo: 200), settings: AlertSettings(), state: state, now: t0)
        #expect(older.alerts.isEmpty && older.state == state)
    }

    @Test func aWindowWithNoResetTimeCanFireAgainAnotherDay() {
        func reading(_ takenAgo: Double) -> CodexReading {
            CodexReading(windows: [CodexWindow(id: "codex.primary", windowMinutes: 300, usedPercent: 95, resetsAt: nil)], planType: nil,
                         takenAt: t0.addingTimeInterval(-takenAgo))
        }
        var state = Self.seen
        let day1 = CodexAlertRules.evaluate(reading: reading(100), settings: AlertSettings(), state: state, now: t0)
        #expect(day1.alerts.count == 1)
        state = day1.state
        #expect(!state.ledger.fired.contains { $0.contains("|none|") })
        #expect(CodexAlertRules.evaluate(reading: reading(50), settings: AlertSettings(), state: state, now: t0).alerts.isEmpty)
        let nextDay = t0.addingTimeInterval(2 * 86_400)
        let later = CodexReading(windows: reading(0).windows, planType: nil, takenAt: nextDay.addingTimeInterval(-60))
        #expect(CodexAlertRules.evaluate(reading: later, settings: AlertSettings(), state: state, now: nextDay).alerts.count == 1)
    }

    @Test func pruneDropsDayStampsAndLegacyNoneKeysButKeepsRecentOnes() {
        let today = Int(t0.timeIntervalSince1970 / 86_400)
        let fired: Set<String> = ["codex|codex.primary|d\(today)|90", "codex|codex.primary|d\(today - 20)|90", "codex|codex.primary|none|90", "a|w|none|90"]
        let kept = AlertRules.prune(fired, now: t0)
        #expect(kept == ["codex|codex.primary|d\(today)|90", "a|w|none|90"])
    }

    @Test func keysCarryTheServiceWindowResetAndThreshold() {
        let window = Self.reading(1).windows[0]
        #expect(CodexAlertRules.key(window, 90) == "codex|codex.primary|\(Int(Self.reset5.timeIntervalSince1970))|90")
        let state = CodexAlertRules.evaluate(reading: Self.reading(95), settings: AlertSettings(), state: Self.seen, now: t0).state
        #expect(state.ledger.fired.contains(CodexAlertRules.key(window, 90)))
        #expect(state.ledger.fired.allSatisfy { $0.hasPrefix("codex|") })
    }

    @Test func theCopyMatchesTheMockup() {
        let five = Self.reading(1).windows[0]
        func alert(_ kind: CodexAlert.Kind, window: CodexWindow = five) -> CodexAlert {
            CodexAlert(kind: kind, windowId: window.id, windowLabel: window.label, resetsAt: window.resetsAt)
        }
        let threshold = alert(.threshold(90, usedPercent: 91.2))
        #expect(threshold.title == "Codex 5-hour at 91 %")
        #expect(threshold.body(now: t0, format: Self.format) == "Passed your 90 % alert.")
        let limit = alert(.threshold(100, usedPercent: 100))
        #expect(limit.title == "Codex 5-hour limit reached")
        let sameDay = Self.format.calendar.isDate(Self.reset5, inSameDayAs: t0)
        let expected = sameDay ? "at \(Self.format.clock(Self.reset5))" : "\(Self.format.weekday(Self.reset5)) \(Self.format.clock(Self.reset5))"
        #expect(limit.body(now: t0, format: Self.format) == "Usage is over the limit until the window resets \(expected).")
        let weekly = Self.reading(1).windows[1]
        let weeklyLimit = alert(.threshold(100, usedPercent: 100), window: weekly)
        #expect(weeklyLimit.title == "Codex Weekly limit reached")
        #expect(weeklyLimit.body(now: t0, format: Self.format) == "Usage is over the limit until the window resets \(Self.format.weekday(Self.resetWeek)) \(Self.format.clock(Self.resetWeek)).")
        #expect(alert(.reset).title == "Codex 5-hour is available again")
        #expect(alert(.reset).body(now: t0, format: Self.format) == "The window has reset.")
        #expect(alert(.reset).identifier != threshold.identifier)
    }

    @Test func oldSavedSettingsStillDecodeAndGetCodexDefaults() throws {
        let old = #"{"thresholds":{"w":[50]},"defaults":[75],"resetNotification":false,"signInNotification":true,"dataPausedNotification":false}"#
        let settings = try JSONDecoder().decode(AlertSettings.self, from: Data(old.utf8))
        #expect(settings.codexResetAlerts)
        #expect(settings.resetNotification == false && settings.thresholds["w"] == [50] && settings.defaults == [75])
        let round = try JSONDecoder().decode(AlertSettings.self, from: JSONEncoder().encode(AlertSettings(codexResetAlerts: false)))
        #expect(round.codexResetAlerts == false)
        #expect(AlertSettings().enabled(for: "codex.primary") == [75, 90, 100])
    }

    @MainActor @Test func theLedgerSurvivesARelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("codex-alerts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = CodexAlertTracker(root: root)
        _ = first.ingest(Self.reading(20, takenAgo: 200), settings: AlertSettings(), now: t0)      // the first reading ever is silent
        #expect(first.ingest(Self.reading(95), settings: AlertSettings(), now: t0).count == 1)
        let second = CodexAlertTracker(root: root)
        #expect(second.state == first.state)
        // The same reading again, and a newer one in the same period, stay quiet after the relaunch.
        #expect(second.ingest(Self.reading(95), settings: AlertSettings(), now: t0).isEmpty)
        #expect(second.ingest(Self.reading(96, takenAgo: 10), settings: AlertSettings(), now: t0).isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("codex-alerts.json").path))
    }
}
