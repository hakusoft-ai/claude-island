import Foundation
import TokenMonitorCore

/// Advanced > Debug log. Every line passes through `Redactor`; nothing is written while the switch
/// is off. One owner-only file, rotated to `<name>.1` when it would pass `maxBytes`, so the pair
/// stays under about twice the cap.
public final class DebugLog: @unchecked Sendable {
    private let fileURL: URL
    private let maxBytes: Int
    private let isEnabled: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    public init(fileURL: URL, maxBytes: Int = 512 * 1024, isEnabled: @escaping @Sendable () -> Bool,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.fileURL = fileURL
        self.maxBytes = maxBytes
        self.isEnabled = isEnabled
        self.now = now
    }

    /// `~/Library/Logs/<app>/debug.log`.
    public static func defaultURL(appName: String = "ClaudeIsland") -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/\(appName)/debug.log")
    }

    /// True when a line was written. A failed write returns false: logging must never break the app.
    @discardableResult
    public func log(_ message: String) -> Bool {
        guard isEnabled() else { return false }
        let stamp = now().formatted(.iso8601)
        let line = Data("\(stamp) \(Redactor.redact(message))\n".utf8)
        return lock.withLock { append(line) }
    }

    private func append(_ line: Data) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try rotateIfNeeded(adding: line.count)
            if !fm.fileExists(atPath: fileURL.path) {
                guard fm.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            return true
        } catch {
            return false
        }
    }

    private func rotateIfNeeded(adding bytes: Int) throws {
        let fm = FileManager.default
        guard let size = try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? Int, size + bytes > maxBytes else { return }
        let old = fileURL.appendingPathExtension("1")
        if fm.fileExists(atPath: old.path) { try fm.removeItem(at: old) }
        try fm.moveItem(at: fileURL, to: old)
    }
}
