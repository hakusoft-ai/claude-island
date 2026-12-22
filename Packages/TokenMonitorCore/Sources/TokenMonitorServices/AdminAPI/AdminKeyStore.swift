import Foundation

/// Where the user's Anthropic Admin API key lives. The app's implementation is the macOS Keychain
/// (`KeychainAdminKeyStore` in the app target); tests and demo runs use `InMemoryAdminKeyStore`.
/// The key is never written to a file, a log or a diagnostics report.
public protocol AdminKeyStore: Sendable {
    func read() -> String?
    func save(_ key: String) throws
    func delete()
}

/// A store that keeps the key in memory only: tests, and `--fixture` / `--snapshot` runs (they never touch the real Keychain).
public final class InMemoryAdminKeyStore: AdminKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?

    public init(key: String? = nil) { self.key = key }

    public func read() -> String? { lock.withLock { key } }
    public func save(_ key: String) throws { lock.withLock { self.key = key } }
    public func delete() { lock.withLock { key = nil } }
}

public enum AdminKeyMask {
    /// "sk-ant-admin01-…Xw2": the first 15 characters, an ellipsis and the last 3. A shorter key shows only an ellipsis and its last 3.
    public static func mask(_ key: String) -> String {
        guard key.count > 18 else { return "…" + key.suffix(3) }
        return String(key.prefix(15)) + "…" + key.suffix(3)
    }
}
