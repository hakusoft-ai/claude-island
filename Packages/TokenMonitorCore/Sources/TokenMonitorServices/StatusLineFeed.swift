import Foundation
import TokenMonitorCore

/// Opt-in live feed (Step 9b). Installs a wrapper as Claude Code's `statusLine` that saves
/// `rate_limits` for this app and CHAINS the previous status-line command. Uninstall puts the
/// previous value back; when nothing else changed, the file is restored byte for byte.
public struct StatusLineFeed: Sendable {
    public enum FeedError: Error, Equatable, Sendable {
        case malformedSettings
        case alreadyInstalled
        case notInstalled
        case changedSinceInstall
        /// The user's `statusLine` is not a `type: command` object, so the wrapper has nothing to chain to (D-30).
        case unsupportedStatusLine
    }

    public struct Backup: Codable, Equatable, Sendable {
        public let previousValue: String?
        public let insertedFragment: String?
        public let wrapperValue: String
        public let fileExisted: Bool
    }

    public let settingsPath: String   // ~/.claude/settings.json (or $CLAUDE_CONFIG_DIR/settings.json)
    public let feedDir: String        // ~/Library/Application Support/ClaudeIsland/live-feed

    public init(settingsPath: String, feedDir: String) {
        self.settingsPath = settingsPath
        self.feedDir = feedDir
    }

    /// Where reads and writes go: the target of a symlinked settings.json (a dotfiles repo), so the link survives.
    var resolvedSettingsPath: String {
        URL(fileURLWithPath: settingsPath).resolvingSymlinksInPath().path
    }

    var scriptPath: String { (feedDir as NSString).appendingPathComponent("statusline-feed.sh") }
    var backupPath: String { (feedDir as NSString).appendingPathComponent("backup.json") }
    var previousCommandPath: String { (feedDir as NSString).appendingPathComponent("previous-command") }
    var feedPath: String { (feedDir as NSString).appendingPathComponent("feed.json") }

    public var isInstalled: Bool { FileManager.default.fileExists(atPath: backupPath) }

    public func install() throws {
        guard !isInstalled else { throw FeedError.alreadyInstalled }
        let fm = FileManager.default
        let target = resolvedSettingsPath
        let existed = fm.fileExists(atPath: target)
        let original = existed ? (try String(contentsOfFile: target, encoding: .utf8)) : "{}"
        let wrapper = Self.wrapperValue(scriptPath: scriptPath)
        // settings.json may still name our wrapper (App Support was wiped, e.g. by an old Reset). Never record
        // it as the "previous" command, or the wrapper would run itself: drop it and start from the rest.
        let ownWrapper = JSONSpanEditor.valueText(ofKey: "statusLine", in: original).map { isOwnWrapper($0, wrapper: wrapper) } ?? false
        let base = ownWrapper ? (JSONSpanEditor.removingMember(ofKey: "statusLine", in: original) ?? original) : original
        let previous = JSONSpanEditor.valueText(ofKey: "statusLine", in: base)
        if let previous, Self.previousCommand(fromValue: previous) == nil, previous.trimmingCharacters(in: .whitespacesAndNewlines) != "null" {
            throw FeedError.unsupportedStatusLine   // nothing is written: the original stays byte for byte
        }
        guard let edited = JSONSpanEditor.settingValue(ofKey: "statusLine", to: wrapper, in: base) else {
            throw FeedError.malformedSettings
        }
        try fm.createDirectory(atPath: feedDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Self.wrapperScript(feedDir: feedDir).write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptPath)
        try Self.writePrivate(Data((previous.flatMap(Self.previousCommand) ?? "").utf8), to: previousCommandPath)
        let backup = Backup(previousValue: previous, insertedFragment: edited.inserted, wrapperValue: wrapper, fileExisted: existed)
        try Self.writePrivate(JSONEncoder().encode(backup), to: backupPath)
        try edited.text.write(toFile: target, atomically: true, encoding: .utf8)
    }

