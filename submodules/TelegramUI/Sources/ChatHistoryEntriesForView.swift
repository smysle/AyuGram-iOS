import Foundation
import UIKit
import Postbox
import TelegramCore
import TemporaryCachedPeerDataManager
import Emoji
import AccountContext
import TelegramPresentationData
import ChatHistoryEntry
import ChatMessageItemCommon
import TextFormat
import Markdown
import Display
import TelegramStringFormatting
import AyuSettings
import AyuCore

struct ChatHistoryEntriesForViewState {
    private var messageStableIdToLocalId: [UInt32: Int64] = [:]
    
    init() {
    }
    
    mutating func messageGroupStableId(messageStableId: UInt32, groupId: Int64, isLocal: Bool) -> Int64 {
        if isLocal {
            self.messageStableIdToLocalId[messageStableId] = groupId
            return groupId
        } else {
            if let value = self.messageStableIdToLocalId[messageStableId] {
                return value
            } else {
                return groupId
            }
        }
    }
}

/// Whether `message` is the root of the forum topic `location` shows, which the topic's history does not display: its
/// `topicCreated` action, or the `groupCreated` one in a monoforum channel's or a forum bot's topic.
func isUndisplayedForumTopicRoot(_ message: Message, location: ChatLocation, additionalData: [AdditionalMessageHistoryViewDataEntry]) -> Bool {
    guard case let .replyThread(replyThreadMessage) = location, replyThreadMessage.isForumPost else {
        return false
    }
    for media in message.media {
        if let action = media as? TelegramMediaAction {
            if case .topicCreated = action.action {
                return true
            } else if case .groupCreated = action.action {
                var chatPeer: Peer?
                for entry in additionalData {
                    if case let .peer(_, peer) = entry {
                        chatPeer = peer
                    }
                }
                if let channel = chatPeer as? TelegramChannel, channel.isMonoForum {
                    return true
                } else if let user = chatPeer as? TelegramUser, user.isForum {
                    return true
                }
            }
        }
    }
    return false
}

private func ayuSignedDialogId(for peerId: PeerId) -> Int64? {
    switch peerId.namespace {
    case Namespaces.Peer.CloudUser:
        return AyuDialogId.user(peerId.id._internalGetInt64Value()).dialogId
    case Namespaces.Peer.CloudGroup:
        return AyuDialogId.basicGroup(peerId.id._internalGetInt64Value()).dialogId
    case Namespaces.Peer.CloudChannel:
        return AyuDialogId.channel(peerId.id._internalGetInt64Value()).dialogId
    default:
        return nil
    }
}

private func ayuIsBroadcastChannel(_ peer: Peer?) -> Bool {
    if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
        return true
    }
    return false
}

private func ayuIsEmojiOnlyText(_ text: String) -> Bool {
    var hasEmoji = false
    for character in text {
        if character.isWhitespace || character.isNewline {
            continue
        }
        let scalars = character.unicodeScalars
        guard let first = scalars.first else {
            return false
        }
        if scalars.contains(where: { $0.value == 0xFE0E }) {
            return false
        }
        let isEmoji: Bool
        if first.properties.isEmojiPresentation {
            isEmoji = true
        } else if scalars.count > 1,
                  first.properties.isEmoji,
                  scalars.contains(where: { $0.value == 0xFE0F || $0.value == 0x20E3 || $0.value == 0x200D }) {
            isEmoji = true
        } else if first.properties.isEmoji && first.value > 0x238C {
            isEmoji = true
        } else {
            isEmoji = false
        }
        if !isEmoji {
            return false
        }
        hasEmoji = true
    }
    return hasEmoji
}

private func ayuMessageTypeCode(for message: Message) -> Int {
    if message.attributes.contains(where: { $0 is RichTextMessageAttribute }) {
        return AyuMessageTypeCode.article.rawValue
    }

    for media in message.media {
        if let action = media as? TelegramMediaAction {
            switch action.action {
            case .photoUpdated:
                return AyuMessageTypeCode.actionPhoto.rawValue
            case .phoneCall, .groupPhoneCall, .conferenceCall:
                return AyuMessageTypeCode.phoneCall.rawValue
            case .giftPremium:
                return AyuMessageTypeCode.giftPremium.rawValue
            case .giftCode:
                return AyuMessageTypeCode.giftPremiumChannel.rawValue
            case .suggestedProfilePhoto:
                return AyuMessageTypeCode.suggestPhoto.rawValue
            case .setChatWallpaper, .setSameChatWallpaper:
                return AyuMessageTypeCode.actionWallpaper.rawValue
            case .giveawayLaunched:
                return AyuMessageTypeCode.giveaway.rawValue
            case .joinedChannel:
                return AyuMessageTypeCode.joinedChannel.rawValue
            case .giveawayResults:
                return AyuMessageTypeCode.giveawayResults.rawValue
            case .giftStars, .prizeStars, .starGift, .starGiftUnique:
                return AyuMessageTypeCode.giftStars.rawValue
            case .setChatTheme:
                return AyuMessageTypeCode.giftThemeUpdate.rawValue
            case .suggestedBirthday:
                return AyuMessageTypeCode.suggestBirthday.rawValue
            case .starGiftPurchaseOffer:
                return AyuMessageTypeCode.giftOffer.rawValue
            case .starGiftPurchaseOfferDeclined:
                return AyuMessageTypeCode.giftOfferRejected.rawValue
            case .communityChanged:
                return AyuMessageTypeCode.communityChanged.rawValue
            default:
                return AyuMessageTypeCode.dateOrService.rawValue
            }
        } else if media is TelegramMediaImage {
            return AyuMessageTypeCode.photo.rawValue
        } else if let file = media as? TelegramMediaFile {
            if file.isVoice {
                return AyuMessageTypeCode.voice.rawValue
            } else if file.isInstantVideo {
                return AyuMessageTypeCode.roundVideo.rawValue
            } else if file.isAnimatedSticker || file.isVideoSticker {
                return AyuMessageTypeCode.animatedSticker.rawValue
            } else if file.isSticker {
                return AyuMessageTypeCode.sticker.rawValue
            } else if file.isAnimated {
                return AyuMessageTypeCode.gif.rawValue
            } else if file.isVideo {
                return AyuMessageTypeCode.video.rawValue
            } else if file.isMusic {
                return AyuMessageTypeCode.music.rawValue
            } else {
                return AyuMessageTypeCode.file.rawValue
            }
        } else if media is TelegramMediaMap {
            return AyuMessageTypeCode.geo.rawValue
        } else if media is TelegramMediaContact {
            return AyuMessageTypeCode.contact.rawValue
        } else if media is TelegramMediaDice {
            return AyuMessageTypeCode.animatedSticker.rawValue
        } else if media is TelegramMediaPoll || media is TelegramMediaTodo {
            return AyuMessageTypeCode.poll.rawValue
        } else if let invoice = media as? TelegramMediaInvoice {
            if invoice.extendedMedia != nil {
                return AyuMessageTypeCode.extendedMediaPreview.rawValue
            }
        } else if let story = media as? TelegramMediaStory {
            return story.isMention ? AyuMessageTypeCode.storyMention.rawValue : AyuMessageTypeCode.story.rawValue
        } else if media is TelegramMediaGiveaway {
            return AyuMessageTypeCode.giveaway.rawValue
        } else if media is TelegramMediaGiveawayResults {
            return AyuMessageTypeCode.giveawayResults.rawValue
        } else if media is TelegramMediaPaidContent {
            return AyuMessageTypeCode.paidMedia.rawValue
        } else if let webpage = media as? TelegramMediaWebpage {
            if case let .Loaded(content) = webpage.content, content.instantPage != nil {
                return AyuMessageTypeCode.article.rawValue
            }
        }
    }

    if message.media.isEmpty && !message.text.isEmpty && ayuIsEmojiOnlyText(message.text) {
        return AyuMessageTypeCode.emojis.rawValue
    }

    return AyuMessageTypeCode.text.rawValue
}

