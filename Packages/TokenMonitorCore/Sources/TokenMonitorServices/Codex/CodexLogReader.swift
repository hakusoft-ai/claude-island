import Foundation
import TokenMonitorCore

/// A log file as it stood at the last scan; an unchanged set of stamps means nothing needs re-reading.
public struct CodexFileStamp: Equatable, Sendable {
    public let path: String
    public let modified: Date
    public let size: Int
    let created: Date?
}

public struct CodexScan: Equatable, Sendable {
    /// `<codex home>/sessions` exists.
    public var sessionsFound: Bool
    public var reading: CodexReading?
    var stamps: [CodexFileStamp]
    /// The log file the reading came from; looked at again on every scan, so a session resumed in an old day folder is not lost.
    var sourcePath: String? = nil
    var pendingDrop: Date?
    public var confirmAt: Date? { pendingDrop?.addingTimeInterval(30) }
    var retryAt: Date?
}

/// Finds the newest Codex rate-limit reading without ever reading the whole log tree (it can be hundreds of MB).
/// Lists the newest day folders (stat only), takes the few most recently modified `.jsonl` files plus the file the last reading
/// came from, reads only the tail of each, and keeps the reading Codex logged last.
public struct CodexLogReader: Sendable {
    public let home: URL
    /// How many day folders (newest first) to look in. Files are only stat-ed there, so a month of folders is cheap.
    public var maxDayFolders = 30
    /// Fast path. Up to eight more candidates are considered if they could contain newer readings.
    public var maxFiles = 4
    /// Hard per-file bound. The first pass reads at most 256 KiB.
    public var tailBytes = 2 * 1024 * 1024

    public init(home: URL) { self.home = home }

    /// `$CODEX_HOME` when set and not empty, else `~/.codex`.
    public static func defaultHome(env: [String: String], userHome: String) -> URL {
        if let custom = env["CODEX_HOME"], !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        return URL(fileURLWithPath: userHome, isDirectory: true).appendingPathComponent(".codex", isDirectory: true)
    }

    public var sessions: URL { home.appendingPathComponent("sessions", isDirectory: true) }

    /// One scan. Pass the previous result to skip re-reading when the newest files have not changed.
    public func scan(previous: CodexScan? = nil, now: Date = Date()) -> CodexScan {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: sessions.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return CodexScan(sessionsFound: false, reading: nil, stamps: [])
        }
        var files = newestFiles()
        if let path = previous?.sourcePath, !files.contains(where: { $0.stamp.path == path }), let source = candidate(at: URL(fileURLWithPath: path)) {
            files.append(source)
        }
        let stamps = files.map(\.stamp)
        if let previous, previous.sessionsFound, previous.stamps == stamps,
           previous.reading?.isPlausible(now: now) != false, previous.retryAt.map({ now < $0 }) ?? true {
            return previous
        }

        // Keep an observation across appends, even if a large tool result pushed it
        // outside our read budget. Never carry it across removal or truncation.
        var samples: [Sample] = []
        if let previous, let reading = previous.reading, reading.isPlausible(now: now),
           let path = previous.sourcePath, let old = previous.stamps.first(where: { $0.path == path }),
           let current = stamps.first(where: { $0.path == path }), current.created == old.created,
           current == old || current.size > old.size {
            samples.append(Sample(reading: reading, path: path))
        }
        var retryAt: Date?
        for (index, file) in files.enumerated() {
            // A file modified before our latest observation normally cannot improve it.
            if index >= maxFiles, file.stamp.path != previous?.sourcePath,
               samples.contains(where: { $0.reading.takenAt >= file.stamp.modified }) { continue }
            if let reading = readNewest(in: file.url, now: now, retryAt: &retryAt) {
                samples.append(Sample(reading: reading, path: file.stamp.path))
            }
        }
        samples.sort { $0.reading.takenAt > $1.reading.takenAt }
        var result = CodexScan(sessionsFound: true, reading: samples.first?.reading, stamps: stamps,
                               sourcePath: samples.first?.path, retryAt: retryAt)

