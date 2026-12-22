import Foundation

/// Who is signed in, from `${CLAUDE_CONFIG_DIR:-~}/.claude.json` `oauthAccount`.
/// `accountId` comes ONLY from `accountUuid` (`claude auth status` has no UUID).
public struct ClaudeIdentity: Sendable, Equatable, Codable {
    public let accountId: String?
    public let email: String?
    public let planDisplayName: String?
    public let organizationType: String?
    public let organizationRateLimitTier: String?
    public let userRateLimitTier: String?
    /// `oauthAccount.organizationUuid`: the path component of the prepaid-credits request.
    public let organizationId: String?

    public init(
        accountId: String?, email: String?, planDisplayName: String? = nil,
        organizationType: String? = nil, organizationRateLimitTier: String? = nil,
        userRateLimitTier: String? = nil, organizationId: String? = nil
    ) {
        self.accountId = accountId
        self.email = email
        self.planDisplayName = planDisplayName
        self.organizationType = organizationType
        self.organizationRateLimitTier = organizationRateLimitTier
        self.userRateLimitTier = userRateLimitTier
        self.organizationId = organizationId
    }

    public func planInputs(credential: ClaudeCredential?) -> PlanInputs {
        PlanInputs(
            planDisplayName: planDisplayName,
            organizationType: organizationType,
            organizationRateLimitTier: organizationRateLimitTier,
            userRateLimitTier: userRateLimitTier,
            subscriptionType: credential?.subscriptionType,
            rateLimitTier: credential?.rateLimitTier
        )
    }
}

public enum IdentityParser {
    public static func parse(_ data: Data) -> ClaudeIdentity? {
        guard let account = JSONValue.parse(data)?["oauthAccount"], account.object != nil else { return nil }
        let uuid = account["accountUuid"]?.string?.trimmingCharacters(in: .whitespaces)
        let org = account["organizationUuid"]?.string?.trimmingCharacters(in: .whitespaces)
        return ClaudeIdentity(
            accountId: (uuid?.isEmpty ?? true) ? nil : uuid,
            email: account["emailAddress"]?.string,
            planDisplayName: account["planDisplayName"]?.string,
            organizationType: account["organizationType"]?.string,
            organizationRateLimitTier: account["organizationRateLimitTier"]?.string,
            userRateLimitTier: account["userRateLimitTier"]?.string,
            organizationId: (org?.isEmpty ?? true) ? nil : org
        )
    }

    /// `~` and `~/x` become absolute; anything else is unchanged.
    public static func expandTilde(_ path: String) -> String {
        path.hasPrefix("~") ? (path as NSString).expandingTildeInPath : path
    }

    /// `$CLAUDE_CONFIG_DIR/.claude.json`, else `~/.claude.json` (verified location on this Mac).
    public static func claudeJSONPath(env: [String: String], home: String) -> String {
        if let dir = env[ConfigDirHash.envKey], !dir.isEmpty {
            return (expandTilde(dir) as NSString).appendingPathComponent(".claude.json")
        }
        return (home as NSString).appendingPathComponent(".claude.json")
    }

    /// `$CLAUDE_CONFIG_DIR`, else `~/.claude`.
    public static func configDir(env: [String: String], home: String) -> String {
        if let dir = env[ConfigDirHash.envKey], !dir.isEmpty { return expandTilde(dir) }
        return (home as NSString).appendingPathComponent(".claude")
    }
}
