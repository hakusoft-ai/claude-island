import Foundation
import TokenMonitorCore

/// `claude auth status --json`. Used for the logged-in check and plan tier ONLY, never identity
/// (it has no account UUID; identity comes from `.claude.json`).
public struct AuthStatus: Equatable, Sendable {
    public let loggedIn: Bool
    public let authMethod: String?
    public let subscriptionType: String?
    public let planTier: String?

    public static func parse(_ data: Data) -> AuthStatus? {
        guard let root = JSONValue.parseLenient(data), let loggedIn = root["loggedIn"]?.bool else { return nil }
        return AuthStatus(
            loggedIn: loggedIn,
            authMethod: root["authMethod"]?.string,
            subscriptionType: root["subscriptionType"]?.string,
            planTier: root["planTier"]?.string
        )
    }
}

/// An inherited key would answer for the wrong account, so the child never sees these.
public enum ChildEnvironment {
    public static let stripped: Set<String> = [
        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_PROFILE",
        "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
    ]

    /// `configDir` (from `ClaudeConfigEnvironment`) is passed through so the child reads the same
    /// account as the app even when the GUI environment never had `CLAUDE_CONFIG_DIR`.
    public static func make(base: [String: String], loginPath: String?, configDir: String? = nil) -> [String: String] {
        var env = base.filter { !stripped.contains($0.key) }
        if let loginPath, !loginPath.isEmpty { env["PATH"] = loginPath }
        if let configDir, !configDir.isEmpty { env[ConfigDirHash.envKey] = configDir }
        return env
    }
}

/// Which `CLAUDE_CONFIG_DIR` the app and its child processes use. The login shell wins over the
/// GUI environment (a Finder or login-item launch never sees the shell profile's export).
public enum ClaudeConfigEnvironment {
    public static func resolve(processEnv: [String: String], loginConfigDir: String?) -> [String: String] {
        let candidates = [loginConfigDir, processEnv[ConfigDirHash.envKey]]
        guard let value = candidates.compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return [:] }
        return [ConfigDirHash.envKey: IdentityParser.expandTilde(value)]
    }
}

public enum ClaudeLocator {
    public static func candidates(
        loginPath: String?, home: String, override: String?, configDir: String? = nil, nvmBin: String? = nil
    ) -> [String] {
        let fromPath = (loginPath ?? "").split(separator: ":").map { "\($0)/claude" }
        let local = ["\(home)/.claude/local/claude"]
            + (configDir.map { [(IdentityParser.expandTilde($0) as NSString).appendingPathComponent("local/claude")] } ?? [])
        let bins = [".local/bin", ".npm-global/bin", ".bun/bin", ".volta/bin"].map { "\(home)/\($0)/claude" }
            + (nvmBin.map { ["\($0)/claude"] } ?? [])
        let system = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        let ordered = [override].compactMap { $0 } + fromPath + local + bins + system
        return ordered.reduce(into: [String]()) { list, path in
            if !path.isEmpty, !list.contains(path) { list.append(path) }
        }
    }

    public static func locate(
        loginPath: String?, home: String, override: String?, configDir: String? = nil, nvmBin: String? = nil,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        candidates(loginPath: loginPath, home: home, override: override, configDir: configDir, nvmBin: nvmBin)
            .first(where: isExecutable)
    }

    /// `~/.nvm/versions/node/<newest>/bin`, comparing `vMAJOR.MINOR.PATCH` numerically.
    public static func newestNvmBin(home: String, listDirectory: (String) -> [String]) -> String? {
        let root = "\(home)/.nvm/versions/node"
        func key(_ name: String) -> [Int] {
            name.drop(while: { $0 == "v" }).split(separator: ".").map { Int($0) ?? 0 }
        }
        let newest = listDirectory(root).filter { $0.hasPrefix("v") }.max { lhs, rhs in
            key(lhs).lexicographicallyPrecedes(key(rhs))
        }
        return newest.map { "\(root)/\($0)/bin" }
    }

    public static func listDirectoryNames(_ path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }
}

public struct LoginShellInfo: Equatable, Sendable {
    public let path: String?
    public let configDir: String?
}

public enum LoginShell {
    static let marker = "__CTM_PATH__"
    static let configMarker = "__CTM_CFG__"

