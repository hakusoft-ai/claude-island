import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Step 5 (mockup `.signin`). Sign-in completes in Anthropic's own flow via the unmodified
/// `claude auth login --claudeai`; this window only starts it and watches for the credential.
struct OnboardingView: View {
    let store: UsageStore
    let flow: SignInFlow?
    let claudePath: String?
    let actions: PopoverActions
    var demoState: SignInFlow.State?          // --fixture screenshots of the waiting / success steps
    let done: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            AppMark(size: 62).padding(.bottom, 6)
            Text("Claude Island").font(.system(size: 22, weight: .bold))
            step
        }
        .multilineTextAlignment(.center)
        .tint(Theme.signal)
        .padding(32)
        .frame(width: 460)
        .background(Theme.surface)
    }

    @ViewBuilder private var step: some View {
        switch (store.phase, demoState ?? flow?.state ?? .idle) {
        case (.claudeCodeMissing, _):
            Text("Claude Code isn't installed").font(Theme.label)
            Text("Claude Island reads your usage through Claude Code, and couldn't find it on this Mac.")
                .font(Theme.caption).foregroundStyle(Theme.ink2)
            HStack {
                Button("Install Claude Code", action: actions.install)
                Button("Locate…", action: actions.locate)
                Button("Relaunch", action: actions.relaunch)
            }
            Text("After installing or locating Claude Code, relaunch to finish setup.").font(Theme.caption).foregroundStyle(Theme.ink3)
        case (_, .waiting):
            Text("Finish signing in using your browser").font(Theme.label)
            Text("Waiting for Claude Code to save the sign-in…").font(Theme.caption).foregroundStyle(Theme.ink3)
            HStack {
                Button("Cancel") { flow?.cancel(); store.endSignIn(success: false) }
                Button("Open Terminal instead", action: openTerminal).disabled(claudePath == nil)
            }
            if claudePath == nil { Text(Self.noClaudeReason).font(Theme.caption).foregroundStyle(Theme.ink3) }
        case (_, .succeeded(let email, let plan)):
            HStack {
                Text(email ?? "Signed in").font(Theme.label)
                if let plan {
                    Text(plan.uppercased()).font(Theme.mono(9.5)).padding(.horizontal, 7).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.lineStrong))
                }
            }
            Text("Your session is kept alive by Claude Code").font(Theme.caption).foregroundStyle(Theme.ok)
            Button("Done", action: done).keyboardShortcut(.defaultAction)
        case (_, .failed(let message)):
            // D-60: `claude auth login` ended with an error before any sign-in landed.
            Text("Sign-in didn't finish").font(Theme.label)
            (Text("Claude Code stopped with: ") + Text(message).font(Theme.mono(11)))
                .font(Theme.caption).foregroundStyle(Theme.ink2).textSelection(.enabled)
            HStack {
                Button("Open Terminal instead", action: openTerminal).disabled(claudePath == nil)
                Button("Try again", action: start).keyboardShortcut(.defaultAction)
            }
            if claudePath == nil { Text(Self.noClaudeReason).font(Theme.caption).foregroundStyle(Theme.ink3) }
        case (_, .timedOut):
            Text("Sign-in didn't finish").font(Theme.label)
            Button("Try again", action: start)
        default:
            Text("Sign in with Claude Code to start tracking.").font(Theme.label)
            Button("Sign in with Claude Code", action: start).keyboardShortcut(.defaultAction).disabled(flow == nil)
            if flow == nil {
                // D-69: say why the button is off and what to do about it.
                Text(Self.noClaudeReason).font(Theme.caption).foregroundStyle(Theme.ink2)
                HStack {
                    Button("Install Claude Code", action: actions.install)
                    Button("Locate…", action: actions.locate)
                }
            }
            Text("Opens Anthropic's sign-in in your browser. Claude Island never sees your password.")
                .font(Theme.caption).foregroundStyle(Theme.ink3)
        }
    }

    static let noClaudeReason = "Claude Code isn't installed, so sign-in can't start. Install it or locate it, then try again."

    private func start() {
        store.beginSignIn()
        flow?.start()
        Task {
            await flow?.finished()
            if case .succeeded = flow?.state { store.endSignIn(success: true) } else { store.endSignIn(success: false) }
        }
    }

    /// One-line `.command` file opened by Terminal; the 3 s credential watch keeps running.
    private func openTerminal() {
        guard let claudePath else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ctm-sign-in.command")
        do {
            try SignInFlow.terminalCommand(claudePath: claudePath).write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
        } catch {
            NSSound.beep()
        }
    }
}

@MainActor
final class OnboardingWindowController: NSWindowController {
    init(root: some View) {
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.title = "Sign in"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// D-78: size the window to its content first, then centre it, so it opens in the middle of the screen.
    func present() {
        if let window {
            window.contentViewController?.view.layoutSubtreeIfNeeded()
            if let fitting = window.contentViewController?.view.fittingSize, fitting.width > 0 { window.setContentSize(fitting) }
            window.center()
        }
        showWindow(nil)
    }
}
