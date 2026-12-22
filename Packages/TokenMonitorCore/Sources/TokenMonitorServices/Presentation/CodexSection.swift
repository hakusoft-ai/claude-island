import Foundation
import TokenMonitorCore

/// Which services the menu bar item shows (Settings › General › Services).
public enum MenuBarServices: String, Codable, CaseIterable, Sendable {
    case claudeAndCodex, claudeOnly, codexOnly

    public var title: String {
        switch self {
        case .claudeAndCodex: return "Claude and Codex"
        case .claudeOnly: return "Claude only"
        case .codexOnly: return "Codex only"
        }
    }

    public static func migrated(_ raw: String?) -> MenuBarServices { raw.flatMap(MenuBarServices.init(rawValue:)) ?? .claudeAndCodex }
}

/// The two services the app names. Names and small coloured dots only, never logos.
public enum ServiceKind: String, Equatable, Sendable {
    case claude, codex

    public var name: String { self == .claude ? "Claude" : "Codex" }
}

/// What every surface shows for Codex, built from the newest log reading. Pure: the popover cards, the island rows,
/// the menu bar percent and the spoken value all come from here (mockups/claude-and-codex.html).
public struct CodexSection: Equatable, Sendable {
    public struct Card: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        /// The figure the surfaces count in: used, or what is left with "Show: Remaining". A passed reset uses a placeholder until the next reading.
        public let shownPercent: Double
        public let usedPercent: Double
        public let hasReset: Bool
        public let status: IslandContent.Status
        /// Top right of the popover card: "2:15 pm", "Wed", "in 42 min", "Reset".
        public let resetShort: String
        /// The island's reset column: "Resets 2:15 pm", "Resets Wed 9 am", "Reset".
        public let resetLong: String
        /// "Near limit." / "Limit reached." and the rest of the sentence; nil below the near-limit threshold.
        public let sentence: (bold: String, rest: String)?
        /// When the window opens again, for the island verdict: "2:15 pm" or "Wed 9 am".
        public let backAt: String?

        public var fraction: Double { min(max(usedPercent / 100, 0), 1) }
        public var valueText: String { hasReset ? "–" : UsageFormat.percent(shownPercent) }
        public var number: String { hasReset ? "–" : "\(Int(shownPercent.rounded()))" }

        public static func == (lhs: Card, rhs: Card) -> Bool {
            lhs.id == rhs.id && lhs.title == rhs.title && lhs.shownPercent == rhs.shownPercent && lhs.usedPercent == rhs.usedPercent
                && lhs.hasReset == rhs.hasReset && lhs.status == rhs.status && lhs.resetShort == rhs.resetShort
                && lhs.resetLong == rhs.resetLong && lhs.sentence?.bold == rhs.sentence?.bold
                && lhs.sentence?.rest == rhs.sentence?.rest && lhs.backAt == rhs.backAt
        }
    }

    public let cards: [Card]
    /// The window closest to its limit: what the menu bar and the island wing show.
    public let binding: Card
    public let planBadge: String?
    public let planTitle: String?
    /// Older than 30 minutes. Codex is never dimmed for it (mockups/codex-alerts-age.html, 1A): the age is spelled out instead.
    public let isStale: Bool
    /// "6 min ago".
    public let ageText: String
    /// Menu bar: "45m" / "5h" / "3d" after the number once the reading is old; nil while it is fresh.
    public let ageShort: String?
    /// Popover header: "from its logs · 6 min ago", or "last updated Dec 1, 3:34 pm" once old.
    public let sourceText: String
    /// Popover notice under the header once old: "These are Codex's figures from Dec 1. They update the next time you use Codex."
    public let notice: String?
    /// Island group header: "Plus · from its logs 6 min ago", or "Plus · last updated Dec 1, 3:34 pm" once old.
    public let islandDetail: String
    public let accessibilityValue: String

    /// nil when there is no reading, or it is older than 7 days.
    public static func make(
        reading: CodexReading?, threshold: Double, showRemaining: Bool = false, now: Date, format: UsageFormat = UsageFormat()
    ) -> CodexSection? {
        guard let reading, reading.isUsable(now: now), !reading.windows.isEmpty else { return nil }
        let cards = reading.windows.map { card($0, threshold: threshold, showRemaining: showRemaining, now: now, format: format) }
        // Closest to its limit; a tie goes to the window that resets first.
        let windows = reading.windows
        let bindingIndex = cards.indices.min { lhs, rhs in
            if cards[lhs].hasReset != cards[rhs].hasReset { return !cards[lhs].hasReset }
            if cards[lhs].usedPercent != cards[rhs].usedPercent { return cards[lhs].usedPercent > cards[rhs].usedPercent }
            return (windows[lhs].resetsAt ?? .distantFuture) < (windows[rhs].resetsAt ?? .distantFuture)
        } ?? 0
        let age = reading.age(now: now)
        let ageText = age < 60 ? "just now" : "\(UsageFormat.duration(age)) ago"
        let stale = reading.isStale(now: now)
        let updated = "last updated " + format.updatedStamp(reading.takenAt, now: now)
        let source = stale ? updated : "from its logs " + ageText
        let binding = cards[bindingIndex]
        return CodexSection(
            cards: cards, binding: binding, planBadge: reading.planBadge, planTitle: reading.planTitle,
            isStale: stale, ageText: ageText, ageShort: stale ? UsageFormat.compactAge(age) : nil,
            sourceText: stale ? updated : "from its logs · " + ageText,
            notice: stale ? "These are Codex's figures from \(format.updatedDay(reading.takenAt, now: now)). They update the next time you use Codex." : nil,
            islandDetail: [reading.planTitle, source].compactMap { $0 }.joined(separator: " · "),
            accessibilityValue: spoken(binding, status: binding.status, showRemaining: showRemaining,
                                       updated: stale ? UsageFormat.duration(age) + " ago" : nil))
    }

    static func card(_ window: CodexWindow, threshold: Double, showRemaining: Bool, now: Date, format: UsageFormat) -> Card {
        let reset = window.hasReset(now: now)
        let used = window.effectivePercent(now: now)
        let status: IslandContent.Status = used >= 100 ? .limit : used >= threshold ? .near : .ok
        let at = window.resetsAt.map { format.codexBackAt($0, now: now) }
        var sentence: (bold: String, rest: String)?
        switch status {
        case .limit: sentence = ("Limit reached.", at.map { " Back \($0)." } ?? "")
        case .near: sentence = ("Near limit.", at.map { " Resets \($0)." } ?? "")
        case .ok: sentence = nil
        }
        let resetShort: String, resetLong: String
        if reset {
            (resetShort, resetLong) = ("Reset", "Reset")
        } else if let date = window.resetsAt {
            resetShort = format.codexResetShort(date, now: now)
            resetLong = format.islandResetText(date, now: now)
        } else {
            (resetShort, resetLong) = ("", "")
        }
        return Card(id: window.id, title: window.label, shownPercent: showRemaining ? max(0, 100 - used) : used, usedPercent: used,
                    hasReset: reset, status: status, resetShort: resetShort, resetLong: resetLong,
                    sentence: reset ? nil : sentence, backAt: reset ? nil : window.resetsAt.map { format.codexBackShort($0, now: now) })
    }

    static func spoken(_ card: Card, status: IslandContent.Status, showRemaining: Bool, updated: String?) -> String {
        if card.hasReset { return "Codex \(card.title) reset, waiting for Codex" }
        var text = "Codex \(card.title) \(Int(card.shownPercent.rounded())) %" + (showRemaining ? " remaining" : "")
        if status == .limit { text += ", at limit" } else if status == .near { text += ", near limit" }
        if let updated { text += ", updated \(updated)" }
        return text
    }

    /// The tone the menu bar and island use for this service's figure: the same rule as Claude's (D-21).
    public var tone: StatusItemModel.Tone {
        binding.status == .limit ? .crit : binding.status == .near ? .warn : .normal
    }
}

