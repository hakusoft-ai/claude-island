import SwiftUI
import TokenMonitorServices

/// Feeds `content` a level that eases 0 → 1 → 0 forever, one full breath per `period` seconds. A nil period
/// rests at 0. `frozen` holds a fixed level with no animation (offscreen snapshots).
///
/// The level comes from the clock (`BreathClock`), sampled at 20 fps, not from a repeating SwiftUI animation. Callers keep the
/// expensive part (the blurred shadows) at full strength and only multiply its opacity by the level, so the blur is rendered
/// once and each tick changes one number. A retime (the percent moved to another band) carries on from the current phase.
struct Breathing<Content: View>: View {
    let period: Double?
    var frozen: Double? = nil
    @ViewBuilder let content: (Double) -> Content
    @State private var clock = ClockBox()

    /// Reference type so reading the level inside `body` does not itself invalidate the view.
    private final class ClockBox { var value = BreathClock() }

    var body: some View {
        if let frozen {
            content(frozen)
        } else if let period {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                content(clock.value.level(at: context.date, period: period))
            }
        } else {
            content(0)
        }
    }
}
