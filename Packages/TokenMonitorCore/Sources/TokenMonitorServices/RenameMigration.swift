import Foundation

/// One-time move from the old name (Claude Token Monitor) to Claude Island. Runs at launch, before any
/// store reads its files. Every step is skipped when there is nothing to do, so it is safe to run every time.
public enum RenameMigration {
    public static let legacyFolderName = "ClaudeTokenMonitor"
    public static let legacyBundleId = "ai.hakusoft.claudetokenmonitor"

    public enum Result: Equatable, Sendable {
        case nothingToDo
        case moved(feedReinstalled: Bool)
        /// The old folder stays where it is, so the user's status line keeps working from the old path.
        case keptOld(reason: String)
    }

    /// Moves `old` to `new` when only `old` exists. If the live feed is installed from `old`, it is first
    /// uninstalled (restoring the user's own status line), then reinstalled from `new`, so Claude Code's
    /// settings.json never points at a missing wrapper.
    public static func moveAppSupport(from old: URL, to new: URL, settingsPath: String) -> Result {
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return .nothingToDo }
        let oldFeed = StatusLineFeed(settingsPath: settingsPath, feedDir: old.appendingPathComponent("live-feed").path)
        let feedWasOn = oldFeed.isInstalled
        if feedWasOn {
            do { try oldFeed.uninstall() } catch { return .keptOld(reason: "couldn't restore the status line: \(error)") }
        }
        do {
            try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: old, to: new)
        } catch {
            if feedWasOn { try? oldFeed.install() }   // put the feed back where it was; the move did not happen
            return .keptOld(reason: "couldn't move the folder: \(error)")
        }
        guard feedWasOn else { return .moved(feedReinstalled: false) }
        let newFeed = StatusLineFeed(settingsPath: settingsPath, feedDir: new.appendingPathComponent("live-feed").path)
        do { try newFeed.install() } catch { return .moved(feedReinstalled: false) }
        return .moved(feedReinstalled: true)
    }

    /// Copies the old preferences domain into the new one when the new one is still empty. Returns true
    /// when it copied. The old domain is left in place (harmless, and a rollback to the old build still works).
    @discardableResult
    public static func copyPreferences(from old: String, to new: String, defaults: UserDefaults = .standard) -> Bool {
        guard (defaults.persistentDomain(forName: new) ?? [:]).isEmpty,
              let legacy = defaults.persistentDomain(forName: old), !legacy.isEmpty else { return false }
        defaults.setPersistentDomain(legacy, forName: new)
        return true
    }
}
