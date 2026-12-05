import AyuCore
import AyuSettings
import Foundation
import Postbox

/// Postbox-to-AyuCore bridge for capturing remotely deleted messages and message edit history.
///
/// All Postbox type inspection (`Message`, `Peer`, `Transaction`, `MediaBox`) is strictly
/// confined to this file; only plain `AyuStoredMessageSnapshot` values cross into `AyuCore`.
enum AyuHistoryBridge {
    /// Maximum number of messages captured in a single range deletion (`applyUpdateMinAvailableMessage`)
    /// so large history clears never stall state replay transactions.
    static let maxRangeDeleteCaptureCount: Int = 500

    /// Per-transaction synchronous media archival byte budget (24 MiB) so large range deletions never stall Postbox.
    static let maxTransactionMediaArchiveBytes: Int64 = 24 * 1024 * 1024

    private static var shouldSkipDefaultCaptureInXCTest: Bool {
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        return isRunningTests && !AyuHistoryManager.hasSharedOverrideForTesting
    }

    private struct MediaDescriptor {
        let mediaType: String
        let mimeType: String?
        let fileName: String?
        let preferredArchiveFileName: String?
        let resourceIds: [MediaResourceId]
    }

    private struct EncodedEntity: Encodable {
        let offset: Int
        let length: Int
        let type: String
        let url: String?
        let language: String?
        let peerId: Int64?
        let documentId: Int64?
        let isCollapsed: Bool?
        let date: Int32?
        let format: Int32?
        let customType: Int32?
    }

    // MARK: - Peer & Dialog Classification

    /// Maps a cloud `PeerId` to a canonical Desktop-compatible `AyuDialogId`.
    /// Returns `nil` for non-cloud peers (e.g. `SecretChat`, `Empty`).
    static func ayuDialogId(for peerId: PeerId) -> AyuDialogId? {
        let bare = peerId.id._internalGetInt64Value()
        switch peerId.namespace {
        case Namespaces.Peer.CloudUser:
            return .user(bare)
        case Namespaces.Peer.CloudGroup:
            return .basicGroup(bare)
        case Namespaces.Peer.CloudChannel:
            return .channel(bare)
        default:
            return nil
        }
    }

    /// Maps a cloud `PeerId` to its signed Desktop `dialogId` (`+bare` for users, `-bare` for groups/channels).
    static func dialogId(for peerId: PeerId) -> Int64? {
        return self.ayuDialogId(for: peerId)?.dialogId
    }

    /// Classifies a `Peer` (with `peerId` namespace fallback) into `AyuPeerChatKind`.
    static func peerChatKind(for peer: Peer?, peerId: PeerId) -> AyuPeerChatKind {
        if let user = peer as? TelegramUser {
            return user.botInfo != nil ? .bot : .privateChat
        }
        if peer is TelegramGroup {
            return .privateGroup
        }
        if let channel = peer as? TelegramChannel {
            let isPublic = !(channel.username ?? "").isEmpty
                || channel.usernames.contains(where: { !$0.username.isEmpty })
            switch channel.info {
            case .broadcast:
                return isPublic ? .publicChannel : .privateChannel
            case .group:
                return isPublic ? .publicGroup : .privateGroup
            }
        }
        switch peerId.namespace {
        case Namespaces.Peer.CloudGroup:
            return .privateGroup
        case Namespaces.Peer.CloudChannel:
            return .privateChannel
        default:
            return .privateChat
        }
    }

    /// Classifies a concrete `Peer` into `AyuPeerChatKind`.
    static func peerChatKind(for peer: Peer) -> AyuPeerChatKind {
        return self.peerChatKind(for: peer, peerId: peer.id)
    }

    // MARK: - Savability Guards (Desktop 1:1 Parity)

