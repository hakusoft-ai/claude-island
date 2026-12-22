import Foundation

/// Model names have been renamed before (Mythos -> Fable, Omelette -> Design).
/// Window ids are keyed on the canonical name so alerts and history survive a rename.
public enum ModelAlias {
    public static let table: [String: String] = ["mythos": "fable", "omelette": "design"]

    public static func canonical(_ raw: String) -> String {
        let key = raw.lowercased()
        return table[key] ?? key
    }

    /// First word of `display_name` (what ClaudeBar keys on); otherwise the id without "claude-".
    public static func key(id: String?, displayName: String?) -> String? {
        if let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           let first = name.split(separator: " ").first, !first.isEmpty {
            return canonical(String(first))
        }
        if let id = id?.lowercased(), !id.isEmpty {
            let parts = id.split(separator: "-").filter { $0 != "claude" }
            if let first = parts.first { return canonical(String(first)) }
        }
        return nil
    }

    /// Label for a legacy `seven_day_<model>` key, which carries no display name.
    public static func displayLabel(forKey key: String) -> String {
        key.prefix(1).uppercased() + key.dropFirst()
    }
}
