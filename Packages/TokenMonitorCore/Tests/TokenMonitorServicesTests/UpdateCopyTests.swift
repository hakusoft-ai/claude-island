import Foundation
import Testing
@testable import TokenMonitorServices

/// Approved mockup `mockups/updates.html`, variant A (2026-11-20). t0 is Thu 2026-11-19 1:46 pm, Los Angeles.
struct UpdateCopyTests {
    static let format = UsageFormat(timeZone: IslandResetCopyTests.zone, hourCycle: .h12)

    private func caption(_ phase: UpdatePhase, automatic: Bool = true) -> (text: String, tone: UpdateTone) {
        UpdateCopy.statusCaption(phase: phase, automatic: automatic, now: t0, format: Self.format)
    }

    @Test func automaticCaptionFollowsTheSwitch() {
        #expect(UpdateCopy.automaticCaption(automatic: true) == "Looks for a new version once a day.")
        #expect(UpdateCopy.automaticCaption(automatic: false) == "Off. Use Check Now to look for a new version.")
    }

    @Test func installIDCaptionFollowsTheSwitch() {
        #expect(UpdateCopy.installIDCaption(sending: true)
                == "A random ID, so Hakusoft can count how many people use Claude Island. It carries no name, account or usage data.")
        #expect(UpdateCopy.installIDCaption(sending: false) == "Off. Update checks send no ID, and the one on this Mac was deleted.")
        #expect(UpdateCopy.privacyURL.absoluteString == "https://github.com/hakusoft-ai/claude-island#privacy")
    }

    @Test func versionTitleUsesTheAppName() {
        #expect(UpdateCopy.versionTitle(current: "0.1.0") == "Claude Island 0.1.0")
    }

    @Test func neverCheckedSaysSo() {
        let result = caption(.idle(lastChecked: nil))
        #expect(result.text == "Not checked yet")
        #expect(result.tone == .muted)
    }

    @Test func upToDateWithAutomaticShowsAge() {
        let result = caption(.idle(lastChecked: t0.addingTimeInterval(-12 * 60)))
        #expect(result.text == "Up to date · checked 12 min ago")
        #expect(result.tone == .muted)
    }

    @Test func upToDateWithoutAutomaticShowsTheDate() {
        let last = IslandResetCopyTests.at(12, 9)
        let result = caption(.idle(lastChecked: last), automatic: false)
        #expect(result.text == "Last checked Nov 12")
        #expect(result.tone == .muted)
    }

    @Test func checkingAvailableAndFailed() {
        #expect(caption(.checking).text == "Checking…")
        #expect(caption(.checking).tone == .muted)
        #expect(caption(.available(version: "0.2.0")).text == "0.2.0 is available")
        #expect(caption(.available(version: "0.2.0")).tone == .signal)
        #expect(caption(.failed(lastChecked: nil)).text == "Couldn't reach the update server · will try again tomorrow")
        #expect(caption(.failed(lastChecked: nil), automatic: false).text == "Couldn't reach the update server")
        #expect(caption(.failed(lastChecked: nil)).tone == .warn)
    }

    @Test func settingsButtonPerPhase() {
        let idle = UpdateCopy.settingsButton(phase: .idle(lastChecked: nil))
        #expect(idle.title == "Check Now" && idle.enabled && !idle.prominent)
        let checking = UpdateCopy.settingsButton(phase: .checking)
        #expect(checking.title == "Check Now" && !checking.enabled && !checking.prominent)
        let available = UpdateCopy.settingsButton(phase: .available(version: "0.2.0"))
        #expect(available.title == "Update…" && available.enabled && available.prominent)
        let failed = UpdateCopy.settingsButton(phase: .failed(lastChecked: nil))
        #expect(failed.title == "Try Again" && failed.enabled && !failed.prominent)
    }

    @Test func popoverRowOnlyWhenAvailable() {
        let row = UpdateCopy.popoverRow(phase: .available(version: "0.2.0"), current: "0.1.0")
        #expect(row?.title == "Claude Island 0.2.0 is available")
        #expect(row?.subtitle == "You have 0.1.0")
        #expect(UpdateCopy.popoverRow(phase: .checking, current: "0.1.0") == nil)
        #expect(UpdateCopy.popoverRow(phase: .idle(lastChecked: t0), current: "0.1.0") == nil)
        #expect(UpdateCopy.popoverRow(phase: .failed(lastChecked: nil), current: "0.1.0") == nil)
    }

    @Test func gearDotOnlyWhenAvailable() {
        #expect(UpdateCopy.showsGearDot(phase: .available(version: "0.2.0")))
        #expect(!UpdateCopy.showsGearDot(phase: .checking))
        #expect(!UpdateCopy.showsGearDot(phase: .idle(lastChecked: nil)))
        #expect(!UpdateCopy.showsGearDot(phase: .failed(lastChecked: nil)))
    }

    @Test func menuBarArrowVersionOnlyWhenAvailable() {
        #expect(UpdateCopy.menuBarUpdateVersion(phase: .available(version: "0.2.0")) == "0.2.0")
        #expect(UpdateCopy.menuBarUpdateVersion(phase: .checking) == nil)
        #expect(UpdateCopy.menuBarUpdateVersion(phase: .idle(lastChecked: nil)) == nil)
        #expect(UpdateCopy.menuBarUpdateVersion(phase: .failed(lastChecked: nil)) == nil)
        #expect(UpdateCopy.menuBarTooltip(version: "0.2.0") == "Claude Island 0.2.0 is available")
    }

    @Test func notificationCopyAndOncePerVersion() {
        let note = UpdateCopy.notification(version: "0.2.0")
        #expect(note.title == "Claude Island 0.2.0 is available")
        #expect(note.body == "Click to see what's new and update.")
        #expect(UpdateCopy.shouldNotify(version: "0.2.0", lastNotified: nil))
        #expect(UpdateCopy.shouldNotify(version: "0.3.0", lastNotified: "0.2.0"))
        #expect(!UpdateCopy.shouldNotify(version: "0.2.0", lastNotified: "0.2.0"))
    }

    // MARK: Install updates automatically (mockup auto-install-updates.html, approved 2026-12-21)

    @Test func installCaptionPerState() {
        #expect(UpdateCopy.installCaption(automaticInstall: true, checksOn: true)
                == "New versions download in the background, then Claude Island restarts to install them. It never restarts while you have it open.")
        #expect(UpdateCopy.installCaption(automaticInstall: false, checksOn: true)
                == "Off. You'll see when a new version is out and choose when to install it.")
        #expect(UpdateCopy.installCaption(automaticInstall: true, checksOn: false) == "Turn on automatic checks to use this.")
        #expect(UpdateCopy.installCaption(automaticInstall: false, checksOn: false) == "Turn on automatic checks to use this.")
    }

    @Test func downloadingAndReadyCaptions() {
        let downloading = caption(.downloading(version: "0.3.4"))
        #expect(downloading.text == "Downloading 0.3.4…" && downloading.tone == .muted)
        let ready = caption(.ready(version: "0.3.4"))
        #expect(ready.text == "0.3.4 is ready · installs when you close this window" && ready.tone == .signal)
    }

    @Test func downloadingAndReadyButtons() {
        let downloading = UpdateCopy.settingsButton(phase: .downloading(version: "0.3.4"))
        #expect(downloading.title == "Check Now" && !downloading.enabled && !downloading.prominent)
        let ready = UpdateCopy.settingsButton(phase: .ready(version: "0.3.4"))
        #expect(ready.title == "Restart Now" && ready.enabled && ready.prominent)
    }

    @Test func popoverRowsForReadyAndUpdated() {
        let ready = UpdateCopy.popoverRow(phase: .ready(version: "0.3.4"), current: "0.3.3")
        #expect(ready?.title == "Claude Island 0.3.4 is ready")
        #expect(ready?.subtitle == "Installs when you close this")
        #expect(UpdateCopy.popoverRow(phase: .downloading(version: "0.3.4"), current: "0.3.3") == nil)
        #expect(UpdateCopy.popoverRowButton(phase: .ready(version: "0.3.4")) == "Restart Now")
        #expect(UpdateCopy.popoverRowButton(phase: .available(version: "0.3.4")) == "Update")
        #expect(UpdateCopy.popoverRowButton(phase: .downloading(version: "0.3.4")) == nil)
        #expect(UpdateCopy.popoverRowButton(phase: .checking) == nil)
        let updated = UpdateCopy.updatedRow(version: "0.3.4")
        #expect(updated.title == "Updated to Claude Island 0.3.4")
        #expect(updated.subtitle == "Installed automatically")
    }

    @Test func quietWhileDownloadingAndReady() {
        for phase in [UpdatePhase.downloading(version: "0.3.4"), .ready(version: "0.3.4")] {
            #expect(!UpdateCopy.showsGearDot(phase: phase))
            #expect(UpdateCopy.menuBarUpdateVersion(phase: phase) == nil)
        }
    }

    @Test func checkNowKeepsADownloadedUpdate() {
        #expect(UpdateCopy.checkNowAction(sessionInProgress: true, phase: .downloading(version: "0.3.4")) == .keepAvailable)
        #expect(UpdateCopy.checkNowAction(sessionInProgress: true, phase: .ready(version: "0.3.4")) == .keepAvailable)
    }

    @Test func releaseNotesLink() {
        #expect(UpdateCopy.releaseNotesURL(version: "0.3.4").absoluteString
                == "https://github.com/hakusoft-ai/claude-island-releases/releases/tag/v0.3.4")
    }

    @Test func updatedNoteShowsOncePerInstalledVersion() {
        #expect(UpdateCopy.updatedVersionToShow(installed: "0.3.4", current: "0.3.4", lastShown: nil) == "0.3.4")
        #expect(UpdateCopy.updatedVersionToShow(installed: "0.3.4", current: "0.3.4", lastShown: "0.3.4") == nil)
        #expect(UpdateCopy.updatedVersionToShow(installed: "0.3.4", current: "0.3.3", lastShown: nil) == nil)
        #expect(UpdateCopy.updatedVersionToShow(installed: nil, current: "0.3.4", lastShown: nil) == nil)
    }

    // MARK: Review fixes

    @Test func aFailedVersionNeverGoesQuietAgain() {
        #expect(UpdateCopy.downloadsQuietly(effective: true, failedVersion: nil, version: "0.3.4"))
        #expect(!UpdateCopy.downloadsQuietly(effective: true, failedVersion: "0.3.4", version: "0.3.4"))
        #expect(UpdateCopy.downloadsQuietly(effective: true, failedVersion: "0.3.4", version: "0.3.5"))
        #expect(!UpdateCopy.downloadsQuietly(effective: false, failedVersion: nil, version: "0.3.4"))
    }

    @Test func turningInstallOffDemotesOnlyAHeldInstall() {
        #expect(UpdateCopy.versionToDemote(phase: .ready(version: "0.3.4")) == "0.3.4")
        #expect(UpdateCopy.versionToDemote(phase: .downloading(version: "0.3.4")) == nil)   // a running download is left to finish, then handed over
        #expect(UpdateCopy.versionToDemote(phase: .available(version: "0.3.4")) == nil)
        #expect(UpdateCopy.versionToDemote(phase: .idle(lastChecked: nil)) == nil)
    }

    @Test func abortsFallBackExceptNoUpdate() {
        #expect(UpdateCopy.versionToFallBack(phase: .ready(version: "0.3.4"), errorCode: 4005) == "0.3.4")
        #expect(UpdateCopy.versionToFallBack(phase: .downloading(version: "0.3.4"), errorCode: 2001) == "0.3.4")
        #expect(UpdateCopy.versionToFallBack(phase: .ready(version: "0.3.4"), errorCode: 1001) == nil)
        #expect(UpdateCopy.versionToFallBack(phase: .checking, errorCode: 4005) == nil)
    }

    @Test func updatedNoteIsVisibleOnlyWithoutAnUpdateRow() {
        #expect(UpdateCopy.updatedNoteVisible(phase: .idle(lastChecked: nil), current: "0.3.4", justUpdated: "0.3.4"))
        #expect(!UpdateCopy.updatedNoteVisible(phase: .available(version: "0.3.5"), current: "0.3.4", justUpdated: "0.3.4"))
        #expect(!UpdateCopy.updatedNoteVisible(phase: .idle(lastChecked: nil), current: "0.3.4", justUpdated: nil))
    }
}

@Suite struct HeldVersionTests {
    @Test func onlyReadyAndAvailableCanHoldAnInstall() {
        #expect(UpdateCopy.heldVersion(phase: .ready(version: "0.3.4")) == "0.3.4")
        #expect(UpdateCopy.heldVersion(phase: .available(version: "0.3.4")) == "0.3.4")
        #expect(UpdateCopy.heldVersion(phase: .downloading(version: "0.3.4")) == nil)
        #expect(UpdateCopy.heldVersion(phase: .idle(lastChecked: nil)) == nil)
        #expect(UpdateCopy.heldVersion(phase: .checking) == nil)
    }
}
