import Foundation
import TokenMonitorCore

/// Append-only JSON lines at `<root>/<accountId>/credits-history.jsonl`, beside `history.jsonl`.
/// Same layout, permissions (file 0600, directory 0700) and daily compaction as `HistoryStore`.
public struct CreditHistoryStore: Sendable {
    let root: URL

    /// A repeat of the newest value inside this window is a duplicate snapshot notification, not news.
    static let duplicateWindow: TimeInterval = 10 * 60

    public init(root: URL) {
        self.root = root
    }

    public func fileURL(_ accountId: String) -> URL {
        let safe = accountId.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return root.appendingPathComponent(safe.isEmpty ? "_unknown" : safe).appendingPathComponent("credits-history.jsonl")
    }

    func markerURL(_ accountId: String) -> URL {
        fileURL(accountId).deletingLastPathComponent().appendingPathComponent("credits-compacted-at")
    }

    /// Skips a sample equal to the newest stored one that is under 10 minutes old; otherwise records it,
    /// unchanged values included (a flat balance says nothing is being spent). Compacts at most daily;
    /// a failed compaction never fails the append.
    public func append(_ sample: CreditSample, accountId: String) throws {
        let existing = load(accountId: accountId)
        if let newest = existing.max(by: { $0.ts < $1.ts }), newest.remainingMinor == sample.remainingMinor,
           abs(sample.ts.timeIntervalSince(newest.ts)) < Self.duplicateWindow { return }
        let url = fileURL(accountId)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let line = Data(try Self.lines([sample]).utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
        try Self.restrict(url)
        _ = try? compactIfDue(accountId: accountId, now: sample.ts)
    }

    /// Each line is decoded on its own, so a damaged line costs only itself. Missing or unreadable = empty.
    public func load(accountId: String) -> [CreditSample] {
        guard let data = try? Data(contentsOf: fileURL(accountId)) else { return [] }
        return data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? Self.decoder.decode(CreditSample.self, from: Data($0))
        }
    }

    /// Same read on a background thread, for views that must not block the main actor.
    public func loadAsync(accountId: String) async -> [CreditSample] {
        let store = self
        return await Task.detached(priority: .userInitiated) { store.load(accountId: accountId) }.value
    }

    /// Keeps 14 days, sorted. Writes nothing when the file is missing.
    public func compact(accountId: String, now: Date) throws {
        let kept = CreditSamples.compact(load(accountId: accountId), now: now)
        let url = fileURL(accountId)
        try Data(try Self.lines(kept).utf8).write(to: url, options: .atomic)
        try Self.restrict(url)
        try Data(String(now.timeIntervalSince1970).utf8).write(to: markerURL(accountId), options: .atomic)
        try Self.restrict(markerURL(accountId))
    }

    /// Compacts when never done or last done a day or more ago. Returns whether it ran.
    @discardableResult
    public func compactIfDue(accountId: String, now: Date) throws -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL(accountId).path) else { return false }
        if let text = try? String(contentsOf: markerURL(accountId), encoding: .utf8), let last = TimeInterval(text),
           last <= now.timeIntervalSince1970, now.timeIntervalSince1970 - last < 86_400 { return false }
        try compact(accountId: accountId, now: now)
        return true
    }

    /// Removes the account's file. A file that is already gone is fine.
    public func clear(accountId: String) throws {
        do {
            try FileManager.default.removeItem(at: fileURL(accountId))
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }

    static func lines(_ samples: [CreditSample]) throws -> String {
        try samples.map { String(decoding: try HistoryStore.encoder.encode($0), as: UTF8.self) + "\n" }.joined()
    }

    static func restrict(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static let decoder = HistoryStore.decoder
}
