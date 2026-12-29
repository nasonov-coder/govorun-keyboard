import Foundation
import Security

/// API keys, stored in the keychain under the App Group so the keyboard can read them.
enum SecretStore {
    private static let service = "golos.apikeys"

    private static func baseQuery(_ id: UUID) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
        if !AppGroup.id.isEmpty { query[kSecAttrAccessGroup as String] = AppGroup.id }
        return query
    }

    static func apiKey(for id: UUID) -> String? {
        var query = baseQuery(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
        {
            return key
        }
        return nil
    }

    /// Returns whether the keychain took the key.
    @discardableResult
    static func setAPIKey(_ key: String?, for id: UUID) -> Bool {
        SecItemDelete(baseQuery(id) as CFDictionary)
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return true }

        var attributes = baseQuery(id)
        attributes[kSecValueData as String] = Data(trimmed.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
}
