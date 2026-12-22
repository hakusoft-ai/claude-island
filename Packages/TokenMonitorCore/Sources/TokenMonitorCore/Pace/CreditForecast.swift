import Foundation

/// How fast the prepaid balance is being spent and when it runs out at that rate.
public struct CreditForecast: Equatable, Sendable {
    public let minorPerHour: Double   // > 0
    public let runoutAt: Date

    /// Only the recent past says how fast money goes now.
    static let lookback: TimeInterval = 3 * 3600
    /// Shorter spans are noise: one request's cost over a few minutes extrapolates wildly.
    static let minSpan: TimeInterval = 10 * 60
    /// A balance flat for this long means spending has stopped, whatever happened before.
    static let idleAfter: TimeInterval = 45 * 60

    /// Why there is, or is not, a forecast.
    public enum Evaluation: Equatable, Sendable {
        case forecast(CreditForecast)
        /// Fewer than two readings, or too short a span, or a rate too wild to trust.
        case tooLittleData
        /// The balance has been flat for `idleAfter`: spending has stopped.
        case notSpending
    }

    /// With only two readings, a rate that would empty the balance this fast is one request extrapolated, not a trend.
    static let minRunwayTwoPoints: TimeInterval = 5 * 60

    /// nil when there is not enough evidence of spending.
    public static func make(samples: [CreditSample], remainingMinor: Int, readAt: Date, now: Date) -> CreditForecast? {
        if case .forecast(let forecast) = evaluate(samples: samples, remainingMinor: remainingMinor, readAt: readAt, now: now) { return forecast }
        return nil
    }

    /// `remainingMinor` was read at `readAt`; the run-out is anchored there, never to `now`, so it does not
    /// slide later on every redraw between fetches (and still arrives when offline). `now` only bounds the lookback.
    public static func evaluate(samples: [CreditSample], remainingMinor: Int, readAt: Date, now: Date) -> Evaluation {
        guard remainingMinor > 0 else { return .tooLittleData }
        var points = samples.filter { $0.ts >= now.addingTimeInterval(-lookback) && $0.ts <= readAt }
            .sorted { $0.ts < $1.ts }
            .map { (ts: $0.ts, value: $0.remainingMinor) }
        // The balance is only read every several minutes. The same value at `readAt` is not evidence that spending
        // paused since the last reading, so it is only added when it differs.
        if points.last?.value != remainingMinor { points.append((readAt, remainingMinor)) }
        // A top-up or refund breaks the series: only what follows the last increase counts.
        if let rise = points.indices.dropFirst().last(where: { points[$0].value > points[$0 - 1].value }) {
            points = Array(points[rise...])
        }
        // Flat readings before the spending began (still under the plan limit) would water the rate down.
        while points.count > 2, points[0].value == points[1].value { points.removeFirst() }
        guard let first = points.first, let last = points.last else { return .tooLittleData }
        let span = last.ts.timeIntervalSince(first.ts)
        let drop = first.value - last.value
        guard span >= minSpan, drop >= 1 else { return isIdle(points) ? .notSpending : .tooLittleData }
        if isIdle(points) { return .notSpending }
        let rate = Double(drop) / (span / 3600)
        let runway = Double(remainingMinor) / rate * 3600
        if points.count == 2, runway < minRunwayTwoPoints { return .tooLittleData }
        return .forecast(CreditForecast(minorPerHour: rate, runoutAt: readAt.addingTimeInterval(runway)))
    }

    /// No drop across the newest `idleAfter`: the last point at or before that mark is no higher than now.
    private static func isIdle(_ points: [(ts: Date, value: Int)]) -> Bool {
        guard let newest = points.last,
              let base = points.last(where: { $0.ts <= newest.ts.addingTimeInterval(-idleAfter) }) else { return false }
        return base.value <= newest.value
    }
}
