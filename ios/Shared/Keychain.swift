import Foundation
import Security

/// The server token, in the Keychain. Shared between the app and the keyboard through the App Group,
/// which iOS also accepts as a Keychain access group, so it needs no extra entitlement.
struct TokenKeychain {
    let group: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "rizzio.server",
            kSecAttrAccount as String: "appToken",
            kSecAttrAccessGroup as String: group,
        ]
    }

    func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// False if the Keychain can't be used (a build without the App Group).
    func save(_ token: String) -> Bool {
        let value: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            // Back Tap can run while the phone is locked. Never leaves this phone in a backup.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updated = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        return SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
