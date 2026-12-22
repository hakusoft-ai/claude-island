import Darwin
import Foundation
import TokenMonitorCore

/// What a log file looked like when last read. A different inode or a smaller size means a new file.
struct TokenFileStamp: Equatable {
    let inode: UInt64
    let size: UInt64
    let modified: Date

    static func of(_ path: String) -> TokenFileStamp? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let seconds = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        return TokenFileStamp(inode: UInt64(info.st_ino), size: UInt64(max(0, info.st_size)), modified: Date(timeIntervalSince1970: seconds))
    }
}

/// Shared by both token readers: append-only line reading, a cheap byte pre-filter and a fast timestamp parser.
enum TokenLogIO {
    /// Calls `body` for each complete line from `offset`; returns the offset just past the last complete line, nil if unreadable.
    static func readLines(path: String, from offset: UInt64, chunk: Int = 4 * 1024 * 1024,
                          _ body: (UnsafeRawBufferPointer) -> Void) -> UInt64? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }
        var consumed = offset
        // One growing buffer: only the newly appended bytes are searched for a newline (so a line longer than a chunk is not
        // copied or rescanned per chunk), and the consumed prefix is dropped once per chunk.
        var buffer = Data()
        var lineStart = 0
        var scanFrom = 0
        do {
            try handle.seek(toOffset: offset)
            var more = true
            while more {
                // One pool per chunk: decoding autoreleases a lot, and a first scan reads gigabytes.
                try autoreleasepool {
                    guard let piece = try handle.read(upToCount: chunk), !piece.isEmpty else { more = false; return }
                    buffer.append(piece)
                    buffer.withUnsafeBytes { raw in
                        let base = raw.baseAddress!
                        while scanFrom < raw.count, let found = memchr(base + scanFrom, 10, raw.count - scanFrom) {
                            let end = base.distance(to: UnsafeRawPointer(found))
                            body(UnsafeRawBufferPointer(rebasing: raw[lineStart..<end]))
                            lineStart = end + 1
                            scanFrom = lineStart
                        }
                        scanFrom = raw.count
                    }
                    if lineStart > 0 {
                        // A fresh copy of the tail: unlike removeFirst, it lets the old (possibly huge) storage go.
                        buffer = Data(buffer[(buffer.startIndex + lineStart)...])
                        consumed += UInt64(lineStart)
                        scanFrom -= lineStart
                        lineStart = 0
                    }
                }
            }
        } catch {
            return consumed
        }
        return consumed
    }

    /// The first bytes of a file, to notice a file that was rewritten in place (same inode, same or larger size).
    static func head(_ path: String, count: Int = 64) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: count)
    }

    static func contains(_ line: UnsafeRawBufferPointer, _ needle: StaticString) -> Bool {
        guard let base = line.baseAddress, line.count >= needle.utf8CodeUnitCount else { return false }
        return memmem(base, line.count, needle.utf8Start, needle.utf8CodeUnitCount) != nil
    }

    /// "2026-12-21T14:07:48.262Z"; falls back to the system parser for other shapes.
    static func parseTime(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        func digits(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= bytes.count else { return nil }
            var value = 0
            for byte in bytes[from..<from + count] {
                guard byte >= 48, byte <= 57 else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard bytes.count >= 20, bytes[10] == 84, bytes.last == 90,
              let year = digits(0, 4), let month = digits(5, 2), let day = digits(8, 2),
              let hour = digits(11, 2), let minute = digits(14, 2), let second = digits(17, 2) else { return fallback(text) }
        var fraction = 0.0
        if bytes[19] == 46 {
            var scale = 0.1
            for byte in bytes[20..<bytes.count - 1] {
                guard byte >= 48, byte <= 57 else { return fallback(text) }
                fraction += Double(byte - 48) * scale
                scale /= 10
            }
        }
        // Days since 1970-01-01 (proleptic Gregorian, Howard Hinnant's algorithm).
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3_600 + minute * 60 + second) + fraction)
    }

    private static func fallback(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// Names in a folder, or nil when it cannot be listed.
    static func list(_ url: URL) -> [URL]? {
        try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    }

    static func isFolder(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }
}

