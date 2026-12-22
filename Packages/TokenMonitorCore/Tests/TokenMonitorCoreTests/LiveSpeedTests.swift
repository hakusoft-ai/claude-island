import Testing
@testable import TokenMonitorCore

@Suite("LiveSpeed presets")
struct LiveSpeedTests {
    @Test func defaultIsThirtySeconds() {
        #expect(LiveSpeed.default == .balanced)
        #expect(LiveSpeed.default.interval == 30)
    }

    @Test func mappingMatchesTheApprovedMockup() {
        let rows = LiveSpeed.allCases.map { ($0.figure, $0.name, $0.interval, $0.activityBars) }
        #expect(rows.map(\.0) == ["10 s", "30 s", "1 min", "5 min", "10 min"])
        #expect(rows.map(\.1) == ["Real-time", "Balanced", "Relaxed", "Calm", "Minimal"])
        #expect(rows.map(\.2) == [10, 30, 60, 300, 600])
        #expect(rows.map(\.3) == [7, 5, 4, 2, 1])
    }

    @Test func rawValuesPersistAndToleranceIsTenPercent() {
        #expect(LiveSpeed(rawValue: "5m") == .calm)
        #expect(LiveSpeed(rawValue: "bogus") == nil)
        #expect(LiveSpeed.realtime.tolerance == 1)
        #expect(LiveSpeed.minimal.tolerance == 60)
    }

    @Test func registryFindsTheSpeedSetting() {
        for word in ["live", "speed", "real-time", "seconds"] {
            #expect(SettingsRegistry.search(word).contains { $0.id == "refresh.liveSpeed" }, "\(word)")
        }
    }
}
