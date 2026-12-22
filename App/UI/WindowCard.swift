import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Card chrome shared by every popover block (mockup `.card`).
struct CardChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(EdgeInsets(top: 11, leading: 12, bottom: 8, trailing: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.line, lineWidth: 1))
    }
}

extension View {
    func cardChrome() -> some View { modifier(CardChrome()) }
}

/// Formatting and presentation shared by the main chart and limit rows.
struct CardContext {
    let now: Date
    let threshold: Double
    let showRemaining: Bool
    var source = SourceInfo()
    /// A limit is at 100 % and extra-usage credits are covering the work (extra-credits.html).
    var creditsPaying = false
    let format = UsageFormat()

    var codex = false
    var forecasts = true
    var observedAt: Date?

    func displayed(_ window: UsageWindow) -> Double {
        showRemaining ? max(0, 100 - window.usedPercent) : window.usedPercent
    }

    func reset(_ window: UsageWindow) -> String? {
        if codex, case .unknown = window.kind, let reset = window.resetsAt {
            return format.islandResetText(reset, now: now)
        }
        return format.resetText(window, now: now)?.replacingOccurrences(of: "resets", with: "Resets")
    }

    static func subtitle(_ window: UsageWindow) -> String {
        switch window.kind {
        case .session: return "5-hour window"
        case .weeklyAll: return "All models"
        case .weeklyScoped: return "Weekly"
        case .unknown: return ""
        }
    }
}
