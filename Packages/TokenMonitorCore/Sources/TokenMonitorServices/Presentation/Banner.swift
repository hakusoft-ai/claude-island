import Foundation
import TokenMonitorCore

/// The one state banner the popover shows above the meters (mockup `.banner`, final-plan §7.2).
/// Pure, so every row's copy is asserted by tests rather than only by screenshots.
public struct Banner: Equatable, Sendable {
    public enum Tone: Sendable { case info, warn, crit }
    public enum Action: String, Sendable, CaseIterable {
        case install, locate, relaunch, signIn, reconnect, copyDiagnostics, tryAgain, dismiss
    }

    public let title: String
    public let message: String?
    public let tone: Tone
    public let actions: [Action]

    public init(title: String, message: String? = nil, tone: Tone = .info, actions: [Action] = []) {
        self.title = title
        self.message = message
        self.tone = tone
        self.actions = actions
    }

    public static func make(
        phase: UsagePhase, snapshot: UsageSnapshot?, notice: StoreEvent?, penaltyBox: Bool,
        now: Date, format: UsageFormat = UsageFormat()
    ) -> Banner? {
        let ago = snapshot.map { UsageFormat.duration(now.timeIntervalSince($0.fetchedAt)) }
        switch phase {
        case .claudeCodeMissing:
            return Banner(title: "Claude Code isn't installed",
                          message: "Claude Island reads your usage through Claude Code, and couldn't find it on this Mac. After installing or locating it, relaunch to finish setup.",
                          tone: .warn, actions: [.install, .locate, .relaunch])
        case .signedOut:
            return Banner(title: "Sign in with Claude Code to start tracking.",
                          message: "Opens Anthropic's sign-in in your browser. Claude Island never sees your password.",
                          actions: [.signIn])
        case .signingIn:
            return Banner(title: "Finish signing in in your browser")
        case .loading, .ok:
            if case .accountChanged(let email) = notice {
                return Banner(title: "Now signed in as \(email ?? "another account")",
                              message: "Alerts and history for the previous account are kept separately.", actions: [.dismiss])
            }
            return nil
        case .stale(.offline):
            return Banner(title: "You're offline",
                          message: ago.map { "Showing figures from \($0) ago. Updates resume when the connection returns." }
                              ?? "Updates resume when the connection returns.", tone: .warn)
        case .stale:
            return Banner(title: "Couldn't update",
                          message: ago.map { "Showing figures from \($0) ago. Trying again automatically." }
                              ?? "Trying again automatically.", tone: .warn)
        case .throttled(let until):
            return Banner(title: penaltyBox ? "Claude asked us to wait" : "Claude is limiting how often usage can be checked",
                          message: "Next update \(format.clock(until)). Manual refresh is off until then.", tone: .warn)
        case .dataPaused:
            return Banner(title: "Data paused — open Claude Code or sign in again",
                          message: snapshot.map { "Showing the last good figures from \(format.clock($0.fetchedAt)), dimmed." },
                          tone: .warn, actions: [.signIn])
        case .needsSignIn:
            return Banner(title: "Sign-in needed", message: "Claude Code is no longer signed in on this Mac.",
                          tone: .crit, actions: [.signIn])
        case .sourceRejected:
            return Banner(title: "Anthropic refused this request",
                          message: "Usage can't be read from this source right now. Signing in again won't change that.",
                          tone: .crit, actions: [.copyDiagnostics, .tryAgain])
        case .unrecognizedSchema:
            return Banner(title: "Unrecognized response · showing last data",
                          message: "Anthropic returned something this version doesn't understand. The last good figures are kept.",
                          tone: .warn, actions: [.copyDiagnostics])
        case .disconnected:
            return Banner(title: "Disconnected",
                          message: "Claude Island isn't reading your usage. Claude Code stays signed in.",
                          actions: [.reconnect])
        }
    }
}

extension Banner {
    /// D-28: the first fetch was held back by the 15-minute floor and nothing is on screen yet.
    public static func firstLoadHold(until: Date, format: UsageFormat = UsageFormat()) -> Banner {
        Banner(title: "Waiting to check usage",
               message: "Anthropic was asked less than 15 minutes ago. Next check \(format.clock(until)).")
    }
}

/// D-28: tells a first load held back by the request floor from a real "too many requests" answer.
/// The floor hold is a skipped fetch with no snapshot to show and no server-set `retryAt`.
public enum FirstLoadHold {
    public static func nextCheck(phase: UsagePhase, hasSnapshot: Bool, lastSkip: CycleOutcome?, retryAt: Date?, now: Date) -> Date? {
        guard case .throttled(let until) = phase, !hasSnapshot, case .skipped(.floor, _)? = lastSkip else { return nil }
        if let retryAt, retryAt > now { return nil }
        return until
    }
}

/// D-41: "Windows to show" hides a window everywhere the app summarises usage, not only its card.
/// Alerts keep using every window.
public enum WindowVisibility {
    public static func visible(_ windows: [UsageWindow], hidden: Set<String>) -> [UsageWindow] {
        hidden.isEmpty ? windows : windows.filter { !hidden.contains($0.id) }
    }
}

public enum IslandMode: String, CaseIterable, Codable, Sendable { case off, always, notable }
public enum IslandPlacement: Equatable, Sendable { case hidden, notch, pill }

/// Pure show/hide decision for the Dynamic Island (final-plan Step 7, R2, R9).
public enum NotchVisibility {
    /// Throttled and needs-sign-in are notable: R2 makes Throttled a first-class state in the notch.
    public static func isNotable(phase: UsagePhase, snapshot: UsageSnapshot?, threshold: Double, now: Date) -> Bool {
        switch phase {
        case .needsSignIn, .throttled: return true
        default: break
        }
        guard let windows = snapshot?.windows else { return false }
        return windows.contains { $0.usedPercent >= threshold || $0.hasReset(now: now) }
    }

    public static func placement(
        mode: IslandMode, pillWithoutNotch: Bool, hasNotch: Bool, fullscreenActive: Bool,
        hideOverFullscreen: Bool, notable: Bool
    ) -> IslandPlacement {
        guard mode != .off else { return .hidden }
        if mode == .notable, !notable { return .hidden }
        if fullscreenActive, hideOverFullscreen { return .hidden }
        if hasNotch { return .notch }
        return pillWithoutNotch ? .pill : .hidden
    }
}
