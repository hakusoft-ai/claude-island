import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

private extension IslandContent.Tone {
    var colour: Color {
        switch self {
        case .normal: return Theme.islandText
        case .muted: return Theme.islandMuted
        case .warn: return Theme.warn
        case .crit: return Theme.crit
        case .accent: return Theme.signal
        case .good: return Color(nsColor: NSColor(hex: 0x4CC27A))
        case .credit: return Theme.islandCredit
        }
    }
}

private extension IslandContent.Status {
    var colour: Color { self == .limit ? Theme.crit : self == .near ? Theme.warn : Theme.islandText }
}

/// Light spilling out from under the island's edge (near-limit-glow.html A): amber from the threshold, wider and
/// brighter toward 100 %, red from 90 %. Sits behind the island, outside its clip; `level` is the breath, 0...1.
struct IslandHalo: View {
    let shape: AnyShape
    let glow: NearLimitGlow
    let level: Double

    var body: some View {
        let colour = glow.red ? Theme.crit : Theme.warn
        // The two blurred shadows are drawn once at full strength; the breath is one opacity over the flattened result
        // (0.12 at rest, 1 at the peak, the same ramp the shadows' own alpha used to follow).
        shape.fill(Color.black)
            .shadow(color: colour.opacity(0.9), radius: 5 + 5 * glow.intensity)
            .shadow(color: colour.opacity(0.7), radius: 12 + 16 * glow.intensity)
            .compositingGroup()
            .opacity(0.12 + 0.88 * level)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The approved "Dual Dial" mark (mockup `MARK`), drawn from points so there is no arc-direction guesswork.
struct IslandMark: View {
    var size: CGFloat = 15
    var colour: Color = Theme.islandText

    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 16
            func arc(from: Double, to: Double) -> Path {
                var path = Path()
                let steps = 40
                for step in 0...steps {
                    let angle = (from + (to - from) * Double(step) / Double(steps)) * .pi / 180
                    let point = CGPoint(x: (8 + 6.2 * cos(angle)) * k, y: (8.8 + 6.2 * sin(angle)) * k)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                return path
            }
            let round = StrokeStyle(lineWidth: 1.8 * k, lineCap: .round, lineJoin: .round)
            context.stroke(arc(from: 135, to: 405), with: .color(colour.opacity(0.35)), style: round)   // 270° clockwise to 45°
            context.stroke(arc(from: 135, to: 305), with: .color(colour), style: round)
            var needle = Path()
            needle.move(to: CGPoint(x: 8 * k, y: 8.8 * k)); needle.addLine(to: CGPoint(x: 9.14 * k, y: 4.55 * k))
            context.stroke(needle, with: .color(colour), style: StrokeStyle(lineWidth: 1.5 * k, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: 6.5 * k, y: 7.3 * k, width: 3 * k, height: 3 * k)), with: .color(colour))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Near-limit and limit state as a shape, not only a colour (D-53): a warning triangle, or a
/// filled circle with a dash. Same 12-unit drawing as `StatusGlyph`, knocked out in the island's black.
struct IslandStatusGlyph: View {
    let status: IslandContent.Status
    var size: CGFloat = 11

    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 12
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            let colour = status.colour
            if status == .limit {
                context.fill(Path(ellipseIn: CGRect(x: 1.2 * k, y: 1.2 * k, width: 9.6 * k, height: 9.6 * k)), with: .color(colour))
                var dash = Path()
                dash.move(to: point(3.8, 6)); dash.addLine(to: point(8.2, 6))
                context.stroke(dash, with: .color(.black), style: StrokeStyle(lineWidth: 1.5 * k, lineCap: .round))
            } else {
                var tri = Path()
                tri.move(to: point(6, 1.8)); tri.addLine(to: point(10.6, 10)); tri.addLine(to: point(1.4, 10)); tri.closeSubpath()
                context.fill(tri, with: .color(colour))
                var bang = Path()
                bang.move(to: point(6, 5)); bang.addLine(to: point(6, 7.3))
                context.stroke(bang, with: .color(.black), style: StrokeStyle(lineWidth: 1.3 * k, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Compact island (mockup `.island`, 368×32). On a notched display the content sits only in the two
/// visible wings, never under the physical notch (D-25); each side is one line that shrinks to fit.
struct NotchCompactView: View {
    let content: IslandContent
    let notchWidth: CGFloat
    let live: LiveFeedMonitor.Status
    /// Top row of the expanded island: app name on the left, window label beside the value (app-name.html, 1).
    var expanded = false

    private var compact: IslandContent.Compact { content.compact }
    private var colour: Color { compact.tone.colour }

    var body: some View {
        HStack(spacing: 0) {
            if !expanded, let wings = compact.wings {
                // mockups/claude-and-codex.html 2: Claude on the left wing, Codex on the right, each ring + name + value.
                wing(wings.left).frame(maxWidth: .infinity, alignment: .leading)
                if notchWidth > 0 { Color.clear.frame(width: notchWidth) }
                wing(wings.right, ringTrailing: true).frame(maxWidth: .infinity, alignment: .trailing)
            } else if !expanded, case .ring(_, let fraction, let label) = compact.lead,
                      let detail = compact.detail, compact.right.hasSuffix("%") {
                let tint = compact.tone == .normal ? Theme.signal : colour
                HStack(spacing: 6) {
                    if case .live = live { LiveDot(status: live) }
                    MeterRing(fraction: fraction, colour: tint, text: "", paceFraction: compact.paceFraction, size: 15, lineWidth: 2.4)
                    Text(compact.right).font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if notchWidth > 0 { Color.clear.frame(width: notchWidth) }
                HStack(spacing: 5) {
                    if compact.status != .ok { IslandStatusGlyph(status: compact.status) }
                    else if compact.paceDot == .warn { Image(systemName: "arrow.up.right").font(.system(size: 12)).foregroundStyle(Theme.warn) }
                    else { Image(systemName: "arrow.counterclockwise.circle").font(.system(size: 13)) }
                    Text(detail).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(Theme.islandText)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .help(label)
            } else {
                leading.frame(maxWidth: .infinity, alignment: .leading)
                if notchWidth > 0 { Color.clear.frame(width: notchWidth) }
                trailing.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .opacity(compact.dimmed ? 0.55 : 1)
    }

    @ViewBuilder private var leading: some View {
        HStack(spacing: 5) {
            switch compact.lead {
            case .mark:
                IslandMark()
            case .warning:
                IslandStatusGlyph(status: .near, size: 15)
            case .reset(let label):
                Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.signal)
                if !expanded { windowLabel(label) }
            case .ring(_, let fraction, let label):
                if !expanded, case .live = live { LiveDot(status: live) }
                MeterRing(fraction: fraction, colour: (compact.ringTone ?? compact.tone).colour, text: "", paceFraction: compact.paceFraction, size: 16, lineWidth: 2.6)
                if !expanded { windowLabel(label) }
            }
            if expanded {
                Text(content.expandedHeader.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.islandText)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if case .live = live { IslandLiveTag() }
            }
        }
    }

    /// `ring Claude 3%` on the left, `Codex 94% ring` on the right. The ring and value take the service's colour until
    /// the near-limit or limit tone replaces it; Claude's stale phases dim it. Claude with no reading shows its word and no ring.
    /// The whole wing shrinks by `wing.scale` toward its outer edge so it never reaches the notch (the scale is measured in the package).
    private func wing(_ wing: IslandContent.Wing, ringTrailing: Bool = false) -> some View {
        let ring = wing.fraction.map { fraction in
            MeterRing(fraction: fraction, colour: wing.ringTone?.colour ?? (wing.tone == .normal ? Theme.service(wing.service) : wing.tone.colour),
                      text: "", paceFraction: nil, size: 16, lineWidth: 2.6)
        }
        return HStack(spacing: 4) {
            if !ringTrailing { ring }
            Text(wing.service.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.islandMuted).lineLimit(1)
            Text(wing.value).font(wing.isWord ? .system(size: 11.5) : Theme.mono(12))
                .foregroundStyle(wing.tone == .normal ? Theme.islandText : wing.tone.colour).lineLimit(1)
            if ringTrailing { ring }
        }
        .fixedSize()
        .scaleEffect(wing.scale, anchor: ringTrailing ? .trailing : .leading)
        .frame(width: wing.naturalWidth * wing.scale, alignment: ringTrailing ? .trailing : .leading)   // layout follows the scaled size
        .opacity(wing.dimmed ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    private func windowLabel(_ label: String) -> some View {
        Text(label).font(.system(size: 10.5)).foregroundStyle(Theme.islandMuted).lineLimit(1).minimumScaleFactor(0.7)
    }

    @ViewBuilder private var trailing: some View {
        HStack(spacing: 3) {
            let header = content.expandedHeader
            if expanded, let verdict = header.verdict {
                // island-header.html 1: a coloured verdict, then the value (none at the limit: the verdict says when).
                Text(verdict.text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(verdict.tone.colour)
                    .lineLimit(1).minimumScaleFactor(0.75).padding(.trailing, 4)
                if let value = header.value {
                    Text(value).font(Theme.mono(12)).foregroundStyle(Theme.islandText).lineLimit(1)
                }
            } else {
                if compact.status != .ok, compact.lead != .warning { IslandStatusGlyph(status: compact.status) }
                // glance-data.html B: a dot says on pace / over pace; near and limit keep their shape glyph (D-53).
                if !expanded, let dotTone = compact.paceDot {
                    Circle().fill(dotTone.colour).frame(width: 6, height: 6).padding(.trailing, 2).accessibilityHidden(true)
                }
                Text(compact.right)
                    .font(compact.rightIsWord ? .system(size: 11.5) : Theme.mono(12))
                    .foregroundStyle(colour)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .layoutPriority(1)
                // glance-data.html A: when it resets, beside the value; this shrinks before the value does.
                if !expanded, let detail = compact.detail {
                    Text("· \(detail)").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Theme.islandMuted).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
    }
}

/// "● LIVE" beside the name in the expanded header while a Claude Code session streams (island-header.html 1).
struct IslandLiveTag: View {
    private let green = Color(nsColor: NSColor(hex: 0x3FCF7E))
    var body: some View {
        Text("● LIVE").font(Theme.mono(8.5)).foregroundStyle(green)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(green.opacity(0.14)))
            .fixedSize()
            .accessibilityLabel("Claude Code live")
    }
}

/// Expanded island (560 wide). Per-phase message and action (mockup `island(ms)`), or an optional
/// note line above one row per window: label 96, track 6 pt, percent 52, reset 112.
struct NotchExpandedView: View {
    let content: IslandContent
    let updated: String
    let seriesColour: (String) -> Color
    let action: (Banner.Action) -> Void
    let openDetails: () -> Void

    var body: some View {
        Group {
            switch content.panel {
            case .message(let title, let caption, let button): message(title, caption, button)
            case .fetching(let text):
                Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.islandMuted).padding(.top, 14).frame(maxWidth: .infinity, alignment: .leading)
            case .rows(let note, let rows): list(note, rows)
            }
        }
        .foregroundStyle(Theme.islandText)
        .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 14)
    }

    private func message(_ title: String, _ caption: String, _ button: IslandContent.Button?) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(caption).font(.system(size: 12)).foregroundStyle(Theme.islandMuted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let button {
                Button { action(button.action) } label: {
                    Text(button.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.surface)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Theme.signal, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(button.title)
            }
        }
        .padding(.top, 10)
    }

    /// Service name with the plan and the age of a local reading.
    private func groupHeader(_ group: IslandContent.Group) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.service(group.service)).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(group.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.islandText)
            Spacer(minLength: 8)
            if let detail = group.detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.islandMuted).lineLimit(1).minimumScaleFactor(0.8)
            }
            if let button = group.button {
                // Claude has no reading: its own action stays reachable beside Codex's rows.
                Button { action(button.action) } label: {
                    Text(button.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.surface)
                        .padding(.horizontal, 9).padding(.vertical, 2)
                        .background(Theme.signal, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(button.title)
            }
        }
        .opacity(group.dimmed ? 0.55 : 1)
        .padding(.top, 2)
        .accessibilityElement(children: group.button == nil ? .combine : .contain)
    }

    private func rowView(_ row: IslandContent.Row, dimmed: Bool) -> some View {
        HStack(spacing: 12) {
            Text(row.label).frame(width: 96, alignment: .leading).foregroundStyle(Theme.islandMuted).lineLimit(1).minimumScaleFactor(0.8)
            SegmentedMeter(fraction: row.fraction, colour: row.status == .ok ? seriesColour(row.id) : row.status.colour,
                           height: 8, track: Theme.islandTrack)
            HStack(spacing: 3) {
                Spacer(minLength: 0)
                if row.status != .ok, !row.hasReset { IslandStatusGlyph(status: row.status, size: 10) }
                Text(row.valueText).font(Theme.mono(12)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: 52)
            Text(row.resetText).font(.system(size: 11)).foregroundStyle(Theme.islandMuted).lineLimit(1).minimumScaleFactor(0.8)
                .minimumScaleFactor(0.85)            // "Resets Mon 10:45 am" is the longest form
                .frame(width: 112, alignment: .trailing)
        }
        .font(.system(size: 12))
        .opacity(dimmed ? 0.55 : 1)
    }

    private func list(_ note: IslandContent.Note?, _ rows: [IslandContent.Row]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let forecast = content.forecast {
                // Run-out forecast copy, variant A: the full sentence under the header, how early on the right.
                HStack(spacing: 12) {
                    Text(forecast.text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.warn)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Text(forecast.detail).font(.system(size: 11)).foregroundStyle(Theme.islandMuted).lineLimit(1).fixedSize()
                }
                .padding(.bottom, 2)
                .accessibilityElement(children: .combine)
            }
            if let note {
                Text(note.text).font(.system(size: 11.5)).foregroundStyle(note.tone.colour).padding(.bottom, 2)
            }
            if let groups = content.groups {
                // mockups/claude-and-codex.html 2: a small header per service, then its rows.
                ForEach(groups) { group in
                    groupHeader(group)
                    ForEach(group.rows) { row in rowView(row, dimmed: content.compact.dimmed || group.dimmed) }
                }
            } else {
                ForEach(rows) { row in rowView(row, dimmed: content.compact.dimmed) }
            }
            HStack {
                Text(updated).font(.system(size: 11)).foregroundStyle(Theme.islandMuted)
                Spacer()
                Button("Open details", action: openDetails).buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Theme.signal)
            }
            .padding(.top, 4)
        }
    }
}
