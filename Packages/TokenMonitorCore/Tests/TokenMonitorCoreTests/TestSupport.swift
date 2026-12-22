import Foundation
import TokenMonitorFixtures
@testable import TokenMonitorCore

/// 2026-11-19T21:46:00Z, the instant every fixture is written against.
let refNow = Fixtures.referenceNow

func iso(_ text: String) -> Date {
    guard let date = try? Date.ISO8601FormatStyle().parse(text) else { fatalError("bad date \(text)") }
    return date
}

func fixture(_ name: String) -> Data {
    guard let data = Fixtures.data(name) else { fatalError("missing fixture \(name)") }
    return data
}

func normalized(_ name: String) throws -> NormalizedUsage {
    try UsageNormalizer.normalize(fixture(name)).get()
}

func window(
    _ kind: WindowKind, _ percent: Double, resets: Date? = nil, group: String? = nil, label: String? = nil
) -> UsageWindow {
    let duration: TimeInterval? = {
        switch kind {
        case .session: return UsageWindow.sessionDuration
        case .weeklyAll, .weeklyScoped: return UsageWindow.weekDuration
        case .unknown: return nil
        }
    }()
    return UsageWindow(
        kind: kind, group: group, label: label ?? kind.windowId, usedPercent: percent,
        resetsAt: resets, nominalDuration: duration
    )
}

func snapshot(_ windows: [UsageWindow], account: String? = "acct-1", at: Date = refNow) -> UsageSnapshot {
    UsageSnapshot(
        accountId: account, accountEmail: "a@example.com", windows: windows, spend: nil, plan: nil,
        source: .fixture, fetchedAt: at, schemaWarnings: []
    )
}

extension Date {
    func plus(minutes: Double) -> Date { addingTimeInterval(minutes * 60) }
}
