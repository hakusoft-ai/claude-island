import SwiftUI
import TokenMonitorCore

/// Shared state for the lead badge and compact warning glyphs.
enum PaceStatus {
    case ok, pace, near, limit

    var label: String {
        switch self {
        case .ok: return "On track"
        case .pace: return "Over pace"
        case .near: return "Near limit"
        case .limit: return "Limit reached"
        }
    }

    var colour: Color {
        switch self {
        case .ok: return Theme.ok
        case .pace, .near: return Theme.warn
        case .limit: return Theme.crit
        }
    }

    /// Limit at/over 100, near at/over the threshold, over pace when this window is the hinted one.
    static func of(_ window: UsageWindow, hinted: Bool, threshold: Double) -> PaceStatus {
        if window.usedPercent >= 100 { return .limit }
        if window.usedPercent >= threshold { return .near }
        return hinted ? .pace : .ok
    }
}

/// The mockup's 12-unit status icons, drawn as paths so they scale and take the status colour.
struct StatusGlyph: View {
    let status: PaceStatus
    var size: CGFloat = 12

    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 12
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            let round = StrokeStyle(lineWidth: 1.7 * k, lineCap: .round, lineJoin: .round)
            let colour = status.colour
            switch status {
            case .ok:
                var path = Path()
                path.move(to: point(2.5, 6.2)); path.addLine(to: point(5, 8.6)); path.addLine(to: point(9.5, 3.6))
                context.stroke(path, with: .color(colour), style: round)
            case .pace:
                var path = Path()
                path.move(to: point(3, 9)); path.addLine(to: point(9, 3))
                path.move(to: point(4.5, 3)); path.addLine(to: point(9, 3)); path.addLine(to: point(9, 7.5))
                context.stroke(path, with: .color(colour), style: round)
            case .near:
                var tri = Path()
                tri.move(to: point(6, 1.8)); tri.addLine(to: point(10.6, 10)); tri.addLine(to: point(1.4, 10)); tri.closeSubpath()
                context.fill(tri, with: .color(colour))
                var bang = Path()
                bang.move(to: point(6, 5)); bang.addLine(to: point(6, 7.3))
                context.stroke(bang, with: .color(Theme.surface), style: StrokeStyle(lineWidth: 1.3 * k, lineCap: .round))
            case .limit:
                context.fill(Path(ellipseIn: CGRect(x: 1.2 * k, y: 1.2 * k, width: 9.6 * k, height: 9.6 * k)), with: .color(colour))
                var dash = Path()
                dash.move(to: point(3.8, 6)); dash.addLine(to: point(8.2, 6))
                context.stroke(dash, with: .color(Theme.surface), style: StrokeStyle(lineWidth: 1.5 * k, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct StatusBadge: View {
    let status: PaceStatus

    private var ink: Color {
        switch status {
        case .ok: Theme.signal
        case .pace, .near: Theme.warnText
        case .limit: Theme.crit
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            StatusGlyph(status: status)
            Text(status.label).font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
        .fixedSize()
    }
}
