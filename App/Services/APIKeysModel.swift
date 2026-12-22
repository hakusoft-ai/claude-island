import Foundation
import Observation
import TokenMonitorServices

/// One provider's API keys: its connection key (Keychain), the last good report and the state the popover group draws.
/// The app holds one per provider (Anthropic, OpenAI) and they fail independently.
/// Off by default. While off it makes no API call and holds no key; while hidden from the popover it keeps the key but
/// fetches nothing. It never touches the usage `RequestBudget`. The report lives in memory only.
@MainActor
@Observable
final class APIKeysModel {
    let provider: APIKeyProvider
    /// The popover group and the Settings page read these.
    private(set) var state: APIKeysGroup.State = .notConnected
    private(set) var organizationName: String?
    private(set) var hasKey = false
    /// "sk-ant-admin01-…Xw2" while a key is stored; cached so Settings never reads the Keychain while drawing.
    private(set) var maskedKey: String?
    private(set) var isEnabled = false
    /// The feature is on but the groups are hidden from the popover: nothing is fetched until they come back.
    private(set) var isPaused = false
    private(set) var report: APIKeySpendReport?

    /// Automatic refreshes are at most this far apart; opening the popover refreshes sooner only when the data is older.
    static let interval = APIKeysSchedule.interval
    /// After a throttle or a failure, wait before trying again on its own.
    static let backoff: TimeInterval = 5 * 60

    @ObservationIgnored private let store: AdminKeyStore
    @ObservationIgnored private let transport: HTTPTransport
    @ObservationIgnored private let userAgent: String
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let demo: Bool
    @ObservationIgnored private var period: APIKeyPeriod = .calendarMonth
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private var retryNotBefore: Date?
    /// The Save in flight, so turning the switch off can cancel it before it stores a key.
    @ObservationIgnored private var connectTask: Task<Result<String?, ConnectError>, Never>?
    /// Whether a key left in the Keychain while the switch was off has been looked for yet.
    @ObservationIgnored private var checkedLeftover = false

    init(provider: APIKeyProvider, store: AdminKeyStore, transport: HTTPTransport = URLSessionTransport(), userAgent: String,
         now: @escaping @Sendable () -> Date = Date.init) {
        self.provider = provider
        self.store = store
        self.transport = transport
        self.userAgent = userAgent
        self.now = now
        demo = false
    }

    /// A demo or snapshot model: a fixed report, a fake key, never a request.
    init(demo scenario: DemoAPIKeys.Connection?, provider: APIKeyProvider, now: @escaping @Sendable () -> Date) {
        self.provider = provider
        store = InMemoryAdminKeyStore(key: scenario?.adminKey)
        transport = URLSessionTransport()
        userAgent = ""
        self.now = now
        demo = true
        if let scenario {
            isEnabled = true
            hasKey = true
            maskedKey = AdminKeyMask.mask(scenario.adminKey)
            report = scenario.report
            organizationName = scenario.organizationName
            state = .ready(scenario.report)
        }
    }

    // MARK: switching on and off

    /// Called at launch and whenever the switch, the popover visibility or the period changes. Turning the switch off clears
    /// everything and deletes the key; hiding the groups only stops fetching.
    func apply(enabled: Bool, visible: Bool, period: APIKeyPeriod) {
        guard !demo else { return }
        let periodChanged = period != self.period
        self.period = period
        if !enabled {
            let wasEnabled = isEnabled
            connectTask?.cancel(); connectTask = nil      // a Save still waiting on the provider must not store its key
            stop()
            // "Off: no key stored": also at launch, for a key left behind by an earlier run with the switch on.
            if wasEnabled || !checkedLeftover { store.delete() }
            checkedLeftover = true
            isEnabled = false
            isPaused = false
            hasKey = false
            maskedKey = nil
            report = nil
            organizationName = nil
            state = .notConnected
            return
        }
        if isEnabled, !visible {                          // hidden: keep the key and the last report, stop asking
            stop()
            isPaused = true
            return
        }
        if isEnabled, isPaused {                          // shown again: pick up where it was
            isPaused = false
            if periodChanged { report = nil }
            state = hasKey ? (report.map { .ready($0) } ?? .loading) : .notConnected
            startLoop()
            return
        }
        guard !isEnabled else {
            if periodChanged { inFlight?.cancel(); inFlight = nil; report = nil; state = hasKey ? .loading : .notConnected; refresh(force: true) }
            return
        }
        isEnabled = true
        let stored = store.read()
        hasKey = stored != nil
        maskedKey = stored.map(AdminKeyMask.mask)
        state = hasKey ? .loading : .notConnected
        if visible { startLoop() } else { isPaused = true }
    }

    private func stop() {
        loop?.cancel(); loop = nil
        inFlight?.cancel(); inFlight = nil
        retryNotBefore = nil
    }

    private func startLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.tick() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Refreshes when due and says how long to sleep: until 15 minutes after the last fetch, wherever it came from.
    private func tick() -> TimeInterval {
        refresh(force: false)
        return APIKeysSchedule.wait(now: now(), lastFetchedAt: report?.fetchedAt, retryNotBefore: retryNotBefore)
    }

    // MARK: refreshing

