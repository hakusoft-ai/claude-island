import AppKit
import SwiftUI
import TokenMonitorServices

/// Settings › General › Updates (mockup `updates.html`).
struct UpdatesGroup: View {
    @Bindable var updates: UpdateController

    var body: some View {
        SettingsGroup(name: "Updates") {
            SwitchRow(title: "Check for updates automatically", caption: UpdateCopy.automaticCaption(automatic: updates.automaticChecks),
                      anchor: "Check for updates automatically",
                      isOn: Binding(get: { updates.automaticChecks }, set: { updates.automaticChecks = $0 }))
            installRow
            installIDRow
            // Re-rendered every 30 s so "checked … ago" stays true (0.2.2 showed a stale "0 min ago").
            TimelineView(.periodic(from: .now, by: 30)) { context in statusRow(now: context.date) }
        }
    }

    /// A `SwitchRow` whose title greys out with the switch: the mockup's "checks off" state (stored value kept).
    private var installRow: some View {
        let title = "Install updates automatically"
        let enabled = updates.automaticChecks
        let caption = UpdateCopy.installCaption(automaticInstall: updates.automaticInstall, checksOn: enabled)
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(enabled ? Theme.ink : Theme.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(caption).font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: Binding(get: { updates.automaticInstallEffective }, set: { updates.automaticInstall = $0 }))
                .labelsHidden().toggleStyle(.switch).tint(Theme.signal).disabled(!enabled)
                .accessibilityHint(caption).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .settingsAnchor(title)
    }

    /// "Send an anonymous ID with update checks" (mockup `usage-count-switch.html`, variant A). Stays enabled with checks off:
    /// Check Now sends the ID too.
    private var installIDRow: some View {
        let title = "Send an anonymous ID with update checks"
        let caption = UpdateCopy.installIDCaption(sending: updates.sendInstallID)
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                LearnMoreCaption(caption: caption, url: UpdateCopy.privacyURL)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: Binding(get: { updates.sendInstallID }, set: { updates.sendInstallID = $0 }))
                .labelsHidden().toggleStyle(.switch).tint(Theme.signal)
                .accessibilityHint(caption).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .settingsAnchor(title)
    }

    private func statusRow(now: Date) -> some View {
        let status = UpdateCopy.statusCaption(phase: updates.phase, automatic: updates.automaticChecks, now: now, format: UsageFormat())
        let button = UpdateCopy.settingsButton(phase: updates.phase)
        return SettingRow(title: UpdateCopy.versionTitle(current: updates.current), anchor: "Check Now") {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    if updates.phase == .checking || isDownloading { ProgressView().controlSize(.small) }
                    Text(status.text).font(.system(size: 11.5)).foregroundStyle(colour(status.tone)).multilineTextAlignment(.trailing)
                }
                Button(button.title) { act() }
                    .buttonStyle(GhostButtonStyle(tint: button.prominent ? Theme.signal : Theme.ink))
                    .disabled(!button.enabled)
            }
        }
    }

    private func act() {
        switch updates.phase {
        case .available: updates.showUpdate()
        case .ready: updates.restartNow()
        case .idle, .checking, .downloading, .failed: updates.checkNow()
        }
    }

    private var isDownloading: Bool {
        if case .downloading = updates.phase { return true }
        return false
    }

    private func colour(_ tone: UpdateTone) -> Color {
        switch tone {
        case .muted: Theme.ink3
        case .signal: Theme.signal
        case .warn: Theme.warnText
        }
    }
}

/// A caption with "Learn more" inline at its end: 11.5 pt medium in the signal colour, underlined on hover, opens the privacy
/// section in the browser. The caption reads as one run, so the link never wraps apart from the words before it.
private struct LearnMoreCaption: View {
    let caption: String
    let url: URL
    @State private var hovering = false
    @Environment(\.controlActiveState) private var active

    var body: some View {
        var text = AttributedString(caption + " ")
        text.font = .system(size: 11.5)
        text.foregroundColor = Theme.ink3
        var link = AttributedString("Learn\u{00A0}more")
        link.font = .system(size: 11.5, weight: .medium)
        link.foregroundColor = Theme.signal
        link.link = url
        link.underlineStyle = hovering ? .single : nil
        text.append(link)
        return Text(text).lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { _ in NSWorkspace.shared.open(url); return .handled })
            .onHover { hovering = $0 }
            .onChange(of: active) { _, state in if state == .inactive { hovering = false } }   // opening the browser sends no mouse-exit
            .help(url.absoluteString)
            .accessibilityLabel(caption + " Learn more about the anonymous ID, opens in your browser")
            .accessibilityAddTraits(.isLink)
    }
}
