import AyuCore
import AyuSettings
import Foundation
import NaturalLanguage
import Postbox
import SwiftSignalKit
internal import TelegramApi

// MARK: - Provider Helpers

/// Returns the active AyuGram translation provider from the given configuration.
func ayuCurrentTranslationProvider(
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> AyuTranslationProvider {
    return AyuTranslationProvider.resolve(from: configuration.translationProvider)
}

/// Returns `true` when the active provider routes through `AyuTranslator`'s custom HTTP backends
/// (`.google`, `.yandex`, `.deepl`, `.llm`).
func ayuUsesCustomHttpTranslator(
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> Bool {
    return ayuCurrentTranslationProvider(configuration: configuration).isCustomHttpProvider
}

/// Returns `true` when the active provider is Apple's on-device `.native` translator.
func ayuUsesNativeTranslator(
    configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration
) -> Bool {
    return ayuCurrentTranslationProvider(configuration: configuration) == .native
}

// MARK: - Bidirectional Entity Conversion

func ayuTranslationEntity(from entity: MessageTextEntity) -> AyuTranslationEntity? {
    let kind: AyuTranslationEntity.Kind
    switch entity.type {
    case .Bold:
        kind = .bold
    case .Italic:
        kind = .italic
    case .Underline:
        kind = .underline
    case .Strikethrough:
        kind = .strikethrough
    case .Spoiler:
        kind = .spoiler
    case .Code:
        kind = .code
    case let .Pre(language):
        kind = .pre(language: language)
    case let .BlockQuote(isCollapsed):
        kind = .blockquote(collapsed: isCollapsed)
    case let .TextUrl(url):
        kind = .textUrl(url: url)
    case .Url:
        kind = .url
    case .Email:
        kind = .email
    case .Mention:
        kind = .mention
    case .Hashtag:
        kind = .hashtag
    case .BotCommand:
        kind = .botCommand
    case .PhoneNumber:
        kind = .phoneNumber
    case .BankCard:
        kind = .bankCard
    case let .TextMention(peerId):
        let userId = AyuDialogId.user(peerId.id._internalGetInt64Value()).dialogId
        kind = .textMention(userId: userId)
    case let .CustomEmoji(_, fileId):
        kind = .customEmoji(documentId: fileId)
    case .Unknown, .TonAddress, .FormattedDate, .Custom:
        return nil
    }
    return AyuTranslationEntity(kind: kind, range: entity.range)
}

func ayuTranslationEntities(from entities: [MessageTextEntity]) -> [AyuTranslationEntity] {
    return entities.compactMap(ayuTranslationEntity(from:))
}

func ayuMessageTextEntity(from entity: AyuTranslationEntity) -> MessageTextEntity {
    let type: MessageTextEntityType
    switch entity.kind {
    case .bold:
        type = .Bold
    case .italic:
        type = .Italic
    case .underline:
        type = .Underline
    case .strikethrough:
        type = .Strikethrough
    case .spoiler:
        type = .Spoiler
    case .code:
        type = .Code
    case let .pre(language):
        type = .Pre(language: language)
    case let .blockquote(collapsed):
        type = .BlockQuote(isCollapsed: collapsed)
    case let .textUrl(url):
        type = .TextUrl(url: url)
    case .url:
        type = .Url
    case .email:
        type = .Email
    case .mention:
        type = .Mention
    case .hashtag, .cashtag:
        type = .Hashtag
    case .botCommand:
        type = .BotCommand
    case .phoneNumber:
        type = .PhoneNumber
    case .bankCard:
        type = .BankCard
    case let .textMention(userId):
        type = .TextMention(
            peerId: PeerId(
                namespace: Namespaces.Peer.CloudUser,
                id: PeerId.Id._internalFromInt64Value(userId)
            )
        )
    case let .customEmoji(documentId):
        type = .CustomEmoji(stickerPack: nil, fileId: documentId)
    }
    return MessageTextEntity(range: entity.range, type: type)
}

func ayuMessageTextEntities(from entities: [AyuTranslationEntity]) -> [MessageTextEntity] {
    return entities.map(ayuMessageTextEntity(from:))
}

/// Converts `MessageTextEntity` values into `Api.MessageEntity` values that round-trip losslessly
/// through `messageTextEntitiesFromApiEntities` (including `.TextMention` and `.PhoneNumber`).
func ayuApiEntitiesForTranslatedResult(_ entities: [MessageTextEntity]) -> [Api.MessageEntity] {
    var apiEntities: [Api.MessageEntity] = []
    apiEntities.reserveCapacity(entities.count)

    for entity in entities {
        let offset = Int32(clamping: entity.range.lowerBound)
        let length = Int32(clamping: max(0, entity.range.upperBound - entity.range.lowerBound))
        switch entity.type {
        case .Mention:
            apiEntities.append(.messageEntityMention(.init(offset: offset, length: length)))
        case .Hashtag:
            apiEntities.append(.messageEntityHashtag(.init(offset: offset, length: length)))
        case .BotCommand:
            apiEntities.append(.messageEntityBotCommand(.init(offset: offset, length: length)))
        case .Url:
            apiEntities.append(.messageEntityUrl(.init(offset: offset, length: length)))
        case .Email:
            apiEntities.append(.messageEntityEmail(.init(offset: offset, length: length)))
        case .Bold:
            apiEntities.append(.messageEntityBold(.init(offset: offset, length: length)))
        case .Italic:
            apiEntities.append(.messageEntityItalic(.init(offset: offset, length: length)))
        case .Code:
            apiEntities.append(.messageEntityCode(.init(offset: offset, length: length)))
        case let .Pre(language):
            apiEntities.append(.messageEntityPre(.init(offset: offset, length: length, language: language ?? "")))
        case let .TextUrl(url):
            apiEntities.append(.messageEntityTextUrl(.init(offset: offset, length: length, url: url)))
        case let .TextMention(peerId):
            apiEntities.append(
                .messageEntityMentionName(
                    .init(offset: offset, length: length, userId: peerId.id._internalGetInt64Value())
                )
            )
        case .PhoneNumber:
            apiEntities.append(.messageEntityPhone(.init(offset: offset, length: length)))
        case .Strikethrough:
            apiEntities.append(.messageEntityStrike(.init(offset: offset, length: length)))
        case let .BlockQuote(isCollapsed):
            let flags: Int32 = isCollapsed ? (1 << 0) : 0
            apiEntities.append(.messageEntityBlockquote(.init(flags: flags, offset: offset, length: length)))
        case .Underline:
            apiEntities.append(.messageEntityUnderline(.init(offset: offset, length: length)))
        case .BankCard:
            apiEntities.append(.messageEntityBankCard(.init(offset: offset, length: length)))
        case .TonAddress:
            apiEntities.append(.messageEntityTonAddress(.init(offset: offset, length: length)))
        case .Spoiler:
            apiEntities.append(.messageEntitySpoiler(.init(offset: offset, length: length)))
        case let .CustomEmoji(_, fileId):
            apiEntities.append(.messageEntityCustomEmoji(.init(offset: offset, length: length, documentId: fileId)))
        case let .FormattedDate(format, date):
            let flags: Int32 = format?.rawValue ?? 0
            apiEntities.append(
                .messageEntityFormattedDate(.init(flags: flags, offset: offset, length: length, date: date))
            )
        case .Unknown, .Custom:
            break
        }
    }

    return apiEntities
}

// MARK: - Error Mapping

func ayuMapTranslationError(_ error: Error) -> TranslationError {
    guard let translationError = error as? AyuTranslationError else {
        return .generic
    }
    switch translationError {
    case .emptyText:
        return .textIsEmpty
    case .unsupportedLanguage:
        return .invalidLanguage
    case .rateLimited:
        return .limitExceeded
    case .invalidConfiguration, .httpError, .invalidResponse, .networkError, .cancelled:
        return .generic
    }
}

func ayuMapAIComposeMessageError(_ error: Error) -> TelegramAIComposeMessageError {
    // Never map custom translator errors to `.nonPremiumFlood`, which triggers Telegram's Premium paywall.
    let _ = error
    return .generic
}

func ayuMapAIComposeMessageError(_ error: TranslationError) -> TelegramAIComposeMessageError {
    let _ = error
    return .generic
}

// MARK: - Language Detection & Native Fallback Helpers

/// Thread-safe dominant language detector for Apple's on-device `ExperimentalInternalTranslationService`.
func ayuDetectLanguageCode(for text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        return nil
    }
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(trimmed)
    guard let dominant = recognizer.dominantLanguage, dominant != .undetermined else {
        return nil
    }
    let identifier = dominant.rawValue
    return identifier.isEmpty ? nil : identifier
}

/// Attempts a single-string translation via `ExperimentalInternalTranslationService`.
/// Returns `nil` synchronously when the native service or source language is unavailable so callers
/// can fall back directly to MTProto `"telegram"`.
func ayuTranslateSingleNativeSignal(
    text: String,
    toLang: String,
    localService: ExperimentalInternalTranslationService? = engineExperimentalInternalTranslationService
) -> Signal<(String, [MessageTextEntity])?, NoError>? {
    guard let localService,
          let detectedFromLang = ayuDetectLanguageCode(for: text) else {
        return nil
    }
    return localService.translate(texts: [0: text], fromLang: detectedFromLang, toLang: toLang)
    |> map { results -> (String, [MessageTextEntity])? in
        guard let translated = results?[0] else {
            return nil
        }
        return (translated, [])
    }
}

// MARK: - Signal Wrappers

func ayuTranslateSingleSignal(
    text: String,
    entities: [MessageTextEntity] = [],
    fromLang: String? = nil,
    toLang: String,
    cacheKey: String? = nil,
    contextMessages: [String] = [],
    translator: AyuTranslator = .shared,
    configuration: AyuConfiguration? = nil
) -> Signal<(String, [MessageTextEntity])?, TranslationError> {
    let item = AyuTranslationItemInput(
        text: text,
        entities: ayuTranslationEntities(from: entities),
        cacheKey: cacheKey,
        contextMessages: contextMessages
    )
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        let task = Task {
            do {
                let result = try await translator.translateSingle(
                    item,
                    fromLang: fromLang,
                    toLang: toLang,
                    configuration: configuration
                )
                guard !cancelled.with({ $0 }), !Task.isCancelled else {
                    return
                }
                subscriber.putNext((result.text, ayuMessageTextEntities(from: result.entities)))
                subscriber.putCompletion()
            } catch {
                guard !cancelled.with({ $0 }), !Task.isCancelled else {
                    return
                }
                if case AyuTranslationError.cancelled = error {
                    return
                }
                subscriber.putError(ayuMapTranslationError(error))
            }
        }
        return ActionDisposable {
            let _ = cancelled.swap(true)
            task.cancel()
        }
    }
}