    /// Shared content-level savability guard (namespace, cloud peer, copy-protection, ephemeral, TTL).
    static func isMessageContentSavable(_ message: Message, peer: Peer?) -> Bool {
        guard self.ayuDialogId(for: message.id.peerId) != nil else {
            return false
        }
        guard message.id.namespace == Namespaces.Message.Cloud else {
            return false
        }
        guard !Namespaces.Message.allEphemeral.contains(message.id.namespace) else {
            return false
        }
        if message.isCopyProtected() {
            return false
        }
        if let peer, peer.isCopyProtectionEnabled {
            return false
        }
        if message.containsSecretMedia {
            return false
        }
        for attribute in message.attributes {
            if attribute is EphemeralMessageAttribute {
                return false
            }
            if let autoremove = attribute as? AutoremoveTimeoutMessageAttribute, autoremove.timeout > 0 {
                return false
            }
            if let autoclear = attribute as? AutoclearTimeoutMessageAttribute, autoclear.timeout > 0 {
                return false
            }
        }
        return true
    }

    /// Desktop 1:1 `isMessageSavable` check for deleted-message capture.
    static func isMessageSavable(
        _ message: Message,
        peer: Peer?,
        configuration: AyuConfiguration
    ) -> Bool {
        guard configuration.saveDeletedMessages else {
            return false
        }
        guard self.isMessageContentSavable(message, peer: peer) else {
            return false
        }
        let resolvedPeer = peer ?? message.peers[message.id.peerId]
        let peerKind = self.peerChatKind(for: resolvedPeer, peerId: message.id.peerId)
        return AyuMediaArchiver.shouldSaveDeletedMessage(configuration: configuration, peerKind: peerKind)
    }

    /// Desktop 1:1 edit-capture guard comparing stored `previous` message against incoming `updated` `StoreMessage`.
    static func shouldSaveEditedMessage(
        previous: Message,
        updated: StoreMessage,
        peer: Peer?,
        accountPeerId: PeerId,
        configuration: AyuConfiguration
    ) -> Bool {
        guard configuration.saveMessagesHistory else {
            return false
        }
        guard self.isMessageContentSavable(previous, peer: peer) else {
            return false
        }
        let resolvedPeer = peer ?? previous.peers[previous.id.peerId]
        let peerKind = self.peerChatKind(for: resolvedPeer, peerId: previous.id.peerId)
        guard AyuMediaArchiver.shouldSaveEditedMessage(configuration: configuration, peerKind: peerKind) else {
            return false
        }
        let effectiveAuthorId = previous.author?.id ?? updated.authorId
        guard effectiveAuthorId != accountPeerId else {
            return false
        }
        guard !previous.text.isEmpty, previous.text != updated.text else {
            return false
        }
        if let updatedEdited = updated.attributes.first(where: { $0 is EditedMessageAttribute }) as? EditedMessageAttribute,
           updatedEdited.isHidden {
            return false
        }
        return true
    }

    // MARK: - Snapshot Extraction

    static func makeSnapshot(
        message: Message,
        peer: Peer?,
        accountPeerId: PeerId,
        mediaBox: MediaBox?,
        configuration: AyuConfiguration,
        historyManager: AyuHistoryManager,
        entityCreateDate: Int64 = Int64(Date().timeIntervalSince1970)
    ) -> AyuStoredMessageSnapshot? {
        var remainingByteBudget = Self.maxTransactionMediaArchiveBytes
        return self.makeSnapshot(
            message: message,
            peer: peer,
            accountPeerId: accountPeerId,
            mediaBox: mediaBox,
            configuration: configuration,
            historyManager: historyManager,
            remainingMediaArchiveBytes: &remainingByteBudget,
            entityCreateDate: entityCreateDate
        )
    }

