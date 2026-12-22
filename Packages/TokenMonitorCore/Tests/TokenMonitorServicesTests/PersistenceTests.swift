import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@Suite("StateStore, request log, history, activity")
struct PersistenceTests {
    @Test func fileStateStoreRoundTripPermissionsAndNoSecrets() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FileStateStore(root: root)
        let budget = RequestBudget(log: [RequestRecord(at: t0, trigger: .manual, status: 429, retryAfter: "0", outcome: "http")], retryAt: t0.addingTimeInterval(900))
        store.saveDevice(DeviceState(budget: budget, lastKeepAliveAt: t0))
        let snap = UsageSnapshot(accountId: "acct-1", accountEmail: "a@example.com", windows: [], spend: nil, plan: nil,
                                 source: .oauthUsage, fetchedAt: t0, schemaWarnings: [])
        store.saveAccount(AccountState(snapshot: snap, alerts: AlertLedger(fired: ["k"])), accountId: "acct-1")
        #expect(store.loadDevice() == DeviceState(budget: budget, lastKeepAliveAt: t0))
        #expect(store.loadAccount("acct-1").snapshot == snap)
        #expect(store.lastAccountId() == "acct-1")
        #expect(store.loadAccount("other") == AccountState())
        let path = root.appendingPathComponent("device-state.json").path
        let perms = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        let all = try FileManager.default.subpathsOfDirectory(atPath: root.path)
            .compactMap { try? String(contentsOfFile: root.appendingPathComponent($0).path, encoding: .utf8) }.joined()
        #expect(!all.lowercased().contains("token"))
        #expect(!all.contains("Bearer"))
    }

    @Test func accountKeysCannotEscapeTheRoot() {
        let store = FileStateStore(root: URL(fileURLWithPath: "/r"))
        #expect(store.accountURL("../../etc").path == "/r/etc/state.json")
        #expect(store.accountURL("").path == "/r/_unknown/state.json")
    }

    @Test func requestLogCSV() {
        let csv = RequestLogCSV.make([RequestRecord(at: t0, trigger: .manual, status: 429, retryAfter: "Thu, 19 Nov 2026 22:16:00 GMT", outcome: "http")])
        let lines = csv.split(separator: "\n")
        #expect(lines[0] == "time,trigger,status,retry_after,outcome")
        #expect(lines[1] == "2026-11-19T21:46:00Z,manual,429,\"Thu, 19 Nov 2026 22:16:00 GMT\",http")
    }

    @Test func historyAppendLoadCompactExportClear() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = HistoryStore(root: root)
        let old = (0..<3).map { HistorySample(ts: t0.addingTimeInterval(-20 * 86_400 - 46 * 60 + Double($0) * 600), windowId: "weekly", usedPercent: Double($0 * 10), resetsAt: nil) }
        let recent = [HistorySample(ts: t0, windowId: "weekly", usedPercent: 41, resetsAt: t0.addingTimeInterval(3600))]
        try history.append(old, accountId: "acct-1")
        try history.append(recent, accountId: "acct-1")
        let url = history.fileURL("acct-1")
        try (try String(contentsOf: url, encoding: .utf8) + "not json\n").write(to: url, atomically: true, encoding: .utf8)
        #expect(history.load(accountId: "acct-1").count == 4)   // corrupt line skipped
        try history.compact(accountId: "acct-1", now: t0)
        #expect(history.load(accountId: "acct-1").map(\.usedPercent) == [20, 41])
        #expect(history.exportCSV(accountId: "acct-1").hasPrefix("time,window,used_percent,resets_at\n"))
        try history.clear(accountId: "acct-1")
        #expect(history.load(accountId: "acct-1").isEmpty)
    }

    /// Reproduces the measured case: a session file is appended, its directory's mtime does not
    /// move. The probe must report the FILE time. Directory mtimes are set old on purpose.
    @Test func activityProbeSeesAppendedFileWhenDirectoryMtimeIsStale() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let project = root.appendingPathComponent("-Users-me-repo")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let session = project.appendingPathComponent("abc.jsonl")
        try Data("{}\n".utf8).write(to: session)
        try fm.setAttributes([.modificationDate: t0.addingTimeInterval(-300 * 60)], ofItemAtPath: session.path)
        try fm.setAttributes([.modificationDate: t0.addingTimeInterval(-600 * 60)], ofItemAtPath: project.path)
        let clock = MutableClock()
        let probe = ActivityProbe(projects: root, now: { clock.now() })
        #expect(probe.latestActivity() == t0.addingTimeInterval(-300 * 60))

        let handle = try FileHandle(forWritingTo: session)   // append, as Claude Code does
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"more\":1}\n".utf8))
        try handle.close()
        try fm.setAttributes([.modificationDate: t0.addingTimeInterval(-60)], ofItemAtPath: session.path)
        try fm.setAttributes([.modificationDate: t0.addingTimeInterval(-600 * 60)], ofItemAtPath: project.path)

        clock.advance(minutes: 0.5)
        #expect(probe.latestActivity() == t0.addingTimeInterval(-300 * 60))   // < 1 min: no rescan
        clock.advance(minutes: 1)
        #expect(probe.latestActivity() == t0.addingTimeInterval(-60))          // file time, not dir time
    }

    @Test func activityProbeIgnoresDirectoryOnlyChangesAndDeeperFiles() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let deep = root.appendingPathComponent("p1/sub/deeper")
        try fm.createDirectory(at: deep, withIntermediateDirectories: true)
        let tooDeep = deep.appendingPathComponent("x.jsonl")
        try Data("{}".utf8).write(to: tooDeep)
        try fm.setAttributes([.modificationDate: t0], ofItemAtPath: tooDeep.path)   // level 4: ignored
        try fm.setAttributes([.modificationDate: t0], ofItemAtPath: root.appendingPathComponent("p1").path)
        #expect(ActivityProbe(projects: root).latestActivity() == nil)              // no level-2 FILE yet
        #expect(ActivityProbe(projects: root.appendingPathComponent("missing")).latestActivity() == nil)
        #expect(ActivityProbe(projects: root.appendingPathComponent("missing")).startWatching() == false)
    }

    /// Round 4 (B 3.7): `projects` does not exist at launch (fresh install); the stream starts on
    /// the first `latestActivity()` after the folder appears.
    @Test func activityProbeStartsWatchingWhenProjectsAppearsLater() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = root.appendingPathComponent("projects")
        let probe = ActivityProbe(projects: projects, now: { t0 })
        #expect(probe.startWatching() == false)
        #expect(!probe.isWatching)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        _ = probe.latestActivity()
        #expect(probe.isWatching)
        probe.stopWatching()
        _ = probe.latestActivity()
        #expect(!probe.isWatching)        // stopped on purpose: no retry
    }

    /// FSEvents is exercised for real once (cheap: one temp dir, latency 30 s is not waited for):
    /// the stream starts on an existing folder and stops cleanly; markActive feeds latestActivity.
    @Test func activityProbeWatchStartsStopsAndMarks() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let probe = ActivityProbe(projects: root, now: { t0 })
        #expect(probe.startWatching())
        #expect(probe.isWatching)
        probe.markActive(at: t0.addingTimeInterval(-5))
        #expect(probe.latestActivity() == t0.addingTimeInterval(-5))
        probe.stopWatching()
        #expect(!probe.isWatching)
    }
}

