import Foundation
import Testing
@testable import TokenMonitorCore

@Suite("Prepaid credits")
struct CreditsTests {
    static let live = #"{"amount":9125,"currency":"USD","balance":{"money":null,"credits":{"amount_minor":9125,"exponent":2}},"balance_credits":91,"auto_reload_settings":null,"credit_expiry_policy":{"months":12,"phase":"notice","effective_date":"2026-12-07"},"tranches":[{"remaining_amount_minor_units":9124,"currency":"USD","expires_at":null,"granted_amount_minor_units":10000,"granted_at":null}],"promo_tranches":[],"next_expires_at":null}"#

    @Test func parsesTheLiveShape() throws {
        let balance = try #require(CreditsNormalizer.parse(Data(Self.live.utf8)))
        #expect(balance == CreditBalance(remainingMinor: 9125, grantedMinor: 10_000, currency: "USD", exponent: 2))
        #expect(balance.remainingFraction == 0.9125)
        #expect(balance.formattedRemaining(locale: Locale(identifier: "en_US")) == "$91.25")
        #expect(balance.formattedGranted(locale: Locale(identifier: "en_US")) == "$100.00")
        #expect(balance.format(minor: 840, locale: Locale(identifier: "en_US")) == "$8.40")
    }

    @Test func noTranchesMeansUnknownGrant() throws {
        let body = #"{"amount":500,"currency":"usd","tranches":[],"promo_tranches":null}"#
        let balance = try #require(CreditsNormalizer.parse(Data(body.utf8)))
        #expect(balance.remainingMinor == 500)
        #expect(balance.grantedMinor == nil)
        #expect(balance.remainingFraction == nil)
        #expect(balance.currency == "USD")
        #expect(balance.exponent == 2)
    }

    @Test func tranchesAndPromoTranchesSum() throws {
        let body = #"{"balance":{"credits":{"amount_minor":300,"exponent":2}},"tranches":[{"granted_amount_minor_units":1000},{"granted_amount_minor_units":null}],"promo_tranches":[{"granted_amount_minor_units":500}]}"#
        #expect(try #require(CreditsNormalizer.parse(Data(body.utf8))).grantedMinor == 1500)
    }

    @Test func aGrantBelowTheRemainingBalanceIsDropped() throws {
        let body = #"{"amount":900,"tranches":[{"granted_amount_minor_units":500}]}"#
        #expect(try #require(CreditsNormalizer.parse(Data(body.utf8))).grantedMinor == nil)
    }

    @Test func garbageIsNil() {
        #expect(CreditsNormalizer.parse(Data("<html>nope</html>".utf8)) == nil)
        #expect(CreditsNormalizer.parse(Data("[]".utf8)) == nil)
        #expect(CreditsNormalizer.parse(Data(#"{"balance":null}"#.utf8)) == nil)
    }

    @Test func balanceClampsNegativeAndExponent() {
        let balance = CreditBalance(remainingMinor: -5, grantedMinor: 100, currency: "usd", exponent: 99)
        #expect(balance.remainingMinor == 0 && balance.isEmpty)
        #expect(balance.exponent == 6)
        #expect(balance.remainingFraction == 0)
    }

    @Test func identityParsesOrganizationId() throws {
        let with = #"{"oauthAccount":{"accountUuid":"a","organizationUuid":" 00000000-0000-4000-8000-0000000000aa "}}"#
        #expect(IdentityParser.parse(Data(with.utf8))?.organizationId == "00000000-0000-4000-8000-0000000000aa")
        let empty = #"{"oauthAccount":{"accountUuid":"a","organizationUuid":"  "}}"#
        #expect(IdentityParser.parse(Data(empty.utf8))?.organizationId == nil)
        #expect(IdentityParser.parse(Data(#"{"oauthAccount":{"accountUuid":"a"}}"#.utf8))?.organizationId == nil)
    }

    @Test func liveMergePreservesCredits() throws {
        let credits = CreditBalance(remainingMinor: 9125, grantedMinor: 10_000, currency: "USD", exponent: 2)
        let base = snapshot([window(.session, 30), window(.weeklyAll, 30)], at: refNow.plus(minutes: -5))
        let snap = UsageSnapshot(accountId: base.accountId, accountEmail: base.accountEmail, windows: base.windows, spend: nil,
                                 plan: nil, source: .fixture, fetchedAt: base.fetchedAt, schemaWarnings: [], credits: credits)
        let live = try #require(LiveLimits.parse(Data(LiveMergeTests.payload.utf8), receivedAt: refNow.plus(minutes: -0.1)))
        let merged = LiveMerge.merge(snap, live: live, now: refNow).snapshot
        #expect(merged.windows.map(\.usedPercent) != snap.windows.map(\.usedPercent))
        #expect(merged.credits == credits)
    }
}

@Suite("Credit forecast")
struct CreditForecastTests {
    let now = refNow
    func sample(_ minutesAgo: Double, _ value: Int) -> CreditSample {
        CreditSample(ts: now.addingTimeInterval(-minutesAgo * 60), remainingMinor: value)
    }

    @Test func steadySpendGivesRateAndRunout() throws {
        let samples = [sample(60, 9125 + 840), sample(45, 9125 + 630), sample(30, 9125 + 420), sample(15, 9125 + 210), sample(0, 9125)]
        let forecast = try #require(CreditForecast.make(samples: samples, remainingMinor: 9125, readAt: now, now: now))
        #expect(abs(forecast.minorPerHour - 840) < 0.001)
        #expect(abs(forecast.runoutAt.timeIntervalSince(now) - 9125 / 840.0 * 3600) < 1)
    }

