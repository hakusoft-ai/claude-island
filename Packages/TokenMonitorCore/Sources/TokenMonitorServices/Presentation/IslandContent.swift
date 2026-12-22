import CoreGraphics
import Foundation
import TokenMonitorCore

/// What the Dynamic Island shows for every phase (mockup `function island(ms)`): the compact
/// right-hand word or value, the expanded panel, and the VoiceOver value. Pure, so the copy and
/// the wing-width budget are asserted by tests rather than only by screenshots (D-24, D-25, D-50).
public struct IslandContent: Equatable, Sendable {
    public enum Status: Sendable { case ok, near, limit }
    public enum Tone: Sendable { case normal, muted, warn, crit, accent, good, credit }

    public enum Lead: Equatable, Sendable {
        case mark
        case warning
        case reset(label: String)
        case ring(windowId: String, fraction: Double, label: String)
    }

    public struct Compact: Equatable, Sendable {
        public var lead: Lead
        public var right: String
        /// Words ("Sign in") use the small UI face; values ("91%") the mono face.
        public var rightIsWord: Bool
        public var tone: Tone
        public var status: Status
        public var dimmed: Bool
        public var windowId: String?
        /// Short reset beside the value, "42m" / "4 pm" / "Fri"; nil at the limit (glance-data.html A).
        public var detail: String?
        /// Even-pace tick on the ring, 0...1 (glance-data.html B).
        public var paceFraction: Double?
        /// Dot beside the value: `.good` on pace, `.warn` over pace; nil near or at the limit (they keep the shape glyph, D-53).
        public var paceDot: Tone?
        /// Halo around the island from the threshold to 100 % (near-limit-glow.html A); nil below it or when dimmed.
        public var glow: NearLimitGlow?
        /// The ring's own colour when it differs from the value's (credits: a purple ring beside a neutral amount).
        public var ringTone: Tone?
        /// Estimated drawn width of each side, before any clamping: a test can assert it fits its wing (D-25).
        public var estimatedLeft: CGFloat
        public var estimatedRight: CGFloat
        /// The estimates clamped to one wing. Non-zero means the side has content, which is what the hit area needs (D-26).
        public var leftWidth: CGFloat { min(estimatedLeft, NotchMetrics.wing) }
        public var rightWidth: CGFloat { min(estimatedRight, NotchMetrics.wing) }
        /// Two-service form (mockups/claude-and-codex.html 2): Claude on the left wing, Codex on the right, each `ring + name + value`.
        /// When set, `lead`, `right`, `detail` and `paceDot` are not drawn.
        public var wings: Wings?
    }

    /// One service's side of the collapsed island.
    public struct Wing: Equatable, Sendable {
        public let service: ServiceKind
        public let ringId: String
        /// nil: no ring (Claude's status word, "Sign in", when it has no reading).
        public let fraction: Double?
        public let value: String
        public var tone: Tone
        public var status: Status
        public var dimmed: Bool
        /// The ring's own colour when it differs from the value's (Claude's credits wing: a purple ring beside a neutral amount).
        public var ringTone: Tone? = nil
        /// A status word ("Sign in") in the small UI face, not a mono value.
        public var isWord = false
        /// Shrink-to-fit factor for the whole wing (ring, name, value): 1 when it fits, else what the wing budget allows.
        public var scale: CGFloat = 1
        /// Natural (unscaled) width of ring + name + value.
        public var naturalWidth: CGFloat = 0
    }

    public struct Wings: Equatable, Sendable {
        public let left: Wing
        public let right: Wing
    }

    /// A service's block of the expanded island: `● CLAUDE  Ultra`, then its rows.
    public struct Group: Equatable, Sendable, Identifiable {
        public var id: String { service.rawValue }
        public let service: ServiceKind
        /// "Claude" (drawn upper-case).
        public let title: String
        /// "Ultra" / "Plus · from its logs 6 min ago" / "Plus · last updated Dec 1, 3:34 pm".
        public let detail: String?
        public let rows: [Row]
        public let dimmed: Bool
        /// The service's own action when its header stands in for its panel ("Sign in" while Claude is signed out).
        public var button: Button? = nil
    }

    public struct Button: Equatable, Sendable {
        public let title: String
        public let action: Banner.Action
    }

