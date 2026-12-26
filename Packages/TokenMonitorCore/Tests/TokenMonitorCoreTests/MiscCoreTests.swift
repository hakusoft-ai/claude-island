import CoreGraphics
import Foundation
import Testing
@testable import TokenMonitorCore

@Suite("BindingWindow")
struct BindingWindowTests {
    static let windows = [
        window(.session, 60, resets: refNow.plus(minutes: 100)),
        window(.weeklyAll, 70, resets: refNow.plus(minutes: 5000)),
        window(.weeklyScoped(model: "fable"), 70, resets: refNow.plus(minutes: 4000)),
    ]

    @Test func autoHighestThenEarliestReset() {
        #expect(BindingWindow.select(from: Self.windows, choice: nil, now: refNow)?.id == "model.fable")
    }

    @Test func chosenWindowWinsAndMissingChoiceFallsBack() {
        #expect(BindingWindow.select(from: Self.windows, choice: "session", now: refNow)?.id == "session")
        #expect(BindingWindow.select(from: Self.windows, choice: "model.opus", now: refNow)?.id == "model.fable")
    }

    @Test func resetWindowsAreSkippedAndEmptyGivesNil() {
        let stale = [window(.session, 99, resets: refNow.plus(minutes: -1)), window(.weeklyAll, 10, resets: nil)]
        #expect(BindingWindow.select(from: stale, choice: nil, now: refNow)?.id == "weekly")
        #expect(BindingWindow.select(from: [], choice: nil, now: refNow) == nil)
    }
}

@Suite("Downsampler")
struct DownsamplerTests {
    static func sample(daysAgo: Double, minute: Double = 0, percent: Double, id: String = "weekly") -> HistorySample {
        HistorySample(ts: refNow.plus(minutes: -daysAgo * 1440 + minute), windowId: id, usedPercent: percent, resetsAt: nil)
    }

    @Test func rawRecentHourlyMaxOlderNinetyDayCap() {
        let recent = (0..<4).map { Self.sample(daysAgo: 1, minute: Double($0) * 15, percent: Double($0)) }
        // 20 days ago, one clock hour, three samples -> one sample with the max
        let older = [10.0, 30.0, 20.0].enumerated().map { Self.sample(daysAgo: 20, minute: Double($0.offset) * 10 - 30, percent: $0.element) }
        let ancient = [Self.sample(daysAgo: 91, percent: 99)]
        let result = Downsampler.compact(recent + older + ancient, now: refNow)
        #expect(result.count == 5)
        #expect(result.first?.usedPercent == 30)
        #expect(!result.contains { $0.usedPercent == 99 })
        #expect(result == result.sorted { $0.ts < $1.ts })
    }

    @Test func windowsAreDownsampledSeparately() {
        let older = [Self.sample(daysAgo: 20, percent: 10, id: "weekly"), Self.sample(daysAgo: 20, percent: 20, id: "model.fable")]
        #expect(Downsampler.compact(older, now: refNow).count == 2)
    }
}

@Suite("NotchMetrics")
struct NotchMetricsTests {
    // name, screen, safeAreaTop, auxLeft width, auxRight width, expected notch width
    static let cases: [(String, CGRect, CGFloat, CGFloat?, CGFloat?, CGFloat)] = [
        ("14in MacBook Pro", CGRect(x: 0, y: 0, width: 1512, height: 982), 32, 662, 662, 188),
        ("16in MacBook Pro", CGRect(x: 0, y: 0, width: 1728, height: 1117), 32, 770, 770, 188),
        ("13in MacBook Air", CGRect(x: 0, y: 0, width: 1470, height: 956), 32, 641, 641, 188),
        ("Notched display left of an external main", CGRect(x: -1512, y: 0, width: 1512, height: 982), 32, 662, 662, 188),
    ]

    @Test(arguments: cases)
    func notchedDisplays(name: String, frame: CGRect, safeTop: CGFloat, left: CGFloat?, right: CGFloat?, width: CGFloat) {
        let auxLeft = left.map { CGRect(x: frame.minX, y: frame.maxY - safeTop, width: $0, height: safeTop) }
        let auxRight = right.map { CGRect(x: frame.maxX - $0, y: frame.maxY - safeTop, width: $0, height: safeTop) }
        let geometry = NotchMetrics.measure(screenFrame: frame, safeAreaTop: safeTop, auxLeft: auxLeft, auxRight: auxRight, menuBarHeight: 37)
        #expect(geometry.hasNotch, "\(name)")
        #expect(geometry.notch.width == width)
        #expect(geometry.notch.midX == frame.midX)
        #expect(geometry.notch.maxY == frame.maxY)
        #expect(geometry.compact.width == width + 2 * NotchMetrics.wing)
        #expect(geometry.canvas.contains(NotchMetrics.expandedRect(geometry: geometry, rows: 6)))
    }

