import Foundation
import TokenMonitorCore

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Ephemeral session: no cookies, no URL cache, nothing on disk.
public struct URLSessionTransport: HTTPTransport {
    let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UsageFetchError.transport("non-HTTP response") }
        return (data, http)
    }
}

/// P1: `GET /api/oauth/usage` with the user's own Claude Code token, in memory, per request.
public struct OAuthUsageSource: UsageSource {
    public let kind: SourceKind = .oauthUsage
    let transport: HTTPTransport
    let userAgent: String

    public init(transport: HTTPTransport = URLSessionTransport(), userAgent: String) {
        self.transport = transport
        self.userAgent = userAgent
    }

    public func fetch(accessToken: String?) async throws -> RawUsage {
        guard let accessToken else { throw UsageFetchError.transport("no token") }
        return try await send(UsageEndpoint.request(accessToken: accessToken, userAgent: userAgent), via: transport)
    }
}

/// `GET /api/oauth/organizations/{id}/prepaid/credits` with the same token and headers.
public struct OAuthCreditsSource: CreditsSource {
    let transport: HTTPTransport
    let userAgent: String

    public init(transport: HTTPTransport = URLSessionTransport(), userAgent: String) {
        self.transport = transport
        self.userAgent = userAgent
    }

    public func fetch(accessToken: String?, organizationId: String) async throws -> RawUsage {
        guard let accessToken else { throw UsageFetchError.transport("no token") }
        guard let url = UsageEndpoint.creditsURL(organizationId: organizationId) else {
            throw UsageFetchError.transport("bad organization id")
        }
        return try await send(UsageEndpoint.request(accessToken: accessToken, userAgent: userAgent, url: url, timeout: UsageEndpoint.creditsTimeout), via: transport)
    }
}

private func send(_ request: URLRequest, via transport: HTTPTransport) async throws -> RawUsage {
    do {
        let (data, response) = try await transport.send(request)
        return RawUsage(
            status: response.statusCode, body: data,
            retryAfter: response.value(forHTTPHeaderField: "Retry-After")
        )
    } catch let error as UsageFetchError {
        throw error
    } catch {
        throw UsageFetchError.from(error)
    }
}
