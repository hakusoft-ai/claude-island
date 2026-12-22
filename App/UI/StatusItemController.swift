import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Owns the NSStatusItem and the NSPopover. The label is a SwiftUI view rendering
/// `StatusItemModel`, re-evaluated whenever the store or preferences change (Observation).
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let store: UsageStore
    private let preferences: Preferences
    private let monitor: LiveFeedMonitor
    private let now: @Sendable () -> Date
    private let updates: UpdateController?
    private let credits: CreditsModel?
    private let codex: CodexModel?
    private var accessibilityTimer: Timer?
    var onPopoverOpened: () -> Void = {}
    /// While Settings is open the popover must not close on outside clicks or when Settings activates (D-33).
    private var pinnedForSettings = false

    init(store: UsageStore, monitor: LiveFeedMonitor, preferences: Preferences, now: @escaping @Sendable () -> Date,
         updates: UpdateController? = nil, credits: CreditsModel? = nil, codex: CodexModel? = nil, content: NSViewController) {
        self.credits = credits
        self.codex = codex
        self.store = store
        self.preferences = preferences
        self.monitor = monitor
        self.now = now
        self.updates = updates
        super.init()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = content
        guard let button = item.button else { return }
        let label = LabelHost(rootView: StatusItemLabel(store: store, monitor: monitor, preferences: preferences, now: now, updates: updates, credits: credits, codex: codex))
        label.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
        // A variable-length status item does not follow a SwiftUI subview's size by itself: resize
        // the item whenever the label's content size changes (style, percent, countdown, badge).
        label.onSizeChange = { [weak self] width in self?.item.length = ceil(width) + 12 }
        item.length = ceil(label.fittingSize.width) + 12
        button.target = self
        button.action = #selector(toggle)
        button.setAccessibilityLabel(AppIdentity.name)
        updateAccessibilityValue()
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.updateAccessibilityValue(observe: false) }
        }
    }

    /// D-48: VoiceOver reads the usage, not just the app name. Re-armed on every change of the store,
    /// the live feed or the preferences.
    private func updateAccessibilityValue(observe: Bool = true) {
        guard let button = item.button else { return }
        let now = self.now()
        let shown = monitor.shown(store.snapshot, now: now)?.snapshot
        let usage = StatusItemModel.accessibilityValue(
            phase: store.phase, snapshot: shown, choice: preferences.bindingWindow, threshold: preferences.refresh.nearLimitThreshold,
            now: now, hidden: preferences.hiddenWindows, showRemaining: preferences.showRemaining,
            credits: credits?.status(for: shown, now: now),
            codex: codex?.section(preferences: preferences, now: now), servicesChoice: preferences.codexEnabled ? preferences.menuBarServices : .claudeOnly,
            style: preferences.menuBarStyle)
        // update-indicator.html 2: the arrow is also spoken, and hovering the item names the version.
        let version = updates.flatMap { UpdateCopy.menuBarUpdateVersion(phase: $0.phase) }
        button.toolTip = version.map(UpdateCopy.menuBarTooltip(version:))
        button.setAccessibilityValue(version == nil ? usage : "\(usage), update available")
        guard observe else { return }
        withObservationTracking {
            _ = (store.phase, store.snapshot, preferences.bindingWindow, preferences.hiddenWindows,
                 preferences.showRemaining, preferences.refresh, monitor.shown(store.snapshot, now: now), updates?.phase, credits?.samples,
                 preferences.codexEnabled, preferences.menuBarServices, codex?.reading)
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateAccessibilityValue() }
        }
    }

    func setAppearance(_ appearance: NSAppearance?) {
        popover.appearance = appearance
        // A pinned popover can outlive the change. Apply the override to its
        // hosted content as well, including before it has a window.
        popover.contentViewController?.view.appearance = appearance
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool { !pinnedForSettings }

    @objc func toggle() {
        if popover.isShown { endSettingsPin(); popover.performClose(nil) } else { show() }
    }

    func show() {
        guard let button = item.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        onPopoverOpened()
        updates?.surface(.popover, open: true)
    }

    func popoverDidClose(_ notification: Notification) { updates?.surface(.popover, open: false) }

    /// While Settings is open the popover stays up beside it, so every change is visible live.
    /// Returns the popover's screen frame so the Settings window can sit next to it, not over it.
    @discardableResult
    func pinForSettings() -> NSRect? {
        pinnedForSettings = true
        popover.behavior = .applicationDefined
        if !popover.isShown { show() }
        return popover.contentViewController?.view.window?.frame
    }

    /// Settings closed: the popover goes back to closing on any click outside it.
    func endSettingsPin() {
        pinnedForSettings = false
        popover.behavior = .transient
    }
}

