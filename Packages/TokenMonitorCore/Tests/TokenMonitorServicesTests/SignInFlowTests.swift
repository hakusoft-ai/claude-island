import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@MainActor
@Suite("SignInFlow")
struct SignInFlowTests {
    static func flow(keychain: FakeKeychain, cli: FakeCLI, clock: MutableClock, onPoll: @escaping @Sendable (Int) -> Void = { _ in }) -> SignInFlow {
        let provider = CredentialProvider(keychain: keychain, files: FakeFiles(files: ["/home/u/.claude.json": identityJSON]),
                                          env: [:], home: "/home/u", now: { clock.now() })
        return SignInFlow(cli: cli, credentials: provider, sleeper: PollingSleeper(clock: clock, onPoll: onPoll), now: { clock.now() })
    }

    @Test func succeedsWhenANewCredentialAppearsAndCLIConfirms() async {
        let clock = MutableClock()
        let keychain = FakeKeychain()
        let flow = Self.flow(keychain: keychain, cli: FakeCLI(loggedIn: true), clock: clock) { poll in
            if poll == 3 { keychain.set("Claude Code-credentials", credentialJSON("new")) }
        }
        flow.start()
        await flow.finished()
        #expect(flow.state == .succeeded(email: "a@example.com", plan: "Ultra"))
        #expect(clock.now() == t0.addingTimeInterval(9))   // third 3-second poll
    }

    @Test func anUnchangedExistingCredentialIsNotASuccess() async {
        let clock = MutableClock()
        let keychain = FakeKeychain(["Claude Code-credentials": credentialJSON("old")])
        let flow = Self.flow(keychain: keychain, cli: FakeCLI(loggedIn: true), clock: clock)
        flow.start()
        await flow.finished()
        #expect(flow.state == .timedOut)
        #expect(clock.now() >= t0.addingTimeInterval(300))
    }

    @Test func credentialWithoutCLIConfirmationKeepsWaiting() async {
        let clock = MutableClock()
        let keychain = FakeKeychain()
        let cli = FakeCLI(loggedIn: false)
        let flow = Self.flow(keychain: keychain, cli: cli, clock: clock) { poll in
            if poll == 1 { keychain.set("Claude Code-credentials", credentialJSON("new")) }
        }
        flow.start()
        await flow.finished()
        #expect(flow.state == .timedOut)
        #expect(cli.statusCalls > 50)   // it kept asking every 3 s
    }

    @Test func cancelStops() async {
        let clock = MutableClock()
        let flow = Self.flow(keychain: FakeKeychain(), cli: FakeCLI(), clock: clock)
        flow.start()
        flow.cancel()
        await flow.finished()
        #expect(flow.state == .cancelled)
    }

    @Test func terminalCommandUnsetsKeysAndQuotesThePath() {
        let script = SignInFlow.terminalCommand(claudePath: "/Users/u/my apps/claude")
        #expect(script.hasPrefix("#!/bin/sh\n"))
        #expect(script.contains("unset ANTHROPIC_API_KEY"))
        #expect(script.contains("exec '/Users/u/my apps/claude' auth login --claudeai"))
    }
}

/// Advances the clock to each deadline and reports the poll number.
final class PollingSleeper: Sleeper, @unchecked Sendable {
    let clock: MutableClock
    let onPoll: @Sendable (Int) -> Void
    private let lock = NSLock()
    private var count = 0

    init(clock: MutableClock, onPoll: @escaping @Sendable (Int) -> Void) {
        self.clock = clock
        self.onPoll = onPoll
    }

    func sleep(until deadline: Date) async throws {
        try Task.checkCancellation()
        let poll = lock.withLock { count += 1; return count }
        clock.set(deadline)
        onPoll(poll)
    }
}