        // Concurrent sessions can briefly echo an older percentage with a newer
        // timestamp. Confirm a cross-session drop with a second event or 30 s
        // of persistence. Never extend the age of the observation we keep.
        if let latest = samples.first, latest.reading.age(now: now) < 30,
           previous?.reading?.takenAt != latest.reading.takenAt,
           previous?.pendingDrop.map({ latest.reading.takenAt <= $0 }) ?? true,
           let prior = samples.dropFirst().first, prior.path != latest.path,
           prior.reading.takenAt >= (previous?.reading?.takenAt ?? .distantPast),
           latest.isTransientDrop(from: prior) {
            result.reading = prior.reading
            result.sourcePath = prior.path
            result.pendingDrop = latest.reading.takenAt
            result.retryAt = min(retryAt ?? .distantFuture, result.confirmAt ?? .distantFuture)
        }
        return result
    }

    private struct Sample {
        let reading: CodexReading
        let path: String

        func isTransientDrop(from previous: Sample) -> Bool {
            let earlier = previous.reading
            guard reading.takenAt.timeIntervalSince(earlier.takenAt) <= 120,
                  reading.planType == earlier.planType, reading.windows.count == earlier.windows.count else { return false }
            var dropped = false
            for (new, old) in zip(reading.windows, earlier.windows) {
                guard new.id == old.id, new.windowMinutes == old.windowMinutes,
                      let reset = old.resetsAt, reset > reading.takenAt,
                      AlertRules.samePeriod(new.resetsAt, reset), new.usedPercent <= old.usedPercent else { return false }
                if new.usedPercent < old.usedPercent { dropped = true }
            }
            return dropped
        }
    }

    // MARK: files

    private struct Candidate { let url: URL; let stamp: CodexFileStamp }

    private static let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .creationDateKey, .isRegularFileKey]

    private func candidate(at url: URL) -> Candidate? {
        guard let values = try? url.resourceValues(forKeys: Set(Self.keys)), values.isRegularFile == true,
              let modified = values.contentModificationDate else { return nil }
        return Candidate(url: url, stamp: CodexFileStamp(path: url.path, modified: modified, size: values.fileSize ?? 0,
                                                          created: values.creationDate))
    }

    /// The primary and fallback rollout files in the newest `maxDayFolders` day folders (stat only).
    private func newestFiles() -> [Candidate] {
        var found: [Candidate] = []
        for day in dayFolders() {
            let entries = (try? FileManager.default.contentsOfDirectory(at: day, includingPropertiesForKeys: Self.keys)) ?? []
            for url in entries where url.pathExtension == "jsonl" {
                if let item = candidate(at: url) { found.append(item) }
            }
        }
        found.sort { $0.stamp.modified != $1.stamp.modified ? $0.stamp.modified > $1.stamp.modified : $0.stamp.path > $1.stamp.path }
        return Array(found.prefix(maxFiles + 8))
    }

    /// `sessions/YYYY/MM/DD`, newest first, at most `maxDayFolders`.
    private func dayFolders() -> [URL] {
        var days: [URL] = []
        for year in numbered(in: sessions) {
            for month in numbered(in: year) {
                days += numbered(in: month)
            }
        }
        // Names are zero-padded, so sorting the paths sorts the dates.
        return Array(days.sorted { $0.path > $1.path }.prefix(maxDayFolders))
    }

    /// Sub-folders whose name is all digits, newest first.
    private func numbered(in folder: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return entries
            .filter { !$0.lastPathComponent.isEmpty && $0.lastPathComponent.allSatisfy(\.isASCIIDigit) && ((try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    // MARK: tail

    private func readNewest(in url: URL, now: Date, retryAt: inout Date?) -> CodexReading? {
        guard tailBytes > 0, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            let size = try handle.seekToEnd()
            var count = min(tailBytes, 256 * 1024)
            while true {
                let offset = size - min(size, UInt64(count))
                // Include the preceding byte. A newline there means the first record is complete.
                let start = offset > 0 ? offset - 1 : 0
                try handle.seek(toOffset: start)
                let data = try handle.read(upToCount: Int(size - start)) ?? Data()
                var bytes = data[...]
                if offset > 0 {
                    bytes = bytes.drop(while: { $0 != 10 }).dropFirst()
                }
                for line in bytes.split(separator: 10).reversed() {
                    guard let reading = CodexLogParser.parse(line: String(decoding: line, as: UTF8.self)) else { continue }
                    if reading.isPlausible(now: now) { return reading }
                    retryAt = min(retryAt ?? .distantFuture, reading.takenAt.addingTimeInterval(-CodexReading.clockTolerance))
                }
                if offset == 0 || count == tailBytes { return nil }
                count = tailBytes
            }
        } catch {
            retryAt = min(retryAt ?? .distantFuture, now.addingTimeInterval(60))
            return nil
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
