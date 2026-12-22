import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Colour for a live-feed status: green when live, neutral grey when idle (idle is not an error).
private func liveTint(_ status: LiveFeedMonitor.Status) -> Color {
    if case .live = status { return Theme.live }
    return Theme.ink3
}

/// A small status dot; the live one pulses unless Reduce Motion is on (mockup `.live .dot`).
/// The island shows it only while live; the popover pill also uses the grey idle dot.
struct LiveDot: View {
    let status: LiveFeedMonitor.Status
    var size: CGFloat = 6
    @State private var ring = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLive: Bool { if case .live = status { return true } else { return false } }

    var body: some View {
        ZStack {
            if isLive && !reduceMotion {
                Circle().stroke(Theme.live, lineWidth: 1.5)
                    .scaleEffect(ring ? 2.4 : 1).opacity(ring ? 0 : 0.6)
            }
            Circle().fill(liveTint(status))
        }
        .frame(width: size, height: size)
        .onAppear {
            guard isLive, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 2).repeatForever(autoreverses: false)) { ring = true }
        }
        .accessibilityHidden(true)
    }
}

/// Popover footer pill: "Live · 7 s ago" in green; when idle a neutral grey "Claude Code · 12 min ago",
/// or "No live numbers yet" before the first write (mockup `.badge`).
/// The age counts up every second, but only while the popover is on screen.
struct LiveStatusPill: View {
    let monitor: LiveFeedMonitor
    let now: () -> Date
    @State private var visible = false

    var body: some View {
        Group {
            if visible {
                TimelineView(.periodic(from: .now, by: 1)) { _ in pill(at: now()) }
            } else {
                pill(at: now())
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    @ViewBuilder private func pill(at date: Date) -> some View {
        let status = monitor.status(at: date)
        if status != .off {
            let text = Self.text(status, now: date)
            let isLive: Bool = { if case .live = status { return true } else { return false } }()
            HStack(spacing: 6) {
                LiveDot(status: status, size: 7)
                Text(text).font(.system(size: 11, weight: .medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(liveTint(status))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(isLive ? Theme.liveWash : Theme.surface2))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        }
    }

    static func text(_ status: LiveFeedMonitor.Status, now: Date) -> String {
        switch status {
        case .live(let lastAt): return "Live · \(Int(max(0, now.timeIntervalSince(lastAt)))) s ago"
        case .idle(let lastAt?): return "Claude Code · \(idleAge(now.timeIntervalSince(lastAt)))"
        case .idle(nil): return "No live numbers yet"
        case .off: return ""
        }
    }

    /// "42 s ago", "12 min ago", "3h 5m ago", "yesterday" once the feed is more than a day old.
    static func idleAge(_ seconds: TimeInterval) -> String {
        let seconds = max(0, seconds)
        if seconds < 60 { return "\(Int(seconds)) s ago" }
        if seconds < 86_400 { return "\(UsageFormat.duration(seconds)) ago" }
        return seconds < 2 * 86_400 ? "yesterday" : "\(UsageFormat.duration(seconds)) ago"
    }
}

/// The small "live" tag beside a window title whose number came from the live feed.
struct LiveTag: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Theme.live).frame(width: 5, height: 5)
            Text("LIVE").font(Theme.mono(9)).tracking(0.8)
        }
        .foregroundStyle(Theme.live)
        .padding(.horizontal, 6).padding(.vertical, 1.5)
        .background(Capsule().fill(Theme.liveWash))
        .fixedSize()
        .accessibilityLabel("Live")
    }
}

/// Where a number came from, in the words of the mockup sub-line.
enum SourceText {
    static func line(_ source: WindowSource?, next: Date?, format: UsageFormat) -> String? {
        switch source {
        case nil: return nil
        case .liveFeed: return "from Claude Code"
        case .anthropic:
            guard let next else { return "from Anthropic" }
            return "from Anthropic · next \(format.clock(RefreshPane.nearestMinute(next)))"
        }
    }
}

/// What a card or meter needs to say where its numbers came from. Empty when the feed is off.
struct SourceInfo {
    var sources: [String: WindowSource] = [:]
    var nextCheck: Date?
    var format = UsageFormat()
    /// The green LIVE tag only while Claude Code has reported in the last 2 minutes; an older
    /// live-feed number still says "from Claude Code" but is not tagged live.
    var feedIsLive = false

    func isLive(_ window: UsageWindow) -> Bool { feedIsLive && sources[window.id] == .liveFeed }

    func line(_ window: UsageWindow) -> String? {
        SourceText.line(sources[window.id], next: nextCheck, format: format)
    }
}

/// The right-aligned sub-line under a meter.
struct SourceLine: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Theme.ink3).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
