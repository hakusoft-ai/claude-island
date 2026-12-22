import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Compact weekly row, or the full Bars / Rings row with its own reset.
struct WindowMeter: View {
    let window: UsageWindow
    let style: Preferences.PopoverStyle
    let context: CardContext
    let hinted: Bool
    var sharedReset = false

    private var colour: Color {
        Theme.status(percent: window.usedPercent, threshold: context.threshold, windowId: window.id)
    }

    var body: some View {
        let compact = style == .pace
        let shown = context.displayed(window)
        let status = PaceStatus.of(window, hinted: hinted, threshold: context.threshold)
        VStack(alignment: .leading, spacing: 5) {
            if window.hasReset(now: context.now) {
                HStack {
                    Text(window.label).font(Theme.label)
                    Spacer()
                    Label(context.codex ? "Reset · waiting for Codex" : "Reset · refreshing", systemImage: "arrow.clockwise")
                        .font(Theme.caption).foregroundStyle(Theme.signal)
                }
            } else {
                HStack(spacing: 12) {
                    if style == .rings {
                        MeterRing(fraction: shown / 100, colour: colour, text: "", size: 36, lineWidth: 4)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(window.kind == .weeklyAll && compact ? "All models" : window.label)
                                .font(.system(size: compact ? 13 : 14, weight: compact ? .medium : .semibold))
                                .lineLimit(2).minimumScaleFactor(0.86)
                            if !sharedReset, context.source.isLive(window) { LiveTag() }
                        }
                        if !sharedReset, let reset = context.reset(window) {
                            Text(reset).font(Theme.caption).foregroundStyle(Theme.ink3)
                        }
                    }
                    .frame(width: style == .rings ? nil : sharedReset ? 82 : 136, alignment: .leading)
                    if style == .rings { Spacer() }
                    else { SegmentedMeter(fraction: shown / 100, colour: colour) }
                    HStack(spacing: 4) {
                        if status != .ok { StatusGlyph(status: status, size: 12) }
                        Text(UsageFormat.percent(shown)).font(.system(size: compact ? 13 : 17, weight: .semibold, design: .monospaced))
                            .foregroundStyle(status == .limit ? Theme.crit : status == .near ? Theme.warnText : Theme.ink)
                    }
                    .frame(minWidth: 40, alignment: .trailing)
                    .fixedSize()
                }
                if let source = context.source.line(window) {
                    HStack(spacing: 6) {
                        if sharedReset, context.source.isLive(window) { LiveTag() }
                        SourceLine(text: source)
                    }
                }
                if hinted || window.usedPercent >= 100 {
                    ForecastText(window: window, context: context, projection: nil)
                }
            }
        }
        .padding(.vertical, compact ? 7 : 12)
        .accessibilityElement(children: .combine)
        .help(context.source.line(window) ?? window.label)
    }
}

/// One drawing pass for all 50 segments. A partial segment keeps small
/// percentages visible instead of rounding them down to an empty meter.
struct SegmentedMeter: View {
    let fraction: Double
    let colour: Color
    var height: CGFloat = 12
    var track: Color = Theme.surface3

    var body: some View {
        Canvas { ctx, size in
            let stride = size.width / 50
            let bar = max(1, stride - min(2, stride * 0.4))
            for index in 0..<50 {
                let rect = CGRect(x: CGFloat(index) * stride, y: 0, width: bar, height: size.height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 0.7), with: .color(track))
                let progress = min(1, max(0, fraction * 50 - Double(index)))
                if progress > 0 {
                    let fill = CGRect(x: rect.minX, y: 0, width: max(1, bar * progress), height: rect.height)
                    ctx.fill(Path(roundedRect: fill, cornerRadius: 0.7), with: .color(colour))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// 8 pt track with the even-pace tick (mockup `.track` / `.tick`).
struct MeterTrack: View {
    let fraction: Double
    let colour: Color
    var tick: Double?
    var height: CGFloat = Theme.trackHeight
    var trackColour: Color = Theme.surface3

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(trackColour)
                Capsule().fill(colour).frame(width: geo.size.width * min(1, max(0, fraction)))
                if let tick {
                    Rectangle().fill(Theme.ink).frame(width: 2, height: height + 8)
                        .offset(x: geo.size.width * min(1, max(0, tick)) - 1)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// 74 pt ring, stroke 7, even-pace tick at the elapsed angle (mockup `ring()`).
struct MeterRing: View {
    let fraction: Double
    let colour: Color
    let text: String
    var tick: Double?
    /// Island ring (glance-data.html B): a 1.4 pt cut-out across the stroke at this elapsed fraction. nil draws nothing.
    var paceFraction: Double?
    var size: CGFloat = 74
    var lineWidth: CGFloat = 7

    var body: some View {
        ZStack {
            Circle().stroke(Theme.surface3, lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(colour, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let tick {
                Rectangle().fill(Theme.ink).frame(width: 2, height: lineWidth + 4)
                    .offset(y: -size / 2).rotationEffect(.degrees(360 * min(1, max(0, tick))))
            }
            if let paceFraction { paceCut(paceFraction) }
            if !text.isEmpty { Text(text).font(Theme.mono(size * 0.22, weight: .medium)) }
        }
        .frame(width: size, height: size)
    }
}

extension MeterRing {
    /// Same geometry as `MenuBarRing`: a thin notch across the stroke, 0 at 12 o'clock, clockwise.
    private func paceCut(_ pace: Double) -> some View {
        Canvas { context, canvas in
            let centre = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            let radius = canvas.width / 2 - lineWidth / 2
            let angle = (-90 + 360 * min(1, max(0, pace))) * .pi / 180
            var cut = Path()
            cut.move(to: CGPoint(x: centre.x + (radius - lineWidth / 2 - 1) * cos(angle), y: centre.y + (radius - lineWidth / 2 - 1) * sin(angle)))
            cut.addLine(to: CGPoint(x: centre.x + (radius + lineWidth / 2 + 1) * cos(angle), y: centre.y + (radius + lineWidth / 2 + 1) * sin(angle)))
            context.stroke(cut, with: .color(Theme.islandBackground), style: StrokeStyle(lineWidth: 1.4))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct SpendRow: View {
    let spend: Spend
    var body: some View {
        HStack {
            Text("Extra usage").font(Theme.label)
            Spacer()
            Text(spend.formatted()).font(Theme.mono(12))
        }
        .cardChrome()
    }
}

/// First load: skeleton meters, no numbers (§7.2 row 5).
struct SkeletonMeters: View {
    var count = 3
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.surface2).frame(height: 72)
            }
        }
        .opacity(dim ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.3).repeatForever()) { dim = true }
        }
    }
}
