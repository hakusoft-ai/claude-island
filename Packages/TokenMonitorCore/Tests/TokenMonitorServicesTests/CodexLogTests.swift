import Foundation
import Testing
@testable import TokenMonitorServices

/// Codex's own session logs: the line parser, the window labels and the tail reader (temp-directory fixtures, tiny files).
@Suite("Codex log reading")
struct CodexLogTests {
    static func line(
        stamp: String = "2026-12-01T23:34:38.197Z", type: String = "token_count", limit: String = "codex",
        primary: String? = #"{"used_percent":94.0,"window_minutes":300,"resets_at":1796185665}"#,
        secondary: String? = #"{"used_percent":15.0,"window_minutes":10080,"resets_at":1796772465}"#, plan: String = "plus"
    ) -> String {
        #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"\#(type)","info":{"total_token_usage":{"input_tokens":5}},"rate_limits":{"limit_id":"\#(limit)","limit_name":null,"primary":\#(primary ?? "null"),"secondary":\#(secondary ?? "null"),"credits":{"has_credits":false,"unlimited":false,"balance":"0"},"plan_type":"\#(plan)","rate_limit_reached_type":null}}}"#
    }

    @Test func parsesThePrimaryAndSecondaryWindows() throws {
        let reading = try #require(CodexLogParser.parse(line: Self.line()))
        #expect(reading.windows.map(\.id) == ["codex.primary", "codex.secondary"])
        #expect(reading.windows.map(\.label) == ["5-hour", "Weekly"])
        #expect(reading.windows.map(\.usedPercent) == [94, 15])
        #expect(reading.windows[0].resetsAt == Date(timeIntervalSince1970: 1_796_185_665))
        #expect(reading.windows[1].resetsAt == Date(timeIntervalSince1970: 1_796_772_465))
        #expect(reading.planType == "plus")
        #expect(reading.planBadge == "PLUS")
        #expect(reading.planTitle == "Plus")
        #expect(reading.takenAt == CodexLogParser.date("2026-12-01T23:34:38.197Z"))
    }

    @Test func timestampsWithoutFractionsParse() {
        #expect(CodexLogParser.parse(line: Self.line(stamp: "2026-12-01T23:34:38Z")) != nil)
    }

    @Test func onlyTheCodexLimitCountsAndPremiumIsIgnored() {
        #expect(CodexLogParser.parse(line: Self.line(limit: "premium")) == nil)
        #expect(CodexLogParser.parse(line: Self.line(type: "agent_message")) == nil)
    }

    @Test func eventsWithBothWindowsNullAreIgnored() {
        #expect(CodexLogParser.parse(line: Self.line(primary: nil, secondary: nil)) == nil)
    }

    @Test func oneWindowIsEnough() throws {
        let reading = try #require(CodexLogParser.parse(line: Self.line(primary: nil)))
        #expect(reading.windows.map(\.id) == ["codex.secondary"])
    }

    @Test func garbageAndPartialLinesAreSkipped() {
        for text in ["", "not json", "{", #"{"timestamp":"2026-12-01T23:34:38Z","payload":{"type":"token_count","rate_limits":{"limit_id":"codex""#,
                     #"{"limit_id":"codex","token_count":1}"#, #"{"timestamp":"nope","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":1}}}}"#] {
            #expect(CodexLogParser.parse(line: text) == nil, "\(text)")
        }
    }

    @Test func windowLabelsFollowTheirLength() {
        let expected: [(Int?, String)] = [(300, "5-hour"), (10_080, "Weekly"), (4320, "3-day"), (360, "6h"), (90, "90 min"), (nil, "Limit"), (0, "Limit")]
        for (minutes, label) in expected { #expect(CodexWindow.label(forMinutes: minutes) == label, "\(String(describing: minutes))") }
    }

    @Test func percentsAreClampedAndAWindowPastItsResetReadsZero() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let over = CodexWindow(id: "a", windowMinutes: 300, usedPercent: 140, resetsAt: now.addingTimeInterval(60))
        #expect(over.usedPercent == 100)
        #expect(over.effectivePercent(now: now) == 100)
        let past = CodexWindow(id: "b", windowMinutes: 300, usedPercent: 94, resetsAt: now.addingTimeInterval(-1))
        #expect(past.hasReset(now: now))
        #expect(past.effectivePercent(now: now) == 0)
        #expect(CodexWindow(id: "c", windowMinutes: 300, usedPercent: -4, resetsAt: nil).usedPercent == 0)
    }

