import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

struct PopoverActions {
    var refresh: () -> Void = {}
    var openSettings: () -> Void = {}
    /// Settings, on the API keys page (the card's "Open Settings").
    var openAPIKeysSettings: () -> Void = {}
    var quit: () -> Void = {}
    var signIn: () -> Void = {}
    var reconnect: () -> Void = {}
    var tryAgain: () -> Void = {}
    var copyDiagnostics: () -> Void = {}
    var install: () -> Void = {}
    var locate: () -> Void = {}
    var relaunch: () -> Void = {}
    var dismissNotice: () -> Void = {}
    /// Reset app data: throws (and changes nothing) when the status line cannot be restored first.
    var resetAppData: () throws -> Void = {}
}

/// Menu bar popover. Service selection is local to the window. Menu bar
/// and notch visibility continue to use their own saved preferences.
struct PopoverView: View {
    let env: AppEnvironment
    let preferences: Preferences
    let actions: PopoverActions
    let updates: UpdateController?
    private struct HistoryRequest: Equatable {
        let account: String?
        let fetchedAt: Date?
        let enabled: Bool
    }

    @State private var samples: [HistorySample] = []
    @State private var sampleAccount: String?
    // Preserve expansion when rows switch to a scroll view on shorter screens.
    @State private var allAnthropicKeys = false
    @State private var allOpenAIKeys = false
    /// The 30 s clock slot of the last tokens refresh (see `TokenMath.tickSlot`).
    @State private var tokenSlot = -1

    @State private var selection: ServiceKind
    private var store: UsageStore { env.store }
    private var format: UsageFormat { UsageFormat() }

