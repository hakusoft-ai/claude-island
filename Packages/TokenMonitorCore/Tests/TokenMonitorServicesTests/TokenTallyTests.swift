import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Tiny fixtures only: a few lines per file, written to a temp dir.
final class TokenTree {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("token-tally-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("projects").path)
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    func write(_ relative: String, _ lines: [String], modified: Date? = nil) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    func append(_ url: URL, _ lines: [String]) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
    }
}

@Suite("Token tally")
struct TokenTallyTests {
    static let now = Date(timeIntervalSince1970: 1_797_876_000) // 2026-12-21T18:00:00Z
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    static let today = DateInterval(start: calendar.startOfDay(for: now), end: now)
    static let week = DateInterval(start: now.addingTimeInterval(-7 * 86_400), end: now)

    static func stamp(minutesAgo: Double) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: now.addingTimeInterval(-minutesAgo * 60))
    }

    static func claude(id: String?, ago: Double, input: Int = 2, write: Int = 100, read: Int = 1000, out: Int = 10,
                       cwd: String = "/work/island", model: String = "claude-opus", request: String? = "req1") -> String {
        let idPart = id.map { #""id":"\#($0)","# } ?? ""
        let req = request.map { #""requestId":"\#($0)","# } ?? ""
        return #"{"type":"assistant","timestamp":"\#(stamp(minutesAgo: ago))","cwd":"\#(cwd)",\#(req)"message":{\#(idPart)"model":"\#(model)","usage":{"input_tokens":\#(input),"cache_creation_input_tokens":\#(write),"cache_read_input_tokens":\#(read),"output_tokens":\#(out)}}}"#
    }

    func reader(_ tree: TokenTree) -> ClaudeTokenReader {
        ClaudeTokenReader(projects: tree.root.appendingPathComponent("projects"), calendar: Self.calendar)
    }

    // MARK: math and format

    @Test func claudeRule() {
        let turn = TokenMath.claude(input: 2, cacheCreation: 1_759, output: 506, cacheRead: 74_869)
        #expect(turn.new == 2_267 && turn.cached == 74_869 && turn.newInput == 1_761 && turn.output == 506)
    }

    @Test func codexRuleAndDeltas() {
        let first = TokenMath.Cumulative(input: 1_000, cached: 700, output: 50)
        #expect(TokenMath.codexDelta(from: nil, to: first, last: first) == TokenTotals(newInput: 300, output: 50, cached: 700))
        let next = TokenMath.Cumulative(input: 2_500, cached: 1_900, output: 80)
        #expect(TokenMath.codexDelta(from: first, to: next, last: nil) == TokenTotals(newInput: 300, output: 30, cached: 1_200))
        // A forked thread's first total is inherited: only its own last_token_usage counts.
        let own = TokenMath.Cumulative(input: 90, cached: 40, output: 5)
        #expect(TokenMath.codexDelta(from: nil, to: next, last: own) == TokenTotals(newInput: 50, output: 5, cached: 40))
        // A counter going backwards means a restart: the line's own usage counts, not the total.
        #expect(TokenMath.codexDelta(from: next, to: first, last: own) == TokenTotals(newInput: 50, output: 5, cached: 40))
    }

    @Test func numberFormatBoundaries() {
        let cases: [(Int, String)] = [(0, "0"), (999, "999"), (1_000, "1k"), (76_600, "76.6k"), (412_000, "412k"),
                                      (15_100, "15.1k"), (999_949, "999.9k"), (999_950, "1M"), (3_000_000, "3M"), (71_400_000, "71.4M"), (1_050_000, "1.05M"),
                                      (2_687_994, "2.69M"), (9_840_000, "9.84M")]
        for (value, text) in cases { #expect(TokenFormat.count(value) == text, "\(value)") }
    }

    @Test func millionsBecomeBillions() {
        let cases: [(Int, String)] = [(999_994_999, "999.99M"), (999_995_000, "1B"), (1_434_760_000, "1.43B"),
                                      (2_000_000_000, "2B"), (2_500_000_000, "2.5B")]
        for (value, text) in cases { #expect(TokenFormat.count(value) == text, "\(value)") }
    }

    @Test func idleAge() {
        func age(_ minutes: Double) -> String { TokenFormat.age(since: Self.now.addingTimeInterval(-minutes * 60), now: Self.now) }
        #expect(age(42) == "42 min ago" && age(180) == "3 h ago" && age(60 * 50) == "2 d ago")
    }

    @Test func claudeLastSessionIsTheNewestTopLevelEvenWhenIdle() throws {
        let tree = try TokenTree()
        try tree.write("projects/d/old.jsonl", [Self.claude(id: "a", ago: 90, cwd: "/w/older")])
        try tree.write("projects/d/new.jsonl", [Self.claude(id: "b", ago: 42, cwd: "/w/island", model: "claude-opus-5")])
        try tree.write("projects/d/new/subagents/x.jsonl", [Self.claude(id: "c", ago: 30, cwd: "/w/island")])
        let tally = reader(tree).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.activeSessions.isEmpty)
        #expect(tally.lastSession?.id == "new" && tally.lastSession?.project == "island")
        #expect(tally.lastSession?.contextTokens == 2 + 100 + 1_000)
    }

    @Test func codexLastSessionSkipsChildThreads() throws {
        let tree = try TokenTree()
        try tree.write("sessions/2026/12/21/rollout-main.jsonl", [Self.codexMeta, Self.codexLast(ago: 42, total: 500, last: 500)])
        let child = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"cwd":"/w/c","parent_thread_id":"p"}}"#
        try tree.write("sessions/2026/12/21/rollout-child.jsonl", [child, Self.codexLast(ago: 20, total: 900, last: 900)])
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.activeSessions.isEmpty)
        #expect(tally.lastSession?.id == "rollout-main" && tally.lastSession?.project == "island")
    }

    @Test func scanIsCurrentOnlyOnItsOwnDay() {
        let cal = Self.calendar
        #expect(TokenMath.isCurrent(scannedAt: Self.now, now: Self.now.addingTimeInterval(3_600), calendar: cal))
        #expect(!TokenMath.isCurrent(scannedAt: Self.now, now: Self.now.addingTimeInterval(86_400), calendar: cal))
        #expect(!TokenMath.isCurrent(scannedAt: nil, now: Self.now, calendar: cal))
    }

    @Test func subagentActivityKeepsASessionActive() throws {
        let tree = try TokenTree()
        try tree.write("projects/d/s1.jsonl", [Self.claude(id: "m1", ago: 20, read: 777)])
        try tree.write("projects/d/s1/subagents/a.jsonl", [Self.claude(id: "a1", ago: 1, read: 5)])
        let tally = reader(tree).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.activeSessions.map(\.id) == ["s1"])
        #expect(tally.activeSessions[0].lastTurnAt == Self.now.addingTimeInterval(-60))
        #expect(tally.activeSessions[0].contextTokens == 2 + 100 + 777)   // context stays with the main file
    }

    @Test func lastUsedFallbackIncludesTheSessionsSubagents() throws {
        let tree = try TokenTree()
        let old = Self.now.addingTimeInterval(-9 * 86_400)
        try tree.write("projects/d/s.jsonl", [Self.claude(id: "x", ago: 9 * 24 * 60)], modified: old)
        try tree.write("projects/d/s/subagents/a.jsonl", [Self.claude(id: "y", ago: 9 * 24 * 60 - 5, out: 40)], modified: old)
        let tally = reader(tree).tally(intervals: [Self.week], now: Self.now)
        #expect(tally.totals[0] == .zero)
        #expect(tally.lastUsedDay?.new == 112 + 142)
    }

    @Test func cachedStateOutlivesAShortInterval() throws {
        let tree = try TokenTree()
        let url = try tree.write("projects/d/s.jsonl", [Self.claude(id: "m1", ago: 4)])
        let r = reader(tree)
        _ = r.tally(intervals: [Self.today], now: Self.now)
        // A later call asks only for the last hour (the file's mtime is older than that): state must survive for the next wide call.
        try FileManager.default.setAttributes([.modificationDate: Self.now.addingTimeInterval(-3 * 3_600)], ofItemAtPath: url.path)
        try tree.write("projects/d/s2.jsonl", [Self.claude(id: "n1", ago: 2)], modified: Self.now)
        let narrow = DateInterval(start: Self.now.addingTimeInterval(-3_600), end: Self.now)
        _ = r.tally(intervals: [narrow], now: Self.now)
        _ = r.tally(intervals: [Self.today], now: Self.now)
        #expect(r.decodedLines == 2)   // s.jsonl was parsed once and never again
    }

    @Test func codexChildTodayJoinsItsParentSession() throws {
        let tree = try TokenTree()
        let parent = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"P1","cwd":"/w/island"}}"#
        let child = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"C1","cwd":"/w/island","parent_thread_id":"P1"}}"#
        let orphan = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"O1","cwd":"/w/x","parent_thread_id":"GONE"}}"#
        try tree.write("sessions/2026/12/21/rollout-p.jsonl", [parent, Self.codexLast(ago: 2, total: 1_000, last: 1_000)])
        // The child replays its parent first (total 9,999 beyond its own last 100: baseline only), then works.
        try tree.write("sessions/2026/12/21/rollout-c.jsonl", [child, Self.codexLast(ago: 3, total: 9_999, last: 100),
                                                                Self.codexLast(ago: 1, total: 10_299, last: 300)])
        try tree.write("sessions/2026/12/21/rollout-o.jsonl", [orphan, Self.codexLast(ago: 1, total: 50, last: 50)])
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.activeSessions.count == 1 && tally.activeSessions[0].newTokens == 1_300)
        #expect(tally.totals[0].new == 1_350)   // the orphan counts in totals only
    }

    @Test func codexOldDayFolderIsReadWhenItsFileIsInWindow() throws {
        let tree = try TokenTree()
        // A session started 40 days ago and still writing: the folder is old, the file's mtime is current.
        try tree.write("sessions/2026/11/11/rollout-long.jsonl", [Self.codexLast(ago: 2, total: 400, last: 400)], modified: Self.now)
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0].new == 400)
    }

    @Test func codexChildWithAFreshCounterCountsItsFirstLine() throws {
        let tree = try TokenTree()
        let child = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"C1","parent_thread_id":"P1"}}"#
        try tree.write("sessions/2026/12/21/rollout-c.jsonl", [child, Self.codexLast(ago: 2, total: 250, last: 250)])
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0].new == 250)
    }

    @Test func codexIdsComeFromTheFirstSessionMetaOnly() throws {
        let tree = try TokenTree()
        let first = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"P1","cwd":"/w/island"}}"#
        let repeated = #"{"timestamp":"2026-12-21T17:00:01.000Z","type":"session_meta","payload":{"id":"X9","cwd":"/w/island"}}"#
        let child = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"C1","parent_thread_id":"P1"}}"#
        let replayedParent = #"{"timestamp":"2026-12-21T17:00:01.000Z","type":"session_meta","payload":{"id":"P1"}}"#
        try tree.write("sessions/2026/12/21/rollout-p.jsonl", [first, repeated, Self.codexLast(ago: 8, total: 1_000, last: 1_000)])
        try tree.write("sessions/2026/12/21/rollout-c.jsonl", [child, replayedParent, Self.codexLast(ago: 1, total: 300, last: 300)])
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.lastSession?.newTokens == 1_300)   // the child still found its parent through the first meta
        #expect(tally.lastSession?.id == "rollout-p")
    }

    @Test func codexParentIsActiveWhileItsChildWorks() throws {
        let tree = try TokenTree()
        let parent = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"P1","cwd":"/w/island"}}"#
        let child = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"C1","parent_thread_id":"P1"}}"#
        try tree.write("sessions/2026/12/21/rollout-p.jsonl", [parent, Self.codexLast(ago: 30, total: 1_000, last: 1_000)])
        try tree.write("sessions/2026/12/21/rollout-c.jsonl", [child, Self.codexLast(ago: 1, total: 200, last: 200)])
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.activeSessions.map(\.id) == ["rollout-p"])
        #expect(tally.activeSessions[0].lastTurnAt == Self.now.addingTimeInterval(-60))
    }

    @Test func linesLongerThanAChunkAreReadWhole() throws {
        let tree = try TokenTree()
        let long = String(repeating: "x", count: 100)
        let url = try tree.write("a.jsonl", ["short", long, "tail", long + long])
        var lines: [String] = []
        let end = TokenLogIO.readLines(path: url.path, from: 0, chunk: 8) { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(lines == ["short", long, "tail", long + long])
        #expect(end == UInt64(try Data(contentsOf: url).count))
        // From the middle, and an unterminated last line stays unread.
        try tree.append(url, ["next"])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("partial".utf8))
        try handle.close()
        lines = []
        let from = UInt64("short\n".utf8.count)
        let end2 = TokenLogIO.readLines(path: url.path, from: from, chunk: 8) { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(lines == [long, "tail", long + long, "next"])
        #expect(end2 == UInt64(try Data(contentsOf: url).count - "partial".utf8.count))
    }

    @Test func fileRewrittenInPlaceIsReparsed() throws {
        let tree = try TokenTree()
        let url = try tree.write("projects/d/s.jsonl", [Self.claude(id: "m1", ago: 4, out: 5)])
        let r = reader(tree)
        #expect(r.tally(intervals: [Self.today], now: Self.now).totals[0].output == 5)
        // Same inode, larger, different content (a rewrite, not an append).
        let handle = try FileHandle(forWritingTo: url)
        let rewritten = [Self.claude(id: "z1", ago: 3, out: 77, cwd: "/other/path/longer/than/before"),
                         Self.claude(id: "z2", ago: 2, out: 1, cwd: "/other/path/longer/than/before")]
        try handle.write(contentsOf: Data((rewritten.joined(separator: "\n") + "\n").utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Self.now], ofItemAtPath: url.path)
        #expect(r.tally(intervals: [Self.today], now: Self.now).totals[0].output == 78)
    }

    @Test func tickSlotChangesEveryThirtySeconds() {
        let base = Self.now
        #expect(TokenMath.tickSlot(base) == TokenMath.tickSlot(base.addingTimeInterval(5)))
        #expect(TokenMath.tickSlot(base) != TokenMath.tickSlot(base.addingTimeInterval(31)))
    }

    @Test func cacheShare() {
        #expect(TokenFormat.cacheShare(cached: 0, new: 0) == nil)
        #expect(TokenFormat.cacheShare(cached: 96, new: 4) == 96)
        #expect(TokenFormat.cacheShare(cached: 0, new: 5) == 0)
    }

    @Test func foldedSummaries() {
        let cal = Self.calendar
        let today = TokenTally(totals: [TokenTotals(newInput: 400_000, output: 12_000, cached: 9_840_000)], lastUsed: Self.now)
        #expect(TokenFormat.foldedSummary(today, now: Self.now, calendar: cal) == "412k new today · 96% cached")
        #expect(TokenFormat.foldedSummary(TokenTally(totals: [.zero]), now: Self.now, calendar: cal) == "No tokens yet today")
        let old = Date(timeIntervalSince1970: 1_796_100_000) // Dec 1
        let stale = TokenTally(totals: [.zero], lastUsed: old, lastUsedDay: TokenTotals(newInput: 15_000, output: 100, cached: 5))
        #expect(TokenFormat.foldedSummary(stale, now: Self.now, calendar: cal) == "Last used Dec 1 · 15.1k new that day")
    }

    @Test func activeRuleIsFiveMinutes() {
        #expect(TokenMath.isActive(lastTurnAt: Self.now.addingTimeInterval(-299), now: Self.now))
        #expect(!TokenMath.isActive(lastTurnAt: Self.now.addingTimeInterval(-300), now: Self.now))
    }

    @Test func timestampParser() {
        #expect(TokenLogIO.parseTime("2026-12-21T18:00:00Z") == Self.now)
        #expect(TokenLogIO.parseTime("2026-12-21T18:00:00.500Z") == Self.now.addingTimeInterval(0.5))
        #expect(TokenLogIO.parseTime("2026-12-21T10:00:00-08:00") == Self.now)
        #expect(TokenLogIO.parseTime("nonsense") == nil)
    }

    // MARK: Claude

    @Test func duplicateIdsCountOnceLastWins() throws {
        let tree = try TokenTree()
        try tree.write("projects/-work-island/s1.jsonl", [
            Self.claude(id: "m1", ago: 3, out: 5), Self.claude(id: "m1", ago: 3, out: 10),
            Self.claude(id: "m1", ago: 3, out: 10), Self.claude(id: "m2", ago: 2, request: nil), "not json {"])
        let tally = reader(tree).tally(intervals: [Self.today], now: Self.now)
        // m1 once (2 + 100 + 10) and m2 once (2 + 100 + 10)
        #expect(tally.totals[0] == TokenTotals(newInput: 204, output: 20, cached: 2_000))
        #expect(tally.activeSessions.count == 1)
    }

    @Test func aMessageInASessionAndItsSubagentCountsOnce() throws {
        let tree = try TokenTree()
        try tree.write("projects/-work-island/s1.jsonl", [Self.claude(id: "m1", ago: 3, out: 10)])
        try tree.write("projects/-work-island/s1/subagents/agent-a.jsonl", [Self.claude(id: "m1", ago: 3, out: 10)])
        let tally = reader(tree).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0] == TokenTotals(newInput: 102, output: 10, cached: 1_000))
        #expect(tally.activeSessions.first?.newTokens == 112)
    }

    @Test func codexRepeatedMetaKeepsTheFirstCwd() throws {
        let tree = try TokenTree()
        let first = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"id":"F1","cwd":"/w/fork"}}"#
        let parentMeta = #"{"timestamp":"2026-12-21T17:00:01.000Z","type":"session_meta","payload":{"id":"P1","cwd":"/w/original"}}"#
        try tree.write("sessions/2026/12/21/rollout-f.jsonl", [first, parentMeta, Self.codexLast(ago: 1, total: 100, last: 100)])
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.lastSession?.project == "fork")
    }

    @Test func subagentsCountButAreNotListed() throws {
        let tree = try TokenTree()
        try tree.write("projects/-work-island/s1.jsonl", [Self.claude(id: "m1", ago: 3, read: 50_000)])
        try tree.write("projects/-work-island/s1/subagents/agent-a.jsonl", [Self.claude(id: "a1", ago: 1, input: 0, write: 0, read: 999_999, out: 40)])
        let tally = reader(tree).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0].new == 112 + 40)
        #expect(tally.activeSessions.count == 1)
        let session = tally.activeSessions[0]
        #expect(session.id == "s1" && session.newTokens == 152)
        #expect(session.contextTokens == 2 + 100 + 50_000)   // the subagent never changes the parent's context
        #expect(session.contextWindow == nil && session.project == "island" && session.model == "claude-opus")
    }

    @Test func intervalMembershipUsesTheTurnTimestamp() throws {
        let tree = try TokenTree()
        let yesterday = Self.claude(id: "old", ago: 60 * 30)   // 30 h ago
        try tree.write("projects/d/s.jsonl", [yesterday, Self.claude(id: "new", ago: 10)])
        let tally = reader(tree).tally(intervals: [Self.today, Self.week], now: Self.now)
        #expect(tally.totals[0].new == 112)
        #expect(tally.totals[1].new == 224)
        #expect(tally.activeSessions.isEmpty)   // newest turn is 10 minutes old
        #expect(tally.lastUsedDay?.new == 112)
    }

    @Test func oldFilesAreNotRead() throws {
        let tree = try TokenTree()
        let old = Self.now.addingTimeInterval(-9 * 86_400)
        try tree.write("projects/d/s.jsonl", [Self.claude(id: "x", ago: 9 * 24 * 60)], modified: old)
        let r = reader(tree)
        let tally = r.tally(intervals: [Self.week], now: Self.now)
        #expect(tally.totals[0] == .zero)
        #expect(tally.lastUsed != nil)           // the single newest older file still answers "last used"
        #expect(tally.lastUsedDay?.new == 112)
    }

    @Test func incrementalAppendParsesOnlyNewLines() throws {
        let tree = try TokenTree()
        let url = try tree.write("projects/d/s.jsonl", [Self.claude(id: "m1", ago: 4), Self.claude(id: "m2", ago: 3)])
        let r = reader(tree)
        #expect(r.tally(intervals: [Self.today], now: Self.now).totals[0].new == 224)
        #expect(r.decodedLines == 2)
        try tree.append(url, [Self.claude(id: "m3", ago: 1, input: 10, write: 0, read: 7, out: 3)])
        let again = r.tally(intervals: [Self.today], now: Self.now)
        #expect(r.decodedLines == 3)
        #expect(again.totals[0] == TokenTotals(newInput: 204 + 10, output: 23, cached: 2_007))
        _ = r.tally(intervals: [Self.today], now: Self.now)
        #expect(r.decodedLines == 3)
    }

    @Test func shrunkFileIsReparsed() throws {
        let tree = try TokenTree()
        let url = try tree.write("projects/d/s.jsonl", [Self.claude(id: "m1", ago: 4), Self.claude(id: "m2", ago: 3)])
        let r = reader(tree)
        _ = r.tally(intervals: [Self.today], now: Self.now)
        try Data((Self.claude(id: "z", ago: 2, input: 1, write: 0, read: 0, out: 1) + "\n").utf8).write(to: url)
        let tally = r.tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0] == TokenTotals(newInput: 1, output: 1, cached: 0))
        #expect(r.decodedLines == 3)
    }

    @Test func missingFolderIsEmptyAndUnreadableIsFlagged() throws {
        let tree = try TokenTree()
        let missing = reader(tree).tally(intervals: [Self.today], now: Self.now)
        #expect(missing.readable && missing.totals == [.zero] && missing.lastUsed == nil)
        let projects = tree.root.appendingPathComponent("projects")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: projects.path)
        let blocked = reader(tree).tally(intervals: [Self.today], now: Self.now)
        #expect(!blocked.readable)
        let codexSessions = tree.root.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: codexSessions, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: codexSessions.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codexSessions.path) }
        #expect(!CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now).readable)
    }

    // MARK: Codex

    static func codexTotal(ago: Double, input: Int, cached: Int, out: Int, context: Int, window: Int = 258_400) -> String {
        #"{"timestamp":"\#(stamp(minutesAgo: ago))","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(out)},"last_token_usage":{"input_tokens":\#(context),"cached_input_tokens":\#(cached),"output_tokens":\#(out)},"model_context_window":\#(window)}}}"#
    }

    static let codexMeta = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"cwd":"/work/island"}}"#
    static let codexContext = #"{"timestamp":"2026-12-21T17:00:01.000Z","type":"turn_context","payload":{"cwd":"/work/island","model":"gpt-x"}}"#
    static let codexNull = #"{"timestamp":"2026-12-21T17:00:02.000Z","type":"event_msg","payload":{"type":"token_count","info":null}}"#

    @Test func codexCumulativeDeltas() throws {
        let tree = try TokenTree()
        try tree.write("sessions/2026/12/21/rollout-a.jsonl", [
            Self.codexMeta, Self.codexContext, Self.codexNull,
            Self.codexTotal(ago: 4, input: 1_000, cached: 700, out: 50, context: 1_000),
            Self.codexTotal(ago: 3, input: 1_000, cached: 700, out: 50, context: 1_000),   // repeated total adds nothing
            Self.codexTotal(ago: 1, input: 2_500, cached: 1_900, out: 80, context: 1_500)])
        let r = CodexTokenReader(home: tree.root, calendar: Self.calendar)
        let tally = r.tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0] == TokenTotals(newInput: 300 + 300, output: 80, cached: 1_900))
        let session = try #require(tally.activeSessions.first)
        #expect(session.project == "island" && session.model == "gpt-x")
        #expect(session.contextTokens == 1_500 && session.contextWindow == 258_400 && session.newTokens == 680)
    }

    static func codexLast(ago: Double, total: Int, last: Int) -> String {
        #"{"timestamp":"\#(stamp(minutesAgo: ago))","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(total),"cached_input_tokens":0,"output_tokens":0},"last_token_usage":{"input_tokens":\#(last),"cached_input_tokens":0,"output_tokens":0},"model_context_window":1000}}}"#
    }

    @Test func codexForkedThreadCountsOwnUsageAndIsNotListed() throws {
        let tree = try TokenTree()
        let meta = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"cwd":"/work/x","parent_thread_id":"p","source":{"subagent":{"thread_spawn":{}}}}}"#
        try tree.write("sessions/2026/12/21/rollout-child.jsonl", [meta,
            Self.codexLast(ago: 2, total: 1_491_764, last: 89_689), Self.codexLast(ago: 1, total: 1_491_864, last: 100)])
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0].new == 100)   // the first line is a replay of the parent's turn: baseline only
        #expect(tally.activeSessions.isEmpty)
        // A plain string source is not a subagent.
        let plain = #"{"timestamp":"2026-12-21T17:00:00.000Z","type":"session_meta","payload":{"cwd":"/work/x","source":"exec"}}"#
        try tree.write("sessions/2026/12/21/rollout-plain.jsonl", [plain, Self.codexLast(ago: 1, total: 50, last: 50)])
        let both = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(both.activeSessions.count == 1 && both.totals[0].new == 100 + 50)
    }

    @Test func codexLongRunningSessionInAnOldDayFolderIsRead() throws {
        let tree = try TokenTree()
        try tree.write("sessions/2026/12/10/rollout-long.jsonl", [Self.codexLast(ago: 2, total: 700, last: 700)], modified: Self.now)
        let tally = CodexTokenReader(home: tree.root, calendar: Self.calendar).tally(intervals: [Self.today], now: Self.now)
        #expect(tally.totals[0].new == 700)
    }

    @Test func codexIncrementalAndInterval() throws {
        let tree = try TokenTree()
        let url = try tree.write("sessions/2026/12/21/rollout-a.jsonl", [
            Self.codexTotal(ago: 60 * 30, input: 500, cached: 0, out: 5, context: 500),   // yesterday
            Self.codexTotal(ago: 4, input: 2_000, cached: 600, out: 50, context: 900)])
        let r = CodexTokenReader(home: tree.root, calendar: Self.calendar)
        let first = r.tally(intervals: [Self.today, Self.week], now: Self.now)
        #expect(first.totals[0] == TokenTotals(newInput: 900, output: 45, cached: 600))
        #expect(first.totals[1].new == 505 + 945)
        try tree.append(url, [Self.codexTotal(ago: 1, input: 2_200, cached: 800, out: 60, context: 1_100)])
        let again = r.tally(intervals: [Self.today], now: Self.now)
        #expect(r.decodedLines == 3)
        #expect(again.totals[0].cached == 800)
        #expect(again.activeSessions.first?.project == "Codex")
    }
}
