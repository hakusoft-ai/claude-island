import Foundation
import TokenMonitorCore

/// Token usage from Codex rollout logs: `<codex home>/sessions/YYYY/MM/DD/rollout-*.jsonl`.
///
/// `total_token_usage` is cumulative per file, so a turn is the difference from the previous `token_count` line
/// in that file. Each file keeps its byte offset and last total; a rescan only parses appended bytes.
public final class CodexTokenReader: @unchecked Sendable {
    let sessions: URL
    let calendar: Calendar
    private let lock = NSLock()
    private var files: [String: FileState] = [:]
    /// Lines JSON-decoded so far (tests check that a rescan only parses new lines).
    private(set) var decodedLines = 0
    private let decoder = JSONDecoder()

    /// `home` is the Codex home (see `CodexLogReader.defaultHome`); logs are read from `<home>/sessions`.
    public init(home: URL, calendar: Calendar = .autoupdatingCurrent) {
        self.sessions = home.appendingPathComponent("sessions", isDirectory: true)
        self.calendar = calendar
    }

    private struct FileState {
        var stamp: TokenFileStamp
        var offset: UInt64
        /// First bytes when last read; a different head on rescan means the file was rewritten.
        var head = Data()
        var last: TokenMath.Cumulative?
        var turns: [TokenTurn] = []
        var cwd: String?
        var model: String?
        var context = 0
        var window: Int?
        var lastTurnAt: Date?
        /// Forked or subagent thread: counted in totals, never listed.
        var isChild = false
        /// Ids are taken from the first `session_meta` only: a fork repeats its parent's meta as line 2.
        var sawMeta = false
        /// `session_meta` ids: this thread's, and its parent's for a child thread.
        var threadId: String?
        var parentId: String?
    }

    /// Per-file state is kept for this long, whatever intervals are asked for.
    static let cacheHorizon: TimeInterval = 8 * 86_400

    public func tally(intervals: [DateInterval], now: Date) -> TokenTally {
        lock.lock()
        defer { lock.unlock() }
        let empty = TokenTally(totals: intervals.map { _ in .zero })
        guard TokenLogIO.isFolder(sessions) else { return empty }
        guard let days = dayFolders() else {
            var result = empty
            result.readable = false
            return result
        }
        let since = intervals.map(\.start).min() ?? now
        let horizon = now.addingTimeInterval(-Self.cacheHorizon)
        var recent: [(URL, TokenFileStamp)] = []
        var newestOutside: (URL, TokenFileStamp)?
        var keep = Set<String>()
        func scan(_ folders: [(Date, URL)]) {
            for (_, folder) in folders {
                for file in TokenLogIO.list(folder) ?? [] where file.pathExtension == "jsonl" {
                    guard let stamp = TokenFileStamp.of(file.path) else { continue }
                    if stamp.modified >= horizon { keep.insert(file.path) }
                    if stamp.modified >= since {
                        recent.append((file, stamp))
                    } else if newestOutside == nil || stamp.modified > newestOutside!.1.modified {
                        newestOutside = (file, stamp)
                    }
                }
            }
        }
        scan(days)   // listing every rollout file is cheap (stat only); the file's mtime is the filter
        for (url, stamp) in recent { refresh(url, stamp) }
        var used = recent
        if !recent.contains(where: { !(files[$0.0.path]?.turns.isEmpty ?? true) }), let outside = newestOutside {
            refresh(outside.0, outside.1)   // nothing recent: the newest older file answers "Last used"
            keep.insert(outside.0.path)
            used = [outside]
        }
        // Cached state outlives a short requested interval: it goes only once the file is older than the horizon.
        files = files.filter { keep.contains($0.key) }
        return assemble(used.map(\.0), intervals: intervals, now: now)
    }

    /// Day folders with the date they stand for, nil when `sessions` cannot be listed.
    private func dayFolders() -> [(Date, URL)]? {
        guard let years = TokenLogIO.list(sessions) else { return nil }
        var found: [(Date, URL)] = []
        for year in years.filter(Self.isNumber) {
            for month in (TokenLogIO.list(year) ?? []).filter(Self.isNumber) {
                for day in (TokenLogIO.list(month) ?? []).filter(Self.isNumber) {
                    var parts = DateComponents()
                    parts.year = Int(year.lastPathComponent)
                    parts.month = Int(month.lastPathComponent)
                    parts.day = Int(day.lastPathComponent)
                    if let date = calendar.date(from: parts) { found.append((date, day)) }
                }
            }
        }
        return found
    }

    private static func isNumber(_ url: URL) -> Bool {
        !url.lastPathComponent.isEmpty && url.lastPathComponent.allSatisfy(\.isASCIIDigit) && TokenLogIO.isFolder(url)
    }

