import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Group B3: copy and decisions behind the Settings panes (CP7 batch B). Copy is the approved text in
/// mockups/fixes-batch-b.html, verbatim.
@Suite("Settings copy and decisions")
struct SettingsCopyTests {
    func settings(session: Cadence = .every(minutes: 15), weekly: Cadence = .every(minutes: 60),
                  nearLimit: Bool = true, stretch: Bool = true) -> RefreshSettings {
        RefreshSettings(session: session, weekly: weekly, nearLimitEnabled: nearLimit, stretchOnBattery: stretch)
    }

    // MARK: cadence caption (D-39)

    @Test func cadenceFollowsTheShortestApplicableCadence() {
        let s = settings(session: .every(minutes: 30), weekly: .every(minutes: 60))
        #expect(SettingsCopy.cadenceInEffect(s, hasSessionWindow: true, onBattery: false) == "every 30 min")
        #expect(SettingsCopy.cadenceInEffect(s, hasSessionWindow: false, onBattery: false) == "every 60 min")
    }

    @Test func cadenceDoublesOnBatteryOnlyWhenStretchIsOn() {
        let s = settings(session: .every(minutes: 15))
        #expect(SettingsCopy.cadenceInEffect(s, hasSessionWindow: true, onBattery: true) == "every 30 min (doubled on battery)")
        let off = settings(session: .every(minutes: 15), stretch: false)
        #expect(SettingsCopy.cadenceInEffect(off, hasSessionWindow: true, onBattery: true) == "every 15 min")
    }

    @Test func manualCadenceSaysSo() {
        let s = settings(session: .manual, weekly: .manual)
        #expect(SettingsCopy.cadenceInEffect(s, hasSessionWindow: true, onBattery: false) == "only when you refresh")
        let weeklyOnly = settings(session: .every(minutes: 15), weekly: .manual)
        #expect(SettingsCopy.cadenceInEffect(weeklyOnly, hasSessionWindow: false, onBattery: false) == "only when you refresh")
    }

    @Test func longCadencesReadInHours() {
        let s = settings(session: .manual, weekly: .every(minutes: 180))
        #expect(SettingsCopy.cadenceInEffect(s, hasSessionWindow: false, onBattery: false) == "every 3 h")
    }

    @Test func liveNumbersCaptionUsesTheCadence() {
        let text = SettingsCopy.liveNumbersCaption(cadence: "every 60 min")
        #expect(text == "Session and weekly update as you work. Anthropic is still checked every 60 min, on your Refresh schedule.")
    }

    // MARK: request estimate (D-47)

    @Test func estimateShowsTheCeilingNearALimit() {
        let s = settings(session: .manual, weekly: .every(minutes: 60))
        #expect(SettingsCopy.requestEstimate(s, hasSessionWindow: true) == "24 / day at this cadence · up to 96 near a limit")
    }

    @Test func estimateOmitsTheCeilingWhenNearLimitIsOffOrAlreadyAtTheFloor() {
        let off = settings(session: .manual, weekly: .every(minutes: 60), nearLimit: false)
        #expect(SettingsCopy.requestEstimate(off, hasSessionWindow: true) == "24 / day at this cadence")
        let floor = settings(session: .every(minutes: 15))
        #expect(SettingsCopy.requestEstimate(floor, hasSessionWindow: true) == "96 / day at this cadence")
    }

    @Test func estimateIgnoresTheSessionCadenceWithoutASessionWindow() {
        let s = settings(session: .every(minutes: 15), weekly: .every(minutes: 1440), nearLimit: false)
        #expect(SettingsCopy.requestEstimate(s, hasSessionWindow: false) == "1 / day at this cadence")
    }

    @Test func manualOnlyHasNoEstimate() {
        let s = settings(session: .manual, weekly: .manual)
        #expect(SettingsCopy.requestEstimate(s, hasSessionWindow: true) == "Manual only")
    }

    // MARK: near-limit threshold (D-43)

    @Test func storedThresholdSnapsToTheNearestOfferedChoice() {
        #expect(SettingsCopy.nearLimitChoice(for: 75) == 80)   // ties go to the higher choice
        #expect(SettingsCopy.nearLimitChoice(for: 50) == 70)
        #expect(SettingsCopy.nearLimitChoice(for: 95) == 90)
        #expect(SettingsCopy.nearLimitChoice(for: 80) == 80)
        #expect(SettingsCopy.nearLimitChoice(for: 71) == 70)
    }

