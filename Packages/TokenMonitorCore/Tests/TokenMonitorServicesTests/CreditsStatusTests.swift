import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

/// Extra-usage credit on every surface (mockup extra-credits.html, variant A). The `on_credits` fixture has Weekly at
/// 100 % resetting Sun 3:46 pm; $91.25 of $100 is left and falls $8.40 an hour, so it runs out Fri at 12:37 am.
@Suite("Credits status")
struct CreditsStatusTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)
    static let us = Locale(identifier: "en_US")

    static func snap(_ fixture: String, remaining: Int? = 9125, granted: Int? = 10_000) throws -> UsageSnapshot {
        let usage = try UsageNormalizer.normalize(Fixtures.data(fixture)!).get()
        let credits = remaining.map { CreditBalance(remainingMinor: $0, grantedMinor: granted, currency: "USD", exponent: 2) }
        return UsageSnapshot(accountId: "a", accountEmail: nil, windows: usage.windows, spend: usage.spend, plan: nil,
                             source: .fixture, fetchedAt: t0, schemaWarnings: [], credits: credits)
    }

    /// One reading every 15 min for 90 min, ending at `remaining` now.
    static func trail(_ remaining: Int = 9125, drop: Int = 210) -> [CreditSample] {
        (0...6).map { CreditSample(ts: t0.addingTimeInterval(-Double(6 - $0) * 900), remainingMinor: remaining + (6 - $0) * drop) }
    }

    static func status(_ fixture: String = "on_credits", remaining: Int? = 9125, drop: Int = 210) throws -> CreditsStatus? {
        CreditsStatus.make(snapshot: try snap(fixture, remaining: remaining), samples: trail(remaining ?? 0, drop: drop), now: t0, locale: us)
    }

    @Test func payingWithARunoutBeforeTheReset() throws {
        let status = try #require(try Self.status())
        #expect(status.state == .paying)
        #expect(status.amount == "$91.25")
        #expect(status.shortAmount == "$91")
        #expect(status.grantedShort == "$100")
        #expect(status.used == "$8.75")
        #expect(status.hourlyRate == "$8.40")
        #expect(status.islandRowDetail == "of $100 · $8.40/h")
        #expect(status.runoutBeforeReset != nil)
        #expect(!status.lastsUntilReset)
        let forecast = try #require(status.islandForecast(now: t0, format: Self.format))
        #expect(forecast.text == "At this rate, your credits run out Fri at 12:37 am.")
        #expect(forecast.detail == "then wait 2d 15h")
        let card = status.cardSentence(now: t0, format: Self.format)
        #expect(card.bold == "At this rate, your credits run out Fri at 12:37 am")
        #expect(card.rest == ", then wait 2d 15h for the weekly reset.")
        let headline = try #require(status.headline(now: t0, format: Self.format))
        #expect(headline.title == "Weekly limit reached. You're running on credits.")
        #expect(headline.detail == "$91.25 left. At this rate they run out Fri at 12:37 am, 2d 15h before the weekly reset Sun at 3:46 pm.")
        #expect(status.cardTag == "paying now")
    }

    @Test func slowSpendLastsUntilTheReset() throws {
        let status = try #require(try Self.status(drop: 20))   // $0.80 an hour: 114 hours of credit, 74 to the reset
        #expect(status.lastsUntilReset)
        #expect(status.runoutBeforeReset == nil)
        #expect(status.islandForecast(now: t0, format: Self.format)
                == IslandContent.Forecast(text: "At this rate, your credits last until the weekly reset.", detail: ""))
        #expect(status.cardSentence(now: t0, format: Self.format).rest == " Sun at 3:46 pm.")
        #expect(status.headline(now: t0, format: Self.format)?.detail == "$91.25 left. At this rate they last until the weekly reset Sun at 3:46 pm.")
    }

    @Test func noRateYetHasNoForecast() throws {
        let status = try #require(CreditsStatus.make(snapshot: try Self.snap("on_credits"), samples: [], now: t0, locale: Self.us))
        #expect(status.state == .paying)
        #expect(status.forecast == nil)
        #expect(status.islandForecast(now: t0, format: Self.format) == nil)
        #expect(status.islandRowDetail == "of $100")
        #expect(status.headline(now: t0, format: Self.format)?.detail == "$91.25 left.")
        #expect(status.cardSentence(now: t0, format: Self.format).bold.isEmpty)
    }

    @Test func idleUnderTheLimits() throws {
        let status = try #require(try Self.status("spend_enabled", drop: 0))
        #expect(status.state == .idle)
        #expect(status.forecast == nil)
        #expect(status.headline(now: t0, format: Self.format) == nil)
        #expect(status.cardTag == "not in use")
        #expect(status.cardSentence(now: t0, format: Self.format).rest == "Credits are only used after you reach a plan limit.")
    }

    @Test func usedUpAndNeverBought() throws {
        let gone = try #require(try Self.status(remaining: 0))
        #expect(gone.state == .usedUp)
        #expect(gone.cardSentence(now: t0, format: Self.format).bold == "Credits used up.")
        #expect(gone.cardSentence(now: t0, format: Self.format).rest == " Weekly comes back Sun at 3:46 pm.")
        #expect(try Self.status(remaining: nil) == nil)
        let none = CreditsStatus.make(snapshot: try Self.snap("on_credits", remaining: 0, granted: nil), samples: [], now: t0)
        #expect(none == nil)
    }

    @Test func smallBalancesKeepTheirCentsAndReadAsLow() throws {
        let status = try #require(try Self.status(remaining: 610))
        #expect(status.shortAmount == "$6.10")
        #expect(status.isLow(now: t0))
        #expect(!(try #require(try Self.status())).isLow(now: t0))
    }

    // MARK: surfaces

    @Test func islandSwitchesToCredits() throws {
        let snapshot = try Self.snap("on_credits")
        let plain = IslandContent.make(phase: .ok, snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format)
        let content = IslandContent.make(phase: .ok, snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format,
                                         credits: try Self.status())
        #expect(content.compact.lead == .ring(windowId: "credits", fraction: 0.9125, label: "Credits"))
        #expect(content.compact.right == "$91")
        #expect(content.compact.detail == "Fri")   // not today: the short weekday, the wing is narrow
        #expect(content.compact.tone == .normal)
        #expect(content.compact.ringTone == .credit)
        #expect(content.compact.glow == nil)
        #expect(content.verdict == IslandContent.Verdict(text: "On credits", tone: .credit))
        #expect(content.expandedHeader.value == "$91.25")
        #expect(content.forecast?.detail == "then wait 2d 15h")
        guard case .rows(_, let rows) = content.panel, case .rows(_, let before) = plain.panel else { Issue.record("rows expected"); return }
        #expect(rows.count == before.count + 1)
        #expect(rows.first == IslandContent.Row(id: "credits", label: "Credits", fraction: 0.9125, valueText: "$91.25",
                                                resetText: "of $100 · $8.40/h", status: .ok, hasReset: false))
        #expect(content.expandedHeight == plain.expandedHeight + 26 + 24)   // one more row and the forecast line
        #expect(content.accessibilityValue == "Credits $91.25 left, Weekly limit reached")
    }

    @Test func islandIsUnchangedWhenCreditsAreIdleOrGone() throws {
        let idle = try Self.snap("spend_enabled")
        #expect(IslandContent.make(phase: .ok, snapshot: idle, choice: nil, threshold: 80, now: t0, format: Self.format,
                                   credits: try Self.status("spend_enabled", drop: 0))
                == IslandContent.make(phase: .ok, snapshot: idle, choice: nil, threshold: 80, now: t0, format: Self.format))
        let gone = try Self.snap("on_credits", remaining: 0)
        #expect(IslandContent.make(phase: .ok, snapshot: gone, choice: nil, threshold: 80, now: t0, format: Self.format,
                                   credits: try Self.status(remaining: 0)).verdict?.tone == .crit)
    }

    @Test func menuBarShowsTheBalance() throws {
        let snapshot = try Self.snap("on_credits")
        func item(_ style: MenuBarStyle, phase: UsagePhase = .ok) throws -> StatusItemModel {
            StatusItemModel.make(phase: phase, snapshot: snapshot, style: style, choice: nil, threshold: 80, now: t0, format: Self.format,
                                 credits: try Self.status())
        }
        let ring = try item(.ring)
        #expect(ring.limit == "Credits")
        #expect(ring.text == "$91")
        #expect(ring.detail == "out tomorrow 12:37 am")
        #expect(ring.ring == StatusItemModel.Ring(fraction: 0.9125, paceFraction: nil))
        #expect(ring.tone == .normal)
        #expect(ring.glow == nil)
        #expect(try item(.percent).text == "$91")
        #expect(try item(.ring, phase: .stale(.offline)).dimmed)
        #expect(try item(.bars).bars.isEmpty == false)   // the other styles keep showing the limits
        #expect(StatusItemModel.accessibilityValue(phase: .ok, snapshot: snapshot, choice: nil, threshold: 80, now: t0, credits: try Self.status(),
                                                  style: .ring, format: Self.format)
                == "Credits $91.25 left, Weekly limit reached, out tomorrow 12:37 am")
    }

    @Test func headlineTalksAboutCredits() throws {
        let snapshot = try Self.snap("on_credits")
        let headline = Headline.make(snapshot.windows, threshold: 80, now: t0, format: Self.format, credits: try Self.status())
        #expect(headline.mood == .near)
        #expect(headline.title == "Weekly limit reached. You're running on credits.")
        #expect(Headline.make(snapshot.windows, threshold: 80, now: t0, format: Self.format).mood == .limit)
    }
}
