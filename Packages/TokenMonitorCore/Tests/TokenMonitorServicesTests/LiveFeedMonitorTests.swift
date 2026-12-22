import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

final class FeedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: LiveLimits?
    var current: LiveLimits? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
    private(set) var reads = 0
    func read() -> LiveLimits? { lock.withLock { reads += 1; return value } }
}

@MainActor
@Suite("LiveFeedMonitor status transitions")
struct LiveFeedMonitorTests {
    static let payload = Data(#"{"five_hour":{"used_percentage":12.5}}"#.utf8)

    func rig() -> (LiveFeedMonitor, FeedBox, MutableClock) {
        let box = FeedBox(), clock = MutableClock()
        let monitor = LiveFeedMonitor(read: { box.read() }, now: { clock.now() }, schedules: false)
        return (monitor, box, clock)
    }

    func feed(at date: Date) -> LiveLimits? { LiveLimits.parse(Self.payload, receivedAt: date) }

    @Test func startsOffAndReadsNothingWhileOff() {
        let (monitor, box, _) = rig()
        monitor.apply(enabled: false, speed: .realtime)
        monitor.tick()
        #expect(monitor.status == .off)
        #expect(box.reads == 0)
    }

    @Test func onWithNoFileIsIdleWithNoDate() {
        let (monitor, _, _) = rig()
        monitor.apply(enabled: true, speed: .balanced)
        #expect(monitor.status == .idle(lastAt: nil))
        #expect(monitor.liveLimits == nil)
    }

    @Test func freshFileIsLiveThenIdleAfter121Seconds() {
        let (monitor, box, clock) = rig()
        box.current = feed(at: clock.now().addingTimeInterval(-7))
        monitor.apply(enabled: true, speed: .balanced)
        #expect(monitor.status == .live(lastAt: clock.now().addingTimeInterval(-7)))
        let wrote = clock.now().addingTimeInterval(-7)
        clock.advance(minutes: 121.0 / 60 - 7.0 / 60)   // 121 s after the write
        #expect(monitor.status(at: clock.now()) == .idle(lastAt: wrote))   // views see it at once
        monitor.tick()
        #expect(monitor.status == .idle(lastAt: wrote))                    // and the stored status follows the next tick
    }

    @Test func newWriteBringsItBackToLive() {
        let (monitor, box, clock) = rig()
        monitor.apply(enabled: true, speed: .balanced)
        #expect(monitor.status == .idle(lastAt: nil))
        box.current = feed(at: clock.now())
        monitor.tick()
        #expect(monitor.status == .live(lastAt: clock.now()))
    }

    @Test func turningOffDropsTheReading() {
        let (monitor, box, clock) = rig()
        box.current = feed(at: clock.now())
        monitor.apply(enabled: true, speed: .balanced)
        monitor.apply(enabled: false, speed: .balanced)
        #expect(monitor.status == .off)
        #expect(monitor.liveLimits == nil)
        #expect(monitor.status(at: clock.now()) == .off)
    }

    @Test func shownMergesOnlyWhileOnAndFresh() throws {
        let (monitor, box, clock) = rig()
        box.current = feed(at: clock.now())
        let snap = UsageSnapshot(accountId: "a", accountEmail: nil,
                                 windows: [UsageWindow(kind: .session, group: nil, label: "Session", usedPercent: 30,
                                                       resetsAt: nil, nominalDuration: UsageWindow.sessionDuration)],
                                 spend: nil, plan: nil, source: .fixture,
                                 fetchedAt: clock.now().addingTimeInterval(-600), schemaWarnings: [])
        #expect(monitor.shown(snap, now: clock.now())?.snapshot.windows.first?.usedPercent == 30)   // off
        monitor.apply(enabled: true, speed: .balanced)
        let on = try #require(monitor.shown(snap, now: clock.now()))
        #expect(on.snapshot.windows.first?.usedPercent == 12.5)
        #expect(on.sources["session"] == .liveFeed)
        #expect(monitor.shown(nil, now: clock.now()) == nil)
    }
}
