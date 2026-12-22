import Foundation
import TokenMonitorCore

public enum MenuBarStyle: String, Codable, CaseIterable, Sendable {
    /// `pace` is retired (menubar-redesign.html, 2026-11-20); kept so a saved value still decodes, then migrated.
    case ring, pace, icon, percent, bars, countdown

    /// The styles offered in Settings › Display, live ring first.
    public static let selectable: [MenuBarStyle] = [.ring, .icon, .percent, .bars, .countdown]

    /// A saved style, with the retired Pace style (and anything unreadable) moved to the live ring.
    public static func migrated(_ raw: String?) -> MenuBarStyle {
        guard let raw, let style = MenuBarStyle(rawValue: raw), style != .pace else { return .ring }
        return style
    }
}

/// What the menu bar item shows, for every phase (mockup `statusItem()`; final-plan §7.2 "S").
public struct StatusItemModel: Equatable, Sendable {
    public enum Tone: Sendable { case normal, warn, crit }
    public enum Badge: Sendable { case warning, paused, signIn }

    public var text: String?
    public var tone: Tone = .normal
    public var dimmed = false
    public var badge: Badge?
    public var bars: [Double] = []      // style .bars: one 0...1 per window
    public var showsGlyph = true
    /// The app name beside the mark. Off in every phase today: each one has its own word or reading, and the name
    /// lives in the popover (menubar-short-name.html C). Never set just because a style such as Icon has no text.
    public var showsName = false
    /// Style .ring: the busiest window's fill and the even-pace tick (both 0...1).
    public var ring: Ring?
    /// Style .ring: when the window resets, spelled out: "42 min" / "4 pm" / "Friday" (glance-data.html 2).
    public var detail: String?
    /// Style .ring: which limit the reading is for, "Fable" / "Weekly" / "5-hour" (glance-data.html 2).
    public var limit: String?
    /// Breathing glow around the mark from the threshold to 100 % (near-limit-glow.html, menu bar A); nil below it or when dimmed.
    public var glow: NearLimitGlow?

    public struct Ring: Equatable, Sendable {
        public let fraction: Double
        public let paceFraction: Double?
    }

    /// One service's part of the two-service form: `● Claude 3%  ● Codex 94%` (mockups/claude-and-codex.html, A).
    public struct ServicePart: Equatable, Sendable {
        public let service: ServiceKind
        public var text: String
        public var tone: Tone
        /// Claude's own stale phases. Codex is never dimmed: its old figures carry `age` instead.
        public var dimmed: Bool
        /// Codex only, once its reading is older than 30 minutes: "45m" / "5h" / "3d", drawn after the number.
        public var age: String? = nil
        /// A glow around this service's dot from the near-limit threshold.
        public var glow: NearLimitGlow?

        /// D-21: "Tint at thresholds" off keeps the figure neutral.
        public func tone(tinting: Bool) -> Tone { tinting ? tone : .normal }
    }

    /// Non-empty: the item is the two-service (or Codex-only) form and `style` no longer applies.
    public var services: [ServicePart] = []

