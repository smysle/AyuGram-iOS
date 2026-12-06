import AyuSettings
import Foundation
import Security

/// Thread-safe lazy runtime facade for anti-delete history, edit revisions, and archived media.
///
/// Opens `<ayuDir>/history.sqlite` lazily on first use with a 32-byte random hex passphrase
/// persisted in `AyuKeychainStore` (gracefully falling back to unencrypted/dedicated storage if
/// Keychain is unavailable on unsigned hosts). Maintains an in-memory per-`(userId, dialogId)`
/// ID cache for O(1) hot-path lookups during chat rendering.
public final class AyuHistoryManager: @unchecked Sendable {
    public static let didChangeNotification = Notification.Name("one.ayugram.ios.historyDidChange")
    public static let userIdUserInfoKey = "userId"
    public static let dialogIdUserInfoKey = "dialogId"

    public static let defaultKeychainService = "one.ayugram.ios.history.db"

    private struct DialogCacheKey: Hashable, Sendable {
        let userId: Int64
        let dialogId: Int64
    }

    private final class SharedBox: @unchecked Sendable {
        let lock = NSLock()
        let defaultInstance: AyuHistoryManager = {
            let env = ProcessInfo.processInfo.environment
            let isRunningTests = env["XCTestConfigurationFilePath"] != nil
                || NSClassFromString("XCTestCase") != nil
            if isRunningTests {
                let ephemeralDirectory = FileManager.default.temporaryDirectory
                    .appendingPathComponent(
                        "ayugram-history-xctest-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)",
                        isDirectory: true
                    )
                return AyuHistoryManager(
                    databaseURL: ephemeralDirectory.appendingPathComponent("history.sqlite", isDirectory: false),
                    mediaDirectoryURL: ephemeralDirectory.appendingPathComponent("media", isDirectory: true),
                    secretStore: AyuInMemorySecretStore()
                )
            }
            return AyuHistoryManager()
        }()
        var overrideInstance: AyuHistoryManager?

        func current() -> AyuHistoryManager {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.overrideInstance ?? self.defaultInstance
        }

        func setOverride(_ manager: AyuHistoryManager?) {
            self.lock.lock()
            self.overrideInstance = manager
            self.lock.unlock()
        }

