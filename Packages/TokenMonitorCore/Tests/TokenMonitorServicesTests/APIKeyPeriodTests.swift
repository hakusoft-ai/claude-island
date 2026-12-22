import Foundation
import Testing
@testable import TokenMonitorServices

@Suite("API key period, budgets and key storage")
struct APIKeyPeriodTests {
    static func date(_ text: String) -> Date { AdminAPIClient.date(text)! }

    /// The Console's month is the UTC month, wherever the user is.
    @Test func calendarMonthStartsAtMidnightUTC() {
        let range = APIKeyPeriod.calendarMonth.range(now: Self.date("2026-12-04T17:35:20Z"))
        #expect(range.start == Self.date("2026-12-01T00:00:00Z"))
        #expect(range.end == Self.date("2026-12-04T17:00:00Z"))       // rounded down to the hour
    }

    @Test func aPacificUserAtDecember1At5amIsInDecember() {
        // 05:00 PST on Dec 1 is 13:00Z: December either way.
        let range = APIKeyPeriod.calendarMonth.range(now: Self.date("2026-12-01T13:00:00Z"))
        #expect(range.start == Self.date("2026-12-01T00:00:00Z"))
    }

    @Test func aPacificUserOnNovember30At8pmIsAlreadyInDecemberUTC() {
        // 20:00 PST on Nov 30 is 04:00Z on Dec 1: the Console has already rolled over.
        let range = APIKeyPeriod.calendarMonth.range(now: Self.date("2026-12-01T04:00:00Z"))
        #expect(range.start == Self.date("2026-12-01T00:00:00Z"))
        #expect(range.end == Self.date("2026-12-01T04:00:00Z"))
    }

    @Test func theFirstHourOfAMonthHasNothingToAskFor() {
        let range = APIKeyPeriod.calendarMonth.range(now: Self.date("2026-12-01T00:30:00Z"))
        #expect(range.end <= range.start)
    }

    @Test func startIsClampedToTheFirstDayOfTheDataset() {
        let range = APIKeyPeriod.calendarMonth.range(now: Self.date("2026-01-10T12:00:00Z"))
        #expect(range.start == Self.date("2026-01-01T00:00:00Z"))
        let early = APIKeyPeriod.last30Days.range(now: Self.date("2026-01-10T12:00:00Z"))
        #expect(early.start == Self.date("2026-01-01T00:00:00Z"))
    }

    @Test func last30DaysIsThirtyDaysBackOnWholeHours() {
        let range = APIKeyPeriod.last30Days.range(now: Self.date("2026-12-04T17:35:20Z"))
        #expect(range.end == Self.date("2026-12-04T17:00:00Z"))
        #expect(range.start == Self.date("2026-11-04T17:00:00Z"))
    }

    @Test func noRangeExceedsThirtyOneDaysOrStartsOffTheHour() {
        for stamp in ["2026-03-31T23:30:00Z", "2026-05-31T23:59:00Z", "2026-12-01T00:10:00Z", "2026-08-31T10:00:00Z"] {
            let range = APIKeyPeriod.calendarMonth.range(now: Self.date(stamp))
            #expect(range.end.timeIntervalSince(range.start) <= APIKeyPeriod.maxRange, "\(stamp)")
            #expect(range.start.timeIntervalSince1970.truncatingRemainder(dividingBy: 3600) == 0)
            #expect(range.start >= APIKeyPeriod.earliest)
        }
    }

    @Test func earliestIsTheFirstOfJanuary2026() {
        #expect(APIKeyPeriod.earliest == Self.date("2026-01-01T00:00:00Z"))
    }

    // MARK: budgets

    @Test(arguments: [("300", 30_000), ("300.00", 30_000), ("$300", 30_000), (" $ 1,200.50 ", 120_050), ("0.5", 50), ("12.3", 1_230),
                         ("300.5", 30_050), ("300,50", 30_050), ("1,200.50", 120_050), ("1.200,50", 120_050), ("1,200", 120_000),
                         ("1.200", 120_000), ("1,200,000", 120_000_000), (".5", 50)])
    func budgetTextParsesToCents(text: String, cents: Int) {
        #expect(APIKeyBudget.parse(text) == cents)
    }

