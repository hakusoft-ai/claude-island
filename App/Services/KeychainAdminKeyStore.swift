import Foundation
import Security
import TokenMonitorServices

/// A connection key (Anthropic's, or OpenAI's Admin key under its own item) as a generic password in the user's login
/// Keychain. Only ever touched while the API keys feature is on (and once to delete the key when it is switched off);
/// demo and snapshot runs use an in-memory store.
struct KeychainAdminKeyStore: AdminKeyStore {
    static let service = "ai.hakusoft.claudeisland.admin-api-key"
    static let openAIService = "ai.hakusoft.claudeisland.openai-admin-key"
    static let account = "default"

    var service = Self.service
    var label = "Claude Island Admin API key"

    struct Failure: Error, CustomStringConvertible {
        let status: OSStatus
        var description: String { "Keychain error \(status)" }
    }

    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: Self.account]
    }

    func read() -> String? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ key: String) throws {
        let data = Data(key.utf8)
        let update = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw Failure(status: update) }
        var add = identity
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = label
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func delete() {
        SecItemDelete(identity as CFDictionary)
    }
}
