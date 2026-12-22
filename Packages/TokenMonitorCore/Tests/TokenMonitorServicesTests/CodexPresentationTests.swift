import CoreGraphics
import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

/// mockups/claude-and-codex.html: the Codex section, the two-service menu bar item, island and settings copy.
@Suite("Claude and Codex presentation")
struct CodexPresentationTests {
    static let format = UsageFormat(timeZone: TimeZone(identifier: "America/Los_Angeles")!, hourCycle: .h12)

    /// Codex at `primary` / `secondary` percent, resets 3 h and 5 days out, taken `ageMinutes` ago.
    static func reading(_ primary: Double = 94, _ secondary: Double = 15, ageMinutes: Double = 6, plan: String? = "plus") -> CodexReading {
        CodexReading(
            windows: [CodexWindow(id: "codex.primary", windowMinutes: 300, usedPercent: primary, resetsAt: t0.addingTimeInterval(3 * 3600)),
                      CodexWindow(id: "codex.secondary", windowMinutes: 10_080, usedPercent: secondary, resetsAt: t0.addingTimeInterval(5 * 86_400))],
            planType: plan, takenAt: t0.addingTimeInterval(-ageMinutes * 60))
    }

    static func section(_ reading: CodexReading? = reading(), remaining: Bool = false, threshold: Double = 80) -> CodexSection? {
        CodexSection.make(reading: reading, threshold: threshold, showRemaining: remaining, now: t0, format: format)
    }

    static func claude(_ percents: [Double] = [3, 1]) -> UsageSnapshot {
        let base = BannerAndNotchTests.snapshot(percents)
        return UsageSnapshot(accountId: "a", accountEmail: nil, windows: base.windows, spend: nil, plan: PlanBadge(label: "Ultra", family: .ultra),
                             source: .fixture, fetchedAt: t0.addingTimeInterval(-60), schemaWarnings: [])
    }

    static func item(_ style: MenuBarStyle = .ring, codex: CodexSection? = section(), choice: MenuBarServices = .claudeAndCodex,
                     phase: UsagePhase = .ok, snapshot: UsageSnapshot? = claude(), threshold: Double = 80) -> StatusItemModel {
        StatusItemModel.make(phase: phase, snapshot: snapshot, style: style, choice: nil, threshold: threshold, now: t0, format: format,
                             codex: codex, servicesChoice: choice)
    }

    static func island(codex: CodexSection? = section(), snapshot: UsageSnapshot = claude(), phase: UsagePhase = .ok) -> IslandContent {
        IslandContent.make(phase: phase, snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: format, codex: codex)
    }

    // MARK: section

    @Test func sectionCopyForTheMockupReading() throws {
        let section = try #require(Self.section())
        #expect(section.planBadge == "PLUS")
        #expect(section.sourceText == "from its logs · 6 min ago")
        #expect(section.islandDetail == "Plus · from its logs 6 min ago")
        #expect(!section.isStale)
        #expect(section.cards.map(\.title) == ["5-hour", "Weekly"])
        let five = section.cards[0]
        #expect(five.number == "94")
        #expect(five.status == .near)
        #expect(five.sentence?.bold == "Near limit.")
        #expect(five.sentence?.rest == " Resets at \(Self.clock(t0.addingTimeInterval(3 * 3600))).")
        #expect(five.resetShort == Self.clock(t0.addingTimeInterval(3 * 3600)))
        #expect(five.resetLong == "Resets " + Self.clock(t0.addingTimeInterval(3 * 3600)))
        #expect(section.cards[1].sentence == nil)
        #expect(section.cards[1].resetShort == Self.format.weekday(t0.addingTimeInterval(5 * 86_400)))
        #expect(section.binding.id == "codex.primary")
        #expect(section.tone == .warn)
    }

    static func clock(_ date: Date) -> String { format.clock(date) }

    @Test func atTheLimitTheSentenceSaysWhenItIsBack() throws {
        let card = try #require(Self.section(Self.reading(100, 20))).cards[0]
        #expect(card.status == .limit)
        #expect(card.sentence?.bold == "Limit reached.")
        #expect(card.sentence?.rest == " Back at \(Self.clock(t0.addingTimeInterval(3 * 3600))).")
    }

