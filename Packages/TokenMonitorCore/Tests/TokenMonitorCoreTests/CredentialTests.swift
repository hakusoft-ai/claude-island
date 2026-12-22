import Foundation
import Testing
@testable import TokenMonitorCore

@Suite("Credential decode, config-dir hash, identity")
struct CredentialTests {
    static let compact = #"{"claudeAiOauth":{"accessToken":"tok-AAA","refreshToken":"r-1","expiresAt":1795128360000,"scopes":["user:inference","user:profile"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}"#

    static func hex(_ text: String) -> String {
        Array(text.utf8).map { String(format: "%02x", $0) }.joined()
    }

    @Test func compactJSON() throws {
        let credential = try CredentialDecoder.decode(Data(Self.compact.utf8))
        #expect(credential.accessToken == "tok-AAA")
        #expect(credential.hasRefreshToken)
        #expect(credential.expiresAt == Date(timeIntervalSince1970: 1_795_128_360))  // ms -> s
        #expect(credential.scopes == ["user:inference", "user:profile"])
        #expect(credential.subscriptionType == "max")
        #expect(credential.rateLimitTier == "default_claude_max_20x")
    }

    @Test func prettyJSONWithTrailingNewline() throws {
        let pretty = """
        {
          "claudeAiOauth" : {
            "accessToken" : "tok-BBB",
            "expiresAt" : 1795128360000
          }
        }

        """
        let credential = try CredentialDecoder.decode(Data(pretty.utf8))
        #expect(credential.accessToken == "tok-BBB")
        #expect(!credential.hasRefreshToken)
    }

    @Test func hexEncodedAsMacOS26PrintsIt() throws {
        let credential = try CredentialDecoder.decode(Data((Self.hex(Self.compact) + "\n").utf8))
        #expect(credential.accessToken == "tok-AAA")
    }

    @Test func hexWithStrayBytesAroundTheObject() throws {
        let noisy = "07" + Self.hex(Self.compact) + "00"
        let credential = try CredentialDecoder.decode(Data(noisy.utf8))
        #expect(credential.accessToken == "tok-AAA")
    }

