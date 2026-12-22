import Foundation
import Testing
@testable import TokenMonitorCore

@Suite("LiveMerge: one merge for popover, status item and island")
struct LiveMergeTests {
    static let payload = #"{"rate_limits":{"five_hour":{"used_percentage":12.5,"resets_at":1795128360},"seven_day":{"used_percentage":40}}}"#

    func feed(receivedAt: Date) throws -> LiveLimits {
        try #require(LiveLimits.parse(Data(Self.payload.utf8), receivedAt: receivedAt))
    }

    func threeWindows(fetchedAt: Date) -> UsageSnapshot {
        snapshot([window(.session, 30), window(.weeklyAll, 30), window(.weeklyScoped(model: "fable"), 30)], at: fetchedAt)
    }

    @Test func liveNewerOverridesSessionAndWeeklyAll() throws {
        let snap = threeWindows(fetchedAt: refNow.plus(minutes: -5))
        let result = LiveMerge.merge(snap, live: try feed(receivedAt: refNow.plus(minutes: -0.1)), now: refNow)
        #expect(result.snapshot.windows.map(\.usedPercent) == [12.5, 40, 30])
        #expect(result.snapshot.windows[0].resetsAt == Date(timeIntervalSince1970: 1_795_128_360))
        #expect(result.sources["session"] == .liveFeed)
        #expect(result.sources["weekly"] == .liveFeed)
        #expect(result.snapshot.fetchedAt == snap.fetchedAt)
    }

    @Test func liveOlderThanSnapshotChangesNothing() throws {
        let snap = threeWindows(fetchedAt: refNow)
        let result = LiveMerge.merge(snap, live: try feed(receivedAt: refNow.plus(minutes: -1)), now: refNow)
        #expect(result.snapshot == snap)
        #expect(Set(result.sources.values) == [.anthropic])
    }

    @Test func oldFeedNewerThanSnapshotStillApplies() throws {
        let snap = threeWindows(fetchedAt: refNow.plus(minutes: -30))
        let result = LiveMerge.merge(snap, live: try feed(receivedAt: refNow.plus(minutes: -12)), now: refNow)
        #expect(result.snapshot.windows.map(\.usedPercent) == [12.5, 40, 30])
        #expect(result.sources["session"] == .liveFeed)
    }

    @Test func oldFeedOlderThanSnapshotChangesNothing() throws {
        let snap = threeWindows(fetchedAt: refNow.plus(minutes: -2))
        let result = LiveMerge.merge(snap, live: try feed(receivedAt: refNow.plus(minutes: -12)), now: refNow)
        #expect(result.snapshot == snap)
        #expect(Set(result.sources.values) == [.anthropic])
    }

    @Test func windowThatHasResetSinceTheFeedIsSkipped() throws {
        let snap = threeWindows(fetchedAt: refNow.plus(minutes: -30))
        // five_hour resets_at (22:46 UTC) is in the past at `later`; seven_day has no resets_at and still applies
        let later = Date(timeIntervalSince1970: 1_795_128_360 + 60)
        let result = LiveMerge.merge(snap, live: try feed(receivedAt: later.plus(minutes: -12)), now: later)
        #expect(result.snapshot.windows.map(\.usedPercent) == [30, 40, 30])
        #expect(result.sources["session"] == .anthropic)
        #expect(result.sources["weekly"] == .liveFeed)
    }

    @Test func noLiveChangesNothing() {
        let snap = threeWindows(fetchedAt: refNow)
        let result = LiveMerge.merge(snap, live: nil, now: refNow)
        #expect(result.snapshot == snap)
        #expect(result.sources.count == 3)
    }

    @Test func scopedWindowsAlwaysKeepTheEndpointValue() throws {
        let snap = threeWindows(fetchedAt: refNow.plus(minutes: -5))
        let result = LiveMerge.merge(snap, live: try feed(receivedAt: refNow), now: refNow)
        let scoped = try #require(result.snapshot.windows.last)
        #expect(scoped.usedPercent == 30)
        #expect(result.sources[scoped.id] == .anthropic)
    }

    @Test func weeklyOnlyPlanOverridesOnlyWeeklyAll() throws {
        let snap = snapshot([window(.weeklyAll, 30), window(.weeklyScoped(model: "fable"), 4)], at: refNow.plus(minutes: -5))
        let result = LiveMerge.merge(snap, live: try feed(receivedAt: refNow), now: refNow)
        #expect(result.snapshot.windows.map(\.usedPercent) == [40, 4])
        #expect(result.sources.values.filter { $0 == .liveFeed }.count == 1)
    }
}
