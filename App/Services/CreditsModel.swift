import Foundation
import Observation
import TokenMonitorCore
import TokenMonitorServices

/// The recent credit-balance readings, in memory, so every surface can ask "are credits paying, and until when?"
/// without touching the disk. Readings are always kept here; they are written to `credits-history.jsonl` only
/// while "Keep history" is on, so a forecast still works with history off (it just starts over at launch).
@MainActor
@Observable
final class CreditsModel {
    private(set) var samples: [CreditSample] = []
    @ObservationIgnored private var accountId: String?
    @ObservationIgnored private let history: CreditHistoryStore

    /// In-memory readings older than this are dropped; the forecast only looks back a few hours.
    static let keep: TimeInterval = 24 * 3600

    init(history: CreditHistoryStore) { self.history = history }

    /// Load the stored trail for the snapshot's account (at launch, and when the account changes), but only
    /// while "Keep history" is on: with it off, nothing stored is read back.
    func prime(_ snapshot: UsageSnapshot?, keepHistory: Bool) {
        guard let account = snapshot?.accountId, account != accountId else { return }
        accountId = account
        samples = keepHistory ? history.load(accountId: account) : []
    }

    /// "Clear history": forget the in-memory readings too, so the forecast starts over.
    func clear() {
        samples = []
    }

    /// A new snapshot arrived: remember its balance, and store it when history is kept. A balance carried over
    /// from an earlier fetch is not a new reading and is not recorded again.
    func record(_ snapshot: UsageSnapshot, keepHistory: Bool) {
        prime(snapshot, keepHistory: keepHistory)
        guard let credits = snapshot.credits, snapshot.creditsReadAt == nil, let account = snapshot.accountId else { return }
        let sample = CreditSample(ts: snapshot.fetchedAt, remainingMinor: credits.remainingMinor, org: credits.organizationId)
        if samples.last?.ts != sample.ts {
            samples = (samples + [sample]).filter { snapshot.fetchedAt.timeIntervalSince($0.ts) <= Self.keep }
        }
        if keepHistory { try? history.append(sample, accountId: account) }
    }

    func status(for snapshot: UsageSnapshot?, now: Date) -> CreditsStatus? {
        CreditsStatus.make(snapshot: snapshot, samples: samples, now: now)
    }
}
