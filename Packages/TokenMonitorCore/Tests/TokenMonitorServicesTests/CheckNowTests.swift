import Foundation
import Testing
@testable import TokenMonitorServices

/// 0.2.2 bug: Check Now used Sparkle's probe, which silently does nothing while a session is in progress, and
/// reported "Up to date" while 0.2.2 was live. Check Now now runs the background check (the path that found
/// 0.2.2) and never leaves "Checking…" hanging.
struct CheckNowTests {
    @Test func idleStartsABackgroundCheck() {
        #expect(UpdateCopy.checkNowAction(sessionInProgress: false, phase: .idle(lastChecked: nil)) == .startBackgroundCheck)
        #expect(UpdateCopy.checkNowAction(sessionInProgress: false, phase: .failed(lastChecked: nil)) == .startBackgroundCheck)
    }

    @Test func aFoundUpdateIsKeptWhileItsSessionIsOpen() {
        #expect(UpdateCopy.checkNowAction(sessionInProgress: true, phase: .available(version: "0.2.3")) == .keepAvailable)
    }

    @Test func aBusyUpdaterOpensTheUpdateInsteadOfClaimingUpToDate() {
        #expect(UpdateCopy.checkNowAction(sessionInProgress: true, phase: .idle(lastChecked: nil)) == .showSession)
    }

    @Test func aCheckThatNeverAnswersFallsBackAfterAMinute() {
        #expect(UpdateCopy.checkTimeout == 60)
    }
}
