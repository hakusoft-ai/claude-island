import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// One panel, on the built-in notched display. Geometry from `NotchMetrics`, show/hide from
/// `NotchVisibility` (both pure and tested). Never key: focus stays with the frontmost app.
@MainActor
final class NotchController: NotchPresenter {
    private let store: UsageStore
    private let monitor: LiveFeedMonitor
    private let preferences: Preferences
    private let now: @Sendable () -> Date
    private let credits: CreditsModel?
    private let codex: CodexModel?
    private let openDetails: () -> Void
    private var panel: NotchPanel?
    private var host: NotchHostingView<NotchIslandView>?
    private let model = NotchIslandModel()
    private var shown = false
    private var geometry: NotchGeometry?
    private var expanded = false
    var onExpandedChange: (Bool) -> Void = { _ in }     // the update gate treats an expanded island as open
    private var forced: IslandPlacement?
    private var content = IslandContent.make(phase: .loading, snapshot: nil, choice: nil, threshold: 80, now: Date())
    /// Runs the island's panel button. Unset, the island opens the popover, where the same action lives.
    var onAction: ((Banner.Action) -> Void)?
    private var collapseTask: Task<Void, Never>?
    private var monitors: [Any] = []
    private var localMonitor: Any?
    private var tick: Timer?
    private var resetTimer: Timer?

    init(store: UsageStore, monitor: LiveFeedMonitor, preferences: Preferences, now: @escaping @Sendable () -> Date,
         credits: CreditsModel? = nil, codex: CodexModel? = nil, openDetails: @escaping () -> Void) {
        self.credits = credits
        self.codex = codex
        self.store = store
        self.monitor = monitor
        self.preferences = preferences
        self.now = now
        self.openDetails = openDetails
    }

