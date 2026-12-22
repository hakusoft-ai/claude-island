import AppKit
import ServiceManagement
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

struct GeneralPane: View {
    let context: SettingsContext
    @Bindable var preferences: Preferences
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "General", lede: "How Claude Island starts and which services it monitors.")
            servicesGroup
            SettingsGroup(name: "Startup") {
                launchAtLoginRow
            }
            SettingsGroup(name: "Windows to show") {
                let windows = context.env.store.snapshot?.windows ?? []
                SettingsBlock {
                    Text(SettingsCopy.hiddenWindowsCaption).font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if windows.isEmpty {
                    SettingRow(title: "None reported yet", caption: "Windows your plan reports appear here.") { EmptyView() }
                }
                ForEach(windows) { window in
                    SwitchRow(title: window.label, caption: CardContext.subtitle(window).isEmpty ? nil : CardContext.subtitle(window),
                              isOn: Binding(get: { !preferences.hiddenWindows.contains(window.id) }, set: { show in
                        if show { preferences.hiddenWindows.remove(window.id) } else { preferences.hiddenWindows.insert(window.id) }
                    }))
                }
            }
            if let updates = context.updates { UpdatesGroup(updates: updates) }
        }
    }

    /// mockups/claude-and-codex.html 4: Claude is always on; Codex is read from its own logs on this Mac.
    @ViewBuilder private var servicesGroup: some View {
        let codex = context.env.codex
        let claude = SettingsCopy.claudeServiceCaption(phase: context.env.store.phase)
        let found = SettingsCopy.codexServiceCaption(found: codex.sessionsFound, hasRecent: codex.reading?.isUsable(now: context.env.now()) ?? false,
                                                     sessionsPath: codex.sessionsPath)
        SettingsGroup(name: "Services") {
            SettingRow(title: "Claude", caption: claude.text, captionColour: claude.isGood ? Theme.ok : Theme.ink3) {
                Toggle("Claude", isOn: .constant(true)).labelsHidden().toggleStyle(.switch).tint(Theme.signal).disabled(true)
            }
            SwitchRow(title: "Codex", caption: found.text, captionColour: found.isGood ? Theme.ok : Theme.ink3,
                      isOn: Binding(get: { preferences.codexEnabled }, set: { on in
                preferences.codexEnabled = on
                if on { codex.refresh(force: true) }
            }))
            SettingRow(title: "Menu bar shows", caption: SettingsCopy.menuBarServicesCaption) {
                Picker("Menu bar shows", selection: $preferences.menuBarServices) {
                    ForEach(MenuBarServices.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(width: 170)
            }
        }
        // Only a switched-on Codex is scanned; the "found on this Mac" caption needs just the folder check.
        .onAppear { if preferences.codexEnabled { codex.refresh(force: true) } else { codex.recheckFolder() } }
        Text(SettingsCopy.servicesFooter).font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2).padding(.top, 8)
    }

    /// On while registered, including "waiting for approval"; that state says what to do and links to Login Items.
    private var launchAtLoginRow: some View {
        let needsApproval = loginStatus == .requiresApproval
        let caption = loginError ?? (needsApproval ? SettingsCopy.launchAtLoginNeedsApproval
                                                   : "Needs the app in /Applications, signed the same way on every build.")
        return SettingRow(title: "Launch at login", caption: caption,
                          captionColour: loginError == nil ? Theme.ink3 : Theme.crit) {
            HStack(spacing: 10) {
                if needsApproval {
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(GhostButtonStyle())
                }
                Toggle("Launch at login", isOn: Binding(get: { loginStatus == .enabled || needsApproval }, set: setLaunchAtLogin))
                    .labelsHidden().toggleStyle(.switch).tint(Theme.signal)
                    .accessibilityHint(caption)
            }
        }
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            loginError = nil
        } catch {
            loginError = SettingsCopy.launchAtLoginFailure(error)
        }
        loginStatus = SMAppService.mainApp.status
    }
}
