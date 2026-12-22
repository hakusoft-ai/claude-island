import Testing
@testable import TokenMonitorServices

@Suite struct SnapshotPlanTests {
    @Test func everyScenarioMapsToAtLeastOneSurface() {
        for scenario in DemoScenario.all {
            #expect(!scenario.snapshotSurfaces.isEmpty, "\(scenario.id) has no snapshot surface")
        }
    }

    @Test func surfacesFollowTheScenarioSurface() {
        #expect(DemoScenario.named("not-installed")?.snapshotSurfaces.contains(.onboarding) == true)
        #expect(DemoScenario.named("ultra-refresh-page")?.snapshotSurfaces == [.settings])
        #expect(DemoScenario.named("history-empty")?.snapshotSurfaces == [.history])
        #expect(DemoScenario.named("ultra")?.snapshotSurfaces.contains(.popover) == true)
    }

    @Test func liveFeedScenariosRenderPopoverIslandAndRefreshSettings() {
        for id in ["live-feed-live", "live-feed-idle", "live-feed-off"] {
            #expect(DemoScenario.named(id)?.snapshotSurfaces == [.popover, .notchCompact, .settings], "\(id)")
        }
        #expect(DemoScenario.named("live-feed-live")?.demoLiveLimits?.fiveHour?.usedPercent == 41)
        #expect(DemoScenario.named("live-feed-idle")?.demoLiveLimits?.fiveHour?.usedPercent == 41)
        #expect(DemoScenario.named("live-feed-off")?.demoLiveLimits == nil)
    }

    @Test func fileNamePartsAreUnique() {
        let names = SnapshotSurface.allCases.map(\.rawValue)
        #expect(Set(names).count == names.count)
    }
}