private func ayuSnapshotMessageTypeCode(for mediaType: String?, text: String = "") -> Int {
    guard let mediaType = mediaType?.lowercased(), !mediaType.isEmpty else {
        if !text.isEmpty && ayuIsEmojiOnlyText(text) {
            return AyuMessageTypeCode.emojis.rawValue
        }
        return AyuMessageTypeCode.text.rawValue
    }
    switch mediaType {
    case "photo":
        return AyuMessageTypeCode.photo.rawValue
    case "voice":
        return AyuMessageTypeCode.voice.rawValue
    case "video":
        return AyuMessageTypeCode.video.rawValue
    case "geo", "location":
        return AyuMessageTypeCode.geo.rawValue
    case "round", "roundvideo", "round_video":
        return AyuMessageTypeCode.roundVideo.rawValue
    case "gif":
        return AyuMessageTypeCode.gif.rawValue
    case "document", "file":
        return AyuMessageTypeCode.file.rawValue
    case "contact":
        return AyuMessageTypeCode.contact.rawValue
    case "sticker":
        return AyuMessageTypeCode.sticker.rawValue
    case "dice", "animatedsticker", "animated_sticker":
        return AyuMessageTypeCode.animatedSticker.rawValue
    case "audio", "music":
        return AyuMessageTypeCode.music.rawValue
    case "poll":
        return AyuMessageTypeCode.poll.rawValue
    case "story":
        return AyuMessageTypeCode.story.rawValue
    default:
        return AyuMessageTypeCode.text.rawValue
    }
}

private func ayuFilterInput(
    for message: Message,
    accountPeerId: PeerId,
    chatDialogId: Int64,
    isBroadcastChannel: Bool,
    isForumChat: Bool,
    location: ChatLocation
) -> AyuFilterMessageInput {
    let accountUserId = accountPeerId.id._internalGetInt64Value()
    let isOutgoing = !message.effectivelyIncoming(accountPeerId)

    let authorDialogId = message.author.flatMap { ayuSignedDialogId(for: $0.id) }
    let authorIsUser = message.author is TelegramUser
    let authorIsBroadcastChannel = ayuIsBroadcastChannel(message.author)

    let forwardedAuthor = message.forwardInfo?.author ?? message.forwardInfo?.source
    let forwardedAuthorDialogId = forwardedAuthor.flatMap { ayuSignedDialogId(for: $0.id) }
    let forwardedAuthorIsUser = forwardedAuthor is TelegramUser
    let forwardedAuthorIsBroadcastChannel = ayuIsBroadcastChannel(forwardedAuthor)

    var viaBotDialogId: Int64?
    var replyAttribute: ReplyMessageAttribute?
    var replyMarkupAttribute: ReplyMarkupMessageAttribute?
    for attribute in message.attributes {
        if viaBotDialogId == nil, let inlineBot = attribute as? InlineBotMessageAttribute, let botPeerId = inlineBot.peerId {
            viaBotDialogId = ayuSignedDialogId(for: botPeerId)
        } else if replyAttribute == nil, let reply = attribute as? ReplyMessageAttribute {
            replyAttribute = reply
        } else if replyMarkupAttribute == nil, let markup = attribute as? ReplyMarkupMessageAttribute {
            replyMarkupAttribute = markup
        }
    }

    var replyAuthorDialogId: Int64?
    var replyAuthorIsUser = false
    var replyAuthorIsBroadcastChannel = false
    if let reply = replyAttribute {
        var isImplicitForumTopicReply = false
        if case let .replyThread(thread) = location,
           thread.isForumPost,
           reply.messageId.peerId == thread.peerId,
           Int64(reply.messageId.id) == thread.threadId,
           reply.quote == nil {
            isImplicitForumTopicReply = true
        } else if isForumChat,
                  reply.messageId.peerId == message.id.peerId,
                  let threadId = message.threadId,
                  Int64(reply.messageId.id) == threadId,
                  reply.quote == nil {
            isImplicitForumTopicReply = true
        }
        if !isImplicitForumTopicReply,
           let replyAuthor = message.associatedMessages[reply.messageId]?.author {
            replyAuthorDialogId = ayuSignedDialogId(for: replyAuthor.id)
            replyAuthorIsUser = replyAuthor is TelegramUser
            replyAuthorIsBroadcastChannel = ayuIsBroadcastChannel(replyAuthor)
        }
    }

    var entityUrls: [String] = []
    if let entities = message.textEntitiesAttribute?.entities, !entities.isEmpty {
        let nsText = message.text as NSString
        let utf16Length = nsText.length
        for entity in entities {
            switch entity.type {
            case .Url:
                let start = max(0, min(entity.range.lowerBound, utf16Length))
                let end = max(start, min(entity.range.upperBound, utf16Length))
                if end > start {
                    let extracted = nsText.substring(with: NSRange(location: start, length: end - start))
                    if !extracted.isEmpty {
                        entityUrls.append(extracted)
                    }
                }
            case let .TextUrl(url):
                if !url.isEmpty {
                    entityUrls.append(url)
                }
            default:
                break
            }
        }
    }

    var replyMarkupButtons: [(text: String, data: String)] = []
    if let markup = replyMarkupAttribute {
        for row in markup.rows {
            for button in row.buttons {
                let dataString: String
                switch button.action {
                case let .url(url):
                    dataString = url
                case let .urlAuth(url, _):
                    dataString = url
                case let .openWebView(url, _):
                    dataString = url
                case let .callback(_, data):
                    dataString = String(data: data.makeData(), encoding: .utf8) ?? ""
                case let .switchInline(_, query, _):
                    dataString = query
                case let .copyText(payload):
                    dataString = payload
                default:
                    dataString = ""
                }
                replyMarkupButtons.append((text: button.title, data: dataString))
            }
        }
    }

    return AyuFilterMessageInput(
        accountUserId: accountUserId,
        dialogId: chatDialogId,
        isBroadcastChannel: isBroadcastChannel,
        messageId: Int64(message.id.id),
        isOutgoing: isOutgoing,
        authorDialogId: authorDialogId,
        authorIsUser: authorIsUser,
        authorIsBroadcastChannel: authorIsBroadcastChannel,
        forwardedAuthorDialogId: forwardedAuthorDialogId,
        forwardedAuthorIsUser: forwardedAuthorIsUser,
        forwardedAuthorIsBroadcastChannel: forwardedAuthorIsBroadcastChannel,
        viaBotDialogId: viaBotDialogId,
        replyAuthorDialogId: replyAuthorDialogId,
        replyAuthorIsUser: replyAuthorIsUser,
        replyAuthorIsBroadcastChannel: replyAuthorIsBroadcastChannel,
        text: message.text,
        entityUrls: entityUrls,
        replyMarkupButtons: replyMarkupButtons,
        messageTypeCode: ayuMessageTypeCode(for: message)
    )
}

