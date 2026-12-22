import Foundation
import TokenMonitorCore

/// Extra-usage credit as every surface reads it (mockup extra-credits.html, variant A): whether credits are
/// paying right now, how much is left, and when they run out at the current spend rate. Pure, so the copy is
/// asserted by tests.
public struct CreditsStatus: Equatable, Sendable {
    public enum State: Sendable {
        /// Credits are held but every limit still has room, so nothing draws on them.
        case idle
        /// A limit is at 100 % and credits are covering the work.
        case paying
        /// A limit is at 100 % and the balance is gone.
        case usedUp
        /// A limit is at 100 % but extra usage hit its monthly cap, so credits cannot pay.
        case capped
    }

    public let balance: CreditBalance
    public let state: State
    /// Spend rate and run-out, only while paying and only once there is enough evidence of spending.
    public let forecast: CreditForecast?
    /// The limit the credits are standing in for: the at-limit window that resets last.
    public let limit: UsageWindow?
    /// Why `forecast` is nil while paying: too little data, or spending has stopped.
    public let evaluation: CreditForecast.Evaluation?
    /// Extra usage is switched off (no spend block), so credits are never drawn on.
    public let extraUsageOff: Bool
    let locale: Locale

    init(balance: CreditBalance, state: State, forecast: CreditForecast?, limit: UsageWindow?, locale: Locale,
         evaluation: CreditForecast.Evaluation? = nil, extraUsageOff: Bool = false) {
        self.balance = balance
        self.state = state
        self.forecast = forecast
        self.limit = limit
        self.locale = locale
        self.evaluation = evaluation
        self.extraUsageOff = extraUsageOff
    }

    public static func make(snapshot: UsageSnapshot?, samples: [CreditSample], now: Date, locale: Locale = .current) -> CreditsStatus? {
        guard let snapshot, let balance = snapshot.credits else { return nil }
        if balance.isEmpty, (balance.grantedMinor ?? 0) <= 0 { return nil }   // never bought any: nothing to show
        // Extra usage switched off: credits are held but never drawn on.
        guard let spend = snapshot.spend else {
            return CreditsStatus(balance: balance, state: .idle, forecast: nil, limit: nil, locale: locale, extraUsageOff: true)
        }
        // Only the session and the all-models weekly limit hand over to credits; a model-scoped weekly limit does not.
        let blocked = snapshot.windows.filter {
            $0.usedPercent >= 100 && !$0.hasReset(now: now) && Self.handsOverToCredits($0.kind)
        }
        guard let limit = blocked.max(by: { ($0.resetsAt ?? .distantPast) < ($1.resetsAt ?? .distantPast) }) else {
            return CreditsStatus(balance: balance, state: .idle, forecast: nil, limit: nil, locale: locale)
        }
        if let cap = spend.limitMinor, spend.usedMinor >= cap {
            return CreditsStatus(balance: balance, state: .capped, forecast: nil, limit: limit, locale: locale)
        }
        if balance.isEmpty { return CreditsStatus(balance: balance, state: .usedUp, forecast: nil, limit: limit, locale: locale) }
        // The balance is per organization: another organization's readings are a different series.
        let series = samples.filter { $0.org == nil || balance.organizationId == nil || $0.org == balance.organizationId }
        let evaluation = CreditForecast.evaluate(samples: series, remainingMinor: balance.remainingMinor,
                                                 readAt: snapshot.creditsReadTime, now: now)
        var forecast: CreditForecast?
        if case .forecast(let found) = evaluation { forecast = found }
        return CreditsStatus(balance: balance, state: .paying, forecast: forecast, limit: limit, locale: locale, evaluation: evaluation)
    }

    private static func handsOverToCredits(_ kind: WindowKind) -> Bool {
        switch kind {
        case .session, .weeklyAll: return true
        case .weeklyScoped, .unknown: return false
        }
    }

    public var isPaying: Bool { state == .paying }

