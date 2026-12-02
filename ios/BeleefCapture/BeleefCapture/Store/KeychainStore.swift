import Foundation
import Security

/// Secrets kept in the iOS Keychain, on this device only. Never written to settings files,
/// reports, exports or logs.
enum KeychainStore {
    private static let service = "com.beleef.floorplans.capture.secrets"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        guard let data = value.data(using: .utf8), !value.isEmpty else { return false }
        var q = query(account)
        q[kSecValueData as String] = data
        // Readable only while the phone is unlocked, and never copied to another device or a backup.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func remove(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
