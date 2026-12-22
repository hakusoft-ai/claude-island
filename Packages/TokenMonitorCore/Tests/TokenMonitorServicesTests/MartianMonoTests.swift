import CoreText
import Foundation
import Testing
@testable import TokenMonitorServices

/// The bundled font file (repo `App/Resources/Fonts`) registers, resolves by name, and honours
/// width 100 and the requested weight; the OFL licence ships beside it.
@Suite("Martian Mono resource")
struct MartianMonoTests {
    static let fonts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/Resources/Fonts")

    @Test func registersWithWidth100AndWeights() throws {
        #expect(MartianMono.register(fileURL: Self.fonts.appendingPathComponent("MartianMono-Variable.ttf")))
        for weight in [400, 500] {
            let font = try #require(MartianMono.font(size: 12, weight: weight))
            #expect(CTFontCopyFamilyName(font) as String == "Martian Mono")
            let variation = try #require(CTFontCopyVariation(font) as? [Int: Double])
            #expect(variation[MartianMono.widthAxis] == 100)
            #expect((variation[MartianMono.weightAxis] ?? 400) == Double(weight))   // the default axis value is omitted
        }
        #expect(!MartianMono.register(fileURL: nil))   // nothing to register
    }

    @Test func licenceShipsWithTheFont() throws {
        let text = try String(contentsOf: Self.fonts.appendingPathComponent("OFL.txt"), encoding: .utf8)
        #expect(text.contains("SIL Open Font License, Version 1.1"))
        #expect(text.contains("Martian Mono Project Authors"))
    }
}