func ayuTranslateBatchSignal(
    items: [AyuTranslationItemInput],
    fromLang: String? = nil,
    toLang: String,
    translator: AyuTranslator = .shared,
    configuration: AyuConfiguration? = nil
) -> Signal<[(String, [MessageTextEntity])], TranslationError> {
    if items.isEmpty {
        return .single([])
    }
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        let task = Task {
            do {
                let results = try await translator.translateBatch(
                    items,
                    fromLang: fromLang,
                    toLang: toLang,
                    configuration: configuration
                )
                guard !cancelled.with({ $0 }), !Task.isCancelled else {
                    return
                }
                let mapped = results.map { ($0.text, ayuMessageTextEntities(from: $0.entities)) }
                subscriber.putNext(mapped)
                subscriber.putCompletion()
            } catch {
                guard !cancelled.with({ $0 }), !Task.isCancelled else {
                    return
                }
                if case AyuTranslationError.cancelled = error {
                    return
                }
                subscriber.putError(ayuMapTranslationError(error))
            }
        }
        return ActionDisposable {
            let _ = cancelled.swap(true)
            task.cancel()
        }
    }
}

func ayuTranslateTextsSignal(
    texts: [(String, [MessageTextEntity])],
    fromLang: String? = nil,
    toLang: String,
    translator: AyuTranslator = .shared,
    configuration: AyuConfiguration? = nil
) -> Signal<[(String, [MessageTextEntity])], TranslationError> {
    let items = texts.map { text, entities in
        AyuTranslationItemInput(
            text: text,
            entities: ayuTranslationEntities(from: entities)
        )
    }
    return ayuTranslateBatchSignal(
        items: items,
        fromLang: fromLang,
        toLang: toLang,
        translator: translator,
        configuration: configuration
    )
}

