import AppKit
import SwiftUI
import TokenMonitorServices

/// Shared native colours for the lake desktop design.
/// Numerals use the bundled Martian Mono (SIL OFL 1.1); see `mono(_:)`.
enum Theme {
    static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: (CGFloat, CGFloat) = (1, 1)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? alpha.1 : alpha.0)
        })
    }

    static let surface = dynamic(0xFCFCFB, 0x171F2B)
    static let surface2 = dynamic(0xEFF3F2, 0x1E2936)
    static let surface3 = dynamic(0xD4DEDC, 0x384755)
    static let raised = dynamic(0xFFFFFF, 0x364252)
    static let track = dynamic(0xE5EBE9, 0x101721)
    static let line = dynamic(0xD8E1DF, 0x303D4B)
    static let lineStrong = dynamic(0xBAC9C6, 0x465567)
    static let ink = dynamic(0x182627, 0xF0F4F6)
    static let ink2 = dynamic(0x445354, 0xCDD4DA)
    static let ink3 = dynamic(0x576568, 0xA8B4C0)
    static let ink4 = dynamic(0x95A7A6, 0x758698)
    static let signal = dynamic(0x08766B, 0x67DCC4)
    static let signalWash = dynamic(0x008672, 0x67DCC4, alpha: (0.10, 0.12))
    static let plot = dynamic(0x078D7E, 0x57DBC3)
    static let fable = dynamic(0x8863C8, 0xB29AF5)
    static let opus = dynamic(0x4080C2, 0x74B8FA)
    static let warn = dynamic(0xC77700, 0xF0A830)
    /// D-52: amber for TEXT. Light mode needs the darker amber for AA; fills and glyphs keep `warn`.
    static let warnText = dynamic(0x9E5E00, 0xF0A830)
    static let warnWash = dynamic(0xC77700, 0xF0A830, alpha: (0.12, 0.13))
    static let crit = dynamic(0xD7263D, 0xFF5A67)
    static let critWash = dynamic(0xD7263D, 0xFF5A67, alpha: (0.11, 0.13))
    static let live = dynamic(0x1F9D55, 0x3FCF7E)
    static let liveWash = dynamic(0x1F9D55, 0x3FCF7E, alpha: (0.12, 0.14))
    static let ok = dynamic(0x2C8A4B, 0x4CC27A)

    /// Service colours (mockups/claude-and-codex.html): names and small coloured dots only, never logos.
    static let claudeService = Color(nsColor: NSColor(hex: 0xD97757))
    static let codexService = Color(nsColor: NSColor(hex: 0x3FA37A))
    static func service(_ kind: ServiceKind) -> Color { kind == .claude ? claudeService : codexService }

    // Island is always dark (mockup .island / .irow)
    static let islandBackground = Color.black
    static let islandText = Color(nsColor: NSColor(hex: 0xEEF1F6))
    static let islandMuted = Color(nsColor: NSColor(hex: 0x8F99A8))
    /// Extra-usage credit (extra-credits.html): its own hue, so it never reads as a limit.
    static let credit = dynamic(0x7A4FD6, 0xB48CFF)
    static let islandCredit = Color(nsColor: NSColor(hex: 0xB48CFF))
    static let islandTrack = Color(nsColor: NSColor(hex: 0x242B37))

    // Geometry and type (px in the mockup = pt here)
    static let popoverWidth: CGFloat = 432
    static let cardRadius: CGFloat = 13
    static let popoverRadius: CGFloat = 16
    static let trackHeight: CGFloat = 8
    static let islandCompact = CGSize(width: 368, height: 32)
    static let islandExpandedWidth: CGFloat = 560

    /// Martian Mono (bundled, registered at launch; width 100 as in the mockup). Falls back to the
    /// mockup's own `ui-monospace` stand-in, the system monospaced face, if registration failed.
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        if let font = MartianMono.font(size: size, weight: cssWeight(weight)) { return Font(font) }
        return .system(size: size, weight: weight, design: .monospaced).monospacedDigit()
    }

    static func cssWeight(_ weight: Font.Weight) -> Int {
        switch weight {
        case .light: return 300
        case .medium: return 500
        case .semibold: return 600
        case .bold: return 700
        default: return 400
        }
    }

    static func text(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static let label = text(12.5, weight: .semibold)
    static let caption = text(11)

    static func series(for windowId: String) -> Color {
        switch windowId {
        case IslandContent.creditsRowId: credit
        case "model.fable": fable
        case "model.opus": opus
        default: plot
        }
    }

    /// Same decision as `status`, for text: near-limit uses the AA amber (D-52).
    static func statusText(percent: Double, threshold: Double, windowId: String) -> Color {
        if percent >= 100 { return crit }
        if percent >= threshold { return warnText }
        return series(for: windowId)
    }

    /// Status colour: crit at/over 100, warn at/over the near-limit threshold, else the series.
    static func status(percent: Double, threshold: Double, windowId: String) -> Color {
        if percent >= 100 { return crit }
        if percent >= threshold { return warn }
        return series(for: windowId)
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
        )
    }
}
