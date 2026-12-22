import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// One provider's "API keys" group under its service in the popover (mockups/api-keys-grouped.html, variant A): a folded
/// line with the count, the spend and the worst flag; opened, the keys with problems first. All copy comes from
/// `APIKeysGroup`; this only lays it out.
struct APIKeysGroupView: View {
    let provider: APIKeyProvider
    let model: APIKeysModel
    let preferences: Preferences
    let now: Date
    let openSettings: () -> Void
    @Binding var showAll: Bool

    private static let locale = Locale(identifier: "en_US")   // the copy is English-only, and so is its "$"

    private var expanded: Bool {
        get { provider == .anthropic ? preferences.anthropicKeysExpanded : preferences.openAIKeysExpanded }
        nonmutating set {
            if provider == .anthropic { preferences.anthropicKeysExpanded = newValue } else { preferences.openAIKeysExpanded = newValue }
        }
    }

    var body: some View {
        let group = APIKeysGroup.make(provider: provider, state: model.state, budgets: preferences.apiKeyBudgets, period: preferences.apiKeyPeriod,
                                      showInactive: preferences.apiKeysShowInactive, showAll: showAll, now: now, format: UsageFormat(),
                                      locale: Self.locale)
        Group {
            if let connect = group.connectText { ConnectRow(text: connect, button: group.connectButton ?? "", action: openSettings) }
            else { card(group) }
        }
        .padding(.bottom, 2)
    }

    private func card(_ group: APIKeysGroup) -> some View {
        let open = group.folds && expanded
        return VStack(alignment: .leading, spacing: 0) {
            header(group, open: open)
            if open {
                list(group)
                Button("Manage budgets", action: openSettings)
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.signal).padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private func header(_ group: APIKeysGroup, open: Bool) -> some View {
        Button {
            if group.folds { expanded.toggle() } else if group.opensSettings { openSettings() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "key").font(.system(size: 14)).accessibilityHidden(true)
                Text(group.title).font(.system(size: 13.5, weight: .semibold)).fixedSize()
                Spacer(minLength: 3)
                Text(group.summary).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if let flag = group.flag, flag.tone != .normal { FlagPill(flag: flag) }
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink3)
            }
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Hide API keys") { preferences.apiKeysVisibleInPopover = false }
        }
        .accessibilityLabel(group.spoken)
        .accessibilityValue(group.folds ? (open ? "expanded" : "collapsed") : "")
        .accessibilityHint(group.folds ? "Shows or hides the keys" : (group.opensSettings ? "Opens Settings" : ""))
    }

    @ViewBuilder private func list(_ group: APIKeysGroup) -> some View {
        if let empty = group.emptyText {
            Text(empty).font(Theme.caption).foregroundStyle(Theme.ink3).padding(.horizontal, 11).padding(.vertical, 7).divided()
        }
        ForEach(group.rows) { KeyRow(row: $0) }
        if group.toggle != nil || group.lagNote != nil {
            HStack(alignment: .firstTextBaseline) {
                if let toggle = group.toggle {
                    Button { showAll.toggle() } label: {
                        Text(toggle).font(.system(size: 11.5)).foregroundStyle(Theme.signal).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 8)
                if let note = group.lagNote { Text(note).font(.system(size: 10.5)).foregroundStyle(Theme.ink3).lineLimit(1) }
            }
            .padding(.horizontal, 11).padding(.vertical, 7).divided()
        }
        ForEach([group.spendNote, group.staleNote].compactMap { $0 }, id: \.self) { note in
            Text(note).font(Theme.caption).foregroundStyle(Theme.warnText).padding(.horizontal, 11).padding(.vertical, 7).divided()
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The small pill on the right of the header: red or amber on a wash, or a quiet green check.
private struct FlagPill: View {
    let flag: APIKeysGroup.Flag

    var body: some View {
        Text(flag.text).font(.system(size: 10, weight: .semibold)).lineLimit(1).fixedSize()
            .foregroundStyle(colour)
            .padding(.horizontal, flag.tone == .normal ? 0 : 7).padding(.vertical, 3)
            .background(Capsule().fill(wash))
    }

    private var colour: Color {
        switch flag.tone {
        case .normal: return Theme.ok
        case .warn: return Theme.warnText
        case .crit: return Theme.crit
        }
    }

    private var wash: Color {
        switch flag.tone {
        case .normal: return .clear
        case .warn: return Theme.warnWash
        case .crit: return Theme.critWash
        }
    }
}

/// "No OpenAI keys connected · Connect in Settings ›": a dashed line, no group.
private struct ConnectRow: View {
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
            Spacer(minLength: 4)
            Button(action: action) { Text(button).font(.system(size: 11.5)).foregroundStyle(Theme.signal) }.buttonStyle(.plain)
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

private struct KeyRow: View {
    let row: APIKeysGroup.Row

    private var tone: Color {
        switch row.tone {
        case .normal: return row.isInactive ? Theme.ink3 : Theme.ink
        case .warn: return Theme.warn
        case .crit: return Theme.crit
        }
    }

    private var bar: Color { row.tone == .normal ? Theme.signal : tone }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(row.isInactive ? Theme.ink3 : Theme.ink)
                        .lineLimit(1).truncationMode(.tail)
                    if let hint = row.hint { Text(hint).font(Theme.mono(10)).foregroundStyle(Theme.ink3).lineLimit(1).fixedSize() }
                }
                Spacer(minLength: 4)
                Text(row.right).font(Theme.mono(11.5)).foregroundStyle(tone).lineLimit(1).fixedSize()
            }
            if let fraction = row.barFraction {
                MeterTrack(fraction: fraction, colour: bar, height: 4).padding(.vertical, 2)
            }
            Text(row.meta).font(.system(size: 10.5)).foregroundStyle(Theme.ink3).lineLimit(1).minimumScaleFactor(0.9)
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(row.tone == .crit ? Theme.critWash.opacity(0.6) : Color.clear)
        .divided()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}

private extension View {
    /// The hairline above a block (mockup `border-top`).
    func divided() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
