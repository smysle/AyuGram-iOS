import AyuCore
import AyuSettings
import Foundation
import XCTest

private final class FilterTestLockedBox<T>: @unchecked Sendable {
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

final class AyuFilterManagerTests: XCTestCase {
    private func makeTestEnvironment() throws -> (
        historyManager: AyuHistoryManager,
        settingsManager: AyuSettingsManager,
        filterManager: AyuFilterManager,
        notificationCenter: NotificationCenter,
        tempDir: URL
    ) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-filter-tests-\(UUID().uuidString)", isDirectory: true)
        let store = try AyuHistoryStore(databasePath: ":memory:")
        let archiver = AyuMediaArchiver(baseDirectoryURL: tempDir.appendingPathComponent("media", isDirectory: true))
        let center = NotificationCenter()
        let historyManager = AyuHistoryManager(store: store, archiver: archiver, notificationCenter: NotificationCenter())
        let storage = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("settings.json"))
        let settingsManager = AyuSettingsManager(storage: storage, notificationCenter: NotificationCenter())
        let filterManager = AyuFilterManager(
            historyManager: historyManager,
            settingsManager: settingsManager,
            notificationCenter: center
        )
        return (historyManager, settingsManager, filterManager, center, tempDir)
    }

    // MARK: - SQLCipher CRUD, Cascade Delete & Backup v2 Round-Trip

    func testHistoryStoreRegexFilterCRUDCascadeAndBackupV2RoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-filter-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbPath = tempDir.appendingPathComponent("history.sqlite").path
        let passphrase = "filter-sqlcipher-passphrase"
        let store = try AyuHistoryStore(databasePath: dbPath, passphrase: passphrase)

        let idA = try XCTUnwrap(AyuFilterBackupCodec.parseFilterId("11111111-1111-1111-1111-111111111111"))
        let idB = try XCTUnwrap(AyuFilterBackupCodec.parseFilterId("22222222-2222-2222-2222-222222222222"))
        let idC = try XCTUnwrap(AyuFilterBackupCodec.parseFilterId("33333333-3333-3333-3333-333333333333"))

        let globalFilterA = AyuRegexFilter(
            id: idA,
            text: "crypto|airdrop",
            enabled: true,
            reversed: false,
            caseInsensitive: true,
            dialogId: nil
        )
        let globalFilterB = AyuRegexFilter(
            id: idB,
            text: "^\\[AD\\]",
            enabled: true,
            reversed: false,
            caseInsensitive: false,
            dialogId: nil
        )
        let dialogFilterC = AyuRegexFilter(
            id: idC,
            text: "urgent",
            enabled: true,
            reversed: true,
            caseInsensitive: true,
            dialogId: -1_987_654_321
        )

        try store.upsertRegexFilter(globalFilterA)
        try store.upsertRegexFilter(globalFilterB)
        try store.upsertRegexFilter(dialogFilterC)

        // Update existing filter via INSERT OR REPLACE.
        let updatedA = AyuRegexFilter(
            id: idA,
            text: "crypto|casino",
            enabled: true,
            reversed: false,
            caseInsensitive: true,
            dialogId: nil
        )
        try store.upsertRegexFilter(updatedA)

        // Add exclusions idempotently (duplicates must be ignored).
        let exclA1 = AyuFilterExclusion(dialogId: -100, filterId: idA)
        let exclA2 = AyuFilterExclusion(dialogId: -200, filterId: idA)
        let exclB1 = AyuFilterExclusion(dialogId: -100, filterId: idB)
        try store.addGlobalFilterExclusion(exclA1)
        try store.addGlobalFilterExclusion(exclA1) // duplicate no-op
        try store.addGlobalFilterExclusion(exclA2)
        try store.addGlobalFilterExclusion(exclB1)

        XCTAssertEqual(try store.fetchRegexFilters().count, 3)
        XCTAssertEqual(try store.fetchGlobalFilterExclusions(), [exclA1, exclA2, exclB1])

        // Reopen encrypted SQLCipher DB to confirm durability.
        store.close()
        let reopened = try AyuHistoryStore(databasePath: dbPath, passphrase: passphrase)
        defer { reopened.close() }

        XCTAssertEqual(try reopened.fetchRegexFilters(), [globalFilterB, dialogFilterC, updatedA])
        XCTAssertEqual(try reopened.fetchGlobalFilterExclusions(), [exclA1, exclA2, exclB1])

        // Export v2 backup -> encode JSON -> decode JSON -> apply into fresh store.
        let exportedBackup = try reopened.exportFilterBackup(peers: [-1_987_654_321: "news_channel"])
        XCTAssertEqual(exportedBackup.version, 2)
        XCTAssertNil(exportedBackup.removeFiltersById)
        XCTAssertNil(exportedBackup.removeExclusions)

        let jsonData = try AyuFilterBackupCodec.encode(exportedBackup, prettyPrinted: true)
        let decodedBackup = try AyuFilterBackupCodec.decode(from: jsonData)
        XCTAssertEqual(decodedBackup, exportedBackup)

        let targetStore = try AyuHistoryStore(databasePath: ":memory:")
        defer { targetStore.close() }
        try targetStore.applyFilterBackup(decodedBackup, replaceExisting: true)
        XCTAssertEqual(Set(try targetStore.fetchRegexFilters()), Set([updatedA, globalFilterB, dialogFilterC]))
        XCTAssertEqual(Set(try targetStore.fetchGlobalFilterExclusions()), Set([exclA1, exclA2, exclB1]))

        // Incremental backup applying removeFiltersById (cascading exclusions) + removeExclusions + new filter.
        let idD = try XCTUnwrap(AyuFilterBackupCodec.parseFilterId("44444444-4444-4444-4444-444444444444"))
        let filterD = AyuRegexFilter(
            id: idD,
            text: "promo",
            enabled: true,
            reversed: false,
            caseInsensitive: true,
            dialogId: nil
        )
        let deltaBackup = AyuFilterBackup(
            version: 2,
            filters: [filterD],
            exclusions: [AyuFilterExclusion(dialogId: -300, filterId: idD), AyuFilterExclusion(dialogId: -300, filterId: idD)],
            removeFiltersById: [idA],
            removeExclusions: [exclB1],
            peers: [:]
        )
        try targetStore.applyFilterBackup(deltaBackup, replaceExisting: false)

        let afterDeltaFilters = try targetStore.fetchRegexFilters()
        XCTAssertEqual(Set(afterDeltaFilters), Set([globalFilterB, dialogFilterC, filterD]))
        let afterDeltaExclusions = try targetStore.fetchGlobalFilterExclusions()
        XCTAssertEqual(afterDeltaExclusions, [AyuFilterExclusion(dialogId: -300, filterId: idD)])

        // Direct cascade delete on reopened store removes idA and both of its exclusions, preserving exclB1.
        try reopened.deleteRegexFilter(id: idA)
        XCTAssertEqual(Set(try reopened.fetchRegexFilters()), Set([globalFilterB, dialogFilterC]))
        XCTAssertEqual(try reopened.fetchGlobalFilterExclusions(), [exclB1])

        // Removing a single exclusion leaves filters intact.
        try reopened.removeGlobalFilterExclusion(exclB1)
        XCTAssertTrue(try reopened.fetchGlobalFilterExclusions().isEmpty)
        XCTAssertEqual(try reopened.fetchRegexFilters().count, 2)

        // Clearing wipes both tables.
        try reopened.addGlobalFilterExclusion(exclB1)
        try reopened.clearRegexFilters()
        XCTAssertTrue(try reopened.fetchRegexFilters().isEmpty)
        XCTAssertTrue(try reopened.fetchGlobalFilterExclusions().isEmpty)
    }

    func testHistoryManagerForwardsFilterCRUDOnSingleConnection() throws {
        let store = try AyuHistoryStore(databasePath: ":memory:")
        let manager = AyuHistoryManager(store: store, notificationCenter: NotificationCenter())
        defer { manager.close() }

        let filterId = AyuFilterManager.generateFilterId()
        let filter = AyuRegexFilter(
            id: filterId,
            text: "spam",
            enabled: true,
            reversed: false,
            caseInsensitive: true,
            dialogId: nil
        )
        try manager.upsertRegexFilter(filter)
        try manager.addGlobalFilterExclusion(AyuFilterExclusion(dialogId: -55, filterId: filterId))
        try manager.recordDeletedMessage(
            AyuStoredMessageSnapshot(
                userId: 1,
                dialogId: -55,
                messageId: 10,
                peerId: -55,
                fromId: 99,
                date: 1000,
                entityCreateDate: 1005,
                text: "Deleted alongside filters"
            )
        )

        XCTAssertEqual(try manager.fetchRegexFilters(), [filter])
        XCTAssertEqual(try manager.fetchGlobalFilterExclusions(), [AyuFilterExclusion(dialogId: -55, filterId: filterId)])
        XCTAssertTrue(manager.isMessageDeleted(userId: 1, dialogId: -55, messageId: 10))
    }

    // MARK: - Desktop Precedence: Master Switch, Bypass, Outgoing, ShadowBan & Blocked

    func testDesktopPrecedenceMasterSwitchBypassAndOutgoingExempt() throws {
        let env = try self.makeTestEnvironment()
        defer {
            env.historyManager.close()
            try? FileManager.default.removeItem(at: env.tempDir)
        }

        let spamFilter = try env.filterManager.createFilter(text: "spam", dialogId: nil)
        let blockedCache = AyuBlockedPeersCache(notificationCenter: NotificationCenter())
        blockedCache.setBlocked(true, peerDialogId: 500, forAccountUserId: 1)

        var config = AyuConfiguration()
        config.filtersEnabled = false
        config.filtersEnabledInChats = true
        config.hideFromBlocked = true
        config.hideRepliesToBlocked = true
        config.shadowBanIds = [500]

        let incomingSpam = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -999,
            isBroadcastChannel: false,
            messageId: 1,
            isOutgoing: false,
            authorDialogId: 500,
            authorIsUser: true,
            text: "buy spam now"
        )

        // 1. filtersEnabled == false disables shadowban, blocked, and regex.
        XCTAssertEqual(
            env.filterManager.evaluate(incomingSpam, configuration: config, blockedCache: blockedCache),
            .allowed
        )

        // Enable master switch -> shadowban triggers first.
        config.filtersEnabled = true
        XCTAssertEqual(
            env.filterManager.evaluate(incomingSpam, configuration: config, blockedCache: blockedCache),
            .hiddenByShadowBan
        )
        XCTAssertTrue(env.filterManager.hasHiddenMessages(forDialogId: -999))

        // 2. Per-dialog "Show Filtered Messages" bypasses everything for that dialog only.
        let nowShowing = env.filterManager.toggleShowingFilteredMessages(forDialogId: -999)
        XCTAssertTrue(nowShowing)
        XCTAssertTrue(env.filterManager.isShowingFilteredMessages(forDialogId: -999))
        XCTAssertEqual(
            env.filterManager.evaluate(incomingSpam, configuration: config, blockedCache: blockedCache),
            .allowed
        )

        // Other dialog is still filtered.
        let otherDialogSpam = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -888,
            isBroadcastChannel: false,
            messageId: 2,
            isOutgoing: false,
            authorDialogId: 600,
            authorIsUser: true,
            text: "spam here"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(otherDialogSpam, configuration: config, blockedCache: blockedCache),
            .hiddenByRegex(filterId: spamFilter.id)
        )

        // Toggle bypass off again.
        XCTAssertFalse(env.filterManager.toggleShowingFilteredMessages(forDialogId: -999))
        XCTAssertTrue(env.filterManager.shouldHide(incomingSpam, configuration: config, blockedCache: blockedCache))

        // 3. Outgoing messages are always exempt (even if regex/shadowban/blocked would match).
        let outgoingSpam = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -999,
            isBroadcastChannel: true,
            messageId: 3,
            isOutgoing: true,
            authorDialogId: 500,
            authorIsUser: true,
            text: "spam"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(outgoingSpam, configuration: config, blockedCache: blockedCache),
            .allowed
        )
    }

    func testShadowBanBlockedRepliesViaBotAndFiltersEnabledInChatsPrecedence() throws {
        let env = try self.makeTestEnvironment()
        defer {
            env.historyManager.close()
            try? FileManager.default.removeItem(at: env.tempDir)
        }

        let regexFilter = try env.filterManager.createFilter(text: "promo", dialogId: nil)
        let blockedCenter = NotificationCenter()
        let blockedCache = AyuBlockedPeersCache(notificationCenter: blockedCenter)
        let blockedNotifCount = FilterTestLockedBox(0)
        let blockedToken = blockedCenter.addObserver(
            forName: AyuBlockedPeersCache.didChangeNotification,
            object: blockedCache,
            queue: nil
        ) { _ in
            // Re-entrant read verifies no deadlock.
            _ = blockedCache.blockedUserIds(forAccountUserId: 1)
            blockedNotifCount.withLock { $0 += 1 }
        }
        defer { blockedCenter.removeObserver(blockedToken) }

        blockedCache.replaceBlockedUserIds([200, 300], forAccountUserId: 1)
        blockedCache.replaceBlockedUserIds([200, 300], forAccountUserId: 1) // no-op -> no extra notification
        XCTAssertEqual(blockedNotifCount.current, 1)
        XCTAssertTrue(blockedCache.isBlocked(peerDialogId: 200, forAccountUserId: 1))
        XCTAssertFalse(blockedCache.isBlocked(peerDialogId: 200, forAccountUserId: 2))

        var config = AyuConfiguration()
        config.filtersEnabled = true
        config.filtersEnabledInChats = false // Regex applies ONLY to broadcast channels!
        config.hideFromBlocked = false
        config.hideRepliesToBlocked = false
        config.shadowBanIds = [100, -777, 900]

        // A. With filtersEnabledInChats == false:
        //    - Regex does NOT apply in a group chat.
        let groupPromo = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            isBroadcastChannel: false,
            authorDialogId: 400,
            authorIsUser: true,
            text: "promo"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(groupPromo, configuration: config, blockedCache: blockedCache),
            .allowed
        )
        //    - Regex DOES apply in a broadcast channel.
        let channelPromo = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -20,
            isBroadcastChannel: true,
            authorDialogId: -20,
            authorIsBroadcastChannel: true,
            text: "promo"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(channelPromo, configuration: config, blockedCache: blockedCache),
            .hiddenByRegex(filterId: regexFilter.id)
        )

        // B. Shadowban STILL applies in groups even when filtersEnabledInChats == false AND hideFromBlocked == false.
        let groupShadowUser = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            isBroadcastChannel: false,
            authorDialogId: 100,
            authorIsUser: true,
            text: "normal text"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(groupShadowUser, configuration: config, blockedCache: blockedCache),
            .hiddenByShadowBan
        )

        // Shadowbanned broadcast channel commenting inside a discussion group.
        let groupShadowChannel = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            isBroadcastChannel: false,
            authorDialogId: -777,
            authorIsUser: false,
            authorIsBroadcastChannel: true,
            text: "channel comment"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(groupShadowChannel, configuration: config, blockedCache: blockedCache),
            .hiddenByShadowBan
        )

        // Non-user, non-broadcast-channel (e.g. megagroup anonymous admin) does NOT match shadowban.
        let groupAnon = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            isBroadcastChannel: false,
            authorDialogId: -777,
            authorIsUser: false,
            authorIsBroadcastChannel: false,
            text: "anon admin"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(groupAnon, configuration: config, blockedCache: blockedCache),
            .allowed
        )

        // C. DM self-peer is EXEMPT from shadowban and hideFromBlocked, EXCEPT for forwards!
        config.hideFromBlocked = true
        let dmFromShadowUser = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: 100,
            isBroadcastChannel: false,
            authorDialogId: 100,
            authorIsUser: true,
            text: "hello in DM"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(dmFromShadowUser, configuration: config, blockedCache: blockedCache),
            .allowed
        )

        let dmFromBlockedUser = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: 200,
            isBroadcastChannel: false,
            authorDialogId: 200,
            authorIsUser: true,
            text: "hello in DM"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(dmFromBlockedUser, configuration: config, blockedCache: blockedCache),
            .allowed
        )

        // Forwarded message inside DM where forwardedAuthorDialogId == dialogId IS hidden!
        let dmForwardedSelfBlocked = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: 200,
            isBroadcastChannel: false,
            authorDialogId: 200,
            authorIsUser: true,
            forwardedAuthorDialogId: 200,
            forwardedAuthorIsUser: true,
            text: "forwarded self"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(dmForwardedSelfBlocked, configuration: config, blockedCache: blockedCache),
            .hiddenByBlocked
        )

        let dmForwardedSelfShadow = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: 100,
            isBroadcastChannel: false,
            authorDialogId: 100,
            authorIsUser: true,
            forwardedAuthorDialogId: 100,
            forwardedAuthorIsUser: true,
            text: "forwarded self"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(dmForwardedSelfShadow, configuration: config, blockedCache: blockedCache),
            .hiddenByShadowBan
        )

        // D. Blocked sender in group: hidden when hideFromBlocked == true, allowed when false.
        let groupBlockedSender = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            isBroadcastChannel: false,
            authorDialogId: 200,
            authorIsUser: true,
            text: "from blocked"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(groupBlockedSender, configuration: config, blockedCache: blockedCache),
            .hiddenByBlocked
        )
        config.hideFromBlocked = false
        XCTAssertEqual(
            env.filterManager.evaluate(groupBlockedSender, configuration: config, blockedCache: blockedCache),
            .allowed
        )

        // E. viaBotDialogId: shadowbanned and blocked checks.
        let viaShadowBot = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            authorDialogId: 400,
            authorIsUser: true,
            viaBotDialogId: 900,
            text: "inline"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(viaShadowBot, configuration: config, blockedCache: blockedCache),
            .hiddenByShadowBan
        )

        let viaBlockedBot = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            authorDialogId: 400,
            authorIsUser: true,
            viaBotDialogId: 300,
            text: "inline"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(viaBlockedBot, configuration: config, blockedCache: blockedCache),
            .allowed // hideFromBlocked is false
        )
        config.hideFromBlocked = true
        XCTAssertEqual(
            env.filterManager.evaluate(viaBlockedBot, configuration: config, blockedCache: blockedCache),
            .hiddenByBlocked
        )

        // F. hideRepliesToBlocked works EVEN WHEN hideFromBlocked == false!
        config.hideFromBlocked = false
        config.hideRepliesToBlocked = true

        let replyToBlocked = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            authorDialogId: 400,
            authorIsUser: true,
            replyAuthorDialogId: 200,
            replyAuthorIsUser: true,
            text: "replying to blocked"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(replyToBlocked, configuration: config, blockedCache: blockedCache),
            .hiddenByReplyToBlocked
        )

        let replyToShadowChannel = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -10,
            authorDialogId: 400,
            authorIsUser: true,
            replyAuthorDialogId: -777,
            replyAuthorIsBroadcastChannel: true,
            text: "replying to shadowbanned channel"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(replyToShadowChannel, configuration: config, blockedCache: blockedCache),
            .hiddenByReplyToBlocked
        )

        // Reply in DM to the DM partner (replyAuthorDialogId == dialogId) is exempt.
        let replyInDMToPartner = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: 200,
            authorDialogId: 200,
            authorIsUser: true,
            replyAuthorDialogId: 200,
            replyAuthorIsUser: true,
            text: "self reply in DM"
        )
        XCTAssertEqual(
            env.filterManager.evaluate(replyInDMToPartner, configuration: config, blockedCache: blockedCache),
            .allowed
        )

        // Clear blocked cache removes entries.
        blockedCache.clear(forAccountUserId: 1)
        XCTAssertTrue(blockedCache.blockedUserIds(forAccountUserId: 1).isEmpty)
        XCTAssertEqual(
            env.filterManager.evaluate(replyToBlocked, configuration: config, blockedCache: blockedCache),
            .allowed
        )
    }

    // MARK: - Regex Semantics, Exclusions, Invalid Regex & Bounded Input

    func testRegexSemanticsReversedCaseInsensitiveMultilineExclusionsAndFailOpen() throws {
        let env = try self.makeTestEnvironment()
        defer {
            env.historyManager.close()
            try? FileManager.default.removeItem(at: env.tempDir)
        }

        // Validation helper.
        XCTAssertNil(AyuFilterManager.validateRegexPattern("^hello\\s+world$", caseInsensitive: true))
        XCTAssertNotNil(AyuFilterManager.validateRegexPattern("[unclosed", caseInsensitive: true))
        XCTAssertNotNil(AyuFilterManager.validateRegexPattern("", caseInsensitive: true))

        // Invalid regex must fail open without breaking valid filters.
        _ = try env.filterManager.createFilter(text: "[unclosed", enabled: true, dialogId: nil)
        // Disabled filter must not match.
        _ = try env.filterManager.createFilter(text: "disabledword", enabled: false, dialogId: nil)

        // Case-sensitive multiline global filter.
        let globalSensitive = try env.filterManager.createFilter(
            text: "^URGENT$",
            enabled: true,
            reversed: false,
            caseInsensitive: false,
            dialogId: nil
        )
        // Per-dialog filter evaluated before global filter.
        let dialogFilter = try env.filterManager.createFilter(
            text: "urgent",
            enabled: true,
            reversed: false,
            caseInsensitive: true,
            dialogId: -50
        )
        // Reversed (allowlist) per-dialog filter: hides anything NOT containing "#news".
        let reversedDialogFilter = try env.filterManager.createFilter(
            text: "#news",
            enabled: true,
            reversed: true,
            caseInsensitive: true,
            dialogId: -60
        )

        var config = AyuConfiguration()
        config.filtersEnabled = true
        config.filtersEnabledInChats = true

        // Disabled pattern does not hide.
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -70, text: "disabledword"),
                configuration: config
            ),
            .allowed
        )

        // Multiline + case-sensitive check on dialog -70 (no dialog filter).
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -70, text: "line 1\nURGENT\nline 3"),
                configuration: config
            ),
            .hiddenByRegex(filterId: globalSensitive.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -70, text: "line 1\nurgent\nline 3"),
                configuration: config
            ),
            .allowed
        )

        // Per-dialog filter takes precedence over global filter on dialog -50.
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -50, text: "URGENT"),
                configuration: config
            ),
            .hiddenByRegex(filterId: dialogFilter.id)
        )

        // Global exclusion exempts dialog -70 from `globalSensitive`, while dialog -71 still matches.
        try env.filterManager.setGlobalFilterExcluded(true, filterId: globalSensitive.id, dialogId: -70)
        XCTAssertTrue(env.filterManager.isGlobalFilterExcluded(filterId: globalSensitive.id, dialogId: -70))
        XCTAssertEqual(env.filterManager.exclusions(forDialogId: -70), Set([globalSensitive.id]))
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -70, text: "URGENT"),
                configuration: config
            ),
            .allowed
        )
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -71, text: "URGENT"),
                configuration: config
            ),
            .hiddenByRegex(filterId: globalSensitive.id)
        )

        // Re-enabling global filter for -70 restores hiding.
        try env.filterManager.setGlobalFilterExcluded(false, filterId: globalSensitive.id, dialogId: -70)
        XCTAssertFalse(env.filterManager.isGlobalFilterExcluded(filterId: globalSensitive.id, dialogId: -70))
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -70, text: "URGENT"),
                configuration: config
            ),
            .hiddenByRegex(filterId: globalSensitive.id)
        )

        // Reversed regex semantics on dialog -60: hides non-matching, allows matching.
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -60, text: "random chatter"),
                configuration: config
            ),
            .hiddenByRegex(filterId: reversedDialogFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -60, text: "Breaking #NEWS today"),
                configuration: config
            ),
            .allowed
        )

        // Bounded UTF-16 input length (> 16,384 UTF-16 units with an emoji right at boundary) is safe.
        let boundaryPrefix = String(repeating: "a", count: AyuFilterManager.maxMatchTextUTF16Length - 1)
        let hugeText = boundaryPrefix + "😀" + "\nURGENT"
        XCTAssertEqual(
            env.filterManager.evaluate(
                AyuFilterMessageInput(accountUserId: 1, dialogId: -70, text: hugeText),
                configuration: config
            ),
            .allowed
        )
    }

    // MARK: - Match Text Extraction: Albums, URLs, Buttons & Type Tags

    func testBuildMatchTextAlbumsEntityUrlsButtonsAndMessageTypeCodes() throws {
        let env = try self.makeTestEnvironment()
        defer {
            env.historyManager.close()
            try? FileManager.default.removeItem(at: env.tempDir)
        }

        // Verify key Desktop/Android message type codes.
        XCTAssertEqual(AyuMessageTypeCode.text.rawValue, 0)
        XCTAssertEqual(AyuMessageTypeCode.photo.rawValue, 1)
        XCTAssertEqual(AyuMessageTypeCode.roundVideo.rawValue, 5)
        XCTAssertEqual(AyuMessageTypeCode.gif.rawValue, 8)
        XCTAssertEqual(AyuMessageTypeCode.sticker.rawValue, 13)
        XCTAssertEqual(AyuMessageTypeCode.poll.rawValue, 17)
        XCTAssertEqual(AyuMessageTypeCode.story.rawValue, 23)
        XCTAssertEqual(AyuMessageTypeCode.paidMedia.rawValue, 29)
        XCTAssertEqual(AyuMessageTypeCode.communityChanged.rawValue, 37)
        XCTAssertEqual(AyuMessageTypeCode.allCases.count, 36)

        // Album match text construction.
        let albumItem1 = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -100,
            isBroadcastChannel: true,
            messageId: 10,
            text: "  First caption  ",
            entityUrls: ["https://clean.example"],
            replyMarkupButtons: [(text: "Visit", data: "https://ad.example/go")],
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )
        let albumItem2 = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -100,
            isBroadcastChannel: true,
            messageId: 11,
            text: "Hidden giveaway",
            entityUrls: ["https://scam.example/win"],
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )

        let built = env.filterManager.buildMatchText(for: [albumItem1, albumItem2])
        XCTAssertEqual(
            built,
            """
            First caption
            https://clean.example
            Hidden giveaway
            https://scam.example/win
            <button>Visit https://ad.example/go</button>

            <type>1</type>
            """
        )

        var config = AyuConfiguration()
        config.filtersEnabled = true
        config.filtersEnabledInChats = false

        // Match entity URL in second album item.
        let urlFilter = try env.filterManager.createFilter(text: #"scam\.example/win"#, dialogId: nil)
        XCTAssertEqual(
            env.filterManager.evaluate(albumItem1, groupInputs: [albumItem1, albumItem2], configuration: config),
            .hiddenByRegex(filterId: urlFilter.id)
        )
        try env.filterManager.deleteFilter(id: urlFilter.id)

        // Match <button> markup.
        let buttonFilter = try env.filterManager.createFilter(
            text: #"<button>Visit https://ad\.example/go</button>"#,
            dialogId: nil
        )
        XCTAssertEqual(
            env.filterManager.evaluate(albumItem1, groupInputs: [albumItem2], configuration: config),
            .hiddenByRegex(filterId: buttonFilter.id)
        )
        try env.filterManager.deleteFilter(id: buttonFilter.id)

        // Match <type>N</type> on a sticker with empty text.
        let stickerFilter = try env.filterManager.createFilter(text: "<type>13</type>", dialogId: nil)
        let stickerMsg = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -100,
            isBroadcastChannel: true,
            messageId: 12,
            text: "",
            messageTypeCode: AyuMessageTypeCode.sticker.rawValue
        )
        XCTAssertEqual(
            env.filterManager.evaluate(stickerMsg, configuration: config),
            .hiddenByRegex(filterId: stickerFilter.id)
        )
    }

    func testAlbumCanonicalOrderAndGroupWideStep4Parity() throws {
        let env = try self.makeTestEnvironment()
        defer {
            env.historyManager.close()
            try? FileManager.default.removeItem(at: env.tempDir)
        }

        var config = AyuConfiguration()
        config.filtersEnabled = true
        config.filtersEnabledInChats = false

        // 1. Mixed photo (id 100, type 1) + video (id 101, type 3) album:
        //    canonical primary is always id 100 (<type>1</type>) regardless of which sibling is evaluated.
        let photoItem = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -200,
            isBroadcastChannel: true,
            messageId: 100,
            text: "Photo caption",
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )
        let videoItem = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -200,
            isBroadcastChannel: true,
            messageId: 101,
            text: "",
            messageTypeCode: AyuMessageTypeCode.video.rawValue
        )

        let photoTypeFilter = try env.filterManager.createFilter(text: "<type>1</type>", dialogId: nil)
        XCTAssertEqual(
            env.filterManager.evaluate(photoItem, groupInputs: [photoItem, videoItem], configuration: config),
            .hiddenByRegex(filterId: photoTypeFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(videoItem, groupInputs: [photoItem, videoItem], configuration: config),
            .hiddenByRegex(filterId: photoTypeFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(videoItem, groupInputs: [videoItem, photoItem], configuration: config),
            .hiddenByRegex(filterId: photoTypeFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(videoItem, groupInputs: [photoItem], configuration: config),
            .hiddenByRegex(filterId: photoTypeFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(photoItem, groupInputs: [videoItem], configuration: config),
            .hiddenByRegex(filterId: photoTypeFilter.id)
        )
        try env.filterManager.deleteFilter(id: photoTypeFilter.id)

        let videoTypeFilter = try env.filterManager.createFilter(text: "<type>3</type>", dialogId: nil)
        XCTAssertEqual(
            env.filterManager.evaluate(photoItem, groupInputs: [photoItem, videoItem], configuration: config),
            .allowed
        )
        XCTAssertEqual(
            env.filterManager.evaluate(videoItem, groupInputs: [photoItem, videoItem], configuration: config),
            .allowed
        )
        try env.filterManager.deleteFilter(id: videoTypeFilter.id)

        // 2. Multi-caption album joins captions in canonical ascending messageId order.
        let captionFirst = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -200,
            isBroadcastChannel: true,
            messageId: 200,
            text: "First caption",
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )
        let captionSecond = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -200,
            isBroadcastChannel: true,
            messageId: 201,
            text: "Second caption",
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )

        let orderedCaptionFilter = try env.filterManager.createFilter(
            text: "^First caption\\nSecond caption$",
            dialogId: nil
        )
        XCTAssertEqual(
            env.filterManager.evaluate(captionFirst, groupInputs: [captionFirst, captionSecond], configuration: config),
            .hiddenByRegex(filterId: orderedCaptionFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(captionSecond, groupInputs: [captionFirst, captionSecond], configuration: config),
            .hiddenByRegex(filterId: orderedCaptionFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(captionSecond, groupInputs: [captionSecond, captionFirst], configuration: config),
            .hiddenByRegex(filterId: orderedCaptionFilter.id)
        )
        XCTAssertEqual(
            env.filterManager.evaluate(captionSecond, groupInputs: [captionFirst], configuration: config),
            .hiddenByRegex(filterId: orderedCaptionFilter.id)
        )
        try env.filterManager.deleteFilter(id: orderedCaptionFilter.id)

        let reversedCaptionFilter = try env.filterManager.createFilter(
            text: "^Second caption\\nFirst caption$",
            dialogId: nil
        )
        XCTAssertEqual(
            env.filterManager.evaluate(captionFirst, groupInputs: [captionFirst, captionSecond], configuration: config),
            .allowed
        )
        XCTAssertEqual(
            env.filterManager.evaluate(captionSecond, groupInputs: [captionFirst, captionSecond], configuration: config),
            .allowed
        )
        try env.filterManager.deleteFilter(id: reversedCaptionFilter.id)

        // 3. Single-item-reply album hides EVERY sibling when one item replies to a blocked peer.
        let blockedCache = AyuBlockedPeersCache(notificationCenter: NotificationCenter())
        blockedCache.setBlocked(true, peerDialogId: 777, forAccountUserId: 1)
        config.hideRepliesToBlocked = true

        let replySibling = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -300,
            isBroadcastChannel: false,
            messageId: 300,
            authorDialogId: 400,
            authorIsUser: true,
            replyAuthorDialogId: 777,
            replyAuthorIsUser: true,
            text: "Album item with reply",
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )
        let plainSibling = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -300,
            isBroadcastChannel: false,
            messageId: 301,
            authorDialogId: 400,
            authorIsUser: true,
            text: "",
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )
        XCTAssertEqual(
            env.filterManager.evaluate(replySibling, groupInputs: [replySibling, plainSibling], configuration: config, blockedCache: blockedCache),
            .hiddenByReplyToBlocked
        )
        XCTAssertEqual(
            env.filterManager.evaluate(plainSibling, groupInputs: [replySibling, plainSibling], configuration: config, blockedCache: blockedCache),
            .hiddenByReplyToBlocked
        )
        XCTAssertEqual(
            env.filterManager.evaluate(plainSibling, groupInputs: [replySibling], configuration: config, blockedCache: blockedCache),
            .hiddenByReplyToBlocked
        )

        // 4. Single-item forwarded shadowbanned author hides EVERY sibling regardless of which sibling is passed.
        config.shadowBanIds = [888]
        let cleanSibling = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -300,
            isBroadcastChannel: false,
            messageId: 400,
            authorDialogId: 400,
            authorIsUser: true,
            messageTypeCode: AyuMessageTypeCode.photo.rawValue
        )
        let forwardedSibling = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -300,
            isBroadcastChannel: false,
            messageId: 401,
            authorDialogId: 400,
            authorIsUser: true,
            forwardedAuthorDialogId: 888,
            forwardedAuthorIsUser: true,
            messageTypeCode: AyuMessageTypeCode.video.rawValue
        )
        XCTAssertEqual(
            env.filterManager.evaluate(cleanSibling, groupInputs: [cleanSibling, forwardedSibling], configuration: config, blockedCache: blockedCache),
            .hiddenByShadowBan
        )
        XCTAssertEqual(
            env.filterManager.evaluate(forwardedSibling, groupInputs: [cleanSibling, forwardedSibling], configuration: config, blockedCache: blockedCache),
            .hiddenByShadowBan
        )

        // 5. Outgoing exemption applies consistently across the album.
        let outgoingSibling = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -300,
            isBroadcastChannel: false,
            messageId: 500,
            isOutgoing: true,
            authorDialogId: 400,
            authorIsUser: true,
            forwardedAuthorDialogId: 888,
            forwardedAuthorIsUser: true
        )
        let pairedSibling = AyuFilterMessageInput(
            accountUserId: 1,
            dialogId: -300,
            isBroadcastChannel: false,
            messageId: 501,
            isOutgoing: false,
            authorDialogId: 400,
            authorIsUser: true,
            forwardedAuthorDialogId: 888,
            forwardedAuthorIsUser: true
        )
        XCTAssertEqual(
            env.filterManager.evaluate(outgoingSibling, groupInputs: [outgoingSibling, pairedSibling], configuration: config, blockedCache: blockedCache),
            .allowed
        )
        XCTAssertEqual(
            env.filterManager.evaluate(pairedSibling, groupInputs: [outgoingSibling, pairedSibling], configuration: config, blockedCache: blockedCache),
            .allowed
        )
    }

    // MARK: - Manager CRUD, Notifications, JSON Backup & ShadowBan Helpers

    func testFilterManagerCRUDNotificationsBackupJSONAndShadowBanHelpers() throws {
        let env = try self.makeTestEnvironment()
        defer {
            env.historyManager.close()
            try? FileManager.default.removeItem(at: env.tempDir)
        }

        let notifications = FilterTestLockedBox(0)
        let observer = env.notificationCenter.addObserver(
            forName: AyuFilterManager.didChangeNotification,
            object: env.filterManager,
            queue: nil
        ) { _ in
            // Re-entrant read verifies didChangeNotification is posted outside the lock.
            _ = env.filterManager.allFilters()
            notifications.withLock { $0 += 1 }
        }
        defer { env.notificationCenter.removeObserver(observer) }

        let fGlobal = try env.filterManager.createFilter(text: "ads", dialogId: nil)
        let fDialog = try env.filterManager.createFilter(text: "bot", dialogId: -42)
        try env.filterManager.setGlobalFilterExcluded(true, filterId: fGlobal.id, dialogId: -42)

        XCTAssertEqual(env.filterManager.allFilters().count, 2)
        XCTAssertEqual(env.filterManager.globalFilters(), [fGlobal])
        XCTAssertEqual(env.filterManager.dialogFilters(dialogId: -42), [fDialog])
        XCTAssertEqual(notifications.current, 3)

        // Export JSON & import into a separate manager.
        let backupJSON = try env.filterManager.exportBackupJSON(peers: [-42: "testgroup"], prettyPrinted: true)
        let env2 = try self.makeTestEnvironment()
        defer {
            env2.historyManager.close()
            try? FileManager.default.removeItem(at: env2.tempDir)
        }
        let imported = try env2.filterManager.importBackupJSON(backupJSON, replaceExisting: true)
        XCTAssertEqual(imported.peers, [-42: "testgroup"])
        XCTAssertEqual(Set(env2.filterManager.allFilters()), Set([fGlobal, fDialog]))
        XCTAssertTrue(env2.filterManager.isGlobalFilterExcluded(filterId: fGlobal.id, dialogId: -42))

        // Shadowban helpers mutate settings manager without duplicates.
        XCTAssertFalse(env.filterManager.isShadowBanned(dialogId: 12345))
        try env.filterManager.addShadowBan(dialogId: 12345)
        try env.filterManager.addShadowBan(dialogId: 12345) // duplicate no-op
        XCTAssertEqual(env.settingsManager.currentConfiguration.shadowBanIds, [12345])
        XCTAssertTrue(env.filterManager.isShadowBanned(dialogId: 12345))

        XCTAssertFalse(try env.filterManager.toggleShadowBan(dialogId: 12345))
        XCTAssertFalse(env.filterManager.isShadowBanned(dialogId: 12345))
        XCTAssertTrue(try env.filterManager.toggleShadowBan(dialogId: 12345))
        XCTAssertTrue(env.filterManager.isShadowBanned(dialogId: 12345))

        try env.filterManager.removeShadowBan(dialogId: 12345)
        XCTAssertTrue(env.settingsManager.currentConfiguration.shadowBanIds.isEmpty)

        // Shared test injection & reset.
        XCTAssertFalse(AyuFilterManager.hasSharedOverrideForTesting)
        AyuFilterManager.setSharedForTesting(env.filterManager)
        XCTAssertTrue(AyuFilterManager.hasSharedOverrideForTesting)
        XCTAssertTrue(AyuFilterManager.shared === env.filterManager)
        AyuFilterManager.setSharedForTesting(nil)
        XCTAssertFalse(AyuFilterManager.hasSharedOverrideForTesting)
    }

    // MARK: - AyuZalgoFilter

    func testZalgoFilterStripsCombiningMarksAndBidiPreservingUTF16Length() {
        // 1. Plain text and normal accented characters (1 or 2 combining marks) stay untouched.
        let plain = "Hello, world! Café"
        XCTAssertEqual(AyuZalgoFilter.filter(plain), plain)

        let oneMark = "e\u{0301}" // é decomposed
        XCTAssertEqual(AyuZalgoFilter.filter(oneMark), oneMark)

        let twoMarks = "e\u{0302}\u{0323}" // Vietnamese ệ decomposed (2 combining marks)
        XCTAssertEqual(AyuZalgoFilter.filter(twoMarks), twoMarks)

        // 2. 3+ combining marks are replaced 1:1 with U+2060 (WORD JOINER), preserving UTF-16 length.
        let zalgo = "H\u{0300}\u{0301}\u{0302}\u{0303}i @user"
        let filteredZalgo = AyuZalgoFilter.filter(zalgo)
        XCTAssertEqual(filteredZalgo, "H\u{2060}\u{2060}\u{2060}\u{2060}i @user")
        XCTAssertEqual(filteredZalgo.utf16.count, zalgo.utf16.count)

        // Entity range for "@user" remains valid at exact same UTF-16 offset & length.
        let originalNS = zalgo as NSString
        let filteredNS = filteredZalgo as NSString
        let mentionRange = originalNS.range(of: "@user")
        XCTAssertEqual(filteredNS.substring(with: mentionRange), "@user")

        // 3. Every Desktop bidi control code point is replaced 1:1 with U+2060.
        let bidiScalars: [Unicode.Scalar] = [
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",
            "\u{200E}", "\u{200F}", "\u{061C}",
        ]
        for scalar in bidiScalars {
            let input = "A\(scalar)B"
            let output = AyuZalgoFilter.filter(input)
            XCTAssertEqual(output, "A\u{2060}B", "Failed to strip bidi scalar U+\(String(scalar.value, radix: 16, uppercase: true))")
            XCTAssertEqual(output.utf16.count, input.utf16.count)
        }

        // 4. Non-BMP combining marks (surrogate pairs, 2 UTF-16 units each) preserve exact UTF-16 length.
        let nonBmpZalgo = "😀\u{E0100}\u{E0101}\u{E0102}bold"
        let filteredNonBmp = AyuZalgoFilter.filter(nonBmpZalgo)
        XCTAssertEqual(filteredNonBmp.utf16.count, nonBmpZalgo.utf16.count)
        XCTAssertEqual(filteredNonBmp, "😀\u{2060}\u{2060}\u{2060}\u{2060}\u{2060}\u{2060}bold")
        let boldRange = (nonBmpZalgo as NSString).range(of: "bold")
        XCTAssertEqual((filteredNonBmp as NSString).substring(with: boldRange), "bold")

        // 5. filterIfEnabled respects configuration.filterZalgo.
        var config = AyuConfiguration()
        config.filterZalgo = false
        XCTAssertEqual(AyuZalgoFilter.filterIfEnabled(zalgo, configuration: config), zalgo)
        config.filterZalgo = true
        XCTAssertEqual(AyuZalgoFilter.filterIfEnabled(zalgo, configuration: config), filteredZalgo)
    }
}
