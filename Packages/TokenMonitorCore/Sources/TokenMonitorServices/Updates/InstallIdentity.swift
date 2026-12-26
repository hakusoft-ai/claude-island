import Foundation

/// The anonymous install ID sent with update checks (mockup `usage-count-switch.html`, variant A).
/// A random UUID made the first time a check needs it; deleted the moment the switch goes off.
public struct InstallIdentity {
    public static let idKey = "updates.installID"
    public static let sendKey = "updates.sendInstallID"

    private let defaults: UserDefaults
    private let makeID: () -> UUID

    public init(defaults: UserDefaults = .standard, makeID: @escaping () -> UUID = UUID.init) {
        self.defaults = defaults
        self.makeID = makeID
    }

    /// On unless the user turned it off.
    public var sends: Bool { defaults.object(forKey: Self.sendKey) as? Bool ?? true }

    /// Turning it off deletes the stored ID at once; turning it on makes a new one at the next check.
    public func setSends(_ on: Bool) {
        defaults.set(on, forKey: Self.sendKey)
        if !on { defaults.removeObject(forKey: Self.idKey) }
    }

    /// The ID to send with this check, made on first use. Nil when the switch is off.
    public func idForCheck() -> String? {
        guard sends else { return nil }
        if let stored = defaults.string(forKey: Self.idKey), Self.isValid(stored) { return stored }
        let fresh = makeID().uuidString.lowercased()
        defaults.set(fresh, forKey: Self.idKey)
        return fresh
    }

    /// The feed parameters Sparkle appends to the feed URL: just `id`, or nothing.
    public func feedParameters() -> [[String: String]] {
        idForCheck().map { [["key": "id", "value": $0]] } ?? []
    }

    static func isValid(_ id: String) -> Bool {
        id.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: .regularExpression) != nil
    }
}