/// Token usage from Claude Code logs: `<config>/projects/<dir>/<session>.jsonl`, plus
/// `<dir>/<session>/subagents/*.jsonl` (counted in totals and in the parent session, never listed on their own).
///
/// The weekly set is gigabytes, so each file keeps its byte offset and parsed turns; a rescan only parses appended bytes.
/// A turn is keyed by `message.id` (+ `requestId`) because logs repeat assistant lines; the last line wins.
public final class ClaudeTokenReader: @unchecked Sendable {
    let projects: URL
    let calendar: Calendar
    private let lock = NSLock()
    private var files: [String: FileState] = [:]
    /// Lines JSON-decoded so far (tests check that a rescan only parses new lines).
    private(set) var decodedLines = 0
    private let decoder = JSONDecoder()

    public init(projects: URL, calendar: Calendar = .autoupdatingCurrent) {
        self.projects = projects
        self.calendar = calendar
    }

    private struct Entry {
        var at: Date
        var tokens: TokenTotals
        var context: Int
        var model: String?
    }

    private struct FileState {
        var stamp: TokenFileStamp
        var offset: UInt64
        /// First bytes when last read; a different head on rescan means the file was rewritten.
        var head = Data()
        var entries: [String: Entry] = [:]
        var cwd: String?
    }

    private struct Source {
        let url: URL
        let dir: String
        let session: String
        let isSubagent: Bool
        var path: String { url.path }
        var key: String { dir + "/" + session }
    }

    public func tally(intervals: [DateInterval], now: Date) -> TokenTally {
        lock.lock()
        defer { lock.unlock() }
        guard TokenLogIO.isFolder(projects) else { return TokenTally(totals: intervals.map { _ in .zero }) }
        guard let dirs = TokenLogIO.list(projects) else {
            return TokenTally(totals: intervals.map { _ in .zero }, readable: false)
        }
        let since = intervals.map(\.start).min() ?? now
        let horizon = now.addingTimeInterval(-Self.cacheHorizon)
        var recent: [(Source, TokenFileStamp)] = []
        var newestOutside: (Source, TokenFileStamp)?
        var outsideSubagents: [String: [(Source, TokenFileStamp)]] = [:]
        var keep = Set<String>()
        for source in sources(in: dirs) {
            guard let stamp = TokenFileStamp.of(source.path) else { continue }
            if stamp.modified >= horizon { keep.insert(source.path) }
            if stamp.modified >= since {
                recent.append((source, stamp))
            } else if source.isSubagent {
                outsideSubagents[source.key, default: []].append((source, stamp))
            } else if newestOutside == nil || stamp.modified > newestOutside!.1.modified {
                newestOutside = (source, stamp)
            }
        }
        for (source, stamp) in recent { refresh(source, stamp) }
        var used = recent
        if !recent.contains(where: { hasTurns($0.0.path) }), let outside = newestOutside {
            // "Last used" fallback: the newest older session, with its own subagent files.
            used = [outside] + (outsideSubagents[outside.0.key] ?? [])
            for (source, stamp) in used { refresh(source, stamp); keep.insert(source.path) }
        }
        // Cached state outlives a short requested interval: it goes only once the file is older than the horizon.
        files = files.filter { keep.contains($0.key) }
        return assemble(used.map(\.0), intervals: intervals, now: now)
    }

    /// Per-file state is kept for this long, whatever intervals are asked for.
    static let cacheHorizon: TimeInterval = 8 * 86_400

    private func hasTurns(_ path: String) -> Bool { !(files[path]?.entries.isEmpty ?? true) }

    // MARK: files

    private func sources(in dirs: [URL]) -> [Source] {
        var found: [Source] = []
        for dir in dirs where TokenLogIO.isFolder(dir) {
            for entry in TokenLogIO.list(dir) ?? [] {
                if entry.pathExtension == "jsonl" {
                    found.append(Source(url: entry, dir: dir.lastPathComponent, session: entry.deletingPathExtension().lastPathComponent, isSubagent: false))
                } else {
                    let subagents = entry.appendingPathComponent("subagents", isDirectory: true)
                    for file in TokenLogIO.list(subagents) ?? [] where file.pathExtension == "jsonl" {
                        found.append(Source(url: file, dir: dir.lastPathComponent, session: entry.lastPathComponent, isSubagent: true))
                    }
                }
            }
        }
        return found
    }

