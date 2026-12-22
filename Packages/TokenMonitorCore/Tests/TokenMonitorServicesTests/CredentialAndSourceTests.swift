import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@Suite("CredentialProvider")
struct CredentialProviderTests {
    static func provider(_ keychain: FakeKeychain, files: [String: Data] = [:], env: [String: String] = [:], clock: MutableClock) -> CredentialProvider {
        CredentialProvider(keychain: keychain, files: FakeFiles(files: files), env: env, home: "/home/u", now: { clock.now() })
    }

    @Test func keychainFirstWithIdentity() async throws {
        let clock = MutableClock()
        let keychain = FakeKeychain(["Claude Code-credentials": credentialJSON("tok-1")])
        let bundle = try #require(await Self.provider(keychain, files: ["/home/u/.claude.json": identityJSON], clock: clock).current())
        #expect(bundle.credential.accessToken == "tok-1")
        #expect(bundle.identity?.accountId == "11111111-2222-4333-8444-555555555555")
        #expect(bundle.origin == "Claude Code-credentials")
    }

    @Test func customConfigDirTriesRawThenCanonicalThenFile() async throws {
        let clock = MutableClock()
        let keychain = FakeKeychain()
        let env = ["CLAUDE_CONFIG_DIR": "/tmp/ctm-s2"]
        let provider = Self.provider(keychain, files: ["/tmp/ctm-s2/.credentials.json": credentialJSON("from-file")], env: env, clock: clock)
        let bundle = try #require(await provider.current())
        #expect(keychain.reads.first == "Claude Code-credentials-67940a75")      // raw spelling first
        #expect(keychain.reads.contains("Claude Code-credentials-88ba321a"))    // canonical /private/tmp next
        #expect(bundle.origin == "file")
        #expect(bundle.credential.accessToken == "from-file")
    }

    @Test func cacheIsAtMostFiveMinutesAndInvalidateDropsIt() async {
        let clock = MutableClock()
        let keychain = FakeKeychain(["Claude Code-credentials": credentialJSON("tok-1")])
        let provider = Self.provider(keychain, clock: clock)
        _ = await provider.current()
        clock.advance(minutes: 4.9)
        _ = await provider.current()
        #expect(keychain.readCount == 1)
        clock.advance(minutes: 0.2)
        _ = await provider.current()
        #expect(keychain.readCount == 2)
        await provider.invalidate()
        _ = await provider.current()
        #expect(keychain.readCount == 3)
    }

    @Test func tokenRotatedMidCacheIsSeenAfterInvalidate() async {
        let clock = MutableClock()
        let keychain = FakeKeychain(["Claude Code-credentials": credentialJSON("tok-1")])
        let provider = Self.provider(keychain, clock: clock)
        #expect(await provider.current()?.credential.accessToken == "tok-1")
        keychain.set("Claude Code-credentials", credentialJSON("tok-2"))
        #expect(await provider.current()?.credential.accessToken == "tok-1")  // cached
        await provider.invalidate()
        #expect(await provider.current()?.credential.accessToken == "tok-2")
    }

    @Test func hexKeychainOutputAndNothingFound() async {
        let clock = MutableClock()
        let hex = credentialJSON("tok-hex").map { String(format: "%02x", $0) }.joined() + "\n"
        let provider = Self.provider(FakeKeychain(["Claude Code-credentials": Data(hex.utf8)]), clock: clock)
        #expect(await provider.current()?.credential.accessToken == "tok-hex")
        #expect(await Self.provider(FakeKeychain(), clock: clock).current() == nil)
    }
}

final class RecordingTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    let result: Result<(Int, [String: String]), URLError>

    init(_ result: Result<(Int, [String: String]), URLError>) { self.result = result }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let (status, headers) = try result.get()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (Data("{}".utf8), response)
    }
}

@Suite("OAuthUsageSource")
struct OAuthUsageSourceTests {
    @Test func exactRequest() async throws {
        let transport = RecordingTransport(.success((200, [:])))
        _ = try await OAuthUsageSource(transport: transport, userAgent: "ClaudeIsland/0.1.0").fetch(accessToken: "tok-1")
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/api/oauth/usage")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok-1")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "ClaudeIsland/0.1.0")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(!request.httpShouldHandleCookies)
        #expect(request.url?.query == nil)  // no cedar_ember
        #expect(UsageEndpoint.userAgent(version: "1.2") == "ClaudeIsland/1.2")
    }

    @Test func statusAndRetryAfterPassThrough() async throws {
        let transport = RecordingTransport(.success((429, ["Retry-After": "0"])))
        let raw = try await OAuthUsageSource(transport: transport, userAgent: "x").fetch(accessToken: "t")
        #expect(raw.status == 429)
        #expect(raw.retryAfter == "0")
    }

    @Test(arguments: [
        (URLError.Code.notConnectedToInternet, UsageFetchError.offline),
        (.networkConnectionLost, .offline),
        (.timedOut, .timeout),
        (.badServerResponse, .transport("URLError \(URLError.Code.badServerResponse.rawValue)")),
    ])
    func transportErrorsMap(code: URLError.Code, expected: UsageFetchError) async {
        let source = OAuthUsageSource(transport: RecordingTransport(.failure(URLError(code))), userAgent: "x")
        await #expect(throws: expected) { try await source.fetch(accessToken: "t") }
    }

    @Test func noTokenNoRequest() async {
        let transport = RecordingTransport(.success((200, [:])))
        await #expect(throws: UsageFetchError.self) { try await OAuthUsageSource(transport: transport, userAgent: "x").fetch(accessToken: nil) }
        #expect(transport.requests.isEmpty)
    }
}
