import Foundation
import Testing
import TokenMonitorCore
import TokenMonitorFixtures
@testable import TokenMonitorServices

/// Regression tests for the credits review: run-out anchored to the reading, which limits hand over to credits,
/// the monthly cap, carried balances, organization series, and the wording of the run-out.
@Suite("Credits review fixes")
struct CreditsReviewFixesTests {
    static let format = CreditsStatusTests.format
    static let us = CreditsStatusTests.us

    static func window(_ kind: WindowKind, _ percent: Double, label: String = "Weekly") -> UsageWindow {
        UsageWindow(kind: kind, group: nil, label: label, usedPercent: percent, resetsAt: t0.addingTimeInterval(3 * 86_400),
                    nominalDuration: UsageWindow.weekDuration)
    }

    static func snapshot(
        windows: [UsageWindow], spend: Spend? = Spend(usedMinor: 500, limitMinor: 5000, currency: "USD", exponent: 2),
        credits: CreditBalance? = CreditBalance(remainingMinor: 9125, grantedMinor: 10_000, currency: "USD", exponent: 2),
        fetchedAt: Date = t0, creditsReadAt: Date? = nil
    ) -> UsageSnapshot {
        UsageSnapshot(accountId: "a", accountEmail: nil, windows: windows, spend: spend, plan: nil, source: .fixture,
                      fetchedAt: fetchedAt, schemaWarnings: [], credits: credits, creditsReadAt: creditsReadAt)
    }

    static func status(_ snapshot: UsageSnapshot, now: Date = t0, samples: [CreditSample] = CreditsStatusTests.trail()) -> CreditsStatus? {
        CreditsStatus.make(snapshot: snapshot, samples: samples, now: now, locale: us)
    }

    // MARK: which limits hand over

    @Test func aModelScopedWeeklyAt100DoesNotMakeCreditsPay() throws {
        let scoped = Self.snapshot(windows: [Self.window(.session, 20, label: "Session"), Self.window(.weeklyScoped(model: "fable"), 100, label: "Fable weekly")])
        #expect(try #require(Self.status(scoped)).state == .idle)
        let all = Self.snapshot(windows: [Self.window(.session, 20, label: "Session"), Self.window(.weeklyAll, 100)])
        #expect(try #require(Self.status(all)).state == .paying)
        let session = Self.snapshot(windows: [Self.window(.session, 100, label: "Session")])
        #expect(try #require(Self.status(session)).state == .paying)
    }

    // MARK: monthly cap and extra usage off