    /// `PATH` as the user's interactive login shell sets it (GUI apps get a minimal PATH).
    public static func path(runner: ProcessRunning, shell: String) async -> String? {
        await capture(runner: runner, shell: shell).path
    }

    /// `PATH` and `CLAUDE_CONFIG_DIR` from ONE login-shell call (the shell profile is where users export both).
    public static func capture(runner: ProcessRunning, shell: String) async -> LoginShellInfo {
        let script = "printf '\(marker)%s\(configMarker)%s' \"$PATH\" \"$CLAUDE_CONFIG_DIR\""
        guard let result = try? await runner.run(shell, ["-ilc", script], environment: nil, stdin: nil, timeout: 5),
              result.status == 0 else { return LoginShellInfo(path: nil, configDir: nil) }
        return parse(result.stdoutText)
    }

    static func parse(_ text: String) -> LoginShellInfo {
        guard let range = text.range(of: marker, options: .backwards) else { return LoginShellInfo(path: nil, configDir: nil) }
        let parts = text[range.upperBound...].components(separatedBy: configMarker)
        func clean(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        return LoginShellInfo(path: clean(parts.first), configDir: parts.count > 1 ? clean(parts[1]) : nil)
    }
}

public protocol ClaudeCLIControlling: Sendable {
    func authStatus() async throws -> AuthStatus
    func authLogin() async throws -> ProcessResult
    func authLogout() async throws -> ProcessResult
    /// Runs the keep-alive chosen by spike S2. Returns false when none is configured.
    func keepAlive() async throws -> Bool
    var keepAliveUsesBackend: Bool { get }
}

public enum ClaudeCLIError: Error, Equatable, Sendable {
    case unreadableStatus
}

public struct ClaudeCLI: ClaudeCLIControlling {
    let executable: String
    let environment: [String: String]
    let runner: ProcessRunning
    /// nil: no keep-alive is attempted. `live(...)` sets the S2 choice.
    let keepAliveArguments: [String]?
    public let keepAliveUsesBackend: Bool

    public init(
        executable: String, environment: [String: String], runner: ProcessRunning = SystemProcessRunner(),
        keepAliveArguments: [String]? = nil, keepAliveUsesBackend: Bool = false
    ) {
        self.executable = executable
        self.environment = environment
        self.runner = runner
        self.keepAliveArguments = keepAliveArguments
        self.keepAliveUsesBackend = keepAliveUsesBackend
    }

    /// The shipped CLI. Spike S2 (docs/endpoint-notes.md, 2026-11-20): `claude doctor` was the only command
    /// that refreshed an idle sign-in. It reaches Anthropic, so it counts against the request budget.
    public static func live(executable: String, environment: [String: String], runner: ProcessRunning = SystemProcessRunner()) -> ClaudeCLI {
        ClaudeCLI(executable: executable, environment: environment, runner: runner,
                  keepAliveArguments: ["doctor"], keepAliveUsesBackend: true)
    }

    public func authStatus() async throws -> AuthStatus {
        let result = try await runner.run(executable, ["auth", "status", "--json"], environment: environment, stdin: nil, timeout: 15)
        guard let status = AuthStatus.parse(result.stdout) else { throw ClaudeCLIError.unreadableStatus }
        return status
    }

    /// Opens Anthropic's sign-in in the browser. Up to 5 minutes; cancel the Task to stop it.
    public func authLogin() async throws -> ProcessResult {
        try await runner.run(executable, ["auth", "login", "--claudeai"], environment: environment, stdin: nil, timeout: 300)
    }

    public func authLogout() async throws -> ProcessResult {
        try await runner.run(executable, ["auth", "logout"], environment: environment, stdin: nil, timeout: 30)
    }

    public func keepAlive() async throws -> Bool {
        guard let keepAliveArguments else { return false }
        _ = try await runner.run(executable, keepAliveArguments, environment: environment, stdin: nil, timeout: 20)
        return true
    }
}

extension JSONValue {
    /// `auth status` may print a banner before the JSON; parse from the first `{`.
    static func parseLenient(_ data: Data) -> JSONValue? {
        if let value = JSONValue.parse(data) { return value }
        guard let open = data.firstIndex(of: UInt8(ascii: "{")) else { return nil }
        return JSONValue.parse(data[open...])
    }
}
