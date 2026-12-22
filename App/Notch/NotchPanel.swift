import AppKit
import SwiftUI

/// Non-activating, borderless panel on the fixed canvas from `NotchMetrics` (ClaudeBar technique,
/// Apache-2.0, credited in About). Never key, never main; joins every Space; sits above the menu bar.
final class NotchPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true   // NotchController flips this when the pointer enters the live shape
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Hosting view whose hit-testing passes clicks through everywhere outside the live island
/// shape, so menu-bar items beside the notch stay clickable.
final class NotchHostingView<Content: SwiftUI.View>: NSHostingView<Content> {
    /// The live island rect in this view's coordinates, updated by NotchController on every state change.
    var liveRect: CGRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        liveRect.contains(convert(point, from: superview)) ? super.hitTest(point) : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