/// Hosting view that reports content-size changes, so the status item can follow the label.
private final class LabelHost<Content: View>: NSHostingView<Content> {
    var onSizeChange: (CGFloat) -> Void = { _ in }
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        let width = fittingSize.width
        DispatchQueue.main.async { [weak self] in self?.onSizeChange(width) }
    }
}

/// Glyph + text/bars, per `StatusItemModel`. Template glyph unless "tint at thresholds" is on.
struct StatusItemLabel: View {
    let store: UsageStore
    let monitor: LiveFeedMonitor
    let preferences: Preferences
    let now: @Sendable () -> Date
    var updates: UpdateController? = nil
    var credits: CreditsModel? = nil
    var codex: CodexModel? = nil
    /// Snapshot/fixture use only: shows the update arrow without a Sparkle session.
    var previewUpdateVersion: String? = nil
    /// Snapshot/fixture use only: holds the glow at this level, since a still can't show it breathing.
    var frozenGlow: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Re-evaluated every 30 s so countdowns tick and a passed reset drops its number (Round 4, B 3.4).
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in label }
    }

    @ViewBuilder private var label: some View {
        let shown = monitor.shown(store.snapshot, now: now())?.snapshot
        let model = StatusItemModel.make(
            phase: store.phase, snapshot: shown, style: preferences.menuBarStyle,
            choice: preferences.bindingWindow, threshold: preferences.refresh.nearLimitThreshold, now: now(),
            hidden: preferences.hiddenWindows, showRemaining: preferences.showRemaining,
            credits: credits?.status(for: shown, now: now()),
            codex: codex?.section(preferences: preferences, now: now()), servicesChoice: preferences.codexEnabled ? preferences.menuBarServices : .claudeOnly
        )
        // D-21: "Tint at thresholds" off keeps glyph, arrow and percent all neutral.
        let tone = model.tone(tinting: preferences.tintAtThresholds)
        // Read here (not in a helper) so Observation tracks the update phase.
        let updateVersion = previewUpdateVersion ?? updates.flatMap { UpdateCopy.menuBarUpdateVersion(phase: $0.phase) }
        if !model.services.isEmpty {
            servicesLabel(model, updateVersion: updateVersion)
        } else {
        HStack(spacing: 4) {
            // Mockup menubar-redesign.html 1: the ring carries the reading (fill + even-pace tick); other styles keep the glyph.
            // near-limit-glow.html, menu bar A: from the threshold an amber (red from 90 %) glow breathes around the
            // mark. Needs "Pulse near limits" on and Reduce Motion off; stays inside the item's own box. The glow is
            // coloured even with "Tint at thresholds" off (the default), where the mark and number stay neutral (D-21).
            let glow = preferences.pulse && !reduceMotion ? model.glow : nil
            Breathing(period: glow?.period, frozen: frozenGlow) { level in
                let mark = Group {
                    if let ring = model.ring {
                        MenuBarRing(fraction: ring.fraction, paceFraction: ring.paceFraction)
                    } else {
                        Image("MenuBarGlyph").renderingMode(.template)
                    }
                }
                .foregroundStyle(tint(tone))
                Self.glowing(mark, glow: glow, level: level)
            }
            // Mockup menubar-short-name.html C: no app name beside a reading; the ring is the mark. The name stays
            // only while there is no reading at all (not installed, signed out, first load), never because a style
            // such as Icon has no text of its own.
            if model.showsName {
                Text(AppIdentity.name).font(.system(size: 11, weight: .semibold))
            }
            // glance-data.html 2: name the limit the reading is for, so a switch between limits is visible.
            if let limit = model.limit {
                Text(limit).font(.system(size: 11, weight: .semibold))
            }
            if !model.bars.isEmpty { MiniBars(values: model.bars) }
            if let text = model.text {
                Text(text).font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(tint(tone))
            }
            if let detail = model.detail {
                Text("· \(detail)").font(.system(size: 11).monospacedDigit())   // full strength: .secondary was too faint on some Macs
            }
            if let badge = model.badge { Image(systemName: Self.symbol(badge)).font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.warn) }
            // update-indicator.html 2: an arrow at the very end, in the menu bar's own text colour.
            if updateVersion != nil {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            }
        }
        .opacity(model.dimmed ? 0.5 : 1)
        .fixedSize()
        }
    }

    /// mockups/claude-and-codex.html, menu bar A: `● Claude 3%  ● Codex 94%`, a dot, the bold name and the bold percent per
    /// service. A dimmed service (Claude's stale phases) is drawn at 55 %; old Codex figures stay in full colour with a short age; the glow breathes around that service's dot.
    @ViewBuilder private func servicesLabel(_ model: StatusItemModel, updateVersion: String?) -> some View {
        HStack(spacing: 6) {
            ForEach(model.services, id: \.service) { part in
                let glow = preferences.pulse && !reduceMotion ? part.glow : nil
                HStack(spacing: 3) {
                    Breathing(period: glow?.period, frozen: frozenGlow) { level in
                        Self.glowing(Circle().fill(Theme.service(part.service)).frame(width: 7, height: 7), glow: glow, level: level)
                    }
                    Text(part.service.name).font(.system(size: 11, weight: .bold))
                    Text(part.text).font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(tint(part.tone(tinting: preferences.tintAtThresholds)))
                    // mockups/codex-alerts-age.html 1A: old Codex figures stay in full colour and gain a short age.
                    if let age = part.age { Text(age).font(.system(size: 11)).opacity(0.7) }
                }
                .opacity(part.dimmed ? 0.55 : 1)
                .accessibilityElement(children: .combine)
            }
            if let badge = model.badge { Image(systemName: Self.symbol(badge)).font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.warn) }
            if updateVersion != nil {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            }
        }
        .fixedSize()
    }

    /// The mark with its breathing glow behind it. The two blurred shadows are drawn once at full strength on a copy of the
    /// mark and flattened; the breath only changes that layer's opacity (0.15 at rest, 1 at the peak). Shadows never touch
    /// layout, so the item's width cannot change with the breath.
    @ViewBuilder static func glowing<Mark: View>(_ mark: Mark, glow: NearLimitGlow?, level: Double) -> some View {
        if let glow {
            let colour = glow.red ? Theme.crit : Theme.warn
            ZStack {
                mark
                    .shadow(color: colour, radius: 1.5 + 1.5 * glow.intensity)
                    .shadow(color: colour.opacity(0.7), radius: 3 + 2 * glow.intensity)
                    .compositingGroup()
                    .opacity(0.15 + 0.85 * level)
                mark
            }
        } else {
            mark
        }
    }

    func tint(_ tone: StatusItemModel.Tone) -> Color {
        switch tone {
        case .normal: return .primary
        case .warn: return Theme.warn
        case .crit: return Theme.crit
        }
    }

    static func symbol(_ badge: StatusItemModel.Badge) -> String {
        switch badge {
        case .warning: return "exclamationmark.triangle.fill"
        case .paused: return "pause.fill"
        case .signIn: return "person.crop.circle.badge.exclamationmark"
        }
    }
}

