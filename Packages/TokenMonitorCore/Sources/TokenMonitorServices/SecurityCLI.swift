import Foundation

public protocol KeychainReading: Sendable {
    /// Raw `security -w` output for the item, or nil when the item does not exist.
    func readPassword(service: String) async throws -> Data?
}

public enum SecurityCLIError: Error, Equatable, Sendable {
    case failed(status: Int32)
    case timedOut
}

/// Read-only wrapper for `/usr/bin/security find-generic-password -w`.
/// `SecItemCopyMatching` on another app's item prompts every time; `security` does not.
/// Hex output (macOS 26 quirk) is decoded by `CredentialDecoder`.
/// There is deliberately NO add, update or delete method: v1 never writes Claude Code's item.
public struct SecurityCLI: KeychainReading {
    public static let executable = "/usr/bin/security"
    static let itemNotFound: Int32 = 44

    let runner: ProcessRunning
    let timeout: TimeInterval

    public init(runner: ProcessRunning = SystemProcessRunner(), timeout: TimeInterval = 10) {
        self.runner = runner
        self.timeout = timeout
    }

    public func readPassword(service: String) async throws -> Data? {
        let result = try await runner.run(
            Self.executable, ["find-generic-password", "-s", service, "-w"],
            environment: nil, stdin: nil, timeout: timeout
        )
        if result.timedOut { throw SecurityCLIError.timedOut }
        if result.status == Self.itemNotFound { return nil }
        guard result.status == 0 else { throw SecurityCLIError.failed(status: result.status) }
        return result.stdout
    }
}