    init(env: AppEnvironment, preferences: Preferences, actions: PopoverActions, updates: UpdateController? = nil,
         initialService: ServiceKind = .claude) {
        _selection = State(initialValue: initialService)
        self.env = env
        self.updates = updates
        self.preferences = preferences
        self.actions = actions
        // Demo renders are rasterised before any `.task` runs, so their trail is read up front.
        let account = env.store.snapshot?.accountId
        _sampleAccount = State(initialValue: account)
        _samples = State(initialValue: env.demo != nil && preferences.keepHistory ? account.map { env.history.load(accountId: $0) } ?? [] : [])
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let now = env.now()
            let merged = env.liveMonitor.shown(store.snapshot, now: now)
            let snapshot = merged?.snapshot
            let source = SourceInfo(sources: env.liveMonitor.isEnabled ? merged?.sources ?? [:] : [:], nextCheck: env.scheduler.nextUpdate,
                                    feedIsLive: env.liveMonitor.status(at: now).isLive)
            let codex = env.codex.section(preferences: preferences, now: now)
            let showingCodex = selection == .codex && codex != nil
            let hasClaude = snapshot.map(showsWindows) ?? false
            VStack(alignment: .leading, spacing: 0) {
                PopoverHeader(subtitle: showingCodex ? "Local Codex logs" : snapshot?.accountEmail,
                              plan: codex == nil && hasClaude ? snapshot?.plan?.label : nil,
                              canRefresh: showingCodex || store.isManualRefreshAllowed,
                              isRefreshing: !showingCodex && store.isRefreshing,
                              refresh: { if showingCodex { env.codex.refresh(force: true) } else { actions.refresh() } },
                              settings: actions.openSettings, showsUpdate: updates.map { UpdateCopy.showsGearDot(phase: $0.phase) } ?? false)
                if let codex {
                    ServicePicker(selected: showingCodex ? .codex : .claude, claudePlan: snapshot?.plan?.label,
                                  claudeStatus: hasClaude ? claudeStatus(snapshot, now: now) : .ok,
                                  codex: codex, select: { selection = $0 })
                        .padding(.horizontal, 22)
                }
                ScrollablePanel {
                    if showingCodex, let codex, let reading = env.codex.reading {
                        CodexSectionView(section: codex, reading: reading, preferences: preferences, now: now)
                        if env.codexTokens.isAvailable {
                            TokensRowView(service: .codex, model: env.codexTokens, preferences: preferences, now: now,
                                          openSettings: actions.openSettings)
                        }
                        openAIKeys(codex: codex, now: now)
                    } else {
                        if store.firstLoadHoldUntil == nil,
                           let banner = Banner.make(phase: store.phase, snapshot: snapshot, notice: store.notice,
                                                    penaltyBox: store.device.budget.isPenaltyBox, now: now, format: format) {
                            BannerView(banner: banner, actions: actions).padding(.vertical, 12)
                        }
                        content(snapshot, source: source, now: now)
                            .opacity(store.phase.dimsValues ? 0.6 : 1)
                            .saturation(store.phase.dimsValues ? 0.3 : 1)
                        if env.claudeTokens.isAvailable {
                            TokensRowView(service: .claude, model: env.claudeTokens, preferences: preferences, now: now,
                                          openSettings: actions.openSettings)
                        }
                        if keysPlacement(env.apiKeys) != .hidden {
                            APIKeysGroupView(provider: .anthropic, model: env.apiKeys, preferences: preferences, now: now,
                                             openSettings: actions.openAPIKeysSettings, showAll: $allAnthropicKeys)
                        }
                        if codex == nil { openAIKeys(codex: nil, now: now) }
                    }
                    if let updates { UpdateRows(updates: updates) }
                }
                .id(showingCodex)
                PopoverFooter(text: showingCodex ? (codex?.sourceText ?? "") : footerText(snapshot, now: now),
                              showsStyle: showingCodex || hasClaude, monitor: env.liveMonitor, now: env.now,
                              preferences: preferences, actions: actions, codex: showingCodex,
                              fresh: showingCodex ? codex?.isStale == false : !store.phase.dimsValues && hasClaude)
            }
            .onChange(of: codex == nil) { _, missing in if missing { selection = .claude } }
            .onChange(of: now) {
                // Only the 30 s tick refreshes: other redraws also change `now`.
                let slot = TokenMath.tickSlot(now)
                guard slot != tokenSlot else { return }
                tokenSlot = slot
                refreshTokens(snapshot: snapshot, now: now)
            }
            .onChange(of: selection) { refreshTokens(snapshot: snapshot, now: now) }
        }
        .frame(width: Theme.popoverWidth)
        .background(Theme.surface.opacity(0.9))
        .background(.ultraThinMaterial)
        .task(id: HistoryRequest(account: store.snapshot?.accountId, fetchedAt: store.snapshot?.fetchedAt,
                                 enabled: preferences.keepHistory)) { await loadSamples() }
        .onAppear {
            env.liveMonitor.tick()
            env.codex.refresh()
            tokenSlot = TokenMath.tickSlot(env.now())
            refreshTokens(snapshot: env.liveMonitor.shown(store.snapshot, now: env.now())?.snapshot, now: env.now(), force: true)
            // A reading older than 15 min refreshes on open; groups hidden from the popover fetch nothing.
            if preferences.apiKeysEnabled, preferences.apiKeysVisibleInPopover { env.apiKeys.refreshIfStale(); env.openAIKeys.refreshIfStale() }
        }          // never show a reading older than the popover's last close
    }

    /// Re-reads the local logs for the service on screen: on open, on the 30 s tick and when the tab changes.
    private func refreshTokens(snapshot: UsageSnapshot?, now: Date, force: Bool = false) {
        if selection == .codex, env.codexTokens.isAvailable, env.codex.section(preferences: preferences, now: now) != nil {
            let windows = env.codex.reading?.windows ?? []
            env.codexTokens.refresh(intervals: { TokenIntervals.codex(windows: windows, now: $0) }, now: now, force: force)
        } else if env.claudeTokens.isAvailable {
            let windows = snapshot?.windows ?? []
            let hidden = preferences.hiddenWindows
            env.claudeTokens.refresh(intervals: { TokenIntervals.claude(windows: windows, hidden: hidden, now: $0) }, now: now, force: force)
        }
    }

    private func keysPlacement(_ model: APIKeysModel) -> APIKeysGroup.Placement {
        APIKeysGroup.placement(enabled: preferences.apiKeysEnabled, visibleInPopover: preferences.apiKeysVisibleInPopover, state: model.state)
    }

    /// OpenAI's keys under Codex. Without a Codex section a connected OpenAI gets its own small "● OpenAI" heading; a provider
    /// that was never connected shows its "connect" row only under Codex.
    @ViewBuilder
    private func openAIKeys(codex: CodexSection?, now: Date) -> some View {
        let placement = keysPlacement(env.openAIKeys)
        if placement == .group || (placement == .connect && codex != nil) {
            if codex == nil { OpenAIHeader() }
            APIKeysGroupView(provider: .openai, model: env.openAIKeys, preferences: preferences, now: now,
                             openSettings: actions.openAPIKeysSettings, showAll: $allOpenAIKeys)
        }
    }

    private func claudeStatus(_ snapshot: UsageSnapshot?, now: Date) -> PaceStatus {
        let visible = WindowVisibility.visible(snapshot?.windows ?? [], hidden: preferences.hiddenWindows)
        guard let highest = visible.filter({ !$0.hasReset(now: now) }).max(by: { $0.usedPercent < $1.usedPercent })
        else { return .ok }
        return PaceStatus.of(highest, hinted: false, threshold: preferences.refresh.nearLimitThreshold)
    }

    private func showsWindows(_ snapshot: UsageSnapshot?) -> Bool {
        guard let snapshot, !snapshot.reportsNoLimits else { return false }
        return ![.claudeCodeMissing, .signedOut, .signingIn, .disconnected].contains(store.phase)
    }

    @ViewBuilder
    private func content(_ snapshot: UsageSnapshot?, source: SourceInfo, now: Date) -> some View {
        if [.claudeCodeMissing, .signedOut, .signingIn, .disconnected].contains(store.phase) {
            EmptyView()                                      // the banner carries the message and action
        } else if let snapshot {
            if snapshot.reportsNoLimits {
                MessageCard(title: "No usage limits reported",
                            message: "Your account didn't report any limits. This is not 0%. We'll keep checking.")
            } else {
                windows(snapshot, source: source, now: now)
            }
        } else if let until = store.firstLoadHoldUntil {
            let hold = Banner.firstLoadHold(until: until, format: format)
            MessageCard(title: hold.title, message: hold.message ?? "")
        } else {
            SkeletonMeters().padding(.bottom, 12)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Fetching usage")
        }
    }

    @ViewBuilder
    private func windows(_ snapshot: UsageSnapshot, source: SourceInfo, now: Date) -> some View {
        let threshold = preferences.refresh.nearLimitThreshold
        let visible = WindowVisibility.visible(snapshot.windows, hidden: preferences.hiddenWindows)
        let credits = env.credits.status(for: snapshot, now: now)
        let context = CardContext(now: now, threshold: threshold, showRemaining: preferences.showRemaining, source: source,
                                  creditsPaying: credits?.isPaying ?? false, forecasts: !store.phase.dimsValues)
        if let credits, credits.isPaying { CreditsCard(status: credits, now: now).padding(.top, 12) }
        if visible.isEmpty {
            MessageCard(title: "All limits are hidden", message: "Choose limits in Settings → General → Windows to show.")
                .padding(.vertical, 14)
        } else {
            UsageDashboard(windows: visible, samples: preferences.keepHistory && sampleAccount == snapshot.accountId ? samples : [],
                           style: preferences.popoverStyle, context: context)
        }
        if let credits {
            if !credits.isPaying { CreditsCard(status: credits, now: now).padding(.bottom, 12) }
        } else if let spend = snapshot.spend { SpendRow(spend: spend).padding(.bottom, 12) }
    }

    private func footerText(_ snapshot: UsageSnapshot?, now: Date) -> String {
        // D-28: first load says what is happening (approved mockup footer), never a blank skeleton.
        guard let snapshot else { return store.phase == .loading || store.isRefreshing ? "Fetching usage…" : "Not updated yet" }
        if store.isRefreshing { return "Refreshing…" }
        let age = now.timeIntervalSince(snapshot.fetchedAt)
        return "Anthropic checked \(age < 60 ? "\(Int(max(age, 0))) s" : UsageFormat.duration(age)) ago"
    }

    private func loadSamples() async {
        guard preferences.keepHistory, let account = store.snapshot?.accountId else { samples = []; return }
        if sampleAccount != account { samples = []; sampleAccount = account }
        let history = env.history
        if case .success(let loaded) = await history.loadAsync(accountId: account),
           !Task.isCancelled, account == store.snapshot?.accountId, preferences.keepHistory { samples = loaded }
    }
}