    @Test func stalenessAndAvailabilityThresholds() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        func reading(_ ageSeconds: TimeInterval) -> CodexReading {
            CodexReading(windows: [], planType: nil, takenAt: now.addingTimeInterval(-ageSeconds))
        }
        #expect(!reading(29 * 60).isStale(now: now))
        #expect(!reading(30 * 60).isStale(now: now))
        #expect(reading(30 * 60 + 1).isStale(now: now))
        #expect(reading(7 * 86_400).isUsable(now: now))
        #expect(!reading(7 * 86_400 + 1).isUsable(now: now))
    }

    @Test func newestLineWinsAndSkipsALaterPartialOne() {
        let older = Self.line(stamp: "2026-12-01T10:00:00Z", primary: #"{"used_percent":10,"window_minutes":300,"resets_at":1796185665}"#)
        let newer = Self.line(stamp: "2026-12-01T11:00:00Z", primary: #"{"used_percent":20,"window_minutes":300,"resets_at":1796185665}"#)
        let partial = String(Self.line().prefix(120))
        let lines = [older, newer, "garbage", partial].joined(separator: "\n").split(separator: "\n")
        #expect(CodexLogParser.newest(inLines: lines)?.windows.first?.usedPercent == 20)
    }

    @Test func planTitleHandlesMissingAndMixedCase() {
        let none = CodexReading(windows: [], planType: nil, takenAt: .now)
        #expect(none.planBadge == nil && none.planTitle == nil)
        #expect(CodexReading(windows: [], planType: "PRO", takenAt: .now).planTitle == "Pro")
    }
}

/// The reader against a throwaway `sessions/YYYY/MM/DD` tree.
@Suite("Codex log reader")
struct CodexLogReaderTests {
    final class Tree {
        let home: URL
        init() throws {
            home = FileManager.default.temporaryDirectory.appendingPathComponent("codex-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: home) }

        @discardableResult
        func write(_ day: String, _ name: String, lines: [String], modified: Date, partialTail: Bool = false) throws -> URL {
            let dir = home.appendingPathComponent("sessions/\(day)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            try (lines.joined(separator: "\n") + (partialTail ? "\n{\"timestamp\":\"2026-12-0" : "\n")).write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            return url
        }

        func reader() -> CodexLogReader { CodexLogReader(home: home) }
    }

    static func line(_ percent: Double, stamp: String = "2026-12-01T10:00:00Z", limit: String = "codex") -> String {
        CodexLogTests.line(stamp: stamp, limit: limit, primary: #"{"used_percent":\#(percent),"window_minutes":300,"resets_at":1796185665}"#)
    }

    static let base = Date(timeIntervalSince1970: 1_796_000_000)

    @Test func noCodexHomeMeansNotFound() throws {
        let tree = try Tree()
        let scan = tree.reader().scan()
        #expect(!scan.sessionsFound)
        #expect(scan.reading == nil)
    }

    @Test func emptySessionsFolderIsFoundWithoutAReading() throws {
        let tree = try Tree()
        try FileManager.default.createDirectory(at: tree.home.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let scan = tree.reader().scan()
        #expect(scan.sessionsFound)
        #expect(scan.reading == nil)
    }

    @Test func readsTheNewestEventOfTheNewestFile() throws {
        let tree = try Tree()
        try tree.write("2026/12/01", "rollout-a.jsonl", lines: [Self.line(10), Self.line(30), "{}"], modified: Self.base)
        #expect(tree.reader().scan().reading?.windows.first?.usedPercent == 30)
    }

    @Test func theNewestFileByModificationDateWinsEvenInAnOlderDayFolder() throws {
        let tree = try Tree()
        try tree.write("2026/12/02", "rollout-new-day.jsonl", lines: [Self.line(11)], modified: Self.base)
        try tree.write("2026/12/01", "rollout-resumed.jsonl", lines: [Self.line(77)], modified: Self.base.addingTimeInterval(600))
        #expect(tree.reader().scan().reading?.windows.first?.usedPercent == 77)
    }

    @Test func fallsBackToTheNextFileWhenTheNewestHasNoReading() throws {
        let tree = try Tree()
        try tree.write("2026/12/02", "rollout-b.jsonl", lines: [Self.line(5, limit: "premium"), "garbage"], modified: Self.base.addingTimeInterval(100))
        try tree.write("2026/12/01", "rollout-a.jsonl", lines: [Self.line(42)], modified: Self.base)
        #expect(tree.reader().scan().reading?.windows.first?.usedPercent == 42)
    }

    @Test func aHalfWrittenLastLineIsSkipped() throws {
        let tree = try Tree()
        try tree.write("2026/12/01", "rollout-a.jsonl", lines: [Self.line(61)], modified: Self.base, partialTail: true)
        #expect(tree.reader().scan().reading?.windows.first?.usedPercent == 61)
    }

    @Test func onlyTheTailIsReadAndItsFirstPartialLineIsDropped() throws {
        let tree = try Tree()
        let filler = String(repeating: "x", count: 4000)
        let lines = [Self.line(99), #"{"pad":"\#(filler)"}"#, #"{"pad":"\#(filler)"}"#]
        try tree.write("2026/12/01", "rollout-a.jsonl", lines: lines, modified: Self.base)
        var reader = tree.reader()
        reader.tailBytes = 5000                         // sees the last line and a piece of the one before, not the 99 %
        #expect(reader.scan().reading == nil)
        reader.tailBytes = 64 * 1024
        #expect(reader.scan().reading?.windows.first?.usedPercent == 99)
    }

    @Test func onlyTheNewestDayFoldersAreLookedAt() throws {
        let tree = try Tree()
        try tree.write("2026/11/01", "rollout-old.jsonl", lines: [Self.line(8)], modified: Self.base.addingTimeInterval(9999))
        for day in 10...17 { try tree.write("2026/11/\(day)", "rollout-\(day).jsonl", lines: ["{}"], modified: Self.base) }
        var reader = tree.reader()
        reader.maxDayFolders = 8
        #expect(reader.scan().reading == nil)           // the old folder is ninth
        reader.maxDayFolders = 9
        #expect(reader.scan().reading?.windows.first?.usedPercent == 8)
    }

    @Test func nonDateFoldersAndOtherFilesAreIgnored() throws {
        let tree = try Tree()
        try tree.write("2026/12/01", "notes.txt", lines: [Self.line(1)], modified: Self.base)
        try tree.write("archive/12/01", "rollout-x.jsonl", lines: [Self.line(2)], modified: Self.base)
        #expect(tree.reader().scan().reading == nil)
    }

    @Test func anUnchangedTreeIsNotReadAgain() throws {
        let tree = try Tree()
        let url = try tree.write("2026/12/01", "rollout-a.jsonl", lines: [Self.line(10)], modified: Self.base)
        let first = tree.reader().scan()
        // Same stamps: the previous scan comes back untouched even though a reader could now see other content.
        #expect(tree.reader().scan(previous: first) == first)
        try (Self.line(55) + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Self.base.addingTimeInterval(60)], ofItemAtPath: url.path)
        #expect(tree.reader().scan(previous: first).reading?.windows.first?.usedPercent == 55)
    }

    /// The file touched last is not always the one that logged last: the reading with the newest timestamp wins.
    @Test func theNewestReadingWinsNotTheNewestFile() throws {
        let tree = try Tree()
        try tree.write("2026/12/02", "rollout-touched-last.jsonl", lines: [Self.line(11, stamp: "2026-12-01T09:00:00Z")], modified: Self.base.addingTimeInterval(500))
        try tree.write("2026/12/01", "rollout-logged-last.jsonl", lines: [Self.line(64, stamp: "2026-12-01T10:30:00Z")], modified: Self.base)
        let reading = try #require(tree.reader().scan().reading)
        #expect(reading.windows.first?.usedPercent == 64)
        #expect(reading.takenAt == CodexLogParser.date("2026-12-01T10:30:00Z"))
    }

    /// A session resumed in a day folder that has since scrolled out of the folder window is still followed.
    @Test func theFileTheLastReadingCameFromIsAlwaysCheckedAgain() throws {
        let tree = try Tree()
        let old = try tree.write("2026/10/01", "rollout-old.jsonl", lines: [Self.line(20, stamp: "2026-10-01T10:00:00Z")], modified: Self.base)
        try tree.write("2026/12/01", "rollout-a.jsonl", lines: ["{}"], modified: Self.base.addingTimeInterval(-10))
        try tree.write("2026/12/02", "rollout-b.jsonl", lines: ["{}"], modified: Self.base.addingTimeInterval(-10))
        var reader = tree.reader()
        reader.maxDayFolders = 3
        let first = reader.scan()
        #expect(first.reading?.windows.first?.usedPercent == 20)
        // The user resumes the October session: new line, new mtime, while the reader only looks at two folders.
        try (Self.line(20, stamp: "2026-10-01T10:00:00Z") + "\n" + Self.line(88, stamp: "2026-12-03T10:00:00Z") + "\n").write(to: old, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Self.base.addingTimeInterval(900)], ofItemAtPath: old.path)
        reader.maxDayFolders = 2
        #expect(reader.scan().reading == nil)                                      // nothing remembers it without `previous`
        #expect(reader.scan(previous: first).reading?.windows.first?.usedPercent == 88)
    }

    @Test func aMonthOfDayFoldersIsLookedAtByDefault() throws {
        let tree = try Tree()
        for day in 1...28 { try tree.write("2026/11/\(String(format: "%02d", day))", "rollout-\(day).jsonl", lines: ["{}"], modified: Self.base) }
        try tree.write("2026/11/01", "rollout-resumed.jsonl", lines: [Self.line(37)], modified: Self.base.addingTimeInterval(60))
        #expect(tree.reader().maxDayFolders >= 30)
        #expect(tree.reader().scan().reading?.windows.first?.usedPercent == 37)
    }

    @Test func millisecondAndMissingResetTimesAreHandled() throws {
        func window(_ resets: String) throws -> CodexWindow {
            let line = CodexLogTests.line(stamp: "2026-12-01T10:00:00Z", limit: "codex", primary: #"{"used_percent":50,"window_minutes":300,\#(resets)}"#)
            return try #require(CodexLogParser.parse(line: line)?.windows.first)
        }
        #expect(try window(#""resets_at":1796185665"#).resetsAt == Date(timeIntervalSince1970: 1_796_185_665))
        #expect(try window(#""resets_at":1796185665000"#).resetsAt == Date(timeIntervalSince1970: 1_796_185_665))     // milliseconds
        #expect(try window(#""resets_at":null"#).resetsAt == nil)
        #expect(try window(#""other":1"#).resetsAt == nil)
    }

    @Test func codexHomeEnvironmentOverridesTheDefault() {
        #expect(CodexLogReader.defaultHome(env: ["CODEX_HOME": "/x/y"], userHome: "/Users/me").path == "/x/y")
        #expect(CodexLogReader.defaultHome(env: ["CODEX_HOME": ""], userHome: "/Users/me").path == "/Users/me/.codex")
        #expect(CodexLogReader.defaultHome(env: [:], userHome: "/Users/me").path == "/Users/me/.codex")
    }
}