    /// The popover opened: refresh when the data is 15 minutes old or there is none.
    func refreshIfStale() { refresh(force: false) }

    /// Fetches keys, workspaces and cost. Not forced: skipped while the data is younger than 15 minutes or a retry is being held back.
    func refresh(force: Bool) {
        guard isEnabled, !isPaused, !demo, inFlight == nil, hasKey else { return }
        let current = now()
        // Staleness first: opening the popover must not cost a Keychain read when there is nothing to fetch.
        if !force {
            if let retryNotBefore, current < retryNotBefore { return }
            if let report, current.timeIntervalSince(report.fetchedAt) < Self.interval, report.periodStart == period.range(now: current).start { return }
        }
        guard let key = store.read() else {            // the key vanished (Keychain edited elsewhere): do not sit on "Fetching…"
            hasKey = false
            maskedKey = nil
            report = nil
            state = .notConnected
            return
        }
        if report == nil { state = .loading }
        let provider = provider
        let transport = transport, userAgent = userAgent
        let period = period
        inFlight = Task { [weak self] in
            let outcome: Result<(APIKeySpendReport, String?), AdminAPIError>
            do { outcome = .success(try await Self.fetch(provider, key: key, transport: transport, userAgent: userAgent, period: period, now: current)) }
            catch is CancellationError { return } catch { outcome = .failure(error as? AdminAPIError ?? .transport) }
            guard !Task.isCancelled else { return }
            self?.finish(outcome)
        }
    }

    /// The report, and (Anthropic) the organization's name, fetched together; the name is best effort.
    private nonisolated static func fetch(_ provider: APIKeyProvider, key: String, transport: HTTPTransport, userAgent: String,
                                          period: APIKeyPeriod, now: Date) async throws -> (APIKeySpendReport, String?) {
        switch provider {
        case .anthropic:
            let client = AdminAPIClient(transport: transport, key: key, userAgent: userAgent)
            async let organization = try? await client.me()
            let report: APIKeySpendReport
            do { report = try await client.report(period: period, now: now) } catch { _ = await organization; throw error }
            return (report, await organization?.name)
        case .openai:
            return (try await OpenAIAdminClient(transport: transport, key: key, userAgent: userAgent).report(period: period, now: now), nil)
        }
    }

    private func finish(_ outcome: Result<(APIKeySpendReport, String?), AdminAPIError>) {
        inFlight = nil
        guard isEnabled, !isPaused else { return }
        switch outcome {
        case .success(let (fresh, organization)):
            if let organization { organizationName = organization }
            report = fresh
            retryNotBefore = nil
            state = .ready(fresh)
        case .failure(.rejected):
            report = nil
            retryNotBefore = .distantFuture            // only a new key brings it back
            state = .rejected
        case .failure(let error):
            let reason: APIKeysGroup.StaleReason
            switch error {
            case .throttled: reason = .throttled; retryNotBefore = now().addingTimeInterval(Self.interval)
            case .unsupported(let code): reason = .unsupported(code); retryNotBefore = .distantFuture   // retrying cannot help
            case .server(let code): reason = .server(code); retryNotBefore = now().addingTimeInterval(Self.backoff)
            default: reason = .failed; retryNotBefore = now().addingTimeInterval(Self.backoff)
            }
            state = report.map { .stale($0, reason) } ?? .unavailable(reason)
        }
    }

    // MARK: the Admin key

    enum ConnectError: Error, Equatable {
        case failed(AdminAPIError)
        /// The switch went off while Anthropic was being asked: nothing was stored.
        case cancelled
    }

    /// Settings > Save: checks the key against the provider's key list first (Anthropic's `/me` accepts a workspace key, so it
    /// proves nothing) and stores it only when the provider accepts it and the switch is still on.
    func connect(_ rawKey: String) async -> Result<String?, ConnectError> {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .failure(.failed(.rejected)) }
        if demo { return .success(organizationName) }
        connectTask?.cancel()
        let task = Task { await check(key) }
        connectTask = task
        return await task.value
    }

    private func check(_ key: String) async -> Result<String?, ConnectError> {
        do {
            let name: String?
            switch provider {
            case .anthropic:
                let client = AdminAPIClient(transport: transport, key: key, userAgent: userAgent)
                try await client.probeKeyList()
                name = (try? await client.me())?.name        // only for the heading; its failure changes nothing
            case .openai:
                try await OpenAIAdminClient(transport: transport, key: key, userAgent: userAgent).probe()
                name = nil
            }
            guard isEnabled, !Task.isCancelled else { return .failure(.cancelled) }   // switched off meanwhile
            try store.save(key)
            hasKey = true
            maskedKey = AdminKeyMask.mask(key)
            organizationName = name
            report = nil
            retryNotBefore = nil
            state = .loading
            refresh(force: true)
            return .success(name)
        } catch is CancellationError { return .failure(.cancelled) } catch {
            return .failure(.failed(error as? AdminAPIError ?? .transport))
        }
    }

    /// Settings > Remove: forget the key and everything fetched with it.
    func removeKey() {
        guard !demo else { return }
        inFlight?.cancel(); inFlight = nil
        retryNotBefore = nil
        store.delete()
        hasKey = false
        maskedKey = nil
        report = nil
        organizationName = nil
        state = .notConnected
    }
}