/// The popover's section headers: `● Claude [ULTRA] … from Anthropic · 1 min ago`.
public enum ServiceHeaderCopy {
    public static func claudeSource(fetchedAt: Date, now: Date) -> String {
        let age = now.timeIntervalSince(fetchedAt)
        return "from Anthropic · " + (age < 60 ? "just now" : "\(UsageFormat.duration(age)) ago")
    }
}

extension UsageFormat {
    /// "2:15 pm" later today, "in 42 min" within the hour, otherwise the weekday: the popover card's reset corner.
    func codexResetShort(_ reset: Date, now: Date) -> String {
        let left = reset.timeIntervalSince(now)
        if left < 3600 { return "in \(Self.duration(left))" }
        return calendar.isDate(reset, inSameDayAs: now) ? clock(reset) : weekday(reset)
    }

    /// "at 2:15 pm" today, "Wed at 9 am" later: completes "Resets …" and "Back …".
    func codexBackAt(_ reset: Date, now: Date) -> String {
        let left = reset.timeIntervalSince(now)
        if left < 3600 { return "in \(Self.duration(left))" }
        return calendar.isDate(reset, inSameDayAs: now) ? "at \(clock(reset))" : "\(weekday(reset)) at \(clock(reset))"
    }

    /// "2:15 pm" / "Wed 9 am" / "in 42 min": the island verdict's "back …".
    func codexBackShort(_ reset: Date, now: Date) -> String {
        let left = reset.timeIntervalSince(now)
        if left < 3600 { return "in \(Self.duration(left))" }
        return calendar.isDate(reset, inSameDayAs: now) ? clock(reset) : "\(weekday(reset)) \(clock(reset))"
    }
}

extension UsageFormat {
    /// "45m", "5h", "3d": minutes under an hour, hours under a day, otherwise days, each rounded down.
    public static func compactAge(_ seconds: TimeInterval) -> String {
        let minutes = Int(min(max(seconds, 0), 1e9) / 60)
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 1440 { return "\(minutes / 60)h" }
        return "\(minutes / 1440)d"
    }

    /// "9:12 am" today, "yesterday, 9:12 am", otherwise "Dec 1, 3:34 pm".
    public func updatedStamp(_ date: Date, now: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return clock(date) }
        if calendar.isDateInYesterday(date, now: now) { return "yesterday, \(clock(date))" }
        return "\(monthDay(date)), \(clock(date))"
    }

    /// "today, 9:12 am", "yesterday", otherwise "Dec 1": completes "figures from …".
    public func updatedDay(_ date: Date, now: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today, \(clock(date))" }
        if calendar.isDateInYesterday(date, now: now) { return "yesterday" }
        return monthDay(date)
    }

    func monthDay(_ date: Date) -> String {
        "\(calendar.shortMonthSymbols[calendar.component(.month, from: date) - 1]) \(calendar.component(.day, from: date))"
    }
}

extension Calendar {
    /// `isDateInYesterday` reads the real clock; this one measures from `now`.
    func isDateInYesterday(_ date: Date, now: Date) -> Bool {
        guard let yesterday = self.date(byAdding: .day, value: -1, to: now) else { return false }
        return isDate(date, inSameDayAs: yesterday)
    }
}
