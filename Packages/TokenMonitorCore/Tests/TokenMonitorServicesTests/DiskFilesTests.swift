import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Group 3 (files on disk): history reads, file modes, live-feed install/uninstall edge cases.
/// Every test works on real files in its own temp dir.
@Suite("History and live-feed files on disk")
struct DiskFilesTests {
    func sample(_ ts: Date, _ percent: Double, window: String = "weekly") -> HistorySample {
        HistorySample(ts: ts, windowId: window, usedPercent: percent, resetsAt: nil)
    }

    func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    // MARK: History (D-73, D-56, D-36)

    // D-73: one invalid UTF-8 byte must cost one line, and compaction must never wipe the file.
    @Test func invalidUTF8ByteDropsOnlyItsLineAndCompactKeepsTheRest() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = HistoryStore(root: root)
        try history.append([sample(t0, 41), sample(t0.addingTimeInterval(60), 42)], accountId: "a")
        let url = history.fileURL("a")
        var data = try Data(contentsOf: url)
        data.append(contentsOf: [0xFF, 0xFE, 0x0A])
        try data.write(to: url)
        #expect(history.load(accountId: "a").map(\.usedPercent) == [41, 42])
        try history.compact(accountId: "a", now: t0)
        #expect(history.load(accountId: "a").map(\.usedPercent) == [41, 42])
    }

    // D-73: a file that cannot be read is a failure, not "no history", and compact leaves it alone.
    @Test func unreadableHistoryIsAFailureAndCompactDoesNotTouchIt() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = HistoryStore(root: root)
        try history.append([sample(t0, 41)], accountId: "a")
        let url = history.fileURL("a")
        let before = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        if case .success = history.loadResult(accountId: "a") { Issue.record("expected a read failure") }
        #expect(throws: (any Error).self) { try history.compact(accountId: "a", now: t0) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(try Data(contentsOf: url) == before)
        if case .failure = history.loadResult(accountId: "missing") { Issue.record("a missing file is empty, not a failure") }
    }

    // D-56: compaction runs at most once a day, on append, not only at launch.
    @Test func compactionRunsOnAppendAtMostOncePerDay() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = HistoryStore(root: root)
        let old = (0..<3).map { sample(t0.addingTimeInterval(-20 * 86_400 + Double($0) * 60), Double($0)) }
        try history.append(old, accountId: "a", now: t0)                            // first append starts the daily clock
        #expect(history.load(accountId: "a").count == 3)
        try history.append(old, accountId: "a", now: t0.addingTimeInterval(3600))   // same day: no compaction
        #expect(history.load(accountId: "a").count == 6)
        try history.append(old, accountId: "a", now: t0.addingTimeInterval(25 * 3600))   // a day on: old minutes collapse to one hour
        #expect(history.load(accountId: "a").count == 1)
    }

    // D-56: the decode can run off the main actor.
    @Test func loadCanRunOffTheCallersThread() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = HistoryStore(root: root)
        try history.append([sample(t0, 41)], accountId: "a", now: t0)
        let loaded = await history.loadAsync(accountId: "a")
        #expect((try? loaded.get())?.map(\.usedPercent) == [41])
    }

    // D-36
    @Test func historyAndFeedFilesAreOwnerOnly() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = HistoryStore(root: root)
        try history.append([sample(t0, 1)], accountId: "a", now: t0)
        #expect(try mode(history.fileURL("a")) == 0o600)
        try history.compact(accountId: "a", now: t0)
        #expect(try mode(history.fileURL("a")) == 0o600)

        let settings = root.appendingPathComponent("settings.json")
        try #"{"statusLine": {"type": "command", "command": "echo hi"}}"#.write(to: settings, atomically: true, encoding: .utf8)
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        #expect(try mode(URL(fileURLWithPath: feed.backupPath)) == 0o600)
        #expect(try mode(URL(fileURLWithPath: feed.previousCommandPath)) == 0o600)
        #expect(try mode(URL(fileURLWithPath: feed.feedDir)) == 0o700)
    }

    // MARK: Live feed (D-07, D-14, D-55, D-01, D-12)

    func reserialize(_ path: URL) throws {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: path))
        let pretty = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try pretty.write(to: path)
    }

    // D-07: Claude Code re-serialises the file, the inserted fragment is gone, the feed must still turn off.
    @Test(arguments: [
        #"{"model": "opus"}"#,                                             // statusLine ends up last
        #"{"model": "opus", "zzz": {"a": [1, 2]}}"#,                       // statusLine ends up in the middle
        #"{"aaa": 1}"#,                                                    // statusLine ends up last again
    ])
    func feedTurnsOffAfterTheFileIsReserialised(original: String) throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        try original.write(to: path, atomically: true, encoding: .utf8)
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        try reserialize(path)
        try feed.uninstall()
        let restored = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? NSDictionary)
        let expected = try #require(JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary)
        #expect(restored == expected)
        #expect(!feed.isInstalled)
    }

    @Test func feedOnlyMemberReserialisedRemovesTheCreatedFile() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()           // no settings file before
        try reserialize(path)
        try feed.uninstall()
        #expect(!FileManager.default.fileExists(atPath: path.path))
    }

    // D-14: Claude Code runs statusLine commands with /bin/sh, so a fish user's POSIX snippet must still work.
    @Test func chainedCommandRunsUnderBinShWhateverTheLoginShellIs() throws {
        let script = StatusLineFeed.wrapperScript(feedDir: "/x")
        #expect(!script.contains("fish"))
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let snippet = #"input=$(cat); echo "got:$(echo "$input" | tr a-z A-Z)""#
        let settings = try JSONSerialization.data(withJSONObject: ["statusLine": ["type": "command", "command": snippet]])
        try settings.write(to: root.appendingPathComponent("settings.json"))
        let fish = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/fish") ? "/opt/homebrew/bin/fish" : "/usr/bin/false"
        setenv("SHELL", fish, 1)
        defer { setenv("SHELL", "/bin/zsh", 1) }
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        let out = try StatusLineFeedTests().runScript(feed.scriptPath, stdin: #"{"x":"abc"}"#)
        #expect(out.contains(#"got:{"X":"ABC"}"#))
    }

    // D-55: a symlinked settings.json stays a symlink, and the target receives the edit.
    @Test func symlinkedSettingsKeepTheirLinkThroughInstallAndUninstall() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let target = root.appendingPathComponent("dotfiles-settings.json")
        let link = root.appendingPathComponent("settings.json")
        let original = "{\n  \"model\": \"opus\"\n}\n"
        try original.write(to: target, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        #expect((try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil)
        #expect(try String(contentsOf: target, encoding: .utf8).contains("statusline-feed.sh"))
        try feed.uninstall()
        #expect((try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == original)
    }

    // D-01: Reset restores the user's own status line; nothing to do when the feed is off.
    @Test func uninstallIfInstalledRestoresThePreviousStatusLineAndIsANoOpWhenOff() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        let feed = StatusLineFeedTests.feed(root)
        try path.deletingLastPathComponent().createDirectoryIfNeeded()
        try StatusLineFeedTests.settings.write(to: path, atomically: true, encoding: .utf8)
        try feed.uninstallIfInstalled()                   // off: no-op, no throw
        #expect(try String(contentsOf: path, encoding: .utf8) == StatusLineFeedTests.settings)
        try feed.install()
        try feed.uninstallIfInstalled()
        #expect(try Data(contentsOf: path) == Data(StatusLineFeedTests.settings.utf8))
        #expect(!feed.isInstalled)
    }

    @Test func uninstallIfInstalledCleansUpWhenTheUserChangedTheirStatusLine() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        try StatusLineFeedTests.settings.write(to: path, atomically: true, encoding: .utf8)
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        let edited = #"{"statusLine": {"type": "command", "command": "mine"}}"#
        try edited.write(to: path, atomically: true, encoding: .utf8)
        try feed.uninstallIfInstalled()                   // the wrapper is not running any more: just drop our files
        #expect(try String(contentsOf: path, encoding: .utf8) == edited)
        #expect(!feed.isInstalled)
    }

    // D-01: after App Support was wiped but settings.json still names the wrapper, install must not chain to itself.
    @Test func installNeverRecordsItsOwnWrapperAsThePreviousCommand() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        let feed = StatusLineFeedTests.feed(root)
        try StatusLineFeedTests.settings.write(to: path, atomically: true, encoding: .utf8)
        try feed.install()
        try FileManager.default.removeItem(atPath: feed.feedDir)       // what Reset used to do
        try feed.install()
        let previous = try String(contentsOfFile: feed.previousCommandPath, encoding: .utf8)
        #expect(previous.isEmpty)
        let out = try StatusLineFeedTests().runScript(feed.scriptPath, stdin: #"{"rate_limits":{"five_hour":{"used_percentage":1}}}"#)
        #expect(out.isEmpty)                                            // no recursion, no output
        try feed.uninstall()
        let restored = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        #expect(restored["statusLine"] == nil)
        #expect(restored["model"] as? String == "opus")
    }

    // D-12: the wrapper stamps the account that was signed in when Claude Code wrote the feed.
    @Test func wrapperStampsTheAccountAndParseReadsIt() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = root.appendingPathComponent("cfg")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try #"{"oauthAccount": {"accountUuid": "acct-B", "emailAddress": "b@example.com"}}"#
            .write(to: config.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        try #"{"model":"opus"}"#.write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        setenv("CLAUDE_CONFIG_DIR", config.path, 1)
        defer { unsetenv("CLAUDE_CONFIG_DIR") }
        _ = try StatusLineFeedTests().runScript(feed.scriptPath, stdin: #"{"rate_limits":{"five_hour":{"used_percentage":12.5}}}"#)
        #expect(feed.latest()?.accountId == "acct-B")
        #expect(feed.latest()?.fiveHour?.usedPercent == 12.5)
    }
}

private extension URL {
    func createDirectoryIfNeeded() throws {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true)
    }
}