func chatHistoryEntriesForView(
    currentState: ChatHistoryEntriesForViewState,
    context: AccountContext,
    location: ChatLocation,
    subject: ChatControllerSubject?,
    view: MessageHistoryView,
    includeUnreadEntry: Bool,
    includeEmptyEntry: Bool,
    includeChatInfoEntry: Bool,
    includeEmbeddedSavedChatInfo: Bool,
    reverse: Bool,
    groupMessages: Bool,
    reverseGroupedMessages: Bool,
    selectedMessages: Set<MessageId>?,
    presentationData: ChatPresentationData,
    historyAppearsCleared: Bool,
    skipViewOnceMedia: Bool,
    pendingUnpinnedAllMessages: Bool,
    pendingRemovedMessages: Set<MessageId>,
    associatedData: ChatMessageItemAssociatedData,
    updatingMedia: [MessageId: ChatUpdatingMessageMedia],
    customChannelDiscussionReadState: MessageId?,
    customThreadOutgoingReadState: MessageId?,
    cachedData: CachedPeerData?,
    adMessage: Message?,
    dynamicAdMessages: [Message],
    isMusicPlaylist: Bool,
    pinToTopStableId: EngineMessage.StableId?
) -> ([ChatHistoryEntry], ChatHistoryEntriesForViewState) {
    var currentState = currentState
    
    if historyAppearsCleared {
        return ([], currentState)
    }
    var entries: [ChatHistoryEntry] = []
    var adminRanks: [PeerId: CachedChannelAdminRank] = [:]
    var stickersEnabled = true
    var chatPeer: Peer?
    var cachedPeerDataPeers: [PeerId: Peer] = [:]
    if let peerId = location.peerId {
        for additionalEntry in view.additionalData {
            if case let .cacheEntry(id, data) = additionalEntry {
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    if id == cachedChannelAdminRanksEntryId(peerId: peerId), let data = data?.get(CachedChannelAdminRanks.self) {
                        adminRanks = data.ranks
                    }
                }
            } else if case let .peer(_, peer) = additionalEntry {
                chatPeer = peer
                if let channel = peer as? TelegramChannel, !channel.flags.contains(.isGigagroup) {
                    if let defaultBannedRights = channel.defaultBannedRights, defaultBannedRights.flags.contains(.banSendStickers) {
                        stickersEnabled = false
                    }
                }
            } else if case let .cachedPeerData(_, peerData) = additionalEntry {
                if let cachedGroupData = peerData as? CachedGroupData, let participants = cachedGroupData.participants {
                    for participant in participants.participants {
                        switch participant {
                        case let .member(_, _, _, rank):
                            adminRanks[participant.peerId] = .member(rank)
                        case let .creator(_, rank):
                            adminRanks[participant.peerId] = .creator(rank)
                        case let .admin(_, _, _, rank):
                            adminRanks[participant.peerId] = .admin(rank)
                        }
                    }
                }
            } else if case let .cachedPeerDataPeers(_, peers) = additionalEntry {
                cachedPeerDataPeers = peers
            }
        }
    }
    
    var joinMessage: Message?
    if (associatedData.subject?.isService ?? false) {
        
    } else {
        if let peer = chatPeer as? TelegramChannel, case .broadcast = peer.info, case .member = peer.participationStatus, !peer.flags.contains(.isCreator) {
            joinMessage = Message(
                stableId: UInt32.max - 1000,
                stableVersion: 0,
                id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 0),
                globallyUniqueId: nil,
                groupingKey: nil,
                groupInfo: nil,
                threadId: nil,
                timestamp: peer.creationDate,
                flags: [.Incoming],
                tags: [],
                globalTags: [],
                localTags: [],
                customTags: [],
                forwardInfo: nil,
                author: chatPeer,
                text: "",
                attributes: [],
                media: [TelegramMediaAction(action: .joinedChannel)],
                peers: SimpleDictionary<PeerId, Peer>(),
                associatedMessages: SimpleDictionary<MessageId, Message>(),
                associatedMessageIds: [],
                associatedMedia: [:],
                associatedThreadInfo: nil,
                associatedStories: [:]
            )
        }
    }
    
    let ayuConfig = AyuSettingsManager.shared.currentConfiguration
    let ayuChatDialogId: Int64? = location.peerId.flatMap { ayuSignedDialogId(for: $0) }
    let ayuIsBroadcastChat = ayuIsBroadcastChannel(chatPeer)
    let ayuIsForumChat = chatPeer?.isForum ?? false
    let ayuFiltersActive = ayuConfig.filtersEnabled
        && ayuChatDialogId.map { !AyuFilterManager.shared.isShowingFilteredMessages(forDialogId: $0) } ?? false
    var ayuGroupedFilterInputs: [Int64: [AyuFilterMessageInput]] = [:]
    var ayuGroupedHideDecisions: [Int64: Bool] = [:]
    if ayuFiltersActive, let chatDialogId = ayuChatDialogId {
        let accountPeerId = context.account.peerId
        for entry in view.entries {
            let candidate = entry.message.withAppliedEphemeralReplacementMessage()
            if pendingRemovedMessages.contains(candidate.id) {
                continue
            }
            if let groupingKey = candidate.groupingKey {
                let input = ayuFilterInput(
                    for: candidate,
                    accountPeerId: accountPeerId,
                    chatDialogId: chatDialogId,
                    isBroadcastChannel: ayuIsBroadcastChat,
                    isForumChat: ayuIsForumChat,
                    location: location
                )
                ayuGroupedFilterInputs[groupingKey, default: []].append(input)
            }
        }
        for key in ayuGroupedFilterInputs.keys {
            ayuGroupedFilterInputs[key]?.sort { $0.messageId < $1.messageId }
        }
    }

    var count = 0
    loop: for entry in view.entries {
        var message = entry.message.withAppliedEphemeralReplacementMessage()
        var isRead = entry.isRead
        
        var pinToTop = false
        if message.stableId == pinToTopStableId {
            pinToTop = true
        }
        
        if pendingRemovedMessages.contains(message.id) {
            continue
        }

        if ayuFiltersActive, let chatDialogId = ayuChatDialogId {
            let shouldHide: Bool
            if let groupingKey = message.groupingKey,
               let sortedSiblings = ayuGroupedFilterInputs[groupingKey],
               let primary = sortedSiblings.first {
                if let cached = ayuGroupedHideDecisions[groupingKey] {
                    shouldHide = cached
                } else {
                    let decision = AyuFilterManager.shared.shouldHide(
                        primary,
                        groupInputs: Array(sortedSiblings.dropFirst()),
                        configuration: ayuConfig
                    )
                    ayuGroupedHideDecisions[groupingKey] = decision
                    shouldHide = decision
                }
            } else {
                let input = ayuFilterInput(
                    for: message,
                    accountPeerId: context.account.peerId,
                    chatDialogId: chatDialogId,
                    isBroadcastChannel: ayuIsBroadcastChat,
                    isForumChat: ayuIsForumChat,
                    location: location
                )
                shouldHide = AyuFilterManager.shared.shouldHide(
                    input,
                    groupInputs: [],
                    configuration: ayuConfig
                )
            }
            if shouldHide {
                continue loop
            }
        }

        if ayuConfig.filterZalgo && !message.text.isEmpty {
            let filteredText = AyuZalgoFilter.filter(message.text)
            if filteredText != message.text {
                message = message.withUpdatedText(filteredText)
            }
        }
        
        if case let .replyThread(replyThreadMessage) = location, replyThreadMessage.isForumPost {
            if isUndisplayedForumTopicRoot(message, location: location, additionalData: view.additionalData) {
                continue loop
            }
        } else if case .peer = location {
            for media in message.media {
                if let action = media as? TelegramMediaAction, case .groupCreated = action.action {
                    var chatPeer: Peer?
                    for entry in view.additionalData {
                        if case let .peer(_, peer) = entry {
                            chatPeer = peer
                        }
                    }
                    if let channel = chatPeer as? TelegramChannel, channel.isMonoForum {
                        continue loop
                    } else if let user = chatPeer as? TelegramChannel, user.isForum {
                        continue loop
                    }
                }
            }
        }
        
        count += 1
        
        if let customThreadOutgoingReadState = customThreadOutgoingReadState {
            isRead = customThreadOutgoingReadState >= message.id
        }
        
        if let customChannelDiscussionReadState = customChannelDiscussionReadState {
            attibuteLoop: for i in 0 ..< message.attributes.count {
                if let attribute = message.attributes[i] as? ReplyThreadMessageAttribute {
                    if let maxReadMessageId = attribute.maxReadMessageId {
                        if maxReadMessageId < customChannelDiscussionReadState.id {
                            var attributes = message.attributes
                            attributes[i] = ReplyThreadMessageAttribute(count: attribute.count, latestUsers: attribute.latestUsers, commentsPeerId: attribute.commentsPeerId, maxMessageId: attribute.maxMessageId, maxReadMessageId: customChannelDiscussionReadState.id)
                            message = message.withUpdatedAttributes(attributes)
                        }
                    }
                    break attibuteLoop
                }
            }
        }
        
        if skipViewOnceMedia, message.hasMediaViewTimer, message.minAutoremoveOrClearTimeout != viewOnceTimeout {
            continue loop
        }
        
        var contentTypeHint: ChatMessageEntryContentType = .generic
        
        for media in message.media {
            if media is TelegramMediaDice {
                contentTypeHint = .animatedEmoji
            }
            if let action = media as? TelegramMediaAction {
                switch action.action {
                    case .channelMigratedFromGroup, .groupMigratedToChannel, .historyCleared:
                        continue loop
                    default:
                        break
                }
            }
        }
    
        var adminRank: CachedChannelAdminRank?
        if let author = message.author {
            adminRank = adminRanks[author.id]
        }
        
        if presentationData.largeEmoji, message.media.isEmpty {
            if messageIsEligibleForLargeCustomEmoji(EngineMessage(message)) {
                contentTypeHint = .animatedEmoji
            } else if stickersEnabled && message.text.count == 1, let _ = associatedData.animatedEmojiStickers[message.text.basicEmoji.0], (message.textEntitiesAttribute?.entities.isEmpty ?? true) {
                contentTypeHint = .animatedEmoji
            } else if messageIsEligibleForLargeEmoji(EngineMessage(message)) {
                contentTypeHint = .animatedEmoji
            }
        }
    
        if groupMessages || reverseGroupedMessages {
            if let messageGroupingKey = message.groupingKey {
                let selection: ChatHistoryMessageSelection
                if let selectedMessages = selectedMessages {
                    selection = .selectable(selected: selectedMessages.contains(message.id), num: nil)
                } else {
                    selection = .none
                }
                
                var isCentered = false
                if case let .messageOptions(_, _, info) = associatedData.subject, case let .link(link) = info {
                    isCentered = link.isCentered
                }
                
                let attributes = ChatMessageEntryAttributes(rank: adminRank, isContact: entry.attributes.authorIsContact, contentTypeHint: contentTypeHint, updatingMedia: updatingMedia[message.id], isPlaying: message.index == associatedData.currentlyPlayingMessageId, isCentered: isCentered, authorStoryStats: message.author.flatMap { view.peerStoryStats[$0.id] }, displayContinueThreadFooter: false, pinToTop: pinToTop)
                
                let groupStableId = currentState.messageGroupStableId(messageStableId: message.stableId, groupId: messageGroupingKey, isLocal: Namespaces.Message.allLocal.contains(message.id.namespace))
                var found = false
                for i in 0 ..< entries.count {
                    if case let .MessageEntry(currentMessage, _, currentIsRead, currentLocation, currentSelection, currentAttributes) = entries[i], let currentGroupingKey = currentMessage.groupingKey, currentState.messageGroupStableId(messageStableId: currentMessage.stableId, groupId: currentGroupingKey, isLocal: Namespaces.Message.allLocal.contains(currentMessage.id.namespace)) == groupStableId {
                        found = true
                        
                        var currentMessages: [(Message, Bool, ChatHistoryMessageSelection, ChatMessageEntryAttributes, MessageHistoryEntryLocation?)] = []
                        
                        var currentAttributes = currentAttributes
                        currentAttributes.groupStableId = nil
                        currentMessages.append((currentMessage, currentIsRead, currentSelection, currentAttributes, currentLocation))
                        if reverseGroupedMessages {
                            currentMessages.insert((message, isRead, selection, attributes, entry.location), at: 0)
                        } else {
                            currentMessages.append((message, isRead, selection, attributes, entry.location))
                        }
                        
                        entries[i] = .MessageGroupEntry(groupStableId, currentMessages, presentationData)
                    } else if case let .MessageGroupEntry(currentGroupStableId, currentMessages, _) = entries[i], currentGroupStableId == groupStableId {
                        found = true
                        
                        var currentMessages = currentMessages
                        if reverseGroupedMessages {
                            currentMessages.insert((message, isRead, selection, attributes, entry.location), at: 0)
                        } else {
                            currentMessages.append((message, isRead, selection, attributes, entry.location))
                        }
                        entries[i] = .MessageGroupEntry(currentGroupStableId, currentMessages, presentationData)
                    }
                }
                if !found {
                    var attributes = attributes
                    if groupMessages {
                        // Alone so far: keep the identity of the album entry it becomes once another of
                        // the album's messages loads. Not when albums are split into messages below.
                        attributes.groupStableId = groupStableId
                    }
                    entries.append(.MessageEntry(message, presentationData, isRead, entry.location, selection, attributes))
                }
            } else {
                let selection: ChatHistoryMessageSelection
                if let selectedMessages = selectedMessages {
                    selection = .selectable(selected: selectedMessages.contains(message.id), num: nil)
                } else {
                    selection = .none
                }
                
                var isCentered = false
                if case let .messageOptions(_, _, info) = associatedData.subject, case let .link(link) = info {
                    isCentered = link.isCentered
                }
                
                entries.append(.MessageEntry(message, presentationData, isRead, entry.location, selection, ChatMessageEntryAttributes(rank: adminRank, isContact: entry.attributes.authorIsContact, contentTypeHint: contentTypeHint, updatingMedia: updatingMedia[message.id], isPlaying: message.index == associatedData.currentlyPlayingMessageId, isCentered: isCentered, authorStoryStats: message.author.flatMap { view.peerStoryStats[$0.id] }, displayContinueThreadFooter: false, pinToTop: pinToTop)))
            }
        } else {
            let selection: ChatHistoryMessageSelection
            if let selectedMessages = selectedMessages {
                selection = .selectable(selected: selectedMessages.contains(message.id), num: nil)
            } else {
                selection = .none
            }
            
            entries.append(.MessageEntry(message, presentationData, isRead, entry.location, selection, ChatMessageEntryAttributes(rank: adminRank, isContact: entry.attributes.authorIsContact, contentTypeHint: contentTypeHint, updatingMedia: updatingMedia[message.id], isPlaying: message.index == associatedData.currentlyPlayingMessageId, isCentered: false, authorStoryStats: message.author.flatMap { view.peerStoryStats[$0.id] }, displayContinueThreadFooter: false, pinToTop: pinToTop)))
        }
    }
    
    if !groupMessages && reverseGroupedMessages {
        var flatEntries: [ChatHistoryEntry] = []
        
        for entry in entries {
            switch entry {
            case let .MessageGroupEntry(_, messages, presentationData):
                for (message, isRead, selection, attributes, location) in messages {
                    flatEntries.append(.MessageEntry(message, presentationData, isRead, location, selection, attributes))
                }
            default:
                flatEntries.append(entry)
            }
        }
        entries = flatEntries
    }

    var appendedAyuDeleted = false
    let ayuSubjectAllowsDeletedProjection: Bool
    switch subject {
    case .none, .message:
        ayuSubjectAllowsDeletedProjection = true
    case .tag, .scheduledMessages, .pinnedMessages, .messageOptions, .customChatContents:
        ayuSubjectAllowsDeletedProjection = false
    }

    if ayuConfig.saveDeletedMessages,
       !historyAppearsCleared,
       !isMusicPlaylist,
       ayuSubjectAllowsDeletedProjection,
       !(associatedData.subject?.isService ?? false),
       let peerId = location.peerId {
        let ayuDialog: AyuDialogId?
        switch peerId.namespace {
        case Namespaces.Peer.CloudUser:
            ayuDialog = .user(peerId.id._internalGetInt64Value())
        case Namespaces.Peer.CloudGroup:
            ayuDialog = .basicGroup(peerId.id._internalGetInt64Value())
        case Namespaces.Peer.CloudChannel:
            ayuDialog = .channel(peerId.id._internalGetInt64Value())
        default:
            ayuDialog = nil
        }

        if let ayuDialog = ayuDialog {
            let userId = context.account.peerId.id._internalGetInt64Value()
            let dialogId = ayuDialog.dialogId
            let topicId = location.threadId ?? 0

            var existingCloudIds = Set<Int64>()
            var minCloudId: Int64?
            var maxCloudId: Int64?
            var knownPeers: [PeerId: Peer] = cachedPeerDataPeers
            if let chatPeer = chatPeer {
                knownPeers[chatPeer.id] = chatPeer
            }
            if let accountPeer = associatedData.accountPeer {
                let rawAccountPeer = accountPeer._asPeer()
                knownPeers[rawAccountPeer.id] = rawAccountPeer
            }
            for viewEntry in view.entries {
                let liveMessage = viewEntry.message
                if liveMessage.id.namespace == Namespaces.Message.Cloud {
                    let msgId = Int64(liveMessage.id.id)
                    existingCloudIds.insert(msgId)
                    if let currentMin = minCloudId {
                        if msgId < currentMin {
                            minCloudId = msgId
                        }
                    } else {
                        minCloudId = msgId
                    }
                    if let currentMax = maxCloudId {
                        if msgId > currentMax {
                            maxCloudId = msgId
                        }
                    } else {
                        maxCloudId = msgId
                    }
                }
                if let author = liveMessage.author {
                    knownPeers[author.id] = author
                }
                for (knownPeerId, knownPeer) in liveMessage.peers {
                    knownPeers[knownPeerId] = knownPeer
                }
            }

            let lowerCloudBound: Int64?
            if let earlierId = view.earlierId {
                if let minCloudId = minCloudId {
                    lowerCloudBound = minCloudId
                } else if earlierId.id.namespace == Namespaces.Message.Cloud {
                    lowerCloudBound = Int64(earlierId.id.id)
                } else {
                    lowerCloudBound = nil
                }
            } else {
                lowerCloudBound = nil
            }

            let upperCloudBound: Int64?
            if let laterId = view.laterId {
                if let maxCloudId = maxCloudId {
                    upperCloudBound = maxCloudId
                } else if laterId.id.namespace == Namespaces.Message.Cloud {
                    upperCloudBound = Int64(laterId.id.id)
                } else {
                    upperCloudBound = nil
                }
            } else {
                upperCloudBound = nil
            }

            let hasUnboundedPaginatedEdge = (view.earlierId != nil && lowerCloudBound == nil) || (view.laterId != nil && upperCloudBound == nil)
            let canProjectWindow = (!view.isLoading || !existingCloudIds.isEmpty) && !hasUnboundedPaginatedEdge
            if canProjectWindow {
                let snapshots = (try? AyuHistoryManager.shared.fetchDeletedMessages(
                    userId: userId,
                    dialogId: dialogId,
                    topicId: topicId,
                    minMessageId: lowerCloudBound,
                    maxMessageId: upperCloudBound,
                    limit: 200
                )) ?? []

                let shouldFilterDeletedSnapshots = ayuConfig.filtersEnabled
                    && !AyuFilterManager.shared.isShowingFilteredMessages(forDialogId: dialogId)
                var groupedSnapshotInputs: [Int64: [AyuFilterMessageInput]] = [:]
                var groupedSnapshotHideDecisions: [Int64: Bool] = [:]
                if shouldFilterDeletedSnapshots {
                    for snapshot in snapshots where snapshot.groupedId != 0 {
                        if snapshot.messageId <= 0 || snapshot.messageId > Int64(Int32.max) || existingCloudIds.contains(snapshot.messageId) {
                            continue
                        }
                        let snapshotMessageId = MessageId(
                            peerId: peerId,
                            namespace: Namespaces.Message.Cloud,
                            id: Int32(clamping: snapshot.messageId)
                        )
                        if pendingRemovedMessages.contains(snapshotMessageId) {
                            continue
                        }
                        let snapAuthorDialogId: Int64?
                        let snapAuthorIsUser: Bool
                        let snapAuthorIsBroadcast: Bool
                        if snapshot.isOutgoing {
                            snapAuthorDialogId = userId
                            snapAuthorIsUser = true
                            snapAuthorIsBroadcast = false
                        } else if let chatPeer = chatPeer, snapshot.fromId == chatPeer.id.id._internalGetInt64Value() {
                            snapAuthorDialogId = ayuSignedDialogId(for: chatPeer.id)
                            snapAuthorIsUser = chatPeer is TelegramUser
                            snapAuthorIsBroadcast = ayuIsBroadcastChannel(chatPeer)
                        } else if snapshot.fromId > 0 {
                            snapAuthorDialogId = AyuDialogId.user(snapshot.fromId).dialogId
                            snapAuthorIsUser = true
                            snapAuthorIsBroadcast = false
                        } else {
                            snapAuthorDialogId = chatPeer.flatMap { ayuSignedDialogId(for: $0.id) }
                            snapAuthorIsUser = chatPeer is TelegramUser
                            snapAuthorIsBroadcast = ayuIsBroadcastChannel(chatPeer)
                        }
                        let groupInput = AyuFilterMessageInput(
                            accountUserId: userId,
                            dialogId: dialogId,
                            isBroadcastChannel: ayuIsBroadcastChat,
                            messageId: snapshot.messageId,
                            isOutgoing: snapshot.isOutgoing,
                            authorDialogId: snapAuthorDialogId,
                            authorIsUser: snapAuthorIsUser,
                            authorIsBroadcastChannel: snapAuthorIsBroadcast,
                            text: snapshot.text,
                            messageTypeCode: ayuSnapshotMessageTypeCode(for: snapshot.mediaType, text: snapshot.text)
                        )
                        groupedSnapshotInputs[snapshot.groupedId, default: []].append(groupInput)
                    }
                    for key in groupedSnapshotInputs.keys {
                        groupedSnapshotInputs[key]?.sort { $0.messageId < $1.messageId }
                    }
                }

                var appendedDeleted = false
                for snapshot in snapshots {
                    if snapshot.messageId <= 0 || snapshot.messageId > Int64(Int32.max) {
                        continue
                    }
                    if existingCloudIds.contains(snapshot.messageId) {
                        continue
                    }

                    let messageId = MessageId(
                        peerId: peerId,
                        namespace: Namespaces.Message.Cloud,
                        id: Int32(clamping: snapshot.messageId)
                    )
                    if pendingRemovedMessages.contains(messageId) {
                        continue
                    }

                    let author: Peer?
                    if snapshot.isOutgoing {
                        if let accountPeer = knownPeers[context.account.peerId] {
                            author = accountPeer
                        } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                            author = chatPeer
                        } else {
                            author = TelegramUser(
                                id: context.account.peerId,
                                accessHash: nil,
                                firstName: snapshot.authorName ?? "You",
                                lastName: nil,
                                username: nil,
                                phone: nil,
                                photo: [],
                                botInfo: nil,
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
                    } else if let chatPeer = chatPeer, snapshot.fromId == chatPeer.id.id._internalGetInt64Value() {
                        author = chatPeer
                    } else if snapshot.fromId > 0 {
                        let authorPeerId = PeerId(
                            namespace: Namespaces.Peer.CloudUser,
                            id: PeerId.Id._internalFromInt64Value(snapshot.fromId)
                        )
                        if let resolved = knownPeers[authorPeerId] {
                            author = resolved
                        } else {
                            author = TelegramUser(
                                id: authorPeerId,
                                accessHash: nil,
                                firstName: snapshot.authorName ?? "Deleted Message",
                                lastName: nil,
                                username: nil,
                                phone: nil,
                                photo: [],
                                botInfo: nil,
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
                    } else {
                        author = chatPeer
                    }

                    if shouldFilterDeletedSnapshots {
                        let shouldHideSnapshot: Bool
                        if snapshot.groupedId != 0,
                           let sortedSiblings = groupedSnapshotInputs[snapshot.groupedId],
                           let primary = sortedSiblings.first {
                            if let cached = groupedSnapshotHideDecisions[snapshot.groupedId] {
                                shouldHideSnapshot = cached
                            } else {
                                let decision = AyuFilterManager.shared.shouldHide(
                                    primary,
                                    groupInputs: Array(sortedSiblings.dropFirst()),
                                    configuration: ayuConfig
                                )
                                groupedSnapshotHideDecisions[snapshot.groupedId] = decision
                                shouldHideSnapshot = decision
                            }
                        } else {
                            let snapshotInput = AyuFilterMessageInput(
                                accountUserId: userId,
                                dialogId: dialogId,
                                isBroadcastChannel: ayuIsBroadcastChat,
                                messageId: snapshot.messageId,
                                isOutgoing: snapshot.isOutgoing,
                                authorDialogId: author.flatMap { ayuSignedDialogId(for: $0.id) } ?? (snapshot.fromId > 0 ? AyuDialogId.user(snapshot.fromId).dialogId : nil),
                                authorIsUser: (author is TelegramUser) || (author == nil && snapshot.fromId > 0),
                                authorIsBroadcastChannel: ayuIsBroadcastChannel(author),
                                text: snapshot.text,
                                messageTypeCode: ayuSnapshotMessageTypeCode(for: snapshot.mediaType, text: snapshot.text)
                            )
                            shouldHideSnapshot = AyuFilterManager.shared.shouldHide(
                                snapshotInput,
                                groupInputs: [],
                                configuration: ayuConfig
                            )
                        }
                        if shouldHideSnapshot {
                            continue
                        }
                    }

                    var messagePeers = SimpleDictionary<PeerId, Peer>()
                    if let chatPeer = chatPeer {
                        messagePeers[chatPeer.id] = chatPeer
                    }
                    if let author = author {
                        messagePeers[author.id] = author
                    }

                    var messageAttributes: [MessageAttribute] = []
                    if snapshot.editDate > 0 {
                        messageAttributes.append(EditedMessageAttribute(date: Int32(clamping: snapshot.editDate), isHidden: false))
                    }

                    let rawDisplayText: String
                    if !snapshot.text.isEmpty {
                        rawDisplayText = snapshot.text
                    } else if let fileName = snapshot.fileName, !fileName.isEmpty {
                        rawDisplayText = "[\(fileName)]"
                    } else if let mediaType = snapshot.mediaType, !mediaType.isEmpty {
                        rawDisplayText = "[\(mediaType)]"
                    } else {
                        rawDisplayText = "[Deleted message]"
                    }
                    let displayText = ayuConfig.filterZalgo ? AyuZalgoFilter.filter(rawDisplayText) : rawDisplayText

                    let syntheticStableId: UInt32 = 0xE000_0000 | (UInt32(truncatingIfNeeded: snapshot.messageId) & 0x0FFF_FFFF)
                    let syntheticMessage = Message(
                        stableId: syntheticStableId,
                        stableVersion: 0,
                        id: messageId,
                        globallyUniqueId: nil,
                        groupingKey: nil,
                        groupInfo: nil,
                        threadId: snapshot.topicId != 0 ? snapshot.topicId : nil,
                        timestamp: Int32(clamping: snapshot.date),
                        flags: snapshot.isOutgoing ? [] : [.Incoming],
                        tags: [],
                        globalTags: [],
                        localTags: [],
                        customTags: [],
                        forwardInfo: nil,
                        author: author,
                        text: displayText,
                        attributes: messageAttributes,
                        media: [],
                        peers: messagePeers,
                        associatedMessages: SimpleDictionary<MessageId, Message>(),
                        associatedMessageIds: [],
                        associatedMedia: [:],
                        associatedThreadInfo: nil,
                        associatedStories: [:]
                    )

                    let selection: ChatHistoryMessageSelection
                    if let selectedMessages = selectedMessages {
                        selection = .selectable(selected: selectedMessages.contains(messageId), num: nil)
                    } else {
                        selection = .none
                    }

                    let adminRank = author.flatMap { adminRanks[$0.id] }
                    let entryAttributes = ChatMessageEntryAttributes(
                        rank: adminRank,
                        isContact: false,
                        contentTypeHint: .generic,
                        updatingMedia: nil,
                        isPlaying: false,
                        isCentered: false,
                        authorStoryStats: nil,
                        displayContinueThreadFooter: false,
                        pinToTop: false,
                        isAyuDeleted: true
                    )
                    entries.append(.MessageEntry(syntheticMessage, presentationData, true, nil, selection, entryAttributes))
                    appendedDeleted = true
                }

                if appendedDeleted {
                    appendedAyuDeleted = true
                    entries.sort(by: <)
                }
            }
        }
    }
    
    var addBotForumHeader = false
    if location.threadId == nil, let user = chatPeer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser), !entries.isEmpty, !view.holeEarlier, !view.isLoading {
        addBotForumHeader = true
        outer: for i in (0 ..< entries.count).reversed() {
            switch entries[i] {
            case let .MessageEntry(message, presentationData, isRead, location, selection, attributes):
                if message.threadId == nil {
                    continue outer
                }
                for media in message.media {
                    if let _ = media as? TelegramMediaAction {
                        continue outer
                    }
                }
                var attributes = attributes
                if let subject, case .pinnedMessages = subject {
                } else {
                    attributes.displayContinueThreadFooter = true
                }
                entries[i] = .MessageEntry(message, presentationData, isRead, location, selection, attributes)
                break outer
            default:
                break
            }
        }
    }
    
    let insertPendingProcessingMessage: ([Message], Int) -> Void = { messages, index in
        let serviceMessage = Message(
            stableId: UInt32.max - messages[0].stableId,
            stableVersion: 0,
            id: MessageId(peerId: messages[0].id.peerId, namespace: -1, id: messages[0].id.id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: messages[0].timestamp,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: [],
            media: [TelegramMediaAction(action: .customText(text: presentationData.strings.Chat_VideoProcessingServiceMessage(Int32(messages.count)), entities: [], additionalAttributes: nil))],
            peers: SimpleDictionary<PeerId, Peer>(),
            associatedMessages: SimpleDictionary<MessageId, Message>(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
        entries.insert(.MessageEntry(serviceMessage, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)), at: index)
    }
    
    for i in (0 ..< entries.count).reversed() {
        switch entries[i] {
        case let .MessageEntry(message, _, _, _, _, _):
            if message.id.namespace == Namespaces.Message.ScheduledCloud && message.pendingProcessingAttribute != nil {
                insertPendingProcessingMessage([message], i)
            }
        case let .MessageGroupEntry(_, messages, _):
            if !messages.isEmpty && messages[0].0.id.namespace == Namespaces.Message.ScheduledCloud {
                var videoCount = 0
                for message in messages {
                    if message.0.pendingProcessingAttribute != nil {
                        videoCount += 1
                    }
                }
                if videoCount != 0 {
                    insertPendingProcessingMessage(messages.map(\.0), i)
                }
            }
        default:
            break
        }
    }
    
    if let lowerTimestamp = view.entries.last?.message.timestamp, let upperTimestamp = view.entries.first?.message.timestamp {
        if let joinMessage {
            var insertAtPosition: Int?
            if joinMessage.timestamp >= lowerTimestamp && view.laterId == nil {
                insertAtPosition = entries.count
            } else if joinMessage.timestamp < lowerTimestamp && joinMessage.timestamp > upperTimestamp {
                for i in 0 ..< entries.count {
                    if let timestamp = entries[i].timestamp, timestamp > joinMessage.timestamp {
                        insertAtPosition = i
                        break
                    }
                }
            }
            if let insertAtPosition {
                entries.insert(.MessageEntry(joinMessage, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)), at: insertAtPosition)
            }
        }
    }
        
    if let maxReadIndex = view.maxReadIndex, includeUnreadEntry {
        var i = 0
        let unreadEntry: ChatHistoryEntry = .UnreadEntry(maxReadIndex, presentationData)
        for entry in entries {
            if case let .MessageGroupEntry(_, messages, _) = entry {
                if !messages.isEmpty && maxReadIndex >= messages[0].0.index {
                    i += 1
                    continue
                }
            }
            if entry > unreadEntry {
                if i != 0 {
                    entries.insert(unreadEntry, at: i)
                }
                break
            }
            i += 1
        }
    }
    
    var addedThreadHead = false
    if case let .replyThread(replyThreadMessage) = location, !replyThreadMessage.isForumPost, view.earlierId == nil, !view.holeEarlier, !view.isLoading, !isMusicPlaylist {
        loop: for entry in view.additionalData {
            switch entry {
            case let .message(id, messages) where id == replyThreadMessage.effectiveTopId:
                if !messages.isEmpty {
                    let selection: ChatHistoryMessageSelection = .none
                    
                    let topMessage = messages[0]
                    
                    var hasTopicCreated = false
                    inner: for media in topMessage.media {
                        if let action = media as? TelegramMediaAction {
                            switch action.action {
                                case .topicCreated:
                                    hasTopicCreated = true
                                    break inner
                                default:
                                    break
                            }
                        }
                    }
                    
                    var adminRank: CachedChannelAdminRank?
                    if let author = topMessage.author {
                        adminRank = adminRanks[author.id]
                    }
                    
                    var contentTypeHint: ChatMessageEntryContentType = .generic
                    if presentationData.largeEmoji, topMessage.media.isEmpty {
                        if messageIsEligibleForLargeCustomEmoji(EngineMessage(topMessage)) {
                            contentTypeHint = .animatedEmoji
                        } else if stickersEnabled && topMessage.text.count == 1, let _ = associatedData.animatedEmojiStickers[topMessage.text.basicEmoji.0] {
                            contentTypeHint = .animatedEmoji
                        } else if messageIsEligibleForLargeEmoji(EngineMessage(topMessage)) {
                            contentTypeHint = .animatedEmoji
                        }
                    }
                    
                    addedThreadHead = true
                    if messages.count > 1, let groupingKey = messages[0].groupingKey {
                        var groupMessages: [(Message, Bool, ChatHistoryMessageSelection, ChatMessageEntryAttributes, MessageHistoryEntryLocation?)] = []
                        for message in messages {
                            groupMessages.append((message, false, .none, ChatMessageEntryAttributes(rank: adminRank, isContact: false, contentTypeHint: contentTypeHint, updatingMedia: updatingMedia[message.id], isPlaying: false, isCentered: false, authorStoryStats: message.author.flatMap { view.peerStoryStats[$0.id] }, displayContinueThreadFooter: false, pinToTop: false), nil))
                        }
                        entries.insert(.MessageGroupEntry(groupingKey, groupMessages, presentationData), at: 0)
                    } else {
                        if !hasTopicCreated {
                            entries.insert(.MessageEntry(messages[0], presentationData, false, nil, selection, ChatMessageEntryAttributes(rank: adminRank, isContact: false, contentTypeHint: contentTypeHint, updatingMedia: updatingMedia[messages[0].id], isPlaying: false, isCentered: false, authorStoryStats: messages[0].author.flatMap { view.peerStoryStats[$0.id] }, displayContinueThreadFooter: false, pinToTop: false)), at: 0)
                        }
                    }
                    
                    if !replyThreadMessage.isForumPost {
                        let replyCount = view.entries.isEmpty ? 0 : 1
                        entries.insert(.ReplyCountEntry(messages[0].index, replyThreadMessage.isChannelPost, replyCount, presentationData), at: 1)
                    }
                }
                break loop
            default:
                break
            }
        }
    }
    
    if includeChatInfoEntry {
        if view.earlierId == nil, !view.isLoading {
            var chatPeer: Peer?
            var cachedPeerData: CachedPeerData?
            for entry in view.additionalData {
                if case let .cachedPeerData(_, data) = entry {
                    cachedPeerData = data
                } else if case let .peer(_, peer) = entry {
                    chatPeer = peer
                }
            }
            if case let .peer(peerId) = location, peerId.isReplies {
                entries.insert(.ChatInfoEntry(.botInfo(title: "", text: presentationData.strings.RepliesChat_DescriptionText, photo: nil, video: nil, peer: nil, managedByBot: nil), presentationData), at: 0)
            } else if case let .peer(peerId) = location, peerId.isVerificationCodes {
                entries.insert(.ChatInfoEntry(.botInfo(title: "", text: presentationData.strings.VerificationCodes_DescriptionText, photo: nil, video: nil, peer: nil, managedByBot: nil), presentationData), at: 0)
            } else if let cachedPeerData = cachedPeerData as? CachedUserData {
                // A bot's owner (`peerSettings.bot_owner_id`), under the bot's description: inserted first, so the
                // description below lands above it. Not for the owner themself.
                var displayBotOwner = location.threadId == nil
                if let subject, case .pinnedMessages = subject {
                    displayBotOwner = false
                }
                if displayBotOwner, let chatPeer, cachedPeerData.botInfo != nil, let botOwnerId = cachedPeerData.peerStatusSettings?.botOwnerId, botOwnerId != context.account.peerId, let botOwner = cachedPeerDataPeers[botOwnerId] {
                    let text = presentationData.strings.Chat_BotInvite_OwnedBy(EnginePeer(chatPeer).compactDisplayTitle, EnginePeer(botOwner).compactDisplayTitle)
                    var entities: [MessageTextEntity] = []
                    for range in text.ranges {
                        entities.append(MessageTextEntity(range: range.range.lowerBound ..< range.range.upperBound, type: .Bold))
                    }
                    let message = Message(
                        stableId: UInt32.max - 1003,
                        stableVersion: 0,
                        id: MessageId(peerId: chatPeer.id, namespace: Namespaces.Message.Local, id: -3),
                        globallyUniqueId: nil,
                        groupingKey: nil,
                        groupInfo: nil,
                        threadId: nil,
                        timestamp: 3,
                        flags: [.Incoming],
                        tags: [],
                        globalTags: [],
                        localTags: [],
                        customTags: [],
                        forwardInfo: nil,
                        author: chatPeer,
                        text: "",
                        attributes: [],
                        media: [TelegramMediaAction(action: .customText(
                            text: text.string,
                            entities: entities,
                            additionalAttributes: nil
                        ))],
                        peers: SimpleDictionary<PeerId, Peer>(),
                        associatedMessages: SimpleDictionary<MessageId, Message>(),
                        associatedMessageIds: [],
                        associatedMedia: [:],
                        associatedThreadInfo: nil,
                        associatedStories: [:]
                    )
                    entries.insert(.MessageEntry(message, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)), at: 0)
                }
                
                if let botInfo = cachedPeerData.botInfo, !botInfo.description.isEmpty {
                    if location.threadId == nil {
                        if let subject, case .pinnedMessages = subject {
                        } else {
                            entries.insert(.ChatInfoEntry(.botInfo(title: presentationData.strings.Bot_DescriptionTitle, text: botInfo.description, photo: botInfo.photo, video: botInfo.video, peer: nil, managedByBot: nil), presentationData), at: 0)
                        }
                    }
                } else if let botManagerId = cachedPeerData.botManagerId, let managedByBot = cachedPeerDataPeers[botManagerId], let peer = chatPeer.flatMap(EnginePeer.init) {
                    entries.insert(.ChatInfoEntry(.botInfo(title: "", text: "", photo: nil, video: nil, peer: peer, managedByBot: EnginePeer(managedByBot)), presentationData), at: 0)
                } else if let peerStatusSettings = cachedPeerData.peerStatusSettings, peerStatusSettings.registrationDate != nil || peerStatusSettings.phoneCountry != nil {
                    if peerStatusSettings.flags.contains(.canAddContact) || peerStatusSettings.flags.contains(.canReport) || peerStatusSettings.flags.contains(.canBlock) {
                        
                        if let chatPeer, let photoChangeDate = peerStatusSettings.photoChangeDate, photoChangeDate > 0 {
                            let timeText = stringForIntervalSinceUpdateAction(strings: presentationData.strings, value: photoChangeDate)
                            let text = presentationData.strings.Chat_NonContactUser_UpdatedPhoto(timeText)
                            var entities: [MessageTextEntity] = []
                            for range in text.ranges {
                                entities.append(MessageTextEntity(range: range.range.lowerBound ..< range.range.upperBound, type: .Bold))
                            }
                            let message = Message(
                                stableId: UInt32.max - 1001,
                                stableVersion: 0,
                                id: MessageId(peerId: chatPeer.id, namespace: Namespaces.Message.Local, id: -1),
                                globallyUniqueId: nil,
                                groupingKey: nil,
                                groupInfo: nil,
                                threadId: nil,
                                timestamp: 2,
                                flags: [.Incoming],
                                tags: [],
                                globalTags: [],
                                localTags: [],
                                customTags: [],
                                forwardInfo: nil,
                                author: chatPeer,
                                text: "",
                                attributes: [],
                                media: [TelegramMediaAction(action: .customText(
                                    text: text.string,
                                    entities: entities,
                                    additionalAttributes: nil
                                ))],
                                peers: SimpleDictionary<PeerId, Peer>(),
                                associatedMessages: SimpleDictionary<MessageId, Message>(),
                                associatedMessageIds: [],
                                associatedMedia: [:],
                                associatedThreadInfo: nil,
                                associatedStories: [:]
                            )
                            entries.insert(.MessageEntry(message, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)), at: 0)
                        }
                        
                        if let chatPeer, let nameChangeDate = peerStatusSettings.nameChangeDate, nameChangeDate > 0 {
                            let timeText = stringForIntervalSinceUpdateAction(strings: presentationData.strings, value: nameChangeDate)
                            let text = presentationData.strings.Chat_NonContactUser_UpdatedName(timeText)
                            var entities: [MessageTextEntity] = []
                            for range in text.ranges {
                                entities.append(MessageTextEntity(range: range.range.lowerBound ..< range.range.upperBound, type: .Bold))
                            }
                            let message = Message(
                                stableId: UInt32.max - 1002,
                                stableVersion: 0,
                                id: MessageId(peerId: chatPeer.id, namespace: Namespaces.Message.Local, id: -2),
                                globallyUniqueId: nil,
                                groupingKey: nil,
                                groupInfo: nil,
                                threadId: nil,
                                timestamp: 1,
                                flags: [.Incoming],
                                tags: [],
                                globalTags: [],
                                localTags: [],
                                customTags: [],
                                forwardInfo: nil,
                                author: chatPeer,
                                text: "",
                                attributes: [],
                                media: [TelegramMediaAction(action: .customText(
                                    text: text.string,
                                    entities: entities,
                                    additionalAttributes: nil
                                ))],
                                peers: SimpleDictionary<PeerId, Peer>(),
                                associatedMessages: SimpleDictionary<MessageId, Message>(),
                                associatedMessageIds: [],
                                associatedMedia: [:],
                                associatedThreadInfo: nil,
                                associatedStories: [:]
                            )
                            entries.insert(.MessageEntry(message, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)), at: 0)
                        }

                        if let peer = chatPeer.flatMap(EnginePeer.init) {
                            entries.insert(.ChatInfoEntry(.userInfo(peer: peer, verification: cachedPeerData.verification, registrationDate: peerStatusSettings.registrationDate, phoneCountry: peerStatusSettings.phoneCountry, groupsInCommonCount: cachedPeerData.commonGroupCount), presentationData), at: 0)
                        }
                    }
                }
            } else {
                var isEmpty = true
                if entries.count <= 3 {
                    loop: for entry in view.entries {
                        var isEmptyMedia = false
                        var isPeerJoined = false
                        for media in entry.message.media {
                            if let action = media as? TelegramMediaAction {
                                switch action.action {
                                    case .groupCreated, .photoUpdated, .channelMigratedFromGroup, .groupMigratedToChannel:
                                        isEmptyMedia = true
                                    case .peerJoined:
                                        isPeerJoined = true
                                    default:
                                        break
                                }
                            }
                        }
                        var isCreator = false
                        if let peer = entry.message.peers[entry.message.id.peerId] as? TelegramGroup, case .creator = peer.role {
                            isCreator = true
                        } else if let peer = entry.message.peers[entry.message.id.peerId] as? TelegramChannel, case .group = peer.info, peer.flags.contains(.isCreator) {
                            isCreator = true
                        }
                        if isPeerJoined || (isEmptyMedia && isCreator) {
                        } else {
                            isEmpty = false
                            break loop
                        }
                    }
                } else {
                    isEmpty = false
                }
                if addedThreadHead || appendedAyuDeleted {
                    isEmpty = false
                }
                if isEmpty {
                    entries.removeAll()
                }
            }
        }
        
        if !dynamicAdMessages.isEmpty {
            assert(entries.sorted() == entries)
            for message in dynamicAdMessages {
                entries.append(.MessageEntry(message, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)))
            }
            entries.sort()
        }

        if view.laterId == nil && !view.isLoading {
            if !entries.isEmpty, case let .MessageEntry(lastMessage, _, _, _, _, _) = entries[entries.count - 1], let message = adMessage {
                var nextAdMessageId: Int32 = 10000
                let updatedMessage = Message(
                    stableId: ChatHistoryListNodeImpl.fixedAdMessageStableId,
                    stableVersion: message.stableVersion,
                    id: MessageId(peerId: message.id.peerId, namespace: message.id.namespace, id: nextAdMessageId),
                    globallyUniqueId: nil,
                    groupingKey: nil,
                    groupInfo: nil,
                    threadId: nil,
                    timestamp: lastMessage.timestamp,
                    flags: message.flags,
                    tags: message.tags,
                    globalTags: message.globalTags,
                    localTags: message.localTags,
                    customTags: message.customTags,
                    forwardInfo: message.forwardInfo,
                    author: message.author,
                    text: /*"\(message.adAttribute!.opaqueId.hashValue)" + */message.text,
                    attributes: message.attributes,
                    media: message.media,
                    peers: message.peers,
                    associatedMessages: message.associatedMessages,
                    associatedMessageIds: message.associatedMessageIds,
                    associatedMedia: message.associatedMedia,
                    associatedThreadInfo: message.associatedThreadInfo,
                    associatedStories: message.associatedStories
                )
                nextAdMessageId += 1
                entries.append(.MessageEntry(updatedMessage, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)))
            }
        }
    }
    if addBotForumHeader {
        if let subject, case .pinnedMessages = subject {
        } else {
            entries.append(.ChatInfoEntry(.newThreadInfo, presentationData))
        }
    }
    if includeEmbeddedSavedChatInfo, let peerId = location.peerId {
        if !view.isLoading && view.laterId == nil {
            let string = presentationData.strings.Chat_SavedMessagesTabInfoText
            let formattedString = parseMarkdownIntoAttributedString(
                string,
                attributes: MarkdownAttributes(
                    body: MarkdownAttributeSet(font: Font.regular(15.0), textColor: .black),
                    bold: MarkdownAttributeSet(font: Font.regular(15.0), textColor: .black),
                    link: MarkdownAttributeSet(font: Font.regular(15.0), textColor: .white),
                    linkAttribute: { url in
                        return ("URL", url)
                    }
                )
            )
            var entities: [MessageTextEntity] = []
            formattedString.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: formattedString.length), options: [], using: { value, range, _ in
                if let value = value as? UIColor, value == .white {
                    entities.append(MessageTextEntity(range: range.lowerBound ..< range.upperBound, type: .Bold))
                }
            })
            formattedString.enumerateAttribute(NSAttributedString.Key(rawValue: "URL"), in: NSRange(location: 0, length: formattedString.length), options: [], using: { value, range, _ in
                if value != nil {
                    entities.append(MessageTextEntity(range: range.lowerBound ..< range.upperBound, type: .TextMention(peerId: context.account.peerId)))
                }
            })
            
            let message = Message(
                stableId: UInt32.max - 1001,
                stableVersion: 0,
                id: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 123),
                globallyUniqueId: nil,
                groupingKey: nil,
                groupInfo: nil,
                threadId: nil,
                timestamp: Int32.max - 1,
                flags: [.Incoming],
                tags: [],
                globalTags: [],
                localTags: [],
                customTags: [],
                forwardInfo: nil,
                author: nil,
                text: "",
                attributes: [],
                media: [TelegramMediaAction(action: .customText(text: formattedString.string, entities: entities, additionalAttributes: nil))],
                peers: SimpleDictionary<PeerId, Peer>(),
                associatedMessages: SimpleDictionary<MessageId, Message>(),
                associatedMessageIds: [],
                associatedMedia: [:],
                associatedThreadInfo: nil,
                associatedStories: [:]
            )
            entries.append(.MessageEntry(message, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)))
        }
    }
    
    if let subject = associatedData.subject, case let .customChatContents(customChatContents) = subject {
        var serviceHeaders: [String] = []
        switch customChatContents.kind {
        case let .quickReplyMessageInput(_, shortcutType):
            if case .generic = shortcutType {
                serviceHeaders = [
                    presentationData.strings.Chat_QuickReply_ServiceHeader1,
                    presentationData.strings.Chat_QuickReply_ServiceHeader2
                ]
            }
        case .welcomeMessages:
            serviceHeaders = [
                presentationData.strings.WelcomeMessages_ServiceHeader1,
                presentationData.strings.WelcomeMessages_ServiceHeader2
            ]
        case .businessLinkSetup, .hashTagSearch:
            break
        }

        if !serviceHeaders.isEmpty && !view.isLoading && view.laterId == nil && !view.entries.isEmpty {
            let peerId = view.entries[0].message.id.peerId
            for (i, string) in serviceHeaders.reversed().enumerated() {
                let formattedString = parseMarkdownIntoAttributedString(
                    string,
                    attributes: MarkdownAttributes(
                        body: MarkdownAttributeSet(font: Font.regular(15.0), textColor: .black),
                        bold: MarkdownAttributeSet(font: Font.regular(15.0), textColor: .black),
                        link: MarkdownAttributeSet(font: Font.regular(15.0), textColor: .white),
                        linkAttribute: { url in
                            return ("URL", url)
                        }
                    )
                )
                var entities: [MessageTextEntity] = []
                formattedString.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: formattedString.length), options: [], using: { value, range, _ in
                    if let value = value as? UIColor, value == .white {
                        entities.append(MessageTextEntity(range: range.lowerBound ..< range.upperBound, type: .Bold))
                    }
                })
                formattedString.enumerateAttribute(NSAttributedString.Key(rawValue: "URL"), in: NSRange(location: 0, length: formattedString.length), options: [], using: { value, range, _ in
                    if value != nil {
                        entities.append(MessageTextEntity(range: range.lowerBound ..< range.upperBound, type: .TextMention(peerId: context.account.peerId)))
                    }
                })
                
                let message = Message(
                    stableId: UInt32.max - 1001 - UInt32(i),
                    stableVersion: 0,
                    id: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: Int32.max - 100 - Int32(i)),
                    globallyUniqueId: nil,
                    groupingKey: nil,
                    groupInfo: nil,
                    threadId: nil,
                    timestamp: -Int32(i),
                    flags: [.Incoming],
                    tags: [],
                    globalTags: [],
                    localTags: [],
                    customTags: [],
                    forwardInfo: nil,
                    author: nil,
                    text: "",
                    attributes: [],
                    media: [TelegramMediaAction(action: .customText(text: formattedString.string, entities: entities, additionalAttributes: nil))],
                    peers: SimpleDictionary<PeerId, Peer>(),
                    associatedMessages: SimpleDictionary<MessageId, Message>(),
                    associatedMessageIds: [],
                    associatedMedia: [:],
                    associatedThreadInfo: nil,
                    associatedStories: [:]
                )
                entries.insert(.MessageEntry(message, presentationData, false, nil, .none, ChatMessageEntryAttributes(rank: nil, isContact: false, contentTypeHint: .generic, updatingMedia: nil, isPlaying: false, isCentered: false, authorStoryStats: nil, displayContinueThreadFooter: false, pinToTop: false)), at: 0)
            }
        }
    }
    
    if isMusicPlaylist && entries.count == 1 {
        return ([], currentState)
    }
    
    if reverse {
        return (entries.reversed(), currentState)
    } else {
//        #if DEBUG
//        assert(entries.map(\.stableId) == entries.sorted().map(\.stableId))
//        #endif
        return (entries, currentState)
    }
}
