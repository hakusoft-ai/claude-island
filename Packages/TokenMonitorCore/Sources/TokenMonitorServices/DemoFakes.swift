import Foundation
import TokenMonitorCore
import TokenMonitorFixtures

/// Fakes used by `--fixture` demo mode (and reused by the scenario tests that prove it).
/// They never touch the Keychain, the network or the real `claude`.

public final class DemoClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    public init(_ start: Date = Fixtures.referenceNow) { current = start }

    public func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func set(_ date: Date) {
        lock.lock()
        current = date
        lock.unlock()
    }
}

/// A fake Keychain whose token can be rotated or removed.
public final class DemoKeychain: KeychainReading, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var expiresAt: Date

    public init(token: String? = "demo-token-1", expiresAt: Date = Fixtures.referenceNow.addingTimeInterval(86_400)) {
        self.token = token
        self.expiresAt = expiresAt
    }

    public func set(token: String?, expiresAt: Date? = nil) {
        lock.lock()
        self.token = token
        if let expiresAt { self.expiresAt = expiresAt }
        lock.unlock()
    }

    public func readPassword(service: String) async throws -> Data? {
        let (token, expiresAt) = lock.withLock { (self.token, self.expiresAt) }
        guard let token else { return nil }
        let ms = Int(expiresAt.timeIntervalSince1970 * 1000)
        return Data(#"{"claudeAiOauth":{"accessToken":"\#(token)","refreshToken":"demo-r","expiresAt":\#(ms),"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}"#.utf8)
    }
}

/// Serves `.claude.json` for a chosen account.
public final class DemoFiles: FileReading, @unchecked Sendable {
    private let lock = NSLock()
    private var account: (id: String, email: String, plan: String)?

    public init(account: (id: String, email: String, plan: String)? = DemoFiles.accountA) {
        self.account = account
    }

    public static let accountA = (id: "00000000-0000-4000-8000-00000000000a", email: "maya@northwind.studio", plan: "Max")
    public static let accountB = (id: "00000000-0000-4000-8000-00000000000b", email: "j.rivera@northwind.studio", plan: "Max")

    /// The same demo account with the plan a scenario represents (the badge reads it).
    public static func account(_ base: (id: String, email: String, plan: String), plan: String) -> (id: String, email: String, plan: String) {
        (base.id, base.email, plan)
    }

    public func set(account: (id: String, email: String, plan: String)?) {
        lock.lock()
        self.account = account
        lock.unlock()
    }

    public func read(_ path: String) -> Data? {
        guard path.hasSuffix(".claude.json") else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let account else { return nil }
        return Data(#"{"oauthAccount":{"accountUuid":"\#(account.id)","emailAddress":"\#(account.email)","planDisplayName":"\#(account.plan)","organizationUuid":"00000000-0000-4000-8000-0000000000aa"}}"#.utf8)
    }
}

public final class DemoCLI: ClaudeCLIControlling, @unchecked Sendable {
    public enum Mode: Sendable { case missing, signedOut, signedIn }
    private let lock = NSLock()
    private var mode: Mode
    public let keepAliveUsesBackend = false

    public init(mode: Mode) { self.mode = mode }

    public func set(_ mode: Mode) {
        lock.lock()
        self.mode = mode
        lock.unlock()
    }

    private var currentMode: Mode { lock.withLock { mode } }

    public func authStatus() async throws -> AuthStatus {
        switch currentMode {
        case .missing: throw ClaudeCLIError.unreadableStatus
        case .signedOut: return AuthStatus(loggedIn: false, authMethod: nil, subscriptionType: nil, planTier: nil)
        case .signedIn: return AuthStatus(loggedIn: true, authMethod: "claude.ai", subscriptionType: "max", planTier: "max_20x")
        }
    }

    public func authLogin() async throws -> ProcessResult { ProcessResult(status: 0) }
    public func authLogout() async throws -> ProcessResult { ProcessResult(status: 0) }
    public func keepAlive() async throws -> Bool { false }
}

public final class InMemoryStateStore: StateStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var device = DeviceState()
    private var accounts: [String: AccountState] = [:]
    private var last: String?

    public init(device: DeviceState = DeviceState()) { self.device = device }

    public func loadDevice() -> DeviceState { lock.withLock { device } }
    public func saveDevice(_ state: DeviceState) { lock.withLock { device = state } }
    public func loadAccount(_ accountId: String) -> AccountState { lock.withLock { accounts[accountId] ?? AccountState() } }
    public func lastAccountId() -> String? { lock.withLock { last } }

    public func saveAccount(_ state: AccountState, accountId: String) {
        lock.withLock {
            accounts[accountId] = state
            last = accountId
        }
    }
}