    private func refresh(_ url: URL, _ stamp: TokenFileStamp) {
        let path = url.path
        var state = files[path]
        if let old = state, old.stamp.inode != stamp.inode || stamp.size < old.offset
            || (old.stamp != stamp && TokenLogIO.head(path, count: old.head.count) != old.head) { state = nil }
        var current = state ?? FileState(stamp: stamp, offset: 0)
        current.stamp = stamp
        guard stamp.size > current.offset else { files[path] = current; return }
        let end = TokenLogIO.readLines(path: path, from: current.offset) { line in
            guard TokenLogIO.contains(line, "\"token_count\"") || TokenLogIO.contains(line, "\"turn_context\"")
                    || TokenLogIO.contains(line, "\"session_meta\"") else { return }
            decodedLines += 1
            guard let parsed = try? decoder.decode(Line.self, from: Data(line)), let payload = parsed.payload else { return }
            switch parsed.type {
            case "session_meta", "turn_context":
                // Forks repeat the parent's session_meta later in the file: only the first one (and turn contexts) describe this thread.
                let describesThread = parsed.type == "turn_context" || !current.sawMeta
                if describesThread, let cwd = payload.cwd, !cwd.isEmpty { current.cwd = cwd }
                if describesThread, let model = payload.model, !model.isEmpty { current.model = model }
                if parsed.type == "session_meta", !current.sawMeta {
                    current.sawMeta = true
                    current.isChild = payload.parent_thread_id != nil || payload.source?.isSubagent == true
                    current.threadId = payload.id ?? payload.session_id
                    current.parentId = payload.parent_thread_id
                }
            case "event_msg" where payload.type == "token_count":
                guard let info = payload.info, let total = info.total_token_usage,
                      let at = parsed.timestamp.flatMap(TokenLogIO.parseTime) else { return }
                let total3 = TokenMath.Cumulative(input: total.input_tokens ?? 0, cached: total.cached_input_tokens ?? 0, output: total.output_tokens ?? 0)
                let own = info.last_token_usage.map {
                    TokenMath.Cumulative(input: $0.input_tokens ?? 0, cached: $0.cached_input_tokens ?? 0, output: $0.output_tokens ?? 0)
                }
                if current.isChild, current.last == nil, let own, own != total3 {
                    // A forked thread can start with a replay of the parent's last turn (total beyond its own last usage):
                    // that sets the baseline and counts nothing. A fresh counter (total == last) is the thread's own first turn.
                    current.last = total3
                } else if total3 != current.last {
                    current.turns.append(TokenTurn(at: at, tokens: TokenMath.codexDelta(from: current.last, to: total3, last: own)))
                    current.last = total3
                }
                current.context = info.last_token_usage?.input_tokens ?? current.context
                current.window = info.model_context_window ?? current.window
                current.lastTurnAt = max(current.lastTurnAt ?? at, at)
            default: break
            }
        }
        current.offset = end ?? current.offset
        current.head = TokenLogIO.head(path) ?? current.head
        files[path] = current
    }

    private func assemble(_ used: [URL], intervals: [DateInterval], now: Date) -> TokenTally {
        let startOfDay = calendar.startOfDay(for: now)
        let today = DateInterval(start: startOfDay, end: max(now, startOfDay))
        var totals = intervals.map { _ in TokenTotals.zero }
        var allTurns: [TokenTurn] = []
        var list: [TokenSession] = []
        // A child thread's work today is added to its parent's figure when the parent is in the set.
        var childToday: [String: Int] = [:]
        var childLast: [String: Date] = [:]
        for url in used {
            if let state = files[url.path], state.isChild, let parent = state.parentId {
                childToday[parent, default: 0] += TokenMath.sum(state.turns, in: today).new
                if let last = state.lastTurnAt { childLast[parent] = max(childLast[parent] ?? last, last) }
            }
        }
        for url in used {
            guard let state = files[url.path] else { continue }
            for (index, interval) in intervals.enumerated() { totals[index] = totals[index] + TokenMath.sum(state.turns, in: interval) }
            allTurns += state.turns
            guard !state.isChild, let last = state.lastTurnAt else { continue }
            let own = TokenMath.sum(state.turns, in: today).new
            list.append(TokenSession(id: url.deletingPathExtension().lastPathComponent, project: TokenMath.projectName(cwd: state.cwd, fallback: "Codex"),
                                     model: state.model, lastTurnAt: max(last, state.threadId.flatMap { childLast[$0] } ?? last), newTokens: own + (state.threadId.flatMap { childToday[$0] } ?? 0),
                                     contextTokens: state.context, contextWindow: state.window))
        }
        list.sort { $0.lastTurnAt > $1.lastTurnAt }
        let active = list.filter { TokenMath.isActive(lastTurnAt: $0.lastTurnAt, now: now) }
        let newest = allTurns.map(\.at).max()
        let lastDay = newest.map { at in TokenMath.sum(allTurns, in: calendar.dateInterval(of: .day, for: at) ?? DateInterval(start: at, duration: 1)) }
        return TokenTally(totals: totals, activeSessions: active, lastSession: list.first, lastUsed: newest, lastUsedDay: lastDay)
    }

    private struct Line: Decodable {
        let type: String?
        let timestamp: String?
        let payload: Payload?
    }

    private struct Payload: Decodable {
        let type: String?
        let cwd: String?
        let model: String?
        let parent_thread_id: String?
        let id: String?
        let session_id: String?
        let source: Source?
        let info: Info?
    }

    /// `session_meta.source` is a string ("exec", "cli") or an object; `{"subagent": ...}` marks a subagent thread.
    private struct Source: Decodable {
        let isSubagent: Bool
        private enum Keys: String, CodingKey { case subagent }
        init(from decoder: Decoder) throws {
            if let keyed = try? decoder.container(keyedBy: Keys.self), keyed.contains(.subagent),
               (try? keyed.decodeNil(forKey: .subagent)) != true {
                isSubagent = true
            } else {
                isSubagent = false
            }
        }
    }

    private struct Info: Decodable {
        let total_token_usage: Usage?
        let last_token_usage: Usage?
        let model_context_window: Int?
    }

    private struct Usage: Decodable {
        let input_tokens: Int?
        let cached_input_tokens: Int?
        let output_tokens: Int?
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
