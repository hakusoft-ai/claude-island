import Foundation
import TokenMonitorCore

/// The popover's one-sentence summary (mockup `headline()`), from the windows alone.
public struct Headline: Equatable, Sendable {
    public enum Mood: Sendable { case ok, pace, near, limit, info }
    public let mood: Mood
    public let title: String
    public let detail: String

    public static func make(_ windows: [UsageWindow], threshold: Double, now: Date, format: UsageFormat = UsageFormat(), showRemaining: Bool = false,
                            credits: CreditsStatus? = nil) -> Headline {
        let live = windows.filter { !$0.hasReset(now: now) }
        guard let top = BindingWindow.select(from: live, choice: nil, now: now) else {
            return Headline(mood: .info, title: "Window reset", detail: "Waiting for the new figures. This takes a moment.")
        }
        if let paying = credits?.headline(now: now, format: format) { return paying }
        if top.usedPercent >= 100 {
            let back = top.resetsAt.map { format.when($0, now: now) } ?? "after the reset"
            let other = live.first { $0.usedPercent < 100 }
            let detail = other.map { "\($0.label) still has \(UsageFormat.percent(100 - $0.usedPercent)) left." }
                ?? "Every window on this plan is used up until the reset."
            return Headline(mood: .limit, title: "\(top.label) limit reached. Back \(back).", detail: detail)
        }
        if let id = Pace.hintedWindowId(live, now: now), let window = live.first(where: { $0.id == id }),
           let info = Pace.hint(for: window, now: now), let runout = info.runoutAt {
            let early = UsageFormat.gap(info.resetsAt.timeIntervalSince(runout))
            return Headline(mood: window.usedPercent >= threshold ? .near : .pace,
                            title: PaceForecast.sentence(for: window, runout: runout, now: now, format: format),
                            detail: "That is \(early) before the limit resets \(format.whenAt(info.resetsAt, now: now)).")
        }
        let busiest = showRemaining
            ? "Busiest is \(top.label), \(UsageFormat.percent(max(0, 100 - top.usedPercent))) left."
            : "Busiest is \(top.label) at \(UsageFormat.percent(top.usedPercent))."
        if top.usedPercent >= threshold {
            return Headline(mood: .near, title: "\(top.label) is near its limit", detail: busiest)
        }
        return Headline(mood: .ok, title: live.count == 1 ? "On a comfortable pace" : "Comfortable across every window", detail: busiest)
    }
}