    /// `codex` is the Codex section when it is switched on and has a usable reading, else nil: the item is then exactly
    /// the single Claude reading. `servicesChoice` is Settings › "Menu bar shows".
    public static func make(
        phase: UsagePhase, snapshot: UsageSnapshot?, style: MenuBarStyle, choice: String?,
        threshold: Double, now: Date, format: UsageFormat = UsageFormat(),
        hidden: Set<String> = [], showRemaining: Bool = false, credits: CreditsStatus? = nil,
        codex: CodexSection? = nil, servicesChoice: MenuBarServices = .claudeAndCodex
    ) -> StatusItemModel {
        let claude = claudeItem(phase: phase, snapshot: snapshot, style: style, choice: choice, threshold: threshold, now: now,
                                format: format, hidden: hidden, showRemaining: showRemaining, credits: credits)
        if codex == nil, servicesChoice == .codexOnly {
            var waiting = StatusItemModel(text: nil)
            waiting.services = [ServicePart(service: .codex, text: "–", tone: .normal, dimmed: false, glow: nil)]
            return waiting
        }
        guard let codex, servicesChoice != .claudeOnly else { return claude }
        let codexPart = ServicePart(service: .codex, text: codex.binding.valueText, tone: codex.tone, dimmed: false, age: codex.ageShort,
                                    glow: codex.isStale ? nil : NearLimitGlow.make(usedPercent: codex.binding.usedPercent, threshold: threshold))
        if servicesChoice == .codexOnly {
            var model = StatusItemModel(text: nil)
            model.services = [codexPart]
            model.badge = claude.badge           // Claude's warning, sign-in or paused badge still shows
            return model
        }
        var model = claude
        model.services = [claudePart(of: claude, phase: phase, snapshot: snapshot, choice: choice, now: now, hidden: hidden,
                                     showRemaining: showRemaining), codexPart]
        model.dimmed = model.services.allSatisfy(\.dimmed)
        model.glow = nil          // each dot carries its own glow
        return model
    }

    /// Claude's half of the two-service form: its closest-to-limit window as a percent, or its status word ("Sign in", "··").
    private static func claudePart(
        of item: StatusItemModel, phase: UsagePhase, snapshot: UsageSnapshot?, choice: String?, now: Date,
        hidden: Set<String>, showRemaining: Bool
    ) -> ServicePart {
        let setup: [UsagePhase] = [.claudeCodeMissing, .signedOut, .signingIn, .disconnected]
        guard !setup.contains(phase), let snapshot, !snapshot.reportsNoLimits else {
            return ServicePart(service: .claude, text: item.text ?? "··", tone: .normal, dimmed: item.dimmed, glow: nil)
        }
        guard let binding = BindingWindow.select(from: WindowVisibility.visible(snapshot.windows, hidden: hidden), choice: choice, now: now) else {
            return ServicePart(service: .claude, text: "··", tone: .normal, dimmed: item.dimmed, glow: nil)
        }
        let tone: Tone = item.tone
        let used = binding.usedPercent
        return ServicePart(service: .claude, text: UsageFormat.percent(showRemaining ? max(0, 100 - used) : used), tone: tone,
                           dimmed: item.dimmed, glow: item.glow)
    }

    private static func claudeItem(
        phase: UsagePhase, snapshot: UsageSnapshot?, style: MenuBarStyle, choice: String?,
        threshold: Double, now: Date, format: UsageFormat,
        hidden: Set<String>, showRemaining: Bool, credits: CreditsStatus?
    ) -> StatusItemModel {
        switch phase {
        case .claudeCodeMissing: return StatusItemModel(text: "Set up")
        case .signedOut, .signingIn: return StatusItemModel(text: "Sign in")
        case .disconnected: return StatusItemModel(text: "Off", dimmed: true)
        default: break
        }
        guard let snapshot else { return StatusItemModel(text: "··", dimmed: true) }
        if snapshot.reportsNoLimits { return StatusItemModel(text: "–") }
        var model = values(snapshot, style: style, choice: choice, threshold: threshold, now: now, format: format,
                           hidden: hidden, showRemaining: showRemaining)
        switch phase {
        case .stale: model.dimmed = true
        case .dataPaused: model.dimmed = true; model.badge = .paused
        case .needsSignIn: model.badge = .signIn
        case .unrecognizedSchema, .sourceRejected: model.badge = .warning
        default: break
        }
        // extra-credits.html A: while credits are paying, the reading is the credit left, not a limit at 100 %.
        if let credits, credits.isPaying, var paying = onCredits(credits, style: style, now: now, format: format) {
            paying.dimmed = model.dimmed
            paying.badge = model.badge
            return paying
        }
        if !model.dimmed, let binding = BindingWindow.select(from: WindowVisibility.visible(snapshot.windows, hidden: hidden), choice: choice, now: now) {
            model.glow = NearLimitGlow.make(usedPercent: binding.usedPercent, threshold: threshold)
        }
        return model
    }

