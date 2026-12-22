import Foundation
import TokenMonitorCore

/// Device-wide: the request budget (request log + `retryAt`). A relaunch, or a different account,
/// must never hammer the endpoint, so the throttle record is not split by account.
public struct DeviceState: Codable, Sendable, Equatable {
    public var budget: RequestBudget
    public var lastKeepAliveAt: Date?

    public init(budget: RequestBudget = RequestBudget(), lastKeepAliveAt: Date? = nil) {
        self.budget = budget
        self.lastKeepAliveAt = lastKeepAliveAt
    }
}

/// Per account (keyed by `oauthAccount.accountUuid`): last snapshot and alert dedupe.
public struct AccountState: Codable, Sendable, Equatable {
    public var snapshot: UsageSnapshot?
    public var alerts: AlertLedger

    public init(snapshot: UsageSnapshot? = nil, alerts: AlertLedger = AlertLedger()) {
        self.snapshot = snapshot
        self.alerts = alerts
    }
}

public protocol StateStoring: Sendable {
    func loadDevice() -> DeviceState
    func saveDevice(_ state: DeviceState)
    func loadAccount(_ accountId: String) -> AccountState
    func saveAccount(_ state: AccountState, accountId: String)
    func lastAccountId() -> String?
}

/// JSON files under `~/Library/Application Support/ClaudeIsland/`, 0600, atomic. No secrets:
/// the types written here have no token field.
public struct FileStateStore: StateStoring {
    let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static func defaultRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClaudeIsland", isDirectory: true)
    }

    public func loadDevice() -> DeviceState {
        let state = read(DeviceState.self, at: root.appendingPathComponent("device-state.json")) ?? DeviceState()
        return state
    }

    public func saveDevice(_ state: DeviceState) {
        write(state, to: root.appendingPathComponent("device-state.json"))
    }

    public func loadAccount(_ accountId: String) -> AccountState {
        read(AccountState.self, at: accountURL(accountId)) ?? AccountState()
    }

    public func saveAccount(_ state: AccountState, accountId: String) {
        write(state, to: accountURL(accountId))
        write(["accountId": accountId], to: root.appendingPathComponent("last-account.json"))
    }

    public func lastAccountId() -> String? {
        read([String: String].self, at: root.appendingPathComponent("last-account.json"))?["accountId"]
    }

    func accountURL(_ accountId: String) -> URL {
        let safe = accountId.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return root.appendingPathComponent(safe.isEmpty ? "_unknown" : safe, isDirectory: true)
            .appendingPathComponent("state.json")
    }

    func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    func write<T: Encodable>(_ value: T, to url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? Self.encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Request log export for Settings > Refresh ("Request log") and spike S3.
public enum RequestLogCSV {
    public static func make(_ log: [RequestRecord]) -> String {
        let header = "time,trigger,status,retry_after,outcome"
        let rows = log.map { record in
            [
                record.at.formatted(.iso8601),
                record.trigger.rawValue,
                record.status.map(String.init) ?? "",
                record.retryAfter ?? "",
                record.outcome ?? "",
            ].map(escape).joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { ",\"\n".contains($0) }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
