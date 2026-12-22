import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@Suite("Island content per phase")
struct IslandContentTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!)

    static func snap(_ percents: [Double], reset: Date? = nil) -> UsageSnapshot {
        BannerAndNotchTests.snapshot(percents, reset: reset)
    }

    static func make(_ phase: UsagePhase, _ snapshot: UsageSnapshot?, notice: StoreEvent? = nil, choice: String? = nil,
                     hidden: Set<String> = [], remaining: Bool = false) -> IslandContent {
        IslandContent.make(phase: phase, snapshot: snapshot, notice: notice, choice: choice, hidden: hidden, showRemaining: remaining,
                           threshold: 80, now: t0, format: format)
    }

    @Test func setupPhasesShowAWordAndAnActionPanel() {
        let cases: [(UsagePhase, String, String, Banner.Action)] = [
            (.signedOut, "Sign in", "Not signed in", .signIn),
            (.claudeCodeMissing, "Set up", "Claude Code isn’t installed", .install),
            (.disconnected, "Off", "Disconnected", .reconnect),
        ]
        for (phase, word, title, action) in cases {
            let content = Self.make(phase, nil)
            #expect(content.compact.right == word)
            guard case .message(let t, _, let button) = content.panel else { Issue.record("no message for \(phase)"); continue }
            #expect(t == title)
            #expect(button?.action == action)
        }
    }

    @Test func loadingAndNoLimits() {
        let loading = Self.make(.loading, nil)
        #expect(loading.compact.right == "···")
        #expect(loading.panel == .fetching("Fetching usage from Anthropic…"))
        let none = UsageSnapshot(accountId: "a", accountEmail: nil, windows: [], spend: nil, plan: nil, source: .fixture, fetchedAt: t0, schemaWarnings: [])
        let empty = Self.make(.ok, none)
        #expect(empty.compact.right == "–")
        guard case .message(let title, let caption, nil) = empty.panel else { Issue.record("no message"); return }
        #expect(title == "No usage limits reported")
        #expect(caption == "Your account reports no limits. This is not 0%.")
    }

    @Test func reAuthAndRefusedUseTheWarningGlyph() {
        let reauth = Self.make(.needsSignIn, Self.snap([40]))
        #expect(reauth.compact.right == "Re-auth")
        #expect(reauth.compact.lead == .warning)
        guard case .message(_, let caption, let button) = reauth.panel else { Issue.record("no message"); return }
        #expect(caption == "Last figures are 47 min old. Sign in again to resume.")
        #expect(button?.title == "Re-authenticate")
        let refused = Self.make(.sourceRejected, Self.snap([40]))
        #expect(refused.compact.right == "Refused")
        guard case .message(let title, let rc, let rb) = refused.panel else { Issue.record("no message"); return }
        #expect(title == "Anthropic refused this request")
        #expect(rc == "Showing the last good figures. Signing in again won’t help.")
        #expect(rb == nil)
    }

    @Test func throttledKeepsTheCompactShortAndPutsTheTimeInTheNote() {
        let until = t0.addingTimeInterval(55 * 60)
        let content = Self.make(.throttled(until: until), Self.snap([40]))
        #expect(content.compact.right == "40%")
        guard case .rows(let note, _) = content.panel else { Issue.record("no rows"); return }
        #expect(note?.text == "Next update \(Self.format.clock(until))")
    }

    @Test func notesPerPhase() {
        func note(_ phase: UsagePhase, notice: StoreEvent? = nil) -> String? {
            guard case .rows(let note, _) = Self.make(phase, Self.snap([40]), notice: notice).panel else { return nil }
            return note?.text
        }
        #expect(note(.ok) == nil)
        #expect(note(.dataPaused) == "Data paused — open Claude Code or sign in again")
        #expect(note(.stale(.offline)) == "Updated 47 min ago · Offline")
        #expect(note(.unrecognizedSchema) == "Unrecognized response · showing last data")
        #expect(note(.ok, notice: .accountChanged(email: "b@example.com")) == "Now signed in as b@example.com")
    }

    @Test func nearAndLimitCarryAShapeNotJustColour() {
        let near = Self.make(.ok, Self.snap([85]))
        #expect(near.compact.status == .near)
        #expect(near.compact.tone == .warn)
        let limit = Self.make(.ok, Self.snap([100], reset: t0.addingTimeInterval(2 * 3600)))
        #expect(limit.compact.status == .limit)
        guard case .rows(_, let rows) = limit.panel else { Issue.record("no rows"); return }
        #expect(rows[0].status == .limit)
        #expect(Self.make(.ok, Self.snap([40])).compact.status == .ok)
    }

    @Test func limitCompactStaysShort() {
        let limit = Self.make(.ok, Self.snap([100], reset: t0.addingTimeInterval(2 * 3600 + 14 * 60)))
        #expect(limit.compact.right.count <= 5)   // weekly: weekday, not "back in 2h 14m"
        #expect(limit.compact.leftWidth <= NotchMetrics.wing)
        #expect(limit.compact.rightWidth <= NotchMetrics.wing)
    }

    /// glance-data.html A + B: reset beside the value, even-pace tick, and a dot for on / over pace.
    @Test func glanceShowsResetPaceTickAndDot() {
        let reset = t0.addingTimeInterval(4 * 86_400)
        let onPace = Self.make(.ok, Self.snap([40], reset: reset)).compact
        #expect(onPace.detail == "Mon")
        #expect(onPace.paceDot == .good)
        #expect(onPace.tone == .normal)
        #expect(onPace.paceFraction != nil)
        let over = Self.make(.ok, Self.snap([60], reset: reset)).compact
        #expect(over.paceDot == .warn)
        #expect(over.tone == .warn)
        #expect(over.status == .ok)
        let near = Self.make(.ok, Self.snap([85], reset: reset)).compact
        #expect(near.paceDot == nil)
        #expect(near.detail != nil)
        let limit = Self.make(.ok, Self.snap([100], reset: reset)).compact
        #expect(limit.paceDot == nil)
        #expect(limit.detail == nil)
        for compact in [onPace, over, near, limit] {
            #expect(compact.leftWidth <= NotchMetrics.wing)
            #expect(compact.rightWidth <= NotchMetrics.wing)
        }
        #expect(onPace.rightWidth > Self.make(.ok, Self.snap([40], reset: reset)).compact.right.count.asCGFloat * 7.4)
        #expect(Self.make(.ok, Self.snap([40], reset: t0.addingTimeInterval(42 * 60))).compact.detail == "42m")
    }

    @Test func hiddenWindowsAreIgnoredAndShowRemainingIsFollowed() {
        let two = Self.snap([30, 90])
        let hiddenTop = Self.make(.ok, two, hidden: ["model.m1"])
        #expect(hiddenTop.compact.right == "30%")
        #expect(hiddenTop.compact.status == .ok)
        guard case .rows(_, let rows) = hiddenTop.panel else { Issue.record("no rows"); return }
        #expect(rows.map(\.id) == ["weekly"])
        let remaining = Self.make(.ok, two, choice: "weekly", remaining: true)
        #expect(remaining.compact.right == "70%")
        #expect(remaining.accessibilityValue.contains("70 % remaining"))
        let allHidden = Self.make(.ok, two, hidden: ["weekly", "model.m1"])
        #expect(allHidden.compact.right == "–")
    }

    @Test func resettingWindowShowsResetWord() {
        let past = Self.snap([60], reset: t0.addingTimeInterval(-60))
        let content = Self.make(.ok, past)
        #expect(content.compact.right == "Reset…")
        guard case .rows(_, let rows) = content.panel else { Issue.record("no rows"); return }
        #expect(rows[0].valueText == "–")
        #expect(rows[0].resetText == "Reset · refreshing")
    }

    @Test func accessibilityValueNamesWindowPercentAndReset() {
        let content = Self.make(.ok, Self.snap([19]))
        #expect(content.accessibilityValue.hasPrefix("Weekly 19 %, resets "))
        #expect(Self.make(.ok, Self.snap([85])).accessibilityValue.contains("near limit"))
    }

    @Test func expandedHeightGrowsWithRowsAndNote() {
        let plain = Self.make(.ok, Self.snap([40, 50]))
        #expect(plain.expandedHeight == NotchMetrics.expandedHeight(rows: 2))
        let noted = Self.make(.dataPaused, Self.snap([40, 50]))
        #expect(noted.expandedHeight == NotchMetrics.expandedHeight(rows: 2) + 24)
        #expect(Self.make(.signedOut, nil).expandedHeight == 100)
    }

    static let notchGeometry = NotchMetrics.measure(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                                     auxLeft: CGRect(x: 0, y: 950, width: 656, height: 32),
                                                     auxRight: CGRect(x: 856, y: 950, width: 656, height: 32), menuBarHeight: 32)

    /// Content sits against the OUTER edge of each wing, so a side with content is hoverable all the way out to its ring.
    @Test func hitAreaCoversTheWholeWingOfEverySideThatHasContent() {
        let geometry = Self.notchGeometry
        let both = NotchMetrics.compactHitRect(geometry: geometry, leftContent: 20, rightContent: 30)
        #expect(both == geometry.compact)
        #expect(both.contains(CGPoint(x: geometry.compact.minX + 13, y: geometry.compact.midY)))      // where the left ring is drawn
        #expect(both.contains(CGPoint(x: geometry.compact.maxX - 13, y: geometry.compact.midY)))
        let rightOnly = NotchMetrics.compactHitRect(geometry: geometry, leftContent: 0, rightContent: 30)
        #expect(rightOnly.minX == geometry.notch.minX && rightOnly.maxX == geometry.compact.maxX)
        #expect(!rightOnly.contains(CGPoint(x: geometry.compact.minX + 2, y: geometry.compact.midY)))
        let pill = NotchMetrics.measure(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0, auxLeft: nil, auxRight: nil, menuBarHeight: 24)
        #expect(NotchMetrics.compactHitRect(geometry: pill, leftContent: 1, rightContent: 1) == pill.compact)
    }

    /// The drawn width, not the clamped one: the estimate itself has to fit the wing (84 pt less 12 pt of outer padding).
    @Test func theUnclampedLeftEstimateFitsItsWing() {
        func left(_ label: String, live: Bool = false) -> CGFloat {
            let window = UsageWindow(kind: .weeklyScoped(model: label), group: "weekly", label: label, usedPercent: 40,
                                     resetsAt: t0.addingTimeInterval(86_400), nominalDuration: UsageWindow.weekDuration)
            let snapshot = UsageSnapshot(accountId: "a", accountEmail: nil, windows: [window], spend: nil, plan: nil,
                                         source: .fixture, fetchedAt: t0, schemaWarnings: [])
            return IslandContent.make(phase: .ok, snapshot: snapshot, choice: nil, threshold: 80, now: t0, liveDot: live).compact.estimatedLeft
        }
        #expect(left("Fable") + 12 <= NotchMetrics.wing)
        #expect(left("Fable", live: true) + 12 <= NotchMetrics.wing)
        let weekly = Self.make(.ok, Self.snap([40]))
        #expect(weekly.compact.estimatedLeft + 12 <= NotchMetrics.wing)                 // "Weekly" + ring
        let live = IslandContent.make(phase: .ok, snapshot: Self.snap([40]), choice: nil, threshold: 80, now: t0, liveDot: true)
        #expect(live.compact.estimatedLeft == weekly.compact.estimatedLeft + 11)      // the LiveDot's 6 pt and its 5 pt gap
        #expect(live.compact.estimatedLeft + 12 <= NotchMetrics.wing)                   // "Weekly" + live dot + ring
    }
}

private extension Int { var asCGFloat: CGFloat { CGFloat(self) } }
