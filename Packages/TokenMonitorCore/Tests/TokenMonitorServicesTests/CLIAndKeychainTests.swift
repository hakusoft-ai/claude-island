import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@Suite("SecurityCLI (read-only)")
struct SecurityCLITests {
    @Test func readsWithExactArgumentsAndNoSecretInArgv() async throws {
        let runner = FakeRunner { _, _ in ProcessResult(status: 0, stdout: Data("{\"claudeAiOauth\":{}}\n".utf8)) }
        let data = try await SecurityCLI(runner: runner).readPassword(service: "Claude Code-credentials")
        #expect(data == Data("{\"claudeAiOauth\":{}}\n".utf8))
        #expect(runner.calls.count == 1)
        #expect(runner.calls[0].executable == "/usr/bin/security")
        #expect(runner.calls[0].arguments == ["find-generic-password", "-s", "Claude Code-credentials", "-w"])
    }

    @Test func itemNotFoundIsNil() async throws {
        let runner = FakeRunner { _, _ in ProcessResult(status: 44) }
        #expect(try await SecurityCLI(runner: runner).readPassword(service: "x") == nil)
    }

    @Test func otherFailuresAndTimeoutsThrow() async {
        let failing = FakeRunner { _, _ in ProcessResult(status: 51) }
        await #expect(throws: SecurityCLIError.failed(status: 51)) { try await SecurityCLI(runner: failing).readPassword(service: "x") }
        let slow = FakeRunner { _, _ in ProcessResult(status: 15, timedOut: true) }
        await #expect(throws: SecurityCLIError.timedOut) { try await SecurityCLI(runner: slow).readPassword(service: "x") }
    }

    /// No Keychain write path touches Claude Code's credentials. Guard the whole app source tree, not just this file.
    /// The one exception is the opt-in Admin API key store, which only ever writes its own item (checked below).
    @Test func noKeychainWritePathAnywhereInSources() throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let roots = ["../../Sources", "../../../../App"].map { here.appendingPathComponent($0).standardizedFileURL }
        let forbidden = ["add-generic-password", "delete-generic-password", "SecItemAdd", "SecItemUpdate", "SecItemDelete", "v1/oauth/token"]
        let files = roots.flatMap { root in
            FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        }
        #expect(files.count > 20)
        #expect(files.contains { $0.lastPathComponent == "KeychainAdminKeyStore.swift" })
        let adminKeyStore = "KeychainAdminKeyStore.swift"
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            if file.lastPathComponent == adminKeyStore {
                #expect(text.contains("ai.hakusoft.claudeisland.admin-api-key"))
                #expect(!text.contains("Claude Code-credentials") && !text.contains("kSecAttrAccessGroup"))
                continue
            }
            for word in forbidden {
                #expect(!text.contains(word), "\(file.lastPathComponent) contains \(word)")
            }
        }
    }
}

@Suite("ClaudeCLI")
struct ClaudeCLITests {
    /// The exact key set observed from `claude auth status --json` 2.1.322 on this Mac (values invented).
    static let statusJSON = #"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","analyticsDisabled":false,"projectsDirectory":"/Users/u/.claude/projects","configDirectory":"/Users/u/.claude","loginExpiresAt":null,"email":"a@example.com","orgId":"org","orgName":"Org","subscriptionType":"max","storedClaudeAiLogin":true,"planTier":"max_20x"}"#

    @Test func parsesAuthStatusWithoutIdentity() throws {
        let status = try #require(AuthStatus.parse(Data(Self.statusJSON.utf8)))
        #expect(status == AuthStatus(loggedIn: true, authMethod: "claude.ai", subscriptionType: "max", planTier: "max_20x"))
        let bannered = try #require(AuthStatus.parse(Data(("Update available!\n" + Self.statusJSON).utf8)))
        #expect(bannered.loggedIn)
        #expect(AuthStatus.parse(Data(#"{"email":"x"}"#.utf8)) == nil)
        #expect(AuthStatus.parse(Data(#"{"loggedIn":false}"#.utf8))?.loggedIn == false)
    }

