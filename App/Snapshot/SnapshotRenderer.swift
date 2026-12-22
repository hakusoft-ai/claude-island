import AppKit
import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// `--snapshot <outDir> [--fixture <id>]`: renders each scenario's surfaces to PNG offscreen,
/// in light and dark. Offscreen only: no NSStatusItem, NSPanel or window is created, the Keychain is
/// never read and nothing touches the network (the demo environment runs on fakes with a pinned clock).
@MainActor
enum SnapshotRenderer {
    static let scale: CGFloat = 2

    static func run(outDir: String, fixture: String?) async {
        let scenarios: [DemoScenario]
        if let fixture {
            guard let scenario = DemoScenario.named(fixture) else {
                FileHandle.standardError.write(Data("unknown fixture: \(fixture)\n".utf8))
                exit(2)
            }
            scenarios = [scenario]
        } else {
            scenarios = DemoScenario.all
        }
        let dir = URL(fileURLWithPath: outDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var written = 0
        for scenario in scenarios { written += await render(scenario, into: dir) }
        print("snapshot: wrote \(written) PNG files to \(outDir)")
        NSApp.terminate(nil)
    }

    private static func render(_ scenario: DemoScenario, into dir: URL) async -> Int {
        // Throwaway defaults so rendering never reads or writes the user's real preferences.
        // One fixed throwaway suite: cfprefsd can write an emptied domain back after exit, so a per-render
        // name would leave a new plist each time (D-37). Reset it before use so renders never share state.
        let suite = AppDelegate.demoSuite
        Preferences.discardSuite(suite)
        guard let defaults = UserDefaults(suiteName: suite) else { return 0 }
        defer {
            Preferences.discardSuite(suite)                 // D-37: no plist left in ~/Library/Preferences
            AppEnvironment.removeDemoScratch(scenario.id)   // nor a scratch dir in $TMPDIR
        }
        let preferences = Preferences(defaults: defaults)
        if case .popover(let style) = scenario.surface {
            preferences.popoverStyle = Preferences.PopoverStyle(rawValue: style) ?? .pace
        }
        if let live = scenario.liveFeed { preferences.liveFeed = live != .off }
        let env = await AppEnvironment.demo(scenario, preferences: preferences)
        var count = 0
        for surface in scenario.snapshotSurfaces {
            for scheme in [ColorScheme.light, .dark] {
                let name = "\(scenario.id)-\(surface.rawValue)-\(scheme == .dark ? "dark" : "light").png"
                let view = SnapshotSurfaces.view(for: surface, scenario: scenario, env: env, preferences: preferences)
                if write(view, scheme: scheme, to: dir.appendingPathComponent(name)) { count += 1 }
            }
        }
        return count
    }

    /// Rasterises an unattached `NSHostingView` (never put in a window). `ImageRenderer` cannot draw
    /// AppKit-backed controls (text fields, pickers, toggles show a yellow placeholder) or `ScrollView`
    /// content, and the settings window and popover footer use both. The appearance is set on the view
    /// so the dynamic `NSColor` theme tokens resolve for light and dark.
    private static func write(_ view: some View, scheme: ColorScheme, to url: URL) -> Bool {
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        host.appearance = appearance
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return false }
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do { try data.write(to: url); return true } catch { return false }
    }
}
