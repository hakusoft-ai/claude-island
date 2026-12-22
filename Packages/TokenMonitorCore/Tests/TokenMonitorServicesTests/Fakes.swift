import Foundation
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

let t0 = Fixtures.referenceNow

final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ start: Date = t0) { value = start }
    func now() -> Date { lock.withLock { value } }
    func advance(minutes: Double) { lock.withLock { value = value.addingTimeInterval(minutes * 60) } }
    func set(_ date: Date) { lock.withLock { value = date } }
}

/// Records every invocation; answers from a script keyed by the first argument(s).
final class FakeRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls: [(executable: String, arguments: [String], environment: [String: String]?)] = []
    var respond: @Sendable (String, [String]) -> ProcessResult

    init(respond: @escaping @Sendable (String, [String]) -> ProcessResult = { _, _ in ProcessResult(status: 0) }) {
        self.respond = respond
    }

    func run(_ executable: String, _ arguments: [String], environment: [String: String]?, stdin: Data?, timeout: TimeInterval) async throws -> ProcessResult {
        lock.withLock { calls.append((executable, arguments, environment)) }
        return respond(executable, arguments)
    }

    var callCount: Int { lock.withLock { calls.count } }
}

func credentialJSON(_ token: String, expiresAt: Date = t0.addingTimeInterval(3600)) -> Data {
    Data(#"{"claudeAiOauth":{"accessToken":"\#(token)","refreshToken":"r","expiresAt":\#(Int(expiresAt.timeIntervalSince1970 * 1000)),"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}"#.utf8)
}

final class FakeKeychain: KeychainReading, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data]
    private(set) var reads: [String] = []

    init(_ items: [String: Data] = [:]) { self.items = items }

    func set(_ service: String, _ data: Data?) { lock.withLock { items[service] = data } }
    var readCount: Int { lock.withLock { reads.count } }

    func readPassword(service: String) async throws -> Data? {
        lock.withLock {
            reads.append(service)
            return items[service]
        }
    }
}

struct FakeFiles: FileReading {
    let files: [String: Data]
    func read(_ path: String) -> Data? { files[path] }
}