func ayuComposeAITranslateSignal(
    text: String,
    entities: [MessageTextEntity],
    toLang: String,
    translator: AyuTranslator = .shared,
    configuration: AyuConfiguration? = nil
) -> Signal<TelegramAIComposeMessageResult, TelegramAIComposeMessageError> {
    return ayuTranslateSingleSignal(
        text: text,
        entities: entities,
        fromLang: nil,
        toLang: toLang,
        translator: translator,
        configuration: configuration
    )
    |> mapError { error -> TelegramAIComposeMessageError in
        return ayuMapAIComposeMessageError(error)
    }
    |> map { translated -> TelegramAIComposeMessageResult in
        if let (translatedText, translatedEntities) = translated {
            return TelegramAIComposeMessageResult(
                text: .plain(text: translatedText, entities: translatedEntities),
                diffRanges: []
            )
        } else {
            return TelegramAIComposeMessageResult(
                text: .plain(text: text, entities: entities),
                diffRanges: []
            )
        }
    }
}

// MARK: - LLM Context Collection (1:1 Desktop Parity)

/// Collects up to 5 prior non-service messages in the same thread (`threadId`) with non-empty
/// trimmed text by scanning backwards at most 200 messages before `targetMessage.index`,
/// returned in chronological order (oldest -> newest).
func ayuCollectLlmContextMessages(
    transaction: Transaction,
    peerId: PeerId,
    targetMessage: Message
) -> [String] {
    let maxScanCount = 200
    let maxContextCount = 5
    let lowerBound = MessageIndex.lowerBound(peerId: peerId, namespace: targetMessage.id.namespace)
    guard targetMessage.index > lowerBound else {
        return []
    }

    let candidates: [Message]
    if let threadId = targetMessage.threadId {
        let threadMessages = transaction.getMessagesWithThreadId(
            peerId: peerId,
            namespace: targetMessage.id.namespace,
            threadId: threadId,
            from: targetMessage.index,
            includeFrom: false,
            to: lowerBound,
            limit: maxScanCount
        )
        if !threadMessages.isEmpty {
            candidates = threadMessages
        } else {
            candidates = transaction.getMessages(
                peerId: peerId,
                namespace: targetMessage.id.namespace,
                from: targetMessage.index,
                includeFrom: false,
                to: lowerBound,
                limit: maxScanCount
            )
        }
    } else {
        candidates = transaction.getMessages(
            peerId: peerId,
            namespace: targetMessage.id.namespace,
            from: targetMessage.index,
            includeFrom: false,
            to: lowerBound,
            limit: maxScanCount
        )
    }

    var collected: [(index: MessageIndex, text: String)] = []
    collected.reserveCapacity(maxContextCount)

    // `getMessages`/`getMessagesWithThreadId` with `from > to` returns newest -> oldest.
    for candidate in candidates {
        if candidate.id == targetMessage.id {
            continue
        }
        if candidate.threadId != targetMessage.threadId {
            continue
        }
        if candidate.media.contains(where: { $0 is TelegramMediaAction }) {
            continue
        }
        let trimmed = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            continue
        }
        collected.append((candidate.index, trimmed))
        if collected.count >= maxContextCount {
            break
        }
    }

    collected.sort { $0.index < $1.index }
    return collected.map(\.text)
}

