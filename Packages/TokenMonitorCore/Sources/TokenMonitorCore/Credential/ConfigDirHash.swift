import CryptoKit
import Foundation

/// Keychain service name Claude Code uses for a config dir:
/// default `Claude Code-credentials`; custom `CLAUDE_CONFIG_DIR` -> `…-<sha256(path)[:8]>`.
/// Claude Code hashes the spelling it was given, so the raw string is tried first, then the
/// canonical path. Golden values for the real scheme come from spike S0.
public enum ConfigDirHash {
    public static let baseService = "Claude Code-credentials"
    public static let envKey = "CLAUDE_CONFIG_DIR"

    public static func service(forConfigDir path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(baseService)-\(hex.prefix(8))"
    }

    /// Ordered, de-duplicated candidates. `canonicalize` is injected so tests need no real symlinks.
    public static func candidateServices(
        env: [String: String], canonicalize: (String) -> String = canonicalPath
    ) -> [String] {
        guard let raw = env[envKey], !raw.isEmpty else { return [baseService] }
        let names = [service(forConfigDir: raw), service(forConfigDir: canonicalize(raw))]
        return names.reduce(into: [String]()) { list, name in
            if !list.contains(name) { list.append(name) }
        }
    }

    /// Tilde expanded, `.`/`..` removed, no trailing slash, symlinks resolved with realpath(3) on the
    /// longest existing prefix (so `/tmp/x` becomes `/private/tmp/x` even before `x` exists).
    public static func canonicalPath(_ raw: String) -> String {
        let expanded = (raw as NSString).expandingTildeInPath
        let standard = URL(fileURLWithPath: expanded).standardizedFileURL.path
        var head = standard
        var tail: [String] = []
        while head.count > 1 {
            if let resolved = realpath(head, nil) {
                defer { free(resolved) }
                return ([String(cString: resolved)] + tail).joined(separator: "/")
            }
            tail.insert((head as NSString).lastPathComponent, at: 0)
            head = (head as NSString).deletingLastPathComponent
        }
        return standard
    }
}
