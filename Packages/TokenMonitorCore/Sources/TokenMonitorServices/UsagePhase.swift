import Foundation
import TokenMonitorCore

public enum StaleReason: Equatable, Sendable {
    case offline
    case timeout
    case server(Int)
    case transport
}

/// The store's state machine (final-plan Step 2). "No limits reported" is `.ok` with an empty
/// snapshot; "Reset · refreshing" is derived per window from `resetsAt`; "account changed" is a
/// notice, not a phase.
public enum UsagePhase: Equatable, Sendable {
    case claudeCodeMissing
    case signedOut
    case signingIn
    case loading
    case ok
    case stale(StaleReason)
    case throttled(until: Date)
    case dataPaused
    case needsSignIn
    case sourceRejected
    case unrecognizedSchema
    case disconnected

    /// Rule b of the request gate. Offline blocks only while the path monitor says so, otherwise a
    /// failed fetch could block the very fetch that would clear it.
    public func gateBlock(networkReachable: Bool) -> GateBlock? {
        if !networkReachable { return .offline }
        switch self {
        case .claudeCodeMissing, .signedOut, .signingIn: return .signedOut
        case .disconnected: return .disconnected
        case .needsSignIn: return .needsSignIn
        case .sourceRejected: return .sourceRejected
        default: return nil
        }
    }

    /// Last good values are kept but dimmed.
    public var dimsValues: Bool {
        switch self {
        case .stale, .dataPaused, .needsSignIn, .unrecognizedSchema, .sourceRejected: return true
        default: return false
        }
    }
}

/// What one fetch cycle concluded. `fingerprint` lets a paused store notice token rotation.
public enum CycleOutcome: Equatable, Sendable {
    case skipped(DenyRule, until: Date?)
    case success(UsageSnapshot)
    case unrecognized(String)
    case throttled
    case needsSignIn(fingerprint: String?)
    case dataPaused(fingerprint: String?)
    case sourceRejected
    case signedOut
    case claudeCodeMissing
    case failed(StaleReason)
}

/// Side effects the app turns into notifications or banners.
public enum StoreEvent: Equatable, Sendable {
    case alert(AlertEvent)
    case signInNeeded
    case dataPaused
    case accountChanged(email: String?)
}

extension CycleOutcome {
    /// A short, PII-free description for the debug log: never the snapshot, email or body.
    public var logSummary: String {
        switch self {
        case .skipped(let rule, let until): return "skipped \(rule)" + (until.map { " until \($0.ISO8601Format())" } ?? "")
        case .success: return "success"
        case .unrecognized: return "unrecognized"
        case .throttled: return "throttled"
        case .needsSignIn: return "needsSignIn"
        case .dataPaused: return "dataPaused"
        case .sourceRejected: return "sourceRejected"
        case .signedOut: return "signedOut"
        case .claudeCodeMissing: return "claudeCodeMissing"
        case .failed(let reason): return "failed \(reason)"
        }
    }
}
