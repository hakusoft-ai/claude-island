import Foundation
import Observation
import TokenMonitorCore

/// The observable state every surface renders from. All transitions happen on the main actor.
@MainActor
@Observable
public final class UsageStore {
    public private(set) var phase: UsagePhase = .loading
    public private(set) var snapshot: UsageSnapshot?
    public private(set) var notice: StoreEvent?
    public private(set) var device: DeviceState
    public private(set) var lastSkip: CycleOutcome?
    public private(set) var consecutiveFailures = 0
    /// True while a fetch is in flight, for the popover's spinner and "Refreshing…" (D-40).
    public private(set) var isRefreshing = false
    public private(set) var lastBody: Data?
    /// Going offline with a snapshot on screen shows `.stale(.offline)` (D-57); coming back clears
    /// only the stale state this gate set, so a real fetch failure still stands until it is fetched.
    public var networkReachable = true { didSet { networkReachabilityChanged() } }
    public var alertSettings = AlertSettings()

    @ObservationIgnored let cycle: FetchCycle
    @ObservationIgnored let credentials: CredentialProvider
    @ObservationIgnored let state: StateStoring
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored public var onEvent: (StoreEvent) -> Void = { _ in }
    @ObservationIgnored private var pausedFingerprint: String?
    @ObservationIgnored private var alerts = AlertLedger()
    @ObservationIgnored private var inFlight: Task<CycleOutcome, Never>?
    /// Bumped by disconnect() / beginSignIn(); a refresh that started under an older value is dropped (D-05).
    @ObservationIgnored private var generation = 0
    /// Whose ledger `alerts` is, tracked apart from the snapshot (D-58).
    @ObservationIgnored private var ledgerAccountId: String?
    /// The newest live-feed reading the app handed over (D-11).
    @ObservationIgnored private var liveLimits: LiveLimits?
    @ObservationIgnored private var offlineMarked = false
    @ObservationIgnored private var phaseBeforeSignIn: UsagePhase?
    /// Called after every refresh, skipped ones included; the app logs it when Debug log is on (D-19).
    @ObservationIgnored public var onRefreshed: ((RefreshTrigger, CycleOutcome) -> Void)?

    public init(
        cycle: FetchCycle, credentials: CredentialProvider, state: StateStoring,
        initialPhase: UsagePhase? = nil, now: @escaping @Sendable () -> Date
    ) {
        self.cycle = cycle
        self.credentials = credentials
        self.state = state
        self.now = now
        let saved = state.loadDevice()
        self.device = DeviceState(budget: saved.budget.clamped(now: now()).pruned(now: now()), lastKeepAliveAt: saved.lastKeepAliveAt)
        if let account = state.lastAccountId() {
            let account = state.loadAccount(account)
            snapshot = account.snapshot
            alerts = account.alerts
            ledgerAccountId = state.lastAccountId()
        }
        phase = snapshot == nil ? .loading : .ok
        if let retryAt = device.budget.retryAt { phase = .throttled(until: retryAt) }
        if let initialPhase { phase = initialPhase }
    }

    public var gateBlock: GateBlock? { phase.gateBlock(networkReachable: networkReachable) }
    /// D-28: set while the first fetch is held back by the 15-minute floor (not by a real 429).
    public var firstLoadHoldUntil: Date? {
        FirstLoadHold.nextCheck(phase: phase, hasSnapshot: snapshot != nil, lastSkip: lastSkip,
                                retryAt: device.budget.retryAt, now: now())
    }
    public var lastSuccessAt: Date? { snapshot?.fetchedAt }

    public var isManualRefreshAllowed: Bool {
        device.budget.decide(.manual, now: now(), block: gateBlock) == .allow
    }

    /// Single-flight: a refresh requested while one is running joins it instead of starting a
    /// second request (both would otherwise pass the gate with the same budget). Runs in its own
    /// Task so cancelling the scheduler loop cannot cancel a request mid-flight.
    @discardableResult
    public func refresh(_ trigger: RefreshTrigger) async -> CycleOutcome {
        if let inFlight { return await inFlight.value }
        let started = generation
        let task = Task {
            let outcome = await performRefresh(trigger, generation: started)
            if generation == started { inFlight = nil; isRefreshing = false }   // self-clearing, on the main actor, before any awaiter resumes
            return outcome
        }
        inFlight = task
        isRefreshing = true
        return await task.value
    }

    func performRefresh(_ trigger: RefreshTrigger, generation started: Int? = nil) async -> CycleOutcome {
        let started = started ?? generation
        if case .throttled(let until) = phase, until <= now() { phase = snapshot == nil ? .loading : .ok }
        let context = FetchCycle.Context(budget: device.budget, block: gateBlock, lastKeepAliveAt: device.lastKeepAliveAt)
        let result = await cycle.run(trigger, context: context)
        device = DeviceState(budget: result.context.budget, lastKeepAliveAt: result.context.lastKeepAliveAt)
        state.saveDevice(device)
        onRefreshed?(trigger, result.outcome)
        guard started == generation else { return result.outcome }   // D-05: the budget is kept, the outcome is not
        if result.lastBody != nil { lastBody = result.lastBody }
        apply(result.outcome)
        return result.outcome
    }

    // MARK: user actions

    public func disconnect() {
        invalidateInFlight()
        phase = .disconnected
        snapshot = nil
    }

    private func invalidateInFlight() {
        generation += 1
        inFlight = nil
        isRefreshing = false
    }

    public func reconnect() async {
        phase = .loading
        await refresh(.manual)
    }

