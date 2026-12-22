import Foundation

/// The plan is a label only. It never decides which meters exist.
public struct PlanBadge: Hashable, Sendable, Codable {
    public enum Family: String, Sendable, Codable {
        case free, pro, max, ultra, team, enterprise, unknown
    }

    public let label: String
    public let family: Family

    public init(label: String, family: Family) {
        self.label = label
        self.family = family
    }
}

/// Every place a plan hint can come from. All optional; any may be missing.
public struct PlanInputs: Sendable, Equatable {
    public var planDisplayName: String?          // ~/.claude.json oauthAccount.planDisplayName
    public var organizationType: String?         // oauthAccount.organizationType, e.g. "claude_max"
    public var organizationRateLimitTier: String? // e.g. "default_claude_max_20x"
    public var userRateLimitTier: String?
    public var subscriptionType: String?         // credential or `auth status`, e.g. "max"
    public var rateLimitTier: String?            // credential rateLimitTier or `auth status` planTier

    public init(
        planDisplayName: String? = nil, organizationType: String? = nil,
        organizationRateLimitTier: String? = nil, userRateLimitTier: String? = nil,
        subscriptionType: String? = nil, rateLimitTier: String? = nil
    ) {
        self.planDisplayName = planDisplayName
        self.organizationType = organizationType
        self.organizationRateLimitTier = organizationRateLimitTier
        self.userRateLimitTier = userRateLimitTier
        self.subscriptionType = subscriptionType
        self.rateLimitTier = rateLimitTier
    }
}

public enum PlanResolver {
    /// `planDisplayName` wins (Claude Code reports Ultra as "Max" elsewhere); tier mapping is the fallback.
    public static func resolve(_ inputs: PlanInputs) -> PlanBadge? {
        if let name = inputs.planDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            let family = family(fromName: name) ?? familyFromTiers(inputs) ?? .unknown
            return PlanBadge(label: name, family: family)
        }
        guard let family = familyFromTiers(inputs) else { return nil }
        return PlanBadge(label: defaultLabel(family), family: family)
    }

    static func family(fromName name: String) -> PlanBadge.Family? {
        let lower = name.lowercased()
        let order: [(String, PlanBadge.Family)] = [
            ("ultra", .ultra), ("enterprise", .enterprise), ("team", .team),
            ("max", .max), ("pro", .pro), ("free", .free),
        ]
        return order.first { lower.contains($0.0) }?.1
    }

    static func familyFromTiers(_ inputs: PlanInputs) -> PlanBadge.Family? {
        let tiers = [inputs.organizationRateLimitTier, inputs.userRateLimitTier, inputs.rateLimitTier]
            .compactMap { $0?.lowercased() }
        let kinds = [inputs.subscriptionType, inputs.organizationType].compactMap { $0?.lowercased() }
        let all = tiers + kinds
        if all.contains(where: { $0.contains("ultra") }) { return .ultra }
        if kinds.contains(where: { $0.contains("enterprise") }) { return .enterprise }
        if kinds.contains(where: { $0.contains("team") }) { return .team }
        if all.contains(where: { $0.contains("max") }) {
            return tiers.contains(where: { $0.contains("20x") }) ? .ultra : .max
        }
        if kinds.contains(where: { $0.contains("pro") }) { return .pro }
        if kinds.contains(where: { $0.contains("free") }) { return .free }
        return nil
    }

    static func defaultLabel(_ family: PlanBadge.Family) -> String {
        switch family {
        case .free: return "Free"
        case .pro: return "Pro"
        case .max: return "Max"
        case .ultra: return "Ultra"
        case .team: return "Team"
        case .enterprise: return "Enterprise"
        case .unknown: return "Claude"
        }
    }
}
