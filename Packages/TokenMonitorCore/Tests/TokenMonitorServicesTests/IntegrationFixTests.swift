import Foundation
import Testing
@testable import TokenMonitorServices
import TokenMonitorCore

/// QA 2026-11-19 CP7 integration: existing installs pick up the new wrapper script (D-12, D-14).
@Suite("CP7 integration")
struct IntegrationFixTests {
    @Test func installedWrapperIsRewrittenToTheCurrentScript() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ctm-int-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent("settings.json")
        try StatusLineFeedTests.settings.write(to: path, atomically: true, encoding: .utf8)
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        try "#!/bin/sh\n# old wrapper\n".write(toFile: feed.scriptPath, atomically: true, encoding: .utf8)
        #expect(try feed.refreshWrapperIfInstalled() == true)
        let script = try String(contentsOfFile: feed.scriptPath, encoding: .utf8)
        #expect(script == StatusLineFeed.wrapperScript(feedDir: feed.feedDir))
        let mode = try FileManager.default.attributesOfItem(atPath: feed.scriptPath)[.posixPermissions] as? Int
        #expect(mode == 0o700)
        #expect(try feed.refreshWrapperIfInstalled() == false)   // already current: no write
    }

    // D-36: files an older build wrote 0644 are tightened on the next launch.
    @Test func refreshTightensOldWorldReadableFeedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ctm-int-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try StatusLineFeedTests.settings.write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let feed = StatusLineFeedTests.feed(root)
        try feed.install()
        for path in [feed.backupPath, feed.previousCommandPath] {
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        }
        try feed.refreshWrapperIfInstalled()
        for path in [feed.backupPath, feed.previousCommandPath] {
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
        }
    }

    @Test func refreshDoesNothingWhenTheFeedIsOff() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ctm-int-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let feed = StatusLineFeedTests.feed(root)
        #expect(try feed.refreshWrapperIfInstalled() == false)
        #expect(!FileManager.default.fileExists(atPath: feed.scriptPath))
    }
}

/// D-19: the Debug log records every refresh (trigger and outcome), not just launch and rare events.
@MainActor
@Suite("Refresh hook")
struct RefreshHookTests {
    @Test func everyRefreshReportsItsTriggerAndOutcome() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")])
        let store = rig.store()
        var seen: [(RefreshTrigger, String)] = []
        store.onRefreshed = { trigger, outcome in seen.append((trigger, outcome.logSummary)) }
        await store.refresh(.manual)
        await store.refresh(.scheduled)           // inside the floor: skipped, still reported
        #expect(seen.count == 2)
        #expect(seen.first?.1 == "success")
        #expect(seen.last?.1.hasPrefix("skipped") == true)
    }
}

/// A login shell stuck behind a macOS privacy prompt ignores SIGTERM; the app must not hang at boot.
@Suite("Process timeout")
struct ProcessTimeoutTests {
    @Test func aChildThatIgnoresSIGTERMStillTimesOut() async throws {
        let runner = SystemProcessRunner(killGrace: 0.2)
        let started = Date()
        let result = try await runner.run("/bin/sh", ["-c", "trap '' TERM; while :; do sleep 0.05; done"],
                                          environment: nil, stdin: nil, timeout: 0.2)
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(started) < 1.5)
    }
}
