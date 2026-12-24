import Foundation
import Security

/// Where the device token is kept: the Keychain (a debug check keeps one in memory instead).
nonisolated protocol CloudTokenStore: Sendable {
    func load() -> String?
    func save(_ token: String) throws
    func remove()
}

/// The device token the Mac proves itself to the cloud functions with, in this Mac's Keychain: never in the vault (which iCloud copies to other devices),
/// never in a file the app writes, never printed.
nonisolated final class KeychainCloudTokenStore: CloudTokenStore, @unchecked Sendable {
    private let service: String
    private let account: String

    init(service: String = "com.noahshrader.NoahOSNotes.cloud", account: String = "device-token") {
        self.service = service; self.account = account
    }

    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func load() -> String? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ token: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = identity
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly   // not synced to other devices
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw CloudError(message: "The Keychain refused to save the device token (\((SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)")).")
        }
    }

    func remove() { SecItemDelete(identity as CFDictionary) }
}
