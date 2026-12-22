import Foundation
import TokenMonitorCore

/// Fractions of elapsed time and usage. Use the meter until there is a
/// measurable trail in this window. Never borrow another provider’s samples.
public struct BurnSeries: Sendable {
    public let info: PaceInfo
    public let points: [CGPoint]
    public let current: CGPoint
    public let projection: CGPoint?

    init?(window: UsageWindow, samples: [HistorySample], now: Date, projection: PaceInfo?) {
        guard !samples.isEmpty, !window.hasReset(now: now), let pace = Pace.info(for: window, now: now) else { return nil }
        info = pace
        let span = pace.resetsAt.timeIntervalSince(pace.windowStart)
        current = CGPoint(x: pace.elapsedFraction, y: window.usedPercent / 100)
        let history = samples.filter { sample in
            let matches = sample.resetsAt.map { abs($0.timeIntervalSince(pace.resetsAt)) < 60 } ?? true
            return matches && sample.windowId == window.id && sample.ts >= pace.windowStart &&
                sample.ts < now && sample.usedPercent.isFinite
        }.sorted { $0.ts < $1.ts }
        // A shorter trail would occupy fewer than four pixels at popover width.
        guard let first = history.first, now.timeIntervalSince(first.ts) >= span * 0.01 else { return nil }
        points = history.map {
            CGPoint(x: $0.ts.timeIntervalSince(pace.windowStart) / span, y: $0.usedPercent / 100)
        } + [current]
        if let projection {
            let fraction = projection.runoutAt.map { $0.timeIntervalSince(pace.windowStart) / span } ?? 1
            self.projection = CGPoint(x: fraction, y: min(1, projection.projectedAtReset / 100))
        } else {
            self.projection = nil
        }
    }

    public func date(at fraction: CGFloat) -> Date {
        info.windowStart.addingTimeInterval(fraction * info.resetsAt.timeIntervalSince(info.windowStart))
    }

    /// Snap to a recorded sample until now, then follow the projection.
    public func reading(at x: CGFloat) -> CGPoint? {
        guard (0...1).contains(x) else { return nil }
        if x > current.x {
            guard let end = projection, x <= end.x, end.x > current.x else { return nil }
            let y = current.y + (end.y - current.y) * ((x - current.x) / (end.x - current.x))
            return CGPoint(x: x, y: y)
        }
        guard let first = points.first, x >= first.x - 0.02 else { return nil }
        return points.min { abs($0.x - x) < abs($1.x - x) }
    }
}
