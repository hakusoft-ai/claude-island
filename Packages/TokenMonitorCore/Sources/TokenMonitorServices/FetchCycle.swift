import Foundation
import TokenMonitorCore

/// One refresh: gate -> credential -> request -> interpret, including the 401/403 ladder
/// (final-plan Step 2 state rules). Every request it makes is recorded in the returned budget.
public struct FetchCycle: Sendable {
    public struct Context: Sendable {
        public var budget: RequestBudget
        public var block: GateBlock?
        public var lastKeepAliveAt: Date?
        public init(budget: RequestBudget, block: GateBlock?, lastKeepAliveAt: Date?) {
            self.budget = budget
            self.block = block
            self.lastKeepAliveAt = lastKeepAliveAt
        }
    }

    public struct Result: Sendable {
        public let outcome: CycleOutcome
        public let context: Context
        public let lastBody: Data?   // for redacted diagnostics only
    }

    static let keepAliveSpacing: TimeInterval = 30 * 60

    let credentials: CredentialProvider
    let source: UsageSource
    let cli: ClaudeCLIControlling?
    let creditsSource: CreditsSource?
    let now: @Sendable () -> Date

    public init(
        credentials: CredentialProvider, source: UsageSource, cli: ClaudeCLIControlling?,
        creditsSource: CreditsSource? = nil, now: @escaping @Sendable () -> Date
    ) {
        self.credentials = credentials
        self.source = source
        self.cli = cli
        self.creditsSource = creditsSource
        self.now = now
    }

    public func run(_ trigger: RefreshTrigger, context start: Context) async -> Result {
        var context = start
        if case .deny(let rule, let until) = context.budget.decide(trigger, now: now(), block: context.block) {
            return Result(outcome: .skipped(rule, until: until), context: context, lastBody: nil)
        }
        guard let bundle = await credentials.current() else {
            return Result(outcome: await missingCredentialOutcome(), context: context, lastBody: nil)
        }
        let response = await request(trigger, bundle: bundle, context: &context)
        guard let raw = response.raw else {
            return Result(outcome: .failed(response.failure ?? .transport), context: context, lastBody: nil)
        }
        if raw.status == 401 || raw.status == 403 {
            let outcome = await authLadder(first: raw, bundle: bundle, context: &context)
            return Result(outcome: outcome.0, context: context, lastBody: outcome.1)
        }
        return Result(outcome: await interpret(raw, bundle: bundle, context: &context), context: context, lastBody: raw.body)
    }

    // MARK: request + interpretation

    struct Response {
        let raw: RawUsage?
        let failure: StaleReason?
    }

    func request(_ trigger: RefreshTrigger, bundle: CredentialBundle, context: inout Context) async -> Response {
        context.budget = context.budget.recording(RequestRecord(at: now(), trigger: trigger))
        do {
            let raw = try await source.fetch(accessToken: bundle.credential.accessToken)
            context.budget = context.budget.completingLast(status: raw.status, retryAfter: raw.retryAfter, outcome: "http")
            return Response(raw: raw, failure: nil)
        } catch {
            let failure = Self.staleReason(error)
            context.budget = context.budget.completingLast(status: nil, retryAfter: nil, outcome: "\(failure)")
            return Response(raw: nil, failure: failure)
        }
    }

    func interpret(_ raw: RawUsage, bundle: CredentialBundle, context: inout Context) async -> CycleOutcome {
        switch raw.status {
        case 200:
            switch UsageNormalizer.normalize(raw.body) {
            case .success(let usage): return .success(await snapshot(usage, bundle: bundle))
            case .failure(.unrecognizedSchema(let reason)): return .unrecognized(reason)
            }
        case 429:
            context.budget = context.budget.throttled(retryAfterHeader: raw.retryAfter, now: now())
            return .throttled
        default:
            return .failed(.server(raw.status))
        }
    }

