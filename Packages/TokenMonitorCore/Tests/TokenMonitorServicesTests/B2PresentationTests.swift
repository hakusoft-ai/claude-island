import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

/// CP7 batch B2: clock cycle (D-63), hidden windows (D-41), tint gate (D-21), status-item
/// VoiceOver value (D-48) and the first-load hold (D-28).
@Suite("B2 presentation")
struct B2PresentationTests {
    static let zone = TimeZone(identifier: "America/Los_Angeles")!
    static let h12 = UsageFormat(timeZone: zone, hourCycle: .h12)
    static let h24 = UsageFormat(timeZone: zone, hourCycle: .h24)

    // D-63
    @Test func clockFollowsTheHourCycleInBothDirections() {
        #expect(Self.h12.clock(t0.addingTimeInterval(6900)) == "3:41 pm")
        #expect(Self.h24.clock(t0.addingTimeInterval(6900)) == "15:41")
        #expect(Self.h12.clock(t0.addingTimeInterval(14 * 60)) == "2 pm")
        #expect(Self.h24.clock(t0.addingTimeInterval(14 * 60)) == "14:00")
        #expect(Self.h24.clock(t0.addingTimeInterval(-13 * 3600 - 60 * 6)) == "00:40")      // 12:40 am
    }

    @Test func resetTextAndWhenKeepEnglishWordsWith24HourClock() throws {
        let windows = try PresentationTests.snap("unknown_kind").windows
        #expect(Self.h24.resetText(windows[1], now: t0) == "resets Mon 09:00")
        #expect(Self.h24.when(t0.addingTimeInterval(6900), now: t0) == "today 15:41")
    }

    @Test func systemHourCycleReadsTheLocale() {
        #expect(HourCycle.system(locale: Locale(identifier: "de_DE")) == .h24)
        #expect(HourCycle.system(locale: Locale(identifier: "en_US")) == .h12)
    }

    @Test func throttledBannerUsesTheClockCycle() {
        let until = t0.addingTimeInterval(6900)
        let banner = Banner.make(phase: .throttled(until: until), snapshot: nil, notice: nil, penaltyBox: false, now: t0, format: Self.h24)
        #expect(banner?.message == "Next update 15:41. Manual refresh is off until then.")
    }

    // D-41
    @Test func visibleWindowsDropHiddenIds() throws {
        let windows = try PresentationTests.snap("max_with_fable").windows
        #expect(WindowVisibility.visible(windows, hidden: []).count == windows.count)
        let shown = WindowVisibility.visible(windows, hidden: ["model.fable"])
        #expect(shown.count == windows.count - 1 && !shown.contains { $0.id == "model.fable" })
    }

    @Test func headlineSkipsHiddenWindows() throws {
        let windows = try PresentationTests.snap("max_with_fable").windows
        let all = Headline.make(windows, threshold: 80, now: t0, format: Self.h12)
        #expect(all.title.contains("Fable"))
        let rest = Headline.make(WindowVisibility.visible(windows, hidden: ["model.fable"]), threshold: 80, now: t0, format: Self.h12)
        #expect(!rest.title.contains("Fable") && !rest.detail.contains("Fable"))
    }

    @Test func menuBarAutoIgnoresHiddenWindowAndShowRemainingApplies() throws {
        let snap = try PresentationTests.snap("max_with_fable")
        func model(hidden: Set<String> = [], remaining: Bool = false) -> StatusItemModel {
            StatusItemModel.make(phase: .ok, snapshot: snap, style: .percent, choice: nil, threshold: 80, now: t0,
                                 format: Self.h12, hidden: hidden, showRemaining: remaining)
        }
        #expect(model().text == "52%")
        #expect(model(remaining: true).text == "48%")
        #expect(model(hidden: ["model.fable"]).text == "41%")
        #expect(model(hidden: ["model.fable"], remaining: true).text == "59%")
        // A hidden explicit choice falls back to Auto among the shown windows.
        let chosen = StatusItemModel.make(phase: .ok, snapshot: snap, style: .percent, choice: "model.fable", threshold: 80, now: t0,
                                          format: Self.h12, hidden: ["model.fable"])
        #expect(chosen.text == "41%")
    }

    @Test func headlineDetailFollowsShowRemaining() throws {
        let windows = try PresentationTests.snap("spend_enabled").windows
        let used = Headline.make(windows, threshold: 80, now: t0, format: Self.h12)
        let left = Headline.make(windows, threshold: 80, now: t0, format: Self.h12, showRemaining: true)
        #expect(used.detail.hasSuffix("%.") && used.detail != left.detail)
        #expect(left.detail.contains("left"))
    }

    // D-21
    @Test func toneIsNeutralWhenTintingIsOff() {
        let warn = StatusItemModel(text: "85%", tone: .warn)
        #expect(warn.tone(tinting: false) == .normal)
        #expect(warn.tone(tinting: true) == .warn)
        #expect(StatusItemModel(text: "100%", tone: .crit).tone(tinting: false) == .normal)
    }

