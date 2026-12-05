import AyuCore
import AyuSettings
import Foundation
import sqlcipher
import XCTest

private final class LockedTestBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        self.lock.lock()
        defer { self.lock.unlock() }
        return body(&self.value)
    }

    var current: T {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.value
    }
}

private final class FailingSecretStore: AyuSecretStoring, Sendable {
    func string(forKey key: AyuSecretKey) throws -> String? {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }

    func set(_ value: String?, forKey key: AyuSecretKey) throws {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }

    func removeValue(forKey key: AyuSecretKey) throws {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }

    func removeAll() throws {
        throw AyuKeychainError.unexpectedStatus(-34018)
    }
}

final class AyuCoreRuntimeTests: XCTestCase {
    // MARK: - AyuDialogId

    func testDialogIdCanonicalDesktopSignConvention() {
        XCTAssertEqual(AyuDialogId.user(123_456_789).dialogId, 123_456_789)
        XCTAssertEqual(AyuDialogId.user(-123_456_789).dialogId, 123_456_789)
        XCTAssertEqual(AyuDialogId.user(123_456_789).accountKey, "123456789")

        XCTAssertEqual(AyuDialogId.basicGroup(987_654_321).dialogId, -987_654_321)
        XCTAssertEqual(AyuDialogId.basicGroup(-987_654_321).dialogId, -987_654_321)

        // Channels NEVER receive the -100 Bot API offset in persisted dialogId.
        XCTAssertEqual(AyuDialogId.channel(1_987_654_321).dialogId, -1_987_654_321)
        XCTAssertEqual(AyuDialogId.channel(-1_987_654_321).dialogId, -1_987_654_321)

        // Static convenience helpers.
        XCTAssertEqual(AyuDialogId.userDialogId(42), 42)
        XCTAssertEqual(AyuDialogId.basicGroupDialogId(42), -42)
        XCTAssertEqual(AyuDialogId.channelDialogId(42), -42)

        // Safe handling of Int64.min.
        XCTAssertEqual(AyuDialogId.user(Int64.min).bareId, 0)
        XCTAssertEqual(AyuDialogId.channel(Int64.min).dialogId, 0)
    }

    func testDialogIdDisplayFormattingModes() {
        let user = AyuDialogId.user(123_456_789)
        let group = AyuDialogId.basicGroup(987_654_321)
        let channel = AyuDialogId.channel(1_987_654_321)
        let shortChannel = AyuDialogId.channel(123_456)

        // 0 = Hidden
        XCTAssertNil(user.formattedDisplayId(showPeerId: 0))
        XCTAssertNil(group.formattedDisplayId(showPeerId: 0))
        XCTAssertNil(channel.formattedDisplayId(showPeerId: 0))

        // 1 = TelegramApi (bare positive ID, matching Desktop ayu_profile_values.cpp)
        XCTAssertEqual(user.formattedDisplayId(showPeerId: 1), "123456789")
        XCTAssertEqual(group.formattedDisplayId(showPeerId: 1), "987654321")
        XCTAssertEqual(channel.formattedDisplayId(showPeerId: 1), "1987654321")

        // 2 = BotApi
        XCTAssertEqual(user.formattedDisplayId(showPeerId: 2), "123456789")
        XCTAssertEqual(group.formattedDisplayId(showPeerId: 2), "-987654321")
        XCTAssertEqual(channel.formattedDisplayId(showPeerId: 2), "-1001987654321")
        XCTAssertEqual(shortChannel.formattedDisplayId(showPeerId: 2), "-1000000123456")

        // Out-of-bounds showPeerId falls back to BotApi.
        XCTAssertEqual(channel.formattedDisplayId(showPeerId: 99), "-1001987654321")

        var config = AyuConfiguration()
        config.showPeerId = 1
        XCTAssertEqual(channel.formattedDisplayId(configuration: config), "1987654321")
    }

    // MARK: - AyuGhostPolicy & AyuGhostRuntime