    /// The run-out, when it comes before the limit lifts. nil when credits outlast the reset or the rate is unknown.
    public var runoutBeforeReset: Date? {
        guard let forecast else { return nil }
        if let reset = limit?.resetsAt, forecast.runoutAt >= reset { return nil }
        return forecast.runoutAt
    }

    /// The run-out for a glance: "42 min" inside the hour, a clock time only when it is still today ("12:37 am"),
    /// else the day. `fullWeekday` is the menu bar, which has room: "tomorrow 11 am", then "Sunday". The island wing
    /// does not, so it gets the short weekday ("Sat") for anything not today.
    public func runoutShort(now: Date, format: UsageFormat, fullWeekday: Bool = false) -> String? {
        guard let runout = runoutBeforeReset else { return nil }
        let left = runout.timeIntervalSince(now)
        if left < 3600 { return "\(UsageFormat.clampedInt(max(left, 0) / 60)) min" }
        if format.calendar.isDate(runout, inSameDayAs: now) { return format.clock(runout) }
        guard fullWeekday else { return format.weekday(runout) }
        if let tomorrow = format.calendar.date(byAdding: .day, value: 1, to: now),
           format.calendar.isDate(runout, inSameDayAs: tomorrow) { return "tomorrow \(format.clock(runout))" }
        return format.fullWeekday(runout)
    }

    /// Paying, and the balance covers the time left until the limit lifts.
    public var lastsUntilReset: Bool {
        guard let forecast, let reset = limit?.resetsAt else { return false }
        return forecast.runoutAt >= reset
    }

    /// Under a tenth of the credit left, or under an hour at the current rate.
    public func isLow(now: Date) -> Bool {
        guard state == .paying else { return false }
        if let fraction = balance.remainingFraction, fraction < 0.1 { return true }
        if let runout = runoutBeforeReset, runout.timeIntervalSince(now) < 3600 { return true }
        return false
    }

    /// 0...1 of the credit still there; a full ring when the grant is unknown.
    public var fraction: Double { balance.remainingFraction ?? (balance.isEmpty ? 0 : 1) }

    // MARK: money

    /// "$91.25"
    public var amount: String { money(Double(balance.remainingMinor)) }

    /// "$91" from $10 up (rounded down, so it never shows more than there is); "$6.10" below.
    public var shortAmount: String {
        let unit = pow(10, Double(balance.exponent))
        return Double(balance.remainingMinor) >= 10 * unit ? money(Double(balance.remainingMinor), whole: true) : amount
    }

    /// "$100" / "$62.50": the grant, without empty cents.
    public var grantedShort: String? {
        balance.grantedMinor.map { money(Double($0), trimEmptyCents: true) }
    }

    /// "$8.75": what has gone from the grant.
    public var used: String? {
        balance.grantedMinor.map { money(Double(max($0 - balance.remainingMinor, 0))) }
    }

    /// "$8.40"
    public var hourlyRate: String? {
        guard let forecast else { return nil }
        return rateIsTiny ? "<\(money(1))" : money(forecast.minorPerHour)
    }

    /// Under one minor unit (a cent) an hour, which would otherwise print as "$0.00".
    public var rateIsTiny: Bool { (forecast?.minorPerHour ?? 1) < 0.5 }

    /// "$0.01": the smallest amount the money format can show, for "under $0.01 an hour".
    public var smallestAmount: String { money(1) }

    func money(_ minor: Double, whole: Bool = false, trimEmptyCents: Bool = false) -> String {
        let unit = pow(10, Double(balance.exponent))
        let major = whole ? (minor / unit).rounded(.down) : (minor.rounded() / unit)
        let style = Decimal.FormatStyle.Currency(code: balance.currency, locale: locale)
        let hasCents = major != major.rounded(.down)
        let digits = (whole || (trimEmptyCents && !hasCents)) ? 0 : balance.exponent
        return Decimal(major).formatted(style.precision(.fractionLength(digits)))
    }

