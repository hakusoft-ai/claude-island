import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// The views `SnapshotRenderer` rasterises, built from the same types the live app hosts.
@MainActor
enum SnapshotSurfaces {
    static func view(for surface: SnapshotSurface, scenario: DemoScenario, env: AppEnvironment,
                     preferences: Preferences) -> AnyView {
        switch surface {
        case .popover:
            return AnyView(PopoverView(env: env, preferences: preferences, actions: PopoverActions()))
        case .codexPopover:
            return AnyView(PopoverView(env: env, preferences: preferences, actions: PopoverActions(), initialService: .codex))
        case .statusItem:
            return AnyView(StatusItemBackdrop { StatusItemLabel(store: env.store, monitor: env.liveMonitor, preferences: preferences, now: env.now, credits: env.credits, codex: env.codex,
                                                                   previewUpdateVersion: scenario.previewUpdateVersion, frozenGlow: 1) })
        case .notchCompact:
            return AnyView(island(env: env, preferences: preferences, expanded: false))
        case .notchExpanded:
            return AnyView(island(env: env, preferences: preferences, expanded: true))
        case .onboarding:
            return AnyView(onboarding(scenario: scenario, env: env, preferences: preferences))
        case .settings, .history:
            return AnyView(settings(scenario: scenario, env: env, preferences: preferences))
        case .settingsAlerts:
            return AnyView(settings(scenario: scenario, env: env, preferences: preferences, section: .alerts))
        }
    }

    private static func onboarding(scenario: DemoScenario, env: AppEnvironment, preferences: Preferences) -> some View {
        var state: SignInFlow.State?
        if case .onboarding(let step) = scenario.surface {
            switch step {
            case "signingIn": state = .waiting
            case "success": state = .succeeded(email: env.store.snapshot?.accountEmail, plan: env.store.snapshot?.plan?.label)
            default: break
            }
        }
        return OnboardingView(store: env.store, flow: nil, claudePath: env.claudePath,
                              actions: PopoverActions(), demoState: state) {}
    }

    private static func settings(scenario: DemoScenario, env: AppEnvironment, preferences: Preferences,
                                 section forced: SettingsSection? = nil) -> some View {
        var section = SettingsSection.general
        var query = ""
        var historyEmpty = false
        if scenario.liveFeed != nil { section = .refresh }
        if scenario.demoAPIKeys != nil { section = .apiKeys }
        switch scenario.surface {
        case .settings(let demoSection, let demoQuery): (section, query) = (demoSection, demoQuery)
        case .history(let empty): (section, historyEmpty) = (.history, empty)
        default: break
        }
        if let forced { (section, query) = (forced, "") }
        // Built so the Updates group renders, but never started: no Sparkle updater, no network, no checks, no
        // notifications. Its choices go to the snapshot's own throwaway suite, never the real preferences.
        let updates = UserDefaults(suiteName: AppDelegate.demoSuite).map { UpdateController(defaults: $0) }
        let context = SettingsContext(env: env, preferences: preferences, actions: PopoverActions(), updates: updates,
                                      configDir: "~/.claude", demoHistoryEmpty: historyEmpty,
                                      demoFocusLive: scenario.liveFeed != nil)
        return SettingsRootView(context: context, section: section, query: query)
    }

    /// The island on a neutral backdrop (it is black, so a transparent PNG would hide it in dark mode).
    private static func island(env: AppEnvironment, preferences: Preferences, expanded: Bool) -> some View {
        let threshold = preferences.refresh.nearLimitThreshold
        let now = env.now()
        let shown = env.liveMonitor.shown(env.store.snapshot, now: now)?.snapshot
        let content = IslandContent.make(phase: env.store.phase, snapshot: shown, notice: env.store.notice, choice: preferences.islandWindow,
                                         hidden: preferences.hiddenWindows, showRemaining: preferences.showRemaining, threshold: threshold, now: now,
                                         credits: env.credits.status(for: shown, now: now),
                                         codex: env.codex.section(preferences: preferences, now: now))
        let size = CGSize(width: expanded ? Theme.islandExpandedWidth : Theme.islandCompact.width,
                          height: expanded ? content.expandedHeight : Theme.islandCompact.height)
        let updated = shown.map { "Updated \(UsageFormat.duration(now.timeIntervalSince($0.fetchedAt))) ago" } ?? ""
        return ZStack(alignment: .top) {
            NotchShape(bottomRadius: expanded ? 30 : 18).fill(Theme.islandBackground)
            VStack(spacing: 0) {
                NotchCompactView(content: content, notchWidth: 0, live: env.liveMonitor.status(at: now), expanded: expanded)
                    .frame(height: Theme.islandCompact.height)
                if expanded {
                    NotchExpandedView(content: content, updated: updated, seriesColour: { Theme.series(for: $0) }, action: { _ in }, openDetails: {})
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // The halo at the top of its breath, so a still shows what the glow looks like (near-limit-glow.html A).
        .background {
            if !expanded, let glow = content.compact.glow { IslandHalo(shape: AnyShape(NotchShape(bottomRadius: 18)), glow: glow, level: 1) }
        }
        .environment(\.colorScheme, .dark)
        .padding(!expanded && content.compact.glow != nil ? 34 : 12)
        .background(Color(white: 0.5))
    }
}

/// A menu-bar-coloured strip so the label's primary-colour glyph reads in both appearances.
private struct StatusItemBackdrop<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().padding(.horizontal, 10).frame(height: 24)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.92))
    }
}
