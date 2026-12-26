import Foundation
import Observation
import TokenMonitorCore
import TokenMonitorServices

/// One provider's token tally, read from its local logs (no network). A scan runs off the main thread, never overlaps
/// another, and is skipped when the last one started under `minimumSpacing` ago (the popover's tick can fire often);
/// the readers keep their own per-file state, so a rescan only parses appended bytes.
@MainActor
@Observable
final class TokensModel {
    private(set) var tally: TokenTally?
    /// The labels the current `tally.totals` belong to, in the same order.
    private(set) var intervals: [TokenInterval] = []
    @ObservationIgnored private let scan: (@Sendable ([DateInterval], Date) -> TokenTally)?
    @ObservationIgnored private var scanning = false
    @ObservationIgnored private var lastStart: Date?
    /// When the published `tally` was scanned (the day matters: its "today" figures are only valid that day).
    private(set) var scannedAt: Date?
    /// A forced refresh asked for while a scan was running: runs as soon as that scan ends.
    @ObservationIgnored private var pending: (@MainActor (Date) -> [TokenInterval])?
    static let minimumSpacing: TimeInterval = 10

    init(claude reader: ClaudeTokenReader) { scan = { reader.tally(intervals: $0, now: $1) } }
    init(codex reader: CodexTokenReader) { scan = { reader.tally(intervals: $0, now: $1) } }
    /// Demo runs: no reader, no row, never the real logs.
    init() { scan = nil }

    /// Demo runs with made-up figures: the row shows `tally` as of `now` and never scans anything.
    init(demo tally: TokenTally, intervals: [TokenInterval], now: Date) {
        scan = nil
        self.tally = tally
        self.intervals = intervals
        scannedAt = now
    }

    var isAvailable: Bool { scan != nil || tally != nil }

    /// `intervals` builds the spans for a given time, so a refresh queued behind a running scan is rebuilt when it runs.
    func refresh(intervals build: @escaping @MainActor (Date) -> [TokenInterval], now: Date = Date(), force: Bool = false) {
        guard let scan else { return }
        guard !scanning else {
            if force { pending = build }
            return
        }
        if !force, let lastStart, now.timeIntervalSince(lastStart) < Self.minimumSpacing { return }
        let wanted = build(now)
        scanning = true
        lastStart = now
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) { scan(wanted.map(\.interval), now) }.value
            self?.apply(result, wanted, at: now)
        }
    }

    /// The tally, or nil when it was scanned on an earlier calendar day than `now` (not loaded yet, as far as the row is concerned).
    func current(now: Date, calendar: Calendar = .autoupdatingCurrent) -> TokenTally? {
        TokenMath.isCurrent(scannedAt: scannedAt, now: now, calendar: calendar) ? tally : nil
    }

    private func apply(_ result: TokenTally, _ wanted: [TokenInterval], at scanNow: Date) {
        scanning = false
        scannedAt = scanNow
        if tally != result { tally = result }
        if intervals != wanted { intervals = wanted }
        if let next = pending {
            pending = nil
            refresh(intervals: next, now: Date(), force: true)   // rebuilt at today's time, not the request's
        }
    }
}