    public struct Note: Equatable, Sendable {
        public let text: String
        public let tone: Tone
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public let fraction: Double
        public let valueText: String
        public let resetText: String
        public let status: Status
        public let hasReset: Bool
    }

    public enum Panel: Equatable, Sendable {
        case message(title: String, caption: String, button: Button?)
        case fetching(String)
        case rows(note: Note?, rows: [Row])
    }

    public var compact: Compact
    public var panel: Panel
    public var accessibilityValue: String

    /// Top row of the expanded island (island-header.html, variant 1): the app name on the left; on the right a
    /// coloured verdict about the island's window and its value. The compact island keeps its window label.
    public struct Header: Equatable, Sendable {
        public let title: String
        public let verdict: Verdict?
        public let value: String?
    }

    public struct Verdict: Equatable, Sendable {
        public let text: String
        public let tone: Tone
    }

    public struct Forecast: Equatable, Sendable {
        public let text: String
        public let detail: String
    }

    /// Set for the data state only (the window the compact island follows).
    public var verdict: Verdict?

    /// Set when the island's window runs out before its reset: the line under the expanded header.
    public var forecast: Forecast?

    /// The expanded header's value when it should say more than the compact one ("$91.25" beside a compact "$91").
    public var headerValue: String?

    /// Two-service form only: the expanded rows grouped under `Claude` and `Codex` headers. `panel` keeps Claude's rows.
    public var groups: [Group]?

    /// False when the verdict is about the other service, so the header does not pair it with Claude's value.
    public var headerShowsValue = true

    public var expandedHeader: Header {
        Header(title: AppIdentity.name, verdict: verdict,
               value: verdict?.tone == .crit || !headerShowsValue ? nil : (headerValue ?? compact.right))
    }

    /// Limit → "Limit · back 2:28 pm" · near the threshold → "Near limit" · runs out before the reset →
    /// "Over pace" (the run-out time is the forecast line) · otherwise "On pace". Times today read as a clock, later days as a weekday.
    static func verdict(for window: UsageWindow, status: Status, now: Date, format: UsageFormat) -> Verdict {
        func when(_ date: Date) -> String { format.calendar.isDate(date, inSameDayAs: now) ? format.clock(date) : format.weekday(date) }
        switch status {
        case .limit: return Verdict(text: "Limit" + (window.resetsAt.map { " · back \(when($0))" } ?? ""), tone: .crit)
        case .near: return Verdict(text: "Near limit", tone: .warn)
        case .ok:
            if Pace.hint(for: window, now: now)?.runoutAt != nil { return Verdict(text: "Over pace", tone: .warn) }
            return Verdict(text: "On pace", tone: .good)
        }
    }

    /// The run-out sentence under the expanded header; nil unless the window is on course to run out before its reset.
    static func forecast(for window: UsageWindow, status: Status, now: Date, format: UsageFormat) -> Forecast? {
        guard status == .ok, let info = Pace.hint(for: window, now: now), let runout = info.runoutAt else { return nil }
        return Forecast(text: PaceForecast.sentence(for: window, runout: runout, now: now, format: format),
                        detail: PaceForecast.wait(resetsAt: info.resetsAt, runout: runout))
    }

    /// Whole island height when expanded, compact strip included.
    public var expandedHeight: CGFloat {
        switch panel {
        case .message, .fetching: return Self.messageHeight
        case .rows(let note, let rows):
            if rows.isEmpty { return Self.messageHeight }
            let shown = groups.map { $0.reduce(0) { $0 + $1.rows.count } } ?? rows.count
            let headers = CGFloat(groups?.count ?? 0) * Self.groupHeaderHeight
            return NotchMetrics.expandedHeight(rows: shown) + headers + (note == nil ? 0 : Self.noteHeight) + (forecast == nil ? 0 : Self.noteHeight)
        }
    }

    static let messageHeight: CGFloat = 100
    static let noteHeight: CGFloat = 24
    /// A group header line: `● CLAUDE  Ultra`.
    public static let groupHeaderHeight: CGFloat = 24

    // MARK: make

