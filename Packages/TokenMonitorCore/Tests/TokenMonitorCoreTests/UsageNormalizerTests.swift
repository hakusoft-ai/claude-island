import Foundation
import Testing
import TokenMonitorFixtures
@testable import TokenMonitorCore

@Suite("UsageNormalizer over every fixture")
struct UsageNormalizerTests {
    /// fixture -> window ids in display order. Expected values are written by hand from the
    /// fixture bodies, never derived from the normalizer.
    static let expectedIds: [(String, [String])] = [
        ("pro_session_weekly", ["session", "weekly"]),
        ("max_with_fable", ["session", "weekly", "model.fable", "model.opus"]),
        ("max_near_limit", ["session", "weekly", "model.fable", "model.opus"]),
        ("ultra_weekly_only", ["weekly", "model.fable"]),
        ("ultra_unverified_with_session", ["session", "weekly", "model.fable"]),
        ("null_fivehour_with_session_limit", ["session", "weekly"]),
        ("empty_account", []),
        ("legacy_keys_only", ["session", "weekly", "model.opus"]),
        ("limits_override_legacy", ["session", "weekly", "model.opus"]),
        ("mythos_alias", ["weekly", "model.fable", "model.design"]),
        ("duplicate_and_malformed_scoped", ["session", "model.fable"]),
        ("unknown_kind", ["session", "weekly", "model.fable", "model.opus", "model.sonnet", "kind.monthly_credits", "kind.daily_design"]),
        ("over_limit_105", ["session", "weekly", "model.fable"]),
        ("spend_enabled", ["session", "weekly"]),
        ("on_credits", ["weekly", "model.fable"]),
        ("extra_usage_legacy", ["session", "weekly"]),
        ("utilization_as_string", ["session", "weekly", "model.fable"]),
        ("dates_with_and_without_fraction", ["session", "weekly", "model.fable", "model.opus"]),
    ]

    @Test(arguments: expectedIds)
    func windowIdsAndOrder(fixtureName: String, ids: [String]) throws {
        let result = try normalized(fixtureName)
        #expect(result.windows.map(\.id) == ids)
    }

    @Test("every fixture is covered by a test")
    func fixtureInventory() {
        let tested = Set(Self.expectedIds.map(\.0)).union([
            "unrecognized_schema", "not_json", "forbidden_403", "unauthorized_401", "throttled_429_retry0",
            "live_ultra",  // added by spike S1
            "ultra_weekly_low",  // claude-and-codex demo: a quiet Ultra week
        ])
        let present = Set(Fixtures.allNames)
        #expect(present.subtracting(tested).isEmpty, "untested fixtures: \(present.subtracting(tested))")
        #expect(tested.subtracting(present).subtracting(["live_ultra"]).isEmpty, "missing fixtures: \(tested.subtracting(present))")
    }

    @Test("every fixture is at most 2 KB")
    func fixtureSize() throws {
        for name in Fixtures.allNames {
            #expect(fixture(name).count <= 2048, "\(name) is too large")
        }
    }

    @Test func maxWithFableValuesAndLabels() throws {
        let windows = try normalized("max_with_fable").windows
        #expect(windows.map(\.usedPercent) == [38, 41, 52, 22])
        #expect(windows.map(\.label) == ["Session", "Weekly", "Fable 5.2", "Opus"])
        #expect(windows[0].resetsAt == iso("2026-11-20T00:00:00Z"))
        #expect(windows[1].resetsAt == iso("2026-11-23T17:00:00Z"))  // ".000Z" fraction parsed
        #expect(windows[0].nominalDuration == TimeInterval(18_000))
        #expect(windows[2].nominalDuration == TimeInterval(604_800))
        #expect(windows[0].severity == "normal")
        #expect(windows[0].isActive == true)
    }

    @Test func onCreditsHasUncappedSpendAndAFullWeekly() throws {
        let usage = try normalized("on_credits")
        #expect(usage.windows.map(\.usedPercent) == [100, 31])
        #expect(usage.spend == Spend(usedMinor: 875, limitMinor: nil, currency: "USD", exponent: 2))
    }

    @Test func weeklyOnlyHasNoSessionAndNoGap() throws {
        let windows = try normalized("ultra_weekly_only").windows
        #expect(!windows.contains { $0.cadenceGroup == .session })
        #expect(windows.count == 2)
    }

    @Test func nullFiveHourButSessionLimitStillGivesSession() throws {
        let windows = try normalized("null_fivehour_with_session_limit").windows
        #expect(windows.first?.kind == .session)
        #expect(windows.first?.usedPercent == 20)
        #expect(windows[1].usedPercent == 30)  // legacy seven_day filled the gap
    }

