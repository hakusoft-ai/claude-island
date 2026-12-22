import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// Logic behind the app shell: config-dir capture, Claude Code lookup, the debug log, fixture ids.
@Suite("App environment logic")
struct AppEnvironmentLogicTests {
    // D-02
    @Test func loginShellCapturesPathAndConfigDirInOneCall() async {
        let runner = FakeRunner { _, _ in
            ProcessResult(status: 0, stdout: Data("motd\n__CTM_PATH__/x/bin:/usr/bin__CTM_CFG__/Users/u/.claude-work".utf8))
        }
        let info = await LoginShell.capture(runner: runner, shell: "/bin/zsh")
        #expect(info == LoginShellInfo(path: "/x/bin:/usr/bin", configDir: "/Users/u/.claude-work"))
        #expect(runner.callCount == 1)
        let empty = FakeRunner { _, _ in ProcessResult(status: 0, stdout: Data("__CTM_PATH__/x__CTM_CFG__".utf8)) }
        #expect(await LoginShell.capture(runner: empty, shell: "/bin/zsh") == LoginShellInfo(path: "/x", configDir: nil))
    }

    @Test func loginShellConfigDirBeatsGUIEnvironmentAndExpandsTilde() {
        let gui = ["CLAUDE_CONFIG_DIR": "/gui/dir", "HOME": "/h"]
        #expect(ClaudeConfigEnvironment.resolve(processEnv: gui, loginConfigDir: "/shell/dir") == ["CLAUDE_CONFIG_DIR": "/shell/dir"])
        #expect(ClaudeConfigEnvironment.resolve(processEnv: gui, loginConfigDir: nil) == ["CLAUDE_CONFIG_DIR": "/gui/dir"])
        #expect(ClaudeConfigEnvironment.resolve(processEnv: [:], loginConfigDir: nil).isEmpty)
        let tilde = ClaudeConfigEnvironment.resolve(processEnv: [:], loginConfigDir: "~/.claude-work")
        #expect(tilde["CLAUDE_CONFIG_DIR"] == (NSHomeDirectory() as NSString).appendingPathComponent(".claude-work"))
    }

    @Test func identityPathsExpandALiteralTilde() {
        let env = ["CLAUDE_CONFIG_DIR": "~/.claude-work"]
        let expected = (NSHomeDirectory() as NSString).appendingPathComponent(".claude-work")
        #expect(IdentityParser.configDir(env: env, home: "/Users/u") == expected)
        #expect(IdentityParser.claudeJSONPath(env: env, home: "/Users/u") == expected + "/.claude.json")
    }

    @Test func childEnvironmentCarriesTheResolvedConfigDir() {
        let env = ChildEnvironment.make(base: ["PATH": "/usr/bin"], loginPath: nil, configDir: "/Users/u/.claude-work")
        #expect(env["CLAUDE_CONFIG_DIR"] == "/Users/u/.claude-work")
    }

    // D-13
    @Test func locatorFallbackCoversLocalInstallerBunVoltaAndNvm() {
        let list = ClaudeLocator.candidates(loginPath: nil, home: "/Users/u", override: nil,
                                            configDir: "/cfg", nvmBin: "/Users/u/.nvm/versions/node/v22.1.0/bin")
        for path in ["/Users/u/.claude/local/claude", "/cfg/local/claude", "/Users/u/.bun/bin/claude",
                     "/Users/u/.volta/bin/claude", "/Users/u/.nvm/versions/node/v22.1.0/bin/claude"] {
            #expect(list.contains(path), "missing \(path)")
        }
        let found = ClaudeLocator.locate(loginPath: nil, home: "/Users/u", override: nil) { $0 == "/Users/u/.claude/local/claude" }
        #expect(found == "/Users/u/.claude/local/claude")
    }

    @Test func newestNvmNodeVersionIsComparedNumerically() {
        let bin = ClaudeLocator.newestNvmBin(home: "/Users/u") { _ in ["v9.11.2", "v22.1.0", "v20.18.0", "notes"] }
        #expect(bin == "/Users/u/.nvm/versions/node/v22.1.0/bin")
        #expect(ClaudeLocator.newestNvmBin(home: "/Users/u") { _ in [] } == nil)
    }

    // D-19
    @Test func debugLogWritesNothingWhenOff() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("logs/debug.log")
        let log = DebugLog(fileURL: url, isEnabled: { false })
        #expect(log.log("hello") == false)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func debugLogRedactsAndKeepsOwnerOnlyPermissions() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("logs/debug.log")
        let log = DebugLog(fileURL: url, isEnabled: { true })
        #expect(log.log("sign in for me@example.com with Bearer abc.def-123"))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("<email>") && text.contains("Bearer <redacted>"))
        #expect(!text.contains("me@example.com") && !text.contains("abc.def"))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func debugLogStaysUnderItsSizeCap() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("debug.log")
        let log = DebugLog(fileURL: url, maxBytes: 200, isEnabled: { true })
        for index in 0..<40 { log.log("line number \(index) padding padding") }
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        #expect(size <= 200)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("line number 39"))
    }

    // D-76
    @Test func unknownFixtureIdListsTheValidOnes() throws {
        #expect(DemoScenario.fixtureError(for: "signed-out") == nil)
        #expect(DemoScenario.fixtureError(for: "list") == nil)
        let message = try #require(DemoScenario.fixtureError(for: "nope"))
        #expect(message.contains("nope") && message.contains("signed-out"))
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ctm-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
