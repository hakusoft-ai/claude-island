import Foundation

/// The words and links on Settings › API keys (mockups/api-key-monitor.html, section 4), one set per provider.
public enum APIKeysSettingsCopy {
    public static let showSpendCaption = "Connect your Anthropic and OpenAI keys to see what each one spends. Turning this off disconnects both and removes their keys."
    public static let visibleTitle = "Show in popover"
    public static let visibleCaption = "Turn off to hide the API key groups for now. Keys, budgets and connections stay saved."
    public static let offNote = "Off: the app makes no API calls and stores no keys."

    public static func steps(_ provider: APIKeyProvider) -> [String] {
        switch provider {
        case .anthropic:
            return ["Console › API keys › Create key › Somewhere else",
                    "Scope: Organization (not “Default workspace”)",
                    "Paste it here. Your other keys don't go here; they're found automatically."]
        case .openai:
            return ["platform.openai.com › Settings › Admin keys › Create",
                    "Paste it here. All your project keys and their limits are found automatically."]
        }
    }

    public static func placeholder(_ provider: APIKeyProvider) -> String {
        provider == .anthropic ? "sk-ant-api03-…" : "sk-admin-…"
    }

    /// The button that opens where the right key is made, and the page it opens.
    public static func openButton(_ provider: APIKeyProvider) -> String { provider == .anthropic ? "Open Console" : "Open OpenAI" }

    public static func openURL(_ provider: APIKeyProvider) -> URL {
        URL(string: provider == .anthropic ? "https://platform.claude.com/keys/api-keys"
                                           : "https://platform.openai.com/settings/organization/admin-keys")!
    }

    /// "Connected · 15 keys found"; just "Connected" until the first list has loaded.
    public static func connected(keys: Int?) -> String {
        guard let keys else { return "Connected" }
        return "Connected · \(keys) key\(keys == 1 ? "" : "s") found"
    }

    /// An OpenAI key that carries its own enforced limit gets this instead of a budget field.
    public static func ownLimit(_ minor: Int) -> String {
        minor % 100 == 0 ? "OpenAI limit $\(minor / 100)" : "OpenAI limit " + APIKeysGroup.money(Double(minor), locale: Locale(identifier: "en_US"))
    }
}
