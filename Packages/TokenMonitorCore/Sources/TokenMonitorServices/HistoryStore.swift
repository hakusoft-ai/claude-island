import Foundation
import TokenMonitorCore

/// Append-only JSON lines at `<root>/<accountId>/history.jsonl` (Step 9). No secrets.
/// Every file is 0600 and every directory 0700.
public struct HistoryStore: Sendable {
    let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func fileURL(_ accountId: String) -> URL {
        let safe = accountId.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return root.appendingPathComponent(safe.isEmpty ? "_unknown" : safe).appendingPathComponent("history.jsonl")
    }

    /// Remembers when the account's file was last compacted, so compaction runs at most daily.
    func markerURL(_ accountId: String) -> URL {
        fileURL(accountId).deletingLastPathComponent().appendingPathComponent("compacted-at")
    }

    /// Appends, then compacts when the last compaction is a day old (a menu-bar app can run for months
    /// without a relaunch). A compaction that fails never fails the append: the file is left as it was
    /// and the next append tries again, because the marker is only written after a successful rewrite.
    public func append(_ samples: [HistorySample], accountId: String, now: Date = Date()) throws {
        guard !samples.isEmpty else { return }
        let url = fileURL(accountId)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let lines = try Self.lines(samples)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(lines.utf8))
        } else {
            try Data(lines.utf8).write(to: url, options: .atomic)
        }
        try Self.restrict(url)
        _ = try? compactIfDue(accountId: accountId, now: now)
    }

    /// Each line is decoded on its own, so a damaged line (bad JSON or an invalid UTF-8 byte) costs only
    /// itself. A missing file is an empty history; a file that cannot be read is a failure.
    public func loadResult(accountId: String) -> Result<[HistorySample], Error> {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL(accountId))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .success([])
        } catch {
            return .failure(error)
        }
        let samples = data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? Self.decoder.decode(HistorySample.self, from: Data($0))
        }
        return .success(samples)
    }

    /// Same read on a background thread, for views that must not block the main actor.
    public func loadAsync(accountId: String) async -> Result<[HistorySample], Error> {
        let store = self
        return await Task.detached(priority: .userInitiated) { store.loadResult(accountId: accountId) }.value
    }

    /// Convenience for callers that only draw: a failed read shows no samples. Use `loadResult`
    /// when the difference matters.
    public func load(accountId: String) -> [HistorySample] {
        (try? loadResult(accountId: accountId).get()) ?? []
    }

    /// Raw 14 days, hourly max beyond, 90-day cap. Throws, and writes nothing, when the file cannot be read.
    public func compact(accountId: String, now: Date) throws {
        let kept = Downsampler.compact(try loadResult(accountId: accountId).get(), now: now)
        let url = fileURL(accountId)
        try Data(try Self.lines(kept).utf8).write(to: url, options: .atomic)
        try Self.restrict(url)
        try writeMarker(accountId: accountId, now: now)
    }

    private func writeMarker(accountId: String, now: Date) throws {
        try Data(String(now.timeIntervalSince1970).utf8).write(to: markerURL(accountId), options: .atomic)
        try Self.restrict(markerURL(accountId))
    }

    /// Compacts when never done or last done a day or more ago. Returns whether it ran.
    @discardableResult
    public func compactIfDue(accountId: String, now: Date) throws -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL(accountId).path) else { return false }
        guard let text = try? String(contentsOf: markerURL(accountId), encoding: .utf8), let last = TimeInterval(text) else {
            try writeMarker(accountId: accountId, now: now)   // no record yet: start the daily clock, compact tomorrow
            return false
        }
        if last <= now.timeIntervalSince1970, now.timeIntervalSince1970 - last < 86_400 { return false }
        try compact(accountId: accountId, now: now)
        return true
    }

    /// Removes the account's file. A file that is already gone is fine; one that cannot be removed throws (D-46).
    public func clear(accountId: String) throws {
        do {
            try FileManager.default.removeItem(at: fileURL(accountId))
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }

    public func exportCSV(accountId: String) -> String {
        let rows = load(accountId: accountId).map { sample in
            [sample.ts.formatted(.iso8601), sample.windowId, String(sample.usedPercent),
             sample.resetsAt?.formatted(.iso8601) ?? ""].joined(separator: ",")
        }
        return (["time,window,used_percent,resets_at"] + rows).joined(separator: "\n") + "\n"
    }

    static func lines(_ samples: [HistorySample]) throws -> String {
        try samples.map { String(decoding: try encoder.encode($0), as: UTF8.self) + "\n" }.joined()
    }

    static func restrict(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
