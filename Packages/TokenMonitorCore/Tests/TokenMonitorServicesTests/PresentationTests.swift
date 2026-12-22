import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

/// Pure presenters behind the status item and popover headline. Times use the mockup's zone
/// (the mockup's 1:46 pm = 21:46Z), so expected strings match the mockup text.
@Suite("Presentation")
struct PresentationTests {
    static let la = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)

    static func snap(_ fixture: String) throws -> UsageSnapshot {
        let usage = try UsageNormalizer.normalize(Fixtures.data(fixture)!).get()
        return UsageSnapshot(accountId: "a", accountEmail: nil, windows: usage.windows, spend: usage.spend, plan: nil,
                             source: .fixture, fetchedAt: t0, schemaWarnings: [])
    }

    static func item(_ phase: UsagePhase, _ fixture: String?, style: MenuBarStyle = .pace, now: Date = t0) throws -> StatusItemModel {
        StatusItemModel.make(phase: phase, snapshot: try fixture.map(snap), style: style, choice: nil, threshold: 80, now: now, format: la)
    }

    @Test func durationsAndClock() {
        #expect(UsageFormat.duration(47 * 60) == "47 min")
        #expect(UsageFormat.duration(134 * 60) == "2h 14m")
        #expect(UsageFormat.duration(13 * 3600) == "13h")
        #expect(UsageFormat.duration(3 * 86_400) == "3 days")
        #expect(Self.la.clock(t0.addingTimeInterval(6900)) == "3:41 pm")
        #expect(Self.la.clock(t0.addingTimeInterval(14 * 60)) == "2 pm")
    }

    @Test func resetTexts() throws {
        let windows = try Self.snap("unknown_kind").windows
        #expect(Self.la.resetText(windows[0], now: t0) == "resets in 2h 14m")
        #expect(Self.la.resetText(windows[1], now: t0) == "resets Mon 9 am")
        #expect(Self.la.resetText(windows.first { $0.id == "kind.monthly_credits" }!, now: t0) == "resets Dec 1")
    }

    @Test func statusItemPerPhase() throws {
        #expect(try Self.item(.claudeCodeMissing, nil).text == "Set up")
        #expect(try Self.item(.signedOut, nil).text == "Sign in")
        #expect(try Self.item(.disconnected, nil) == StatusItemModel(text: "Off", dimmed: true))
        #expect(try Self.item(.loading, nil).text == "··")
        #expect(try Self.item(.ok, "empty_account").text == "–")
        #expect(try Self.item(.ok, "max_with_fable").text == "52%")       // Fable is the binding window
        #expect(try Self.item(.ok, "max_near_limit").tone == .warn)
        let paused = try Self.item(.dataPaused, "max_with_fable")
        #expect(paused.dimmed && paused.badge == .paused)
        #expect(try Self.item(.stale(.offline), "max_with_fable").dimmed)
        #expect(try Self.item(.needsSignIn, "max_with_fable").badge == .signIn)
        #expect(try Self.item(.sourceRejected, "max_with_fable").badge == .warning)
        #expect(try Self.item(.unrecognizedSchema, "max_with_fable").badge == .warning)
    }

    @Test func statusItemLimitHitShowsCountdownInCrit() throws {
        let model = try Self.item(.ok, "over_limit_105")
        // At the limit the item also carries the red glow (near-limit-glow.html, menu bar A).
        #expect(model == StatusItemModel(text: "2h 14m", tone: .crit, glow: NearLimitGlow(intensity: 1, atLimit: true, red: true)))
    }

    @Test func statusItemStyles() throws {
        #expect(try Self.item(.ok, "max_with_fable", style: .icon).text == nil)
        #expect(try Self.item(.ok, "max_with_fable", style: .icon).showsName == false)     // the Icon style is just the mark
        #expect(try Self.item(.ok, "max_with_fable", style: .bars).showsName == false)
        #expect(try Self.item(.ok, "max_with_fable", style: .bars).bars == [0.38, 0.41, 0.52, 0.22])
        #expect(try Self.item(.ok, "max_with_fable", style: .countdown).text == "2h 14m")
        #expect(try Self.item(.ok, "ultra_weekly_only", style: .countdown).text == "4 days")  // 3 d 19 h
    }

    /// The app name beside the mark only while there is no reading to show.
    @Test func theNameShowsOnlyWithoutAReading() throws {
        func model(_ phase: UsagePhase, _ snapshot: UsageSnapshot?, style: MenuBarStyle = .icon) -> StatusItemModel {
            StatusItemModel.make(phase: phase, snapshot: snapshot, style: style, choice: nil, threshold: 80, now: t0)
        }
        #expect(!model(.signedOut, nil).showsName && !model(.claudeCodeMissing, nil).showsName && !model(.signingIn, nil).showsName)   // their word is enough (menubar-short-name.html C)
        #expect(!model(.loading, nil).showsName)
        let snapshot = try Self.snap("max_with_fable")
        for style in MenuBarStyle.selectable { #expect(!model(.ok, snapshot, style: style).showsName, "\(style)") }
        #expect(!model(.stale(.offline), snapshot).showsName)
    }

    @Test func headlines() throws {
        let max = try Self.snap("max_with_fable").windows
        let pace = Headline.make(max, threshold: 80, now: t0, format: Self.la)
        #expect(pace.mood == .pace)
        #expect(pace.title.hasPrefix("At this rate, you will run out of "))
        #expect(pace.title.hasSuffix("."))
        #expect(pace.title == "At this rate, you will run out of Fable weekly tokens by 12:37 pm on Sunday.")
        #expect(pace.detail == "That is 20h before the limit resets Mon at 9 am.")
        let limit = Headline.make(try Self.snap("over_limit_105").windows, threshold: 80, now: t0, format: Self.la)
        #expect(limit.title == "Session limit reached. Back today 4 pm.")
        #expect(limit.detail == "Weekly still has 7% left.")
        let calm = Headline.make(try Self.snap("spend_enabled").windows, threshold: 80, now: t0, format: Self.la)
        #expect(calm.mood == .ok)
        #expect(calm.title == "Comfortable across every window")
        let reset = Headline.make(try Self.snap("pro_session_weekly").windows, threshold: 80, now: t0.addingTimeInterval(30 * 86_400), format: Self.la)
        #expect(reset.title == "Window reset")
    }
}

/// D-04: a persisted absurd value must format, not trap in Int(Double).
@Suite("UsageFormat out-of-range numbers")
struct UsageFormatRangeTests {
    @Test func absurdPercentFormats() {
        #expect(!UsageFormat.percent(1e300).isEmpty)
        #expect(!UsageFormat.percent(-1e300).isEmpty)
        #expect(UsageFormat.percent(.nan) == "0%")
    }

    @Test func absurdDurationFormats() {
        #expect(!UsageFormat.duration(1e300).isEmpty)
        #expect(!UsageFormat.duration(.infinity).isEmpty)
    }
}
