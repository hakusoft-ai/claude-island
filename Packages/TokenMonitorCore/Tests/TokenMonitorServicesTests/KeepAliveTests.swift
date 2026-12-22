import Foundation
import Testing
@testable import TokenMonitorServices

/// Spike S2 (docs/endpoint-notes.md, 2026-11-20): only `claude doctor` refreshed an idle sign-in, so the
/// shipped CLI runs it as the keep-alive, and it counts against the request budget (it calls Anthropic).
struct KeepAliveTests {
    @Test func liveCLIRunsDoctorAsKeepAlive() async throws {
        let runner = FakeRunner()
        let cli = ClaudeCLI.live(executable: "/usr/local/bin/claude", environment: ["A": "1"], runner: runner)
        #expect(try await cli.keepAlive())
        #expect(runner.calls.map(\.arguments) == [["doctor"]])
        #expect(runner.calls.first?.environment == ["A": "1"])
        #expect(cli.keepAliveUsesBackend)
    }

    @Test func keepAliveThatTimesOutStillLetsTheRetryHappen() async throws {
        let runner = FakeRunner { _, _ in ProcessResult(status: 15, timedOut: true) }
        let cli = ClaudeCLI.live(executable: "claude", environment: [:], runner: runner)
        #expect(try await cli.keepAlive())
    }

    @Test func plainInitStillHasNoKeepAlive() async throws {
        let runner = FakeRunner()
        let cli = ClaudeCLI(executable: "claude", environment: [:], runner: runner)
        #expect(try await cli.keepAlive() == false)
        #expect(runner.callCount == 0)
    }
}