    @Test(arguments: [
        ("", CredentialDecodeError.empty),
        ("not json", .notJSON),
        (#"{"other":{}}"#, .missingOAuth),
        (#"{"claudeAiOauth":{"accessToken":""}}"#, .missingAccessToken),
    ])
    func failures(raw: String, expected: CredentialDecodeError) {
        #expect(throws: expected) { try CredentialDecoder.decode(Data(raw.utf8)) }
    }

    @Test func descriptionNeverContainsTheToken() throws {
        let credential = try CredentialDecoder.decode(Data(Self.compact.utf8))
        #expect(!"\(credential)".contains("tok-AAA"))
        #expect(!String(reflecting: credential).contains("tok-AAA"))
        #expect(!credential.fingerprint.contains("tok"))
        #expect(credential.fingerprint.count == 12)
    }

    @Test func expiryUsesSkew() throws {
        let credential = try CredentialDecoder.decode(Data(Self.compact.utf8))
        let expires = Date(timeIntervalSince1970: 1_795_128_360)
        #expect(!credential.isExpired(now: expires.addingTimeInterval(-61)))
        #expect(credential.isExpired(now: expires.addingTimeInterval(-59)))
    }

    @Test func fingerprintChangesWhenTokenRotates() throws {
        let one = try CredentialDecoder.decode(Data(Self.compact.utf8))
        let two = try CredentialDecoder.decode(Data(Self.compact.replacingOccurrences(of: "tok-AAA", with: "tok-ZZZ").utf8))
        #expect(one.fingerprint != two.fingerprint)
    }

    // Golden values computed independently with `printf %s <path> | shasum -a 256 | cut -c1-8`.
    @Test(arguments: [
        ("/Users/test/.claude-work", "Claude Code-credentials-03abf0ee"),
        ("/Users/test/.claude-work/", "Claude Code-credentials-8bd6f0f5"),
        ("/tmp/ctm-s2", "Claude Code-credentials-67940a75"),
        ("/private/tmp/ctm-s2", "Claude Code-credentials-88ba321a"),
    ])
    func serviceNameGolden(path: String, service: String) {
        #expect(ConfigDirHash.service(forConfigDir: path) == service)
    }

    @Test func defaultDirUsesBaseService() {
        #expect(ConfigDirHash.candidateServices(env: [:]) == ["Claude Code-credentials"])
        #expect(ConfigDirHash.candidateServices(env: ["CLAUDE_CONFIG_DIR": ""]) == ["Claude Code-credentials"])
    }

    @Test func rawSpellingFirstThenCanonical() {
        let env = ["CLAUDE_CONFIG_DIR": "/tmp/ctm-s2"]
        let names = ConfigDirHash.candidateServices(env: env) { _ in "/private/tmp/ctm-s2" }
        #expect(names == ["Claude Code-credentials-67940a75", "Claude Code-credentials-88ba321a"])
    }

    @Test func canonicalEqualToRawIsNotDuplicated() {
        let env = ["CLAUDE_CONFIG_DIR": "/Users/test/.claude-work"]
        let names = ConfigDirHash.candidateServices(env: env) { $0 }
        #expect(names == ["Claude Code-credentials-03abf0ee"])
    }

    @Test func canonicalPathDropsTrailingSlashDotsAndResolvesSymlinks() {
        #expect(ConfigDirHash.canonicalPath("/usr/./bin/") == "/usr/bin")
        // /tmp is a symlink to /private/tmp on every macOS; the leaf need not exist yet.
        #expect(ConfigDirHash.canonicalPath("/tmp/ctm-does-not-exist/x") == "/private/tmp/ctm-does-not-exist/x")
    }

    @Test func identityFromClaudeJSON() throws {
        let body = #"{"numStartups":3,"oauthAccount":{"accountUuid":"0f6a2c1e-1111-4222-8333-944455556666","emailAddress":"a@example.com","planDisplayName":"Ultra","organizationType":"claude_max","organizationRateLimitTier":"default_claude_max_20x","userRateLimitTier":null}}"#
        let identity = try #require(IdentityParser.parse(Data(body.utf8)))
        #expect(identity.accountId == "0f6a2c1e-1111-4222-8333-944455556666")
        #expect(identity.email == "a@example.com")
        #expect(identity.planDisplayName == "Ultra")
        #expect(identity.userRateLimitTier == nil)
    }

    @Test func identityWithoutUuidHasNoAccountId() throws {
        let identity = try #require(IdentityParser.parse(Data(#"{"oauthAccount":{"emailAddress":"a@example.com","accountUuid":""}}"#.utf8)))
        #expect(identity.accountId == nil)
        #expect(IdentityParser.parse(Data(#"{"projects":{}}"#.utf8)) == nil)
    }

    @Test func identityAndConfigPaths() {
        #expect(IdentityParser.claudeJSONPath(env: [:], home: "/Users/u") == "/Users/u/.claude.json")
        #expect(IdentityParser.claudeJSONPath(env: ["CLAUDE_CONFIG_DIR": "/x/cfg"], home: "/Users/u") == "/x/cfg/.claude.json")
        #expect(IdentityParser.configDir(env: [:], home: "/Users/u") == "/Users/u/.claude")
        #expect(IdentityParser.configDir(env: ["CLAUDE_CONFIG_DIR": "/x/cfg"], home: "/Users/u") == "/x/cfg")
    }
}

@Suite("Plan badge")
struct PlanBadgeTests {
    @Test(arguments: [
        // Ultra with planDisplayName (this Mac), and without it (tier mapping fallback)
        (PlanInputs(planDisplayName: "Ultra", organizationType: "claude_max", subscriptionType: "max"), "Ultra", PlanBadge.Family.ultra),
        (PlanInputs(organizationRateLimitTier: "default_claude_max_20x", subscriptionType: "max"), "Ultra", .ultra),
        (PlanInputs(subscriptionType: "max", rateLimitTier: "max_20x"), "Ultra", .ultra),
        (PlanInputs(subscriptionType: "max", rateLimitTier: "default_claude_max_5x"), "Max", .max),
        (PlanInputs(organizationType: "claude_max"), "Max", .max),
        (PlanInputs(subscriptionType: "pro"), "Pro", .pro),
        (PlanInputs(organizationType: "claude_team"), "Team", .team),
        (PlanInputs(organizationType: "claude_enterprise"), "Enterprise", .enterprise),
        (PlanInputs(planDisplayName: "Max (5x)"), "Max (5x)", .max),
        (PlanInputs(planDisplayName: "  Mystery Plan "), "Mystery Plan", .unknown),
    ])
    func resolves(inputs: PlanInputs, label: String, family: PlanBadge.Family) throws {
        let badge = try #require(PlanResolver.resolve(inputs))
        #expect(badge.label == label)
        #expect(badge.family == family)
    }

    @Test func nothingKnownGivesNoBadge() {
        #expect(PlanResolver.resolve(PlanInputs()) == nil)
        #expect(PlanResolver.resolve(PlanInputs(planDisplayName: "  ", subscriptionType: "zzz")) == nil)
    }
}