    /// The only way out of `sourceRejected` besides a relaunch: one manual attempt.
    public func retryAfterRejection() async {
        guard phase == .sourceRejected else { return }
        phase = snapshot == nil ? .loading : .ok
        await refresh(.manual)
    }

    /// Remembers the phase it replaced so a cancel or timeout can put it back (D-59).
    public func beginSignIn() {
        invalidateInFlight()
        if phase != .signingIn { phaseBeforeSignIn = phase }
        phase = .signingIn
    }

    public func endSignIn(success: Bool) {
        let restored = phaseBeforeSignIn
        phaseBeforeSignIn = nil
        guard !success else { phase = .loading; return }
        guard phase == .signingIn else { return }
        phase = restored.flatMap { $0 == .signingIn ? nil : $0 } ?? .signedOut
    }
    public func dismissNotice() { notice = nil }

    /// Phases left only by a change in the LOCAL credential. Polled every 3 min with no request.
    /// `signedOut` / `claudeCodeMissing` are included so a sign-in done in Terminal (outside the
    /// app's own flow) is picked up without a relaunch; rule b blocks every request in them.
    public var waitsForLocalCredential: Bool {
        switch phase {
        case .dataPaused, .needsSignIn, .signedOut, .claudeCodeMissing: return true
        default: return false
        }
    }

    /// While paused or signed out of the endpoint, poll only the local credential (no request).
    /// When Claude Code has rotated (or newly written) the token, resume with one gated fetch.
    public func resumeIfCredentialChanged() async {
        guard waitsForLocalCredential else { return }
        await credentials.invalidate()
        guard let bundle = await credentials.current(), bundle.credential.fingerprint != pausedFingerprint,
              !bundle.credential.isExpired(now: now()) else { return }
        phase = snapshot == nil ? .loading : .ok
        await refresh(.scheduled)
    }

    // MARK: transitions

    func apply(_ outcome: CycleOutcome) {
        switch outcome {
        case .skipped(_, let until):
            lastSkip = outcome
            // D-28: a first load that is skipped would otherwise leave an empty skeleton with no
            // message. `.throttled` already carries "next update at" and the banner for it.
            if phase == .loading, snapshot == nil, let until { phase = .throttled(until: until) }
        case .success(let fresh):
            applySuccess(fresh)
        case .unrecognized:
            phase = .unrecognizedSchema
        case .throttled:
            phase = .throttled(until: device.budget.retryAt ?? now())
        case .needsSignIn(let fingerprint):
            pause(.needsSignIn, fingerprint: fingerprint, event: .signInNeeded)
        case .dataPaused(let fingerprint):
            pause(.dataPaused, fingerprint: fingerprint, event: .dataPaused)
        case .sourceRejected:
            phase = .sourceRejected
        case .signedOut:
            phase = .signedOut
        case .claudeCodeMissing:
            phase = .claudeCodeMissing
        case .failed(let reason):
            consecutiveFailures += 1
            phase = .stale(reason)
        }
    }

    func applySuccess(_ received: UsageSnapshot) {
        let previous = snapshot
        // A failed balance read keeps the last balance for up to two hours instead of dropping the credits view.
        let fresh = received.carryingCredits(from: previous)
        if let before = previous?.accountId, let after = fresh.accountId, before != after {
            emit(.accountChanged(email: fresh.accountEmail))
        }
        if let after = fresh.accountId, after != ledgerAccountId {
            alerts = state.loadAccount(after).alerts   // D-58: the ledger follows its owner, not the snapshot
            ledgerAccountId = after
        }
        snapshot = fresh
        evaluateAlerts()
        consecutiveFailures = 0
        lastSkip = nil
        pausedFingerprint = nil
        phase = .ok
        offlineMarked = false
        persistAccount()
    }

    /// Alerts and the near-limit check run on what every surface shows: the endpoint snapshot
    /// merged with the live feed (D-11).
    public var shownSnapshot: UsageSnapshot? {
        guard let snapshot else { return nil }
        return LiveMerge.merge(snapshot, live: liveLimits, now: now()).snapshot
    }

    /// The app calls this whenever the live monitor publishes (nil when live numbers are off).
    /// Re-evaluates the alert thresholds on the merged numbers; the scheduler reads them too.
    public func updateLive(_ live: LiveLimits?) {
        guard live != liveLimits else { return }
        liveLimits = live
        guard snapshot != nil else { return }
        evaluateAlerts()
        persistAccount()
    }

    private func evaluateAlerts() {
        guard let shown = shownSnapshot else { return }
        let evaluated = AlertRules.evaluate(snapshot: shown, settings: alertSettings, ledger: alerts, now: now())
        alerts = evaluated.ledger
        evaluated.events.forEach { emit(.alert($0)) }
    }

    private func persistAccount() {
        guard let snapshot, let account = snapshot.accountId else { return }
        state.saveAccount(AccountState(snapshot: snapshot, alerts: alerts), accountId: account)
    }

    private func networkReachabilityChanged() {
        if !networkReachable, snapshot != nil, phase == .ok {
            phase = .stale(.offline)
            offlineMarked = true
        } else if networkReachable, offlineMarked {
            offlineMarked = false
            if phase == .stale(.offline) { phase = .ok }
        }
    }

    /// The notification for a pause is sent once per pause, not on every cycle.
    func pause(_ next: UsagePhase, fingerprint: String?, event: StoreEvent) {
        let wasAlready = phase == next
        phase = next
        pausedFingerprint = fingerprint
        if !wasAlready { emit(event) }
    }

    func emit(_ event: StoreEvent) {
        if case .accountChanged = event { notice = event }
        onEvent(event)
    }
}
