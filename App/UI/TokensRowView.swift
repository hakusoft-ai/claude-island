import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// The folded "Tokens" row under a service in the popover (mockups/token-usage.html, variant A): today's new tokens on
/// one line; opened, each active session with its context fill, then the totals per interval. Counting and wording come
/// from `TokenFormat`; this only lays it out.
struct TokensRowView: View {
    let service: ServiceKind
    let model: TokensModel
    let preferences: Preferences
    let now: Date
    let openSettings: () -> Void

    private static let maxSessions = 3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expanded: Bool {
        get { service == .claude ? preferences.claudeTokensExpanded : preferences.codexTokensExpanded }
        nonmutating set {
            if service == .claude { preferences.claudeTokensExpanded = newValue } else { preferences.codexTokensExpanded = newValue }
        }
    }

    private var serviceName: String { service == .claude ? "Claude Code" : "Codex" }

    var body: some View {
        if let tally = model.current(now: now) {
            let summary = tally.readable ? TokenFormat.foldedSummary(tally, now: now) : "Can't read \(serviceName) logs"
            let folds = tally.readable && summary != "No tokens yet today"
            let open = folds && expanded
            VStack(alignment: .leading, spacing: 0) {
                header(tally, summary: summary, folds: folds, open: open)
                if open { details(tally).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            .accessibilityElement(children: .contain)
        } else if model.tally != nil {
            // After midnight the old scan's "today" is wrong: keep the row's height until the fresh scan lands.
            HStack(spacing: 8) {
                Image(systemName: "number").font(.system(size: 14)).accessibilityHidden(true)
                Text("Tokens").font(.system(size: 13.5, weight: .semibold)).fixedSize()
                Spacer(minLength: 3)
                Text("Updating…").font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Tokens, updating")
        }
    }

    private func header(_ tally: TokenTally, summary: String, folds: Bool, open: Bool) -> some View {
        Button {
            if folds { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { expanded.toggle() } } else if !tally.readable { openSettings() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "number").font(.system(size: 14)).accessibilityHidden(true)
                Text("Tokens").font(.system(size: 13.5, weight: .semibold)).fixedSize()
                Spacer(minLength: 3)
                HStack(spacing: 6) {
                    if !tally.activeSessions.isEmpty { LiveDot(status: .live(lastAt: now), size: 6) }
                    Text(summary).font(.system(size: 12)).foregroundStyle(tally.readable ? Theme.ink3 : Theme.warnText)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if folds || !tally.readable {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink3)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tokens, \(summary)")
        .accessibilityValue(folds ? (open ? "expanded" : "collapsed") : "")
        .accessibilityHint(folds ? "Shows or hides the details" : (tally.readable ? "" : "Opens Settings"))
    }

    @ViewBuilder private func details(_ tally: TokenTally) -> some View {
        let shown = tally.activeSessions.prefix(Self.maxSessions)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown)) { SessionRow(session: $0, service: service, idleAge: nil) }
            // Nothing active: the last session stays listed, grey dot and its age, so its context figure is still there.
            if shown.isEmpty, let last = tally.lastSession {
                SessionRow(session: last, service: service, idleAge: TokenFormat.age(since: last.lastTurnAt, now: now))
            }
            if tally.activeSessions.count > shown.count {
                Text("\(tally.activeSessions.count - shown.count) more active")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.signal)
                    .padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            }
            totals(tally)
        }
        .padding(.bottom, 12)
    }

    private func totals(_ tally: TokenTally) -> some View {
        let rows = Array(zip(model.intervals, tally.totals))
        return VStack(alignment: .leading, spacing: 0) {
            Grid(alignment: .trailing, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    Color.clear.frame(height: 1).gridColumnAlignment(.leading)
                    columnHeader("NEW")
                    columnHeader("CACHED")
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(row.0.label).font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                        Text(TokenFormat.count(row.1.new)).font(Theme.mono(11.5)).foregroundStyle(Theme.ink)
                            .frame(width: 76, alignment: .trailing).padding(.vertical, 5)
                        Text(TokenFormat.count(row.1.cached)).font(Theme.mono(11.5)).foregroundStyle(Theme.ink3)
                            .frame(width: 76, alignment: .trailing).padding(.vertical, 5)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text(service == .claude ? "New is input, output and cache writes. Cached is context re-read each turn."
                                    : "New is fresh input and output. Cached is context re-read each turn.")
                .font(.system(size: 10.5)).foregroundStyle(Theme.ink3).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func columnHeader(_ text: String) -> some View {
        Text(text).font(Theme.mono(9)).tracking(0.8).foregroundStyle(Theme.ink3)
            .frame(width: 76, alignment: .trailing).padding(.bottom, 2)
    }
}

private struct SessionRow: View {
    let session: TokenSession
    let service: ServiceKind
    /// Set for an idle session: grey dot without a ring, and the age after the model name.
    let idleAge: String?

    private var modelName: String? {
        guard let raw = session.model, !raw.isEmpty else { return nil }
        guard service == .claude else { return raw }
        return ModelAlias.key(id: raw, displayName: nil).map(ModelAlias.displayLabel(forKey:)) ?? raw
    }

    private var fraction: Double? {
        guard let window = session.contextWindow, window > 0 else { return nil }
        return min(1, Double(session.contextTokens) / Double(window))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Group {
                    if idleAge != nil { Circle().fill(Theme.ink4).frame(width: 6, height: 6) }
                    else { LiveDot(status: .live(lastAt: session.lastTurnAt), size: 6) }
                }
                .offset(y: -1)
                Text(session.project).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                if let label = [modelName, idleAge].compactMap({ $0 }).joined(separator: " · ") as String?, !label.isEmpty {
                    Text(label).font(.system(size: 11)).foregroundStyle(Theme.ink3).lineLimit(1) }
                Spacer(minLength: 6)
                Text(TokenFormat.count(session.newTokens)).font(Theme.mono(12)).foregroundStyle(Theme.ink)
                Text("new").font(.system(size: 11)).foregroundStyle(Theme.ink3)
            }
            HStack(spacing: 10) {
                if let fraction {
                    Capsule().fill(Theme.surface3).frame(height: 4)
                        .overlay(alignment: .leading) {
                            GeometryReader { proxy in
                                Capsule().fill(barColour(fraction)).frame(width: proxy.size.width * fraction)
                            }
                        }
                    Text("\(TokenFormat.count(session.contextTokens)) / \(TokenFormat.count(session.contextWindow ?? 0))")
                        .font(Theme.mono(10.5)).foregroundStyle(textColour(fraction)).fixedSize()
                } else {
                    Text("\(TokenFormat.count(session.contextTokens)) in context")
                        .font(Theme.mono(10.5)).foregroundStyle(Theme.ink3)
                }
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func barColour(_ fraction: Double) -> Color { fraction >= 0.95 ? Theme.crit : fraction >= 0.8 ? Theme.warn : Theme.plot }
    private func textColour(_ fraction: Double) -> Color { fraction >= 0.95 ? Theme.crit : fraction >= 0.8 ? Theme.warnText : Theme.ink3 }
}