    func start() {
        let center = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        monitors.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        })
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            monitors.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            })
        }
        if let mouse = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown], handler: { [weak self] event in
            let click = event.type == .leftMouseDown
            MainActor.assumeIsolated { self?.pointerMoved(click: click) }
        }) { monitors.append(mouse) }
        // Our own panel's events never reach a global monitor: a local one sees hover and clicks
        // once the panel accepts mouse events (Round 4, B 3.3).
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] event in
            let click = event.type == .leftMouseDown
            MainActor.assumeIsolated { self?.pointerMoved(click: click) }
            return event
        }
        // Countdowns tick and "just reset" becomes notable without any store change (B 3.4).
        tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        model.onToggle = { [weak self] in guard let self else { return }; self.setExpanded(!self.expanded) }
        model.onAction = { [weak self] action in
            guard let self else { return }
            if let onAction = self.onAction { onAction(action) } else { self.openDetails() }
        }
        observe()
    }

    /// Re-run `update` whenever the store or the display preferences change.
    private func observe() {
        withObservationTracking {
            _ = (store.phase, store.snapshot, monitor.liveLimits, monitor.isEnabled, preferences.islandMode, preferences.pillWithoutNotch,
                 preferences.hideOverFullscreen, preferences.islandWindow, preferences.refresh.nearLimitThreshold,
                 preferences.hiddenWindows, preferences.showRemaining, store.notice, credits?.samples,
                 preferences.codexEnabled, codex?.reading)
        } onChange: { [weak self] in
            Task { @MainActor in self?.update(); self?.observe() }
        }
        update()
    }

    func forceDemo(variant: String) {
        forced = variant == "hidden" ? .hidden : variant == "pill" ? .pill : .notch
        expanded = variant == "expanded"
        model.expanded = expanded
        update()
    }

    func update() {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
        guard let screen else { return }
        scheduleResetCheck()
        let geometry = NotchMetrics.measure(
            screenFrame: screen.frame, safeAreaTop: screen.safeAreaInsets.top, auxLeft: screen.auxiliaryTopLeftArea,
            auxRight: screen.auxiliaryTopRightArea, menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY)
        self.geometry = geometry
        let threshold = preferences.refresh.nearLimitThreshold
        let placement = forced ?? NotchVisibility.placement(
            mode: preferences.islandMode, pillWithoutNotch: preferences.pillWithoutNotch, hasNotch: geometry.hasNotch,
            fullscreenActive: Self.frontmostIsFullscreen(on: screen),
            hideOverFullscreen: preferences.hideOverFullscreen,
            notable: NotchVisibility.isNotable(phase: store.phase, snapshot: monitor.shown(store.snapshot, now: now())?.snapshot, threshold: threshold, now: now()))
        guard placement != .hidden else { fadeOut(); return }
        if panel == nil { makePanel(frame: geometry.canvas) }
        if panel?.frame != geometry.canvas { panel?.setFrame(geometry.canvas, display: false) }
        model.canvasSize = geometry.canvas.size
        let shown = monitor.shown(store.snapshot, now: now())?.snapshot
        content = IslandContent.make(phase: store.phase, snapshot: shown, notice: store.notice, choice: preferences.islandWindow,
                                     hidden: preferences.hiddenWindows, showRemaining: preferences.showRemaining, threshold: threshold, now: now(),
                                     credits: credits?.status(for: shown, now: now()),
                                     codex: codex?.section(preferences: preferences, now: now()),
                                     liveDot: monitor.status(at: now()).isLive)
        model.content = content
        model.updatedText = shown.map { "Updated \(UsageFormat.duration(now().timeIntervalSince($0.fetchedAt))) ago" } ?? ""
        model.notchWidth = geometry.hasNotch ? geometry.notch.width : 0
        model.compactRect = hostRect(geometry.compact, geometry)
        model.compactHitRect = hostRect(compactHit(geometry), geometry)
        model.expandedRect = hostRect(NotchMetrics.expandedRect(geometry: geometry, height: content.expandedHeight), geometry)
        model.compactHeight = geometry.compact.height
        model.pill = placement == .pill
        model.now = now()
        host?.liveRect = expanded ? model.expandedRect : model.compactHitRect
        fadeIn()
    }

    /// Appear with a short fade instead of popping in.
    private func fadeIn() {
        guard let panel, !shown else { return }
        shown = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NotchIslandModel.reduceMotion ? 0.1 : 0.25
            panel.animator().alphaValue = 1
        }
    }

    private func fadeOut() {
        guard let panel, shown else { return }
        shown = false
        if expanded {       // hidden while open (full screen, nothing notable): it is closed, so the update gate hears it
            collapseTask?.cancel()
            expanded = false
            model.expanded = false
            host?.liveRect = model.compactHitRect
            onExpandedChange(false)
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if self?.shown == false { panel.orderOut(nil) } }
        })
    }

    /// Collapsed hit area: the notch plus the whole wing on each side that has content (D-26); content hugs the wing's outer edge.
    private func compactHit(_ geometry: NotchGeometry) -> CGRect {
        NotchMetrics.compactHitRect(geometry: geometry, leftContent: content.compact.leftWidth, rightContent: content.compact.rightWidth)
    }

    /// Hit area in screen coordinates.
    private func screenRect(_ geometry: NotchGeometry) -> CGRect {
        expanded ? NotchMetrics.expandedRect(geometry: geometry, height: content.expandedHeight) : compactHit(geometry)
    }

    /// A screen rect in the hosting view's (flipped, top-left) coordinates.
    private func hostRect(_ rect: CGRect, _ geometry: NotchGeometry) -> CGRect {
        CGRect(x: rect.minX - geometry.canvas.minX, y: geometry.canvas.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func pointerMoved(click: Bool) {
        guard let panel, let geometry, panel.isVisible else { return }
        let inside = screenRect(geometry).insetBy(dx: -2, dy: -6).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        if inside {
            collapseTask?.cancel()
            if !expanded, click || preferences.expandOnHover { setExpanded(true) }
        } else if expanded, forced == nil {
            collapseTask?.cancel()
            collapseTask = Task { [weak self] in
                // Roll up as soon as the pointer leaves; the short grace stops flicker when the
                // pointer only grazes the edge.
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.setExpanded(false)
            }
        }
    }

    /// Expand: grow the hit area first, then spring the shape open. Collapse: roll the shape up,
    /// and shrink the hit area only once the animation has finished.
    private func setExpanded(_ value: Bool) {
        collapseTask?.cancel()
        guard value != expanded else { return }
        if value, !shown { return }     // fading out: never open a hidden island (the update gate would wait on it)
        expanded = value
        onExpandedChange(value)
        update()
        guard expanded == value else { return }     // update() hid the island and closed it meanwhile
        if value {
            host?.liveRect = model.expandedRect
            withAnimation(NotchIslandModel.openAnimation) { model.expanded = true }
        } else {
            host?.liveRect = model.expandedRect          // keep hover working while it rolls up
            withAnimation(NotchIslandModel.closeAnimation) { model.expanded = false }
            collapseTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self, !self.expanded else { return }
                self.host?.liveRect = self.model.compactHitRect
            }
        }
    }

    /// One-shot re-evaluation at the earliest `resetsAt + 1 s`, so the island reacts to a reset at once.
    private func scheduleResetCheck() {
        resetTimer?.invalidate()
        let date = now()
        let codexResets = codex?.reading?.windows.compactMap(\.resetsAt) ?? []
        guard let next = ((store.snapshot?.windows.compactMap(\.resetsAt) ?? []) + codexResets).filter({ $0 > date }).min() else { return }
        resetTimer = Timer.scheduledTimer(withTimeInterval: next.timeIntervalSince(date) + 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    /// Fullscreen = the frontmost app owns a normal-layer window exactly covering this screen.
    /// (`NSMenu.menuBarVisible()` describes our own agent app, not the frontmost one.) Window bounds
    /// need no Screen Recording permission; titles are never read.
    static func frontmostIsFullscreen(on screen: NSScreen) -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let target = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY,
                            width: screen.frame.width, height: screen.frame.height)   // CG: top-left origin
        return windows.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid, (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return rect == target
        }
    }

    private func makePanel(frame: CGRect) {
        let panel = NotchPanel(frame: frame)
        panel.acceptsMouseMovedEvents = true
        let host = NotchHostingView(rootView: NotchIslandView(model: model, monitor: monitor, preferences: preferences,
                                                              openDetails: openDetails))
        host.frame = CGRect(origin: .zero, size: frame.size)
        panel.contentView = host
        self.panel = panel
        self.host = host
    }
}