    public static func make(
        phase: UsagePhase, snapshot: UsageSnapshot?, notice: StoreEvent? = nil, choice: String?, hidden: Set<String> = [],
        showRemaining: Bool = false, threshold: Double, now: Date, format: UsageFormat = UsageFormat(), credits: CreditsStatus? = nil,
        codex: CodexSection? = nil, liveDot: Bool = false
    ) -> IslandContent {
        var base = claudeContent(phase: phase, snapshot: snapshot, notice: notice, choice: choice, hidden: hidden, showRemaining: showRemaining,
                                 threshold: threshold, now: now, format: format, credits: credits)
        // The live dot (6 pt + 5 pt gap) sits before the ring while a Claude Code session streams.
        if liveDot, case .ring = base.compact.lead { base.compact.estimatedLeft += liveDotWidth }
        guard let codex else { return base }
        return withCodex(base, snapshot: snapshot, codex: codex, showRemaining: showRemaining, threshold: threshold)
    }

    /// Claude's island on its own: every phase, with the credits swap. `make` puts Codex beside it.
    private static func claudeContent(
        phase: UsagePhase, snapshot: UsageSnapshot?, notice: StoreEvent?, choice: String?, hidden: Set<String>,
        showRemaining: Bool, threshold: Double, now: Date, format: UsageFormat, credits: CreditsStatus?
    ) -> IslandContent {
        switch phase {
        case .claudeCodeMissing:
            return setup("Set up", "Claude Code isn’t installed", "Usage is read through Claude Code.", Button(title: "Install", action: .install))
        case .signedOut, .signingIn:
            return setup("Sign in", "Not signed in", "Connect your Claude account to see usage here.", Button(title: "Sign in", action: .signIn))
        case .disconnected:
            return setup("Off", "Disconnected", "Claude Code is still signed in on this Mac.", Button(title: "Reconnect", action: .reconnect))
        case .needsSignIn:
            let age = snapshot.map { "Last figures are \(UsageFormat.duration(now.timeIntervalSince($0.fetchedAt))) old. " } ?? ""
            return attention("Re-auth", "Sign-in needed", age + "Sign in again to resume.", Button(title: "Re-authenticate", action: .signIn))
        case .sourceRejected:
            let kept = snapshot == nil ? "" : "Showing the last good figures. "
            return attention("Refused", "Anthropic refused this request", kept + "Signing in again won’t help.", nil)
        default: break
        }
        guard let snapshot else {
            return noSnapshot(phase: phase, format: format)
        }
        if snapshot.reportsNoLimits {
            return IslandContent(
                compact: compact(.mark, "–", word: false, tone: .muted),
                panel: .message(title: "No usage limits reported", caption: "Your account reports no limits. This is not 0%.", button: nil),
                accessibilityValue: "No usage limits reported")
        }
        var content = data(phase: phase, snapshot: snapshot, notice: notice, choice: choice, hidden: hidden, showRemaining: showRemaining,
                           threshold: threshold, now: now, format: format)
        if let credits, credits.isPaying, case .rows(let note, let rows) = content.panel, !rows.isEmpty, content.verdict != nil {
            content = onCredits(content, note: note, rows: rows, credits: credits, now: now, format: format)
        }
        return content
    }

    // MARK: two services (mockups/claude-and-codex.html 2)

