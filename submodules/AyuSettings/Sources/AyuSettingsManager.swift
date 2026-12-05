import Foundation

/// Thread-safe runtime manager caching `AyuConfiguration` in memory with atomic disk persistence.
/// Hot read paths (`currentConfiguration`) perform zero disk I/O.
public final class AyuSettingsManager: @unchecked Sendable {
    public static let shared: AyuSettingsManager = {
        let env = ProcessInfo.processInfo.environment
        let isRunningTests = env["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        if isRunningTests {
            let ephemeralDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "ayugram-xctest-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)",
                    isDirectory: true
                )
            let ephemeralStorage = AyuSettingsStorage(
                settingsFileURL: ephemeralDirectory.appendingPathComponent("settings.json", isDirectory: false)
            )
            return AyuSettingsManager(storage: ephemeralStorage)
        }
        return AyuSettingsManager()
    }()
    public static let didChangeNotification = Notification.Name("one.ayugram.ios.settingsDidChange")

    private let lock = NSLock()
    private var storage: AyuSettingsStorage
    private var cachedConfiguration: AyuConfiguration
    private let notificationCenter: NotificationCenter

    public init(
        storage: AyuSettingsStorage = AyuSettingsStorage(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.storage = storage
        self.notificationCenter = notificationCenter
        self.cachedConfiguration = storage.load()
    }

    /// Returns the cached in-memory configuration without touching disk.
    public var currentConfiguration: AyuConfiguration {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.cachedConfiguration
    }

    /// Returns the currently bound storage location.
    public var currentStorage: AyuSettingsStorage {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.storage
    }

    /// Mutates, validates, atomically persists to disk, updates the in-memory cache,
    /// and posts `didChangeNotification` outside the lock.
    public func update(_ mutate: (inout AyuConfiguration) -> Void) throws {
        self.lock.lock()
        var next = self.cachedConfiguration
        mutate(&next)
        next.validateValues()
        let activeStorage = self.storage
        do {
            try activeStorage.save(next)
        } catch {
            self.lock.unlock()
            throw error
        }
        self.cachedConfiguration = next
        self.lock.unlock()

        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    /// Replaces the entire configuration, validates, persists atomically, and notifies observers.
    public func replaceConfiguration(_ configuration: AyuConfiguration) throws {
        try self.update { current in
            current = configuration
        }
    }

    /// Resets configuration to defaults, persists atomically, and notifies observers.
    public func resetToDefaults() throws {
        try self.update { current in
            current = AyuConfiguration()
        }
    }

    /// Reloads configuration from disk into the in-memory cache and posts `didChangeNotification`
    /// if the loaded configuration differs from the previously cached value.
    public func reload() {
        self.lock.lock()
        let activeStorage = self.storage
        let loaded = activeStorage.load()
        let didChange = loaded != self.cachedConfiguration
        self.cachedConfiguration = loaded
        self.lock.unlock()

        if didChange {
            self.notificationCenter.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Replaces the backing storage for deterministic unit tests and reloads the cache from it.
    public func replaceStorageForTesting(_ storage: AyuSettingsStorage) {
        self.lock.lock()
        self.storage = storage
        self.cachedConfiguration = storage.load()
        self.lock.unlock()
    }
}