    @Test func externalNoNotchAndHiddenMenuBarGivePill() {
        let external = CGRect(x: 1512, y: 0, width: 3840, height: 2160)
        let geometry = NotchMetrics.measure(screenFrame: external, safeAreaTop: 0, auxLeft: nil, auxRight: nil, menuBarHeight: 25)
        #expect(!geometry.hasNotch)
        #expect(geometry.notch == .zero)
        #expect(geometry.compact.size == NotchMetrics.pillSize)
        #expect(geometry.compact.midX == external.midX)
        #expect(geometry.compact.maxY == external.maxY - 25 - 6)
        let hidden = NotchMetrics.measure(screenFrame: external, safeAreaTop: 0, auxLeft: nil, auxRight: nil, menuBarHeight: 0)
        // D-64: an auto-hiding menu bar reports 0; the pill still sits below where the bar appears.
        #expect(hidden.compact.maxY == external.maxY - NotchMetrics.fallbackMenuBarHeight - 6)
    }

    @Test func expandedHeightGrowsWithRows() {
        #expect(NotchMetrics.expandedHeight(rows: 3) < NotchMetrics.expandedHeight(rows: 6))
        #expect(NotchMetrics.expandedHeight(rows: 0) == NotchMetrics.expandedHeight(rows: 1))
    }
}

@Suite("SettingsRegistry search")
struct SettingsRegistryTests {
    @Test func settingsSectionsEachPopulated() {
        #expect(SettingsSection.allCases.count == 10)
        for term in ["light", "dark", "theme", "system", "rings", "remaining"] {
            #expect(SettingsRegistry.search(term).contains { $0.section == .appearance })
        }
        for section in SettingsSection.allCases {
            #expect(SettingsRegistry.all.contains { $0.section == section }, "\(section) is empty")
        }
        #expect(Set(SettingsRegistry.all.map(\.id)).count == SettingsRegistry.all.count)
    }

    @Test func hitSynonymSectionAndNoResult() {
        #expect(SettingsRegistry.search("launch").map(\.id) == ["general.launchAtLogin"])
        #expect(SettingsRegistry.search("NOTCH").contains { $0.id == "display.island" })   // keyword, any case
        #expect(SettingsRegistry.search("clamshell").map(\.id) == ["display.island"])
        #expect(SettingsRegistry.search("about").contains { $0.id == "about.version" }) // section title
        for (term, id) in [("version", "about.version"), ("website", "about.website"), ("source", "about.source"),
                           ("github", "about.source"), ("github", "about.issue"), ("issue", "about.issue"),
                           ("changelog", "about.releaseNotes")] {
            #expect(SettingsRegistry.search(term).contains { $0.id == id }, "\(term) misses \(id)")
        }
        #expect(SettingsRegistry.search("about").filter { $0.section == .about }.count == 6)
        #expect(SettingsSection.allCases.last == .about)
        #expect(SettingsSection.advanced.title == "Advanced")
        for term in ["privacy", "anonymous", "telemetry", "analytics", "count"] {
            #expect(SettingsRegistry.search(term).contains { $0.id == "general.updateInstallID" }, "\(term) misses the ID switch")
        }
        #expect(SettingsRegistry.search("privacy").contains { $0.id == "about.privacy" })
        #expect(SettingsRegistry.search("zzzz").isEmpty)
        #expect(SettingsRegistry.search("  ").count == SettingsRegistry.all.count)
    }
}

@Suite("Redactor")
struct RedactorTests {
    @Test func stripsTokensEmailsAndUUIDs() {
        let line = #"GET /api/oauth/usage Authorization: Bearer abc.DEF-123 key sk-ant-oat01-XYZ_9 {"accessToken":"t1","refreshToken":"r1"} user a.b@example.com id 0f6a2c1e-1111-4222-8333-944455556666"#
        let out = Redactor.redact(line)
        for secret in ["abc.DEF-123", "oat01-XYZ_9", "\"t1\"", "\"r1\"", "a.b@example.com", "0f6a2c1e"] {
            #expect(!out.contains(secret), "\(secret) leaked")
        }
        #expect(out.contains("/api/oauth/usage"))
    }
}

@Suite("Live status-line feed")
struct LiveLimitsTests {
    static let payload = #"{"cwd":"/x","rate_limits":{"five_hour":{"used_percentage":12.5,"resets_at":1795128360},"seven_day":{"used_percentage":40}}}"#

