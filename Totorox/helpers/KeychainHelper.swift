import Foundation
import Security

/// Minimal Keychain wrapper used for the license key and the device identifier (HWID).
///
/// Items are stored with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, so the HWID is never
/// restored onto another device and never travels inside an encrypted backup.
enum KeychainHelper {
    private static let service = "com.vannhoc.totorox.license"
    private static let legacyServices = ["com.apple.mobile.MobileHouseArrest.license"]

    static func string(for account: String) -> String? {
        if let current = readString(for: account, service: service) {
            return current
        }
        for legacy in legacyServices {
            if let migrated = readString(for: account, service: legacy), !migrated.isEmpty {
                _ = set(migrated, for: account)
                return migrated
            }
        }
        return nil
    }

    private static func readString(for account: String, service serviceName: String) -> String? {
        var query = baseQuery(for: account, service: serviceName)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }

        let query = baseQuery(for: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        guard updateStatus == errSecItemNotFound else {
            return false
        }

        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func remove(_ account: String) -> Bool {
        let status = SecItemDelete(baseQuery(for: account) as CFDictionary)
        var legacyOK = true
        for legacy in legacyServices {
            let legacyStatus = SecItemDelete(baseQuery(for: account, service: legacy) as CFDictionary)
            if legacyStatus != errSecSuccess && legacyStatus != errSecItemNotFound {
                legacyOK = false
            }
        }
        return (status == errSecSuccess || status == errSecItemNotFound) && legacyOK
    }

    /// Returns the stored value, or generates and stores a new one when nothing is saved yet.
    static func value(for account: String, generate: () -> String) -> String {
        if let existing = string(for: account), !existing.isEmpty {
            return existing
        }
        let created = generate()
        set(created, for: account)
        return created
    }

    private static func baseQuery(for account: String, service serviceName: String = service) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
    }
}