    // D-48
    @Test func accessibilityValueNamesTheWindowAndState() throws {
        func value(_ phase: UsagePhase, _ fixture: String?, remaining: Bool = false) throws -> String {
            StatusItemModel.accessibilityValue(phase: phase, snapshot: try fixture.map(PresentationTests.snap), choice: nil,
                                               threshold: 80, now: t0, hidden: [], showRemaining: remaining)
        }
        #expect(try value(.signedOut, nil) == "Sign-in needed")
        #expect(try value(.needsSignIn, "max_with_fable") == "Sign-in needed")
        #expect(try value(.claudeCodeMissing, nil) == "Claude Code isn't installed")
        #expect(try value(.disconnected, nil) == "Disconnected")
        #expect(try value(.loading, nil) == "Loading")
        #expect(try value(.ok, "max_with_fable") == "Fable 5.2 52 %")
        #expect(try value(.ok, "max_with_fable", remaining: true) == "Fable 5.2 48 % left")
        #expect(try value(.ok, "max_near_limit").hasSuffix(", near limit"))
        #expect(try value(.ok, "over_limit_105").hasSuffix(", limit reached"))
        #expect(try value(.stale(.offline), "max_with_fable") == "Fable 5.2 52 %, out of date")
        #expect(try value(.ok, "empty_account") == "No usage limits reported")
    }

    // D-28
    @Test func firstLoadHoldNeedsAFloorSkipAndNoSnapshot() {
        let until = t0.addingTimeInterval(900)
        let skip = CycleOutcome.skipped(.floor, until: until)
        #expect(FirstLoadHold.nextCheck(phase: .throttled(until: until), hasSnapshot: false, lastSkip: skip, retryAt: nil, now: t0) == until)
        #expect(FirstLoadHold.nextCheck(phase: .throttled(until: until), hasSnapshot: true, lastSkip: skip, retryAt: nil, now: t0) == nil)
        #expect(FirstLoadHold.nextCheck(phase: .throttled(until: until), hasSnapshot: false, lastSkip: .skipped(.retryAt, until: until), retryAt: until, now: t0) == nil)
        #expect(FirstLoadHold.nextCheck(phase: .throttled(until: until), hasSnapshot: false, lastSkip: skip, retryAt: until, now: t0) == nil)   // a real 429 since
        #expect(FirstLoadHold.nextCheck(phase: .loading, hasSnapshot: false, lastSkip: skip, retryAt: nil, now: t0) == nil)
    }

    @Test func firstLoadHoldBannerCopy() {
        let banner = Banner.firstLoadHold(until: t0.addingTimeInterval(6900), format: Self.h12)
        #expect(banner.title == "Waiting to check usage")
        #expect(banner.message == "Anthropic was asked less than 15 minutes ago. Next check 3:41 pm.")
    }

    @MainActor @Test func storeTellsAFloorSkipFromARealTooManyRequests() async {
        let rig = Rig(script: [.failure(.timeout)])
        let state = InMemoryStateStore()
        await rig.store(state: state).refresh(.scheduled)
        rig.clock.advance(minutes: 2)
        let relaunched = rig.store(state: state)
        _ = await relaunched.refresh(.scheduled)
        #expect(relaunched.firstLoadHoldUntil == t0.addingTimeInterval(15 * 60))

        let limited = Rig(script: [ScriptedSource.body("throttled_429_retry0", status: 429, retryAfter: "1800")])
        let store = limited.store()
        await store.refresh(.scheduled)
        #expect(store.phase == .throttled(until: t0.addingTimeInterval(1800)))
        #expect(store.firstLoadHoldUntil == nil)

        let persisted = InMemoryStateStore(device: DeviceState(budget: RequestBudget(
            log: [RequestRecord(at: t0.addingTimeInterval(-60), trigger: .scheduled, status: 429)], retryAt: t0.addingTimeInterval(3600))))
        let again = Rig(script: [ScriptedSource.body("max_with_fable")]).store(state: persisted)
        await again.refresh(.scheduled)
        #expect(again.firstLoadHoldUntil == nil)
    }

    // D-40
    @MainActor @Test func isRefreshingIsTrueOnlyWhileAFetchIsInFlight() async {
        let rig = Rig(script: [ScriptedSource.body("max_with_fable")], delay: .milliseconds(150))
        let store = rig.store()
        #expect(!store.isRefreshing)
        let running = Task { await store.refresh(.manual) }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(store.isRefreshing)
        await running.value
        #expect(!store.isRefreshing)
    }
}

@Suite("Settings placement")
struct SettingsPlacementTests {
    let screen = CGRect(x: 0, y: 25, width: 1710, height: 1050)
    let window = CGSize(width: 820, height: 600)

    // D-32
    @Test func sitsLeftOfThePopoverWithTopsAligned() {
        let popover = CGRect(x: 1300, y: 600, width: 392, height: 450)
        let origin = SettingsPlacement.origin(window: window, popover: popover, visible: screen)
        #expect(origin == CGPoint(x: 1300 - 820 - 12, y: 1050 - 600))
    }

    @Test func clampsIntoTheVisibleFrameOfThePopoversScreen() {
        // A second display to the left: popover near its left edge leaves no room, so the window stays on screen.
        let second = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let popover = CGRect(x: -1400, y: 450, width: 392, height: 450)
        let origin = SettingsPlacement.origin(window: window, popover: popover, visible: second)
        #expect(origin.x == second.minX && origin.y >= second.minY && origin.y + 600 <= second.maxY)
        // A popover far right never pushes the window past the right edge.
        let right = SettingsPlacement.origin(window: window, popover: CGRect(x: 2500, y: 600, width: 392, height: 450), visible: screen)
        #expect(right.x + 820 <= screen.maxX)
    }

    @Test func centresWithoutAPopover() {
        let origin = SettingsPlacement.origin(window: window, popover: nil, visible: screen)
        #expect(origin == CGPoint(x: (1710 - 820) / 2, y: 25 + (1050 - 600) / 2))
    }
}