    @Test(arguments: ["", "  ", "abc", "-5", "0", "$", "1e3x", "99999999999", "12,3,4", "1.2.3", "300.", "1,200.500", "1,20,000", "0.500", "1,200,50"])
    func badBudgetTextIsNil(text: String) {
        #expect(APIKeyBudget.parse(text) == nil)
    }

    @Test func budgetTextRoundTrips() {
        #expect(APIKeyBudget.text(cents: 30_000) == "300")
        #expect(APIKeyBudget.text(cents: 12_050) == "120.50")
        #expect(APIKeyBudget.text(cents: 5) == "0.05")
        for cents in [1, 99, 100, 12_345, 3_000_000] { #expect(APIKeyBudget.parse(APIKeyBudget.text(cents: cents)) == cents) }
    }

    // MARK: key storage

    @Test func maskKeepsTheFirstFifteenAndLastThree() {
        #expect(AdminKeyMask.mask("sk-ant-admin01-AbCdEfGhIjKlMnOpXw2") == "sk-ant-admin01-…Xw2")
        #expect(AdminKeyMask.mask("short") == "…ort")
    }

    @Test func inMemoryStoreSavesReadsAndDeletes() throws {
        let store = InMemoryAdminKeyStore()
        #expect(store.read() == nil)
        try store.save("sk-ant-admin01-fake")
        #expect(store.read() == "sk-ant-admin01-fake")
        try store.save("sk-ant-admin01-other")
        #expect(store.read() == "sk-ant-admin01-other")
        store.delete()
        #expect(store.read() == nil)
    }

    @Test func statusMapping() {
        #expect(APIKeyStatus(raw: "active") == .active)
        #expect(APIKeyStatus(raw: "archived") == .archived)
        #expect(APIKeyStatus(raw: "expired") == .expired)
        #expect(APIKeyStatus(raw: nil) == .inactive)
        #expect(APIKeyStatus(raw: "???") == .inactive)
        #expect(!APIKeyStatus.archived.isActive)
    }

    @Test func reportRoundTripsThroughCodable() throws {
        let report = DemoAPIKeys.standard.anthropic.report
        let decoded = try JSONDecoder().decode(APIKeySpendReport.self, from: JSONEncoder().encode(report))
        #expect(decoded == report)
    }
}

@Suite("API keys refresh schedule")
struct APIKeysScheduleTests {
    let now = AdminAPIClient.date("2026-12-04T20:30:00Z")!

    @Test func sleepsUntilFifteenMinutesAfterTheLastFetch() {
        #expect(APIKeysSchedule.wait(now: now, lastFetchedAt: now.addingTimeInterval(-14 * 60), retryNotBefore: nil) == 60)
        #expect(APIKeysSchedule.wait(now: now, lastFetchedAt: now, retryNotBefore: nil) == 900)
        #expect(APIKeysSchedule.wait(now: now, lastFetchedAt: now.addingTimeInterval(-3600), retryNotBefore: nil) == 30)   // overdue: soon, never spinning
    }

    @Test func aHeldBackRetryWakesAtTheRetry() {
        #expect(APIKeysSchedule.wait(now: now, lastFetchedAt: now.addingTimeInterval(-600), retryNotBefore: now.addingTimeInterval(300)) == 300)
    }

    @Test func aStoppedLoopOnlyChecksOncePerInterval() {
        #expect(APIKeysSchedule.wait(now: now, lastFetchedAt: nil, retryNotBefore: .distantFuture) == 900)
    }

    @Test func beforeTheFirstFetchItLooksAgainSoon() {
        #expect(APIKeysSchedule.wait(now: now, lastFetchedAt: nil, retryNotBefore: nil) == 60)
    }
}
