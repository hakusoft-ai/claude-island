import Foundation
import Testing
@testable import TokenMonitorCore

@Suite("LiveMerge account scoping")
struct LiveMergeAccountTests {
    // D-12: a feed written under another account must not be merged into this account's snapshot.
    @Test func feedFromAnotherAccountIsIgnoredAndUnstampedFeedStillApplies() throws {
        let payload = Data(LiveMergeTests.payload.utf8)
        let snap = snapshot([window(.session, 30), window(.weeklyAll, 30)], account: "acct-A", at: refNow.plus(minutes: -5))
        let other = try #require(LiveLimits.parse(payload, receivedAt: refNow.plus(minutes: -1), accountId: "acct-B"))
        let same = try #require(LiveLimits.parse(payload, receivedAt: refNow.plus(minutes: -1), accountId: "acct-A"))
        let unstamped = try #require(LiveLimits.parse(payload, receivedAt: refNow.plus(minutes: -1)))
        #expect(LiveMerge.merge(snap, live: other, now: refNow).snapshot == snap)
        #expect(Set(LiveMerge.merge(snap, live: other, now: refNow).sources.values) == [.anthropic])
        #expect(LiveMerge.merge(snap, live: same, now: refNow).snapshot.windows[0].usedPercent == 12.5)
        #expect(LiveMerge.merge(snap, live: unstamped, now: refNow).snapshot.windows[0].usedPercent == 12.5)
    }
}
