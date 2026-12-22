import CoreGraphics
import Foundation

/// Pure notch geometry, in AppKit screen coordinates (origin bottom-left, `maxY` is the top edge).
/// Inputs mirror `NSScreen.frame`, `safeAreaInsets.top`, `auxiliaryTopLeftArea/RightArea`.
public struct NotchGeometry: Equatable, Sendable {
    public let hasNotch: Bool
    public let notch: CGRect        // the physical notch (zero-size when absent)
    public let compact: CGRect      // island collapsed: notch plus two wings
    public let canvas: CGRect       // fixed transparent panel frame, big enough for expanded
}

public enum NotchMetrics {
    public static let wing: CGFloat = 84            // glance-data.html A: 200 pt notch -> 368 pt island
    public static let expandedWidth: CGFloat = 560
    public static let pillSize = CGSize(width: 240, height: 28)
    public static let rowHeight: CGFloat = 26
    public static let expandedChrome: CGFloat = 32 + 6 + 18

    public static func measure(
        screenFrame: CGRect, safeAreaTop: CGFloat, auxLeft: CGRect?, auxRight: CGRect?, menuBarHeight: CGFloat
    ) -> NotchGeometry {
        let top = screenFrame.maxY
        guard safeAreaTop > 0, let left = auxLeft, let right = auxRight, right.minX > left.maxX else {
            return pill(screenFrame: screenFrame, menuBarHeight: menuBarHeight)
        }
        let notch = CGRect(x: left.maxX, y: top - safeAreaTop, width: right.minX - left.maxX, height: safeAreaTop)
        let compact = CGRect(
            x: notch.minX - wing, y: notch.minY, width: notch.width + 2 * wing, height: notch.height
        )
        return NotchGeometry(hasNotch: true, notch: notch, compact: compact, canvas: canvas(around: notch.midX, top: top))
    }

    /// Used when the menu bar auto-hides and `visibleFrame` reports no bar at all (D-64).
    public static let fallbackMenuBarHeight: CGFloat = 24

    /// No notch: a floating pill centred under the menu bar (shown only if the user opts in).
    static func pill(screenFrame: CGRect, menuBarHeight reported: CGFloat) -> NotchGeometry {
        let menuBarHeight = reported > 0 ? reported : fallbackMenuBarHeight
        let top = screenFrame.maxY
        let compact = CGRect(
            x: screenFrame.midX - pillSize.width / 2, y: top - menuBarHeight - 6 - pillSize.height,
            width: pillSize.width, height: pillSize.height
        )
        return NotchGeometry(
            hasNotch: false, notch: .zero, compact: compact,
            canvas: canvas(around: screenFrame.midX, top: top)
        )
    }

    /// Oversized fixed canvas; hit-testing passes clicks through outside the live shape.
    static func canvas(around midX: CGFloat, top: CGFloat) -> CGRect {
        let height = expandedHeight(rows: 8) + 40 + 48   // 48: the two service headers of the Claude and Codex form
        return CGRect(x: midX - (expandedWidth + 80) / 2, y: top - height, width: expandedWidth + 80, height: height)
    }

    public static func expandedHeight(rows: Int) -> CGFloat {
        expandedChrome + CGFloat(max(rows, 1)) * rowHeight
    }

    public static func expandedRect(geometry: NotchGeometry, rows: Int) -> CGRect {
        let height = expandedHeight(rows: rows)
        let top = geometry.hasNotch ? geometry.notch.maxY : geometry.compact.maxY
        return CGRect(x: geometry.compact.midX - expandedWidth / 2, y: top - height, width: expandedWidth, height: height)
    }
}
