import Foundation
import Security

/// Profillər Keychain-də tək JSON kimi durur.
enum ProfileStore {
    private static let query: [String: Any] = {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.cafarovceyxun.korpu",
            kSecAttrAccount as String: "profiles",
        ]
        #if os(iOS)
        // VPN genişlənməsi ayrıca prosesdir və telefon kilidli olanda da oxumalıdır.
        q[kSecAttrAccessGroup as String] = "group.com.cafarovceyxun.korpu"
        #endif
        return q
    }()

    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain xətası (\(status))." }
    }

    static func load() throws -> [Profile] {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = out as? Data else { throw KeychainError(status: status) }
        return try JSONDecoder().decode([Profile].self, from: data)
    }

    static func save(_ profiles: [Profile]) throws {
        let data = try JSONEncoder().encode(profiles)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            #if os(iOS)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            #endif
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}
