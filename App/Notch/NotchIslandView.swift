import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// State the island view reads. The controller mutates it (inside `withAnimation` for expand and
/// collapse); the view is created once, so SwiftUI animates between states instead of replacing
/// the whole tree on every update.
@MainActor
@Observable
final class NotchIslandModel {
    var canvasSize: CGSize = .zero
    var compactRect: CGRect = .zero      // host coordinates (top-left origin)
    var expandedRect: CGRect = .zero
    var compactHitRect: CGRect = .zero   // notch plus drawn wing content (D-26)
    var compactHeight: CGFloat = 32
    var expanded = false
    var pill = false
    var now = Date()
    /// What the island shows, recomputed by the controller on every store or preference change.
    var content = IslandContent.make(phase: .loading, snapshot: nil, choice: nil, threshold: 80, now: Date())
    var updatedText = ""
    var notchWidth: CGFloat = 0           // 0 on a pill: no physical notch to keep clear
    var onAction: (Banner.Action) -> Void = { _ in }
    var onToggle: () -> Void = {}

    var islandRect: CGRect { expanded ? expandedRect : compactRect }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Open: a soft spring with a little overshoot. Close: a quicker, critically damped roll-up.
    static var openAnimation: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.74) }
    static var closeAnimation: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.92) }
}

struct NotchIslandView: View {
    let model: NotchIslandModel
    let monitor: LiveFeedMonitor
    let preferences: Preferences
    let openDetails: () -> Void
    /// The environment value, not a one-off read: flipping Reduce Motion stops the halo at once.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False from the moment the island starts opening until its roll-up has finished, so no halo wraps the shrinking shape.
    @State private var haloVisible = true
    @State private var haloTask: Task<Void, Never>?

    var body: some View {
        let rect = model.islandRect
        let pulse = preferences.pulse && !reduceMotion
        ZStack(alignment: .top) {
            background
            VStack(spacing: 0) {
                NotchCompactView(content: model.content, notchWidth: model.notchWidth, live: monitor.status(at: model.now), expanded: model.expanded)
                    .frame(height: model.compactHeight)
                if model.expanded {
                    NotchExpandedView(content: model.content, updated: model.updatedText,
                                      seriesColour: { Theme.series(for: $0) }, action: model.onAction, openDetails: openDetails)
                        .transition(detailsTransition)
                }
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .top)
        .clipShape(Rectangle())
        // After the clip, so the light can leave the island's box. Collapsed only: expanded has its own drop shadow.
        .background {
            if pulse, haloVisible, !model.expanded, let glow = model.content.compact.glow {
                Breathing(period: glow.period) { level in IslandHalo(shape: haloShape, glow: glow, level: level) }
                    .transition(.opacity)
            }
        }
        .onChange(of: model.expanded) { _, expanded in
            haloTask?.cancel()
            haloVisible = false
            guard !expanded else { return }
            // Collapsing: wait out the roll-up (a 0.34 s spring), then fade the halo back in.
            haloTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { haloVisible = true }
            }
        }
        // One element while collapsed (D-48); expanded, the buttons inside stay reachable.
        .accessibilityElement(children: model.expanded ? .contain : .ignore)
        .accessibilityLabel("\(AppIdentity.name) usage")
        .accessibilityValue(model.content.accessibilityValue)
        .accessibilityAddTraits(model.expanded ? [] : .isButton)
        .accessibilityAction(named: model.expanded ? "Collapse" : "Expand") { model.onToggle() }
        .shadow(color: .black.opacity(model.expanded ? 0.35 : 0), radius: 18, y: 8)
        .offset(x: rect.minX, y: rect.minY)
        .frame(width: model.canvasSize.width, height: model.canvasSize.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
    }

    private var haloShape: AnyShape {
        model.pill ? AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) : AnyShape(NotchShape(bottomRadius: 18))
    }

    @ViewBuilder private var background: some View {
        if model.pill {
            RoundedRectangle(cornerRadius: model.expanded ? 24 : 14, style: .continuous).fill(Theme.islandBackground)
        } else {
            NotchShape(bottomRadius: model.expanded ? 30 : 18).fill(Theme.islandBackground)
        }
    }

    /// Details arrive just after the shape has started opening, and leave before it rolls up.
    private var detailsTransition: AnyTransition {
        guard !NotchIslandModel.reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: -10)).animation(.easeOut(duration: 0.22).delay(0.1)),
            removal: .opacity.animation(.easeIn(duration: 0.1)))
    }
}
