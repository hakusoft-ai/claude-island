import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// The About page (mockup `about-links.html`, variant B): identity card, five links, acknowledgements, footer.
struct AboutPane: View {
    private static let website = URL(string: "https://hakusoft.ai")!
    private static let source = URL(string: "https://github.com/hakusoft-ai/claude-island")!
    private static let issues = URL(string: "https://github.com/hakusoft-ai/claude-island/issues")!

    private var version: String { AppEnvironment.version }
    private var versionLine: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return build.map { "Version \(version) (\($0))" } ?? "Version \(version)"
    }
    /// Gregorian, so a Buddhist-calendar Mac shows 2026, not 2569.
    private var year: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "About", lede: "Open source under the MIT licence.")
            identityCard
            SettingsGroup(name: "Links") {
                LinkRow(title: "Hakusoft website", caption: "hakusoft.ai", url: Self.website)
                LinkRow(title: "Source code", caption: "github.com/hakusoft-ai/claude-island · MIT licence", url: Self.source)
                LinkRow(title: "Privacy", caption: "What \(AppIdentity.name) sends, and what it never does", url: UpdateCopy.privacyURL)
                LinkRow(title: "Release notes", caption: "What changed in \(version)", url: UpdateCopy.releaseNotesURL(version: version))
                LinkRow(title: "Report an issue", caption: "Opens the issue tracker on GitHub", url: Self.issues)
            }
            SettingsGroup(name: "Acknowledgements") {
                SettingRow(title: "Built on",
                           caption: "Notch technique after ClaudeBar (Apache-2.0); usage parsing after Claude Usage Tracker (MIT).") {
                    Text("macOS 14 or later").font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                }
                SettingRow(title: "Martian Mono", caption: "Copyright 2021 The Martian Mono Project Authors. SIL Open Font License 1.1.") {
                    Button("View licence") {
                        if let url = Bundle.main.url(forResource: "OFL", withExtension: "txt") { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(GhostButtonStyle())
                }
            }
            Text("© \(String(year)) Hakusoft. \(AppIdentity.name) is not affiliated with Anthropic or OpenAI.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8).padding(.horizontal, 2)
        }
    }

    private var identityCard: some View {
        SettingsGroup {
            HStack(spacing: 14) {
                AppMark(size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppIdentity.name).font(.system(size: 17, weight: .semibold)).tracking(-0.2).foregroundStyle(Theme.ink)
                    Text(versionLine).font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 0) {
                        Text("Made by ").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                        InlineLink(title: "Hakusoft", url: Self.website)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.bottom, 14).padding(.top, 15)   // SettingsGroup lifts content 1 pt
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsAnchor("Version")     // highlight the card itself, not the group's gap above it
        }
    }
}

/// Opens an address in the default browser.
private func openInBrowser(_ url: URL) { NSWorkspace.shared.open(url) }

/// One link row: the whole row is the button. Same metrics as `SettingRow`; rest, hover, pressed and keyboard focus.
private struct LinkRow: View {
    let title: String
    let caption: String
    let url: URL

    var body: some View {
        Button { openInBrowser(url) } label: {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                    Text(caption).font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.signal)
            }
        }
        .buttonStyle(LinkRowStyle())
        .focusEffectDisabled()      // the style draws its own 2 pt ring; no system ring on top
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1).allowsHitTesting(false) }
        .help(url.absoluteString)
        .accessibilityLabel("\(title), opens in your browser")
        .accessibilityHint(caption)
        .accessibilityAddTraits(.isLink)
        .settingsAnchor(title)
    }
}

private struct LinkRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LinkRowBody(label: configuration.label, isPressed: configuration.isPressed)
    }

    private struct LinkRowBody<Label: View>: View {
        let label: Label
        let isPressed: Bool
        @State private var hovering = false
        @Environment(\.isFocused) private var focused
        @Environment(\.controlActiveState) private var active

        var body: some View {
            label
                .padding(.horizontal, 14).padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isPressed ? Theme.surface3 : (hovering ? Theme.surface2 : Color.clear))
                .overlay { if focused { Rectangle().strokeBorder(Theme.signal, lineWidth: 2).allowsHitTesting(false) } }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .onChange(of: active) { _, state in if state == .inactive { hovering = false } }
        }
    }
}

/// A text link inside a line: signal colour, medium weight, underline on hover.
private struct InlineLink: View {
    let title: String
    let url: URL
    @State private var hovering = false
    @Environment(\.controlActiveState) private var active

    var body: some View {
        Button { openInBrowser(url) } label: {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.signal)
                .underline(hovering, color: Theme.signal)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onChange(of: active) { _, state in if state == .inactive { hovering = false } }
        .help(url.absoluteString)
        .accessibilityLabel("\(title), opens in your browser")
        .accessibilityAddTraits(.isLink)
    }
}