    /// Claude on the left wing, Codex on the right, the expanded rows grouped under a header each. Claude's wing is its
    /// closest limit as a percent, the credit it is spending, or its status word when it has no reading ("Sign in"); the
    /// Codex wing never waits for Claude. The glow follows whichever service is closest to its limit.
    private static func withCodex(
        _ base: IslandContent, snapshot: UsageSnapshot?, codex: CodexSection, showRemaining: Bool, threshold: Double
    ) -> IslandContent {
        var content = base
        let isData = base.verdict != nil
        let claude = claudeWing(of: base, snapshot: snapshot, showRemaining: showRemaining, threshold: threshold)
        let right = wing(Wing(service: .codex, ringId: codex.binding.id, fraction: codex.binding.hasReset ? nil : codex.binding.fraction,
                              value: codex.binding.valueText,
                              tone: tone(codex.binding.status), status: codex.binding.status, dimmed: false))
        content.compact.wings = Wings(left: claude.wing, right: right)
        content.compact.estimatedLeft = claude.wing.naturalWidth * claude.wing.scale
        content.compact.estimatedRight = right.naturalWidth * right.scale
        let hottest = [claude.wing.dimmed ? nil : claude.used, codex.isStale ? nil : codex.binding.usedPercent].compactMap { $0 }.max()
        content.compact.glow = hottest.flatMap { NearLimitGlow.make(usedPercent: $0, threshold: threshold) }

        let codexRows = codex.cards.map {
            Row(id: $0.id, label: $0.title, fraction: $0.fraction, valueText: $0.valueText, resetText: $0.resetLong,
                status: $0.status, hasReset: $0.hasReset)
        }
        var claudeRows: [Row] = []
        var claudeDetail = snapshot?.plan?.label
        var claudeButton: Button?
        switch base.panel {
        case .rows(_, let rows): claudeRows = rows
        case .message(let title, _, let button): claudeDetail = title; claudeButton = button
        case .fetching(let text): claudeDetail = text
        }
        if case .rows(let note, let rows) = base.panel, !rows.isEmpty {
            content.panel = .rows(note: note, rows: rows)
        } else {
            // Claude has no rows to show: the panel is Codex's, under Claude's own header with its action.
            content.panel = .rows(note: nil, rows: codexRows)
        }
        content.groups = [
            Group(service: .claude, title: "Claude", detail: claudeDetail, rows: claudeRows, dimmed: false, button: claudeButton),
            Group(service: .codex, title: "Codex", detail: codex.islandDetail, rows: codexRows, dimmed: false),
        ]

        // The verdict is about the service nearest its limit, and says so when that is Codex.
        let claudeUsed = isData ? (claude.used ?? 0) : 0
        if !codex.isStale, codex.binding.status != .ok, codex.binding.usedPercent > claudeUsed || !isData {
            if codex.binding.status == .limit {
                content.verdict = Verdict(text: "Codex limit" + (codex.binding.backAt.map { " · back \($0)" } ?? ""), tone: .crit)
            } else {
                content.verdict = Verdict(text: "Codex near limit", tone: .warn)
            }
            content.forecast = nil
            content.headerShowsValue = false
        } else if !isData {
            content.headerShowsValue = false
        }
        content.accessibilityValue = base.accessibilityValue + "; " + codex.accessibilityValue
        return content
    }

    /// Claude's wing, and the percent that feeds the glow (nil when Claude shows no limit: credits, a status word).
    private static func claudeWing(
        of base: IslandContent, snapshot: UsageSnapshot?, showRemaining: Bool, threshold: Double
    ) -> (wing: Wing, used: Double?) {
        let dimmed = base.compact.dimmed
        if case .ring(let ringId, let fraction, _) = base.compact.lead {
            if ringId == creditsRowId {
                // Paying with credits: the credit left in a purple ring (the limit is spent, so it does not drive the glow).
                var wing = Wing(service: .claude, ringId: ringId, fraction: fraction, value: base.compact.right, tone: base.compact.tone,
                                status: .ok, dimmed: dimmed)
                wing.ringTone = base.compact.ringTone
                return (Self.wing(wing), nil)
            }
            if let window = base.compact.windowId.flatMap({ snapshot?.window(id: $0) }) {
                let status = status(of: window, threshold: threshold)
                let value = UsageFormat.percent(showRemaining ? max(0, 100 - window.usedPercent) : window.usedPercent)
                return (Self.wing(Wing(service: .claude, ringId: ringId, fraction: fraction, value: value, tone: tone(status),
                                       status: status, dimmed: dimmed)), window.usedPercent)
            }
        }
        // No reading: the word the menu bar shows ("Sign in", "Set up", "···"), no ring.
        var word = Wing(service: .claude, ringId: "", fraction: nil, value: base.compact.right, tone: base.compact.tone,
                        status: base.compact.status, dimmed: dimmed)
        word.isWord = base.compact.rightIsWord
        return (Self.wing(word), nil)
    }

    private static func tone(_ status: Status) -> Tone { status == .limit ? .crit : status == .near ? .warn : .normal }

    /// What one wing may draw: the 84 pt wing less the 12 pt padding on its outer edge.
    static let wingBudget: CGFloat = NotchMetrics.wing - 12
    /// Measured with the real faces (Martian Mono 12 advances 8.4 pt; the 10.5 pt medium names run 6.0 to 6.5 pt a letter).
    private static let wingGap: CGFloat = 4, wingRing: CGFloat = 16, wingNameWidth: CGFloat = 6.6, wingValueWidth: CGFloat = 8.4