        func hasOverride() -> Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.overrideInstance != nil
        }
    }

    private static let sharedBox = SharedBox()

    public static var shared: AyuHistoryManager {
        return self.sharedBox.current()
    }

    public static var hasSharedOverrideForTesting: Bool {
        return self.sharedBox.hasOverride()
    }

    public static func setSharedForTesting(_ manager: AyuHistoryManager?) {
        self.sharedBox.setOverride(manager)
    }

    public let archiver: AyuMediaArchiver

    private let lock = NSLock()
    private let databaseURL: URL
    private let secretStore: any AyuSecretStoring
    private let notificationCenter: NotificationCenter

    private var store: AyuHistoryStore?
    private var deletedIdsCache: [DialogCacheKey: Set<Int64>] = [:]
    private var editedIdsCache: [DialogCacheKey: Set<Int64>] = [:]

    public init(
        databaseURL: URL = AyuSettingsStorage.historyDatabaseURL(),
        mediaDirectoryURL: URL = AyuSettingsStorage.mediaArchiveDirectoryURL(),
        secretStore: any AyuSecretStoring = AyuKeychainStore(service: AyuHistoryManager.defaultKeychainService),
        notificationCenter: NotificationCenter = .default
    ) {
        self.databaseURL = databaseURL
        self.archiver = AyuMediaArchiver(baseDirectoryURL: mediaDirectoryURL)
        self.secretStore = secretStore
        self.notificationCenter = notificationCenter
    }

    public init(
        store: AyuHistoryStore,
        archiver: AyuMediaArchiver = AyuMediaArchiver(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.databaseURL = URL(fileURLWithPath: store.databasePath)
        self.archiver = archiver
        self.secretStore = AyuInMemorySecretStore()
        self.notificationCenter = notificationCenter
        self.store = store
    }

    public func close() {
        self.lock.lock()
        self.store?.close()
        self.store = nil
        self.deletedIdsCache.removeAll()
        self.editedIdsCache.removeAll()
        self.lock.unlock()
    }

    // MARK: - Fast In-Memory Cache Lookups

    public func deletedMessageIds(userId: Int64, dialogId: Int64) -> Set<Int64> {
        let key = DialogCacheKey(userId: userId, dialogId: dialogId)
        self.lock.lock()
        defer { self.lock.unlock() }
        if let cached = self.deletedIdsCache[key] {
            return cached
        }
        guard let activeStore = try? self.ensureStoreUnlocked(),
              let ids = try? activeStore.fetchDeletedMessageIds(userId: userId, dialogId: dialogId) else {
            return []
        }
        self.deletedIdsCache[key] = ids
        return ids
    }

    public func isMessageDeleted(userId: Int64, dialogId: Int64, messageId: Int64) -> Bool {
        return self.deletedMessageIds(userId: userId, dialogId: dialogId).contains(messageId)
    }

    public func editedMessageIds(userId: Int64, dialogId: Int64) -> Set<Int64> {
        let key = DialogCacheKey(userId: userId, dialogId: dialogId)
        self.lock.lock()
        defer { self.lock.unlock() }
        if let cached = self.editedIdsCache[key] {
            return cached
        }
        guard let activeStore = try? self.ensureStoreUnlocked(),
              let ids = try? activeStore.fetchEditedMessageIds(userId: userId, dialogId: dialogId) else {
            return []
        }
        self.editedIdsCache[key] = ids
        return ids
    }

    public func editedMessageIds(userId: Int64, dialogId: Int64, in messageIds: [Int64]) -> Set<Int64> {
        guard !messageIds.isEmpty else {
            return []
        }
        let allEdited = self.editedMessageIds(userId: userId, dialogId: dialogId)
        if allEdited.isEmpty {
            return []
        }
        return allEdited.intersection(messageIds)
    }

    public func isMessageEdited(userId: Int64, dialogId: Int64, messageId: Int64) -> Bool {
        return self.editedMessageIds(userId: userId, dialogId: dialogId).contains(messageId)
    }

    public func invalidateCache(userId: Int64? = nil, dialogId: Int64? = nil) {
        self.lock.lock()
        defer { self.lock.unlock() }
        if userId == nil && dialogId == nil {
            self.deletedIdsCache.removeAll()
            self.editedIdsCache.removeAll()
            return
        }
        self.deletedIdsCache = self.deletedIdsCache.filter { key, _ in
            if let userId = userId, key.userId != userId {
                return true
            }
            if let dialogId = dialogId, key.dialogId != dialogId {
                return true
            }
            return false
        }
        self.editedIdsCache = self.editedIdsCache.filter { key, _ in
            if let userId = userId, key.userId != userId {
                return true
            }
            if let dialogId = dialogId, key.dialogId != dialogId {
                return true
            }
            return false
        }
    }

    // MARK: - Writes

    public func recordDeletedMessage(_ snapshot: AyuStoredMessageSnapshot) throws {
        let key = DialogCacheKey(userId: snapshot.userId, dialogId: snapshot.dialogId)
        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.recordDeletedMessage(snapshot)
            if var cached = self.deletedIdsCache[key] {
                cached.insert(snapshot.messageId)
                self.deletedIdsCache[key] = cached
            }
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        self.postDidChange(userId: snapshot.userId, dialogId: snapshot.dialogId)
    }

    /// Persists a batch of deleted messages in a single SQLCipher transaction, updates in-memory
    /// caches once, and posts a single coalesced `didChangeNotification` asynchronously on main.
    public func recordDeletedMessages(_ snapshots: [AyuStoredMessageSnapshot]) throws {
        guard !snapshots.isEmpty else {
            return
        }

        var distinctUserIds = Set<Int64>()
        var distinctDialogIds = Set<Int64>()

        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.recordDeletedMessages(snapshots)
            for snapshot in snapshots {
                distinctUserIds.insert(snapshot.userId)
                distinctDialogIds.insert(snapshot.dialogId)
                let key = DialogCacheKey(userId: snapshot.userId, dialogId: snapshot.dialogId)
                if var cached = self.deletedIdsCache[key] {
                    cached.insert(snapshot.messageId)
                    self.deletedIdsCache[key] = cached
                }
            }
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        let coalescedUserId = distinctUserIds.count == 1 ? distinctUserIds.first : nil
        let coalescedDialogId = distinctDialogIds.count == 1 ? distinctDialogIds.first : nil
        self.postDidChange(userId: coalescedUserId, dialogId: coalescedDialogId)
    }

    public func recordEditedMessage(_ snapshot: AyuStoredMessageSnapshot) throws {
        let key = DialogCacheKey(userId: snapshot.userId, dialogId: snapshot.dialogId)
        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.recordEditedMessage(snapshot)
            if var cached = self.editedIdsCache[key] {
                cached.insert(snapshot.messageId)
                self.editedIdsCache[key] = cached
            }
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        self.postDidChange(userId: snapshot.userId, dialogId: snapshot.dialogId)
    }

    public func recordDeletedDialog(
        userId: Int64,
        dialogId: Int64,
        peerId: Int64,
        entityCreateDate: Int64,
        topMessage: Int64 = 0
    ) throws {
        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.recordDeletedDialog(
                userId: userId,
                dialogId: dialogId,
                peerId: peerId,
                entityCreateDate: entityCreateDate,
                topMessage: topMessage
            )
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        self.postDidChange(userId: userId, dialogId: dialogId)
    }

    // MARK: - Queries

    public func fetchDeletedMessages(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64?
    ) throws -> [AyuStoredMessageSnapshot] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.fetchDeletedMessages(userId: userId, dialogId: dialogId, messageId: messageId)
    }

    public func fetchDeletedMessages(
        userId: Int64,
        dialogId: Int64,
        topicId: Int64? = nil,
        minMessageId: Int64? = nil,
        maxMessageId: Int64? = nil,
        limit: Int? = nil
    ) throws -> [AyuStoredMessageSnapshot] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.fetchDeletedMessages(
            userId: userId,
            dialogId: dialogId,
            topicId: topicId,
            minMessageId: minMessageId,
            maxMessageId: maxMessageId,
            limit: limit
        )
    }

    public func fetchEditedMessages(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64
    ) throws -> [AyuStoredMessageSnapshot] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.fetchEditedMessages(userId: userId, dialogId: dialogId, messageId: messageId)
    }

    public func fetchAllDialogsWithDeletedMessages(
        userId: Int64
    ) throws -> [(dialogId: Int64, count: Int, latestTimestamp: Int64)] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.fetchAllDialogsWithDeletedMessages(userId: userId)
    }

    public func historyStats(userId: Int64) throws -> AyuHistoryStats {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.historyStats(userId: userId)
    }

    // MARK: - Clearing & Media Archival

    public func removeDeletedMessage(userId: Int64, dialogId: Int64, messageId: Int64) throws {
        let key = DialogCacheKey(userId: userId, dialogId: dialogId)
        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.removeDeletedMessage(userId: userId, dialogId: dialogId, messageId: messageId)
            if var cached = self.deletedIdsCache[key] {
                cached.remove(messageId)
                self.deletedIdsCache[key] = cached
            }
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        self.postDidChange(userId: userId, dialogId: dialogId)
    }

    public func clearDeletedMessages(userId: Int64, dialogId: Int64, includeMedia: Bool = true) throws {
        let key = DialogCacheKey(userId: userId, dialogId: dialogId)
        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.clearDeletedMessages(userId: userId, dialogId: dialogId)
            self.deletedIdsCache[key] = []
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        if includeMedia {
            try? self.archiver.clearArchivedMedia(userId: userId, dialogId: dialogId)
        }
        self.postDidChange(userId: userId, dialogId: dialogId)
    }

    public func clearEditedMessages(userId: Int64, dialogId: Int64) throws {
        let key = DialogCacheKey(userId: userId, dialogId: dialogId)
        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.clearEditedMessages(userId: userId, dialogId: dialogId)
            self.editedIdsCache[key] = []
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        self.postDidChange(userId: userId, dialogId: dialogId)
    }

    public func clearAllHistory(userId: Int64, includeMedia: Bool = true) throws {
        self.lock.lock()
        do {
            let activeStore = try self.ensureStoreUnlocked()
            try activeStore.clearAllHistory(userId: userId)
            self.deletedIdsCache = self.deletedIdsCache.filter { $0.key.userId != userId }
            self.editedIdsCache = self.editedIdsCache.filter { $0.key.userId != userId }
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }

        if includeMedia {
            try? self.archiver.clearAllArchivedMedia(userId: userId)
        }
        self.postDidChange(userId: userId, dialogId: nil)
    }

    public func prepareArchiveFileURL(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        preferredFileName: String? = nil
    ) throws -> URL {
        return try self.archiver.prepareArchiveFileURL(
            userId: userId,
            dialogId: dialogId,
            messageId: messageId,
            preferredFileName: preferredFileName
        )
    }

    public func archiveMedia(
        from sourceURL: URL,
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        preferredFileName: String? = nil
    ) throws -> URL? {
        return try self.archiver.archiveMedia(
            from: sourceURL,
            userId: userId,
            dialogId: dialogId,
            messageId: messageId,
            preferredFileName: preferredFileName
        )
    }

    public func totalMediaArchiveSizeBytes(userId: Int64? = nil) -> Int64 {
        return self.archiver.totalArchiveSizeBytes(userId: userId)
    }

    // MARK: - Regex Filters & Exclusions (Shared Single SQLCipher Handle)

    public func fetchRegexFilters() throws -> [AyuRegexFilter] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.fetchRegexFilters()
    }

    public func upsertRegexFilter(_ filter: AyuRegexFilter) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        try activeStore.upsertRegexFilter(filter)
    }

    public func deleteRegexFilter(id: Data) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        try activeStore.deleteRegexFilter(id: id)
    }

    public func clearRegexFilters() throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        try activeStore.clearRegexFilters()
    }

    public func fetchGlobalFilterExclusions() throws -> [AyuFilterExclusion] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.fetchGlobalFilterExclusions()
    }

    public func addGlobalFilterExclusion(_ exclusion: AyuFilterExclusion) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        try activeStore.addGlobalFilterExclusion(exclusion)
    }

    public func removeGlobalFilterExclusion(_ exclusion: AyuFilterExclusion) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        try activeStore.removeGlobalFilterExclusion(exclusion)
    }

    public func applyFilterBackup(_ backup: AyuFilterBackup, replaceExisting: Bool = false) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        try activeStore.applyFilterBackup(backup, replaceExisting: replaceExisting)
    }

    public func exportFilterBackup(peers: [Int64: String] = [:]) throws -> AyuFilterBackup {
        self.lock.lock()
        defer { self.lock.unlock() }
        let activeStore = try self.ensureStoreUnlocked()
        return try activeStore.exportFilterBackup(peers: peers)
    }

    // MARK: - Lazy Initialization & Passphrase Management

    private func ensureStoreUnlocked() throws -> AyuHistoryStore {
        if let existing = self.store {
            return existing
        }

        let passphrase = self.resolveOrCreatePassphraseUnlocked()
        let path = self.databaseURL.path

        if let opened = try? AyuHistoryStore(databasePath: path, passphrase: passphrase) {
            self.store = opened
            return opened
        }

        if passphrase != nil,
           let openedUnencrypted = try? AyuHistoryStore(databasePath: path, passphrase: nil) {
            self.store = openedUnencrypted
            return openedUnencrypted
        }

        if path != ":memory:" {
            let fallbackURL = self.databaseURL
                .deletingLastPathComponent()
                .appendingPathComponent("history-fallback.sqlite", isDirectory: false)
            if let fallbackStore = try? AyuHistoryStore(databasePath: fallbackURL.path, passphrase: nil) {
                self.store = fallbackStore
                return fallbackStore
            }
        }

        let memoryStore = try AyuHistoryStore(databasePath: ":memory:", passphrase: nil)
        self.store = memoryStore
        return memoryStore
    }

    private func resolveOrCreatePassphraseUnlocked() -> String? {
        do {
            if let existing = try self.secretStore.string(forKey: .secret), !existing.isEmpty {
                return existing
            }
            guard let generated = Self.generateRandomHexKey(byteCount: 32) else {
                return nil
            }
            try self.secretStore.set(generated, forKey: .secret)
            return generated
        } catch {
            // Keychain may be unavailable on unsigned macOS test hosts or unentitled sideloads.
            return nil
        }
    }

    private static func generateRandomHexKey(byteCount: Int) -> String? {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            return nil
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func postDidChange(userId: Int64?, dialogId: Int64?) {
        DispatchQueue.main.async { [self] in
            var userInfo: [AnyHashable: Any] = [:]
            if let userId = userId {
                userInfo[Self.userIdUserInfoKey] = userId
            }
            if let dialogId = dialogId {
                userInfo[Self.dialogIdUserInfoKey] = dialogId
            }
            self.notificationCenter.post(
                name: Self.didChangeNotification,
                object: self,
                userInfo: userInfo.isEmpty ? nil : userInfo
            )
        }
    }
}