    private func refresh(_ source: Source, _ stamp: TokenFileStamp) {
        var state = files[source.path]
        if let old = state, old.stamp.inode != stamp.inode || stamp.size < old.offset
            || (old.stamp != stamp && TokenLogIO.head(source.path, count: old.head.count) != old.head) { state = nil }
        var current = state ?? FileState(stamp: stamp, offset: 0)
        current.stamp = stamp
        guard stamp.size > current.offset else { files[source.path] = current; return }
        let end = TokenLogIO.readLines(path: source.path, from: current.offset) { line in
            guard TokenLogIO.contains(line, "\"usage\""), TokenLogIO.contains(line, "\"assistant\"") else { return }
            decodedLines += 1
            guard let parsed = try? decoder.decode(Line.self, from: Data(line)), parsed.type == "assistant",
                  let message = parsed.message, let usage = message.usage,
                  let at = parsed.timestamp.flatMap(TokenLogIO.parseTime) else { return }
            if let cwd = parsed.cwd, !cwd.isEmpty { current.cwd = cwd }
            let input = usage.input_tokens ?? 0, write = usage.cache_creation_input_tokens ?? 0, read = usage.cache_read_input_tokens ?? 0
            let key = message.id.map { $0 + "|" + (parsed.requestId ?? "") } ?? "line@\(current.entries.count)@\(at.timeIntervalSince1970)"
            current.entries[key] = Entry(at: at, tokens: TokenMath.claude(input: input, cacheCreation: write, output: usage.output_tokens ?? 0, cacheRead: read),
                                         context: input + write + read, model: message.model)
        }
        current.offset = end ?? current.offset
        current.head = TokenLogIO.head(source.path) ?? current.head
        files[source.path] = current
    }

    // MARK: result

    private func assemble(_ used: [Source], intervals: [DateInterval], now: Date) -> TokenTally {
        let startOfDay = calendar.startOfDay(for: now)
        let today = DateInterval(start: startOfDay, end: max(now, startOfDay))
        var totals = intervals.map { _ in TokenTotals.zero }
        var newestAt: Date?
        var todayBySession: [String: Int] = [:]
        var newestBySession: [String: Date] = [:]   // main file and subagent files together
        // A message id can appear in a session file and in its subagent files too: count it once across all files.
        var unique: [String: (session: String, entry: Entry)] = [:]
        for source in used {
            guard let state = files[source.path] else { continue }
            for (key, entry) in state.entries {
                let id = key.hasPrefix("line@") ? source.path + "#" + key : key
                if let old = unique[id], (old.entry.at, old.entry.tokens.new) >= (entry.at, entry.tokens.new) { continue }
                unique[id] = (source.key, entry)
            }
        }
        var bySession: [String: [TokenTurn]] = [:]
        for (session, entry) in unique.values { bySession[session, default: []].append(TokenTurn(at: entry.at, tokens: entry.tokens)) }
        var allTurns: [TokenTurn] = []
        for (session, turns) in bySession {
            for (index, interval) in intervals.enumerated() { totals[index] = totals[index] + TokenMath.sum(turns, in: interval) }
            todayBySession[session, default: 0] += TokenMath.sum(turns, in: today).new
            if let newest = turns.map(\.at).max() {
                newestAt = max(newestAt ?? newest, newest)
                newestBySession[session] = max(newestBySession[session] ?? newest, newest)
            }
            allTurns += turns
        }
        var sessions: [TokenSession] = []
        for source in used where !source.isSubagent {
            guard let state = files[source.path], let last = state.entries.values.max(by: { $0.at < $1.at }) else { continue }
            // Activity is the newest turn of the session or any of its subagents; context stays with the main file's last turn.
            sessions.append(TokenSession(id: source.session, project: TokenMath.projectName(cwd: state.cwd, fallback: source.dir),
                                         model: last.model, lastTurnAt: max(last.at, newestBySession[source.key] ?? last.at), newTokens: todayBySession[source.key] ?? 0,
                                         contextTokens: last.context, contextWindow: nil))
        }
        sessions.sort { $0.lastTurnAt > $1.lastTurnAt }
        let active = sessions.filter { TokenMath.isActive(lastTurnAt: $0.lastTurnAt, now: now) }
        var lastDay: TokenTotals?
        if let newestAt {
            let day = calendar.dateInterval(of: .day, for: newestAt) ?? DateInterval(start: newestAt, duration: 1)
            lastDay = TokenMath.sum(allTurns, in: day)
        }
        return TokenTally(totals: totals, activeSessions: active, lastSession: sessions.first, lastUsed: newestAt, lastUsedDay: lastDay)
    }

    private struct Line: Decodable {
        let type: String?
        let timestamp: String?
        let cwd: String?
        let requestId: String?
        let message: Message?
    }

    private struct Message: Decodable {
        let id: String?
        let model: String?
        let usage: Usage?
    }

    private struct Usage: Decodable {
        let input_tokens: Int?
        let cache_creation_input_tokens: Int?
        let cache_read_input_tokens: Int?
        let output_tokens: Int?
    }
}