    static func makeSnapshot(
        message: Message,
        peer: Peer?,
        accountPeerId: PeerId,
        mediaBox: MediaBox?,
        configuration: AyuConfiguration,
        historyManager: AyuHistoryManager,
        remainingMediaArchiveBytes: inout Int64,
        entityCreateDate: Int64 = Int64(Date().timeIntervalSince1970)
    ) -> AyuStoredMessageSnapshot? {
        guard let ayuDialog = self.ayuDialogId(for: message.id.peerId) else {
            return nil
        }
        let userId = accountPeerId.id._internalGetInt64Value()
        let dialogId = ayuDialog.dialogId
        let topicId = message.threadId ?? 0
        let messageId = Int64(message.id.id)
        let peerId = message.id.peerId.id._internalGetInt64Value()
        let fromId = (message.author?.id ?? message.id.peerId).id._internalGetInt64Value()
        let date = Int64(message.timestamp)
        let editedAttr = message.attributes.first(where: { $0 is EditedMessageAttribute }) as? EditedMessageAttribute
        let editDate = Int64(editedAttr?.date ?? 0)
        let authorName = self.extractAuthorName(for: message)
        let isOutgoing = !message.flags.contains(.Incoming)

        let replyToMsgId: Int64
        if let replyAttr = message.attributes.first(where: { $0 is ReplyMessageAttribute }) as? ReplyMessageAttribute {
            replyToMsgId = Int64(replyAttr.messageId.id)
        } else {
            replyToMsgId = 0
        }
        let groupedId = message.groupingKey ?? 0
        let entitiesJson = self.encodeEntitiesJson(message.textEntitiesAttribute?.entities)

        let resolvedPeer = peer ?? message.peers[message.id.peerId]
        let peerKind = self.peerChatKind(for: resolvedPeer, peerId: message.id.peerId)
        let mediaDescriptor = self.extractMediaDescriptor(from: message)

        var archivedMediaPath: String?
        if let mediaBox,
           let descriptor = mediaDescriptor,
           remainingMediaArchiveBytes > 0,
           AyuMediaArchiver.shouldArchiveMedia(configuration: configuration, peerKind: peerKind),
           let completedPath = self.findCompletedResourcePath(for: descriptor, mediaBox: mediaBox) {
            archivedMediaPath = self.archiveCompletedMedia(
                completedPath: completedPath,
                userId: userId,
                dialogId: dialogId,
                messageId: messageId,
                preferredFileName: descriptor.preferredArchiveFileName,
                historyManager: historyManager,
                remainingByteBudget: &remainingMediaArchiveBytes
            )
        }

        return AyuStoredMessageSnapshot(
            userId: userId,
            dialogId: dialogId,
            topicId: topicId,
            messageId: messageId,
            peerId: peerId,
            fromId: fromId,
            date: date,
            editDate: editDate,
            entityCreateDate: entityCreateDate,
            text: message.text,
            mediaPath: archivedMediaPath,
            authorName: authorName,
            isOutgoing: isOutgoing,
            replyToMsgId: replyToMsgId,
            groupedId: groupedId,
            mediaType: mediaDescriptor?.mediaType,
            mimeType: mediaDescriptor?.mimeType,
            fileName: mediaDescriptor?.fileName,
            entitiesJson: entitiesJson
        )
    }

    // MARK: - Capture Entrypoints

    static func captureDeletedMessages(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        ids: [MessageId]
    ) {
        guard !self.shouldSkipDefaultCaptureInXCTest else {
            return
        }
        self.captureDeletedMessages(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            ids: ids,
            configuration: AyuSettingsManager.shared.currentConfiguration,
            historyManager: AyuHistoryManager.shared
        )
    }

    static func captureDeletedMessages(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        ids: [MessageId],
        configuration: AyuConfiguration,
        historyManager: AyuHistoryManager,
        maxMediaArchiveBytes: Int64 = AyuHistoryBridge.maxTransactionMediaArchiveBytes
    ) {
        guard configuration.saveDeletedMessages, !ids.isEmpty else {
            return
        }

        var seenIds = Set<MessageId>()
        var cachedUserCopyProtected: [PeerId: Bool] = [:]
        var remainingMediaArchiveBytes = max(0, maxMediaArchiveBytes)
        var snapshots: [AyuStoredMessageSnapshot] = []
        snapshots.reserveCapacity(ids.count)

        for id in ids {
            guard seenIds.insert(id).inserted else {
                continue
            }
            guard id.namespace == Namespaces.Message.Cloud else {
                continue
            }
            guard self.ayuDialogId(for: id.peerId) != nil else {
                continue
            }
            // Local self-deletions (`deleteMessagesInteractively`) remove the message from Postbox
            // immediately, so `transaction.getMessage(id)` returns `nil` when the server echoes the delete.
            guard let message = transaction.getMessage(id) else {
                continue
            }
            if self.isPrivateChatCopyProtected(
                peerId: id.peerId,
                transaction: transaction,
                cache: &cachedUserCopyProtected
            ) {
                continue
            }
            let peer = transaction.getPeer(id.peerId) ?? message.peers[id.peerId]
            guard self.isMessageSavable(message, peer: peer, configuration: configuration) else {
                continue
            }
            guard !message.text.isEmpty || self.hasNonActionMedia(message) else {
                continue
            }
            if let snapshot = self.makeSnapshot(
                message: message,
                peer: peer,
                accountPeerId: accountPeerId,
                mediaBox: mediaBox,
                configuration: configuration,
                historyManager: historyManager,
                remainingMediaArchiveBytes: &remainingMediaArchiveBytes
            ) {
                snapshots.append(snapshot)
            }
        }

        if !snapshots.isEmpty {
            try? historyManager.recordDeletedMessages(snapshots)
        }
    }