    /// Fills in a wing's natural width and the scale that makes ring, name and value fit the wing budget. "Claude 100%" is
    /// about 94 pt of drawing, so it shrinks to roughly 0.77; the drawn width and the estimate are then the same number.
    private static func wing(_ wing: Wing) -> Wing {
        var wing = wing
        let ring = wing.fraction == nil ? 0 : wingRing + wingGap
        let value = CGFloat(wing.value.count) * (wing.isWord ? wordWidth : wingValueWidth)
        wing.naturalWidth = ring + CGFloat(wing.service.name.count) * wingNameWidth + wingGap + value
        wing.scale = min(1, wingBudget / wing.naturalWidth)
        return wing
    }

    /// A limit is at 100 % and credits are paying (extra-credits.html, variant A): the island switches from the
    /// spent percentage to the credit that is left and when it runs out. The limits stay as rows underneath.
    private static func onCredits(_ base: IslandContent, note: Note?, rows: [Row], credits: CreditsStatus, now: Date, format: UsageFormat) -> IslandContent {
        var view = compact(.ring(windowId: creditsRowId, fraction: credits.fraction, label: "Credits"), credits.shortAmount,
                           word: false, tone: credits.isLow(now: now) ? .warn : .normal)
        view.ringTone = credits.isLow(now: now) ? nil : .credit
        view.dimmed = base.compact.dimmed
        view.windowId = base.compact.windowId
        view.detail = credits.runoutShort(now: now, format: format)
        view.estimatedRight += detailWidth(view.detail)
        let row = Row(id: creditsRowId, label: "Credits", fraction: credits.fraction, valueText: credits.amount,
                      resetText: credits.islandRowDetail, status: .ok, hasReset: false)
        var content = IslandContent(compact: view, panel: .rows(note: note, rows: [row] + rows), accessibilityValue: credits.spoken)
        content.verdict = Verdict(text: "On credits", tone: .credit)
        content.headerValue = credits.amount
        content.forecast = credits.islandForecast(now: now, format: format)
        return content
    }

    /// Row and ring id for the credit balance; `Theme.series` gives it its own colour.
    public static let creditsRowId = "credits"

    // MARK: states

    private static func setup(_ word: String, _ title: String, _ caption: String, _ button: Button) -> IslandContent {
        IslandContent(compact: compact(.mark, word, word: true, tone: .muted),
                      panel: .message(title: title, caption: caption, button: button), accessibilityValue: title)
    }

    private static func attention(_ word: String, _ title: String, _ caption: String, _ button: Button?) -> IslandContent {
        IslandContent(compact: compact(.warning, word, word: true, tone: .warn, status: .near),
                      panel: .message(title: title, caption: caption, button: button), accessibilityValue: title)
    }

    private static func noSnapshot(phase: UsagePhase, format: UsageFormat) -> IslandContent {
        var note: Note?
        switch phase {
        case .throttled(let until): note = Note(text: "Next update \(format.clock(until))", tone: .muted)
        case .dataPaused: note = Note(text: "Data paused — open Claude Code or sign in again", tone: .warn)
        case .unrecognizedSchema: note = Note(text: "Unrecognized response · showing last data", tone: .warn)
        case .stale: note = Note(text: "Offline", tone: .muted)
        default: break
        }
        let panel: Panel = note.map { Panel.rows(note: $0, rows: []) } ?? .fetching("Fetching usage from Anthropic…")
        return IslandContent(compact: compact(.mark, "···", word: false, tone: .muted), panel: panel,
                             accessibilityValue: note?.text ?? "Fetching usage")
    }

