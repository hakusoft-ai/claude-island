import Foundation
import TokenMonitorCore

/// What a source returns: status, body and `Retry-After`. Interpretation happens in `FetchCycle`.
public struct RawUsage: Sendable, Equatable {
    public let status: Int
    public let body: Data
    public let retryAfter: String?

    public init(status: Int, body: Data, retryAfter: String? = nil) {
        self.status = status
        self.body = body
        self.retryAfter = retryAfter
    }
}

public enum UsageFetchError: Error, Equatable, Sendable {
    case offline
    case timeout
    case transport(String)

    public static func from(_ error: Error) -> UsageFetchError {
        guard let urlError = error as? URLError else { return .transport(String(describing: type(of: error))) }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed,
             .cannotConnectToHost, .dataNotAllowed, .internationalRoamingOff:
            return .offline
        case .timedOut:
            return .timeout
        default:
            return .transport("URLError \(urlError.code.rawValue)")
        }
    }
}

/// Sources stay swappable (P1 OAuth, P2 CLI later, fixtures). A 429 never switches source.
public protocol UsageSource: Sendable {
    var kind: SourceKind { get }
    func fetch(accessToken: String?) async throws -> RawUsage
}

/// The one definition of the request; `docs/endpoint-notes.md` mirrors it.
public enum UsageEndpoint {
    public static let url = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    public static let betaHeader = "oauth-2025-04-20"

    public static func userAgent(version: String) -> String {
        "ClaudeIsland/\(version)"
    }

    /// `GET /api/oauth/organizations/{id}/prepaid/credits`: same token and headers as the usage request.
    /// nil unless the id is hex digits and dashes (it comes from a file on disk and goes into a path).
    public static func creditsURL(organizationId: String) -> URL? {
        guard !organizationId.isEmpty, organizationId.allSatisfy({ $0.isHexDigit || $0 == "-" }),
              let id = organizationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://api.anthropic.com/api/oauth/organizations/\(id)/prepaid/credits")
    }

    /// The balance is a nice-to-have that runs after the usage fetch, so it gets a shorter leash than the usage request.
    public static let creditsTimeout: TimeInterval = 8

    public static func request(accessToken: String, userAgent: String, url: URL = url, timeout: TimeInterval = 20) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }
}

/// The prepaid balance, fetched best-effort beside the usage request (`FetchCycle` never lets it
/// change a cycle's outcome).
public protocol CreditsSource: Sendable {
    func fetch(accessToken: String?, organizationId: String) async throws -> RawUsage
}
