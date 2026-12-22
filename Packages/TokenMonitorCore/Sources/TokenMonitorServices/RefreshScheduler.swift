import Foundation
import Observation
import TokenMonitorCore

public protocol Sleeper: Sendable {
    func sleep(until deadline: Date) async throws
}

public struct WallClockSleeper: Sleeper {
    public init() {}
    public func sleep(until deadline: Date) async throws {
        let seconds = max(0, deadline.timeIntervalSinceNow)
        try await Task.sleep(for: .seconds(seconds))
    }
}

/// Inputs the scheduler samples each time it plans (activity, power, live feed).
public struct SchedulerSignals: Sendable {
    public var lastActivityAt: Date?
    public var onBatteryOrLowPower: Bool
    public var liveFeedFresh: Bool
    public init(lastActivityAt: Date? = nil, onBatteryOrLowPower: Bool = false, liveFeedFresh: Bool = false) {
        self.lastActivityAt = lastActivityAt
        self.onBatteryOrLowPower = onBatteryOrLowPower
        self.liveFeedFresh = liveFeedFresh
    }
}

public enum SystemEvent: Sendable, Equatable {
    case wake, networkUp, networkDown, popoverOpened, manual, settingsChanged
}

/// Timer driven by `RefreshPolicy` + `RequestBudget`. Publishes the "Last update · Next update ·
/// reason" line. Wake, network-up and popover-open get no exemption from the gate.
@MainActor
@Observable
public final class RefreshScheduler {
    public static let pausedPollInterval: TimeInterval = 3 * 60

    public private(set) var nextUpdate: Date?
    public private(set) var reason: DueReason = .initial
    @ObservationIgnored public var settings: RefreshSettings
    @ObservationIgnored public var signals: () -> SchedulerSignals
    @ObservationIgnored public var jitter: () -> Double = { Double.random(in: 0...1) }

    @ObservationIgnored let store: UsageStore
    @ObservationIgnored let sleeper: Sleeper
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored private var loop: Task<Void, Never>?

    public init(store: UsageStore, settings: RefreshSettings, sleeper: Sleeper = WallClockSleeper(),
                now: @escaping @Sendable () -> Date, signals: @escaping () -> SchedulerSignals = { SchedulerSignals() }) {
        self.store = store
        self.settings = settings.validated()
        self.sleeper = sleeper
        self.now = now
        self.signals = signals
    }

    public func start() {
        loop?.cancel()
        loop = Task { [weak self] in await self?.run() }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    public func handle(_ event: SystemEvent) async {
        switch event {
        case .wake where settings.refreshOnWake:
            await store.refresh(.wake)
        case .networkUp:
            store.networkReachable = true
            if settings.refreshOnNetworkReturn { await store.refresh(.networkUp) }
        case .networkDown:
            store.networkReachable = false
        case .popoverOpened where RefreshPolicy.shouldFetchOnPopoverOpen(policyInput()):
            await store.refresh(.popoverOpen)
        case .manual:
            await store.refresh(.manual)
        default:
            break
        }
        start()  // re-plan after any event
    }

    /// Re-plans now. The app calls it after `store.updateLive(_:)` so a live reading that crosses
    /// the near-limit threshold shortens the next sleep (D-11).
    public func replan() { start() }

    /// One planning step, exposed for tests: returns the deadline and trigger it would wait for.
    public func plan() -> (deadline: Date?, trigger: RefreshTrigger) {
        if store.waitsForLocalCredential {
            nextUpdate = nil
            reason = .manualOnly
            return (now().addingTimeInterval(Self.pausedPollInterval), .scheduled)
        }
        let due = RefreshPolicy.nextDue(policyInput())
        let trigger: RefreshTrigger = switch due.reason {
        case .nearLimit: .nearLimit
        case .resetBoundary: .resetBoundary
        default: .scheduled
        }
        let deadline = store.gateBlock == nil ? RefreshPolicy.nextUpdate(due: due, budget: store.device.budget, now: now()) : nil
        nextUpdate = deadline
        reason = due.reason
        return (deadline, trigger)
    }

    func policyInput() -> PolicyInput {
        let signal = signals()
        return PolicyInput(
            now: now(), settings: settings, windows: store.shownSnapshot?.windows ?? [], hasSnapshot: store.snapshot != nil,
            lastRequestAt: store.device.budget.lastRequestAt, lastSuccessAt: store.lastSuccessAt,
            lastActivityAt: signal.lastActivityAt, onBatteryOrLowPower: signal.onBatteryOrLowPower,
            consecutiveFailures: store.consecutiveFailures, liveFeedFresh: signal.liveFeedFresh, jitter: jitter()
        )
    }

    /// Suspends until `store.phase` or `store.networkReachable` changes (Observation, one-shot).
    func waitForStoreChange() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            withObservationTracking {
                _ = (store.phase, store.networkReachable)
            } onChange: {
                continuation.resume()
            }
        }
    }

    private func idleWake(_ deadline: Date) -> Date {
        guard reason == .idle, let cap = settings.session.interval else { return deadline }
        return min(deadline, now().addingTimeInterval(cap))
    }

    func run() async {
        while !Task.isCancelled {
            let (deadline, trigger) = plan()
            guard let deadline else {
                // Manual-only or blocked (signing in, disconnected, rejected, offline): re-plan by
                // itself when the phase or reachability changes, so no caller has to restart us.
                await waitForStoreChange()
                continue
            }
            // D-10: an idle plan can sleep for hours, and nothing wakes it when Claude Code activity
            // resumes. Cap that sleep at the session cadence and re-plan on waking.
            let wake = idleWake(deadline)
            do { try await sleeper.sleep(until: wake) } catch { return }
            if now() < deadline, wake < deadline { continue }
            if store.waitsForLocalCredential {
                await store.resumeIfCredentialChanged()
            } else {
                await store.refresh(trigger)
            }
        }
    }
}
