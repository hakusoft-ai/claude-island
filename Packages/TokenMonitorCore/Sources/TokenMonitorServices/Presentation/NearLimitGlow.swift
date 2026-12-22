import Foundation

/// How strongly the island halo and the menu bar ring glow between the near-limit threshold and 100 %
/// (mockup near-limit-glow.html, island A + menu bar A). Nil below the threshold: nothing glows.
public struct NearLimitGlow: Equatable, Sendable {
    /// 0 at the threshold, 1 at 100 %.
    public let intensity: Double
    /// At or past 100 %: quick pulse.
    public let atLimit: Bool
    /// Amber below 90 %, red from 90 % up (user request, 2026-11-23). The limit is always red.
    public let red: Bool

    /// Usage at which the glow turns from amber to red.
    public static let redFrom = 90.0

    /// Seconds for one full breath (dim, bright, dim). Quantized to four steps (2.6, 2.17, 1.73, 1.3 s) so a percent that
    /// moves a point does not retime the breath; 1.2 s at the limit.
    public var period: Double { atLimit ? 1.2 : Self.periodSteps[Self.step(of: intensity)] }

    static let periodSteps: [Double] = [2.6, 2.6 - 1.3 / 3, 2.6 - 2.6 / 3, 1.3]

    static func step(of intensity: Double) -> Int { min(max(Int(intensity * 4), 0), 3) }

    /// The glow follows the number on screen: thresholds are compared against the rounded percent `UsageFormat.percent`
    /// shows, so "90%" is red and a 79.6 that reads "80%" glows.
    public static func make(usedPercent: Double, threshold: Double) -> NearLimitGlow? {
        let shown = Double(UsageFormat.clampedInt(usedPercent))
        guard shown >= threshold else { return nil }
        if shown >= 100 { return NearLimitGlow(intensity: 1, atLimit: true, red: true) }
        let span = max(100 - threshold, 1)
        return NearLimitGlow(intensity: min(max((shown - threshold) / span, 0), 1), atLimit: false, red: shown >= redFrom)
    }
}

/// A breath driven by the clock: level 0...1...0 once per period, as a cosine so it eases like the old repeating animation.
/// Changing the period keeps the phase, so the breath carries on from where it was instead of snapping dim.
public struct BreathClock: Sendable, Equatable {
    private var phase = 0.0            // cycles completed at `anchor`
    private var anchor: Date?
    private var period = 0.0

    public init() {}

    public mutating func level(at date: Date, period newPeriod: Double) -> Double {
        guard newPeriod > 0 else { return 0 }
        if let anchor, period > 0 {
            phase += max(date.timeIntervalSince(anchor), 0) / period
            phase -= phase.rounded(.down)
        }
        anchor = date
        period = newPeriod
        return 0.5 - 0.5 * cos(2 * Double.pi * phase)
    }
}
