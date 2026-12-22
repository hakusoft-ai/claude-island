import Foundation
import TokenMonitorCore

public protocol FileReading: Sendable {
    func read(_ path: String) -> Data?
}

public struct DiskFileReader: FileReading {
    public init() {}
    public func read(_ path: String) -> Data? { FileManager.default.contents(atPath: path) }
}

public struct CredentialBundle: Sendable, Equatable {
    public let credential: ClaudeCredential
    public let identity: ClaudeIdentity?
    public let origin: String   // keychain service name or "file"
}

/// Keychain item, then `<configDir>/.credentials.json`. Memory cache for at most 5 minutes,
/// dropped on any 401/403 (`invalidate`). Identity is read alongside every credential read.
/// Nothing is written anywhere.
public actor CredentialProvider {
    public static let cacheTTL: TimeInterval = 5 * 60

    let keychain: KeychainReading
    let files: FileReading
    let env: [String: String]
    let home: String
    let now: @Sendable () -> Date
    private var cached: (bundle: CredentialBundle, at: Date)?

    public init(
        keychain: KeychainReading, files: FileReading = DiskFileReader(), env: [String: String],
        home: String, now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.keychain = keychain
        self.files = files
        self.env = env
        self.home = home
        self.now = now
    }

    /// nil = no credential anywhere (signed out, or Claude Code not set up).
    public func current() async -> CredentialBundle? {
        if let cached, now().timeIntervalSince(cached.at) < Self.cacheTTL { return cached.bundle }
        let bundle = await readFresh()
        cached = bundle.map { ($0, now()) }
        return bundle
    }

    public func invalidate() {
        cached = nil
    }

    func readFresh() async -> CredentialBundle? {
        let identity = files.read(IdentityParser.claudeJSONPath(env: env, home: home)).flatMap(IdentityParser.parse)
        for service in ConfigDirHash.candidateServices(env: env) {
            guard let raw = try? await keychain.readPassword(service: service),
                  let credential = try? CredentialDecoder.decode(raw) else { continue }
            return CredentialBundle(credential: credential, identity: identity, origin: service)
        }
        let filePath = (IdentityParser.configDir(env: env, home: home) as NSString)
            .appendingPathComponent(".credentials.json")
        if let raw = files.read(filePath), let credential = try? CredentialDecoder.decode(raw) {
            return CredentialBundle(credential: credential, identity: identity, origin: "file")
        }
        return nil
    }
}