    @Test func parsesFullPayloadOrSubtree() throws {
        let full = try #require(LiveLimits.parse(Data(Self.payload.utf8), receivedAt: refNow))
        #expect(full.fiveHour?.usedPercent == 12.5)
        #expect(full.fiveHour?.resetsAt == Date(timeIntervalSince1970: 1_795_128_360))
        #expect(full.sevenDay?.resetsAt == nil)
        let subtree = #"{"five_hour":{"used_percentage":3}}"#
        #expect(LiveLimits.parse(Data(subtree.utf8), receivedAt: refNow)?.fiveHour?.usedPercent == 3)
        #expect(LiveLimits.parse(Data(#"{"cwd":"/x"}"#.utf8), receivedAt: refNow) == nil)
    }

    @Test func freshnessIsTwoMinutes() throws {
        let feed = try #require(LiveLimits.parse(Data(Self.payload.utf8), receivedAt: refNow))
        #expect(feed.isFresh(now: refNow.plus(minutes: 1.9)))
        #expect(!feed.isFresh(now: refNow.plus(minutes: 2)))
    }
}

@Suite("JSONSpanEditor: byte-exact status-line install and uninstall")
struct JSONSpanEditorTests {
    static let withStatusLine = """
    {
      "model": "opus",
      "statusLine": {
        "type": "command",
        "command": "~/bin/sl.sh \\"x}\\""
      },
      "hooks": {"a": [1, {"b": "}"}]}
    }

    """
    static let withoutStatusLine = "{\n  \"model\": \"opus\"\n}\n"
    static let wrapper = #"{"type":"command","command":"/feed.sh"}"#

    @Test func replaceThenRestoreIsByteExact() throws {
        let previous = try #require(JSONSpanEditor.valueText(ofKey: "statusLine", in: Self.withStatusLine))
        #expect(previous.hasPrefix("{") && previous.hasSuffix("}"))
        let installed = try #require(JSONSpanEditor.settingValue(ofKey: "statusLine", to: Self.wrapper, in: Self.withStatusLine))
        #expect(installed.inserted == nil)
        #expect(JSONSpanEditor.valueText(ofKey: "statusLine", in: installed.text) == Self.wrapper)
        #expect(installed.text.contains("\"hooks\": {\"a\": [1, {\"b\": \"}\"}]}"))
        let restored = try #require(JSONSpanEditor.settingValue(ofKey: "statusLine", to: previous, in: installed.text))
        #expect(Data(restored.text.utf8) == Data(Self.withStatusLine.utf8))
    }

    @Test func insertThenRemoveIsByteExact() throws {
        let installed = try #require(JSONSpanEditor.settingValue(ofKey: "statusLine", to: Self.wrapper, in: Self.withoutStatusLine))
        let fragment = try #require(installed.inserted)
        #expect((try? JSONSerialization.jsonObject(with: Data(installed.text.utf8))) != nil)
        let removed = installed.text.replacingOccurrences(of: fragment, with: "")
        #expect(Data(removed.utf8) == Data(Self.withoutStatusLine.utf8))
    }

    @Test func emptyObjectInsertStaysValidJSON() throws {
        let installed = try #require(JSONSpanEditor.settingValue(ofKey: "statusLine", to: Self.wrapper, in: "{}"))
        #expect((try? JSONSerialization.jsonObject(with: Data(installed.text.utf8))) != nil)
        #expect(installed.text.replacingOccurrences(of: installed.inserted!, with: "") == "{}")
    }

    @Test func malformedInputIsRefused() {
        #expect(JSONSpanEditor.members(of: "[1]") == nil)
        #expect(JSONSpanEditor.members(of: "{\"a\": ") == nil)
        #expect(JSONSpanEditor.settingValue(ofKey: "statusLine", to: Self.wrapper, in: "not json") == nil)
    }
}

@Suite("Spend")
struct SpendTests {
    @Test func formatsWithAndWithoutLimit() {
        let us = Locale(identifier: "en_US")
        #expect(Spend(usedMinor: 1240, limitMinor: 5000, currency: "usd", exponent: 2).formatted(locale: us) == "$12.40 of $50.00")
        #expect(Spend(usedMinor: 1240, limitMinor: nil, currency: "USD", exponent: 2).formatted(locale: us) == "$12.40")
        #expect(Spend(usedMinor: 1240, limitMinor: 5000, currency: "USD", exponent: 2).usedFraction == 0.248)
        #expect(Spend(usedMinor: 5, limitMinor: 0, currency: "USD", exponent: 2).usedFraction == nil)
    }
}
