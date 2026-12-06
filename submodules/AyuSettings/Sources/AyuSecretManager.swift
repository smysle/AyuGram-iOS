import Foundation

/// Thread-safe runtime manager for sensitive API keys and credentials isolated from settings backups.
///
/// Automatically binds `AyuInMemorySecretStore` during XCTest execution so unit tests never touch
/// the host Keychain. In production, wraps `AyuKeychainStore` with a graceful in-memory fallback
/// when Keychain returns an OSStatus error on unentitled hosts.
public final class AyuSecretManager: AyuSecretStoring, @unchecked Sendable {
    public static let shared: AyuSecretManager = {
        let env = ProcessInfo.processInfo.environment
        let isRunningTests = env["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        if isRunningTests {
            return AyuSecretManager(store: AyuInMemorySecretStore())
        }
        return AyuSecretManager(store: AyuKeychainStore())
    }()

    public static let didChangeNotification = Notification.Name("one.ayugram.ios.secretsDidChange")
    public static let secretKeyUserInfoKey = "secretKey"

    private let lock = NSLock()
    private var store: any AyuSecretStoring
    private var fallbackStorage: [AyuSecretKey: String] = [:]
    private let notificationCenter: NotificationCenter

    public init(
        store: any AyuSecretStoring = AyuKeychainStore(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.store = store
        self.notificationCenter = notificationCenter
    }

    /// Returns the currently bound secret store.
    public var currentStore: any AyuSecretStoring {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.store
    }

    /// Reads the stored secret for `key`, falling back to in-memory storage if Keychain errors.
    public func string(forKey key: AyuSecretKey) -> String? {
        self.lock.lock()
        defer { self.lock.unlock() }
        do {
            if let value = try self.store.string(forKey: key) {
                return value.isEmpty ? nil : value
            }
            return self.fallbackStorage[key]
        } catch {
            return self.fallbackStorage[key]
        }
    }

    /// Persists or clears the secret for `key` and posts `didChangeNotification` outside the lock.
    public func set(_ value: String?, forKey key: AyuSecretKey) {
        self.lock.lock()
        let normalized = value.flatMap { $0.isEmpty ? nil : $0 }
        do {
            try self.store.set(normalized, forKey: key)
            self.fallbackStorage.removeValue(forKey: key)
        } catch {
            if let normalized = normalized {
                self.fallbackStorage[key] = normalized
            } else {
                self.fallbackStorage.removeValue(forKey: key)
            }
        }
        self.lock.unlock()

        self.notificationCenter.post(
            name: Self.didChangeNotification,
            object: self,
            userInfo: [Self.secretKeyUserInfoKey: key.rawValue]
        )
    }

    /// Removes a single secret and posts `didChangeNotification` outside the lock.
    public func removeValue(forKey key: AyuSecretKey) {
        self.lock.lock()
        do {
            try self.store.removeValue(forKey: key)
        } catch {
            // Unentitled host fallback handled by clearing in-memory storage below.
        }
        self.fallbackStorage.removeValue(forKey: key)
        self.lock.unlock()

        self.notificationCenter.post(
            name: Self.didChangeNotification,
            object: self,
            userInfo: [Self.secretKeyUserInfoKey: key.rawValue]
        )
    }

    /// Removes all secrets and posts `didChangeNotification` outside the lock.
    public func removeAll() {
        self.lock.lock()
        do {
            try self.store.removeAll()
        } catch {
            // Unentitled host fallback handled by clearing in-memory storage below.
        }
        self.fallbackStorage.removeAll()
        self.lock.unlock()

        self.notificationCenter.post(
            name: Self.didChangeNotification,
            object: self
        )
    }

    /// Replaces the backing secret store for deterministic unit tests and clears any fallback state.
    public func replaceStoreForTesting(_ store: any AyuSecretStoring) {
        self.lock.lock()
        self.store = store
        self.fallbackStorage.removeAll()
        self.lock.unlock()
    }

    /// Parses the stored `.llmApiKeys` value into a deduplicated, order-preserving list of keys.
    /// Splits on `,`, `\r`, `\n`, trims whitespace, drops empty entries (1:1 Desktop `llm.cpp:56-73`).
    public func parsedLlmApiKeys() -> [String] {
        return Self.parseLlmApiKeys(self.string(forKey: .llmApiKeys))
    }

    /// Parses a raw LLM API key string into a deduplicated, order-preserving list of non-empty keys.
    public static func parseLlmApiKeys(_ raw: String?) -> [String] {
        guard let raw = raw, !raw.isEmpty else {
            return []
        }
        let separators = CharacterSet(charactersIn: ",\r\n")
        var keys: [String] = []
        var seen = Set<String>()
        for segment in raw.components(separatedBy: separators) {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }
            if seen.insert(trimmed).inserted {
                keys.append(trimmed)
            }
        }
        return keys
    }

    /// Returns the stored `.deepLApiKey` with CR/LF removed and surrounding whitespace trimmed, or `nil` if empty.
    public func sanitizedDeepLApiKey() -> String? {
        return Self.sanitizeDeepLApiKey(self.string(forKey: .deepLApiKey))
    }

    /// Sanitizes a raw DeepL API key by stripping `\r`/`\n` and trimming whitespace, returning `nil` if empty.
    public static func sanitizeDeepLApiKey(_ raw: String?) -> String? {
        guard let raw = raw else {
            return nil
        }
        let stripped = raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }
}
