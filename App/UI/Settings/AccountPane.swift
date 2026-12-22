import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

struct AccountPane: View {
    let context: SettingsContext
    @State private var confirmSignOut = false
    @State private var signOutError: String?
    @State private var signingOut = false

    var body: some View {
        let store = context.env.store
        let disconnected = store.phase == .disconnected
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "Account",
                               lede: "Claude Island reads your usage through Claude Code, with the same account you use there.")
            SettingsGroup(name: "Claude account") {
                if disconnected {
                    // The popover says "Disconnected" too; this is the way back (D-45).
                    SettingRow(title: "Disconnected", caption: "Claude Code is still signed in on this Mac.", anchor: "Signed-in account") {
                        Button("Reconnect", action: context.actions.reconnect).buttonStyle(GhostButtonStyle(tint: Theme.signal))
                    }
                } else {
                    SettingRow(title: store.snapshot?.accountEmail ?? "Not signed in", caption: "State: \(PhaseTag(store.phase).rawValue)",
                               anchor: "Signed-in account") {
                        if let plan = store.snapshot?.plan?.label { TagBadge(text: plan) }
                    }
                }
                SettingRow(title: "Session", caption: "Claude Code keeps your session alive. Sign in again if it ever expires.",
                           anchor: "Sign in again") {
                    Button("Sign in again", action: context.actions.signIn).buttonStyle(GhostButtonStyle())
                }
            }
            SettingsGroup(name: "Connection") {
                if disconnected {
                    SettingRow(title: "Nothing to disconnect", caption: "Claude Island isn't connected right now.",
                               anchor: "Disconnect") { EmptyView() }
                } else {
                    SettingRow(title: "Disconnect", caption: "Stops Claude Island from reading your usage. Claude Code stays signed in.") {
                        Button("Disconnect") {
                            store.disconnect()
                            context.preferences.disconnected = true
                        }
                        .buttonStyle(GhostButtonStyle())
                    }
                }
                SettingRow(title: "Sign out of Claude Code too",
                           caption: signOutError ?? "Disconnects and also signs Claude Code out on this Mac, so anything else using it will ask you to sign in again.",
                           captionColour: signOutError == nil ? Theme.ink3 : Theme.crit) {
                    Button("Sign out of Claude Code…") { confirmSignOut = true }
                        .buttonStyle(GhostButtonStyle(tint: Theme.crit)).disabled(signingOut)
                }
            }
        }
        .confirmationDialog("Sign out of Claude Code on this Mac?", isPresented: $confirmSignOut) {
            Button("Sign out", role: .destructive) { Task { await signOut() } }
        } message: { Text("Every Claude Code session on this Mac will need to sign in again.") }
    }

    /// D-16: success is the command exiting 0 in time and the credential being gone, never just "we asked".
    private func signOut() async {
        signingOut = true
        defer { signingOut = false }
        let cli = context.env.cli
        var result: ProcessResult?
        if let cli { result = try? await cli.authLogout() }
        var stillSignedIn = false
        if let credentials = context.env.credentials {
            await credentials.invalidate()
            stillSignedIn = await credentials.current() != nil
        }
        let failure = SettingsCopy.signOutOutcome(cliFound: cli != nil, status: result?.status, timedOut: result?.timedOut ?? false,
                                                  credentialStillPresent: stillSignedIn)
        if let failure {
            signOutError = SettingsCopy.signOutFailure(failure)
            return
        }
        signOutError = nil
        context.env.store.disconnect()
        context.preferences.disconnected = true
    }
}