    @Test func childEnvironmentStripsKeysAndUsesLoginPath() {
        var base = Dictionary(uniqueKeysWithValues: ChildEnvironment.stripped.map { ($0, "x") })
        base["HOME"] = "/Users/u"
        base["PATH"] = "/usr/bin"
        base["CLAUDE_CONFIG_DIR"] = "/cfg"
        let env = ChildEnvironment.make(base: base, loginPath: "/Users/u/.npm-global/bin:/usr/bin")
        #expect(ChildEnvironment.stripped.count == 7)
        #expect(env.keys.allSatisfy { !ChildEnvironment.stripped.contains($0) })
        #expect(env["PATH"] == "/Users/u/.npm-global/bin:/usr/bin")
        #expect(env["CLAUDE_CONFIG_DIR"] == "/cfg")  // passed through on purpose
        #expect(ChildEnvironment.make(base: base, loginPath: nil)["PATH"] == "/usr/bin")
    }

    @Test func locatorOrderOverrideThenLoginPathThenKnown() {
        let list = ClaudeLocator.candidates(loginPath: "/a:/b", home: "/Users/u", override: "/custom/claude")
        #expect(list == ["/custom/claude", "/a/claude", "/b/claude", "/Users/u/.claude/local/claude",
                         "/Users/u/.local/bin/claude", "/Users/u/.npm-global/bin/claude",
                         "/Users/u/.bun/bin/claude", "/Users/u/.volta/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"])
        let found = ClaudeLocator.locate(loginPath: nil, home: "/Users/u", override: nil) { $0 == "/Users/u/.npm-global/bin/claude" }
        #expect(found == "/Users/u/.npm-global/bin/claude")
        #expect(ClaudeLocator.locate(loginPath: nil, home: "/Users/u", override: nil) { _ in false } == nil)
    }

    @Test func loginShellPathIgnoresNoiseBeforeMarker() async {
        let runner = FakeRunner { _, _ in ProcessResult(status: 0, stdout: Data("motd junk\n__CTM_PATH__/x/bin:/usr/bin".utf8)) }
        #expect(await LoginShell.path(runner: runner, shell: "/bin/zsh") == "/x/bin:/usr/bin")
        #expect(runner.calls[0].arguments.first == "-ilc")
        let broken = FakeRunner { _, _ in ProcessResult(status: 1) }
        #expect(await LoginShell.path(runner: broken, shell: "/bin/zsh") == nil)
    }

    @Test func commandsAndEnvironment() async throws {
        let runner = FakeRunner { _, args in
            args.first == "auth" && args.dropFirst().first == "status"
                ? ProcessResult(status: 0, stdout: Data(ClaudeCLITests.statusJSON.utf8)) : ProcessResult(status: 0)
        }
        let cli = ClaudeCLI(executable: "/bin/claude", environment: ["PATH": "/p"], runner: runner)
        _ = try await cli.authStatus()
        _ = try await cli.authLogin()
        _ = try await cli.authLogout()
        #expect(try await cli.keepAlive() == false)  // nothing configured until S2
        #expect(runner.calls.map(\.arguments) == [["auth", "status", "--json"], ["auth", "login", "--claudeai"], ["auth", "logout"]])
        #expect(runner.calls.allSatisfy { $0.environment == ["PATH": "/p"] })
        let withKeepAlive = ClaudeCLI(executable: "/bin/claude", environment: [:], runner: runner, keepAliveArguments: ["auth", "status", "--text"])
        #expect(try await withKeepAlive.keepAlive())
        #expect(runner.calls.last?.arguments == ["auth", "status", "--text"])
        // Never anything that spends inference.
        #expect(!runner.calls.flatMap(\.arguments).contains("-p"))
    }
}

@Suite("SystemProcessRunner (real /bin/sh, never security or claude)")
struct ProcessRunnerTests {
    @Test func stdoutStdinStatusAndTimeout() async throws {
        let runner = SystemProcessRunner()
        let echo = try await runner.run("/bin/sh", ["-c", "cat; echo err 1>&2; exit 3"], environment: [:], stdin: Data("hello".utf8), timeout: 5)
        #expect(echo.stdoutText == "hello")
        #expect(String(decoding: echo.stderr, as: UTF8.self) == "err\n")
        #expect(echo.status == 3)
        let started = Date()
        let slow = try await runner.run("/bin/sleep", ["5"], environment: nil, stdin: nil, timeout: 0.3)
        #expect(slow.timedOut)
        #expect(Date().timeIntervalSince(started) < 2)
    }
}
