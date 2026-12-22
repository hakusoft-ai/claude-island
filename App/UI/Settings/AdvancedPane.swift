import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

struct AdvancedPane: View {
    let context: SettingsContext
    @State private var copied = false
    @Bindable var preferences: Preferences
    @State private var resetError: String?
    @State private var confirmReset = false
    /// "Use automatic" was chosen this session; the CLI path is only resolved at launch, so it needs a relaunch too.
    @State private var clearedOverride = false

    private var pathState: SettingsCopy.ClaudePathState {
        SettingsCopy.claudePathState(override: preferences.claudePathOverride, active: context.env.claudePath,
                                     isExecutable: FileManager.default.isExecutableFile(atPath:))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "Advanced & About")
            SettingsGroup(name: "Advanced") {
                claudePathRow
                SettingRow(title: "Config folder", caption: context.configDir) { EmptyView() }
                SwitchRow(title: "Debug log", caption: "Redacted: no tokens, emails or account ids.", isOn: $preferences.debugLog)
                SettingRow(title: "Copy diagnostics", caption: "Copies a redacted report you can paste into a bug report.") {
                    Button(copied ? "Copied" : "Copy diagnostics") {   // D-40: same two-second confirmation as the popover
                        context.actions.copyDiagnostics()
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    .buttonStyle(GhostButtonStyle())
                }
            }
            SettingsGroup(name: "About") {
                SettingRow(title: "Claude Island",
                           caption: "Notch technique after ClaudeBar (Apache-2.0); usage parsing after Claude Usage Tracker (MIT).",
                           anchor: "Version") {
                    Text("\(AppEnvironment.version) · macOS 14 or later").font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                }
                SettingRow(title: "Martian Mono", caption: "Copyright 2021 The Martian Mono Project Authors. SIL Open Font License 1.1.") {
                    Button("View licence") {
                        if let url = Bundle.main.url(forResource: "OFL", withExtension: "txt") { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(GhostButtonStyle())
                }
                SettingRow(title: "Reset app data",
                           caption: resetError ?? "Removes history, alerts and settings from this Mac. Does not sign out of Claude Code.",
                           captionColour: resetError == nil ? Theme.ink3 : Theme.crit) {
                    Button("Reset…") { confirmReset = true }.buttonStyle(GhostButtonStyle(tint: Theme.crit))
                }
            }
        }
        .confirmationDialog(SettingsCopy.resetTitle, isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset and relaunch", role: .destructive) {
                do { try context.actions.resetAppData(); resetError = nil } catch { resetError = SettingsCopy.resetFailure }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text((SettingsCopy.resetBullets.map { "• \($0)" } + ["", SettingsCopy.resetRelaunchNote]).joined(separator: "\n"))
        }
    }

    /// D-44: the override is only read at launch, so a pick says so and offers the relaunch; "Use automatic" clears it.
    private var claudePathRow: some View {
        let state = pathState
        let pending = clearedOverride || { if case .pendingRelaunch = state { return true } else { return false } }()
        let caption = pending ? SettingsCopy.ClaudePathState.pendingRelaunch("").caption : state.caption
        return SettingRow(title: "Claude Code path", caption: caption,
                          captionColour: { if case .unusable = state { return Theme.warn } else { return Theme.ink3 } }()) {
            HStack(spacing: 8) {
                if pending { Button("Relaunch now", action: context.actions.relaunch).buttonStyle(GhostButtonStyle(tint: Theme.signal)) }
                if preferences.claudePathOverride != nil {
                    Button("Use automatic") {
                        preferences.claudePathOverride = nil
                        clearedOverride = true
                    }
                    .buttonStyle(GhostButtonStyle())
                }
                if !pending || preferences.claudePathOverride == nil {
                    Button("Locate…") { clearedOverride = false; context.actions.locate() }.buttonStyle(GhostButtonStyle())
                }
            }
        }
    }
}
