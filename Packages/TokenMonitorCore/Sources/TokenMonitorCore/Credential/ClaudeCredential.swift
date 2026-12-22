import CryptoKit
import Foundation

/// Claude Code's OAuth credential, read in memory for one request. Never stored, never written,
/// never printed: `description` is redacted and the refresh token is not retained at all.
public struct ClaudeCredential: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let accessToken: String
    public let hasRefreshToken: Bool
    public let expiresAt: Date?
    public let scopes: [String]
    public let subscriptionType: String?
    public let rateLimitTier: String?

    public init(
        accessToken: String, hasRefreshToken: Bool, expiresAt: Date?, scopes: [String],
        subscriptionType: String?, rateLimitTier: String?
    ) {
        self.accessToken = accessToken
        self.hasRefreshToken = hasRefreshToken
        self.expiresAt = expiresAt
        self.scopes = scopes
        self.subscriptionType = subscriptionType
        self.rateLimitTier = rateLimitTier
    }

    /// Expiry comes only from the credential's own `expiresAt` (`auth status` reports null).
    public func isExpired(now: Date, skew: TimeInterval = 60) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSince(now) <= skew
    }

    /// Short one-way hash used only in memory to notice that Claude Code rotated the token.
    public var fingerprint: String {
        let digest = SHA256.hash(data: Data(accessToken.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public var description: String {
        "ClaudeCredential(token: <redacted>, expiresAt: \(expiresAt.map { "\($0)" } ?? "nil"))"
    }

    public var debugDescription: String { description }
}

public enum CredentialDecodeError: Error, Equatable, Sendable {
    case empty
    case notJSON
    case missingOAuth
    case missingAccessToken
}

/// Decodes `security -w` output or `.credentials.json`: compact JSON, pretty JSON, or hex
/// (macOS 26 prints hex when the payload has non-printable bytes; S0 records macOS 27).
public enum CredentialDecoder {
    public static func decode(_ raw: Data) throws -> ClaudeCredential {
        let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CredentialDecodeError.empty }
        let jsonData = text.hasPrefix("{") ? Data(text.utf8) : (unwrapHex(text) ?? Data(text.utf8))
        guard let root = JSONValue.parse(jsonData) ?? JSONValue.parse(sliceBraces(jsonData)) else {
            throw CredentialDecodeError.notJSON
        }
        guard let oauth = root["claudeAiOauth"], oauth.object != nil else {
            throw CredentialDecodeError.missingOAuth
        }
        guard let token = oauth["accessToken"]?.string, !token.isEmpty else {
            throw CredentialDecodeError.missingAccessToken
        }
        let scopes = oauth["scopes"]?.array?.compactMap(\.string) ?? []
        return ClaudeCredential(
            accessToken: token,
            hasRefreshToken: !(oauth["refreshToken"]?.string ?? "").isEmpty,
            expiresAt: LenientDate.parse(oauth["expiresAt"]),
            scopes: scopes,
            subscriptionType: oauth["subscriptionType"]?.string,
            rateLimitTier: oauth["rateLimitTier"]?.string
        )
    }

    /// Hex text (even length, hex digits only) to bytes; nil otherwise.
    static func unwrapHex(_ text: String) -> Data? {
        let hex = text.hasPrefix("0x") ? String(text.dropFirst(2)) : text
        guard hex.count.isMultiple(of: 2), hex.allSatisfy(\.isHexDigit) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return Data(bytes)
    }

    /// Hex payloads may carry stray bytes around the JSON object.
    static func sliceBraces(_ data: Data) -> Data {
        guard let open = data.firstIndex(of: UInt8(ascii: "{")),
              let close = data.lastIndex(of: UInt8(ascii: "}")), open < close else { return data }
        return data[open...close]
    }
}
