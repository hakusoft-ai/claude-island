import Foundation
import Testing
@testable import TokenMonitorCore

/// QA 2026-11-19 group 1: spend flag shape, out-of-range numbers, legacy scoped keys, clock skew.
@Suite("Core data boundaries")
struct CoreDataBoundaryTests {
    static func normalize(_ json: String) throws -> NormalizedUsage {
        try UsageNormalizer.normalize(Data(json.utf8)).get()
    }

    // D-03: the live API sends `spend.enabled`, not `is_enabled`.
    @Test func liveShapeDisabledSpendIsNil() throws {
        #expect(try normalized("live_ultra").spend == nil)
    }

    @Test func spendEnabledFalseIsNilAndNotAWarning() throws {
        let result = try Self.normalize(#"{"spend":{"used":{"amount_minor":0,"currency":"USD","exponent":2},"enabled":false}}"#)
        #expect(result.spend == nil)
        #expect(result.warnings.isEmpty)
    }

    @Test func spendEnabledTrueIsKept() throws {
        let result = try Self.normalize(#"{"spend":{"used":{"amount_minor":1250,"currency":"USD","exponent":2},"enabled":true}}"#)
        #expect(result.spend?.usedMinor == 1250)
    }

    // D-04: finite but absurd numbers must not reach Int(Double) or the UI unclamped.
    @Test func absurdPercentIsClamped() throws {
        let result = try Self.normalize(#"{"five_hour":{"utilization":1e300,"resets_at":"2026-11-20T18:00:00Z"}}"#)
        let percent = try #require(result.windows.first?.usedPercent)
        #expect(percent <= 1000 && percent >= 0)
    }

    @Test func absurdSpendDoesNotCrash() throws {
        let result = try Self.normalize(#"{"spend":{"enabled":true,"used":{"amount_minor":1e19,"exponent":1e300},"limit":{"amount_minor":-1e30}}}"#)
        let spend = try #require(result.spend)
        #expect(spend.exponent >= 0 && spend.exponent <= 6)
        #expect(abs(spend.usedMinor) < Int.max)
    }

    @Test func absurdLegacySpendDoesNotCrash() throws {
        let result = try Self.normalize(#"{"extra_usage":{"is_enabled":true,"used_credits":1e19,"monthly_limit":1e30}}"#)
        #expect(result.spend != nil)
    }

    @Test func absurdResetDateIsDropped() {
        #expect(LenientDate.parse(.number(1e300)) == nil)
        #expect(LenientDate.parse(.number(1e18)) == nil)
    }

    @Test func liveLimitsClampsAbsurdPercent() throws {
        let data = Data(#"{"rate_limits":{"five_hour":{"used_percentage":1e20,"resets_at":1e300}}}"#.utf8)
        let limits = try #require(LiveLimits.parse(data, receivedAt: refNow))
        let entry = try #require(limits.fiveHour)
        #expect(entry.usedPercent <= 1000)
        #expect(entry.resetsAt == nil)
    }

    // D-62: only model keys become scoped windows from the legacy shape.
    @Test func legacyNonModelSevenDayKeysAreIgnored() throws {
        let result = try Self.normalize("""
        {"seven_day_breakdown":{"utilization":50,"resets_at":"2026-11-20T18:00:00Z"},
         "seven_day_oauth_apps":{"utilization":10},"seven_day_cowork":{"utilization":5},
         "seven_day_opus":{"utilization":20,"resets_at":"2026-11-20T18:00:00Z"}}
        """)
        #expect(result.windows.map(\.id) == ["model.opus"])
    }

    // D-06: a clock that moved backwards must not lock the budget out.
    @Test func futureLogEntryIsTreatedAsNow() {
        let future = RequestRecord(at: refNow.addingTimeInterval(24 * 3600), trigger: .scheduled, status: 200)
        let budget = RequestBudget(log: [future])
        #expect(budget.decide(.manual, now: refNow.addingTimeInterval(120), block: nil) == .allow)
        #expect(budget.decide(.scheduled, now: refNow.addingTimeInterval(16 * 60), block: nil) == .allow)
    }

    @Test func decodedFutureLogEntryIsClampedOnLoad() throws {
        let future = RequestRecord(at: refNow.addingTimeInterval(24 * 3600), trigger: .scheduled, status: 200)
        let data = try JSONEncoder().encode(RequestBudget(log: [future]))
        let loaded = try JSONDecoder().decode(RequestBudget.self, from: data).clamped(now: refNow)
        #expect((loaded.lastRequestAt ?? .distantFuture) <= refNow)
    }

    @Test func retryAtBeyondCapIsClamped() {
        let budget = RequestBudget(retryAt: refNow.addingTimeInterval(30 * 24 * 3600))
        let decision = budget.decide(.manual, now: refNow, block: nil)
        #expect(decision == .deny(.retryAt, until: refNow.addingTimeInterval(RefreshLimits.maxRetryAfter)))
        #expect(budget.earliestAllowed(.manual, now: refNow) == refNow.addingTimeInterval(RefreshLimits.maxRetryAfter))
    }
}

/// D-04: a snapshot persisted before the boundary clamp existed must load clamped, not crash later.
@Suite("Persisted window clamp")
struct PersistedWindowClampTests {
    @Test func decodedAbsurdPercentIsClamped() throws {
        let window = UsageWindow(kind: .weeklyAll, group: "weekly", label: "Weekly", usedPercent: 1e300,
                                 resetsAt: nil, nominalDuration: nil)
        let data = try JSONEncoder().encode(window)
        let decoded = try JSONDecoder().decode(UsageWindow.self, from: data)
        #expect(decoded.usedPercent == NumberRange.maxPercent)
        #expect(decoded.id == window.id && decoded.label == "Weekly")
    }
}