/// "● OpenAI" above the keys group when Codex tracking is off or unavailable: the Codex colour, the name only.
struct OpenAIHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.codexService).frame(width: 8, height: 8).accessibilityHidden(true)
            Text("OpenAI").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 16).padding(.top, 10)
        .accessibilityElement(children: .combine)
    }
}

struct BannerView: View {
    let banner: Banner
    let actions: PopoverActions
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(banner.title).font(.system(size: 12.5, weight: .semibold))
            if let message = banner.message { Text(message).font(.system(size: 12)).foregroundStyle(Theme.ink2) }
            if !banner.actions.isEmpty {
                HStack {
                    ForEach(banner.actions, id: \.self) { action in
                        Button(action == .copyDiagnostics && copied ? "Copied" : Self.title(action)) { run(action) }.controlSize(.small)
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Self.wash(banner.tone)))
    }

    static func wash(_ tone: Banner.Tone) -> Color {
        switch tone {
        case .crit: return Theme.critWash
        case .warn: return Theme.warnWash
        case .info: return Theme.signalWash
        }
    }

    static func title(_ action: Banner.Action) -> String {
        switch action {
        case .install: return "Install Claude Code"
        case .locate: return "Locate…"
        case .signIn: return "Sign in with Claude Code"
        case .reconnect: return "Reconnect"
        case .copyDiagnostics: return "Copy diagnostics"
        case .tryAgain: return "Try again"
        case .relaunch: return "Relaunch"
        case .dismiss: return "OK"
        }
    }

