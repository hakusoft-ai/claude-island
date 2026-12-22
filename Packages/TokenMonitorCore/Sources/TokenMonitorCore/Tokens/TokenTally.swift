import Foundation

/// Token counts for one turn or one interval. "New" is what the model saw for the first time
/// (fresh input, cache writes, output); "cached" is context re-read from cache each turn.
public struct TokenTotals: Equatable, Sendable {
    /// Fresh input, plus cache writes for Claude.
    public var newInput: Int
    public var output: Int
    public var cached: Int

    public init(newInput: Int = 0, output: Int = 0, cached: Int = 0) {
        self.newInput = newInput
        self.output = output
        self.cached = cached
    }

    public static let zero = TokenTotals()
    public var new: Int { newInput + output }
    public var isEmpty: Bool { newInput == 0 && output == 0 && cached == 0 }

    public static func + (lhs: TokenTotals, rhs: TokenTotals) -> TokenTotals {
        TokenTotals(newInput: lhs.newInput + rhs.newInput, output: lhs.output + rhs.output, cached: lhs.cached + rhs.cached)
    }
}

/// One assistant turn (Claude) or one logged usage step (Codex), stamped with the line's timestamp.
public struct TokenTurn: Equatable, Sendable {
    public let at: Date
    public let tokens: TokenTotals
    public init(at: Date, tokens: TokenTotals) {
        self.at = at
        self.tokens = tokens
    }
}

public struct TokenSession: Equatable, Sendable, Identifiable {
    public let id: String
    public let project: String
    public let model: String?
    public let lastTurnAt: Date
    /// Today's new tokens, subagents included.
    public let newTokens: Int
    public let contextTokens: Int
    /// nil when the log does not state it.
    public let contextWindow: Int?

    public init(id: String, project: String, model: String?, lastTurnAt: Date, newTokens: Int, contextTokens: Int, contextWindow: Int?) {
        self.id = id
        self.project = project
        self.model = model
        self.lastTurnAt = lastTurnAt
        self.newTokens = newTokens
        self.contextTokens = contextTokens
        self.contextWindow = contextWindow
    }
}

public struct TokenTally: Equatable, Sendable {
    /// One per requested interval, in the same order.
    public var totals: [TokenTotals]
    /// Last turn under five minutes before `now`, newest first.
    public var activeSessions: [TokenSession]
    /// The newest top-level session even when idle (never a subagent or forked thread).
    public var lastSession: TokenSession?
    /// Newest turn the logs hold.
    public var lastUsed: Date?
    /// Everything counted on the calendar day of `lastUsed` (for "Last used Dec 1 · 15.1k new that day").
    public var lastUsedDay: TokenTotals?
    /// False when the logs folder exists but cannot be read.
    public var readable: Bool

    public init(totals: [TokenTotals] = [], activeSessions: [TokenSession] = [], lastSession: TokenSession? = nil,
                lastUsed: Date? = nil, lastUsedDay: TokenTotals? = nil, readable: Bool = true) {
        self.totals = totals
        self.activeSessions = activeSessions
        self.lastSession = lastSession
        self.lastUsed = lastUsed
        self.lastUsedDay = lastUsedDay
        self.readable = readable
    }
}

/// Counting rules, no I/O.
public enum TokenMath {
    public static let activeWindow: TimeInterval = 5 * 60

    /// Claude: new = input + cache write + output; cached = cache read.
    public static func claude(input: Int, cacheCreation: Int, output: Int, cacheRead: Int) -> TokenTotals {
        TokenTotals(newInput: input + cacheCreation, output: output, cached: cacheRead)
    }

    /// Cumulative Codex counters, as logged in `total_token_usage`.
    public struct Cumulative: Equatable, Sendable {
        public var input: Int
        public var cached: Int
        public var output: Int
        public init(input: Int, cached: Int, output: Int) {
            self.input = input
            self.cached = cached
            self.output = output
        }
    }

    /// Codex: new = (input - cached input) + output; cached = cached input.
    public static func codex(_ usage: Cumulative) -> TokenTotals {
        TokenTotals(newInput: max(0, usage.input - usage.cached), output: usage.output, cached: usage.cached)
    }

    /// A turn is the difference from the previous cumulative line. With no previous line (a forked or subagent thread starts with its
    /// parent's total already in the counter) or when a counter went backwards (the log restarted), the line's own
    /// `last_token_usage` counts instead of the total.
    public static func codexDelta(from previous: Cumulative?, to current: Cumulative, last: Cumulative?) -> TokenTotals {
        guard let previous, current.input >= previous.input, current.cached >= previous.cached, current.output >= previous.output else {
            return codex(last ?? current)
        }
        return codex(Cumulative(input: current.input - previous.input, cached: current.cached - previous.cached,
                                output: current.output - previous.output))
    }

    public static func sum(_ turns: some Sequence<TokenTurn>, in interval: DateInterval) -> TokenTotals {
        var total = TokenTotals.zero
        for turn in turns where interval.contains(turn.at) { total = total + turn.tokens }
        return total
    }

    /// A scan's "today" figures and live dots only hold on the calendar day the scan was made.
    public static func isCurrent(scannedAt: Date?, now: Date, calendar: Calendar) -> Bool {
        guard let scannedAt else { return false }
        return calendar.isDate(scannedAt, inSameDayAs: now)
    }

    /// Which `interval`-second slot of the clock a date is in; the popover refreshes tokens when this changes (its 30 s tick).
    public static func tickSlot(_ date: Date, every interval: TimeInterval = 30) -> Int {
        Int((date.timeIntervalSince1970 / interval).rounded(.down))
    }

    public static func isActive(lastTurnAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastTurnAt) < activeWindow
    }

    /// Last path component, or the fallback when the path is missing or empty.
    public static func projectName(cwd: String?, fallback: String) -> String {
        guard let cwd, !cwd.isEmpty else { return fallback }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? fallback : name
    }
}
