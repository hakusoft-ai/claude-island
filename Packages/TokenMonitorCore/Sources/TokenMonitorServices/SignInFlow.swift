import Foundation
import Observation
import TokenMonitorCore

/// Step 5: "Sign in with Claude Code". Runs `claude auth login --claudeai` (Anthropic's own flow
/// in the browser), watches the credential item every 3 s for up to 5 min, and confirms once with
/// `auth status`. The app never sees a password, code or cookie.
@MainActor
@Observable
public final class SignInFlow {
    public enum State: Equatable, Sendable {
        case idle
        case waiting
        case succeeded(email: String?, plan: String?)
        case timedOut
        case cancelled
        case failed(message: String)   // `claude auth login` ended with an error before the sign-in landed
    }

    public static let pollInterval: TimeInterval = 3
    public static let timeout: TimeInterval = 5 * 60

    public private(set) var state: State = .idle
    @ObservationIgnored let cli: ClaudeCLIControlling
    @ObservationIgnored let credentials: CredentialProvider
    @ObservationIgnored let sleeper: Sleeper
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var login: Task<Void, Never>?

    public init(cli: ClaudeCLIControlling, credentials: CredentialProvider, sleeper: Sleeper = WallClockSleeper(),
                now: @escaping @Sendable () -> Date = Date.init) {
        self.cli = cli
        self.credentials = credentials
        self.sleeper = sleeper
        self.now = now
    }

    public func start() {
        guard state != .waiting else { return }
        state = .waiting
        let cli = self.cli
        login = Task { [weak self] in
            let ended: Result<ProcessResult, Error>
            do { ended = .success(try await cli.authLogin()) } catch { ended = .failure(error) }
            self?.loginEnded(ended)
        }
        watcher = Task { await watch() }
    }

    /// D-09: a window that opens for a new sign-in starts from `.idle`, not the previous result.
    /// Ignored while a sign-in is running.
    public func reset() {
        guard state != .waiting else { return }
        state = .idle
    }

    /// D-60: a non-zero exit (or a launch error) while still waiting ends the flow with the CLI's message.
    private func loginEnded(_ ended: Result<ProcessResult, Error>) {
        guard state == .waiting else { return }
        let message: String
        switch ended {
        case .success(let result):
            guard result.status != 0 else { return }   // exit 0: the watcher confirms the credential
            message = Self.failureMessage(result)
        case .failure(let error):
            message = Self.truncated(error.localizedDescription)
        }
        state = .failed(message: message)
        watcher?.cancel()
    }

    static func failureMessage(_ result: ProcessResult) -> String {
        let stderr = String(decoding: result.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let stdout = result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = stderr.isEmpty ? stdout : stderr
        return truncated(text.isEmpty ? "claude auth login exited with status \(result.status)" : text)
    }

    private static func truncated(_ text: String) -> String { String(text.prefix(300)) }

    public func cancel() {
        watcher?.cancel()
        login?.cancel()   // terminates the child `claude auth login`
        state = .cancelled
    }

    /// Waits for completion (tests and the onboarding view's `.task`).
    public func finished() async {
        await watcher?.value
    }

    func watch() async {
        await credentials.invalidate()
        let before = await credentials.current()?.credential.fingerprint
        let deadline = now().addingTimeInterval(Self.timeout)
        while now() < deadline, !Task.isCancelled {
            do { try await sleeper.sleep(until: now().addingTimeInterval(Self.pollInterval)) } catch { break }
            await credentials.invalidate()
            guard let bundle = await credentials.current(), bundle.credential.fingerprint != before else { continue }
            guard let status = try? await cli.authStatus(), status.loggedIn else { continue }
            let plan = PlanResolver.resolve(bundle.identity?.planInputs(credential: bundle.credential) ?? PlanInputs())
            state = .succeeded(email: bundle.identity?.email, plan: plan?.label)
            return
        }
        if state == .waiting {
            login?.cancel()
            state = Task.isCancelled ? .cancelled : .timedOut
        }
    }

    /// "Open Terminal instead": a one-line `.command` file opened with `open` (no AppleScript, so
    /// no Automation prompt). API-key variables are unset so the CLI signs in with the account.
    public static func terminalCommand(claudePath: String) -> String {
        let unset = ChildEnvironment.stripped.sorted().map { "unset \($0)" }.joined(separator: "; ")
        return "#!/bin/sh\n\(unset)\nexec \(StatusLineFeed.shellQuote(claudePath)) auth login --claudeai\n"
    }
}