    @Test func aPassedResetReadsZeroAndReset() throws {
        let past = CodexReading(windows: [CodexWindow(id: "codex.primary", windowMinutes: 300, usedPercent: 94, resetsAt: t0.addingTimeInterval(-5))],
                                planType: "plus", takenAt: t0.addingTimeInterval(-600))
        let section = try #require(Self.section(past))
        #expect(section.cards[0].shownPercent == 0)
        #expect(section.cards[0].hasReset)
        #expect(section.cards[0].resetShort == "Reset")
        #expect(section.cards[0].resetLong == "Reset")
        #expect(section.cards[0].sentence == nil)
        #expect(section.tone == .normal)
    }

    @Test func staleAfterThirtyMinutesAndGoneAfterSevenDays() throws {
        #expect(try #require(Self.section(Self.reading(ageMinutes: 29))).isStale == false)
        #expect(try #require(Self.section(Self.reading(ageMinutes: 31))).isStale)
        #expect(Self.section(Self.reading(ageMinutes: 7 * 24 * 60 - 1)) != nil)
        #expect(Self.section(Self.reading(ageMinutes: 7 * 24 * 60 + 1)) == nil)
        #expect(Self.section(nil) == nil)
        #expect(try #require(Self.section(Self.reading(ageMinutes: 0))).ageText == "just now")
    }

    @Test func showRemainingCountsWhatIsLeftButToneStaysOnUse() throws {
        let section = try #require(Self.section(remaining: true))
        #expect(section.binding.valueText == "6%")
        #expect(section.binding.fraction == 0.94)
        #expect(section.tone == .warn)
    }

    // MARK: menu bar

    @Test func menuBarShowsBothServicesWithTheirBindingPercent() {
        let model = Self.item()
        #expect(model.services.map(\.service) == [.claude, .codex])
        #expect(model.services.map(\.text) == ["3%", "94%"])
        #expect(model.services.map(\.tone) == [.normal, .warn])
        #expect(model.services.map(\.dimmed) == [false, false])
        #expect(model.services[1].glow != nil)
        #expect(model.services[0].glow == nil)
    }

