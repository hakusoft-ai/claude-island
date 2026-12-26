import SwiftUI
import TokenMonitorCore

/// The row a search result pointed at (D-67). Rows and blocks compare their anchor to it and wash while it matches.
private struct SettingsFocusKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    var settingsFocus: String? {
        get { self[SettingsFocusKey.self] }
        set { self[SettingsFocusKey.self] = newValue }
    }
}

/// Gives a row a scroll id and the brief search highlight. The wash fades in and out unless Reduce Motion is on.
private struct SettingsAnchor: ViewModifier {
    let key: String
    @Environment(\.settingsFocus) private var focus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if key.isEmpty {
            content
        } else {
            let focused = focus == key
            content
                .background(Theme.signalWash.opacity(focused ? 1 : 0))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: focused)
                .id(key)
        }
    }
}

extension View {
    func settingsAnchor(_ key: String) -> some View { modifier(SettingsAnchor(key: key)) }
}

/// Page title and lede (mockup `.content h2` / `.lede`).
struct SettingsPageHeader: View {
    let title: String
    var lede: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
            if let lede {
                Text(lede).font(.system(size: 12.5)).foregroundStyle(Theme.ink3).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 4)
    }
}

/// Settings section with hairline row separators.
struct SettingsGroup<Content: View>: View {
    var name: String?
    var anchor: String?
    /// A small service dot before the name ("● CLAUDE THRESHOLDS").
    var dot: Color?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let name {
                HStack(spacing: 6) {
                    if let dot { Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true) }
                    Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 2)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.top, -1)                                   // hides the first row's separator
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.surface))
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.line, lineWidth: 1))
        }
        .padding(.top, 12)
        .settingsAnchor(anchor ?? name ?? "")
    }
}

/// One row: title and caption on the left, control on the right (mockup `.row`).
struct SettingRow<Control: View>: View {
    let title: String
    var caption: String?
    var captionColour: Color = Theme.ink3
    /// What search scrolls to when the registry title differs from `title`.
    var anchor: String?
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let caption {
                    Text(caption).font(.system(size: 11.5)).foregroundStyle(captionColour).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control().fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .settingsAnchor(anchor ?? title)
    }
}

/// A row with no title: a table or chart that fills the card.
struct SettingsBlock<Content: View>: View {
    var anchor: String?
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            .settingsAnchor(anchor ?? "")
    }
}

/// Switch-style toggle (never a checkbox) for a plain boolean row.
struct SwitchRow: View {
    let title: String
    var caption: String?
    var captionColour: Color = Theme.ink3
    var anchor: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title, caption: caption, captionColour: captionColour, anchor: anchor) {
            // The title is the accessible name (VoiceOver would read "switch, off" otherwise); the caption is the hint.
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).tint(Theme.signal)
                .accessibilityHint(caption ?? "")
        }
    }
}

extension SettingsSection {
    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .appearance: return "sun.max"
        case .account: return "person"
        case .refresh: return "arrow.clockwise"
        case .display: return "macwindow"
        case .alerts: return "bell"
        case .apiKeys: return "key"
        case .history: return "chart.bar"
        case .advanced: return "wrench.and.screwdriver"
        case .about: return "info.circle"
        }
    }
}