    static func values(
        _ snapshot: UsageSnapshot, style: MenuBarStyle, choice: String?, threshold: Double, now: Date, format: UsageFormat,
        hidden: Set<String> = [], showRemaining: Bool = false
    ) -> StatusItemModel {
        let shown = WindowVisibility.visible(snapshot.windows, hidden: hidden)    // D-41
        guard let binding = BindingWindow.select(from: shown, choice: choice, now: now) else {
            return StatusItemModel(text: "··")   // every window is mid-reset
        }
        let tone: Tone = binding.usedPercent >= 100 ? .crit : (binding.usedPercent >= threshold ? .warn : .normal)
        switch style {
        case .icon:
            return StatusItemModel(text: nil, tone: tone)
        case .bars:
            return StatusItemModel(text: nil, tone: tone, bars: shown.map { min($0.usedPercent / 100, 1) })
        case .countdown:
            let target = shown.first { $0.kind == .session } ?? binding
            return StatusItemModel(text: target.resetsAt.map { UsageFormat.duration($0.timeIntervalSince(now)) } ?? "–", tone: tone)
        case .ring:
            return ringModel(binding, tone: tone, now: now, format: format, showRemaining: showRemaining)
        case .pace, .percent:
            if binding.usedPercent >= 100, let reset = binding.resetsAt {
                let text = binding.kind == .session ? UsageFormat.duration(reset.timeIntervalSince(now)) : format.weekday(reset)
                return StatusItemModel(text: text, tone: .crit)
            }
            return StatusItemModel(text: UsageFormat.percent(showRemaining ? max(0, 100 - binding.usedPercent) : binding.usedPercent), tone: tone)
        }
    }

    static func ringModel(_ window: UsageWindow, tone: Tone, now: Date, format: UsageFormat, showRemaining: Bool) -> StatusItemModel {
        let atLimit = window.usedPercent >= 100
        let text = atLimit ? "Limit" : UsageFormat.percent(showRemaining ? max(0, 100 - window.usedPercent) : window.usedPercent)
        var model = StatusItemModel(text: text, tone: tone)
        model.ring = Ring(fraction: min(max(window.usedPercent / 100, 0), 1), paceFraction: Pace.info(for: window, now: now)?.elapsedFraction)
        model.limit = limitName(window)
        model.detail = window.resetsAt.map { ringDetail($0, now: now, format: format, atLimit: atLimit) }
        return model
    }

    /// "Credits $91 · out 6:50 pm" for the ring, "$91" for the percent style; the other styles keep showing the limits.
    static func onCredits(_ credits: CreditsStatus, style: MenuBarStyle, now: Date, format: UsageFormat) -> StatusItemModel? {
        let tone: Tone = credits.isLow(now: now) ? .warn : .normal
        switch style {
        case .ring:
            var model = StatusItemModel(text: credits.shortAmount, tone: tone)
            model.ring = Ring(fraction: credits.fraction, paceFraction: nil)
            model.limit = "Credits"
            model.detail = credits.runoutShort(now: now, format: format, fullWeekday: true).map { "out \($0)" }
            return model
        case .pace, .percent:
            return StatusItemModel(text: credits.shortAmount, tone: tone)
        case .icon, .bars, .countdown:
            return nil
        }
    }

    /// Which limit the menu bar reading is for (glance-data.html 2).
    public static func limitName(_ window: UsageWindow) -> String {
        switch window.kind {
        case .session: return "5-hour"
        case .weeklyAll: return "Weekly"
        case .weeklyScoped(let model): return model.capitalized
        case .unknown: return String(window.label.prefix(12))
        }
    }