    @Test func emptyAccountIsValidNoLimitsNotZeroPercent() throws {
        let result = try normalized("empty_account")
        #expect(result.windows.isEmpty)
        #expect(result.spend == nil)
    }

    @Test func limitsOverrideLegacyAndLegacyOnlyFillsGaps() throws {
        let windows = try normalized("limits_override_legacy").windows
        #expect(windows[0].usedPercent == 38)  // not the legacy 99
        #expect(windows[1].usedPercent == 41)
        #expect(windows[2].usedPercent == 15)  // seven_day_opus filled the gap
    }

    @Test func aliasesMapToCanonicalIdsButKeepServerLabel() throws {
        let windows = try normalized("mythos_alias").windows
        #expect(windows[1].id == "model.fable")
        #expect(windows[1].label == "Mythos")
        #expect(windows[2].id == "model.design")
        #expect(windows[2].label == "Design")
    }

    @Test func duplicatesAndMalformedEntriesAreSkippedWithWarnings() throws {
        let result = try normalized("duplicate_and_malformed_scoped")
        #expect(result.windows.first?.usedPercent == 38)       // first duplicate wins
        #expect(result.windows.last?.usedPercent == 52)        // first fable wins over 77
        #expect(result.warnings.contains { $0.contains("duplicate session") })
        #expect(result.warnings.contains { $0.contains("without a model name") })
        #expect(result.warnings.contains { $0.contains("missing percent") })
        #expect(result.warnings.contains { $0.contains("missing kind") })
    }

    @Test func unknownKindsRenderGenericallyWithServerLabel() throws {
        let windows = try normalized("unknown_kind").windows
        let monthly = try #require(windows.first { $0.id == "kind.monthly_credits" })
        #expect(monthly.label == "Monthly credits")
        #expect(monthly.nominalDuration == nil)
        #expect(monthly.cadenceGroup == .weekly)
        let design = try #require(windows.first { $0.id == "kind.daily_design" })
        #expect(design.label == "Design sessions")
        #expect(windows.count >= 6)
    }

    @Test func overOneHundredIsKept() throws {
        let windows = try normalized("over_limit_105").windows
        #expect(windows[0].usedPercent == 105)
    }

    @Test func spendPreferredAndLegacyExtraUsage() throws {
        let modern = try #require(try normalized("spend_enabled").spend)
        #expect(modern.usedMinor == 1240)
        #expect(modern.limitMinor == 5000)
        #expect(modern.formatted(locale: Locale(identifier: "en_US")) == "$12.40 of $50.00")
        let legacy = try #require(try normalized("extra_usage_legacy").spend)
        #expect(legacy.usedMinor == 1240)
        #expect(legacy.currency == "USD")
    }

    @Test func numbersAsStrings() throws {
        let windows = try normalized("utilization_as_string").windows
        #expect(windows[0].usedPercent == 38.5)
        #expect(windows[2].usedPercent == 52)
    }

    @Test func datesWithAndWithoutFractionsAndEpoch() throws {
        let windows = try normalized("dates_with_and_without_fraction").windows
        let session = try #require(windows[0].resetsAt)
        #expect(abs(session.timeIntervalSince(iso("2026-11-20T00:00:00Z"))) < 1)
        #expect(windows[1].resetsAt == iso("2026-11-23T17:00:00Z"))
        #expect(abs(try #require(windows[2].resetsAt).timeIntervalSince(iso("2026-11-23T17:00:00Z"))) < 1)
        #expect(windows[3].resetsAt == iso("2026-11-23T17:00:00Z"))  // epoch seconds
    }

    @Test(arguments: ["unrecognized_schema", "not_json", "forbidden_403"])
    func unrecognisedBodiesNeverBecomeZeroPercent(name: String) {
        guard case .failure(.unrecognizedSchema) = UsageNormalizer.normalize(fixture(name)) else {
            Issue.record("\(name) should be unrecognizedSchema")
            return
        }
    }

    @Test func nonObjectTopLevelIsUnrecognised() {
        let result = UsageNormalizer.normalize(Data("[1,2]".utf8))
        #expect(result == .failure(.unrecognizedSchema("top level is not an object")))
    }

    @Test func idsAreStableAcrossFixtures() throws {
        let one = try normalized("max_with_fable").windows.map(\.id)
        let two = try normalized("max_near_limit").windows.map(\.id)
        #expect(one == two)
    }

    @Test("live golden fixture from spike S1", .enabled(if: Fixtures.url("live_ultra") != nil))
    func liveGolden() throws {
        let result = try normalized("live_ultra")
        #expect(!result.windows.isEmpty)
        #expect(result.windows.contains { $0.id == "model.fable" })
        #expect(result.warnings.isEmpty, "live response produced warnings: \(result.warnings)")
    }
}
