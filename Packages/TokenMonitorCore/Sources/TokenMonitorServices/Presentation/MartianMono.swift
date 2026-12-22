import CoreText
import Foundation

/// Martian Mono (SIL OFL 1.1, © The Martian Mono Project Authors), bundled as the Google Fonts
/// variable TTF (`App/Resources/Fonts/MartianMono-Variable.ttf`, google/fonts@c8bba5c4). Its default
/// width is 112.5 ("SemiExpanded"); the mockup uses the CSS default width 100, so every font is
/// built with explicit `wdth`/`wght` variations. Registration is process-local (no install).
public enum MartianMono {
    static let widthAxis = 0x7764_7468   // 'wdth'
    static let weightAxis = 0x7767_6874  // 'wght'
    public static let family = "Martian Mono"

    /// Registers the font file for this process. True when it is usable afterwards.
    @discardableResult
    public static func register(fileURL: URL?) -> Bool {
        guard let fileURL else { return false }
        CTFontManagerRegisterFontsForURL(fileURL as CFURL, .process, nil)   // false if already registered
        return isAvailable
    }

    public static var isAvailable: Bool {
        CTFontCopyFamilyName(CTFontCreateWithName("MartianMono-Regular" as CFString, 12, nil)) as String == family
    }

    /// Width 100, the given CSS weight (400 regular, 500 medium, …). nil when not registered.
    public static func font(size: CGFloat, weight: Int = 400) -> CTFont? {
        guard isAvailable else { return nil }
        let attributes: [CFString: Any] = [
            kCTFontNameAttribute: "MartianMono-Regular",
            kCTFontVariationAttribute: [widthAxis: 100, weightAxis: weight],
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }
}