    func testToggledGhostModeSettingsRespectsLocksAndPredicates() {
        let defaults = AyuGhostModeAccountSettings()
        XCTAssertFalse(AyuGhostPolicy.isGhostModeActive(defaults))
        XCTAssertEqual(AyuGhostPolicy.activeGhostFlagCount(defaults), 0)

        let enabled = AyuGhostPolicy.toggledGhostModeSettings(defaults, enable: true)
        XCTAssertTrue(AyuGhostPolicy.isGhostModeActive(enabled))
        XCTAssertEqual(AyuGhostPolicy.activeGhostFlagCount(enabled), 5)
        XCTAssertFalse(AyuGhostPolicy.shouldSendReadMessages(enabled))
        XCTAssertFalse(AyuGhostPolicy.shouldSendReadStories(enabled))
        XCTAssertFalse(AyuGhostPolicy.shouldSendOnlinePackets(enabled))
        XCTAssertFalse(AyuGhostPolicy.shouldSendUploadProgress(enabled))
        XCTAssertTrue(AyuGhostPolicy.shouldSendOfflinePacketAfterOnline(enabled))
        XCTAssertTrue(AyuGhostPolicy.shouldMarkReadAfterSend(enabled))
        XCTAssertTrue(AyuGhostPolicy.shouldMarkReadAfterAction(enabled))

        let disabled = AyuGhostPolicy.toggledGhostModeSettings(enabled, enable: false)
        XCTAssertFalse(AyuGhostPolicy.isGhostModeActive(disabled))
        XCTAssertEqual(AyuGhostPolicy.activeGhostFlagCount(disabled), 0)
        XCTAssertFalse(AyuGhostPolicy.shouldMarkReadAfterSend(disabled))
        XCTAssertFalse(AyuGhostPolicy.shouldMarkReadAfterAction(disabled))

        // Locked flags must not be flipped when toggling.
        var locked = AyuGhostModeAccountSettings(
            sendReadMessages: true,
            sendReadStories: true,
            sendOnlinePackets: true,
            sendUploadProgress: true,
            sendOfflinePacketAfterOnline: false,
            markReadAfterAction: false,
            useScheduledMessages: true,
            sendWithoutSound: 1,
            sendReadMessagesLocked: true,
            sendOfflinePacketAfterOnlineLocked: true
        )
        locked = AyuGhostPolicy.toggledGhostModeSettings(locked, enable: true)
        XCTAssertTrue(locked.sendReadMessages) // stayed true because locked
        XCTAssertFalse(locked.sendOfflinePacketAfterOnline) // stayed false because locked
        XCTAssertFalse(locked.sendReadStories)
        XCTAssertFalse(locked.sendOnlinePackets)
        XCTAssertFalse(locked.sendUploadProgress)
        XCTAssertTrue(AyuGhostPolicy.isGhostModeActive(locked))
        XCTAssertFalse(AyuGhostPolicy.shouldMarkReadAfterSend(locked)) // markReadAfterAction == false
        XCTAssertTrue(AyuGhostPolicy.isUseScheduledMessages(locked))
        XCTAssertTrue(AyuGhostPolicy.shouldSendWithoutSound(locked))

        // Schedule delay calculation parity.
        XCTAssertEqual(AyuGhostPolicy.scheduleDelaySeconds(), 12)
        XCTAssertEqual(AyuGhostPolicy.scheduleDelaySeconds(mediaBytes: 0, useProxy: true), 15)
        XCTAssertEqual(AyuGhostPolicy.scheduleDelaySeconds(mediaBytes: 1_048_576, useProxy: false), 19)
    }

