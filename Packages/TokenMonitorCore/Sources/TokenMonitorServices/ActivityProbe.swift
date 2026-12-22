import CoreServices
import Foundation

/// "Is Claude Code being used?" from `<configDir>/projects`, locally, with no recursion.
///
/// Measured on this Mac (impl-A notes): appending to an existing session file
/// `projects/<dir>/<session>.jsonl` does NOT change the mtime of `projects/<dir>`, so directory
/// mtimes misreport an active session as idle. Therefore:
/// - FSEvents runs with **file events** (`kFSEventStreamCreateFlagFileEvents`), 30 s latency; any
///   event under `projects` marks activity now.
/// - The fallback (stream could not be created, or `projects` did not exist yet) scans **file**
///   mtimes two levels deep (`projects/<dir>/<file>`), at most once a minute. No recursive glob.
public final class ActivityProbe: @unchecked Sendable {
    public static let minimumScanSpacing: TimeInterval = 60
    static let latency: CFTimeInterval = 30

    let projects: URL
    let now: @Sendable () -> Date
    private let lock = NSLock()
    private var lastScanAt: Date?
    private var lastActivity: Date?
    private var stream: FSEventStreamRef?
    private var wantsWatching = false
    private let queue = DispatchQueue(label: "ai.hakusoft.claudeisland.activity", qos: .utility)

    public init(projects: URL, now: @escaping @Sendable () -> Date = Date.init) {
        self.projects = projects
        self.now = now
    }

    deinit { stopWatching() }

    public var isWatching: Bool { lock.withLock { stream != nil } }

    /// Newest activity seen. While FSEvents runs, events are authoritative and no scan happens;
    /// otherwise the two-level file scan runs at most once a minute.
    public func latestActivity() -> Date? {
        let retry = lock.withLock { wantsWatching && stream == nil }
        if retry, FileManager.default.fileExists(atPath: projects.path) { openStream() }   // `projects` appeared later
        return scanIfDue()
    }

    private func scanIfDue() -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if stream != nil, lastScanAt != nil { return lastActivity }
        if let lastScanAt, now().timeIntervalSince(lastScanAt) < Self.minimumScanSpacing { return lastActivity }
        lastScanAt = now()
        let scanned = Self.newestFileModification(in: projects)
        lastActivity = [lastActivity, scanned].compactMap { $0 }.max()
        return lastActivity
    }

    public func markActive(at date: Date) {
        lock.withLock { lastActivity = max(lastActivity ?? date, date) }
    }

    /// Newest mtime of a FILE at `projects/<dir>/<file>`. Directory mtimes are ignored on purpose.
    static func newestFileModification(in projects: URL) -> Date? {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey]
        guard let dirs = try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: Array(keys),
                                                     options: [.skipsHiddenFiles]) else { return nil }
        var newest: Date?
        for dir in dirs where (try? dir.resourceValues(forKeys: keys))?.isDirectory == true {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys),
                                                     options: [.skipsHiddenFiles])) ?? []
            for file in files {
                guard let values = try? file.resourceValues(forKeys: keys), values.isDirectory != true,
                      let modified = values.contentModificationDate else { continue }
                newest = max(newest ?? modified, modified)
            }
        }
        return newest
    }

    // MARK: FSEvents

    /// Starts the file-event stream. Seeds activity with one scan so a session that was already
    /// running at launch is not reported idle. Returns false when the stream could not start
    /// (the fallback scan is used, and every `latestActivity()` retries once `projects` exists).
    @discardableResult
    public func startWatching() -> Bool {
        lock.withLock { wantsWatching = true }
        _ = scanIfDue()
        return openStream()
    }

    @discardableResult
    private func openStream() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard stream == nil else { return true }
        guard FileManager.default.fileExists(atPath: projects.path) else { return false }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let probe = Unmanaged<ActivityProbe>.fromOpaque(info).takeUnretainedValue()
            probe.markActive(at: probe.now())
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(
            nil, callback, &context, [projects.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.latency, flags
        ) else { return false }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        stream = created
        return true
    }

    /// The stream is detached under the lock but stopped outside it, so a callback that is
    /// waiting for the lock in `markActive` cannot deadlock against `FSEventStreamStop`.
    public func stopWatching() {
        lock.withLock { wantsWatching = false }
        let detached: FSEventStreamRef? = lock.withLock {
            defer { stream = nil }
            return stream
        }
        guard let detached else { return }
        FSEventStreamStop(detached)
        FSEventStreamInvalidate(detached)
        FSEventStreamRelease(detached)
    }
}
