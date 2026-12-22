import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Refresh page (final-plan §3.7, §7.1 items 1–2). Options come from `RefreshSettings`, whose
/// invariant test proves each one is achievable under the 15-min floor and the 4/h cap.
struct RefreshPane: View {
    let context: SettingsContext
    @Bindable var preferences: Preferences
    @State private var showLog = false
    @State private var feedError: String?

    private var store: UsageStore { context.env.store }
    private var hasSessionWindow: Bool { store.snapshot?.windows.contains { $0.cadenceGroup == .session } ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(title: "Refresh", lede: "One request updates every window. Claude limits how often usage can be checked, so the fastest setting is every 15 minutes.")
            if context.demoFocusLive { liveGroup } else { mainGroups }
        }
        .onAppear(perform: reconcileLiveFeed)
        .sheet(isPresented: $showLog) { RequestLogSheet(log: store.device.budget.log) { showLog = false } }
    }

    @ViewBuilder private var mainGroups: some View {
        Group {
            SettingsGroup(name: "Last and next update") {
                // The scheduler is observable (next update, reason); the timeline re-reads the 60 s refresh cooldown (D-38).
                TimelineView(.periodic(from: .now, by: 10)) { _ in
                    let allowed = store.isManualRefreshAllowed
                    SettingRow(title: liveLine, caption: "Manual refresh (⌘R) waits at least \(Int(RefreshLimits.manualCooldown)) seconds between presses.",
                               anchor: "Last and next update") {
                        Button("Refresh now", action: context.actions.refresh).buttonStyle(GhostButtonStyle())
                            .disabled(!allowed).opacity(allowed ? 1 : 0.4)
                    }
                }
            }
            cadenceGroup
            smartGroup
            SettingsGroup(name: "Also refresh") {
                SwitchRow(title: "Refresh on wake", caption: "Check once the Mac wakes.", isOn: $preferences.refresh.refreshOnWake)
                SwitchRow(title: "Refresh when the network returns", caption: "Check once after reconnecting.",
                          isOn: $preferences.refresh.refreshOnNetworkReturn)
                SwitchRow(title: "Refresh when the popover opens", caption: "Only if the last update is more than half a cadence old.",
                          isOn: $preferences.refresh.refreshOnPopoverOpen)
            }
            liveGroup
        }
    }

    private var cadenceGroup: some View {
        SettingsGroup(name: "Cadence") {
            SettingRow(title: "Session window",
                       caption: hasSessionWindow ? "How often to check while the 5-hour window is active."
                                                 : "Your plan reports weekly windows only, so there is no session cadence.") {
                if hasSessionWindow {
                    SegmentedControl(selection: $preferences.refresh.session, options: Self.options(RefreshSettings.sessionOptions))
                } else {
                    TagBadge(text: "Not applicable")
                }
            }
            SettingRow(title: "Weekly windows", caption: "All models, Fable and other models.") {
                SegmentedControl(selection: $preferences.refresh.weekly, options: Self.options(RefreshSettings.weeklyOptions))
            }
            SettingRow(title: "Estimated requests", caption: estimate) { EmptyView() }
        }
    }

    private var smartGroup: some View {
        SettingsGroup(name: "Smart refresh") {
            SwitchRow(title: "Faster near a limit",
                      caption: "Once any window passes \(Int(preferences.refresh.nearLimitThreshold))%, check every window at the 15-minute minimum.",
                      isOn: $preferences.refresh.nearLimitEnabled)
            // Also sets the warning colour, so it stays usable when faster checks are off (D-43). A stored 75 or 95
            // shows the nearest offered choice selected.
            SettingRow(title: "Near-limit threshold", caption: SettingsCopy.nearLimitCaption) {
                SegmentedControl(selection: Binding(get: { SettingsCopy.nearLimitChoice(for: preferences.refresh.nearLimitThreshold) },
                                                    set: { preferences.refresh.nearLimitThreshold = $0 }),
                                 options: SettingsCopy.nearLimitChoices.map { ($0, "\(Int($0))") })
            }
            SwitchRow(title: "Follow activity", caption: "After 2 hours idle, use the weekly cadence.", isOn: $preferences.refresh.followActivity)
            SwitchRow(title: "Stretch on battery or Low Power Mode", caption: "Doubles every cadence while unplugged or in Low Power Mode.",
                      isOn: $preferences.refresh.stretchOnBattery)
        }
    }

    private var liveGroup: some View {
        SettingsGroup(name: "Live feed and log") {
            SwitchRow(title: "Live numbers from Claude Code",
                      caption: feedError ?? SettingsCopy.liveNumbersCaption(cadence: cadenceInEffect),
                      captionColour: feedError == nil ? Theme.ink3 : Theme.crit,
                      isOn: Binding(get: { preferences.liveFeed }, set: setLiveFeed))
            LiveSpeedPicker(selection: $preferences.liveUpdateSpeed, enabled: preferences.liveFeed, cadence: cadenceInEffect)
            SettingRow(title: "Request log", caption: "Every request this app made in the last 30 days.") {
                Button("View log") { showLog = true }.buttonStyle(GhostButtonStyle())
            }
        }
    }

    // MARK: copy

    static func options(_ cadences: [Cadence]) -> [(Cadence, String)] { cadences.map { ($0, title($0)) } }

    /// "15 min", "60 min", "3 h", "Manual" (mockup interval names).
    static func title(_ cadence: Cadence) -> String {
        guard case .every(let minutes) = cadence else { return "Manual" }
        return minutes >= 180 && minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min"
    }

    private var estimate: String { SettingsCopy.requestEstimate(preferences.refresh, hasSessionWindow: hasSessionWindow) }

    private var cadenceInEffect: String {
        SettingsCopy.cadenceInEffect(preferences.refresh, hasSessionWindow: hasSessionWindow,
                                     onBattery: context.env.scheduler.signals().onBatteryOrLowPower)
    }

    /// "Last update 1:46 pm · Next update 2:01 pm · session cadence, every 15 min".
    private var liveLine: String {
        let format = UsageFormat()
        let last = store.snapshot.map { "Last update \(format.clock(Self.nearestMinute($0.fetchedAt)))" } ?? "No update yet"
        guard let next = context.env.scheduler.nextUpdate else { return "\(last) · \(reasonText)" }
        return "\(last) · Next update \(format.clock(Self.nearestMinute(next))) · \(reasonText)"
    }

    private var reasonText: String {
        let settings = preferences.refresh
        switch context.env.scheduler.reason {
        case .sessionCadence: return "session cadence, every \(Self.title(settings.session))"
        case .weeklyCadence: return "weekly cadence, every \(Self.title(settings.weekly))"
        case .nearLimit: return "near a limit, every 15 min"
        case .idle: return "idle, using the weekly cadence"
        case .backoff: return "waiting after a failed update"
        case .resetBoundary: return "a window just reset"
        case .manualOnly: return "manual refresh only"
        case .initial: return "first update pending"
        }
    }

    nonisolated static func nearestMinute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded() * 60)
    }

    /// The switch follows what is really installed (D-20): after Reset, a hand edit or a failed change the stored
    /// preference can disagree, and then it could be neither turned on nor off.
    private func reconcileLiveFeed() {
        let installed = context.env.liveFeed.isInstalled
        if preferences.liveFeed != installed { preferences.liveFeed = installed }
    }

    private func setLiveFeed(_ on: Bool) {
        do {
            if on { try context.env.liveFeed.install() } else { try context.env.liveFeed.uninstall() }
            preferences.liveFeed = on
            feedError = nil
        } catch {
            feedError = SettingsCopy.liveFeedFailure(error, turningOn: on)
            if feedError == nil {
                preferences.liveFeed = on                                   // already installed / not installed: the wish is met
            } else if case StatusLineFeed.FeedError.changedSinceInstall = error, !on {
                try? context.env.liveFeed.uninstallIfInstalled()           // the wrapper no longer runs; drop our files only
                preferences.liveFeed = false
            } else {
                reconcileLiveFeed()
            }
        }
    }
}
