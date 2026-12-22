import Foundation
import Observation
import TokenMonitorCore

/// Re-reads the status-line feed at the chosen speed while "Live numbers from Claude Code" is on,
/// and publishes what it found. One local file read per tick: no network, no Keychain. The speed
/// only changes how often the app redraws; the Anthropic cadence is the scheduler's business.
/// (Countdowns keep moving on the views' own 30 s timelines, so nothing here ticks when off.)
@MainActor
@Observable
public final class LiveFeedMonitor {
    public enum Status: Equatable, Sendable {
        case live(lastAt: Date)    // the feed wrote within `LiveLimits.freshFor`
        case idle(lastAt: Date?)   // on, but the feed is older than that; nil when no feed file exists yet
        case off

        public var isLive: Bool { if case .live = self { return true } else { return false } }
    }

    public private(set) var liveLimits: LiveLimits?
    public private(set) var status: Status = .off
    public private(set) var isEnabled = false
    public private(set) var speed: LiveSpeed = .default

    @ObservationIgnored private let read: @Sendable () -> LiveLimits?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let schedules: Bool
    @ObservationIgnored private var timer: Timer?
    /// Called whenever the published reading changes (nil when off), so the store can run alerts and
    /// the near-limit check on the live numbers (QA D-11).
    @ObservationIgnored public var onReading: ((LiveLimits?) -> Void)?

    /// `schedules: false` leaves the timer out (tests call `tick()`, demo renders are pinned in time).
    public init(read: @escaping @Sendable () -> LiveLimits?, now: @escaping @Sendable () -> Date = Date.init,
                schedules: Bool = true) {
        self.read = read
        self.now = now
        self.schedules = schedules
    }

    /// Applies the toggle and speed. Restarts the timer only when one of them changed.
    public func apply(enabled: Bool, speed: LiveSpeed) {
        let unchanged = enabled == isEnabled && speed == self.speed
        isEnabled = enabled
        self.speed = speed
        guard enabled else {
            stopTimer()
            if liveLimits != nil { liveLimits = nil; onReading?(nil) }
            status = .off
            return
        }
        if unchanged, timer != nil || !schedules { return }
        tick()
        restartTimer()
    }

    /// One read. Also called when the popover opens so the pill never shows an old reading.
    public func tick() {
        guard isEnabled else { return }
        let latest = read()
        if latest != liveLimits { liveLimits = latest; onReading?(latest) }
        let next = status(at: now())
        if next != status { status = next }
    }

    /// The status for a given instant; views call this so "idle" appears the moment the feed goes quiet.
    public func status(at date: Date) -> Status {
        guard isEnabled else { return .off }
        guard let live = liveLimits else { return .idle(lastAt: nil) }
        guard live.isFresh(now: date) else { return .idle(lastAt: live.receivedAt) }
        return .live(lastAt: live.receivedAt)
    }

    /// The snapshot as every surface should show it, with each window's source.
    public func shown(_ snapshot: UsageSnapshot?, now date: Date) -> LiveMerge.Result? {
        guard let snapshot else { return nil }
        return LiveMerge.merge(snapshot, live: isEnabled ? liveLimits : nil, now: date)
    }

    private func restartTimer() {
        stopTimer()
        guard schedules else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: speed.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = speed.tolerance
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