    private func run(_ action: Banner.Action) {
        switch action {
        case .install: actions.install()
        case .locate: actions.locate()
        case .signIn: actions.signIn()
        case .reconnect: actions.reconnect()
        case .copyDiagnostics:
            actions.copyDiagnostics()
            copied = true        // D-40: "Copied" for about two seconds
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        case .tryAgain: actions.tryAgain()
        case .relaunch: actions.relaunch()
        case .dismiss: actions.dismissNotice()
        }
    }
}

struct MessageCard: View {
    let title: String
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.label)
            Text(message).font(Theme.caption).foregroundStyle(Theme.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.surface2))
    }
}

/// Scroll only the readings on short screens, keeping refresh, settings and
/// view controls accessible even when a long API key list is unfolded.
private struct ScrollablePanel<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat?

    var body: some View {
        let limit = max(220, (NSScreen.main?.visibleFrame.height ?? 820) - 225)
        let rows = VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
        if let contentHeight, contentHeight > limit {
            ScrollView { rows }.frame(height: limit)
        } else {
            rows
        }
    }
}

private struct ServicePicker: View {
    let selected: ServiceKind
    let claudePlan: String?
    let claudeStatus: PaceStatus
    let codex: CodexSection
    let select: (ServiceKind) -> Void

    var body: some View {
        HStack(spacing: 2) {
            tab(.claude, plan: claudePlan, status: claudeStatus)
            tab(.codex, plan: codex.planTitle,
                status: codex.binding.status == .ok ? .ok : codex.binding.status == .near ? .near : .limit)
        }
        .padding(4)
        .background(Theme.track, in: RoundedRectangle(cornerRadius: 12))
    }

