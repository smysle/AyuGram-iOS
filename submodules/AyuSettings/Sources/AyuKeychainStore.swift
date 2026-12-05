import Foundation
import Security

public enum AyuSecretKey: String, CaseIterable, Sendable {
    case llmApiKeys
    case deepLApiKey
    case deepLFreeApiKey
    case googleCloudTransKey
    case apiKey
    case apiKeys
    case passcodeHash
    case passcodeSalt
    case token
    case secret
}

public enum AyuKeychainError: Error, Equatable, Sendable {
    case encodingFailed
    case unexpectedStatus(OSStatus)
}

public protocol AyuSecretStoring: Sendable {
    func string(forKey key: AyuSecretKey) throws -> String?
    func set(_ value: String?, forKey key: AyuSecretKey) throws
    func removeValue(forKey key: AyuSecretKey) throws
    func removeAll() throws
}

/// Keychain-backed secret storage isolating API keys and credentials from settings.json and backups.
public final class AyuKeychainStore: AyuSecretStoring, Sendable {
    public let service: String
    public let accessGroup: String?

    public init(
        service: String = "one.ayugram.ios.secrets",
        accessGroup: String? = nil
    ) {
        self.service = service
        self.accessGroup = accessGroup
    }

    private func baseQuery(forKey key: AyuSecretKey) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: key.rawValue,
        ]
        if let accessGroup = self.accessGroup, !accessGroup.isEmpty {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    public func string(forKey key: AyuSecretKey) throws -> String? {
        var query = self.baseQuery(forKey: key)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw AyuKeychainError.unexpectedStatus(status)
        }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            throw AyuKeychainError.encodingFailed
        }
        return value
    }

    public func set(_ value: String?, forKey key: AyuSecretKey) throws {
        guard let value = value, !value.isEmpty else {
            try self.removeValue(forKey: key)
            return
        }
        guard let data = value.data(using: .utf8) else {
            throw AyuKeychainError.encodingFailed
        }

        let query = self.baseQuery(forKey: key)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw AyuKeychainError.unexpectedStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw AyuKeychainError.unexpectedStatus(addStatus)
        }
    }

    public func removeValue(forKey key: AyuSecretKey) throws {
        let query = self.baseQuery(forKey: key)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AyuKeychainError.unexpectedStatus(status)
        }
    }

    public func removeAll() throws {
        for key in AyuSecretKey.allCases {
            try self.removeValue(forKey: key)
        }
    }
}

/// Thread-safe in-memory secret store for deterministic host unit tests.
public final class AyuInMemorySecretStore: AyuSecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [AyuSecretKey: String] = [:]

    public init() {}

    public func string(forKey key: AyuSecretKey) throws -> String? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.storage[key]
    }

    public func set(_ value: String?, forKey key: AyuSecretKey) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let value = value, !value.isEmpty {
            self.storage[key] = value
        } else {
            self.storage.removeValue(forKey: key)
        }
    }

    public func removeValue(forKey key: AyuSecretKey) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.storage.removeValue(forKey: key)
    }

    public func removeAll() throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.storage.removeAll()
    }
}