@Suite("StatusLineFeed install/uninstall (real files in a temp dir)")
struct StatusLineFeedTests {
    static let settings = """
    {
      "model": "opus",
      "statusLine": {
        "type": "command",
        "command": "printf 'PREV:%s' \\"$(cat | wc -c | tr -d ' ')\\""
      },
      "permissions": {"allow": ["Bash(ls:*)"]}
    }

    """

    static func feed(_ root: URL) -> StatusLineFeed {
        StatusLineFeed(settingsPath: root.appendingPathComponent("settings.json").path,
                       feedDir: root.appendingPathComponent("App Support/live-feed").path)
    }

    @Test func existingStatusLineRestoredByteForByte() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        try Self.settings.write(to: path, atomically: true, encoding: .utf8)
        let feed = Self.feed(root)
        try feed.install()
        #expect(feed.isInstalled)
        let installed = try String(contentsOf: path, encoding: .utf8)
        #expect(installed.contains("statusline-feed.sh"))
        #expect(installed.contains("\"permissions\": {\"allow\": [\"Bash(ls:*)\"]}"))
        #expect((try? JSONSerialization.jsonObject(with: Data(installed.utf8))) != nil)
        #expect(throws: StatusLineFeed.FeedError.alreadyInstalled) { try feed.install() }
        try feed.uninstall()
        #expect(try Data(contentsOf: path) == Data(Self.settings.utf8))
        #expect(!feed.isInstalled)
    }

    @Test func missingStatusLineAndMissingFile() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        let plain = "{\n  \"model\": \"opus\"\n}\n"
        try plain.write(to: path, atomically: true, encoding: .utf8)
        try Self.feed(root).install()
        try Self.feed(root).uninstall()
        #expect(try String(contentsOf: path, encoding: .utf8) == plain)
        try FileManager.default.removeItem(at: path)
        try Self.feed(root).install()
        #expect(FileManager.default.fileExists(atPath: path.path))
        try Self.feed(root).uninstall()
        #expect(!FileManager.default.fileExists(atPath: path.path))
    }

    /// Another tool re-indents settings.json and un-escapes `\/`: the status line is the same value,
    /// so turning the feed off must still restore the user's previous status line.
    @Test func reformattedSettingsStillUninstall() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        try Self.settings.write(to: path, atomically: true, encoding: .utf8)
        let original = try JSONSerialization.jsonObject(with: Data(Self.settings.utf8)) as? [String: Any]
        try Self.feed(root).install()
        let installed = try JSONSerialization.jsonObject(with: Data(contentsOf: path))
        let pretty = try JSONSerialization.data(withJSONObject: installed, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try pretty.write(to: path)
        try Self.feed(root).uninstall()
        let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any]
        #expect((restored?["statusLine"] as? NSDictionary) == (original?["statusLine"] as? NSDictionary))
        #expect(!Self.feed(root).isInstalled)
    }

    @Test func userChangeSinceInstallIsLeftAlone() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        try Self.settings.write(to: path, atomically: true, encoding: .utf8)
        try Self.feed(root).install()
        let edited = "{\"statusLine\": {\"type\": \"command\", \"command\": \"mine\"}}"
        try edited.write(to: path, atomically: true, encoding: .utf8)
        #expect(throws: StatusLineFeed.FeedError.changedSinceInstall) { try Self.feed(root).uninstall() }
        #expect(try String(contentsOf: path, encoding: .utf8) == edited)
    }

    @Test func wrapperSavesOnlyRateLimitsAndChainsThePreviousCommand() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.settings.write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let feed = Self.feed(root)
        try feed.install()
        let payload = #"{"cwd":"/secret/project","session_id":"s","rate_limits":{"five_hour":{"used_percentage":12.5,"resets_at":1795128360},"seven_day":{"used_percentage":40,"resets_at":1795453200}}}"#
        let result = try runScript(feed.scriptPath, stdin: payload)
        #expect(result.hasPrefix("PREV:"))   // the user's own status line still prints
        let saved = try String(contentsOfFile: feed.feedPath, encoding: .utf8)
        #expect(!saved.contains("/secret/project"))
        #expect(feed.latest()?.fiveHour?.usedPercent == 12.5)
        #expect(feed.latest()?.sevenDay?.usedPercent == 40)
    }

    /// A's real-process case: a chained `tr a-z A-Z`, a payload without rate_limits keeps the
    /// previous feed, and the command runs under /bin/sh.
    @Test func wrapperChainsUnderTheCapturedShellAndKeepsTheOldFeed() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = #"{"statusLine": {"type": "command", "command": "tr a-z A-Z; [ -z \"$ZSH_VERSION\" ] && printf ' sh'"}}"#
        try settings.write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let feed = StatusLineFeed(settingsPath: root.appendingPathComponent("settings.json").path,
                                  feedDir: root.appendingPathComponent("feed").path)
        try feed.install()
        let first = #"{"cwd":"/secret","rate_limits":{"five_hour":{"used_percentage":7,"resets_at":1795128360}}}"#
        #expect(try runScript(feed.scriptPath, stdin: first).hasPrefix(#"{"CWD":"/SECRET""#))
        #expect(try runScript(feed.scriptPath, stdin: first).hasSuffix(" sh"))
        _ = try runScript(feed.scriptPath, stdin: #"{"cwd":"/secret","model":"x"}"#)   // no rate_limits
        #expect(feed.latest()?.fiveHour?.usedPercent == 7)
        #expect(try !String(contentsOfFile: feed.feedPath, encoding: .utf8).contains("secret"))
        try feed.uninstall()
        #expect(try String(contentsOf: root.appendingPathComponent("settings.json"), encoding: .utf8) == settings)
    }

    @Test func malformedSettingsAreNeverWritten() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        let bad = #"{"statusLine": 1, "statusLine": 2}"#
        try bad.write(to: path, atomically: true, encoding: .utf8)
        #expect(throws: StatusLineFeed.FeedError.malformedSettings) { try Self.feed(root).install() }
        #expect(try String(contentsOf: path, encoding: .utf8) == bad)
        #expect(!Self.feed(root).isInstalled)
    }

    func runScript(_ path: String, stdin: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [path]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}