    private func tab(_ service: ServiceKind, plan: String?, status: PaceStatus) -> some View {
        let active = selected == service
        return Button { select(service) } label: {
            HStack(spacing: 8) {
                Circle().fill(Theme.service(service)).frame(width: 8, height: 8)
                Text(service.name).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(active ? Theme.ink : Theme.ink2)
                if let plan {
                    Text(plan).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.ink3)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                if status != .ok { StatusGlyph(status: status) }
            }
            .frame(maxWidth: .infinity).frame(height: 34)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 9).fill(Theme.raised)
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityValue(service == .codex ? codex.accessibilityValue : (status == .ok ? "" : status.label))
    }
}

private struct PopoverHeader: View {
    let subtitle: String?
    let plan: String?
    let canRefresh: Bool
    let isRefreshing: Bool
    let refresh: () -> Void
    let settings: () -> Void
    let showsUpdate: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 11) {
            AppMark(size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(AppIdentity.name).font(.system(size: 18, weight: .bold)).tracking(-0.5).fixedSize()
                    if let plan {
                        Text(plan).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink2)
                            .lineLimit(1).padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.track, in: Capsule())
                    }
                }
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                Button(action: refresh) {
                    Group {
                        if isRefreshing && !reduceMotion { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise") }
                    }.frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .keyboardShortcut("r")
                .disabled(!canRefresh || isRefreshing)
                .opacity(canRefresh || isRefreshing ? 1 : 0.45)
                .help(isRefreshing ? "Refreshing…" : canRefresh ? "Refresh (⌘R)" : "Manual refresh is unavailable right now")
                .accessibilityLabel(isRefreshing ? "Refreshing" : "Refresh")
                Button(action: settings) {
                    Image(systemName: "gearshape").frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .help("Settings").accessibilityLabel("Settings")
                .overlay(alignment: .topTrailing) {
                    if showsUpdate {
                        Circle().fill(Theme.plot).frame(width: 6, height: 6).padding(.top, 4).accessibilityHidden(true)
                    }
                }
            }
            .font(.system(size: 16)).buttonStyle(.plain).foregroundStyle(Theme.ink2)
        }
        .foregroundStyle(Theme.ink)
        .padding(EdgeInsets(top: 18, leading: 22, bottom: 16, trailing: 16))
    }
}

private struct PopoverFooter: View {
    let text: String
    let showsStyle: Bool
    let monitor: LiveFeedMonitor
    let now: () -> Date
    @Bindable var preferences: Preferences
    let actions: PopoverActions
    let codex: Bool
    let fresh: Bool

    var body: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 4) {
                if !codex { LiveStatusPill(monitor: monitor, now: now) }
                HStack(spacing: 7) {
                    Circle().fill(fresh ? Theme.plot : Theme.ink4).frame(width: 6, height: 6)
                    Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsStyle {
                HStack(spacing: 2) {
                    style(.pace, "Pace", "chart.xyaxis.line")
                    style(.bars, "Bars", "text.alignleft")
                    style(.rings, "Rings", "circle.dotted")
                }
                .padding(3).background(Theme.track, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .contain).accessibilityLabel("Meter style")
                Rectangle().fill(Theme.lineStrong).frame(width: 0.5, height: 20).padding(.leading, 4)
            }
            Button(action: actions.quit) {
                Image(systemName: "power").font(.system(size: 15)).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.ink2).help("Quit Claude Island").accessibilityLabel("Quit Claude Island")
        }
        .padding(EdgeInsets(top: 11, leading: 22, bottom: 11, trailing: 16))
        .background(Theme.surface2.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func style(_ choice: Preferences.PopoverStyle, _ title: String, _ symbol: String) -> some View {
        let selected = preferences.popoverStyle == choice
        return Button { preferences.popoverStyle = choice } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? Theme.ink : Theme.ink3)
                .frame(width: 34, height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Theme.raised : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
