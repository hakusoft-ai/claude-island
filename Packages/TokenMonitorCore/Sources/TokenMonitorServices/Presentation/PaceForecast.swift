import Foundation
import TokenMonitorCore

/// The run-out sentence shared by the island, the popover headline and the window cards
/// (mockup "Run-out forecast copy", island variant A).
public enum PaceForecast {
    /// "session", "weekly", "Sonnet weekly"; an unknown window keeps its label.
    static func limitName(_ window: UsageWindow) -> String {
        switch window.kind {
        case .session: return "session"
        case .weeklyAll: return "weekly"
        case .weeklyScoped(let model): return "\(model.capitalized) weekly"
        case .unknown: return window.label
        }
    }

    private static func deadline(_ runout: Date, now: Date, format: UsageFormat) -> String {
        let day = format.calendar.isDate(runout, inSameDayAs: now) ? "today" : "on \(format.fullWeekday(runout))"
        return "\(format.clock(runout)) \(day)"
    }

    /// The island and headline need to identify the affected limit.
    public static func sentence(for window: UsageWindow, runout: Date, now: Date, format: UsageFormat) -> String {
        "At this rate, you will run out of \(limitName(window)) tokens by \(deadline(runout, now: now, format: format))."
    }

    private static let cardIntro = "At this rate, you will run out of tokens by "

    /// A card already names the limit in its title.
    public static func short(runout: Date, now: Date, format: UsageFormat) -> String {
        cardIntro + deadline(runout, now: now, format: format)
    }

    /// "then wait 2d 5h": how long you'd sit at the limit between running out and the reset. Continues the
    /// sentence, so it can't be read as a countdown to the reset (mockup "Island run-out gap", variant A).
    public static func wait(resetsAt: Date, runout: Date) -> String {
        "then wait \(UsageFormat.gap(resetsAt.timeIntervalSince(runout)))"
    }

    /// Expose the predicted time separately so the popover can emphasize it without parsing the sentence.
    public static func cardParts(resetsAt: Date, runout: Date, now: Date, format: UsageFormat)
        -> (intro: String, deadline: String, detail: String) {
        (cardIntro, deadline(runout, now: now, format: format), ", \(wait(resetsAt: resetsAt, runout: runout)) for the reset.")
    }

    public static func card(resetsAt: Date, runout: Date, now: Date, format: UsageFormat) -> String {
        let parts = cardParts(resetsAt: resetsAt, runout: runout, now: now, format: format)
        return parts.intro + parts.deadline + parts.detail
    }
}
