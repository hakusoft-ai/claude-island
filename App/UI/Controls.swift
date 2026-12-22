import SwiftUI

/// Segmented control in the mockup's style (`.seg` / `.mini-seg`): a tinted track, the chosen
/// segment lifted on the surface colour. Used by the popover footer and the settings panes.
struct SegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var compact = false
    var enabled = true
    /// VoiceOver group label (D-49), e.g. "Popover style". Panes that don't pass one read as a plain group.
    var label: String?

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let chosen = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(.system(size: compact ? 10.5 : 12))
                        .foregroundStyle(chosen ? Theme.ink : Theme.ink3)
                        .padding(.horizontal, compact ? 7 : 9).padding(.vertical, compact ? 3 : 4)
                        .background(RoundedRectangle(cornerRadius: compact ? 4 : 6).fill(chosen ? Theme.raised : .clear))
                        .shadow(color: chosen && !compact ? .black.opacity(0.10) : .clear, radius: 1, y: 1)
                        .overlay(RoundedRectangle(cornerRadius: compact ? 4 : 6)
                            .stroke(chosen && !compact ? Theme.lineStrong.opacity(0.6) : .clear, lineWidth: 0.5))
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label ?? "")
        .padding(compact ? 0 : 2)
        .background(RoundedRectangle(cornerRadius: compact ? 6 : 8).fill(compact ? Color.clear : Theme.track))
        .overlay(RoundedRectangle(cornerRadius: compact ? 6 : 8).stroke(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: compact ? 6 : 8))
        .opacity(enabled ? 1 : 0.4)
        .disabled(!enabled)
    }
}

/// Uppercase mono tag (mockup `.badge`): plan name, "Not applicable".
struct TagBadge: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(Theme.mono(9.5)).tracking(0.8).foregroundStyle(Theme.ink2)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.lineStrong))
            .fixedSize()
    }
}

/// Neutral button (mockup `.btn.ghost`).
struct GhostButtonStyle: ButtonStyle {
    var tint: Color = Theme.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint)
            .padding(.horizontal, 13).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Match the visible tile size of the icon, excluding its macOS safe area.
struct AppMark: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage).resizable()
            .frame(width: size * 1024 / 824, height: size * 1024 / 824)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
            .accessibilityHidden(true)
    }
}
