import Foundation
import Security

/// What a device needs to keep the cloud copy up to date: the server's address (as the person typed it), the device token, and whether the copy is on. The Mac pairs (Settings,
/// Cloud copy) and the phone reads it, so the two copy with the same server and the phone stops when the copy is turned off.
nonisolated struct CloudPairing: Codable, Equatable, Sendable {
    var server = ""
    var token: String?
    var isOn = false

    /// The server and token to send to, if both are set and the address is one the token may go to.
    var connection: (server: URL, token: String)? {
        guard let url = URLSessionCloudTransport.serverURL(server), let token else { return nil }
        return (url, token)
    }
}

/// Where the pairing is kept: the Keychain (a debug check keeps one in memory instead).
nonisolated protocol CloudPairingStore: Sendable {
    func load() -> CloudPairing?
    func save(_ pairing: CloudPairing) throws
}

/// The pairing in the Keychain, as one item that iCloud Keychain shares between the person's devices (the apps are one app to it: the same identifier and team). Never in the
/// workspace (which iCloud Drive copies as files), never in a file the app writes, never printed.
nonisolated final class KeychainCloudPairingStore: CloudPairingStore, @unchecked Sendable {
    private static let service = "com.noahshrader.NoahOSNotes.cloud"

    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: "pairing",
         kSecAttrSynchronizable as String: true, kSecUseDataProtectionKeychain as String: true]
    }

    func load() -> CloudPairing? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return unshared() }
        return try? JSONDecoder().decode(CloudPairing.self, from: data)
    }

    func save(_ pairing: CloudPairing) throws {
        let data = try JSONEncoder().encode(pairing)
        var status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = identity
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock      // shared with the person's other devices, so not "this device only"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw CloudError(message: "The Keychain refused to save the cloud copy’s connection (\((SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)")).")
        }
    }

    /// The pairing as a Mac kept it before it was shared: the switch and the address in the app's settings, the token in this Mac's own keychain. Saved as the shared pairing
    /// and then taken out of where it was; left there if it cannot be saved. Nil where there was nothing (always on the phone).
    private func unshared() -> CloudPairing? {
        let defaults = UserDefaults.standard, serverKey = "cloud.server", enabledKey = "cloud.enabled"
        let old: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: "device-token"]
        var query = old
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let token = SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess ? (item as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
        let pairing = CloudPairing(server: defaults.string(forKey: serverKey) ?? "", token: token, isOn: defaults.bool(forKey: enabledKey))
        guard pairing != CloudPairing(), (try? save(pairing)) != nil else { return nil }
        SecItemDelete(old as CFDictionary)
        defaults.removeObject(forKey: serverKey); defaults.removeObject(forKey: enabledKey)
        return pairing
    }
}
