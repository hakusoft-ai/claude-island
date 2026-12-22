import Foundation
import Testing
@testable import TokenMonitorServices

/// Claude Token Monitor → Claude Island: App Support, the live-feed wrapper path and preferences move once.
@Suite("Rename migration")
struct RenameMigrationTests {
    func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("ctm-mig-\(UUID().uuidString)") }

    @Test func movesAppSupportAndRepointsTheLiveFeed() throws {
        let base = temp(); defer { try? FileManager.default.removeItem(at: base) }
        let fm = FileManager.default
        let settings = base.appendingPathComponent("claude/settings.json")
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = "{\n  \"model\": \"opus\",\n  \"statusLine\": {\"type\": \"command\", \"command\": \"~/my-status.sh\"}\n}\n"
        try original.write(to: settings, atomically: true, encoding: .utf8)
        let old = base.appendingPathComponent("ClaudeTokenMonitor"), new = base.appendingPathComponent("ClaudeIsland")
        try fm.createDirectory(at: old.appendingPathComponent("acct"), withIntermediateDirectories: true)
        try "x".write(to: old.appendingPathComponent("acct/history.jsonl"), atomically: true, encoding: .utf8)
        let oldFeed = StatusLineFeed(settingsPath: settings.path, feedDir: old.appendingPathComponent("live-feed").path)
        try oldFeed.install()

        let result = RenameMigration.moveAppSupport(from: old, to: new, settingsPath: settings.path)

        #expect(result == .moved(feedReinstalled: true))
        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: new.appendingPathComponent("acct/history.jsonl").path))
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any]
        let command = (json?["statusLine"] as? [String: Any])?["command"] as? String ?? ""
        #expect(command.contains("ClaudeIsland/live-feed/statusline-feed.sh"))
        #expect(!command.contains("ClaudeTokenMonitor"))
        let newFeed = StatusLineFeed(settingsPath: settings.path, feedDir: new.appendingPathComponent("live-feed").path)
        #expect(newFeed.isInstalled)
        try newFeed.uninstall()                                   // the user's own line is still the one restored
        #expect(try String(contentsOf: settings, encoding: .utf8) == original)
    }

    @Test func movesWithoutTouchingSettingsWhenTheFeedIsOff() throws {
        let base = temp(); defer { try? FileManager.default.removeItem(at: base) }
        let old = base.appendingPathComponent("ClaudeTokenMonitor"), new = base.appendingPathComponent("ClaudeIsland")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let result = RenameMigration.moveAppSupport(from: old, to: new, settingsPath: base.appendingPathComponent("none.json").path)
        #expect(result == .moved(feedReinstalled: false))
        #expect(FileManager.default.fileExists(atPath: new.path))
    }

    @Test func doesNothingWhenTheNewFolderExistsOrTheOldOneDoesNot() throws {
        let base = temp(); defer { try? FileManager.default.removeItem(at: base) }
        let old = base.appendingPathComponent("ClaudeTokenMonitor"), new = base.appendingPathComponent("ClaudeIsland")
        #expect(RenameMigration.moveAppSupport(from: old, to: new, settingsPath: "/nonexistent") == .nothingToDo)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        #expect(RenameMigration.moveAppSupport(from: old, to: new, settingsPath: "/nonexistent") == .nothingToDo)
        #expect(FileManager.default.fileExists(atPath: old.path))
    }

    @Test func keepsTheOldFolderWhenTheStatusLineCannotBeRestored() throws {
        let base = temp(); defer { try? FileManager.default.removeItem(at: base) }
        let settings = base.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try "{\"statusLine\": {\"type\": \"command\", \"command\": \"echo hi\"}}".write(to: settings, atomically: true, encoding: .utf8)
        let old = base.appendingPathComponent("ClaudeTokenMonitor"), new = base.appendingPathComponent("ClaudeIsland")
        let feed = StatusLineFeed(settingsPath: settings.path, feedDir: old.appendingPathComponent("live-feed").path)
        try feed.install()
        try "{ not json".write(to: settings, atomically: true, encoding: .utf8)   // uninstall cannot parse it
        let result = RenameMigration.moveAppSupport(from: old, to: new, settingsPath: settings.path)
        if case .keptOld = result {} else { Issue.record("expected keptOld, got \(result)") }
        #expect(FileManager.default.fileExists(atPath: old.path))
        #expect(!FileManager.default.fileExists(atPath: new.path))
    }

    @Test func copiesPreferencesOnceAndNeverOverwrites() {
        let old = "ctm-mig-old-\(UUID().uuidString)", new = "ctm-mig-new-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defer { defaults.removePersistentDomain(forName: old); defaults.removePersistentDomain(forName: new) }
        defaults.setPersistentDomain(["popoverStyle": "bars", "liveFeed": true], forName: old)
        #expect(RenameMigration.copyPreferences(from: old, to: new, defaults: defaults) == true)
        #expect(defaults.persistentDomain(forName: new)?["popoverStyle"] as? String == "bars")
        defaults.setPersistentDomain(["popoverStyle": "rings"], forName: new)
        #expect(RenameMigration.copyPreferences(from: old, to: new, defaults: defaults) == false)
        #expect(defaults.persistentDomain(forName: new)?["popoverStyle"] as? String == "rings")
    }
}
