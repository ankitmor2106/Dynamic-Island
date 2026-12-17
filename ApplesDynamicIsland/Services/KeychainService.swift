import Foundation
import Security

/// Abstraction over macOS Keychain storage for provider API keys.
protocol KeychainStoring: Sendable {
    func saveAPIKey(_ key: String, for providerID: UUID) throws
    func loadAPIKey(for providerID: UUID) throws -> String?
    func deleteAPIKey(for providerID: UUID) throws
    func hasAPIKey(for providerID: UUID) -> Bool
}

/// Stores and retrieves provider API keys exclusively in the macOS Keychain.
final class KeychainService: KeychainStoring, @unchecked Sendable {
    static let shared = SessionKeychain(backing: KeychainService())

    private let serviceName: String
    private let lock = NSLock()

    init(serviceName: String = (Bundle.main.bundleIdentifier ?? "com.syllabuschat.app") + ".api-keys") {
        self.serviceName = serviceName
    }

    func saveAPIKey(_ key: String, for providerID: UUID) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteAPIKey(for: providerID)
            return
        }

        guard let secretData = trimmed.data(using: .utf8) else {
            throw AppError.keychainError(status: errSecParam, message: "Could not encode API key as UTF-8.")
        }

        lock.lock()
        defer { lock.unlock() }

        let account = providerID.uuidString
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: account
        ]

        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: secretData,
            kSecAttrLabel: "Apple's Dynamic Island Provider API Key",
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData] = secretData
            newItem[kSecAttrLabel] = "Apple's Dynamic Island Provider API Key"
            newItem[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock

            let addStatus = SecItemAdd(newItem as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw AppError.keychainError(status: addStatus, message: securityErrorMessage(for: addStatus))
            }
            return
        }

        throw AppError.keychainError(status: updateStatus, message: securityErrorMessage(for: updateStatus))
    }

    func loadAPIKey(for providerID: UUID) throws -> String? {
        lock.lock()
        defer { lock.unlock() }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: providerID.uuidString,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw AppError.keychainError(status: status, message: securityErrorMessage(for: status))
        }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func deleteAPIKey(for providerID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: providerID.uuidString
        ]

        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw AppError.keychainError(status: status, message: securityErrorMessage(for: status))
    }

    func hasAPIKey(for providerID: UUID) -> Bool {
        // Only check for a matching item. Never request password data for a badge.
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: providerID.uuidString,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private func securityErrorMessage(for status: OSStatus) -> String {
        if let message = SecCopyErrorMessageString(status, nil) as String? {
            return message
        }
        return "Unhandled Security framework status \(status)"
    }
}

/// Reuse only successfully authorized keys while the user is active.
/// The backing Keychain remains the only persistent store.
final class SessionKeychain: KeychainStoring, @unchecked Sendable {
    private let backing: KeychainStoring
    private let lock = NSLock()
    private var keys: [UUID: String] = [:]

    init(backing: KeychainStoring) {
        self.backing = backing
    }

    func loadAPIKey(for providerID: UUID) throws -> String? {
        try lock.withLock {
            if let key = keys[providerID] { return key }
            guard let key = try backing.loadAPIKey(for: providerID), !key.isEmpty else { return nil }
            keys[providerID] = key
            return key
        }
    }

    func saveAPIKey(_ key: String, for providerID: UUID) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return try deleteAPIKey(for: providerID) }
        try lock.withLock {
            try backing.saveAPIKey(trimmed, for: providerID)
            keys[providerID] = trimmed
        }
    }

    func deleteAPIKey(for providerID: UUID) throws {
        try lock.withLock {
            keys[providerID] = nil
            try backing.deleteAPIKey(for: providerID)
        }
    }

    func hasAPIKey(for providerID: UUID) -> Bool {
        backing.hasAPIKey(for: providerID)
    }

    func clear() {
        lock.withLock { keys.removeAll() }
    }
}