struct MiniBars: View {
    let values: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.25))
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary).frame(height: 14 * value)
                }
                .frame(width: 3, height: 14)
            }
        }
    }
}

/// Live ring (menubar-redesign.html 1): a 14 pt track, the fill from 12 o'clock, and a short tick where even
/// pace stands now. Drawn in the foreground style so it follows the menu bar's light/dark and the threshold tint.
struct MenuBarRing: View {
    let fraction: Double
    let paceFraction: Double?

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = size.width / 2 - 1.6
            let style = StrokeStyle(lineWidth: 2.3, lineCap: .round)
            func arc(_ to: Double) -> Path {
                Path { $0.addArc(center: centre, radius: radius, startAngle: .degrees(-90),
                                 endAngle: .degrees(-90 + 360 * to), clockwise: false) }
            }
            context.opacity = 0.25                                                    // faint track
            context.stroke(arc(1), with: .foreground, style: StrokeStyle(lineWidth: 2.3))
            context.opacity = 1
            if fraction > 0 { context.stroke(arc(min(fraction, 0.999)), with: .foreground, style: style) }
            if let pace = paceFraction {
                // Even pace: a thin notch cut across the ring, visible on the fill and on the track alike.
                let angle = (-90 + 360 * pace) * .pi / 180
                var tick = Path()
                tick.move(to: CGPoint(x: centre.x + (radius - 2.2) * cos(angle), y: centre.y + (radius - 2.2) * sin(angle)))
                tick.addLine(to: CGPoint(x: centre.x + (radius + 2.2) * cos(angle), y: centre.y + (radius + 2.2) * sin(angle)))
                context.blendMode = .clear
                context.stroke(tick, with: .color(.black), style: StrokeStyle(lineWidth: 1.4))
            }
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

