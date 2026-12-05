import AyuCore
import AyuSettings
import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class AyuHistoryBridgeTests: XCTestCase {
    private let accountPeerId = PeerId(
        namespace: Namespaces.Peer.CloudUser,
        id: PeerId.Id._internalFromInt64Value(1000)
    )
    private let otherUserPeerId = PeerId(
        namespace: Namespaces.Peer.CloudUser,
        id: PeerId.Id._internalFromInt64Value(2000)
    )
    private let botPeerId = PeerId(
        namespace: Namespaces.Peer.CloudUser,
        id: PeerId.Id._internalFromInt64Value(3000)
    )
    private let groupPeerId = PeerId(
        namespace: Namespaces.Peer.CloudGroup,
        id: PeerId.Id._internalFromInt64Value(4000)
    )
    private let channelPeerId = PeerId(
        namespace: Namespaces.Peer.CloudChannel,
        id: PeerId.Id._internalFromInt64Value(5000)
    )
    private let secretPeerId = PeerId(
        namespace: Namespaces.Peer.SecretChat,
        id: PeerId.Id._internalFromInt64Value(6000)
    )

    // MARK: - Peer & Message Factories

    private func makeUser(
        id: PeerId,
        firstName: String? = "Alice",
        lastName: String? = nil,
        username: String? = nil,
        botInfo: BotUserInfo? = nil
    ) -> TelegramUser {
        return TelegramUser(
            id: id,
            accessHash: .personal(1),
            firstName: firstName,
            lastName: lastName,
            username: username,
            phone: nil,
            photo: [],
            botInfo: botInfo,
            restrictionInfo: nil,
            flags: [],
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: nil
        )
    }

    private func makeGroup(
        id: PeerId,
        title: String = "Basic Group",
        flags: TelegramGroupFlags = []
    ) -> TelegramGroup {
        return TelegramGroup(
            id: id,
            title: title,
            photo: [],
            participantCount: 5,
            role: .member,
            membership: .Member,
            flags: flags,
            defaultBannedRights: nil,
            migrationReference: nil,
            creationDate: 1_700_000_000,
            version: 1
        )
    }

    private func makeChannel(
        id: PeerId,
        title: String = "Channel",
        isBroadcast: Bool,
        username: String? = nil,
        usernames: [TelegramPeerUsername] = [],
        flags: TelegramChannelFlags = []
    ) -> TelegramChannel {
        let info: TelegramChannelInfo = isBroadcast
            ? .broadcast(TelegramChannelBroadcastInfo(flags: []))
            : .group(TelegramChannelGroupInfo(flags: []))
        return TelegramChannel(
            id: id,
            accessHash: .personal(1),
            title: title,
            username: username,
            photo: [],
            creationDate: 1_700_000_000,
            version: 1,
            participationStatus: .member,
            info: info,
            flags: flags,
            restrictionInfo: nil,
            adminRights: nil,
            bannedRights: nil,
            defaultBannedRights: nil,
            usernames: usernames,
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            emojiStatus: nil,
            approximateBoostLevel: nil,
            subscriptionUntilDate: nil,
            verificationIconFileId: nil,
            sendPaidMessageStars: nil,
            linkedMonoforumId: nil
        )
    }

    private func makeMessage(
        peerId: PeerId,
        namespace: MessageId.Namespace = Namespaces.Message.Cloud,
        id: Int32 = 42,
        timestamp: Int32 = 1_700_000_100,
        flags: MessageFlags = [.Incoming],
        author: Peer? = nil,
        text: String = "Hello world",
        attributes: [MessageAttribute] = [],
        media: [Media] = [],
        peers: [PeerId: Peer] = [:],
        threadId: Int64? = nil,
        groupingKey: Int64? = nil
    ) -> Message {
        return Message(
            stableId: 1,
            stableVersion: 0,
            id: MessageId(peerId: peerId, namespace: namespace, id: id),
            globallyUniqueId: nil,
            groupingKey: groupingKey,
            groupInfo: nil,
            threadId: threadId,
            timestamp: timestamp,
            flags: flags,
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: author,
            text: text,
            attributes: attributes,
            media: media,
            peers: SimpleDictionary(peers),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    private func makeStoreMessage(
        peerId: PeerId,
        namespace: MessageId.Namespace = Namespaces.Message.Cloud,
        id: Int32 = 42,
        timestamp: Int32 = 1_700_000_100,
        flags: StoreMessageFlags = [.Incoming],
        authorId: PeerId? = nil,
        text: String = "Updated text",
        attributes: [MessageAttribute] = [],
        media: [Media] = [],
        threadId: Int64? = nil
    ) -> StoreMessage {
        return StoreMessage(
            id: MessageId(peerId: peerId, namespace: namespace, id: id),
            customStableId: nil,
            globallyUniqueId: nil,
            groupingKey: nil,
            threadId: threadId,
            timestamp: timestamp,
            flags: flags,
            tags: [],
            globalTags: [],
            localTags: [],
            forwardInfo: nil,
            authorId: authorId,
            text: text,
            attributes: attributes,
            media: media
        )
    }

    private func makeIsolatedHistoryManager() throws -> (manager: AyuHistoryManager, tempDir: URL) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-history-bridge-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let store = try AyuHistoryStore(databasePath: ":memory:", passphrase: nil)
        let archiver = AyuMediaArchiver(baseDirectoryURL: tempDir.appendingPathComponent("media", isDirectory: true))
        let manager = AyuHistoryManager(store: store, archiver: archiver)
        return (manager, tempDir)
    }

    // MARK: - DialogId Conversion Tests

    func testDialogIdSignConversion() {
        XCTAssertEqual(AyuHistoryBridge.ayuDialogId(for: self.otherUserPeerId), .user(2000))
        XCTAssertEqual(AyuHistoryBridge.dialogId(for: self.otherUserPeerId), 2000)

        XCTAssertEqual(AyuHistoryBridge.ayuDialogId(for: self.groupPeerId), .basicGroup(4000))
        XCTAssertEqual(AyuHistoryBridge.dialogId(for: self.groupPeerId), -4000)

        XCTAssertEqual(AyuHistoryBridge.ayuDialogId(for: self.channelPeerId), .channel(5000))
        // Canonical Desktop dialogId uses -bare (never -100 Bot API prefix).
        XCTAssertEqual(AyuHistoryBridge.dialogId(for: self.channelPeerId), -5000)

        XCTAssertNil(AyuHistoryBridge.ayuDialogId(for: self.secretPeerId))
        XCTAssertNil(AyuHistoryBridge.dialogId(for: self.secretPeerId))
    }

    // MARK: - PeerChatKind Classification Tests

    func testPeerChatKindClassification() {
        let regularUser = self.makeUser(id: self.otherUserPeerId, firstName: "Alice")
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: regularUser), .privateChat)

        let botUser = self.makeUser(
            id: self.botPeerId,
            firstName: "HelperBot",
            botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil)
        )
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: botUser), .bot)

        let basicGroup = self.makeGroup(id: self.groupPeerId)
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: basicGroup), .privateGroup)

        let privateSupergroup = self.makeChannel(id: self.channelPeerId, isBroadcast: false)
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: privateSupergroup), .privateGroup)

        let publicSupergroupViaUsername = self.makeChannel(
            id: self.channelPeerId,
            isBroadcast: false,
            username: "public_group"
        )
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: publicSupergroupViaUsername), .publicGroup)

        let publicSupergroupViaUsernames = self.makeChannel(
            id: self.channelPeerId,
            isBroadcast: false,
            username: nil,
            usernames: [TelegramPeerUsername(flags: [.isActive], username: "extra_group")]
        )
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: publicSupergroupViaUsernames), .publicGroup)

        let privateChannel = self.makeChannel(id: self.channelPeerId, isBroadcast: true)
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: privateChannel), .privateChannel)

        let publicChannelViaUsername = self.makeChannel(
            id: self.channelPeerId,
            isBroadcast: true,
            username: "news_channel"
        )
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: publicChannelViaUsername), .publicChannel)

        let publicChannelViaUsernames = self.makeChannel(
            id: self.channelPeerId,
            isBroadcast: true,
            username: nil,
            usernames: [TelegramPeerUsername(flags: [.isActive], username: "collectible_channel")]
        )
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: publicChannelViaUsernames), .publicChannel)

        // Nil peer falls back to namespace.
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: nil, peerId: self.otherUserPeerId), .privateChat)
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: nil, peerId: self.groupPeerId), .privateGroup)
        XCTAssertEqual(AyuHistoryBridge.peerChatKind(for: nil, peerId: self.channelPeerId), .privateChannel)
    }

    // MARK: - isMessageSavable Guards

    func testIsMessageSavableMasterFlagAndNamespaces() {
        let user = self.makeUser(id: self.otherUserPeerId)
        var config = AyuConfiguration()
        config.saveDeletedMessages = true

        let cloudMsg = self.makeMessage(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud)
        XCTAssertTrue(AyuHistoryBridge.isMessageSavable(cloudMsg, peer: user, configuration: config))

        config.saveDeletedMessages = false
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(cloudMsg, peer: user, configuration: config))

        config.saveDeletedMessages = true
        for nonCloudNamespace in [
            Namespaces.Message.Local,
            Namespaces.Message.ScheduledCloud,
            Namespaces.Message.QuickReplyCloud,
            Namespaces.Message.EphemeralLocal,
            Namespaces.Message.EphemeralAnchored,
            Namespaces.Message.SecretIncoming,
        ] {
            let msg = self.makeMessage(peerId: self.otherUserPeerId, namespace: nonCloudNamespace)
            XCTAssertFalse(
                AyuHistoryBridge.isMessageSavable(msg, peer: user, configuration: config),
                "Namespace \(nonCloudNamespace) must not be savable"
            )
        }

        let secretPeerMsg = self.makeMessage(peerId: self.secretPeerId, namespace: Namespaces.Message.Cloud)
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(secretPeerMsg, peer: nil, configuration: config))
    }

    func testIsMessageSavableCopyProtectionEphemeralTTLAndBots() {
        var config = AyuConfiguration()
        config.saveDeletedMessages = true
        config.saveForBots = false

        let user = self.makeUser(id: self.otherUserPeerId)

        // Message flag copy protection.
        let copyProtectedMsg = self.makeMessage(
            peerId: self.otherUserPeerId,
            flags: [.Incoming, .CopyProtected]
        )
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(copyProtectedMsg, peer: user, configuration: config))

        // Group/channel peer copy protection.
        let protectedChannel = self.makeChannel(
            id: self.channelPeerId,
            isBroadcast: true,
            flags: [.copyProtectionEnabled]
        )
        let channelMsg = self.makeMessage(peerId: self.channelPeerId)
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(channelMsg, peer: protectedChannel, configuration: config))

        let protectedGroup = self.makeGroup(id: self.groupPeerId, flags: [.copyProtectionEnabled])
        let groupMsg = self.makeMessage(
            peerId: self.groupPeerId,
            peers: [self.groupPeerId: protectedGroup]
        )
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(groupMsg, peer: nil, configuration: config))

        // EphemeralMessageAttribute.
        let ephemeralMsg = self.makeMessage(
            peerId: self.otherUserPeerId,
            attributes: [EphemeralMessageAttribute(receiverId: 1000)]
        )
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(ephemeralMsg, peer: user, configuration: config))

        // Autoremove / Autoclear TTL timers.
        let autoremoveMsg = self.makeMessage(
            peerId: self.otherUserPeerId,
            attributes: [AutoremoveTimeoutMessageAttribute(timeout: 30, countdownBeginTime: nil)]
        )
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(autoremoveMsg, peer: user, configuration: config))

        let autoclearMsg = self.makeMessage(
            peerId: self.otherUserPeerId,
            attributes: [AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)]
        )
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(autoclearMsg, peer: user, configuration: config))

        // Zero timeout attribute is not a positive TTL.
        let zeroTimeoutMsg = self.makeMessage(
            peerId: self.otherUserPeerId,
            attributes: [AutoremoveTimeoutMessageAttribute(timeout: 0, countdownBeginTime: nil)]
        )
        XCTAssertTrue(AyuHistoryBridge.isMessageSavable(zeroTimeoutMsg, peer: user, configuration: config))

        // Secret media (timed photo).
        let timedImage = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1),
            representations: [],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let secretMediaMsg = self.makeMessage(
            peerId: self.otherUserPeerId,
            attributes: [AutoclearTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil)],
            media: [timedImage]
        )
        XCTAssertTrue(secretMediaMsg.containsSecretMedia)
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(secretMediaMsg, peer: user, configuration: config))

        // Bot chat respects saveForBots.
        let botUser = self.makeUser(
            id: self.botPeerId,
            firstName: "Bot",
            botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil)
        )
        let botMsg = self.makeMessage(peerId: self.botPeerId, author: botUser)
        XCTAssertFalse(AyuHistoryBridge.isMessageSavable(botMsg, peer: botUser, configuration: config))

        config.saveForBots = true
        XCTAssertTrue(AyuHistoryBridge.isMessageSavable(botMsg, peer: botUser, configuration: config))
    }

    // MARK: - Edit Comparison Guards

    func testShouldSaveEditedMessageGuards() {
        let selfUser = self.makeUser(id: self.accountPeerId, firstName: "Me")
        let otherUser = self.makeUser(id: self.otherUserPeerId, firstName: "Bob")
        let botUser = self.makeUser(
            id: self.botPeerId,
            firstName: "Bot",
            botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil)
        )

        var config = AyuConfiguration()
        config.saveMessagesHistory = true
        config.saveForBots = false

        let previous = self.makeMessage(
            peerId: self.otherUserPeerId,
            author: otherUser,
            text: "original"
        )
        let visibleEdit = self.makeStoreMessage(
            peerId: self.otherUserPeerId,
            authorId: self.otherUserPeerId,
            text: "edited",
            attributes: [EditedMessageAttribute(date: 1_700_000_200, isHidden: false)]
        )

        XCTAssertTrue(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: previous,
                updated: visibleEdit,
                peer: otherUser,
                accountPeerId: self.accountPeerId,
                configuration: config
            )
        )

        // Disabled setting.
        var disabledConfig = config
        disabledConfig.saveMessagesHistory = false
        XCTAssertFalse(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: previous,
                updated: visibleEdit,
                peer: otherUser,
                accountPeerId: self.accountPeerId,
                configuration: disabledConfig
            )
        )

        // Self-authored message must not be saved.
        let selfMessage = self.makeMessage(
            peerId: self.otherUserPeerId,
            flags: [],
            author: selfUser,
            text: "my message"
        )
        XCTAssertFalse(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: selfMessage,
                updated: visibleEdit,
                peer: otherUser,
                accountPeerId: self.accountPeerId,
                configuration: config
            )
        )

        // Empty previous text must not be saved.
        let emptyPrevious = self.makeMessage(peerId: self.otherUserPeerId, author: otherUser, text: "")
        XCTAssertFalse(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: emptyPrevious,
                updated: visibleEdit,
                peer: otherUser,
                accountPeerId: self.accountPeerId,
                configuration: config
            )
        )

        // Identical text must not be saved.
        let unchangedEdit = self.makeStoreMessage(
            peerId: self.otherUserPeerId,
            authorId: self.otherUserPeerId,
            text: "original",
            attributes: [EditedMessageAttribute(date: 1_700_000_200, isHidden: false)]
        )
        XCTAssertFalse(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: previous,
                updated: unchangedEdit,
                peer: otherUser,
                accountPeerId: self.accountPeerId,
                configuration: config
            )
        )

        // Hidden edit (`isHidden == true`) must not be saved.
        let hiddenEdit = self.makeStoreMessage(
            peerId: self.otherUserPeerId,
            authorId: self.otherUserPeerId,
            text: "edited",
            attributes: [EditedMessageAttribute(date: 1_700_000_200, isHidden: true)]
        )
        XCTAssertFalse(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: previous,
                updated: hiddenEdit,
                peer: otherUser,
                accountPeerId: self.accountPeerId,
                configuration: config
            )
        )

        // Bot chat respects saveForBots.
        let botPrevious = self.makeMessage(peerId: self.botPeerId, author: botUser, text: "bot v1")
        let botEdit = self.makeStoreMessage(
            peerId: self.botPeerId,
            authorId: self.botPeerId,
            text: "bot v2",
            attributes: [EditedMessageAttribute(date: 1_700_000_200, isHidden: false)]
        )
        XCTAssertFalse(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: botPrevious,
                updated: botEdit,
                peer: botUser,
                accountPeerId: self.accountPeerId,
                configuration: config
            )
        )
        var botsAllowedConfig = config
        botsAllowedConfig.saveForBots = true
        XCTAssertTrue(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: botPrevious,
                updated: botEdit,
                peer: botUser,
                accountPeerId: self.accountPeerId,
                configuration: botsAllowedConfig
            )
        )

        // Copy-protected and TTL messages are rejected for edit history too.
        let protectedPrevious = self.makeMessage(
            peerId: self.otherUserPeerId,
            flags: [.Incoming, .CopyProtected],
            author: otherUser,
            text: "secret"
        )
        XCTAssertFalse(
            AyuHistoryBridge.shouldSaveEditedMessage(
                previous: protectedPrevious,
                updated: visibleEdit,
                peer: otherUser,
                accountPeerId: self.accountPeerId,
                configuration: config
            )
        )
    }

    // MARK: - Rich Snapshot Extraction

    func testMakeSnapshotExtractsMetadataEntitiesAndMediaTypes() throws {
        let (manager, tempDir) = try self.makeIsolatedHistoryManager()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let author = self.makeUser(id: self.otherUserPeerId, firstName: "Jane", lastName: "Doe")
        let replyTarget = MessageId(peerId: self.channelPeerId, namespace: Namespaces.Message.Cloud, id: 77)
        let entities: [MessageTextEntity] = [
            MessageTextEntity(range: 0 ..< 5, type: .Bold),
            MessageTextEntity(range: 6 ..< 10, type: .TextUrl(url: "https://example.com")),
        ]
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 99),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: 99),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "application/pdf",
            size: 1024,
            attributes: [.FileName(fileName: "report.pdf")],
            alternativeRepresentations: []
        )

        let msg = self.makeMessage(
            peerId: self.channelPeerId,
            id: 123,
            timestamp: 1_700_000_500,
            flags: [.Incoming],
            author: author,
            text: "Hello link",
            attributes: [
                EditedMessageAttribute(date: 1_700_000_600, isHidden: false),
                ReplyMessageAttribute(messageId: replyTarget, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil),
                TextEntitiesMessageAttribute(entities: entities),
            ],
            media: [file],
            threadId: 9,
            groupingKey: 555_666
        )

        let snapshot = try XCTUnwrap(
            AyuHistoryBridge.makeSnapshot(
                message: msg,
                peer: self.makeChannel(id: self.channelPeerId, isBroadcast: false),
                accountPeerId: self.accountPeerId,
                mediaBox: nil,
                configuration: AyuConfiguration(),
                historyManager: manager,
                entityCreateDate: 1_700_000_700
            )
        )

        XCTAssertEqual(snapshot.userId, 1000)
        XCTAssertEqual(snapshot.dialogId, -5000)
        XCTAssertEqual(snapshot.topicId, 9)
        XCTAssertEqual(snapshot.messageId, 123)
        XCTAssertEqual(snapshot.peerId, 5000)
        XCTAssertEqual(snapshot.fromId, 2000)
        XCTAssertEqual(snapshot.date, 1_700_000_500)
        XCTAssertEqual(snapshot.editDate, 1_700_000_600)
        XCTAssertEqual(snapshot.entityCreateDate, 1_700_000_700)
        XCTAssertEqual(snapshot.text, "Hello link")
        XCTAssertEqual(snapshot.authorName, "Jane Doe")
        XCTAssertFalse(snapshot.isOutgoing)
        XCTAssertEqual(snapshot.replyToMsgId, 77)
        XCTAssertEqual(snapshot.groupedId, 555_666)
        XCTAssertEqual(snapshot.mediaType, "document")
        XCTAssertEqual(snapshot.mimeType, "application/pdf")
        XCTAssertEqual(snapshot.fileName, "report.pdf")

        let entitiesJson = try XCTUnwrap(snapshot.entitiesJson)
        XCTAssertTrue(entitiesJson.contains("\"type\":\"bold\""))
        XCTAssertTrue(entitiesJson.contains("\"type\":\"text_url\""))
        XCTAssertTrue(entitiesJson.contains("https:\\/\\/example.com") || entitiesJson.contains("https://example.com"))

        // Verify media type classification across voice, round, video, sticker, audio, photo.
        let mediaCases: [(Media, String)] = [
            (
                TelegramMediaImage(
                    imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1),
                    representations: [],
                    immediateThumbnailData: nil,
                    reference: nil,
                    partialReference: nil,
                    flags: []
                ),
                "photo"
            ),
            (
                TelegramMediaFile(
                    fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 2),
                    partialReference: nil,
                    resource: EmptyMediaResource(),
                    previewRepresentations: [],
                    videoThumbnails: [],
                    immediateThumbnailData: nil,
                    mimeType: "audio/ogg",
                    size: nil,
                    attributes: [.Audio(isVoice: true, duration: 4, title: nil, performer: nil, waveform: nil)],
                    alternativeRepresentations: []
                ),
                "voice"
            ),
            (
                TelegramMediaFile(
                    fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 3),
                    partialReference: nil,
                    resource: EmptyMediaResource(),
                    previewRepresentations: [],
                    videoThumbnails: [],
                    immediateThumbnailData: nil,
                    mimeType: "video/mp4",
                    size: nil,
                    attributes: [.Video(duration: 8.0, size: PixelDimensions(width: 384, height: 384), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                    alternativeRepresentations: []
                ),
                "round"
            ),
            (
                TelegramMediaFile(
                    fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 4),
                    partialReference: nil,
                    resource: EmptyMediaResource(),
                    previewRepresentations: [],
                    videoThumbnails: [],
                    immediateThumbnailData: nil,
                    mimeType: "video/mp4",
                    size: nil,
                    attributes: [.Video(duration: 12.0, size: PixelDimensions(width: 1280, height: 720), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                    alternativeRepresentations: []
                ),
                "video"
            ),
            (
                TelegramMediaFile(
                    fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 5),
                    partialReference: nil,
                    resource: EmptyMediaResource(),
                    previewRepresentations: [],
                    videoThumbnails: [],
                    immediateThumbnailData: nil,
                    mimeType: "image/webp",
                    size: nil,
                    attributes: [.Sticker(displayText: "🙂", packReference: nil, maskData: nil)],
                    alternativeRepresentations: []
                ),
                "sticker"
            ),
            (
                TelegramMediaFile(
                    fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 6),
                    partialReference: nil,
                    resource: EmptyMediaResource(),
                    previewRepresentations: [],
                    videoThumbnails: [],
                    immediateThumbnailData: nil,
                    mimeType: "audio/mpeg",
                    size: nil,
                    attributes: [.Audio(isVoice: false, duration: 200, title: "Track", performer: "Artist", waveform: nil)],
                    alternativeRepresentations: []
                ),
                "audio"
            ),
        ]

        for (media, expectedType) in mediaCases {
            let mediaMsg = self.makeMessage(peerId: self.otherUserPeerId, text: "", media: [media])
            let mediaSnapshot = try XCTUnwrap(
                AyuHistoryBridge.makeSnapshot(
                    message: mediaMsg,
                    peer: author,
                    accountPeerId: self.accountPeerId,
                    mediaBox: nil,
                    configuration: AyuConfiguration(),
                    historyManager: manager
                )
            )
            XCTAssertEqual(mediaSnapshot.mediaType, expectedType)
        }
    }

    // MARK: - Postbox Transaction Capture & Media Archival Tests

    func testCaptureDeletedEditedFoldedRangeAndMediaArchival() throws {
        let fixture = try StateSyncFixture(name: "ayu-history-bridge")
        defer { _ = fixture.close() }

        let (manager, tempDir) = try self.makeIsolatedHistoryManager()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let user = self.makeUser(id: self.otherUserPeerId, firstName: "Bob")
        fixture.seedPeers([user])

        let photoResource = LocalFileMediaResource(fileId: 777)
        let photoBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03, 0x04])
        fixture.postbox.mediaBox.storeResourceData(photoResource.id, data: photoBytes, synchronous: true)

        let photoMedia = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 777),
            representations: [
                TelegramMediaImageRepresentation(
                    dimensions: PixelDimensions(width: 800, height: 600),
                    resource: photoResource,
                    progressiveSizes: [],
                    immediateThumbnailData: nil
                ),
            ],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )

        let textMsgId = MessageId(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud, id: 10)
        let photoMsgId = MessageId(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud, id: 11)
        let actionMsgId = MessageId(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud, id: 12)
        let missingLocalDeletedId = MessageId(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud, id: 99)

        fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([
                self.makeStoreMessage(peerId: self.otherUserPeerId, id: 10, authorId: self.otherUserPeerId, text: "will be deleted"),
                self.makeStoreMessage(peerId: self.otherUserPeerId, id: 11, authorId: self.otherUserPeerId, text: "", media: [photoMedia]),
                self.makeStoreMessage(peerId: self.otherUserPeerId, id: 12, authorId: self.otherUserPeerId, text: "", media: [TelegramMediaAction(action: .historyCleared)]),
            ], location: .Random)
        }

        var config = AyuConfiguration()
        config.saveDeletedMessages = true
        config.saveMessagesHistory = true
        config.saveMediaInPrivateChats = true

        // 1. Capture deleted messages (including photo with empty text, skipping service action & already-deleted local id).
        let mediaBox = fixture.postbox.mediaBox
        fixture.transaction { transaction -> Void in
            AyuHistoryBridge.captureDeletedMessages(
                transaction: transaction,
                mediaBox: mediaBox,
                accountPeerId: self.accountPeerId,
                ids: [textMsgId, photoMsgId, actionMsgId, missingLocalDeletedId],
                configuration: config,
                historyManager: manager
            )
            // Remove cached resource right after capture, matching StateReplay.
            let _ = mediaBox.removeCachedResources([photoResource.id], force: true).start()
        }

        let deleted = try manager.fetchDeletedMessages(userId: 1000, dialogId: 2000, messageId: nil)
        XCTAssertEqual(deleted.map(\.messageId), [10, 11])
        XCTAssertEqual(deleted[0].text, "will be deleted")
        XCTAssertEqual(deleted[1].mediaType, "photo")
        let archivedPath = try XCTUnwrap(deleted[1].mediaPath)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: archivedPath)), photoBytes)

        // 2. Folded in-order edit capture.
        let foldedEdit = self.makeStoreMessage(
            peerId: self.otherUserPeerId,
            id: 10,
            authorId: self.otherUserPeerId,
            text: "folded edited text",
            attributes: [EditedMessageAttribute(date: 1_700_000_900, isHidden: false)]
        )
        fixture.transaction { transaction -> Void in
            AyuHistoryBridge.captureFoldedInOrderEditIfNeeded(
                transaction: transaction,
                mediaBox: mediaBox,
                accountPeerId: self.accountPeerId,
                incoming: foldedEdit,
                configuration: config,
                historyManager: manager
            )
        }
        let edited = try manager.fetchEditedMessages(userId: 1000, dialogId: 2000, messageId: 10)
        XCTAssertEqual(edited.count, 1)
        XCTAssertEqual(edited[0].text, "will be deleted")

        // 3. Range deletion respects capture cap (latest N messages).
        let channel = self.makeChannel(id: self.channelPeerId, isBroadcast: false)
        fixture.seedPeers([channel])
        fixture.transaction { transaction -> Void in
            let batch = (Int32(1) ... Int32(10)).map { id in
                self.makeStoreMessage(peerId: self.channelPeerId, id: id, authorId: self.otherUserPeerId, text: "msg \(id)")
            }
            let _ = transaction.addMessages(batch, location: .Random)
            AyuHistoryBridge.captureDeletedMessagesInRange(
                transaction: transaction,
                mediaBox: mediaBox,
                accountPeerId: self.accountPeerId,
                peerId: self.channelPeerId,
                namespace: Namespaces.Message.Cloud,
                minId: 1,
                maxId: 10,
                limit: 3,
                configuration: config,
                historyManager: manager
            )
        }
        let rangeDeleted = try manager.fetchDeletedMessages(userId: 1000, dialogId: -5000, messageId: nil)
        XCTAssertEqual(rangeDeleted.map(\.messageId), [8, 9, 10])
    }

    func testMediaArchiveByteBudgetAndXCTestSharedGuard() throws {
        let fixture = try StateSyncFixture(name: "ayu-history-budget")
        defer { _ = fixture.close() }

        let (manager, tempDir) = try self.makeIsolatedHistoryManager()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let user = self.makeUser(id: self.otherUserPeerId, firstName: "Bob")
        fixture.seedPeers([user])

        let firstResource = LocalFileMediaResource(fileId: 801)
        let secondResource = LocalFileMediaResource(fileId: 802)
        let eightBytes = Data([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
        let mediaBox = fixture.postbox.mediaBox
        mediaBox.storeResourceData(firstResource.id, data: eightBytes, synchronous: true)
        mediaBox.storeResourceData(secondResource.id, data: eightBytes, synchronous: true)

        let firstPhoto = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 801),
            representations: [
                TelegramMediaImageRepresentation(
                    dimensions: PixelDimensions(width: 100, height: 100),
                    resource: firstResource,
                    progressiveSizes: [],
                    immediateThumbnailData: nil
                ),
            ],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let secondPhoto = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 802),
            representations: [
                TelegramMediaImageRepresentation(
                    dimensions: PixelDimensions(width: 100, height: 100),
                    resource: secondResource,
                    progressiveSizes: [],
                    immediateThumbnailData: nil
                ),
            ],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )

        let msg1 = MessageId(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud, id: 201)
        let msg2 = MessageId(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud, id: 202)
        let msg3 = MessageId(peerId: self.otherUserPeerId, namespace: Namespaces.Message.Cloud, id: 203)

        fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([
                self.makeStoreMessage(peerId: self.otherUserPeerId, id: 201, authorId: self.otherUserPeerId, text: "p1", media: [firstPhoto]),
                self.makeStoreMessage(peerId: self.otherUserPeerId, id: 202, authorId: self.otherUserPeerId, text: "p2", media: [secondPhoto]),
                self.makeStoreMessage(peerId: self.otherUserPeerId, id: 203, authorId: self.otherUserPeerId, text: "shared override"),
            ], location: .Random)
        }

        var config = AyuConfiguration()
        config.saveDeletedMessages = true
        config.saveMediaInPrivateChats = true

        // 1. Per-transaction byte budget of 10 bytes archives first 8-byte photo, skips second 8-byte photo,
        //    while recording BOTH deleted message snapshots in a single batched write.
        fixture.transaction { transaction -> Void in
            AyuHistoryBridge.captureDeletedMessages(
                transaction: transaction,
                mediaBox: mediaBox,
                accountPeerId: self.accountPeerId,
                ids: [msg1, msg2],
                configuration: config,
                historyManager: manager,
                maxMediaArchiveBytes: 10
            )
        }

        let captured = try manager.fetchDeletedMessages(userId: 1000, dialogId: 2000, messageId: nil)
        XCTAssertEqual(captured.map(\.messageId), [201, 202])
        XCTAssertNotNil(captured[0].mediaPath)
        XCTAssertNil(captured[1].mediaPath)

        // 2. Default `.shared` overload skips under XCTest without an explicit override,
        //    and captures cleanly once `setSharedForTesting` installs one.
        AyuHistoryManager.setSharedForTesting(nil)
        defer { AyuHistoryManager.setSharedForTesting(nil) }
        XCTAssertFalse(AyuHistoryManager.hasSharedOverrideForTesting)
        fixture.transaction { transaction -> Void in
            AyuHistoryBridge.captureDeletedMessages(
                transaction: transaction,
                mediaBox: mediaBox,
                accountPeerId: self.accountPeerId,
                ids: [msg3]
            )
        }

        AyuHistoryManager.setSharedForTesting(manager)
        XCTAssertTrue(AyuHistoryManager.hasSharedOverrideForTesting)

        fixture.transaction { transaction -> Void in
            AyuHistoryBridge.captureDeletedMessages(
                transaction: transaction,
                mediaBox: mediaBox,
                accountPeerId: self.accountPeerId,
                ids: [msg3]
            )
        }
        let afterSharedOverride = try manager.fetchDeletedMessages(userId: 1000, dialogId: 2000, messageId: 203)
        XCTAssertEqual(afterSharedOverride.count, 1)
        XCTAssertEqual(afterSharedOverride[0].text, "shared override")
    }
}