    @Test func unsortedInputAndTheCurrentBalanceAsFinalPoint() throws {
        let samples = [sample(30, 9125 + 420), sample(60, 9125 + 840), sample(45, 9125 + 630)]
        let forecast = try #require(CreditForecast.make(samples: samples, remainingMinor: 9125, readAt: now, now: now))
        #expect(abs(forecast.minorPerHour - 840) < 0.001)
    }

    @Test func aTopUpDiscardsEverythingBeforeIt() throws {
        let samples = [sample(60, 500), sample(50, 400), sample(40, 10_400), sample(20, 10_200), sample(0, 10_000)]
        let forecast = try #require(CreditForecast.make(samples: samples, remainingMinor: 10_000, readAt: now, now: now))
        #expect(abs(forecast.minorPerHour - 600) < 0.001)   // 400 over 40 min
    }

    /// Flat readings from before the limit was hit must not water the rate down, and the same balance "now" is not a pause.
    @Test func flatReadingsBeforeSpendingBeganAreIgnored() throws {
        let samples = [sample(150, 10_000), sample(120, 10_000), sample(90, 10_000), sample(60, 10_000), sample(40, 9720), sample(20, 9440)]
        let forecast = try #require(CreditForecast.make(samples: samples, remainingMinor: 9440, readAt: now, now: now))
        #expect(abs(forecast.minorPerHour - 840) < 0.001)   // 560 over the 40 min since the last flat reading
    }

    @Test func notEnoughEvidenceIsNil() {
        #expect(CreditForecast.make(samples: [], remainingMinor: 100, readAt: now, now: now) == nil)
        #expect(CreditForecast.make(samples: [sample(0, 100)], remainingMinor: 100, readAt: now, now: now) == nil)
        #expect(CreditForecast.make(samples: [sample(5, 110), sample(0, 100)], remainingMinor: 100, readAt: now, now: now) == nil)
        #expect(CreditForecast.make(samples: [sample(60, 100), sample(30, 100), sample(0, 100)], remainingMinor: 100, readAt: now, now: now) == nil)
        #expect(CreditForecast.make(samples: [sample(60, 200), sample(0, 100)], remainingMinor: 0, readAt: now, now: now) == nil)
    }

    @Test func spendingThatStoppedIsNil() {
        let samples = [sample(120, 1000), sample(90, 900), sample(50, 800), sample(20, 800), sample(0, 800)]
        #expect(CreditForecast.make(samples: samples, remainingMinor: 800, readAt: now, now: now) == nil)
    }

    @Test func recentSpendAfterAPauseStillForecasts() {
        let samples = [sample(120, 1000), sample(60, 1000), sample(30, 990), sample(0, 980)]
        #expect(CreditForecast.make(samples: samples, remainingMinor: 980, readAt: now, now: now) != nil)
    }

    /// The run-out belongs to the reading, not to the clock: redraws between fetches must not slide it later.
    @Test func runoutIsAnchoredToTheReadingNotToNow() throws {
        let samples = [sample(60, 9125 + 840), sample(45, 9125 + 630), sample(30, 9125 + 420), sample(15, 9125 + 210), sample(0, 9125)]
        let first = try #require(CreditForecast.make(samples: samples, remainingMinor: 9125, readAt: now, now: now))
        let later = try #require(CreditForecast.make(samples: samples, remainingMinor: 9125, readAt: now, now: now.addingTimeInterval(14 * 60)))
        #expect(first.runoutAt == later.runoutAt)
        #expect(first.minorPerHour == later.minorPerHour)
    }

    @Test func aBalanceReadEarlierRunsOutEarlier() throws {
        let readAt = now.addingTimeInterval(-3600)
        let samples = [sample(120, 9125 + 840), sample(105, 9125 + 630), sample(90, 9125 + 420), sample(75, 9125 + 210), sample(60, 9125)]
        let forecast = try #require(CreditForecast.make(samples: samples, remainingMinor: 9125, readAt: readAt, now: now))
        #expect(abs(forecast.runoutAt.timeIntervalSince(readAt) - 9125 / 840.0 * 3600) < 1)
    }

    @Test func reasonsForNoForecast() {
        let flat = [sample(120, 1000), sample(90, 900), sample(50, 800), sample(20, 800), sample(0, 800)]
        #expect(CreditForecast.evaluate(samples: flat, remainingMinor: 800, readAt: now, now: now) == .notSpending)
        #expect(CreditForecast.evaluate(samples: [], remainingMinor: 800, readAt: now, now: now) == .tooLittleData)
        #expect(CreditForecast.evaluate(samples: [sample(0, 800)], remainingMinor: 800, readAt: now, now: now) == .tooLittleData)
    }

    /// Two readings that would empty the balance within 5 minutes are one big request, not a rate.
    @Test func twoPointsThatEmptyTheBalanceInMinutesAreIgnored() {
        let samples = [sample(15, 10_000), sample(0, 100)]       // 9,900 in 15 min, 100 left: 1.5 min
        #expect(CreditForecast.make(samples: samples, remainingMinor: 100, readAt: now, now: now) == nil)
        let three = [sample(30, 10_000), sample(15, 5000), sample(0, 100)]
        #expect(CreditForecast.make(samples: three, remainingMinor: 100, readAt: now, now: now) != nil)
    }

    @Test func compactDropsOldAndSorts() {
        let kept = CreditSamples.compact([sample(60, 1), sample(15 * 1440, 2), sample(120, 3)], now: now)
        #expect(kept.map(\.remainingMinor) == [3, 1])
    }
}