    static func captureDeletedMessagesWithGlobalIds(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        globalIds: [Int32]
    ) {
        guard !self.shouldSkipDefaultCaptureInXCTest else {
            return
        }
        self.captureDeletedMessagesWithGlobalIds(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            globalIds: globalIds,
            configuration: AyuSettingsManager.shared.currentConfiguration,
            historyManager: AyuHistoryManager.shared
        )
    }

    static func captureDeletedMessagesWithGlobalIds(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        globalIds: [Int32],
        configuration: AyuConfiguration,
        historyManager: AyuHistoryManager
    ) {
        guard configuration.saveDeletedMessages, !globalIds.isEmpty else {
            return
        }
        let messageIds = transaction.messageIdsForGlobalIds(globalIds)
        guard !messageIds.isEmpty else {
            return
        }
        self.captureDeletedMessages(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            ids: messageIds,
            configuration: configuration,
            historyManager: historyManager
        )
    }

    static func captureDeletedMessagesInRange(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        peerId: PeerId,
        namespace: MessageId.Namespace,
        minId: MessageId.Id,
        maxId: MessageId.Id,
        limit: Int = AyuHistoryBridge.maxRangeDeleteCaptureCount
    ) {
        guard !self.shouldSkipDefaultCaptureInXCTest else {
            return
        }
        self.captureDeletedMessagesInRange(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            peerId: peerId,
            namespace: namespace,
            minId: minId,
            maxId: maxId,
            limit: limit,
            configuration: AyuSettingsManager.shared.currentConfiguration,
            historyManager: AyuHistoryManager.shared
        )
    }

    static func captureDeletedMessagesInRange(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        peerId: PeerId,
        namespace: MessageId.Namespace,
        minId: MessageId.Id,
        maxId: MessageId.Id,
        limit: Int = AyuHistoryBridge.maxRangeDeleteCaptureCount,
        configuration: AyuConfiguration,
        historyManager: AyuHistoryManager
    ) {
        guard configuration.saveDeletedMessages else {
            return
        }
        guard namespace == Namespaces.Message.Cloud, self.ayuDialogId(for: peerId) != nil else {
            return
        }
        let lowerBound = max(0, minId)
        guard lowerBound <= maxId, limit > 0 else {
            return
        }

        let peer = transaction.getPeer(peerId)
        if let peer, peer.isCopyProtectionEnabled {
            return
        }
        var cachedUserCopyProtected: [PeerId: Bool] = [:]
        if self.isPrivateChatCopyProtected(
            peerId: peerId,
            transaction: transaction,
            cache: &cachedUserCopyProtected
        ) {
            return
        }
        let peerKind = self.peerChatKind(for: peer, peerId: peerId)
        guard AyuMediaArchiver.shouldSaveDeletedMessage(configuration: configuration, peerKind: peerKind) else {
            return
        }

        let ids = transaction.messageIdsInRange(
            peerId: peerId,
            namespace: namespace,
            range: lowerBound ... maxId,
            limit: limit,
            fromUpperBound: true
        )
        guard !ids.isEmpty else {
            return
        }

        self.captureDeletedMessages(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            ids: Array(ids.reversed()),
            configuration: configuration,
            historyManager: historyManager
        )
    }