let identityJSON = Data(#"{"oauthAccount":{"accountUuid":"11111111-2222-4333-8444-555555555555","emailAddress":"a@example.com","planDisplayName":"Ultra","organizationType":"claude_max","organizationUuid":"00000000-0000-4000-8000-0000000000aa"}}"#.utf8)

final class FakeCLI: ClaudeCLIControlling, @unchecked Sendable {
    private let lock = NSLock()
    var loggedIn: Bool
    var onKeepAlive: @Sendable () -> Void
    let keepAliveUsesBackend: Bool
    private(set) var keepAliveRuns = 0
    private(set) var statusCalls = 0
    let hasKeepAlive: Bool

    init(loggedIn: Bool = true, hasKeepAlive: Bool = true, usesBackend: Bool = false, onKeepAlive: @escaping @Sendable () -> Void = {}) {
        self.loggedIn = loggedIn
        self.hasKeepAlive = hasKeepAlive
        self.keepAliveUsesBackend = usesBackend
        self.onKeepAlive = onKeepAlive
    }

    func authStatus() async throws -> AuthStatus {
        lock.withLock {
            statusCalls += 1
            return AuthStatus(loggedIn: loggedIn, authMethod: "claude.ai", subscriptionType: "max", planTier: "max_20x")
        }
    }
    func authLogin() async throws -> ProcessResult { ProcessResult(status: 0) }
    func authLogout() async throws -> ProcessResult { ProcessResult(status: 0) }
    var throwsOnKeepAlive = false

    func keepAlive() async throws -> Bool {
        guard hasKeepAlive else { return false }
        if throwsOnKeepAlive {
            lock.withLock { keepAliveRuns += 1 }
            throw ClaudeCLIError.unreadableStatus
        }
        lock.withLock { keepAliveRuns += 1 }
        onKeepAlive()
        return true
    }
}

/// Scripted source that records the tokens it was called with.
final class ScriptedSource: UsageSource, @unchecked Sendable {
    let kind: SourceKind = .oauthUsage
    private let lock = NSLock()
    private var script: [Result<RawUsage, UsageFetchError>]
    private(set) var tokens: [String?] = []
    let delay: Duration?

    init(_ script: [Result<RawUsage, UsageFetchError>], delay: Duration? = nil) {
        self.script = script
        self.delay = delay
    }

    static func body(_ name: String, status: Int = 200, retryAfter: String? = nil) -> Result<RawUsage, UsageFetchError> {
        .success(RawUsage(status: status, body: Fixtures.data(name) ?? Data(), retryAfter: retryAfter))
    }

    var callCount: Int { lock.withLock { tokens.count } }

    func fetch(accessToken: String?) async throws -> RawUsage {
        if let delay { try? await Task.sleep(for: delay) }
        let next: Result<RawUsage, UsageFetchError> = lock.withLock {
            tokens.append(accessToken)
            return script.count > 1 ? script.removeFirst() : script[0]
        }
        return try next.get()
    }
}

/// Scripted credits source: records calls, answers or throws as scripted.
final class ScriptedCreditsSource: CreditsSource, @unchecked Sendable {
    private let lock = NSLock()
    private let response: Result<RawUsage, UsageFetchError>
    private(set) var organizationIds: [String] = []

    init(_ response: Result<RawUsage, UsageFetchError>) { self.response = response }

    static func balance(remaining: Int = 9125, granted: Int = 10_000) -> ScriptedCreditsSource {
        let body = #"{"amount":\#(remaining),"currency":"USD","balance":{"credits":{"amount_minor":\#(remaining),"exponent":2}},"tranches":[{"granted_amount_minor_units":\#(granted)}]}"#
        return ScriptedCreditsSource(.success(RawUsage(status: 200, body: Data(body.utf8))))
    }

    var callCount: Int { lock.withLock { organizationIds.count } }

    func fetch(accessToken: String?, organizationId: String) async throws -> RawUsage {
        lock.withLock { organizationIds.append(organizationId) }
        return try response.get()
    }
}

/// Everything a FetchCycle / UsageStore test needs, wired with fakes.
struct Rig {
    let clock = MutableClock()
    let keychain: FakeKeychain
    let cli: FakeCLI?
    let source: ScriptedSource
    let provider: CredentialProvider
    let cycle: FetchCycle

    init(token: String? = "tok-1", expiresAt: Date = t0.addingTimeInterval(3600), cli: FakeCLI? = FakeCLI(),
         script: [Result<RawUsage, UsageFetchError>], delay: Duration? = nil,
         credits: CreditsSource? = nil, identity: Data = identityJSON) {
        keychain = FakeKeychain(token.map { ["Claude Code-credentials": credentialJSON($0, expiresAt: expiresAt)] } ?? [:])
        self.cli = cli
        source = ScriptedSource(script, delay: delay)
        let clock = self.clock
        provider = CredentialProvider(
            keychain: keychain, files: FakeFiles(files: ["/home/u/.claude.json": identity]), env: [:], home: "/home/u",
            now: { clock.now() }
        )
        cycle = FetchCycle(credentials: provider, source: source, cli: cli, creditsSource: credits, now: { clock.now() })
    }

    func rotate(to token: String, expiresAt: Date = t0.addingTimeInterval(3600)) {
        keychain.set("Claude Code-credentials", credentialJSON(token, expiresAt: expiresAt))
    }

    func run(_ trigger: RefreshTrigger = .scheduled, budget: RequestBudget = RequestBudget(), block: GateBlock? = nil,
             lastKeepAlive: Date? = nil) async -> FetchCycle.Result {
        await cycle.run(trigger, context: .init(budget: budget, block: block, lastKeepAliveAt: lastKeepAlive))
    }

    @MainActor
    func store(state: StateStoring = InMemoryStateStore(), initialPhase: UsagePhase? = nil) -> UsageStore {
        let clock = self.clock
        return UsageStore(cycle: cycle, credentials: provider, state: state, initialPhase: initialPhase, now: { clock.now() })
    }
}

final class FakeSleeper: Sleeper, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var deadlines: [Date] = []
    let clock: MutableClock
    let limit: Int

    init(clock: MutableClock, limit: Int) {
        self.clock = clock
        self.limit = limit
    }

    func sleep(until deadline: Date) async throws {
        let count = lock.withLock { () -> Int in
            deadlines.append(deadline)
            return deadlines.count
        }
        guard count <= limit else { throw CancellationError() }
        clock.set(deadline)
    }

    var recorded: [Date] { lock.withLock { deadlines } }
}

func tempDir(_ name: String = #function) -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("ctm-tests-\(UUID().uuidString.prefix(8))-\(name.filter(\.isLetter).prefix(20))")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