    private static func data(
        phase: UsagePhase, snapshot: UsageSnapshot, notice: StoreEvent?, choice: String?, hidden: Set<String>,
        showRemaining: Bool, threshold: Double, now: Date, format: UsageFormat
    ) -> IslandContent {
        let visible = snapshot.windows.filter { !hidden.contains($0.id) }
        let dim = phase.dimsValues
        guard !visible.isEmpty else {
            return IslandContent(
                compact: compact(.mark, "–", word: false, tone: .muted),
                panel: .message(title: "No windows shown", caption: "Turn windows on in Settings › General.", button: nil),
                accessibilityValue: "No windows shown")
        }
        let note = self.note(phase: phase, notice: notice, snapshot: snapshot, now: now, format: format)
        let rows = visible.map { row($0, showRemaining: showRemaining, threshold: threshold, now: now, format: format) }
        let panel = Panel.rows(note: note, rows: rows)
        guard let window = BindingWindow.select(from: visible, choice: choice, now: now) else {
            // Every shown window is mid-reset: the mockup's "Reset…" state on the first one.
            let first = visible[0]
            var content = IslandContent(compact: compact(.reset(label: shortLabel(first)), "Reset…", word: true, tone: .accent),
                                        panel: panel, accessibilityValue: "\(spokenName(first)) reset, refreshing")
            content.compact.dimmed = dim
            return content
        }
        let status = status(of: window, threshold: threshold)
        let verdict = verdict(for: window, status: status, now: now, format: format)
        let paceDot: Tone? = status == .ok ? verdict.tone : nil
        let tone: Tone = status == .limit ? .crit : (status == .near || paceDot == .warn) ? .warn : .normal
        let right = rightText(window, showRemaining: showRemaining, now: now, format: format)
        var compactView = compact(.ring(windowId: window.id, fraction: window.usedPercent / 100, label: shortLabel(window)),
                                  right, word: false, tone: tone, status: status)
        compactView.dimmed = dim
        compactView.windowId = window.id
        compactView.paceFraction = Pace.info(for: window, now: now)?.elapsedFraction
        compactView.paceDot = paceDot
        if !dim { compactView.glow = NearLimitGlow.make(usedPercent: window.usedPercent, threshold: threshold) }
        if status != .limit, let reset = window.resetsAt, reset > now {
            let remaining = reset.timeIntervalSince(now)
            compactView.detail = window.kind == .session && remaining >= 3600 && remaining <= UsageWindow.sessionDuration
                ? UsageFormat.duration(remaining) : format.shortResetDetail(reset, now: now)
        }
        compactView.estimatedRight += detailWidth(compactView.detail) + (paceDot == nil ? 0 : dotWidth)
        var content = IslandContent(compact: compactView, panel: panel,
                                    accessibilityValue: spoken(window, showRemaining: showRemaining, status: status, now: now, format: format))
        content.verdict = verdict
        content.forecast = dim ? nil : forecast(for: window, status: status, now: now, format: format)
        return content
    }

    private static func note(phase: UsagePhase, notice: StoreEvent?, snapshot: UsageSnapshot, now: Date, format: UsageFormat) -> Note? {
        let ago = UsageFormat.duration(now.timeIntervalSince(snapshot.fetchedAt))
        switch phase {
        case .dataPaused: return Note(text: "Data paused — open Claude Code or sign in again", tone: .warn)
        case .stale(.offline): return Note(text: "Updated \(ago) ago · Offline", tone: .muted)
        case .stale: return Note(text: "Updated \(ago) ago · Couldn't update", tone: .muted)
        case .throttled(let until): return Note(text: "Next update \(format.clock(until))", tone: .muted)
        case .unrecognizedSchema: return Note(text: "Unrecognized response · showing last data", tone: .warn)
        case .ok, .loading:
            if case .accountChanged(let email) = notice { return Note(text: "Now signed in as \(email ?? "another account")", tone: .muted) }
            return nil
        default: return nil
        }
    }

    private static func row(_ window: UsageWindow, showRemaining: Bool, threshold: Double, now: Date, format: UsageFormat) -> Row {
        let reset = window.hasReset(now: now)
        let shown = showRemaining ? max(0, 100 - window.usedPercent) : window.usedPercent
        let resetText: String
        if let at = window.resetsAt { resetText = at <= now ? "Reset · refreshing" : format.islandResetText(at, now: now) } else { resetText = "" }
        return Row(id: window.id, label: window.label, fraction: window.usedPercent / 100, valueText: reset ? "–" : UsageFormat.percent(shown),
                   resetText: resetText, status: status(of: window, threshold: threshold), hasReset: reset)
    }

    // MARK: pieces

    static func status(of window: UsageWindow, threshold: Double) -> Status {
        window.usedPercent >= 100 ? .limit : window.usedPercent >= threshold ? .near : .ok
    }