// MARK: - Batch Message Translation Pipeline

func ayuMessageTranslationCacheKey(peerId: PeerId, messageId: MessageId.Id, text: String) -> String {
    return "\(peerId.toInt64())_\(messageId)_\(AyuTranslator.sha256Hex(text))"
}

func ayuTranslateMessagesByPeerIdSignal(
    account: Account,
    peerId: PeerId,
    plainMessageIds: [MessageId],
    fromLang: String?,
    toLang: String,
    translator: AyuTranslator = .shared,
    configuration: AyuConfiguration? = nil
) -> Signal<Api.messages.TranslatedText?, TranslationError> {
    let activeConfig = configuration ?? AyuSettingsManager.shared.currentConfiguration
    let provider = ayuCurrentTranslationProvider(configuration: activeConfig)
    let shouldCollectContext = provider == .llm && activeConfig.llmUseContext && plainMessageIds.count == 1

    return account.postbox.transaction { transaction -> (items: [AyuTranslationItemInput], itemIndices: [Int], fallbackTexts: [String]) in
        var items: [AyuTranslationItemInput] = []
        var itemIndices: [Int] = []
        var fallbackTexts: [String] = []
        items.reserveCapacity(plainMessageIds.count)
        itemIndices.reserveCapacity(plainMessageIds.count)
        fallbackTexts.reserveCapacity(plainMessageIds.count)

        for (index, messageId) in plainMessageIds.enumerated() {
            guard let message = transaction.getMessage(messageId) else {
                fallbackTexts.append("")
                continue
            }
            fallbackTexts.append(message.text)
            let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }
            let messageEntities = (message.attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities ?? []
            let contextMessages: [String]
            if shouldCollectContext {
                contextMessages = ayuCollectLlmContextMessages(
                    transaction: transaction,
                    peerId: peerId,
                    targetMessage: message
                )
            } else {
                contextMessages = []
            }
            let cacheKey = ayuMessageTranslationCacheKey(
                peerId: peerId,
                messageId: message.id.id,
                text: message.text
            )
            items.append(
                AyuTranslationItemInput(
                    text: message.text,
                    entities: ayuTranslationEntities(from: messageEntities),
                    cacheKey: cacheKey,
                    contextMessages: contextMessages
                )
            )
            itemIndices.append(index)
        }
        return (items, itemIndices, fallbackTexts)
    }
    |> castError(TranslationError.self)
    |> mapToSignal { prepared -> Signal<Api.messages.TranslatedText?, TranslationError> in
        guard !prepared.items.isEmpty else {
            return .single(nil)
        }
        return ayuTranslateBatchSignal(
            items: prepared.items,
            fromLang: fromLang,
            toLang: toLang,
            translator: translator,
            configuration: activeConfig
        )
        |> map { translatedResults -> Api.messages.TranslatedText? in
            var apiResults: [Api.TextWithEntities] = prepared.fallbackTexts.map { fallbackText in
                .textWithEntities(.init(text: fallbackText, entities: []))
            }
            for (resultOffset, targetIndex) in prepared.itemIndices.enumerated() {
                guard resultOffset < translatedResults.count, targetIndex < apiResults.count else {
                    break
                }
                let (translatedText, translatedEntities) = translatedResults[resultOffset]
                apiResults[targetIndex] = .textWithEntities(
                    .init(
                        text: translatedText,
                        entities: ayuApiEntitiesForTranslatedResult(translatedEntities)
                    )
                )
            }
            return .translateResult(.init(result: apiResults))
        }
    }
}