    func snapshot(_ usage: NormalizedUsage, bundle: CredentialBundle) async -> UsageSnapshot {
        let identity = bundle.identity
        let plan = PlanResolver.resolve(
            identity?.planInputs(credential: bundle.credential)
                ?? PlanInputs(subscriptionType: bundle.credential.subscriptionType, rateLimitTier: bundle.credential.rateLimitTier)
        )
        return UsageSnapshot(
            accountId: identity?.accountId, accountEmail: identity?.email, windows: usage.windows,
            spend: usage.spend, plan: plan, source: source.kind, fetchedAt: now(), schemaWarnings: usage.warnings,
            credits: await credits(for: usage, bundle: bundle)
        )
    }

    /// Best-effort and only when extra usage is on: one more GET that rides along with the usage fetch.
    /// It is not a budgeted request, never feeds `lastBody`, and any failure just means no balance.
    func credits(for usage: NormalizedUsage, bundle: CredentialBundle) async -> CreditBalance? {
        guard let creditsSource, usage.spend != nil, let organizationId = bundle.identity?.organizationId,
              let raw = try? await creditsSource.fetch(accessToken: bundle.credential.accessToken, organizationId: organizationId),
              raw.status == 200 else { return nil }
        return CreditsNormalizer.parse(raw.body, organizationId: organizationId)
    }

    static func staleReason(_ error: Error) -> StaleReason {
        switch error as? UsageFetchError {
        case .offline: return .offline
        case .timeout: return .timeout
        default: return .transport
        }
    }

    // MARK: 401/403 ladder

    /// re-read -> retry once -> CLI keep-alive (if S2 found one; <= once per 30 min) -> retry once ->
    /// classify. Offline/5xx/429 inside the ladder are never treated as expiry.
    func authLadder(first: RawUsage, bundle: CredentialBundle, context: inout Context) async -> (CycleOutcome, Data?) {
        var last = (raw: first, bundle: bundle)
        for step in 0..<2 {
            if step == 1 { guard await runKeepAlive(context: &context) else { break } }
            await credentials.invalidate()
            guard let fresh = await credentials.current() else { break }
            guard fresh.credential.fingerprint != last.bundle.credential.fingerprint else { continue }
            guard context.budget.decide(.authRetry, now: now(), block: context.block) == .allow else { break }
            let response = await request(.authRetry, bundle: fresh, context: &context)
            guard let raw = response.raw else { return (.failed(response.failure ?? .transport), nil) }
            last = (raw, fresh)
            if raw.status != 401 && raw.status != 403 {
                return (await interpret(raw, bundle: fresh, context: &context), raw.body)
            }
        }
        return (await classifyAuthFailure(status: last.raw.status, bundle: last.bundle), last.raw.body)
    }

    func runKeepAlive(context: inout Context) async -> Bool {
        guard let cli else { return false }
        if let lastRun = context.lastKeepAliveAt, now().timeIntervalSince(lastRun) < Self.keepAliveSpacing { return false }
        if cli.keepAliveUsesBackend {
            guard context.budget.decide(.keepAlive, now: now(), block: context.block) == .allow else { return false }
            context.budget = context.budget.recording(RequestRecord(at: now(), trigger: .keepAlive, outcome: "cli"))
        }
        context.lastKeepAliveAt = now()
        return (try? await cli.keepAlive()) ?? false
    }

    /// 403 with a valid, unexpired token -> sourceRejected (never prompts re-auth).
    /// Otherwise needsSignIn if the CLI itself reports signed out, else dataPaused.
    func classifyAuthFailure(status: Int, bundle: CredentialBundle) async -> CycleOutcome {
        let fingerprint = bundle.credential.fingerprint
        if status == 403, !bundle.credential.isExpired(now: now()) { return .sourceRejected }
        if let cli, let auth = try? await cli.authStatus(), !auth.loggedIn {
            return .needsSignIn(fingerprint: fingerprint)
        }
        return .dataPaused(fingerprint: fingerprint)
    }

    /// No credential anywhere: is Claude Code installed, and does it think it is signed in?
    func missingCredentialOutcome() async -> CycleOutcome {
        guard let cli else { return .claudeCodeMissing }
        guard let auth = try? await cli.authStatus() else { return .claudeCodeMissing }
        return auth.loggedIn ? .dataPaused(fingerprint: nil) : .signedOut
    }
}
