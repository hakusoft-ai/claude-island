import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Only the primary window gets a chart. All other limits remain visible,
/// including those with different resets or an unfamiliar window type.
struct UsageDashboard: View {
    let windows: [UsageWindow]
    let samples: [HistorySample]
    let style: Preferences.PopoverStyle
    let context: CardContext

    var body: some View {
        let overview = UsageOverview(windows, now: context.now, forecasts: context.forecasts,
                                     observedAt: context.observedAt, samples: style == .pace ? samples : [])
        VStack(alignment: .leading, spacing: 0) {
            if style == .pace, let lead = overview.lead {
                VStack(alignment: .leading, spacing: 0) { mainWindow(lead, overview: overview) }
                    .padding(.vertical, 18)
                if !overview.others.isEmpty {
                    Rectangle().fill(Theme.line).frame(height: 1)
                    VStack(alignment: .leading, spacing: 0) { secondaryWindows(overview) }
                        .padding(.vertical, 14)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: style == .rings ? "circle.dotted" : "chart.bar.xaxis")
                    Text(context.showRemaining ? "Remaining usage" : "Usage limits")
                }
                .font(.system(size: 15, weight: .semibold)).padding(.top, 18).padding(.bottom, 4)
                ForEach(windows) { window in
                    if window.id != windows.first?.id { Rectangle().fill(Theme.line).frame(height: 1) }
                    WindowMeter(window: window, style: style, context: context, hinted: window.id == overview.hinted)
                }
            }
        }
        .foregroundStyle(Theme.ink)
    }

    private func title(_ window: UsageWindow) -> String {
        switch window.kind {
        case .session: "Session usage"
        case .weeklyAll: "Weekly usage"
        default: window.label
        }
    }

    @ViewBuilder private func mainWindow(_ window: UsageWindow, overview: UsageOverview) -> some View {
        if window.hasReset(now: context.now) {
            WindowMeter(window: window, style: .pace, context: context, hinted: false)
        } else {
            let status = PaceStatus.of(window, hinted: context.forecasts && Pace.hint(for: window, now: context.now, observedAt: context.observedAt) != nil,
                                       threshold: context.threshold)
            HStack(spacing: 8) {
                Image(systemName: window.kind == .session ? "clock" : "calendar").foregroundStyle(Theme.ink2)
                Text(title(window)).font(.system(size: 15, weight: .semibold))
                if context.source.isLive(window) { LiveTag() }
                Spacer()
                if status != .ok || overview.projection != nil { StatusBadge(status: status) }
            }
            .help(context.source.line(window) ?? window.label)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                let amount = UsageFormat.percent(context.displayed(window))
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(String(amount.dropLast())).font(.system(size: 46, weight: .semibold)).tracking(-1.8)
                    Text("%").font(.system(size: 29, weight: .semibold))
                }.foregroundStyle(Theme.ink).monospacedDigit()
                Text(context.showRemaining ? "remaining" : "used")
                Spacer(minLength: 4)
                if let reset = context.reset(window) { Text(reset).monospacedDigit().foregroundStyle(Theme.ink2) }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .font(.system(size: 13)).foregroundStyle(Theme.ink3)
            .padding(.top, 5).padding(.bottom, 12)
            let colour = Theme.status(percent: window.usedPercent, threshold: context.threshold, windowId: window.id)
            if let series = overview.series {
                BurnChart(series: series, format: context.format, colour: colour)
            } else {
                SegmentedMeter(fraction: context.displayed(window) / 100, colour: colour)
            }
            ForecastText(window: window, context: context, projection: overview.projection)
                .padding(.top, 12)
            if let line = context.source.line(window) { SourceLine(text: line).padding(.top, 5) }
        }
    }

    @ViewBuilder private func secondaryWindows(_ overview: UsageOverview) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar").foregroundStyle(Theme.ink2)
            Text(overview.weeklyOnlyRows ? (overview.lead?.kind == .weeklyAll ? "Model limits" : "Weekly limits") : "Other limits")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            if overview.sharedWeeklyReset != nil, let first = overview.others.first, let reset = context.reset(first) {
                Text(reset).font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
        }
        .padding(.bottom, 7)
        ForEach(overview.others) { window in
            WindowMeter(window: window, style: .pace, context: context, hinted: overview.hinted == window.id,
                        sharedReset: overview.sharedWeeklyReset != nil)
        }
    }
}

struct ForecastText: View {
    let window: UsageWindow
    let context: CardContext
    let projection: PaceInfo?

    var body: some View {
        if let message {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: window.usedPercent >= 100 ? "arrow.clockwise" : "chart.line.uptrend.xyaxis")
                    .foregroundStyle(message.tint)
                    .accessibilityHidden(true)
                message.text.foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 16))
        }
    }

    private var message: (text: Text, tint: Color)? {
        if window.usedPercent >= 100 {
            if context.creditsPaying { return (Text("Limit reached. Extra usage is drawing on credits."), Theme.crit) }
            if let date = window.resetsAt {
                return (Text("Limit reached. Available again \(context.format.when(date, now: context.now))."), Theme.crit)
            }
            return (Text("Limit reached."), Theme.crit)
        }
        guard context.forecasts else { return nil }
        if let info = Pace.hint(for: window, now: context.now, observedAt: context.observedAt), let date = info.runoutAt {
            let parts = PaceForecast.cardParts(resetsAt: info.resetsAt, runout: date, now: context.now, format: context.format)
            // Wrap before the deadline so a time never separates from its day or am/pm.
            let deadline = Text(parts.deadline.replacingOccurrences(of: " ", with: "\u{00A0}"))
                .bold().foregroundStyle(Theme.warnText)
            return (Text("\(parts.intro)\(deadline)\(parts.detail)"), Theme.warnText)
        }
        guard let projection else { return nil }
        let remaining = UsageFormat.percent(max(0, 100 - projection.projectedAtReset))
        let balance = Text("\(remaining) left").bold().foregroundStyle(Theme.signal)
        return (Text("At this pace, you’ll have \(balance) at reset."), Theme.signal)
    }
}
