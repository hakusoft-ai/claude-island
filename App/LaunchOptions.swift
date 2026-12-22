import Foundation
import TokenMonitorServices

/// `--fixture <scenario-id>` (DEBUG builds only; Release ignores both flags): runs the app on fakes with a pinned clock so
/// every final-plan §7.2 state can be screenshotted beside the mockup. `--fixture list` prints ids.
struct LaunchOptions {
    let fixture: String?
    /// `--snapshot <outDir>`: render surfaces offscreen to PNG (no windows, status item, Keychain or network).
    let snapshotDir: String?
    /// `--data-root <dir>` (DEBUG only): the live app on a scratch App Support folder and a scratch
    /// preferences suite, so QA can press Reset or load crafted state without touching the real data.
    let dataRoot: String?

    init(arguments: [String] = CommandLine.arguments) {
        #if DEBUG
        fixture = Self.value(after: "--fixture", in: arguments)
        snapshotDir = Self.value(after: "--snapshot", in: arguments)
        dataRoot = Self.value(after: "--data-root", in: arguments)
        #else
        fixture = nil
        snapshotDir = nil
        dataRoot = nil
        #endif
    }

    var isIsolated: Bool { dataRoot != nil }

    /// Demo and snapshot launches never touch the real preferences or the real instance.
    var isDemoLaunch: Bool { fixture != nil || snapshotDir != nil }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    var scenario: DemoScenario? {
        fixture.flatMap(DemoScenario.named)
    }

    static func printScenarioList() {
        for scenario in DemoScenario.all {
            print("\(scenario.id)\trows \(scenario.rows.map(String.init).joined(separator: ","))")
        }
    }
}
