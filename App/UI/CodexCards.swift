import SwiftUI
import TokenMonitorServices

/// Both services share the same layout, but Codex never reads Claude history.
struct CodexSectionView: View {
    let section: CodexSection
    let reading: CodexReading
    let preferences: Preferences
    let now: Date

    var body: some View {
        if let notice = section.notice {
            Label(notice, systemImage: "clock").font(.system(size: 12)).foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 10)).padding(.top, 12)
        }
        UsageDashboard(windows: reading.overviewWindows, samples: [], style: preferences.popoverStyle,
                       context: CardContext(now: now, threshold: preferences.refresh.nearLimitThreshold,
                                            showRemaining: preferences.showRemaining, codex: true, forecasts: !section.isStale,
                                            observedAt: reading.takenAt))
    }
}