    func testGhostRuntimeOverridesToggleAndReadBypassRegistry() throws {
        AyuGhostRuntime.clearAllowedReads()
        defer { AyuGhostRuntime.clearAllowedReads() }

        var ghostConfig = AyuConfiguration()
        ghostConfig.useGlobalGhostMode = true
        ghostConfig.ghostModeSettings["0"] = AyuGhostPolicy.toggledGhostModeSettings(
            AyuGhostModeAccountSettings(useScheduledMessages: true, sendWithoutSound: 1),
            enable: true
        )

        try AyuGhostRuntime.withOverrideConfiguration(ghostConfig) {
            XCTAssertTrue(AyuGhostRuntime.isGhostModeActive(accountUserId: "1001"))
            XCTAssertFalse(AyuGhostRuntime.shouldSendReadMessages(accountUserId: "1001"))
            XCTAssertFalse(AyuGhostRuntime.shouldSendReadMessages(accountUserId: "1001", dialogId: -500))
            XCTAssertFalse(AyuGhostRuntime.shouldSendReadStories(accountUserId: "1001"))
            XCTAssertFalse(AyuGhostRuntime.shouldSendOnlinePackets(accountUserId: "1001"))
            XCTAssertFalse(AyuGhostRuntime.shouldSendUploadProgress(accountUserId: "1001"))
            XCTAssertTrue(AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: "1001"))
            XCTAssertTrue(AyuGhostRuntime.shouldMarkReadAfterSend(accountUserId: "1001"))
            XCTAssertTrue(AyuGhostRuntime.isUseScheduledMessages(accountUserId: "1001"))
            XCTAssertTrue(AyuGhostRuntime.shouldSendWithoutSound(accountUserId: "1001"))

            // Explicit one-shot read bypass allows only the matching (accountUserId, dialogId).
            AyuGhostRuntime.allowReadOnce(accountUserId: "1001", dialogId: -500, ttl: 5.0)
            XCTAssertTrue(AyuGhostRuntime.isReadExplicitlyAllowed(accountUserId: "1001", dialogId: -500))
            XCTAssertFalse(AyuGhostRuntime.isReadExplicitlyAllowed(accountUserId: "1001", dialogId: -501))
            XCTAssertFalse(AyuGhostRuntime.isReadExplicitlyAllowed(accountUserId: "2002", dialogId: -500))

            // Non-consuming check remains true.
            XCTAssertTrue(AyuGhostRuntime.shouldSendReadMessages(accountUserId: "1001", dialogId: -500, consumeBypass: false))
            XCTAssertTrue(AyuGhostRuntime.isReadExplicitlyAllowed(accountUserId: "1001", dialogId: -500))

            // Consuming check succeeds once, then clears.
            XCTAssertTrue(AyuGhostRuntime.shouldSendReadMessages(accountUserId: "1001", dialogId: -500, consumeBypass: true))
            XCTAssertFalse(AyuGhostRuntime.isReadExplicitlyAllowed(accountUserId: "1001", dialogId: -500))
            XCTAssertFalse(AyuGhostRuntime.consumeAllowedRead(accountUserId: "1001", dialogId: -500))
            XCTAssertFalse(AyuGhostRuntime.shouldSendReadMessages(accountUserId: "1001", dialogId: -500, consumeBypass: true))

            // Short TTL expires cleanly.
            AyuGhostRuntime.allowReadOnce(accountUserId: "1001", dialogId: -600, ttl: 0.05)
            XCTAssertTrue(AyuGhostRuntime.isReadExplicitlyAllowed(accountUserId: "1001", dialogId: -600))
            Thread.sleep(forTimeInterval: 0.08)
            XCTAssertFalse(AyuGhostRuntime.isReadExplicitlyAllowed(accountUserId: "1001", dialogId: -600))
            XCTAssertFalse(AyuGhostRuntime.consumeAllowedRead(accountUserId: "1001", dialogId: -600))

            // Toggle turns Ghost Mode off on the override configuration.
            let afterToggleOff = try AyuGhostRuntime.toggleGhostMode(forAccountUserId: "1001")
            XCTAssertFalse(afterToggleOff)
            XCTAssertTrue(AyuGhostRuntime.shouldSendReadMessages(accountUserId: "1001"))

            // Toggle back on.
            let afterToggleOn = try AyuGhostRuntime.toggleGhostMode(forAccountUserId: "1001")
            XCTAssertTrue(afterToggleOn)
            XCTAssertFalse(AyuGhostRuntime.shouldSendReadMessages(accountUserId: "1001"))
        }
    }

    func testGhostRuntimeTogglePersistsViaSharedSettingsManager() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-ghost-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let previousStorage = AyuSettingsManager.shared.currentStorage
        let testStorage = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("settings.json"))
        AyuSettingsManager.shared.replaceStorageForTesting(testStorage)
        AyuGhostRuntime.setOverrideConfigurationForTesting(nil)
        defer {
            AyuSettingsManager.shared.replaceStorageForTesting(previousStorage)
        }

        XCTAssertFalse(AyuGhostRuntime.isGhostModeActive(accountUserId: "777"))
        let nowActive = try AyuGhostRuntime.toggleGhostMode(forAccountUserId: "777")
        XCTAssertTrue(nowActive)
        XCTAssertTrue(AyuGhostRuntime.isGhostModeActive(accountUserId: "777"))

        // Persisted to disk under global key "0".
        let diskConfig = testStorage.load()
        XCTAssertTrue(AyuGhostPolicy.evaluate(configuration: diskConfig, accountUserId: "777").isGhostModeActive)
    }

    // MARK: - AyuHistoryStore v102 Migration, Deduplication & Queries

    func testHistoryStoreMigratesV101ToV102IdempotentlyWithoutDataLoss() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-migrate-v101-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let dbPath = tempDir.appendingPathComponent("history.sqlite").path
        let passphrase = "migration-passphrase"

        // Build an authentic v101 SQLCipher database with only v101 columns.
        var rawHandle: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(dbPath, &rawHandle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        let db = try XCTUnwrap(rawHandle)
        let v101Setup = """
        PRAGMA key = '\(passphrase)';
        CREATE TABLE DeletedMessage (
            fakeId INTEGER PRIMARY KEY AUTOINCREMENT,
            userId INTEGER NOT NULL,
            dialogId INTEGER NOT NULL,
            topicId INTEGER NOT NULL DEFAULT 0,
            messageId INTEGER NOT NULL,
            peerId INTEGER NOT NULL,
            fromId INTEGER NOT NULL,
            date INTEGER NOT NULL,
            editDate INTEGER NOT NULL DEFAULT 0,
            entityCreateDate INTEGER NOT NULL,
            text TEXT NOT NULL DEFAULT '',
            mediaPath TEXT
        );
        CREATE TABLE EditedMessage (
            fakeId INTEGER PRIMARY KEY AUTOINCREMENT,
            userId INTEGER NOT NULL,
            dialogId INTEGER NOT NULL,
            topicId INTEGER NOT NULL DEFAULT 0,
            messageId INTEGER NOT NULL,
            peerId INTEGER NOT NULL,
            fromId INTEGER NOT NULL,
            date INTEGER NOT NULL,
            editDate INTEGER NOT NULL DEFAULT 0,
            entityCreateDate INTEGER NOT NULL,
            text TEXT NOT NULL DEFAULT '',
            mediaPath TEXT
        );
        INSERT INTO DeletedMessage (userId, dialogId, topicId, messageId, peerId, fromId, date, editDate, entityCreateDate, text, mediaPath)
        VALUES (100, -200, 0, 10, -200, 300, 1700000000, 0, 1700000010, 'Legacy v101 deleted', 'legacy.jpg');
        INSERT INTO EditedMessage (userId, dialogId, topicId, messageId, peerId, fromId, date, editDate, entityCreateDate, text, mediaPath)
        VALUES (100, -200, 0, 11, -200, 300, 1700000001, 1700000005, 1700000006, 'Legacy v101 edit', NULL);
        PRAGMA user_version = 101;
        """
        XCTAssertEqual(sqlite3_exec(db, v101Setup, nil, nil, nil), SQLITE_OK)
        sqlite3_close_v2(db)

        // Open with v102 AyuHistoryStore -> migrates seamlessly.
        let migrated = try AyuHistoryStore(databasePath: dbPath, passphrase: passphrase)
        XCTAssertEqual(try migrated.currentUserVersion(), 102)

        let legacyDeleted = try migrated.fetchDeletedMessages(userId: 100, dialogId: -200, messageId: 10)
        XCTAssertEqual(legacyDeleted.count, 1)
        XCTAssertEqual(legacyDeleted[0].text, "Legacy v101 deleted")
        XCTAssertEqual(legacyDeleted[0].mediaPath, "legacy.jpg")
        XCTAssertNil(legacyDeleted[0].authorName)
        XCTAssertFalse(legacyDeleted[0].isOutgoing)
        XCTAssertEqual(legacyDeleted[0].replyToMsgId, 0)

        let legacyEdited = try migrated.fetchEditedMessages(userId: 100, dialogId: -200, messageId: 11)
        XCTAssertEqual(legacyEdited.count, 1)
        XCTAssertEqual(legacyEdited[0].text, "Legacy v101 edit")

        // Write a full v102 snapshot using all new columns.
        let v102Snapshot = AyuStoredMessageSnapshot(
            userId: 100,
            dialogId: -200,
            topicId: 7,
            messageId: 12,
            peerId: -200,
            fromId: 301,
            date: 1_700_000_100,
            editDate: 1_700_000_110,
            entityCreateDate: 1_700_000_120,
            text: "Rich v102 message",
            mediaPath: "/media/12_photo.jpg",
            authorName: "Alice",
            isOutgoing: true,
            replyToMsgId: 9,
            groupedId: 888_999,
            mediaType: "photo",
            mimeType: "image/jpeg",
            fileName: "photo.jpg",
            entitiesJson: "[{\"type\":\"bold\",\"offset\":0,\"length\":4}]"
        )
        try migrated.recordDeletedMessage(v102Snapshot)
        migrated.close()

        // Reopen again to verify idempotent migration and full v102 round-trip.
        let reopened = try AyuHistoryStore(databasePath: dbPath, passphrase: passphrase)
        defer { reopened.close() }
        XCTAssertEqual(try reopened.currentUserVersion(), 102)
        XCTAssertEqual(try reopened.fetchDeletedMessages(userId: 100, dialogId: -200, messageId: 12), [v102Snapshot])
    }

    func testHistoryStoreDeduplicationWindowQueriesAndStats() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-store-queries-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbPath = tempDir.appendingPathComponent("history.sqlite").path
        let store = try AyuHistoryStore(databasePath: dbPath, passphrase: "secret")
        defer { store.close() }

        // Deleted message deduplication & richer-field enrichment.
        let sparse = AyuStoredMessageSnapshot(
            userId: 1,
            dialogId: -10,
            topicId: 2,
            messageId: 100,
            peerId: -10,
            fromId: 50,
            date: 1000,
            entityCreateDate: 1010,
            text: ""
        )
        try store.recordDeletedMessage(sparse)
        try store.recordDeletedMessage(sparse) // duplicate no-op

        let richer = AyuStoredMessageSnapshot(
            userId: 1,
            dialogId: -10,
            topicId: 2,
            messageId: 100,
            peerId: -10,
            fromId: 50,
            date: 1000,
            entityCreateDate: 1015,
            text: "Enriched caption",
            mediaPath: "/archived/100_pic.jpg",
            authorName: "Bob",
            mediaType: "photo"
        )
        try store.recordDeletedMessage(richer)

        // Sparser snapshot afterwards must NOT downgrade stored fields.
        try store.recordDeletedMessage(sparse)

        let fetched100 = try store.fetchDeletedMessages(userId: 1, dialogId: -10, messageId: 100)
        XCTAssertEqual(fetched100.count, 1)
        XCTAssertEqual(fetched100[0].text, "Enriched caption")
        XCTAssertEqual(fetched100[0].mediaPath, "/archived/100_pic.jpg")
        XCTAssertEqual(fetched100[0].authorName, "Bob")

        // Additional deleted messages across topics & dialogs for window/range queries.
        for (msgId, topicId, createDate) in [(Int64(101), Int64(2), Int64(1020)), (Int64(105), Int64(3), Int64(1050)), (Int64(110), Int64(2), Int64(1100))] {
            try store.recordDeletedMessage(
                AyuStoredMessageSnapshot(
                    userId: 1,
                    dialogId: -10,
                    topicId: topicId,
                    messageId: msgId,
                    peerId: -10,
                    fromId: 50,
                    date: createDate - 5,
                    entityCreateDate: createDate,
                    text: "msg-\(msgId)"
                )
            )
        }
        try store.recordDeletedMessage(
            AyuStoredMessageSnapshot(
                userId: 1,
                dialogId: 99,
                messageId: 5,
                peerId: 99,
                fromId: 99,
                date: 2000,
                entityCreateDate: 2005,
                text: "other dialog"
            )
        )

        // Window query with topic, inclusive bounds, and limit (selects newest 2 in [100, 110], ascending).
        let topic2Range = try store.fetchDeletedMessages(
            userId: 1,
            dialogId: -10,
            topicId: 2,
            minMessageId: 100,
            maxMessageId: 110,
            limit: 2
        )
        XCTAssertEqual(topic2Range.map(\.messageId), [101, 110])

        let allTopicsRange = try store.fetchDeletedMessages(
            userId: 1,
            dialogId: -10,
            topicId: nil,
            minMessageId: 101,
            maxMessageId: 105
        )
        XCTAssertEqual(allTopicsRange.map(\.messageId), [101, 105])

        XCTAssertEqual(try store.fetchDeletedMessageIds(userId: 1, dialogId: -10), Set([100, 101, 105, 110]))

        // All dialogs with deleted messages ordered by latestTimestamp DESC.
        let dialogs = try store.fetchAllDialogsWithDeletedMessages(userId: 1)
        XCTAssertEqual(dialogs.count, 2)
        XCTAssertEqual(dialogs[0].dialogId, 99)
        XCTAssertEqual(dialogs[0].count, 1)
        XCTAssertEqual(dialogs[0].latestTimestamp, 2005)
        XCTAssertEqual(dialogs[1].dialogId, -10)
        XCTAssertEqual(dialogs[1].count, 4)
        XCTAssertEqual(dialogs[1].latestTimestamp, 1100)

        // Edited message back-to-back deduplication.
        let editV1 = AyuStoredMessageSnapshot(
            userId: 1, dialogId: -10, messageId: 200, peerId: -10, fromId: 50,
            date: 1000, editDate: 1100, entityCreateDate: 1101, text: "v1"
        )
        let editV2 = AyuStoredMessageSnapshot(
            userId: 1, dialogId: -10, messageId: 200, peerId: -10, fromId: 50,
            date: 1000, editDate: 1200, entityCreateDate: 1201, text: "v2"
        )
        let editV3Revert = AyuStoredMessageSnapshot(
            userId: 1, dialogId: -10, messageId: 200, peerId: -10, fromId: 50,
            date: 1000, editDate: 1300, entityCreateDate: 1301, text: "v1"
        )
        try store.recordEditedMessage(editV1)
        try store.recordEditedMessage(editV1) // back-to-back duplicate skipped
        try store.recordEditedMessage(editV2)
        try store.recordEditedMessage(editV2) // back-to-back duplicate skipped
        try store.recordEditedMessage(editV3Revert) // revert to v1 is NOT a back-to-back duplicate

        let revisions = try store.fetchEditedMessages(userId: 1, dialogId: -10, messageId: 200)
        XCTAssertEqual(revisions.map(\.text), ["v1", "v2", "v1"])

        // Batch edited lookup across >500 chunk boundary.
        let queryIds = (Int64(1)...Int64(650)).map { $0 }
        XCTAssertEqual(try store.fetchEditedMessageIds(userId: 1, dialogId: -10, messageIds: queryIds), Set([200]))
        XCTAssertEqual(try store.fetchEditedMessageIds(userId: 1, dialogId: -10, messageIds: []), Set())

        // Deleted dialog recording & dedup update.
        try store.recordDeletedDialog(userId: 1, dialogId: -10, peerId: -10, entityCreateDate: 3000, topMessage: 110)
        try store.recordDeletedDialog(userId: 1, dialogId: -10, peerId: -10, entityCreateDate: 3100, topMessage: 115)
        let deletedDialogs = try store.fetchDeletedDialogs(userId: 1)
        XCTAssertEqual(deletedDialogs.count, 1)
        XCTAssertEqual(deletedDialogs[0].topMessage, 115)

        // Stats.
        let stats = try store.historyStats(userId: 1)
        XCTAssertEqual(stats.deletedCount, 5)
        XCTAssertEqual(stats.editedCount, 3)
        XCTAssertGreaterThan(stats.databaseSizeBytes, 0)

        // Clear per-dialog and all.
        try store.clearDeletedMessages(userId: 1, dialogId: -10)
        XCTAssertEqual(try store.fetchDeletedMessageIds(userId: 1, dialogId: -10), Set())
        XCTAssertEqual(try store.fetchDeletedMessageIds(userId: 1, dialogId: 99), Set([5]))

        try store.clearEditedMessages(userId: 1, dialogId: -10)
        XCTAssertEqual(try store.fetchEditedMessages(userId: 1, dialogId: -10, messageId: 200), [])

        try store.clearAllHistory(userId: 1)
        let clearedStats = try store.historyStats(userId: 1)
        XCTAssertEqual(clearedStats.deletedCount, 0)
        XCTAssertEqual(clearedStats.editedCount, 0)
        XCTAssertEqual(try store.fetchDeletedDialogs(userId: 1).count, 0)
    }

    // MARK: - AyuMediaArchiver

    func testMediaArchiverPoliciesAndFileOperations() throws {
        var config = AyuConfiguration()

        // Default Desktop semantics: saveDeletedMessages=true, saveMessagesHistory=true, saveForBots=false.
        XCTAssertTrue(AyuMediaArchiver.shouldSaveDeletedMessage(configuration: config, peerKind: .privateChat))
        XCTAssertFalse(AyuMediaArchiver.shouldSaveDeletedMessage(configuration: config, peerKind: .bot))
        XCTAssertTrue(AyuMediaArchiver.shouldSaveDeletedMessage(configuration: config, peerKind: .publicChannel))

        XCTAssertTrue(AyuMediaArchiver.shouldSaveEditedMessage(configuration: config, peerKind: .privateGroup))
        XCTAssertFalse(AyuMediaArchiver.shouldSaveEditedMessage(configuration: config, peerKind: .bot))

        // Media archival per-peer defaults.
        XCTAssertTrue(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .privateChat))
        XCTAssertFalse(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .bot))
        XCTAssertFalse(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .publicGroup))
        XCTAssertTrue(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .privateGroup))
        XCTAssertFalse(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .publicChannel))
        XCTAssertTrue(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .privateChannel))

        config.saveForBots = true
        XCTAssertTrue(AyuMediaArchiver.shouldSaveDeletedMessage(configuration: config, peerKind: .bot))
        XCTAssertTrue(AyuMediaArchiver.shouldSaveEditedMessage(configuration: config, peerKind: .bot))
        XCTAssertTrue(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .bot))

        config.saveDeletedMessages = false
        config.saveMessagesHistory = false
        XCTAssertFalse(AyuMediaArchiver.shouldSaveDeletedMessage(configuration: config, peerKind: .privateChat))
        XCTAssertFalse(AyuMediaArchiver.shouldSaveEditedMessage(configuration: config, peerKind: .privateChat))
        XCTAssertFalse(AyuMediaArchiver.shouldArchiveMedia(configuration: config, peerKind: .privateChat))

        // Filename sanitization.
        XCTAssertEqual(AyuMediaArchiver.sanitizeFileName("../../evil/my:photo?.jpg"), "my_photo_.jpg")
        XCTAssertEqual(AyuMediaArchiver.sanitizeFileName("...hidden"), "hidden")
        XCTAssertEqual(AyuMediaArchiver.sanitizeFileName(nil), "media")
        XCTAssertEqual(AyuMediaArchiver.maxArchivedFileBytes, 50 * 1024 * 1024)

        // Atomic copy, size skip, size reporting, and cleanup.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-media-archiver-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let archiver = AyuMediaArchiver(baseDirectoryURL: tempDir.appendingPathComponent("media", isDirectory: true))
        let srcSmall = tempDir.appendingPathComponent("sample.bin")
        let smallPayload = Data(repeating: 0xAB, count: 512)
        try smallPayload.write(to: srcSmall)

        let archivedURL = try XCTUnwrap(
            try archiver.archiveMedia(
                from: srcSmall,
                userId: 10,
                dialogId: -20,
                messageId: 30,
                preferredFileName: "../photo:1.jpg"
            )
        )
        XCTAssertEqual(archivedURL.lastPathComponent, "30_photo_1.jpg")
        XCTAssertEqual(try Data(contentsOf: archivedURL), smallPayload)
        XCTAssertEqual(archiver.totalArchiveSizeBytes(userId: 10), 512)
        XCTAssertEqual(archiver.totalArchiveSizeBytes(), 512)

        // File larger than maxBytes is skipped (returns nil).
        let srcOversized = tempDir.appendingPathComponent("oversized.bin")
        try Data(repeating: 0xCD, count: 2048).write(to: srcOversized)
        let skipped = try archiver.archiveMedia(
            from: srcOversized,
            userId: 10,
            dialogId: -20,
            messageId: 31,
            maxBytes: 1024
        )
        XCTAssertNil(skipped)

        // Missing source returns nil.
        XCTAssertNil(try archiver.archiveMedia(from: tempDir.appendingPathComponent("missing.bin"), userId: 10, dialogId: -20, messageId: 32))

        // Per-dialog cleanup.
        try archiver.clearArchivedMedia(userId: 10, dialogId: -20)
        XCTAssertEqual(archiver.totalArchiveSizeBytes(userId: 10), 0)
    }

    // MARK: - AyuHistoryManager

    func testHistoryManagerCacheNotificationsAndLazyKeychainFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-history-mgr-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let center = NotificationCenter()
        let dbURL = tempDir.appendingPathComponent("history.sqlite")
        let mediaURL = tempDir.appendingPathComponent("media", isDirectory: true)
        let secretStore = AyuInMemorySecretStore()

        let manager = AyuHistoryManager(
            databaseURL: dbURL,
            mediaDirectoryURL: mediaURL,
            secretStore: secretStore,
            notificationCenter: center
        )

        let notified = LockedTestBox<(userIds: [Int64], dialogIds: [Int64])>(([], []))
        let twoNotifications = self.expectation(description: "Two async historyDidChange notifications")
        twoNotifications.expectedFulfillmentCount = 2
        let observer = center.addObserver(
            forName: AyuHistoryManager.didChangeNotification,
            object: manager,
            queue: nil
        ) { note in
            XCTAssertTrue(Thread.isMainThread)
            let uid = note.userInfo?[AyuHistoryManager.userIdUserInfoKey] as? Int64
            let did = note.userInfo?[AyuHistoryManager.dialogIdUserInfoKey] as? Int64
            notified.withLock { state in
                if let uid = uid {
                    state.userIds.append(uid)
                }
                if let did = did {
                    state.dialogIds.append(did)
                }
            }
            // Re-entrant read inside observer must not deadlock.
            _ = manager.deletedMessageIds(userId: 42, dialogId: -100)
            twoNotifications.fulfill()
        }
        defer { center.removeObserver(observer) }

        // Prime empty cache first.
        XCTAssertFalse(manager.isMessageDeleted(userId: 42, dialogId: -100, messageId: 1))
        XCTAssertFalse(manager.isMessageEdited(userId: 42, dialogId: -100, messageId: 2))

        // Archive media & record deleted + edited messages.
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let srcMedia = tempDir.appendingPathComponent("clip.jpg")
        try Data(repeating: 0x55, count: 256).write(to: srcMedia)
        let archived = try manager.archiveMedia(from: srcMedia, userId: 42, dialogId: -100, messageId: 1)
        XCTAssertNotNil(archived)

        try manager.recordDeletedMessage(
            AyuStoredMessageSnapshot(
                userId: 42,
                dialogId: -100,
                messageId: 1,
                peerId: -100,
                fromId: 99,
                date: 1000,
                entityCreateDate: 1010,
                text: "Deleted via manager",
                mediaPath: archived?.path
            )
        )
        try manager.recordEditedMessage(
            AyuStoredMessageSnapshot(
                userId: 42,
                dialogId: -100,
                messageId: 2,
                peerId: -100,
                fromId: 99,
                date: 1000,
                editDate: 1020,
                entityCreateDate: 1025,
                text: "Before edit"
            )
        )

        // Cache updated immediately without needing DB re-query.
        XCTAssertTrue(manager.isMessageDeleted(userId: 42, dialogId: -100, messageId: 1))
        XCTAssertTrue(manager.isMessageEdited(userId: 42, dialogId: -100, messageId: 2))
        XCTAssertEqual(manager.editedMessageIds(userId: 42, dialogId: -100, in: [1, 2, 3]), Set([2]))

        self.wait(for: [twoNotifications], timeout: 2.0)
        XCTAssertEqual(notified.current.userIds, [42, 42])
        XCTAssertEqual(notified.current.dialogIds, [-100, -100])

        // Verify a 32-byte random hex (64-char) passphrase was lazily generated and stored in secretStore.
        let storedPassphrase = try XCTUnwrap(try secretStore.string(forKey: .secret))
        XCTAssertEqual(storedPassphrase.count, 64)
        manager.close()

        // Second manager with same secretStore decrypts & reads persisted messages cleanly.
        let reopenedManager = AyuHistoryManager(
            databaseURL: dbURL,
            mediaDirectoryURL: mediaURL,
            secretStore: secretStore,
            notificationCenter: NotificationCenter()
        )
        defer { reopenedManager.close() }
        XCTAssertTrue(reopenedManager.isMessageDeleted(userId: 42, dialogId: -100, messageId: 1))
        XCTAssertEqual(try reopenedManager.fetchDeletedMessages(userId: 42, dialogId: -100).count, 1)

        // Clearing deleted messages also cleans archived media.
        XCTAssertEqual(reopenedManager.totalMediaArchiveSizeBytes(userId: 42), 256)
        try reopenedManager.clearDeletedMessages(userId: 42, dialogId: -100, includeMedia: true)
        XCTAssertFalse(reopenedManager.isMessageDeleted(userId: 42, dialogId: -100, messageId: 1))
        XCTAssertEqual(reopenedManager.totalMediaArchiveSizeBytes(userId: 42), 0)

        // Graceful fallback when Keychain is completely unavailable (unsigned macOS test host).
        let fallbackManager = AyuHistoryManager(
            databaseURL: tempDir.appendingPathComponent("fallback/history.sqlite"),
            mediaDirectoryURL: tempDir.appendingPathComponent("fallback/media", isDirectory: true),
            secretStore: FailingSecretStore(),
            notificationCenter: NotificationCenter()
        )
        defer { fallbackManager.close() }
        try fallbackManager.recordDeletedMessage(
            AyuStoredMessageSnapshot(
                userId: 7, dialogId: 8, messageId: 9, peerId: 8, fromId: 8,
                date: 500, entityCreateDate: 505, text: "Fallback works"
            )
        )
        XCTAssertTrue(fallbackManager.isMessageDeleted(userId: 7, dialogId: 8, messageId: 9))

        // Test shared injection, guard flag, & reset.
        XCTAssertFalse(AyuHistoryManager.hasSharedOverrideForTesting)
        AyuHistoryManager.setSharedForTesting(fallbackManager)
        XCTAssertTrue(AyuHistoryManager.hasSharedOverrideForTesting)
        XCTAssertTrue(AyuHistoryManager.shared === fallbackManager)
        AyuHistoryManager.setSharedForTesting(nil)
        XCTAssertFalse(AyuHistoryManager.hasSharedOverrideForTesting)
        XCTAssertFalse(AyuHistoryManager.shared === fallbackManager)
    }

    func testHistoryStoreLimitReturnsNewest200InAscendingOrderAndBatchedCommit() throws {
        let store = try AyuHistoryStore(databasePath: ":memory:")
        defer { store.close() }

        let snapshots = (Int64(1)...Int64(250)).map { msgId in
            AyuStoredMessageSnapshot(
                userId: 7,
                dialogId: -777,
                messageId: msgId,
                peerId: -777,
                fromId: 99,
                date: 1_700_000_000 + msgId,
                entityCreateDate: 1_700_001_000 + msgId,
                text: "msg-\(msgId)"
            )
        }
        try store.recordDeletedMessages(snapshots)

        // LIMIT 200 MUST return the newest 200 (51...250) in ascending chronological order.
        let newest200 = try store.fetchDeletedMessages(userId: 7, dialogId: -777, limit: 200)
        XCTAssertEqual(newest200.count, 200)
        XCTAssertEqual(newest200.map(\.messageId), Array(Int64(51)...Int64(250)))

        // Bounded window with LIMIT 10 returns newest 10 within [1, 120] in ascending order.
        let newest10InWindow = try store.fetchDeletedMessages(
            userId: 7,
            dialogId: -777,
            minMessageId: 1,
            maxMessageId: 120,
            limit: 10
        )
        XCTAssertEqual(newest10InWindow.map(\.messageId), Array(Int64(111)...Int64(120)))

        // Batched duplicate/enrichment upsert keeps row count at 250.
        try store.recordDeletedMessages([
            AyuStoredMessageSnapshot(
                userId: 7,
                dialogId: -777,
                messageId: 250,
                peerId: -777,
                fromId: 99,
                date: 1_700_000_250,
                entityCreateDate: 1_700_001_250,
                text: "msg-250-enriched",
                mediaPath: "/media/250.jpg"
            ),
        ])
        XCTAssertEqual(try store.historyStats(userId: 7).deletedCount, 250)
        let enriched = try store.fetchDeletedMessages(userId: 7, dialogId: -777, messageId: 250)
        XCTAssertEqual(enriched.first?.text, "msg-250-enriched")
        XCTAssertEqual(enriched.first?.mediaPath, "/media/250.jpg")
    }

    func testHistoryManagerBatchedNotificationCoalescingAndPrepareArchiveFileURL() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-batch-mgr-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let center = NotificationCenter()
        let store = try AyuHistoryStore(databasePath: ":memory:")
        let archiver = AyuMediaArchiver(baseDirectoryURL: tempDir.appendingPathComponent("media", isDirectory: true))
        let manager = AyuHistoryManager(store: store, archiver: archiver, notificationCenter: center)
        defer { manager.close() }

        // Prime cache before batch writes.
        XCTAssertTrue(manager.deletedMessageIds(userId: 42, dialogId: -100).isEmpty)
        XCTAssertTrue(manager.deletedMessageIds(userId: 42, dialogId: -200).isEmpty)

        let received = LockedTestBox<[(userId: Int64?, dialogId: Int64?)]>([])
        let batch1Expectation = self.expectation(description: "Single coalesced notification for single-dialog batch")
        let batch2Expectation = self.expectation(description: "Single coalesced notification for multi-dialog batch")

        let observer = center.addObserver(
            forName: AyuHistoryManager.didChangeNotification,
            object: manager,
            queue: nil
        ) { note in
            XCTAssertTrue(Thread.isMainThread)
            let uid = note.userInfo?[AyuHistoryManager.userIdUserInfoKey] as? Int64
            let did = note.userInfo?[AyuHistoryManager.dialogIdUserInfoKey] as? Int64
            let index = received.withLock { items -> Int in
                items.append((userId: uid, dialogId: did))
                return items.count
            }
            if index == 1 {
                batch1Expectation.fulfill()
            } else if index == 2 {
                batch2Expectation.fulfill()
            }
        }
        defer { center.removeObserver(observer) }

        // Single-dialog batch of 5 messages -> 1 notification with userId=42, dialogId=-100.
        let singleDialogBatch = (Int64(1)...Int64(5)).map { msgId in
            AyuStoredMessageSnapshot(
                userId: 42, dialogId: -100, messageId: msgId, peerId: -100, fromId: 1,
                date: 1000 + msgId, entityCreateDate: 2000 + msgId, text: "batch-\(msgId)"
            )
        }
        try manager.recordDeletedMessages(singleDialogBatch)
        XCTAssertEqual(manager.deletedMessageIds(userId: 42, dialogId: -100), Set([1, 2, 3, 4, 5]))
        self.wait(for: [batch1Expectation], timeout: 2.0)

        // Multi-dialog batch for same user -> 1 notification with userId=42, dialogId=nil.
        let multiDialogBatch = [
            AyuStoredMessageSnapshot(
                userId: 42, dialogId: -100, messageId: 6, peerId: -100, fromId: 1,
                date: 1006, entityCreateDate: 2006, text: "d1"
            ),
            AyuStoredMessageSnapshot(
                userId: 42, dialogId: -200, messageId: 1, peerId: -200, fromId: 2,
                date: 1007, entityCreateDate: 2007, text: "d2"
            ),
        ]
        try manager.recordDeletedMessages(multiDialogBatch)
        XCTAssertTrue(manager.isMessageDeleted(userId: 42, dialogId: -100, messageId: 6))
        XCTAssertTrue(manager.isMessageDeleted(userId: 42, dialogId: -200, messageId: 1))
        self.wait(for: [batch2Expectation], timeout: 2.0)

        let events = received.current
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].userId, 42)
        XCTAssertEqual(events[0].dialogId, -100)
        XCTAssertEqual(events[1].userId, 42)
        XCTAssertNil(events[1].dialogId)

        // Empty batch is a complete no-op.
        try manager.recordDeletedMessages([])

        // prepareArchiveFileURL creates directory and returns sanitized target URL.
        let preparedURL = try manager.prepareArchiveFileURL(
            userId: 42,
            dialogId: -100,
            messageId: 77,
            preferredFileName: "../../clip:final?.mp4"
        )
        XCTAssertEqual(preparedURL.lastPathComponent, "77_clip_final_.mp4")
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: preparedURL.deletingLastPathComponent().path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
    }
}