    static func captureEditedMessage(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        previous: Message,
        updated: StoreMessage
    ) {
        guard !self.shouldSkipDefaultCaptureInXCTest else {
            return
        }
        self.captureEditedMessage(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            previous: previous,
            updated: updated,
            configuration: AyuSettingsManager.shared.currentConfiguration,
            historyManager: AyuHistoryManager.shared
        )
    }

    static func captureEditedMessage(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        previous: Message,
        updated: StoreMessage,
        configuration: AyuConfiguration,
        historyManager: AyuHistoryManager
    ) {
        guard configuration.saveMessagesHistory else {
            return
        }
        var cachedUserCopyProtected: [PeerId: Bool] = [:]
        if self.isPrivateChatCopyProtected(
            peerId: previous.id.peerId,
            transaction: transaction,
            cache: &cachedUserCopyProtected
        ) {
            return
        }
        let peer = transaction.getPeer(previous.id.peerId) ?? previous.peers[previous.id.peerId]
        guard self.shouldSaveEditedMessage(
            previous: previous,
            updated: updated,
            peer: peer,
            accountPeerId: accountPeerId,
            configuration: configuration
        ) else {
            return
        }

        if let snapshot = self.makeSnapshot(
            message: previous,
            peer: peer,
            accountPeerId: accountPeerId,
            mediaBox: mediaBox,
            configuration: configuration,
            historyManager: historyManager
        ) {
            try? historyManager.recordEditedMessage(snapshot)
        }
    }

    static func captureFoldedInOrderEditIfNeeded(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        incoming: StoreMessage
    ) {
        guard !self.shouldSkipDefaultCaptureInXCTest else {
            return
        }
        self.captureFoldedInOrderEditIfNeeded(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            incoming: incoming,
            configuration: AyuSettingsManager.shared.currentConfiguration,
            historyManager: AyuHistoryManager.shared
        )
    }

    static func captureFoldedInOrderEditIfNeeded(
        transaction: Transaction,
        mediaBox: MediaBox,
        accountPeerId: PeerId,
        incoming: StoreMessage,
        configuration: AyuConfiguration,
        historyManager: AyuHistoryManager
    ) {
        guard configuration.saveMessagesHistory else {
            return
        }
        guard case let .Id(id) = incoming.id, id.namespace == Namespaces.Message.Cloud else {
            return
        }
        guard let editedAttr = incoming.attributes.first(where: { $0 is EditedMessageAttribute }) as? EditedMessageAttribute,
              !editedAttr.isHidden else {
            return
        }
        guard let previous = transaction.getMessage(id) else {
            return
        }

        self.captureEditedMessage(
            transaction: transaction,
            mediaBox: mediaBox,
            accountPeerId: accountPeerId,
            previous: previous,
            updated: incoming,
            configuration: configuration,
            historyManager: historyManager
        )
    }

    // MARK: - Private Helpers

    private static func isPrivateChatCopyProtected(
        peerId: PeerId,
        transaction: Transaction,
        cache: inout [PeerId: Bool]
    ) -> Bool {
        guard peerId.namespace == Namespaces.Peer.CloudUser else {
            return false
        }
        if let cached = cache[peerId] {
            return cached
        }
        let isProtected: Bool
        if let cachedUserData = transaction.getPeerCachedData(peerId: peerId) as? CachedUserData {
            isProtected = cachedUserData.flags.contains(.copyProtectionEnabled)
                || cachedUserData.flags.contains(.myCopyProtectionEnabled)
        } else {
            isProtected = false
        }
        cache[peerId] = isProtected
        return isProtected
    }

    private static func hasNonActionMedia(_ message: Message) -> Bool {
        return message.media.contains(where: { !($0 is TelegramMediaAction) })
    }

    private static func extractAuthorName(for message: Message) -> String? {
        if let name = self.displayName(for: message.author) {
            return name
        }
        if let signature = message.authorSignatureAttribute?.signature.trimmingCharacters(in: .whitespacesAndNewlines),
           !signature.isEmpty {
            return signature
        }
        return nil
    }