    @Test func nearLimitCaptionIsTheApprovedText() {
        #expect(SettingsCopy.nearLimitCaption == "Checks every 15 min once a window passes this, and colours it amber. Choose 70, 80 or 90 %.")
    }

    // MARK: live-feed errors (D-66, D-20, D-30)

    @Test func eachFeedErrorHasAPlainSentence() {
        #expect(SettingsCopy.liveFeedFailure(StatusLineFeed.FeedError.malformedSettings, turningOn: true)
            == "Claude Code's settings.json isn't valid JSON, so it wasn't changed. Fix the file and try again.")
        #expect(SettingsCopy.liveFeedFailure(StatusLineFeed.FeedError.unsupportedStatusLine, turningOn: true)
            == "Your status line isn't a command, so it can't be kept alongside live numbers. Nothing was changed.")
        #expect(SettingsCopy.liveFeedFailure(StatusLineFeed.FeedError.changedSinceInstall, turningOn: false)
            == "Someone changed your status line since it was set up, so it was left alone.")
    }

    @Test func alreadyInstalledAndNotInstalledAreSuccess() {
        #expect(SettingsCopy.liveFeedFailure(StatusLineFeed.FeedError.alreadyInstalled, turningOn: true) == nil)
        #expect(SettingsCopy.liveFeedFailure(StatusLineFeed.FeedError.notInstalled, turningOn: false) == nil)
        // The opposite pairing is a real failure, and is never shown as a Swift enum name.
        let text = SettingsCopy.liveFeedFailure(StatusLineFeed.FeedError.notInstalled, turningOn: true)
        #expect(text != nil && !(text ?? "").contains("notInstalled"))
    }

    @Test func otherErrorsGetAGenericSentenceWithoutEnumNames() throws {
        let text = try #require(SettingsCopy.liveFeedFailure(CocoaError(.fileWriteNoPermission), turningOn: true))
        #expect(text.hasPrefix("Couldn't change the status line"))
    }

    // MARK: sign out (D-16)

    @Test func signOutFailureNamesTheExitStatus() {
        #expect(SettingsCopy.signOutFailure(.exited(1)) == "Claude Code is still signed in (claude auth logout exited with 1). Nothing changed.")
        #expect(SettingsCopy.signOutFailure(.timedOut) == "Claude Code is still signed in (claude auth logout timed out). Nothing changed.")
        #expect(SettingsCopy.signOutFailure(.stillSignedIn) == "Claude Code is still signed in. Nothing changed.")
        #expect(SettingsCopy.signOutFailure(.cliMissing).hasPrefix("Claude Code isn't installed"))
    }

    @Test func signOutOutcomeRequiresExitZeroAndNoCredential() {
        #expect(SettingsCopy.signOutOutcome(cliFound: false, status: 0, timedOut: false, credentialStillPresent: false) == .cliMissing)
        #expect(SettingsCopy.signOutOutcome(cliFound: true, status: 0, timedOut: true, credentialStillPresent: false) == .timedOut)
        #expect(SettingsCopy.signOutOutcome(cliFound: true, status: 1, timedOut: false, credentialStillPresent: false) == .exited(1))
        #expect(SettingsCopy.signOutOutcome(cliFound: true, status: 0, timedOut: false, credentialStillPresent: true) == .stillSignedIn)
        #expect(SettingsCopy.signOutOutcome(cliFound: true, status: 0, timedOut: false, credentialStillPresent: false) == nil)
    }

    // MARK: Claude Code path (D-44)

    @Test func pathStates() {
        let yes: (String) -> Bool = { _ in true }
        let no: (String) -> Bool = { _ in false }
        #expect(SettingsCopy.claudePathState(override: nil, active: "/a/claude", isExecutable: yes) == .automatic)
        #expect(SettingsCopy.claudePathState(override: "/a/claude", active: "/a/claude", isExecutable: yes) == .inUse("/a/claude"))
        #expect(SettingsCopy.claudePathState(override: "/b/claude", active: nil, isExecutable: yes) == .pendingRelaunch("/b/claude"))
        #expect(SettingsCopy.claudePathState(override: "/b/claude", active: "/a/claude", isExecutable: no) == .unusable("/b/claude"))
    }

    @Test func pathCaptions() {
        #expect(SettingsCopy.ClaudePathState.pendingRelaunch("/b").caption == "Takes effect after relaunch.")
        #expect(SettingsCopy.ClaudePathState.unusable("/b").caption == "This file can't be run. Using the automatic path instead.")
        #expect(SettingsCopy.ClaudePathState.automatic.caption == "Found automatically")
        #expect(SettingsCopy.ClaudePathState.inUse("/b").caption == "/b")
    }

    // MARK: window pickers (D-68, QA-300, D-42)

    func weeklyWindow() -> UsageWindow {
        UsageWindow(kind: .weeklyAll, group: nil, label: "Weekly", usedPercent: 10, resetsAt: nil, nominalDuration: nil)
    }

    @Test func pickerShowsAutoAndExplainsAnUnreportedWindow() {
        let known = [weeklyWindow()]
        let stale = SettingsCopy.windowChoice(stored: "model.opus", windows: known, defaultCaption: "x")
        #expect(stale.selection == nil)
        #expect(stale.caption == "Weekly Opus isn't reported any more, so Auto is used.")
        let fine = SettingsCopy.windowChoice(stored: "weekly", windows: known, defaultCaption: "x")
        #expect(fine.selection == "weekly" && fine.caption == "x")
        let auto = SettingsCopy.windowChoice(stored: nil, windows: known, defaultCaption: "x")
        #expect(auto.selection == nil && auto.caption == "x")
    }

    @Test func pickerWithNoWindowsYetSaysWhy() {
        let none = SettingsCopy.windowChoice(stored: nil, windows: [], defaultCaption: "x")
        #expect(none.selection == nil)
        #expect(none.caption == "Your windows appear here after the first update. Until then, Auto.")
        let storedButEmpty = SettingsCopy.windowChoice(stored: "weekly", windows: [], defaultCaption: "x")
        #expect(storedButEmpty.caption == "Your windows appear here after the first update. Until then, Auto.")
    }

    // MARK: history (D-70, D-74, D-46)

    @Test func keepHistoryCaptionCountsStoredSamplesWhenOff() {
        #expect(SettingsCopy.keepHistoryCaption(keep: true, stored: 18)
            == "Store usage samples on this Mac so the chart and forecasts improve over time.")
        #expect(SettingsCopy.keepHistoryCaption(keep: false, stored: 18)
            == "Off — new samples aren't saved. The 18 already stored stay until you clear them.")
        #expect(SettingsCopy.keepHistoryCaption(keep: false, stored: 0) == "Off — new samples aren't saved.")
    }

    @Test func historyReadFailureIsNotTheEmptyState() throws {
        let failed = SettingsCopy.historyPanel(for: .failure(CocoaError(.fileReadNoPermission)))
        #expect(failed == .unreadable(title: "Couldn't read your history",
                                      detail: "The history file is damaged or unreadable. New samples are still saved."))
        #expect(SettingsCopy.historyPanel(for: .success([])) == .empty)
        let one = HistorySample(ts: t0, windowId: "w", usedPercent: 1, resetsAt: nil)
        #expect(SettingsCopy.historyPanel(for: .success([one])) == .samples([one]))
    }

    @Test func unreadableHistoryFileProducesTheFailurePanel() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = HistoryStore(root: root)
        try history.append([HistorySample(ts: t0, windowId: "w", usedPercent: 4, resetsAt: nil)], accountId: "a")
        // A directory where the file should be cannot be read as a file.
        try FileManager.default.removeItem(at: history.fileURL("a"))
        try FileManager.default.createDirectory(at: history.fileURL("a"), withIntermediateDirectories: true)
        guard case .unreadable = SettingsCopy.historyPanel(for: history.loadResult(accountId: "a")) else {
            Issue.record("expected the unreadable panel"); return
        }
    }

    @Test func clearReportsAFileThatCannotBeRemoved() throws {
        let root = tempDir()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appendingPathComponent("a").path)
            try? FileManager.default.removeItem(at: root)
        }
        let history = HistoryStore(root: root)
        try history.append([HistorySample(ts: t0, windowId: "w", usedPercent: 4, resetsAt: nil)], accountId: "a")
        // Clearing an account with no file is fine.
        try history.clear(accountId: "never-written")
        // A read-only folder blocks the removal, and that must surface.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.appendingPathComponent("a").path)
        #expect(throws: (any Error).self) { try history.clear(accountId: "a") }
    }

    @Test func failureReasonsReadAsSentences() {
        #expect(SettingsCopy.fileFailureReason(CocoaError(.fileWriteOutOfSpace)) == "the disk is full")
        #expect(SettingsCopy.fileFailureReason(CocoaError(.fileWriteVolumeReadOnly)) == "the volume is read-only")
        #expect(SettingsCopy.fileFailureReason(CocoaError(.fileWriteNoPermission)) == "you don't have permission to write there")
        #expect(SettingsCopy.exportFailure(fileName: "history.csv", error: CocoaError(.fileWriteOutOfSpace))
            == "Couldn't save “history.csv”: the disk is full.")
        #expect(SettingsCopy.clearFailure(CocoaError(.fileWriteNoPermission))
            == "Couldn't clear history: you don't have permission to write there.")
    }

    @Test func launchAtLoginCopy() {
        #expect(SettingsCopy.launchAtLoginNeedsApproval == "macOS needs you to allow this in Login Items.")
        #expect(SettingsCopy.launchAtLoginFailure(CocoaError(.fileWriteNoPermission))
            == "Couldn't change Launch at login: you don't have permission to write there.")
    }

    // MARK: reset (D-17)

    @Test func resetCopyIsTheApprovedText() {
        #expect(SettingsCopy.resetTitle == "Reset Claude Island?")
        #expect(SettingsCopy.resetBullets == [
            "Deletes history, alerts and the request log for every account",
            "Restores your settings to their defaults",
            "Turns off Live numbers and puts back your own Claude Code status line",
            "Doesn't sign you out of Claude Code",
        ])
        #expect(SettingsCopy.resetFailure
            == "Couldn't restore your Claude Code status line, so nothing was deleted. Turn off Live numbers in Refresh, then try again.")
    }

    // MARK: empty states (D-23)

    @Test func emptyStateCopy() {
        #expect(SettingsCopy.hiddenWindowsCaption == "Hidden from the popover, menu bar and island. Alerts for it still fire.")
        #expect(SettingsCopy.noWindowsTitle == "No windows yet")
        #expect(SettingsCopy.noWindowsDetail == "Thresholds appear for each window your plan reports, after the first update.")
        #expect(SettingsCopy.noRequestsTitle == "No requests yet")
        #expect(SettingsCopy.noRequestsDetail == "Each check this app makes to Anthropic is listed here, with the reason and the result.")
        #expect(SettingsCopy.notificationsOffTitle == "Notifications are off for Claude Island")
        #expect(SettingsCopy.notificationsOffDetail == "Alerts below won't appear until you allow them.")
    }
}

