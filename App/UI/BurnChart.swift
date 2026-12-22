import SwiftUI
import TokenMonitorServices

/// Solid history and dashed extrapolation. The vertical axis always means
/// usage, even when the user counts down the remaining allowance.
struct BurnChart: View {
    let series: BurnSeries
    let format: UsageFormat
    let colour: Color
    @State private var hoverX: CGFloat?

    private var weekly: Bool { series.info.resetsAt.timeIntervalSince(series.info.windowStart) > 86_400 }

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 37, width = size.width - left - 20
            guard width > 0 else { return }
            let top: CGFloat = 10, base = size.height - 23
            func position(_ p: CGPoint) -> CGPoint {
                CGPoint(x: left + p.x * width, y: base - min(max(0, p.y), 1) * (base - top))
            }
            func line(_ start: CGPoint, _ end: CGPoint, _ colour: Color, dash: [CGFloat] = [], weight: CGFloat = 1) {
                var path = Path()
                path.move(to: start)
                path.addLine(to: end)
                context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: weight, lineCap: .round, dash: dash))
            }
            func label(_ text: String, at point: CGPoint, anchor: UnitPoint = .center) {
                context.draw(Text(text).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.ink3),
                             at: point, anchor: anchor)
            }
            func disc(_ point: CGPoint, radius: CGFloat, colour: Color) {
                context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                    width: radius * 2, height: radius * 2)), with: .color(colour))
            }
            for value in [0.0, 0.5, 1.0] {
                let start = position(CGPoint(x: 0, y: value))
                label(UsageFormat.percent(value * 100), at: CGPoint(x: 0, y: start.y), anchor: .leading)
                line(start, CGPoint(x: left + width, y: start.y), Theme.lineStrong.opacity(0.72), dash: value == 0 ? [] : [2, 4])
            }
            let divisions = weekly ? 7 : 5
            for index in 0...divisions {
                let t = CGFloat(index) / CGFloat(divisions)
                let date = series.date(at: t)
                let title = weekly ? format.weekday(date) : format.clock(date).uppercased()
                label(title, at: CGPoint(x: min(left + width * t, size.width - 24), y: size.height - 6))
            }

            let now = position(series.current)
            let points = series.points.map(position)
            if let first = points.first, points.count > 1 {
                var trail = Path()
                trail.addLines(points)
                var area = trail
                area.addLine(to: CGPoint(x: now.x, y: base))
                area.addLine(to: CGPoint(x: first.x, y: base))
                area.closeSubpath()
                let gradient = Gradient(colors: [colour.opacity(0.31), colour.opacity(0.015)])
                context.fill(area, with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: min(now.y, base - 1)),
                                                         endPoint: CGPoint(x: 0, y: base)))
                context.stroke(trail, with: .color(colour), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }
            if let projected = series.projection {
                let end = position(projected)
                line(now, end, colour.opacity(0.85), dash: [4, 5], weight: 2)
                disc(end, radius: 4, colour: colour)
                disc(end, radius: 2.4, colour: Theme.surface)
            }
            line(CGPoint(x: now.x, y: top), CGPoint(x: now.x, y: base), colour.opacity(0.65), dash: [2, 3])
            context.draw(Text("Now").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink2),
                         at: CGPoint(x: now.x, y: now.y > 39 ? 18 : now.y + 20))
            disc(now, radius: 9, colour: colour.opacity(0.16))
            disc(now, radius: 6, colour: Theme.surface)
            disc(now, radius: 4, colour: colour)

            if let hoverX, let sample = series.reading(at: (hoverX - left) / width) {
                let point = position(sample)
                let time = series.date(at: sample.x)
                let date = weekly ? format.weekday(time) + " " : ""
                let unit = sample.x > series.current.x ? "projected" : "used"
                let title = "\(date)\(format.clock(time)) · \(UsageFormat.percent(sample.y * 100)) \(unit)"
                let text = context.resolve(Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.surface))
                let boxWidth = text.measure(in: size).width + 16
                let x = max(0, min(point.x - boxWidth / 2, size.width - boxWidth))
                let box = CGRect(x: x, y: point.y > 38 ? point.y - 35 : point.y + 11, width: boxWidth, height: 24)
                line(CGPoint(x: point.x, y: top), CGPoint(x: point.x, y: base), Theme.ink3, dash: [2, 3])
                disc(point, radius: 3, colour: colour)
                context.fill(Path(roundedRect: box, cornerRadius: 6), with: .color(Theme.ink))
                context.draw(text, at: CGPoint(x: box.midX, y: box.midY))
            }
        }
        .frame(height: 116)
        .onContinuousHover { phase in
            if case .active(let point) = phase { hoverX = point.x } else { hoverX = nil }
        }
        .accessibilityLabel("Usage so far \(UsageFormat.percent(series.current.y * 100))")
    }
}
