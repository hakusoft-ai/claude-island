import CoreGraphics
import Foundation

/// D-32: where the Settings window opens. Left of the popover with the top edges aligned, then
/// clamped into the visible frame of the screen the popover is on (AppKit coordinates, y up).
public enum SettingsPlacement {
    public static func origin(window: CGSize, popover: CGRect?, visible: CGRect, gap: CGFloat = 12) -> CGPoint {
        var x: CGFloat, y: CGFloat
        if let popover {
            x = popover.minX - window.width - gap
            y = popover.maxY - window.height
        } else {
            x = visible.midX - window.width / 2
            y = visible.midY - window.height / 2
        }
        x = min(x, visible.maxX - window.width)
        y = min(y, visible.maxY - window.height)
        return CGPoint(x: max(x, visible.minX), y: max(y, visible.minY))
    }
}
