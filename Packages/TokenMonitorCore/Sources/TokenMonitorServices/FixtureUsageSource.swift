import Foundation
import TokenMonitorCore
import TokenMonitorFixtures

/// One scripted response. `.offline` and `.hang` simulate transport conditions.
public enum FixtureStep: Sendable, Equatable {
    case body(String, status: Int = 200, retryAfter: String? = nil)
    case offline
    case hang

    /// Status and Retry-After implied by the fixture's name (`forbidden_403`, `throttled_429_retry0`).
    public static func named(_ name: String) -> FixtureStep {
        switch name {
        case "forbidden_403": return .body(name, status: 403)
        case "unauthorized_401": return .body(name, status: 401)
        case "throttled_429_retry0": return .body(name, status: 429, retryAfter: "0")
        default: return .body(name)
        }
    }
}

/// Drives tests, the `--fixture <name>` launch argument and demo mode. Steps are served in order;
/// the last one repeats.
public actor FixtureUsageSource: UsageSource {
    public nonisolated let kind: SourceKind = .fixture
    private let steps: [FixtureStep]
    private var index = 0
    public private(set) var receivedTokens: [String?] = []

    public init(steps: [FixtureStep]) {
        self.steps = steps.isEmpty ? [.body("empty_account")] : steps
    }

    public init(name: String) {
        self.init(steps: [FixtureStep.named(name)])
    }

    public func fetch(accessToken: String?) async throws -> RawUsage {
        receivedTokens.append(accessToken)
        let step = steps[min(index, steps.count - 1)]
        index += 1
        switch step {
        case .offline:
            throw UsageFetchError.offline
        case .hang:
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        case .body(let name, let status, let retryAfter):
            return RawUsage(status: status, body: Fixtures.data(name) ?? Data(), retryAfter: retryAfter)
        }
    }

    public var callCount: Int { index }
}

/// Serves the demo scenario's prepaid balance in the real endpoint's shape, one tranche granting `grantedMinor`.
public struct FixtureCreditsSource: CreditsSource {
    let balance: CreditBalance

    public init(balance: CreditBalance) {
        self.balance = balance
    }

    public func fetch(accessToken: String?, organizationId: String) async throws -> RawUsage {
        let granted = balance.grantedMinor.map { #"[{"remaining_amount_minor_units":\#(balance.remainingMinor),"granted_amount_minor_units":\#($0)}]"# } ?? "[]"
        let body = #"{"amount":\#(balance.remainingMinor),"currency":"\#(balance.currency)","balance":{"credits":{"amount_minor":\#(balance.remainingMinor),"exponent":\#(balance.exponent)}},"tranches":\#(granted),"promo_tranches":[]}"#
        return RawUsage(status: 200, body: Data(body.utf8))
    }
}
