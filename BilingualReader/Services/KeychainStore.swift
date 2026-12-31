import Foundation
import Security

enum KeychainStore {
    private static let defaultService = "com.litchifox.bilingualreader.keychain"

    @discardableResult
    static func save(_ value: String, account: String, service: String = defaultService) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return delete(account: account, service: service)
        }
        guard let data = trimmed.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        let status = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if status == errSecSuccess {
            removeFallbackFile(account: account, service: service)
            return true
        }
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                removeFallbackFile(account: account, service: service)
                return true
            }
            if addStatus == errSecMissingEntitlement {
                return saveFallbackFile(data, account: account, service: service)
            }
            return false
        }
        if status == errSecMissingEntitlement {
            return saveFallbackFile(data, account: account, service: service)
        }
        return false
    }

    static func read(account: String, service: String = defaultService) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess,
           let data = result as? Data,
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        if status == errSecMissingEntitlement {
            return readFallbackFile(account: account, service: service)
        }
        return nil
    }

    @discardableResult
    static func delete(account: String, service: String = defaultService) -> Bool {
        removeFallbackFile(account: account, service: service)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound || status == errSecMissingEntitlement
    }

    // MARK: - Unsigned-Build Protected Fallback (only used when errSecMissingEntitlement occurs)

    private static func fallbackURL(account: String, service: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SecureFallback", isDirectory: true)
        let safeName = "\(service)_\(account)".replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return base.appendingPathComponent(".\(safeName)")
    }

    private static func saveFallbackFile(_ data: Data, account: String, service: String) -> Bool {
        let url = fallbackURL(account: account, service: service)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var resValues = URLResourceValues()
            resValues.isExcludedFromBackup = true
            var mutableURL = url
            try? mutableURL.setResourceValues(resValues)
            return true
        } catch {
            return false
        }
    }

    private static func readFallbackFile(account: String, service: String) -> String? {
        let url = fallbackURL(account: account, service: service)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func removeFallbackFile(account: String, service: String) {
        let url = fallbackURL(account: account, service: service)
        try? FileManager.default.removeItem(at: url)
    }
}
