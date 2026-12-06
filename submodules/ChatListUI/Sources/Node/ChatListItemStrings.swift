import Foundation
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramStringFormatting
import LocalizedPeerData
import TextFormat
import AyuSettings
import AyuCore

private func ayuSignedDialogId(for peerId: EnginePeer.Id) -> Int64? {
    let bare = peerId.id._internalGetInt64Value()
    switch peerId.namespace {
    case Namespaces.Peer.CloudUser:
        return AyuDialogId.user(bare).dialogId
    case Namespaces.Peer.CloudGroup:
        return AyuDialogId.basicGroup(bare).dialogId
    case Namespaces.Peer.CloudChannel:
        return AyuDialogId.channel(bare).dialogId
    default:
        return nil
    }
}

private func ayuPeerFilterMeta(_ peer: EnginePeer?) -> (dialogId: Int64?, isUser: Bool, isBroadcastChannel: Bool) {
    guard let peer = peer else {
        return (nil, false, false)
    }
    let dialogId = ayuSignedDialogId(for: peer.id)
    switch peer {
    case .user:
        return (dialogId, true, false)
    case let .channel(channel):
        if case .broadcast = channel.info {
            return (dialogId, false, true)
        }
        return (dialogId, false, false)
    default:
        return (dialogId, false, false)
    }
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

private func ayuMessageTypeCode(for message: EngineMessage) -> Int {
    if message.richText != nil {
        return AyuMessageTypeCode.article.rawValue
    }

    for media in message.media {
        switch media {
        case let action as TelegramMediaAction:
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
        case _ as TelegramMediaImage:
            return AyuMessageTypeCode.photo.rawValue
        case let file as TelegramMediaFile:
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
        case _ as TelegramMediaMap:
            return AyuMessageTypeCode.geo.rawValue
        case _ as TelegramMediaContact:
            return AyuMessageTypeCode.contact.rawValue
        case _ as TelegramMediaDice:
            return AyuMessageTypeCode.animatedSticker.rawValue
        case _ as TelegramMediaPoll, _ as TelegramMediaTodo:
            return AyuMessageTypeCode.poll.rawValue
        case let invoice as TelegramMediaInvoice:
            if invoice.extendedMedia != nil {
                return AyuMessageTypeCode.extendedMediaPreview.rawValue
            }
        case let story as TelegramMediaStory:
            return story.isMention ? AyuMessageTypeCode.storyMention.rawValue : AyuMessageTypeCode.story.rawValue
        case _ as TelegramMediaGiveaway:
            return AyuMessageTypeCode.giveaway.rawValue
        case _ as TelegramMediaGiveawayResults:
            return AyuMessageTypeCode.giveawayResults.rawValue
        case _ as TelegramMediaPaidContent:
            return AyuMessageTypeCode.paidMedia.rawValue
        case let webpage as TelegramMediaWebpage:
            if case let .Loaded(content) = webpage.content, content.instantPage != nil {
                return AyuMessageTypeCode.article.rawValue
            }
        default:
            break
        }
    }

    if message.media.isEmpty && !message.text.isEmpty && ayuIsEmojiOnlyText(message.text) {
        return AyuMessageTypeCode.emojis.rawValue
    }

    return AyuMessageTypeCode.text.rawValue
}

private func ayuFilterMessageInput(
    for message: EngineMessage,
    accountUserId: Int64,
    dialogId: Int64,
    isBroadcastChannel: Bool,
    isForumChat: Bool,
    accountPeerId: EnginePeer.Id
) -> AyuFilterMessageInput {
    let authorMeta = ayuPeerFilterMeta(message.author)
    let forwardedPeer = message.forwardInfo?.author.map(EnginePeer.init) ?? message.forwardInfo?.source.map(EnginePeer.init)
    let forwardedMeta = ayuPeerFilterMeta(forwardedPeer)

    var viaBotDialogId: Int64?
    var replyAuthorMeta: (dialogId: Int64?, isUser: Bool, isBroadcastChannel: Bool) = (nil, false, false)
    var entityUrls: [String] = []
    var replyMarkupButtons: [(text: String, data: String)] = []

    for attribute in message.attributes {
        if let inlineBot = attribute as? InlineBotMessageAttribute, let botPeerId = inlineBot.peerId {
            viaBotDialogId = ayuSignedDialogId(for: botPeerId)
        } else if let replyAttr = attribute as? ReplyMessageAttribute {
            let isImplicitForumTopicReply = isForumChat
                && replyAttr.messageId.peerId == message.id.peerId
                && message.threadId == Int64(replyAttr.messageId.id)
                && replyAttr.quote == nil
            if !isImplicitForumTopicReply,
               let replyMessage = message.associatedMessages[replyAttr.messageId],
               let replyAuthor = replyMessage.author {
                replyAuthorMeta = ayuPeerFilterMeta(EnginePeer(replyAuthor))
            }
        } else if let entitiesAttr = attribute as? TextEntitiesMessageAttribute {
            for entity in entitiesAttr.entities {
                if case let .TextUrl(url) = entity.type, !url.isEmpty {
                    entityUrls.append(url)
                }
            }
        } else if let replyMarkup = attribute as? ReplyMarkupMessageAttribute {
            for row in replyMarkup.rows {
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
    }

    return AyuFilterMessageInput(
        accountUserId: accountUserId,
        dialogId: dialogId,
        isBroadcastChannel: isBroadcastChannel,
        messageId: Int64(message.id.id),
        isOutgoing: !message.effectivelyIncoming(accountPeerId),
        authorDialogId: authorMeta.dialogId,
        authorIsUser: authorMeta.isUser,
        authorIsBroadcastChannel: authorMeta.isBroadcastChannel,
        forwardedAuthorDialogId: forwardedMeta.dialogId,
        forwardedAuthorIsUser: forwardedMeta.isUser,
        forwardedAuthorIsBroadcastChannel: forwardedMeta.isBroadcastChannel,
        viaBotDialogId: viaBotDialogId,
        replyAuthorDialogId: replyAuthorMeta.dialogId,
        replyAuthorIsUser: replyAuthorMeta.isUser,
        replyAuthorIsBroadcastChannel: replyAuthorMeta.isBroadcastChannel,
        text: message.text,
        entityUrls: entityUrls,
        replyMarkupButtons: replyMarkupButtons,
        messageTypeCode: ayuMessageTypeCode(for: message)
    )
}

private enum MessageGroupType {
    case photos
    case videos
    case music
    case files
    case generic
}

private func singleMessageType(message: EngineMessage) -> MessageGroupType {
    for media in message.media {
        if let _ = media as? TelegramMediaImage {
            return .photos
        } else if let file = media as? TelegramMediaFile {
            if file.isMusic {
                return .music
            }
            if file.isVideo && !file.isInstantVideo {
                return .videos
            }
            return .files
        }
    }
    return .generic
}

private func singleExtendedMediaType(extendedMedia: TelegramExtendedMedia) -> MessageGroupType {
    switch extendedMedia {
    case let .preview(_, _, videoDuration):
        if let _ = videoDuration {
            return .videos
        } else {
            return .photos
        }
    case let .full(fullMedia):
        if let _ = fullMedia as? TelegramMediaImage {
            return .photos
        } else if let file = fullMedia as? TelegramMediaFile, file.isVideo {
            return .videos
        }
    }
    return .generic
}

private func messageGroupType(messages: [EngineMessage]) -> MessageGroupType {
    if messages.isEmpty {
        return .generic
    }
    let currentType = singleMessageType(message: messages[0])
    for i in 1 ..< messages.count {
        let nextType = singleMessageType(message: messages[i])
        if nextType != currentType {
            return .generic
        }
    }
    return currentType
}

private func paidContentGroupType(paidContent: TelegramMediaPaidContent) -> MessageGroupType {
    if paidContent.extendedMedia.isEmpty {
        return .generic
    }
    let currentType = singleExtendedMediaType(extendedMedia: paidContent.extendedMedia[0])
    for i in 1 ..< paidContent.extendedMedia.count {
        let nextType = singleExtendedMediaType(extendedMedia: paidContent.extendedMedia[i])
        if nextType != currentType {
            return .generic
        }
    }
    return currentType
}

public func chatListItemStrings(strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder, dateTimeFormat: PresentationDateTimeFormat, contentSettings: ContentSettings, messages: [EngineMessage], chatPeer: EngineRenderedPeer, accountPeerId: EnginePeer.Id, enableMediaEmoji: Bool = true, isPeerGroup: Bool = false) -> (peer: EnginePeer?, hideAuthor: Bool, messageText: String, messageEntities: [MessageTextEntity], spoilers: [NSRange]?, customEmojiRanges: [(NSRange, ChatTextInputTextCustomEmojiAttribute)]?, richTextPreview: NSAttributedString?) {
    let peer: EnginePeer?
    
    let message = messages.last
    
    if let restrictionReason = message?._asMessage().restrictionReason(platform: "ios", contentSettings: contentSettings) {
        return (nil, false, restrictionReason, [], nil, nil, nil)
    }
    if let restrictionReason = chatPeer.chatMainPeer?.restrictionText(platform: "ios", contentSettings: contentSettings) {
        return (nil, false, restrictionReason, [], nil, nil, nil)
    }
    
    var hideAuthor = false
    var messageText: String
    var messageEntities: [MessageTextEntity] = []
    var spoilers: [NSRange]?
    var customEmojiRanges: [(NSRange, ChatTextInputTextCustomEmojiAttribute)]?
    var richTextPreview: NSAttributedString?
    if let message = message {
        if let messageMain = messageMainPeer(message) {
            peer = messageMain
        } else {
            peer = chatPeer.chatMainPeer
        }
        
        messageText = ""
        for message in messages {
            if let richText = message.richText {
                let preview = richText.instantPage.previewAttributedText(strings: strings, dateTimeFormat: dateTimeFormat, associatedMedia: { message.associatedMedia[$0].map(EngineMedia.init) })
                if !preview.string.isEmpty {
                    messageText = preview.string
                    richTextPreview = preview
                    messageEntities = []
                    break
                }
            }
            if !message.text.isEmpty {
                messageText = message.text
                richTextPreview = nil
                messageEntities = message._asMessage().textEntitiesAttribute?.entities ?? []
                for entity in messageEntities {
                    if case let .CustomEmoji(_, fileId) = entity.type {
                        if customEmojiRanges == nil {
                            customEmojiRanges = []
                        }
                        let range = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
                        let attribute = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile)
                        customEmojiRanges?.append((range, attribute))
                    }
                }
                break
            }
        }

        let ayuConfig = AyuSettingsManager.shared.currentConfiguration
        if ayuConfig.filtersEnabled {
            let resolvedChatPeer = chatPeer.chatMainPeer ?? chatPeer.peers[chatPeer.peerId]
            let resolvedChatPeerId = resolvedChatPeer?.id ?? chatPeer.peerId
            if let ayuDialogId = ayuSignedDialogId(for: resolvedChatPeerId) {
                var isBroadcastChannel = false
                var isForumChat = false
                if let resolvedChatPeer {
                    switch resolvedChatPeer {
                    case let .channel(channel):
                        if case .broadcast = channel.info {
                            isBroadcastChannel = true
                        }
                        isForumChat = channel.flags.contains(.isForum)
                    case let .user(user):
                        isForumChat = user.botInfo?.flags.contains(.hasForum) == true
                    default:
                        break
                    }
                }
                let accountUserId = AyuDialogId.user(accountPeerId.id._internalGetInt64Value()).dialogId
                let sortedMessages = messages.count > 1
                    ? messages.sorted { $0.id.id < $1.id.id }
                    : messages
                let allInputs = sortedMessages.map { groupMessage in
                    ayuFilterMessageInput(
                        for: groupMessage,
                        accountUserId: accountUserId,
                        dialogId: ayuDialogId,
                        isBroadcastChannel: isBroadcastChannel,
                        isForumChat: isForumChat,
                        accountPeerId: accountPeerId
                    )
                }
                if let primaryInput = allInputs.first,
                   AyuFilterManager.shared.shouldHide(
                       primaryInput,
                       groupInputs: Array(allInputs.dropFirst()),
                       configuration: ayuConfig
                   ) {
                    return (peer, true, "", [], nil, nil, nil)
                }
            }
        }
        
        let paidContent = message.media.first(where: { $0 is TelegramMediaPaidContent }) as? TelegramMediaPaidContent
        
        var textIsReady = false
        if messages.count > 1 || (paidContent != nil && (paidContent?.extendedMedia.count ?? 0) > 1) {
            let groupType: MessageGroupType
            let count: Int32
            if let paidContent {
                groupType = paidContentGroupType(paidContent: paidContent)
                count = Int32(paidContent.extendedMedia.count)
            } else {
                groupType = messageGroupType(messages: messages)
                count = Int32(messages.count)
            }
            switch groupType {
            case .photos:
                if !messageText.isEmpty {
                    textIsReady = true
                } else {
                    richTextPreview = nil
                    messageText = strings.ChatList_MessagePhotos(count)
                    textIsReady = true
                }
            case .videos:
                if !messageText.isEmpty {
                    textIsReady = true
                } else {
                    richTextPreview = nil
                    messageText = strings.ChatList_MessageVideos(count)
                    textIsReady = true
                }
            case .music:
                if !messageText.isEmpty {
                    textIsReady = true
                } else {
                    richTextPreview = nil
                    messageText = strings.ChatList_MessageMusic(count)
                    textIsReady = true
                }
            case .files:
                if !messageText.isEmpty {
                    textIsReady = true
                } else {
                    richTextPreview = nil
                    messageText = strings.ChatList_MessageFiles(count)
                    textIsReady = true
                }
            case .generic:
                var messageTypes = Set<MessageGroupType>()
                if let paidContent {
                    for extendedMedia in paidContent.extendedMedia {
                        messageTypes.insert(singleExtendedMediaType(extendedMedia: extendedMedia))
                    }
                } else {
                    for message in messages {
                        messageTypes.insert(singleMessageType(message: message))
                    }
                }
                if messageTypes.count == 2 && messageTypes.contains(.photos) && messageTypes.contains(.videos) {
                    if !messageText.isEmpty {
                        textIsReady = true
                    }
                }
            }
        }
        
        if !textIsReady {
            for media in message.media {
                switch media {
                    case let paidContent as TelegramMediaPaidContent:
                        for extendedMedia in paidContent.extendedMedia {
                            let type = singleExtendedMediaType(extendedMedia: extendedMedia)
                            switch type {
                            case .photos:
                                if message.text.isEmpty {
                                    richTextPreview = nil
                                    messageText = strings.Message_Photo
                                } else if enableMediaEmoji {
                                    richTextPreview = nil
                                    messageText = "🖼 \(messageText)"
                                }
                            case .videos:
                                if message.text.isEmpty {
                                    richTextPreview = nil
                                    messageText = strings.Message_Video
                                } else if enableMediaEmoji {
                                    richTextPreview = nil
                                    messageText = "📹 \(messageText)"
                                }
                            default:
                                break
                            }
                        }
                    case let imageMedia as TelegramMediaImage:
                        if message.text.isEmpty {
                            if imageMedia.flags.contains(.isLivePhoto) {
                                richTextPreview = nil
                                messageText = strings.Message_LivePhoto
                            } else {
                                richTextPreview = nil
                                messageText = strings.Message_Photo
                            }
                        } else if enableMediaEmoji {
                            richTextPreview = nil
                            messageText = "🖼 \(messageText)"
                        }
                    case let fileMedia as TelegramMediaFile:
                        var processed = false
                        inner: for attribute in fileMedia.attributes {
                            switch attribute {
                                case .Animated:
                                    richTextPreview = nil
                                    messageText = strings.Message_Animation
                                    processed = true
                                    break inner
                                case let .Audio(isVoice, _, title, performer, _):
                                    if !message.text.isEmpty {
                                        if enableMediaEmoji {
                                            richTextPreview = nil
                                            messageText = "🎤 \(messageText)"
                                        }
                                        processed = true
                                    } else if isVoice {
                                        richTextPreview = nil
                                        messageText = strings.Message_Audio
                                        processed = true
                                        break inner
                                    } else {
                                        let descriptionString: String
                                        if let title = title, let performer = performer, !title.isEmpty, !performer.isEmpty {
                                            descriptionString = title + " — " + performer
                                        } else if let title = title, !title.isEmpty {
                                            descriptionString = title
                                        } else if let performer = performer, !performer.isEmpty {
                                            descriptionString = performer
                                        } else if let fileName = fileMedia.fileName {
                                            descriptionString = fileName
                                        } else {
                                            descriptionString = strings.Message_Audio
                                        }
                                        richTextPreview = nil
                                        messageText = descriptionString
                                        processed = true
                                        break inner
                                    }
                                case let .Sticker(displayText, _, _):
                                    if displayText.isEmpty {
                                        richTextPreview = nil
                                        messageText = strings.Message_Sticker
                                        processed = true
                                        break inner
                                    } else {
                                        richTextPreview = nil
                                        messageText = strings.Message_StickerText(displayText).string
                                        processed = true
                                        break inner
                                    }
                                case let .Video(_, _, flags, _, _, _):
                                    if flags.contains(.instantRoundVideo) {
                                        richTextPreview = nil
                                        messageText = strings.Message_VideoMessage
                                        processed = true
                                        break inner
                                    } else {
                                        if message.text.isEmpty {
                                            richTextPreview = nil
                                            messageText = strings.Message_Video
                                            processed = true
                                        } else {
                                            if enableMediaEmoji {
                                                if !fileMedia.isAnimated {
                                                    richTextPreview = nil
                                                    messageText = "📹 \(messageText)"
                                                }
                                            }
                                            processed = true
                                            break inner
                                        }
                                    }
                                default:
                                    break
                            }
                        }
                        if !processed {
                            if !message.text.isEmpty {
                                if enableMediaEmoji {
                                    richTextPreview = nil
                                    messageText = "📎 \(messageText)"
                                }
                            } else {
                                if fileMedia.isAnimatedSticker {
                                    richTextPreview = nil
                                    messageText = strings.Message_Sticker
                                } else {
                                    if let fileName = fileMedia.fileName {
                                        richTextPreview = nil
                                        messageText = fileName
                                    } else {
                                        richTextPreview = nil
                                        messageText = strings.Message_File
                                    }
                                }
                            }
                        }
                    case let location as TelegramMediaMap:
                        if location.liveBroadcastingTimeout != nil {
                            richTextPreview = nil
                            messageText = strings.Message_LiveLocation
                        } else {
                            richTextPreview = nil
                            messageText = strings.Message_Location
                        }
                    case _ as TelegramMediaContact:
                        richTextPreview = nil
                        messageText = strings.Message_Contact
                    case let game as TelegramMediaGame:
                        richTextPreview = nil
                        messageText = game.title
                    case let invoice as TelegramMediaInvoice:
                        richTextPreview = nil
                        messageText = invoice.title
                    case let action as TelegramMediaAction:
                        switch action.action {
                            case .gramTransfer where message.effectivelyIncoming(accountPeerId):
                                if let preview = incomingGramTransferPreview(message: message, accountPeerId: accountPeerId, strings: strings, dateTimeFormat: dateTimeFormat) {
                                    hideAuthor = true
                                    richTextPreview = nil
                                    messageText = preview.text
                                    messageEntities = []
                                    spoilers = nil
                                    customEmojiRanges = nil
                                }
                            case let .conferenceCall(conferenceCall):
                                let incoming = message.flags.contains(.Incoming)
                                
                                let missedTimeout: Int32 = 30
                                let currentTime = Int32(Date().timeIntervalSince1970)
                                
                                if conferenceCall.flags.contains(.isMissed) {
                                    richTextPreview = nil
                                    messageText = strings.Chat_CallMessage_DeclinedGroupCall
                                } else if conferenceCall.duration == nil && message.timestamp < currentTime - missedTimeout {
                                    richTextPreview = nil
                                    messageText = strings.Chat_CallMessage_MissedGroupCall
                                } else {
                                    if incoming {
                                        richTextPreview = nil
                                        messageText = strings.Chat_CallMessage_IncomingGroupCall
                                    } else {
                                        richTextPreview = nil
                                        messageText = strings.Chat_CallMessage_OutgoingGroupCall
                                    }
                                }
                            case let .phoneCall(_, discardReason, duration, isVideo):
                                hideAuthor = !isPeerGroup
                                let incoming = message.flags.contains(.Incoming)
                                let callConnected = (duration ?? 0) > 0
                                if let discardReason = discardReason {
                                    switch discardReason {
                                        case .disconnect:
                                            // A connected call whose transport died at the end is
                                            // not a cancelled call (see ChatMessageCallBubbleContentNode).
                                            if !callConnected {
                                                if isVideo {
                                                    richTextPreview = nil
                                                    messageText = strings.Notification_VideoCallCanceled
                                                } else {
                                                    richTextPreview = nil
                                                    messageText = strings.Notification_CallCanceled
                                                }
                                            }
                                        case .missed, .busy:
                                            if incoming {
                                                if isVideo {
                                                    richTextPreview = nil
                                                    messageText = strings.Notification_VideoCallMissed
                                                } else {
                                                    richTextPreview = nil
                                                    messageText = strings.Notification_CallMissed
                                                }
                                            } else {
                                                if isVideo {
                                                    richTextPreview = nil
                                                    messageText = strings.Notification_VideoCallCanceled
                                                } else {
                                                    richTextPreview = nil
                                                    messageText = strings.Notification_CallCanceled
                                                }
                                            }
                                        case .hangup:
                                            break
                                    }
                                }
                                
                                if messageText.isEmpty {
                                    if incoming {
                                        if isVideo {
                                            richTextPreview = nil
                                            messageText = strings.Notification_VideoCallIncoming
                                        } else {
                                            richTextPreview = nil
                                            messageText = strings.Notification_CallIncoming
                                        }
                                    } else {
                                        if isVideo {
                                            richTextPreview = nil
                                            messageText = strings.Notification_VideoCallOutgoing
                                        } else {
                                            richTextPreview = nil
                                            messageText = strings.Notification_CallOutgoing
                                        }
                                    }
                                }
                            default:
                                switch action.action {
                                case .topicCreated, .topicEdited:
                                    hideAuthor = false
                                default:
                                    hideAuthor = true
                                }
                                if let (text, textSpoilers, customEmojiRangesValue) = plainServiceMessageString(strings: strings, nameDisplayOrder: nameDisplayOrder, dateTimeFormat: dateTimeFormat, message: message, accountPeerId: accountPeerId, forChatList: true, forForumOverview: false) {
                                    richTextPreview = nil
                                    messageText = text
                                    spoilers = textSpoilers
                                    customEmojiRanges = customEmojiRangesValue
                                }
                        }
                    case _ as TelegramMediaExpiredContent:
                        if let (text, _, _) = plainServiceMessageString(strings: strings, nameDisplayOrder: nameDisplayOrder, dateTimeFormat: dateTimeFormat, message: message, accountPeerId: accountPeerId, forChatList: true, forForumOverview: false) {
                            richTextPreview = nil
                            messageText = text
                        }
                    case let poll as TelegramMediaPoll:
                        richTextPreview = nil
                        messageText = poll.text
                        customEmojiRanges = []
                        for entity in poll.textEntities {
                            if case let .CustomEmoji(_, fileId) = entity.type {
                                let range = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
                                let attribute = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile)
                                customEmojiRanges?.append((range, attribute))
                            }
                        }
                    case let dice as TelegramMediaDice:
                        richTextPreview = nil
                        messageText = dice.emoji
                    case let story as TelegramMediaStory:
                        if story.isMention, let peer {
                            if message.flags.contains(.Incoming) {
                                richTextPreview = nil
                                messageText = strings.Conversation_StoryMentionTextIncoming(peer.compactDisplayTitle).string
                            } else {
                                richTextPreview = nil
                                messageText = strings.Conversation_StoryMentionTextOutgoing(peer.compactDisplayTitle).string
                            }
                        } else {
                            richTextPreview = nil
                            messageText = strings.Notification_Story
                        }
                    case _ as TelegramMediaGiveaway:
                        if let forwardInfo = message.forwardInfo, let author = forwardInfo.author {
                            richTextPreview = nil
                            messageText = strings.Message_GiveawayStartedOther(EnginePeer(author).compactDisplayTitle).string
                        } else {
                            if let author = message.author, case let .channel(channel) = author, case .group = channel.info {
                                richTextPreview = nil
                                messageText = strings.Message_GiveawayStartedGroup
                            } else {
                                richTextPreview = nil
                                messageText = strings.Message_GiveawayStarted
                            }
                        }
                    case let results as TelegramMediaGiveawayResults:
                        if results.winnersCount == 0 {
                            richTextPreview = nil
                            messageText = strings.Message_GiveawayEndedNoWinners
                        } else {
                            richTextPreview = nil
                            messageText = strings.Message_GiveawayEndedWinners(results.winnersCount)
                        }
                    case let webpage as TelegramMediaWebpage:
                        if messageText.isEmpty, case let .Loaded(content) = webpage.content {
                            richTextPreview = nil
                            messageText = content.displayUrl
                        }
                    case _ as TelegramMediaWidget:
                        // The caption is the preview text; without one, the "Widget" stub.
                        if message.text.isEmpty {
                            richTextPreview = nil
                            messageText = strings.Message_Widget
                        }
                    case let todo as TelegramMediaTodo:
                        richTextPreview = nil
                        messageText = todo.text
                        customEmojiRanges = []
                        for entity in todo.textEntities {
                            if case let .CustomEmoji(_, fileId) = entity.type {
                                let range = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
                                let attribute = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile)
                                customEmojiRanges?.append((range, attribute))
                            }
                        }
                    default:
                        break
                }
            }
        }

        if ayuConfig.filterZalgo && !messageText.isEmpty {
            messageText = AyuZalgoFilter.filter(messageText)
        }
    } else {
        peer = chatPeer.chatMainPeer
        richTextPreview = nil
        messageText = ""
        if chatPeer.peerId.namespace == Namespaces.Peer.SecretChat {
            if case let .secretChat(secretChat) = chatPeer.peers[chatPeer.peerId] {
                switch secretChat.embeddedState {
                    case .active:
                        switch secretChat.role {
                            case .creator:
                                richTextPreview = nil
                                messageText = strings.DialogList_EncryptedChatStartedOutgoing(peer?.compactDisplayTitle ?? "").string
                            case .participant:
                                richTextPreview = nil
                                messageText = strings.DialogList_EncryptedChatStartedIncoming(peer?.compactDisplayTitle ?? "").string
                        }
                    case .terminated:
                        richTextPreview = nil
                        messageText = strings.DialogList_EncryptionRejected
                    case .handshake:
                        switch secretChat.role {
                            case .creator:
                                richTextPreview = nil
                                messageText = strings.DialogList_AwaitingEncryption(peer?.compactDisplayTitle ?? "").string
                            case .participant:
                                richTextPreview = nil
                                messageText = strings.DialogList_EncryptionProcessing
                        }
                }
            }
        }
    }
    
    if richTextPreview?.string != messageText {
        richTextPreview = nil
    }
    return (peer, hideAuthor, messageText, messageEntities, spoilers, customEmojiRanges, richTextPreview)
}
