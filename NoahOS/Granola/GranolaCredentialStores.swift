import Foundation
import Security

nonisolated struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "The Keychain refused to save the Granola sign-in (\((SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)"))."
    }
}

/// The Granola sign-in, kept in this Mac's Keychain: never in the workspace (which iCloud copies to other devices, along with
/// whatever stale sign-in is in it), never in a file the app writes, and never printed.
nonisolated final class KeychainGranolaCredentialStore: GranolaCredentialStore, @unchecked Sendable {
    private let service: String
    private let account: String

    init(service: String = "com.noahshrader.NoahOSNotes.granola", account: String = "connection") {
        self.service = service; self.account = account
    }

    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func load() -> GranolaCredentials? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(GranolaCredentials.self, from: data)
    }

    func save(_ credentials: GranolaCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        var status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = identity
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly   // not synced to other devices
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func remove() { SecItemDelete(identity as CFDictionary) }
}
