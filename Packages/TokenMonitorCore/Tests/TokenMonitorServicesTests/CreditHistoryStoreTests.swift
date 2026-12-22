import Foundation
import Testing
import TokenMonitorCore
@testable import TokenMonitorServices

@Suite("CreditHistoryStore")
struct CreditHistoryStoreTests {
    func at(_ minutes: Double, _ value: Int) -> CreditSample {
        CreditSample(ts: t0.addingTimeInterval(minutes * 60), remainingMinor: value)
    }

    @Test func roundTripsWithOwnerOnlyPermissionsBesideHistory() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CreditHistoryStore(root: root)
        try store.append(at(0, 9125), accountId: "a")
        try store.append(at(15, 8915), accountId: "a")
        #expect(store.load(accountId: "a") == [at(0, 9125), at(15, 8915)])
        let url = store.fileURL("a")
        #expect(url.lastPathComponent == "credits-history.jsonl")
        #expect(url.deletingLastPathComponent() == HistoryStore(root: root).fileURL("a").deletingLastPathComponent())
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
    }

    @Test func aRepeatUnderTenMinutesIsSkippedButALaterFlatValueIsKept() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CreditHistoryStore(root: root)
        try store.append(at(0, 100), accountId: "a")
        try store.append(at(5, 100), accountId: "a")      // duplicate notification
        try store.append(at(6, 90), accountId: "a")       // changed: kept
        try store.append(at(20, 90), accountId: "a")      // flat for 14 min: information, kept
        #expect(store.load(accountId: "a").map(\.remainingMinor) == [100, 90, 90])
    }

    @Test func aDamagedLineCostsOnlyItself() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CreditHistoryStore(root: root)
        try store.append(at(0, 100), accountId: "a")
        var data = try Data(contentsOf: store.fileURL("a"))
        data.append(contentsOf: Array("not json\n".utf8) + [0xFF, 0x0A])
        try data.write(to: store.fileURL("a"))
        try store.append(at(30, 80), accountId: "a")
        #expect(store.load(accountId: "a").map(\.remainingMinor) == [100, 80])
        #expect(store.load(accountId: "missing").isEmpty)
    }

    @Test func compactionDropsSamplesOlderThanFourteenDays() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CreditHistoryStore(root: root)
        try store.append(at(-20 * 1440, 500), accountId: "a")
        try store.append(at(0, 100), accountId: "a")   // first compaction is due: the 20-day-old line goes
        #expect(store.load(accountId: "a").map(\.remainingMinor) == [100])
    }

    @Test func loadAsyncMatchesLoad() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CreditHistoryStore(root: root)
        try store.append(at(0, 100), accountId: "a")
        #expect(await store.loadAsync(accountId: "a") == store.load(accountId: "a"))
    }
}