@Suite("Live feed refuses a status line it cannot keep (D-30)")
struct StatusLineShapeTests {
    func feed(_ root: URL) -> StatusLineFeed {
        StatusLineFeed(settingsPath: root.appendingPathComponent("settings.json").path,
                       feedDir: root.appendingPathComponent("support/live-feed").path)
    }

    func assertRefused(_ text: String) throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json")
        try text.write(to: path, atomically: true, encoding: .utf8)
        #expect(throws: StatusLineFeed.FeedError.unsupportedStatusLine) { try feed(root).install() }
        #expect(try String(contentsOf: path, encoding: .utf8) == text)
        #expect(!feed(root).isInstalled)
    }

    @Test func statusLineWithoutACommandKeyIsRefused() throws {
        try assertRefused(#"{"statusLine": {"type": "command"}, "model": "opus"}"#)
    }

    @Test func nonCommandTypeIsRefused() throws {
        try assertRefused(#"{"statusLine": {"type": "static", "text": "hi"}}"#)
    }

    @Test func nonObjectStatusLineIsRefused() throws {
        try assertRefused(#"{"statusLine": "echo hi"}"#)
    }

    @Test func commandStatusLineAndMissingStatusLineStillInstall() throws {
        for text in [#"{"statusLine": {"type": "command", "command": "echo hi"}}"#, #"{"model": "opus"}"#] {
            let root = tempDir()
            defer { try? FileManager.default.removeItem(at: root) }
            try text.write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
            try feed(root).install()
            #expect(feed(root).isInstalled)
        }
    }
}