    @Test func theTwoServiceFormIgnoresTheStyle() {
        for style in MenuBarStyle.selectable { #expect(Self.item(style).services.map(\.text) == ["3%", "94%"], "\(style)") }
    }

    @Test func codexAtTheLimitIsCritAndTintingIsStillTheUsersChoice() {
        let model = Self.item(codex: Self.section(Self.reading(100, 20)))
        #expect(model.services[1].tone == .crit)
        #expect(model.services[1].tone(tinting: false) == .normal)
        #expect(model.services[1].tone(tinting: true) == .crit)
    }

    @Test func oldCodexStaysInFullColourAndGainsAnAge() {
        let model = Self.item(codex: Self.section(Self.reading(ageMinutes: 120)))
        #expect(model.services.map(\.dimmed) == [false, false])
        #expect(model.services.map(\.age) == [nil, "2h"])
        #expect(model.services[1].glow == nil)
        #expect(!model.dimmed)
        #expect(Self.item(choice: .codexOnly, snapshot: nil).services.first?.age == nil)
        #expect(Self.item(codex: Self.section(Self.reading(ageMinutes: 29))).services.map(\.age) == [nil, nil])
        #expect(Self.item(codex: Self.section(Self.reading(ageMinutes: 31))).services[1].age == "31m")
        #expect(Self.item(codex: Self.section(Self.reading(ageMinutes: 3 * 1440 + 100)), choice: .codexOnly).dimmed == false)
    }

    @Test func compactAgeRoundsDown() {
        #expect(UsageFormat.compactAge(45 * 60 + 59) == "45m")
        #expect(UsageFormat.compactAge(59 * 60 + 59) == "59m")
        #expect(UsageFormat.compactAge(3600) == "1h")
        #expect(UsageFormat.compactAge(23 * 3600 + 3000) == "23h")
        #expect(UsageFormat.compactAge(86_400) == "1d")
        #expect(UsageFormat.compactAge(3.9 * 86_400) == "3d")
        #expect(UsageFormat.compactAge(-5) == "0m")
    }

    @Test func oldReadingsSayWhenTheyAreFrom() throws {
        // t0 is the reference "now"; take the reading on a fixed earlier day in the same zone.
        func section(daysAgo: Int, hour: Int = 15, minute: Int = 34) throws -> CodexSection {
            var cal = Self.format.calendar
            cal.timeZone = Self.format.calendar.timeZone
            let day = try #require(cal.date(byAdding: .day, value: -daysAgo, to: t0))
            let taken = try #require(cal.date(bySettingHour: hour, minute: minute, second: 0, of: day))
            let reading = CodexReading(windows: Self.reading().windows, planType: "plus", takenAt: taken)
            return try #require(CodexSection.make(reading: reading, threshold: 80, now: t0, format: Self.format))
        }
        let old = try section(daysAgo: 3)
        let stamp = "\(Self.format.monthDay(old.cards.isEmpty ? t0 : try #require(Self.format.calendar.date(byAdding: .day, value: -3, to: t0)))), 3:34 pm"
        #expect(old.sourceText == "last updated " + stamp)
        #expect(old.islandDetail == "Plus · last updated " + stamp)
        #expect(old.notice == "These are Codex's figures from \(stamp.components(separatedBy: ",")[0]). They update the next time you use Codex.")
        #expect(old.accessibilityValue.hasSuffix(", updated 3 days ago") || old.accessibilityValue.contains(", updated 3 days ago"))
        let yesterday = try section(daysAgo: 1)
        #expect(yesterday.sourceText == "last updated yesterday, 3:34 pm")
        #expect(yesterday.notice?.contains("figures from yesterday.") == true)
        #expect(try #require(Self.section()).notice == nil)
        #expect(try #require(Self.section()).sourceText == "from its logs · 6 min ago")
    }

    @Test func aReadingFromEarlierTodayNamesTheClock() {
        // 90 minutes before t0 can be yesterday when t0 is just after midnight; only assert the format on the same day.
        let taken = t0.addingTimeInterval(-5400)
        guard Self.format.calendar.isDate(taken, inSameDayAs: t0) else { return }
        let reading = CodexReading(windows: Self.reading().windows, planType: "plus", takenAt: taken)
        let section = CodexSection.make(reading: reading, threshold: 80, now: t0, format: Self.format)
        #expect(section?.sourceText == "last updated " + Self.clock(taken))
        #expect(section?.notice == "These are Codex's figures from today, \(Self.clock(taken)). They update the next time you use Codex.")
    }

    @Test func withoutCodexTheItemIsExactlyToday() {
        for style in MenuBarStyle.selectable {
            let plain = StatusItemModel.make(phase: .ok, snapshot: Self.claude(), style: style, choice: nil, threshold: 80, now: t0, format: Self.format)
            #expect(Self.item(style, codex: nil) == plain)
            #expect(Self.item(style, choice: .claudeOnly) == plain)
            #expect(plain.services.isEmpty)
        }
    }

    @Test func codexOnlyNeverShowsClaudeUsageWithoutAReading() {
        let only = Self.item(choice: .codexOnly)
        #expect(only.services.map(\.service) == [.codex])
        #expect(only.services.first?.text == "94%")
        let fallback = Self.item(codex: nil, choice: .codexOnly)
        #expect(fallback.services.map(\.service) == [.codex])
        #expect(fallback.services.first?.text == "–")
        #expect(fallback.ring == nil)
    }

    @Test func claudeKeepsItsStatusWordWhenSignedOut() {
        let model = Self.item(phase: .signedOut, snapshot: nil)
        #expect(model.services.map(\.text) == ["Sign in", "94%"])
    }

    @Test func codexOnlyKeepsClaudesBadge() {
        for (phase, badge) in [(UsagePhase.needsSignIn, StatusItemModel.Badge.signIn), (.dataPaused, .paused), (.sourceRejected, .warning)] {
            let model = Self.item(choice: .codexOnly, phase: phase)
            #expect(model.services.map(\.service) == [.codex])
            #expect(model.badge == badge, "\(phase)")
        }
        #expect(Self.item(choice: .codexOnly).badge == nil)
    }

    @Test func claudeStalePhaseDimsOnlyItsPart() {
        let model = Self.item(phase: .stale(.offline))
        #expect(model.services.map(\.dimmed) == [true, false])
    }

    @Test func spokenValueNamesBothServices() {
        func spoken(_ choice: MenuBarServices, _ codex: CodexSection? = Self.section()) -> String {
            StatusItemModel.accessibilityValue(phase: .ok, snapshot: Self.claude(), choice: nil, threshold: 80, now: t0, codex: codex, servicesChoice: choice)
        }
        #expect(spoken(.claudeAndCodex) == "Claude: W0 3 %; Codex 5-hour 94 %, near limit")
        #expect(spoken(.codexOnly) == "Codex 5-hour 94 %, near limit")
        #expect(spoken(.claudeOnly) == "W0 3 %")
        #expect(spoken(.claudeAndCodex, nil) == "W0 3 %")
    }

    // MARK: island

    @Test func compactIslandHoldsClaudeOnTheLeftAndCodexOnTheRight() throws {
        let compact = Self.island().compact
        let wings = try #require(compact.wings)
        #expect(wings.left.service == .claude && wings.left.value == "3%" && wings.left.tone == .normal)
        #expect(wings.right.service == .codex && wings.right.value == "94%" && wings.right.tone == .warn)
        #expect(wings.right.fraction == 0.94)
        #expect(compact.leftWidth <= NotchMetrics.wing && compact.rightWidth <= NotchMetrics.wing)
        #expect(compact.leftWidth > 50 && compact.rightWidth > 50)
        #expect(compact.glow != nil)                       // Codex is the one near its limit
    }

    @Test func wingsStayInsideTheirBudgetAtTheWidestValues() throws {
        let content = Self.island(codex: Self.section(Self.reading(100, 100)), snapshot: Self.claude([100]))
        let compact = content.compact
        #expect(compact.wings?.left.value == "100%")
        #expect(compact.leftWidth <= NotchMetrics.wing && compact.rightWidth <= NotchMetrics.wing)
        let rect = NotchMetrics.compactHitRect(geometry: NotchMetrics.measure(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
            auxLeft: CGRect(x: 0, y: 950, width: 656, height: 32), auxRight: CGRect(x: 856, y: 950, width: 656, height: 32), menuBarHeight: 32),
            leftContent: compact.leftWidth, rightContent: compact.rightWidth)
        #expect(rect.width <= 200 + 2 * NotchMetrics.wing)
    }

    @Test func glowFollowsWhicheverServiceIsHighest() {
        #expect(Self.island(codex: Self.section(Self.reading(10, 10))).compact.glow == nil)
        let claudeHigh = Self.island(codex: Self.section(Self.reading(10, 10)), snapshot: Self.claude([95]))
        #expect(claudeHigh.compact.glow?.red == true)
        let staleCodex = Self.island(codex: Self.section(Self.reading(99, 10, ageMinutes: 120)))
        #expect(staleCodex.compact.glow == nil)           // stale Codex does not drive it
        #expect(staleCodex.compact.wings?.right.dimmed == false)
    }

    @Test func expandedGroupsAndHeights() throws {
        let content = Self.island()
        let groups = try #require(content.groups)
        #expect(groups.map(\.service) == [.claude, .codex])
        #expect(groups.map(\.title) == ["Claude", "Codex"])
        #expect(groups[0].detail == "Ultra")
        #expect(groups[1].detail == "Plus · from its logs 6 min ago")
        #expect(groups[0].rows.count == 2 && groups[1].rows.map(\.label) == ["5-hour", "Weekly"])
        #expect(groups[1].rows.map(\.valueText) == ["94%", "15%"])
        #expect(groups[1].rows[0].resetText == "Resets " + Self.clock(t0.addingTimeInterval(3 * 3600)))
        #expect(groups[1].rows[0].status == .near)
        let plain = Self.island(codex: nil)
        #expect(plain.groups == nil)
        #expect(content.expandedHeight == plain.expandedHeight + 2 * 26 + 2 * IslandContent.groupHeaderHeight)
        #expect(content.expandedHeight == NotchMetrics.expandedHeight(rows: 4) + 48)
    }

    @Test func theVerdictNamesCodexWhenItIsTheNearestToItsLimit() throws {
        let near = Self.island()
        #expect(near.verdict == IslandContent.Verdict(text: "Codex near limit", tone: .warn))
        #expect(near.expandedHeader.value == nil)
        let limit = Self.island(codex: Self.section(Self.reading(100, 20)))
        #expect(limit.verdict?.tone == .crit)
        #expect(limit.verdict?.text == "Codex limit · back \(Self.clock(t0.addingTimeInterval(3 * 3600)))")
    }

    @Test func theVerdictStaysClaudesWhenCodexIsQuietStaleOrBehind() {
        let plain = Self.island(codex: nil).verdict
        #expect(Self.island(codex: Self.section(Self.reading(40, 10))).verdict == plain)         // Codex below the threshold
        #expect(Self.island(codex: Self.section(Self.reading(94, 10, ageMinutes: 120))).verdict == plain)   // stale
        let claudeNearer = Self.island(codex: Self.section(Self.reading(85, 10)), snapshot: Self.claude([95]))
        #expect(claudeNearer.verdict?.text == "Near limit")                                      // Claude is nearer
    }

    /// Codex never waits for Claude: with Claude signed out, errored or empty, its wing and group still show.
    @Test func codexShowsEvenWhenClaudeHasNoReading() throws {
        func make(_ phase: UsagePhase, _ snapshot: UsageSnapshot? = nil) -> IslandContent {
            IslandContent.make(phase: phase, snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format, codex: Self.section())
        }
        let signedOut = make(.signedOut)
        let wings = try #require(signedOut.compact.wings)
        #expect(wings.left.service == .claude && wings.left.value == "Sign in" && wings.left.fraction == nil && wings.left.isWord)
        #expect(wings.right.service == .codex && wings.right.value == "94%")
        #expect(signedOut.groups?.map(\.service) == [.claude, .codex])
        #expect(signedOut.groups?.first?.button?.title == "Sign in" && signedOut.groups?.first?.rows.isEmpty == true)
        #expect(signedOut.groups?.last?.rows.count == 2)
        #expect(signedOut.verdict?.text == "Codex near limit")
        #expect(signedOut.compact.glow != nil)                      // Codex drives it
        #expect(signedOut.expandedHeight > 100)
        // Loading, errored and no-data phases get the same form.
        for phase in [UsagePhase.loading, .needsSignIn, .disconnected, .claudeCodeMissing, .sourceRejected] {
            #expect(make(phase).compact.wings?.right.service == .codex, "\(phase)")
        }
        let loading = try #require(make(.loading).compact.wings)
        #expect(loading.left.value == "···")
        // Every wing fits: the estimate (already scaled) plus padding stays inside 84 pt.
        for content in [signedOut, make(.loading), make(.needsSignIn)] {
            #expect(content.compact.estimatedLeft + 12 <= NotchMetrics.wing && content.compact.estimatedRight + 12 <= NotchMetrics.wing)
        }
        // No Codex: exactly today's island.
        #expect(IslandContent.make(phase: .signedOut, snapshot: nil, choice: nil, threshold: 80, now: t0, format: Self.format).compact.wings == nil)
    }

    @Test func claudesCreditsWingStaysOnTheLeftBesideCodex() throws {
        let snapshot = try CreditsStatusTests.snap("on_credits")
        let credits = try CreditsStatusTests.status()
        let content = IslandContent.make(phase: .ok, snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format,
                                         credits: credits, codex: Self.section())
        let wings = try #require(content.compact.wings)
        #expect(wings.left.service == .claude && wings.left.value == "$91" && wings.left.ringTone == .credit && wings.left.fraction == 0.9125)
        #expect(wings.right.service == .codex && wings.right.value == "94%")
        #expect(content.groups?.map(\.service) == [.claude, .codex])
        // The spent limit does not keep the glow lit: only Codex (94 %) does.
        let quiet = IslandContent.make(phase: .ok, snapshot: snapshot, choice: nil, threshold: 80, now: t0, format: Self.format,
                                       credits: credits, codex: Self.section(Self.reading(10, 10)))
        #expect(quiet.compact.glow == nil)
    }

    /// Measured with the real faces: "Claude 100%" is about 94 pt of drawing; the wing scales it to fit instead of overflowing.
    @Test func wingsScaleToFitInsteadOfOverflowing() throws {
        let widest = Self.island(codex: Self.section(Self.reading(100, 100)), snapshot: Self.claude([100]))
        let wings = try #require(widest.compact.wings)
        for wing in [wings.left, wings.right] {
            #expect(wing.naturalWidth * wing.scale + 12 <= NotchMetrics.wing + 0.001)
            #expect(wing.scale >= 0.7 && wing.scale < 1)
        }
        #expect(widest.compact.estimatedLeft + 12 <= NotchMetrics.wing && widest.compact.estimatedRight + 12 <= NotchMetrics.wing)
        // "Claude 3%" is already about 80 pt of drawing: it shrinks a little, never below 0.85.
        let calm = try #require(Self.island().compact.wings)
        #expect(calm.left.scale > 0.85 && calm.left.naturalWidth * calm.left.scale + 12 <= NotchMetrics.wing + 0.001)
        // "Codex 100%" and "Claude 100%" are the two budgets the mockup names.
        #expect(wings.left.value == "100%" && wings.right.value == "100%")
    }

    @Test func withoutCodexTheIslandIsExactlyToday() {
        let plain = IslandContent.make(phase: .ok, snapshot: Self.claude(), choice: nil, threshold: 80, now: t0, format: Self.format)
        #expect(Self.island(codex: nil) == plain)
        #expect(plain.compact.wings == nil)
    }

    // MARK: settings copy

    @Test func serviceCaptions() {
        #expect(SettingsCopy.claudeServiceCaption(phase: .ok) == .init(text: "Signed in through Claude Code", isGood: true))
        #expect(SettingsCopy.claudeServiceCaption(phase: .signedOut).isGood == false)
        #expect(SettingsCopy.codexServiceCaption(found: true, hasRecent: true, sessionsPath: "~/.codex/sessions")
                == .init(text: "Found on this Mac · reads ~/.codex/sessions", isGood: true))
        #expect(SettingsCopy.codexServiceCaption(found: false, hasRecent: false, sessionsPath: "~/.codex/sessions")
                == .init(text: "Not found on this Mac", isGood: false))
        #expect(SettingsCopy.codexServiceCaption(found: true, hasRecent: false, sessionsPath: "x").isGood == false)
        #expect(MenuBarServices.allCases.map(\.title) == ["Claude and Codex", "Claude only", "Codex only"])
        #expect(MenuBarServices.migrated("nope") == .claudeAndCodex)
    }

    @Test func servicesAreFoundBySearch() {
        #expect(SettingsRegistry.search("codex").map(\.id).contains("general.codex"))
        #expect(SettingsRegistry.search("menu bar shows").map(\.id).contains("general.menuBarServices"))
    }

    @Test func theDemoScenariosCarryAFakeReading() throws {
        let fresh = try #require(DemoScenario.named("claude-and-codex")?.demoCodex)
        let reading = fresh.reading(now: t0)
        #expect(reading.windows.map(\.usedPercent) == [94, 15])
        #expect(reading.takenAt == t0.addingTimeInterval(-6 * 60))
        #expect(reading.isStale(now: t0) == false)
        #expect(try #require(DemoScenario.named("codex-stale")?.demoCodex).reading(now: t0).isStale(now: t0))
        #expect(DemoScenario.named("claude-and-codex")?.snapshotSurfaces.contains(.settings) == true)
        #expect(DemoScenario.named("claude-and-codex")?.planName == "Ultra")
    }
}
