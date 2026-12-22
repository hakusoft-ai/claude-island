import Testing
@testable import TokenMonitorServices

struct AutoInstallGateTests {
    @Test func installsAtOnceWhenNothingIsOpen() {
        var gate = AutoInstallGate()
        let r1 = gate.arm()
        #expect(r1)
        #expect(!gate.pending)
    }

    @Test func waitsForThePopover() {
        var gate = AutoInstallGate()
        _ = gate.set(.popover, open: true)
        let r2 = gate.arm()
        #expect(!r2)
        #expect(gate.pending)
        let r3 = gate.set(.popover, open: false)
        #expect(r3)
        #expect(!gate.pending)
    }

    @Test func waitsForTheLastOfPopoverAndSettings() {
        var gate = AutoInstallGate()
        _ = gate.set(.popover, open: true)
        _ = gate.set(.settings, open: true)
        let r4 = gate.arm()
        #expect(!r4)
        let r5 = gate.set(.popover, open: false)
        #expect(!r5)
        let r6 = gate.set(.settings, open: false)
        #expect(r6)
    }

    @Test func closingWithNothingPendingDoesNothing() {
        var gate = AutoInstallGate()
        _ = gate.set(.settings, open: true)
        let r7 = gate.set(.settings, open: false)
        #expect(!r7)
    }

    @Test func runsOnlyOnce() {
        var gate = AutoInstallGate()
        _ = gate.set(.popover, open: true)
        _ = gate.arm()
        let r8 = gate.set(.popover, open: false)
        #expect(r8)
        let r9 = gate.set(.popover, open: true)
        #expect(!r9)
        let r10 = gate.set(.popover, open: false)
        #expect(!r10)
    }

    @Test func waitsForTheSignInWindow() {
        var gate = AutoInstallGate()
        _ = gate.set(.signIn, open: true)
        let early = gate.arm()
        #expect(!early)
        let late = gate.set(.signIn, open: false)
        #expect(late)
    }

    @Test func waitsForTheExpandedNotch() {
        var gate = AutoInstallGate()
        _ = gate.set(.notch, open: true)
        let early = gate.arm()
        #expect(!early)
        let late = gate.set(.notch, open: false)
        #expect(late)
    }

    @Test func requeuedReleaseRunsOnTheNextPoll() {
        var gate = AutoInstallGate()
        let first = gate.arm()
        #expect(first)
        gate.requeue()                      // a modal panel was up
        #expect(gate.pending)
        let retry = gate.poll()
        #expect(retry)
        let again = gate.poll()
        #expect(!again)
    }

    @Test func cancelDropsThePendingInstall() {
        var gate = AutoInstallGate()
        _ = gate.set(.settings, open: true)
        _ = gate.arm()
        gate.cancel()
        let r11 = gate.set(.settings, open: false)
        #expect(!r11)
    }
}
