import Foundation
import Observation
import TokenMonitorServices

/// The newest Codex reading, read from Codex's own local session logs (no network, no credentials).
/// A scan lists the newest day folders and reads only the tail of the few newest files, off the main thread.
/// It runs once at launch, every 60 s while the app runs, and when the popover opens or the switch turns on;
/// a scan whose newest files have not changed re-reads nothing.
@MainActor
@Observable
final class CodexModel {
    private(set) var scan: CodexScan?
    /// Demo runs: a fixed fake reading, never the real `~/.codex`.
    @ObservationIgnored private let fixed: CodexReading?
    @ObservationIgnored private let reader: CodexLogReader?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var confirmation: Task<Void, Never>?
    @ObservationIgnored private var scanning = false
    /// A forced refresh asked for while a scan was running (the switch turned on mid-scan): runs as soon as that scan ends.
    @ObservationIgnored private var forcedPending = false
    @ObservationIgnored var isEnabled: () -> Bool = { true }
    /// Called with the newest reading whenever a scan finds one (Codex alerts). Never called in demo runs.
    @ObservationIgnored var onReading: ((CodexReading) -> Void)?

    /// `~/.codex/sessions`, abbreviated for display.
    let sessionsPath: String
    private(set) var sessionsFound: Bool

    init(reader: CodexLogReader) {
        self.reader = reader
        fixed = nil
        sessionsPath = (reader.sessions.path as NSString).abbreviatingWithTildeInPath
        var isDirectory: ObjCBool = false
        sessionsFound = FileManager.default.fileExists(atPath: reader.sessions.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Demo wiring: `reading` nil means "Codex not found".
    init(demo reading: CodexReading?) {
        reader = nil
        fixed = reading
        sessionsPath = "~/.codex/sessions"
        sessionsFound = reading != nil
    }

    var reading: CodexReading? { fixed ?? scan?.reading }

    /// What every surface shows: nil when Codex is switched off, not found, or its last reading is over 7 days old.
    func section(preferences: Preferences, now: Date) -> CodexSection? {
        guard preferences.codexEnabled else { return nil }
        return CodexSection.make(reading: reading, threshold: preferences.refresh.nearLimitThreshold,
                                 showRemaining: preferences.showRemaining, now: now)
    }

    func start() {
        guard reader != nil, timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Re-scans unless Codex is switched off (`force`: Settings asking, or the switch just turned on).
    func refresh(force: Bool = false) {
        guard let reader, force || isEnabled() else { return }
        guard !scanning else {
            if force { forcedPending = true }
            return
        }
        scanning = true
        let previous = scan
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) { reader.scan(previous: previous) }.value
            self?.apply(result)
        }
    }

    private func apply(_ result: CodexScan) {
        scanning = false
        sessionsFound = result.sessionsFound
        if scan != result { scan = result }
        confirmation?.cancel()
        if let deadline = result.confirmAt {
            confirmation = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                if !Task.isCancelled { self?.refresh() }
            }
        }
        if let reading = result.reading { onReading?(reading) }
        if forcedPending {
            forcedPending = false
            refresh(force: true)
        }
    }

    /// A cheap check for the Settings caption ("found on this Mac"): the folder exists, nothing is read.
    func recheckFolder() {
        guard let reader else { return }
        var isDirectory: ObjCBool = false
        sessionsFound = FileManager.default.fileExists(atPath: reader.sessions.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