    /// "42 min" in the last hour, "4 pm" later today, otherwise "Friday"; at the limit "back in 42 min" / "back 4 pm" / "back Friday".
    static func ringDetail(_ reset: Date, now: Date, format: UsageFormat, atLimit: Bool = false) -> String {
        let left = reset.timeIntervalSince(now)
        if left < 3600 {
            let text = "\(UsageFormat.clampedInt(max(left, 0) / 60)) min"
            return atLimit ? "back in \(text)" : text
        }
        let when = format.calendar.isDate(reset, inSameDayAs: now) ? format.clock(reset) : format.fullWeekday(reset)
        return atLimit ? "back \(when)" : when
    }

    /// D-21: "Tint at thresholds" off keeps the whole item neutral (glyph, arrow and percent).
    public func tone(tinting: Bool) -> Tone { tinting ? tone : .normal }

    /// D-48: what VoiceOver reads for the menu-bar item, e.g. "Session 91 %, near limit" / "Sign-in needed".
    public static func accessibilityValue(
        phase: UsagePhase, snapshot: UsageSnapshot?, choice: String?, threshold: Double, now: Date,
        hidden: Set<String> = [], showRemaining: Bool = false, credits: CreditsStatus? = nil,
        codex: CodexSection? = nil, servicesChoice: MenuBarServices = .claudeAndCodex,
        style: MenuBarStyle = .ring, format: UsageFormat = UsageFormat()
    ) -> String {
        if codex == nil, servicesChoice == .codexOnly { return "Codex usage unavailable" }
        // With Codex beside it the Claude half shows its closest limit as a percent, never credits.
        let twoServices = codex != nil && servicesChoice == .claudeAndCodex
        let claude = claudeAccessibilityValue(phase: phase, snapshot: snapshot, choice: choice, threshold: threshold, now: now,
                                              hidden: hidden, showRemaining: showRemaining, credits: twoServices ? nil : credits,
                                              style: style, format: format)
        guard let codex, servicesChoice != .claudeOnly else { return claude }
        return servicesChoice == .codexOnly ? codex.accessibilityValue : "Claude: \(claude); \(codex.accessibilityValue)"
    }

    private static func claudeAccessibilityValue(
        phase: UsagePhase, snapshot: UsageSnapshot?, choice: String?, threshold: Double, now: Date,
        hidden: Set<String>, showRemaining: Bool, credits: CreditsStatus?, style: MenuBarStyle, format: UsageFormat
    ) -> String {
        switch phase {
        case .claudeCodeMissing: return "Claude Code isn't installed"
        case .signedOut, .needsSignIn: return "Sign-in needed"
        case .signingIn: return "Signing in"
        case .disconnected: return "Disconnected"
        default: break
        }
        guard let snapshot else { return "Loading" }
        if snapshot.reportsNoLimits { return "No usage limits reported" }
        // Exactly what `make` shows: the credits reading while paying (also dimmed), only in the styles that swap to it.
        var value: String
        if let credits, credits.isPaying, let shown = onCredits(credits, style: style, now: now, format: format) {
            value = credits.spoken + (shown.detail.map { ", \($0)" } ?? "")
            return value + phaseSuffix(phase)
        }
        guard let binding = BindingWindow.select(from: WindowVisibility.visible(snapshot.windows, hidden: hidden), choice: choice, now: now) else {
            return "Loading"
        }
        let used = binding.usedPercent
        value = showRemaining
            ? "\(binding.label) \(UsageFormat.clampedInt(max(0, 100 - used))) % left"
            : "\(binding.label) \(UsageFormat.clampedInt(used)) %"
        if used >= 100 { value += ", limit reached" } else if used >= threshold { value += ", near limit" }
        return value + phaseSuffix(phase)
    }

    private static func phaseSuffix(_ phase: UsagePhase) -> String {
        switch phase {
        case .stale: return ", out of date"
        case .dataPaused: return ", data paused"
        case .sourceRejected: return ", Anthropic refused the request"
        case .unrecognizedSchema: return ", unrecognized response"
        default: return ""
        }
    }
}