    public static func shortLabel(_ window: UsageWindow) -> String {
        switch window.kind {
        case .session: return "5h"
        case .weeklyAll: return "Weekly"
        case .weeklyScoped(let model): return model.capitalized
        case .unknown: return String(window.label.prefix(8))
        }
    }

    /// Compact right side. At the limit: the way back in, kept to a few characters (D-25).
    static func rightText(_ window: UsageWindow, showRemaining: Bool, now: Date, format: UsageFormat) -> String {
        if window.usedPercent >= 100, let reset = window.resetsAt {
            return window.kind == .session ? "in \(UsageFormat.duration(reset.timeIntervalSince(now)))" : format.weekday(reset)
        }
        return UsageFormat.percent(showRemaining ? max(0, 100 - window.usedPercent) : window.usedPercent)
    }

    static func spokenName(_ window: UsageWindow) -> String {
        switch window.kind {
        case .session: return "Session"
        case .weeklyAll: return "Weekly"
        case .weeklyScoped(let model): return "\(model.capitalized) weekly"
        case .unknown: return window.label
        }
    }

    static func spoken(_ window: UsageWindow, showRemaining: Bool, status: Status, now: Date, format: UsageFormat) -> String {
        let shown = showRemaining ? max(0, 100 - window.usedPercent) : window.usedPercent
        var text = "\(spokenName(window)) \(Int(min(max(shown.rounded(), -1e9), 1e9))) %"
        if showRemaining { text += " remaining" }
        if status == .limit { text += ", at limit" } else if status == .near { text += ", near limit" }
        if let reset = format.resetText(window, now: now) { text += ", \(reset)" }
        return text
    }

    // MARK: width budget (D-25, D-26)

    private static let wordWidth: CGFloat = 6.4, valueWidth: CGFloat = 7.4, glyphWidth: CGFloat = 15, dotWidth: CGFloat = 9
    /// The live dot before the ring: 6 pt and a 5 pt gap.
    static let liveDotWidth: CGFloat = 11

    /// "· Fri" beside the value (glance-data.html A).
    private static func detailWidth(_ detail: String?) -> CGFloat {
        detail.map { CGFloat(("· " + $0).count) * 5.5 + 3 } ?? 0
    }

    private static func compact(_ lead: Lead, _ right: String, word: Bool, tone: Tone, status: Status = .ok) -> Compact {
        let left: CGFloat
        switch lead {
        case .mark, .warning: left = 15
        case .reset(let label): left = 17 + 4 + CGFloat(label.count) * 5.5
        case .ring(_, _, let label): left = 16 + 6 + CGFloat(label.count) * 5.5
        }
        let glyph: CGFloat = (status != .ok && lead != .warning) ? glyphWidth : 0
        let rightWidth = CGFloat(right.count) * (word ? wordWidth : valueWidth) + glyph
        return Compact(lead: lead, right: right, rightIsWord: word, tone: tone, status: status, dimmed: false, windowId: nil,
                       estimatedLeft: left, estimatedRight: rightWidth)
    }
}

extension NotchMetrics {
    /// Hit area of the collapsed island on a notched display: the notch plus the whole wing on any side that has content,
    /// so menu-bar items beside an empty side stay hoverable and clickable (D-26). Content sits against the OUTER edge of its
    /// wing, so a partial width measured from the notch would leave the outer part (the ring) outside the area. Without a
    /// notch the whole pill counts. `padding` is kept for callers; the full wing already covers it.
    public static func compactHitRect(geometry: NotchGeometry, leftContent: CGFloat, rightContent: CGFloat, padding: CGFloat = 12) -> CGRect {
        guard geometry.hasNotch else { return geometry.compact }
        let left = leftContent > 0 ? wing : 0, right = rightContent > 0 ? wing : 0
        return CGRect(x: geometry.notch.minX - left, y: geometry.compact.minY, width: geometry.notch.width + left + right,
                      height: geometry.compact.height)
    }

    /// Expanded rect for a given total height (message panels are not row-based).
    public static func expandedRect(geometry: NotchGeometry, height: CGFloat) -> CGRect {
        let top = geometry.hasNotch ? geometry.notch.maxY : geometry.compact.maxY
        return CGRect(x: geometry.compact.midX - expandedWidth / 2, y: top - height, width: expandedWidth, height: height)
    }
}
