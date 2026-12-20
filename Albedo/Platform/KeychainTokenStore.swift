import AlbedoKit
import Foundation
import Security

/// Keeps the session's tokens in the Keychain as one generic-password item,
/// readable only on this device after its first unlock.
struct KeychainTokenStore: TokenStore {
    struct KeychainError: Error {
        let status: OSStatus
    }

    var service = "org.akbo.albedo.novels.session"
    var account = "tokens"

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func load() throws -> StoredTokens? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return try JSONDecoder().decode(StoredTokens.self, from: data)
    }

    func save(_ tokens: StoredTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    /// Keychain items outlive the app, so a reinstall would otherwise restore
    /// the previous installation's session. The first launch clears it.
    func clearOnFirstLaunch(defaults: UserDefaults = .standard) {
        let key = "org.akbo.albedo.novels.launchedBefore"
        guard !defaults.bool(forKey: key) else { return }
        try? clear()
        defaults.set(true, forKey: key)
    }
}