    /// Rewrites the wrapper script when the feed is on and the script on disk is an older version, so
    /// existing installs pick up fixes (account stamp D-12, /bin/sh D-14) without a toggle. Returns true when it wrote.
    @discardableResult
    public func refreshWrapperIfInstalled() throws -> Bool {
        guard isInstalled else { return false }
        // D-36: an older build wrote these 0644; keep them owner-only from now on.
        for path in [backupPath, previousCommandPath] where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
        let current = Self.wrapperScript(feedDir: feedDir)
        if let onDisk = try? String(contentsOfFile: scriptPath, encoding: .utf8), onDisk == current { return false }
        try current.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptPath)
        return true
    }

    /// True when a `statusLine` value runs this feed's own wrapper script.
    func isOwnWrapper(_ value: String, wrapper: String) -> Bool {
        Self.sameJSON(value, wrapper) || (Self.previousCommand(fromValue: value)?.contains(scriptPath) ?? false)
    }

    /// Restores the user's status line when the feed is on; does nothing when it is off. For "Reset app data",
    /// which must run before App Support is deleted, or settings.json keeps pointing at a script that is gone.
    /// When the user has since changed their status line the wrapper is no longer running, so only our files go.
    public func uninstallIfInstalled() throws {
        guard isInstalled else { return }
        do {
            try uninstall()
        } catch FeedError.changedSinceInstall {
            try FileManager.default.removeItem(atPath: feedDir)
        }
    }

    public func uninstall() throws {
        guard let data = FileManager.default.contents(atPath: backupPath),
              let backup = try? JSONDecoder().decode(Backup.self, from: data) else { throw FeedError.notInstalled }
        let target = resolvedSettingsPath
        let current = (try? String(contentsOfFile: target, encoding: .utf8)) ?? "{}"
        // Compare by meaning, not spelling: Claude Code's /config or any JSON tool may reformat the
        // file (indentation, `\/` escapes) without the user changing the status line.
        guard Self.sameJSON(JSONSpanEditor.valueText(ofKey: "statusLine", in: current), backup.wrapperValue) else {
            throw FeedError.changedSinceInstall   // the user changed it: leave their file alone
        }
        let restored = try restoredText(current, backup: backup)
        if !backup.fileExisted, JSONSpanEditor.members(of: restored)?.isEmpty == true {
            try FileManager.default.removeItem(atPath: target)
        } else {
            try restored.write(toFile: target, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(atPath: feedDir)
    }

    /// True when both texts hold the same JSON value, whatever their whitespace or escaping.
    static func sameJSON(_ lhs: String?, _ rhs: String) -> Bool {
        guard let lhs else { return false }
        if lhs == rhs { return true }
        func parse(_ text: String) -> NSObject? {
            try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) as? NSObject
        }
        guard let left = parse(lhs), let right = parse(rhs) else { return false }
        return left.isEqual(right)
    }

    func restoredText(_ current: String, backup: Backup) throws -> String {
        if let fragment = backup.insertedFragment {
            if current.components(separatedBy: fragment).count == 2 {
                return current.replacingOccurrences(of: fragment, with: "")   // byte-exact restore
            }
            // The file was re-serialised (the caller already checked statusLine is still our wrapper):
            // remove just that member.
            guard let removed = JSONSpanEditor.removingMember(ofKey: "statusLine", in: current) else {
                throw FeedError.malformedSettings
            }
            return removed
        }
        guard let previous = backup.previousValue,
              let edited = JSONSpanEditor.settingValue(ofKey: "statusLine", to: previous, in: current) else {
            throw FeedError.malformedSettings
        }
        return edited.text
    }

    /// Latest live limits, or nil when the feed has never written.
    public func latest() -> LiveLimits? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: feedPath),
              let modified = attributes[.modificationDate] as? Date,
              let data = FileManager.default.contents(atPath: feedPath) else { return nil }
        return LiveLimits.parse(data, receivedAt: modified)
    }

    // MARK: text builders

    static func wrapperValue(scriptPath: String) -> String {
        let command = shellQuote(scriptPath)
        let encoded = (try? JSONSerialization.data(withJSONObject: command, options: .fragmentsAllowed))
            .map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return "{\"type\": \"command\", \"command\": \(encoded)}"
    }

    /// Only `type: command` status lines can be chained.
    static func previousCommand(fromValue value: String) -> String? {
        guard let parsed = JSONValue.parse(Data(value.utf8)), parsed["type"]?.string == "command" else { return nil }
        return parsed["command"]?.string
    }

    /// Written and then narrowed to 0600 (state files under App Support are owner-only).
    static func writePrivate(_ data: Data, to path: String) throws {
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Saves only `rate_limits` (via /usr/bin/plutil, no jq) and runs the previous command with the
    /// same stdin, so the user's own status line keeps working.
    /// Also stamps the signed-in account (`oauthAccount.accountUuid` of the same `.claude.json` the app reads)
    /// into the saved object, so the app can tell whose numbers they are. The previous command always runs under
    /// /bin/sh, the shell Claude Code uses for status-line commands, whatever the user's login shell is.
    static func wrapperScript(feedDir: String) -> String {
        """
        #!/bin/sh
        # Installed by Claude Island (opt-in live feed). Remove it in Settings > Refresh.
        umask 077
        dir=\(shellQuote(feedDir))
        input=$(cat)
        if printf '%s' "$input" | /usr/bin/plutil -extract rate_limits json -o "$dir/feed.json.tmp" - 2>/dev/null; then
          acct=$(/usr/bin/plutil -extract oauthAccount.accountUuid raw -o - "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json" 2>/dev/null)
          [ -n "$acct" ] && /usr/bin/plutil -insert account_uuid -string "$acct" "$dir/feed.json.tmp" 2>/dev/null
          mv -f "$dir/feed.json.tmp" "$dir/feed.json"
        fi
        if [ -s "$dir/previous-command" ]; then
          printf '%s' "$input" | /bin/sh -c "$(cat "$dir/previous-command")"
        fi

        """
    }
}
