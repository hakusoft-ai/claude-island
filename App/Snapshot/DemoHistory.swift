import Foundation
import TokenMonitorCore
import TokenMonitorServices

/// Demo mode only: a deterministic usage trail for each window (bursty, quiet at night, as in the
/// mockup's `history()`), so the pace charts show a believable actual line instead of a straight one.
/// Written to a throwaway history store; the live app never calls this.
enum DemoHistory {
    /// Mockup `seeded()` / `hash()`.
    private static func generator(_ text: String) -> () -> Double {
        var hash = 7
        for scalar in text.unicodeScalars { hash = (hash * 31 + Int(scalar.value)) % 2_147_483_647 }
        var state = max(hash, 1)
        return {
            state = (state * 16_807) % 2_147_483_647
            return Double(state - 1) / 2_147_483_646
        }
    }

    @MainActor
    static func seed(store: UsageStore, history: HistoryStore, now: Date) {
        guard let snapshot = store.snapshot, let account = snapshot.accountId else { return }
        let samples = snapshot.windows.flatMap { window in Self.samples(for: window, now: now) }
        try? history.append(samples, accountId: account)
    }

    /// The scenario's prepaid balance trail, ending at the demo clock's now.
    @MainActor
    static func seedCredits(store: UsageStore, scenario: DemoScenario, history: CreditHistoryStore) {
        guard let account = store.snapshot?.accountId else { return }
        for sample in scenario.demoCreditSamples { try? history.append(sample, accountId: account) }
    }

    static func samples(for window: UsageWindow, now: Date) -> [HistorySample] {
        guard let info = Pace.info(for: window, now: now) else { return [] }
        let weekly = (window.nominalDuration ?? 0) > 6 * 3600
        let span = info.resetsAt.timeIntervalSince(info.windowStart)
        let count = weekly ? 90 : 46
        let next = generator(window.id + "demo")
        let calendar = Calendar.current
        let steps: [Double] = (0..<count).map { index in
            let at = info.windowStart.addingTimeInterval(span * info.elapsedFraction * (Double(index) + 0.5) / Double(count))
            let hour = calendar.component(.hour, from: at)
            let quiet = weekly && (hour < 8 || hour >= 23)
            let roll = next()
            return roll < 0.22 ? 0 : pow(roll, 2.2) * (quiet ? 0.04 : 1)
        }
        let total = max(steps.reduce(0, +), 0.0001)
        var running = 0.0
        var out = [HistorySample(ts: info.windowStart, windowId: window.id, usedPercent: 0, resetsAt: window.resetsAt)]
        for (index, step) in steps.enumerated() {
            running += step / total * window.usedPercent
            let at = info.windowStart.addingTimeInterval(span * info.elapsedFraction * Double(index + 1) / Double(count))
            out.append(HistorySample(ts: at, windowId: window.id, usedPercent: running, resetsAt: window.resetsAt))
        }
        return out
    }
}