    @Test func theMonthlyCapStopsCreditsPaying() throws {
        let capped = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], spend: Spend(usedMinor: 5000, limitMinor: 5000, currency: "USD", exponent: 2))
        let status = try #require(Self.status(capped))
        #expect(status.state == .capped)
        #expect(!status.isPaying)
        #expect(status.cardTag == "monthly cap reached")
        #expect(status.headline(now: t0, format: Self.format) == nil)
        let sentence = status.cardSentence(now: t0, format: Self.format)
        #expect(sentence.bold == "Extra usage hit its monthly cap.")
        #expect(sentence.rest == " Weekly comes back Sun at 1:46 pm.")
        let below = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], spend: Spend(usedMinor: 4999, limitMinor: 5000, currency: "USD", exponent: 2))
        #expect(try #require(Self.status(below)).state == .paying)
        let uncapped = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], spend: Spend(usedMinor: 9999, limitMinor: nil, currency: "USD", exponent: 2))
        #expect(try #require(Self.status(uncapped)).state == .paying)
    }

    @Test func extraUsageOffMeansCreditsAreNotUsed() throws {
        let off = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], spend: nil)
        let status = try #require(Self.status(off))
        #expect(status.state == .idle)
        #expect(!status.isPaying)
        #expect(status.cardSentence(now: t0, format: Self.format).rest == "Extra usage is turned off, so credits aren't used.")
    }

    // MARK: anchored to the reading

    @Test func theRunoutDoesNotMoveBetweenFetches() throws {
        let snap = Self.snapshot(windows: [Self.window(.weeklyAll, 100)])
        let first = try #require(Self.status(snap))
        let later = try #require(Self.status(snap, now: t0.addingTimeInterval(14 * 60)))
        #expect(first.forecast?.runoutAt != nil)
        #expect(first.forecast?.runoutAt == later.forecast?.runoutAt)
    }

    @Test func aCarriedBalanceKeepsItsOwnReadingTime() throws {
        let read = t0.addingTimeInterval(-3600)
        let fresh = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], credits: CreditBalance(remainingMinor: 9125, grantedMinor: 10_000, currency: "USD", exponent: 2),
                                  creditsReadAt: read)
        let samples = (0...6).map { CreditSample(ts: read.addingTimeInterval(-Double(6 - $0) * 900), remainingMinor: 9125 + (6 - $0) * 210) }
        let status = try #require(Self.status(fresh, samples: samples))
        let forecast = try #require(status.forecast)
        #expect(abs(forecast.runoutAt.timeIntervalSince(read) - 9125 / 840.0 * 3600) < 1)
    }

    // MARK: carrying credits over a failed read

    @Test func aFailedBalanceReadCarriesThePreviousOne() {
        let before = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], fetchedAt: t0)
        let after = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], credits: nil, fetchedAt: t0.addingTimeInterval(20 * 60))
        let carried = after.carryingCredits(from: before)
        #expect(carried.credits == before.credits)
        #expect(carried.creditsReadTime == t0)
        #expect(carried.fetchedAt == after.fetchedAt)
        // and again on the next failure: the age keeps counting from the original reading
        let again = Self.snapshot(windows: [], credits: nil, fetchedAt: t0.addingTimeInterval(40 * 60)).carryingCredits(from: carried)
        #expect(again.creditsReadTime == t0)
    }

    @Test func theBalanceIsNotCarriedWhenItShouldNot() {
        let before = Self.snapshot(windows: [], fetchedAt: t0)
        func after(spend: Spend? = Spend(usedMinor: 1, limitMinor: nil, currency: "USD", exponent: 2), minutes: Double = 20) -> UsageSnapshot {
            Self.snapshot(windows: [], spend: spend, credits: nil, fetchedAt: t0.addingTimeInterval(minutes * 60))
        }
        #expect(after(minutes: 121).carryingCredits(from: before).credits == nil)          // older than 2 h
        #expect(after(minutes: 119).carryingCredits(from: before).credits != nil)
        #expect(after(spend: nil).carryingCredits(from: before).credits == nil)            // extra usage turned off
        let other = UsageSnapshot(accountId: "b", accountEmail: nil, windows: [], spend: before.spend, plan: nil, source: .fixture,
                                  fetchedAt: t0.addingTimeInterval(60), schemaWarnings: [], credits: nil)
        #expect(other.carryingCredits(from: before).credits == nil)                        // another account
        #expect(after().carryingCredits(from: nil).credits == nil)
        let fresh = Self.snapshot(windows: [], credits: CreditBalance(remainingMinor: 5, grantedMinor: nil, currency: "USD", exponent: 2),
                                  fetchedAt: t0.addingTimeInterval(60))
        #expect(fresh.carryingCredits(from: before).credits?.remainingMinor == 5)           // a fresh reading wins
    }

    @Test func snapshotsWithoutACreditsReadAtStillDecode() throws {
        let snap = Self.snapshot(windows: [Self.window(.weeklyAll, 10)])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(snap)) as? [String: Any])
        json.removeValue(forKey: "creditsReadAt")
        let decoded = try JSONDecoder().decode(UsageSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.creditsReadAt == nil)
        #expect(decoded.creditsReadTime == decoded.fetchedAt)
    }

    @Test func liveMergeKeepsTheReadingTime() {
        let read = t0.addingTimeInterval(-600)
        let snap = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], creditsReadAt: read)
        let live = LiveLimits.parse(Data(#"{"rate_limits":{"five_hour":{"used_percentage":10,"resets_at":1795200000}}}"#.utf8),
                                    receivedAt: t0.addingTimeInterval(60))
        #expect(LiveMerge.merge(snap, live: live, now: t0.addingTimeInterval(120)).snapshot.creditsReadAt == read)
    }

    // MARK: organizations

    @Test func readingsFromAnotherOrganizationAreIgnored() throws {
        let org = CreditBalance(remainingMinor: 9125, grantedMinor: 10_000, currency: "USD", exponent: 2, organizationId: "org-b")
        let snap = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], credits: org)
        let other = CreditsStatusTests.trail().map { CreditSample(ts: $0.ts, remainingMinor: $0.remainingMinor, org: "org-a") }
        #expect(try #require(Self.status(snap, samples: other)).forecast == nil)
        let mine = CreditsStatusTests.trail().map { CreditSample(ts: $0.ts, remainingMinor: $0.remainingMinor, org: "org-b") }
        #expect(try #require(Self.status(snap, samples: mine)).forecast != nil)
    }

    @Test func samplesWithoutAnOrgStillDecodeAndCount() throws {
        let line = #"{"ts":"2026-11-19T20:00:00Z","remainingMinor":900}"#
        let decoded = try CreditHistoryStore.decoder.decode(CreditSample.self, from: Data(line.utf8))
        #expect(decoded.org == nil)
    }

    // MARK: the run-out, in words

    @Test func aRunoutIsAClockTimeOnlyToday() throws {
        // Weekly at 100 % and a rate that runs out 3 hours later (4:46 pm today) and one that runs out tomorrow.
        func runout(_ drop: Int, remaining: Int) throws -> CreditsStatus {
            let snap = Self.snapshot(windows: [Self.window(.weeklyAll, 100)], credits: CreditBalance(remainingMinor: remaining, grantedMinor: 10_000, currency: "USD", exponent: 2))
            return try #require(Self.status(snap, samples: CreditsStatusTests.trail(remaining, drop: drop)))
        }
        let today = try runout(210, remaining: 2520)           // $8.40 an hour, $25.20 left: 3 h
        #expect(today.runoutShort(now: t0, format: Self.format) == "4:46 pm")
        #expect(today.runoutShort(now: t0, format: Self.format, fullWeekday: true) == "4:46 pm")
        let tomorrow = try runout(210, remaining: 9125)         // runs out at 12:37 am, past midnight
        #expect(tomorrow.runoutShort(now: t0, format: Self.format) == "Fri")
        #expect(tomorrow.runoutShort(now: t0, format: Self.format, fullWeekday: true) == "tomorrow 12:37 am")
        let later = try runout(60, remaining: 9125)             // $2.40 an hour: 38 h, Saturday
        #expect(later.runoutShort(now: t0, format: Self.format) == "Sat")
        #expect(later.runoutShort(now: t0, format: Self.format, fullWeekday: true) == "Saturday")
        let soon = try runout(210, remaining: 420)              // 30 min
        #expect(soon.runoutShort(now: t0, format: Self.format) == "30 min")
    }

    @Test func theHeadlineNamesTheRunoutEvenWithoutAReset() throws {
        let noReset = UsageWindow(kind: .weeklyAll, group: nil, label: "Weekly", usedPercent: 100, resetsAt: nil, nominalDuration: nil)
        let status = try #require(Self.status(Self.snapshot(windows: [noReset])))
        #expect(status.headline(now: t0, format: Self.format)?.detail == "$91.25 left. At this rate they run out Fri at 12:37 am.")
    }

    // MARK: no forecast, in words

    @Test func noForecastSaysWhy() throws {
        let snap = Self.snapshot(windows: [Self.window(.weeklyAll, 100)])
        let few = try #require(Self.status(snap, samples: []))
        #expect(few.cardSentence(now: t0, format: Self.format).rest == "No forecast yet. It appears after two balance readings, about 15 to 30 minutes.")
        let flat = [CreditSample(ts: t0.addingTimeInterval(-7200), remainingMinor: 1000), CreditSample(ts: t0.addingTimeInterval(-5400), remainingMinor: 900),
                    CreditSample(ts: t0.addingTimeInterval(-3000), remainingMinor: 800), CreditSample(ts: t0.addingTimeInterval(-1200), remainingMinor: 800),
                    CreditSample(ts: t0, remainingMinor: 800)]
        let stopped = try #require(Self.status(Self.snapshot(windows: [Self.window(.weeklyAll, 100)], credits: CreditBalance(remainingMinor: 800, grantedMinor: 10_000, currency: "USD", exponent: 2)), samples: flat))
        #expect(stopped.cardSentence(now: t0, format: Self.format).rest == "Not spending right now.")
    }

    // MARK: tiny rates

    @Test func aRateUnderACentAnHourIsNotZeroDollars() throws {
        let snap = Self.snapshot(windows: [Self.window(.weeklyAll, 100)])
        let samples = [CreditSample(ts: t0.addingTimeInterval(-2.8 * 3600), remainingMinor: 9126), CreditSample(ts: t0, remainingMinor: 9125)]   // one cent in 2.8 h
        let status = try #require(Self.status(snap, samples: samples))
        #expect(status.rateIsTiny)
        #expect(status.hourlyRate == "<$0.01")
        #expect(status.smallestAmount == "$0.01")
        #expect(status.islandRowDetail == "of $100 · <$0.01/h")
        let steady = try #require(Self.status(snap))
        #expect(!steady.rateIsTiny)
    }

    // MARK: what is spoken follows what is shown

    @Test func theSpokenValueFollowsTheStyleAndPhase() throws {
        let snap = Self.snapshot(windows: [Self.window(.session, 40, label: "Session"), Self.window(.weeklyAll, 100)])
        let credits = try #require(Self.status(snap))
        func spoken(_ style: MenuBarStyle, phase: UsagePhase = .ok, codex: CodexSection? = nil) -> String {
            StatusItemModel.accessibilityValue(phase: phase, snapshot: snap, choice: nil, threshold: 80, now: t0, credits: credits, style: style, format: Self.format)
        }
        #expect(spoken(.ring) == "Credits $91.25 left, Weekly limit reached, out tomorrow 12:37 am")
        #expect(spoken(.percent) == "Credits $91.25 left, Weekly limit reached")
        for style in [MenuBarStyle.icon, .bars, .countdown] { #expect(spoken(style).hasPrefix("Weekly 100 %")) }   // the item still shows limits
        #expect(spoken(.ring, phase: .stale(.offline)) == "Credits $91.25 left, Weekly limit reached, out tomorrow 12:37 am, out of date")
    }
}