    // MARK: copy

    /// "weekly" / "session" / "Fable weekly": the reset the credits are waiting for.
    var limitName: String { limit.map(PaceForecast.limitName) ?? "plan" }

    /// Island forecast line and its right-hand detail; nil without a rate.
    public func islandForecast(now: Date, format: UsageFormat) -> IslandContent.Forecast? {
        guard state == .paying, let forecast else { return nil }
        if let runout = runoutBeforeReset {
            let wait = limit?.resetsAt.map { PaceForecast.wait(resetsAt: $0, runout: runout) } ?? ""
            return IslandContent.Forecast(text: "At this rate, your credits run out \(format.whenAt(forecast.runoutAt, now: now)).", detail: wait)
        }
        return IslandContent.Forecast(text: "At this rate, your credits last until the \(limitName) reset.", detail: "")
    }

    /// "of $100 · $8.40/h": beside the Credits row in the expanded island.
    public var islandRowDetail: String {
        [grantedShort.map { "of \($0)" }, hourlyRate.map { "\($0)/h" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// Popover headline while credits are paying.
    public func headline(now: Date, format: UsageFormat) -> Headline? {
        guard state == .paying, let limit else { return nil }
        let title = "\(limit.label) limit reached. You're running on credits."
        var detail = "\(amount) left."
        if let runout = runoutBeforeReset, let reset = limit.resetsAt {
            detail += " At this rate they run out \(format.whenAt(runout, now: now)), \(UsageFormat.gap(reset.timeIntervalSince(runout)))"
                + " before the \(limitName) reset \(format.whenAt(reset, now: now))."
        } else if let runout = runoutBeforeReset {
            detail += " At this rate they run out \(format.whenAt(runout, now: now))."
        } else if lastsUntilReset, let reset = limit.resetsAt {
            detail += " At this rate they last until the \(limitName) reset \(format.whenAt(reset, now: now))."
        }
        return Headline(mood: .near, title: title, detail: detail)
    }

    /// "paying now" / "not in use" / "used up": top right of the Credits card.
    public var cardTag: String {
        switch state {
        case .idle: return "not in use"
        case .paying: return "paying now"
        case .usedUp: return "used up"
        case .capped: return "monthly cap reached"
        }
    }

    /// The Credits card sentence: a bold lead and the rest.
    public func cardSentence(now: Date, format: UsageFormat) -> (bold: String, rest: String) {
        switch state {
        case .idle:
            if extraUsageOff { return ("", "Extra usage is turned off, so credits aren't used.") }
            return ("", "Credits are only used after you reach a plan limit.")
        case .capped:
            let back = limit.flatMap { window in window.resetsAt.map { " \(window.label) comes back \(format.whenAt($0, now: now))." } } ?? ""
            return ("Extra usage hit its monthly cap.", back)
        case .usedUp:
            let back = limit.flatMap { window in window.resetsAt.map { " \(window.label) comes back \(format.whenAt($0, now: now))." } } ?? ""
            return ("Credits used up.", back)
        case .paying:
            if let runout = runoutBeforeReset {
                let wait = limit?.resetsAt.map { ", \(PaceForecast.wait(resetsAt: $0, runout: runout)) for the \(limitName) reset." } ?? "."
                return ("At this rate, your credits run out \(format.whenAt(runout, now: now))", wait)
            }
            if lastsUntilReset, let reset = limit?.resetsAt {
                return ("At this rate, your credits last until the \(limitName) reset", " \(format.whenAt(reset, now: now)).")
            }
            if evaluation == .notSpending { return ("", "Not spending right now.") }
            return ("", "No forecast yet. It appears after two balance readings, about 15 to 30 minutes.")
        }
    }

    /// What VoiceOver reads in place of the percentage while credits are paying.
    public var spoken: String {
        "Credits \(amount) left" + (limit.map { ", \($0.label) limit reached" } ?? "")
    }
}