    static func displayName(for peer: Peer?) -> String? {
        guard let peer else {
            return nil
        }
        let title: String
        switch peer {
        case let user as TelegramUser:
            let first = user.firstName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let last = user.lastName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !first.isEmpty && !last.isEmpty {
                title = "\(first) \(last)"
            } else if !first.isEmpty {
                title = first
            } else if !last.isEmpty {
                title = last
            } else if let username = user.username, !username.isEmpty {
                title = "@\(username)"
            } else if let phone = user.phone, !phone.isEmpty {
                title = phone
            } else {
                title = ""
            }
        case let group as TelegramGroup:
            title = group.title.trimmingCharacters(in: .whitespacesAndNewlines)
        case let channel as TelegramChannel:
            title = channel.title.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            title = peer.debugDisplayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return title.isEmpty ? nil : title
    }

    private static func extractMediaDescriptor(from message: Message) -> MediaDescriptor? {
        for media in message.media {
            if let image = media as? TelegramMediaImage {
                let sortedReps = image.representations.sorted { lhs, rhs in
                    let lhsArea = Int64(lhs.dimensions.width) * Int64(lhs.dimensions.height)
                    let rhsArea = Int64(rhs.dimensions.width) * Int64(rhs.dimensions.height)
                    return lhsArea > rhsArea
                }
                return MediaDescriptor(
                    mediaType: "photo",
                    mimeType: "image/jpeg",
                    fileName: nil,
                    preferredArchiveFileName: "photo_\(message.id.id).jpg",
                    resourceIds: sortedReps.map { $0.resource.id }
                )
            } else if let file = media as? TelegramMediaFile {
                let mediaType: String
                let fallbackFileName: String
                if file.isSticker {
                    mediaType = "sticker"
                    if file.mimeType == "application/x-tgsticker" {
                        fallbackFileName = "sticker_\(message.id.id).tgs"
                    } else if file.mimeType == "video/webm" {
                        fallbackFileName = "sticker_\(message.id.id).webm"
                    } else {
                        fallbackFileName = "sticker_\(message.id.id).webp"
                    }
                } else if file.isVoice {
                    mediaType = "voice"
                    fallbackFileName = "voice_\(message.id.id).ogg"
                } else if file.isInstantVideo {
                    mediaType = "round"
                    fallbackFileName = "round_\(message.id.id).mp4"
                } else if file.isVideo {
                    mediaType = "video"
                    fallbackFileName = "video_\(message.id.id).mp4"
                } else if file.isMusic {
                    mediaType = "audio"
                    fallbackFileName = "audio_\(message.id.id).mp3"
                } else {
                    mediaType = "document"
                    fallbackFileName = "document_\(message.id.id)"
                }

                let mimeType = file.mimeType.isEmpty ? nil : file.mimeType
                let rawFileName = file.fileName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let fileName = (rawFileName?.isEmpty == false) ? rawFileName : nil

                return MediaDescriptor(
                    mediaType: mediaType,
                    mimeType: mimeType,
                    fileName: fileName,
                    preferredArchiveFileName: fileName ?? fallbackFileName,
                    resourceIds: [file.resource.id]
                )
            }
        }
        return nil
    }

    private static func findCompletedResourcePath(
        for descriptor: MediaDescriptor,
        mediaBox: MediaBox
    ) -> String? {
        for resourceId in descriptor.resourceIds {
            if let path = mediaBox.completedResourceStoragePath(id: resourceId) {
                return path
            }
        }
        return nil
    }

    private static func archiveCompletedMedia(
        completedPath: String,
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        preferredFileName: String?,
        historyManager: AyuHistoryManager,
        remainingByteBudget: inout Int64
    ) -> String? {
        guard remainingByteBudget > 0 else {
            return nil
        }

        let fileManager = FileManager()
        if MediaBoxContent.isEncrypted(path: completedPath) {
            guard let contentSize = MediaBoxContent.contentSize(path: completedPath),
                  contentSize >= 0,
                  contentSize <= AyuMediaArchiver.maxArchivedFileBytes,
                  contentSize <= remainingByteBudget else {
                return nil
            }
            guard let destinationURL = try? historyManager.prepareArchiveFileURL(
                userId: userId,
                dialogId: dialogId,
                messageId: messageId,
                preferredFileName: preferredFileName
            ) else {
                return nil
            }
            if fileManager.fileExists(atPath: destinationURL.path),
               let existingAttrs = try? fileManager.attributesOfItem(atPath: destinationURL.path),
               let existingSize = (existingAttrs[.size] as? NSNumber)?.int64Value,
               existingSize == contentSize {
                return destinationURL.path
            }
            let siblingTempURL = destinationURL
                .deletingLastPathComponent()
                .appendingPathComponent(".\(messageId)_\(UUID().uuidString).tmp", isDirectory: false)
            guard MediaBoxContent.export(path: completedPath, to: siblingTempURL.path) else {
                try? fileManager.removeItem(at: siblingTempURL)
                return nil
            }
            do {
                if fileManager.fileExists(atPath: destinationURL.path) {
                    _ = try fileManager.replaceItemAt(destinationURL, withItemAt: siblingTempURL)
                } else {
                    try fileManager.moveItem(at: siblingTempURL, to: destinationURL)
                }
                remainingByteBudget -= contentSize
                return destinationURL.path
            } catch {
                try? fileManager.removeItem(at: siblingTempURL)
                return nil
            }
        }

        guard let attrs = try? fileManager.attributesOfItem(atPath: completedPath),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize >= 0,
              fileSize <= AyuMediaArchiver.maxArchivedFileBytes,
              fileSize <= remainingByteBudget else {
            return nil
        }

        guard let archivedURL = try? historyManager.archiveMedia(
            from: URL(fileURLWithPath: completedPath),
            userId: userId,
            dialogId: dialogId,
            messageId: messageId,
            preferredFileName: preferredFileName
        ) else {
            return nil
        }
        remainingByteBudget -= fileSize
        return archivedURL.path
    }

    static func encodeEntitiesJson(_ entities: [MessageTextEntity]?) -> String? {
        guard let entities, !entities.isEmpty else {
            return nil
        }

        var encoded: [EncodedEntity] = []
        encoded.reserveCapacity(entities.count)

        for entity in entities {
            let offset = entity.range.lowerBound
            let length = max(0, entity.range.upperBound - entity.range.lowerBound)
            switch entity.type {
            case .Unknown:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "unknown", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Mention:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "mention", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Hashtag:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "hashtag", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .BotCommand:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "bot_command", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Url:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "url", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Email:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "email", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Bold:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "bold", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Italic:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "italic", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Code:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "code", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case let .Pre(language):
                encoded.append(EncodedEntity(offset: offset, length: length, type: "pre", url: nil, language: language, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case let .TextUrl(url):
                encoded.append(EncodedEntity(offset: offset, length: length, type: "text_url", url: url, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case let .TextMention(peerId):
                encoded.append(EncodedEntity(offset: offset, length: length, type: "text_mention", url: nil, language: nil, peerId: peerId.toInt64(), documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .PhoneNumber:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "phone_number", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Strikethrough:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "strikethrough", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case let .BlockQuote(isCollapsed):
                encoded.append(EncodedEntity(offset: offset, length: length, type: "blockquote", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: isCollapsed, date: nil, format: nil, customType: nil))
            case .Underline:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "underline", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .BankCard:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "bank_card", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .TonAddress:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "ton_address", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case .Spoiler:
                encoded.append(EncodedEntity(offset: offset, length: length, type: "spoiler", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case let .CustomEmoji(_, fileId):
                encoded.append(EncodedEntity(offset: offset, length: length, type: "custom_emoji", url: nil, language: nil, peerId: nil, documentId: fileId, isCollapsed: nil, date: nil, format: nil, customType: nil))
            case let .FormattedDate(format, date):
                encoded.append(EncodedEntity(offset: offset, length: length, type: "formatted_date", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: date, format: format?.rawValue, customType: nil))
            case let .Custom(customType):
                encoded.append(EncodedEntity(offset: offset, length: length, type: "custom", url: nil, language: nil, peerId: nil, documentId: nil, isCollapsed: nil, date: nil, format: nil, customType: customType))
            }
        }

        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(encoded) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
