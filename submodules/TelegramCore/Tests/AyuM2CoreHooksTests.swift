import AyuCore
import AyuSettings
import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class AyuM2MockHttpTransport: AyuHttpTransporting, @unchecked Sendable {
    typealias Handler = @Sendable (AyuHttpRequest, Int) async throws -> AyuHttpResponse

    private let lock = NSLock()
    private var recordedRequests: [AyuHttpRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [AyuHttpRequest] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.recordedRequests
    }

    private func record(_ request: AyuHttpRequest) -> Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        let index = self.recordedRequests.count
        self.recordedRequests.append(request)
        return index
    }

    func send(_ request: AyuHttpRequest) async throws -> AyuHttpResponse {
        let index = self.record(request)
        return try await self.handler(request, index)
    }
}

private final class AyuM2MockNativeTranslationService: ExperimentalInternalTranslationService {
    private let handler: ([AnyHashable: String], String, String) -> [AnyHashable: String]?
    private(set) var lastFromLang: String?
    private(set) var lastToLang: String?

    init(handler: @escaping ([AnyHashable: String], String, String) -> [AnyHashable: String]?) {
        self.handler = handler
    }

    func translate(texts: [AnyHashable: String], fromLang: String, toLang: String) -> Signal<[AnyHashable: String]?, NoError> {
        self.lastFromLang = fromLang
        self.lastToLang = toLang
        return .single(self.handler(texts, fromLang, toLang))
    }
}

final class AyuM2CoreHooksTests: StateSyncTestCase {
    private var activeDisposables: [Disposable] = []

    override func tearDown() {
        for disposable in self.activeDisposables {
            disposable.dispose()
        }
        self.activeDisposables.removeAll()
        AyuBlockedPeersCache.shared.clear()
        super.tearDown()
    }

    private func track(_ disposable: Disposable) {
        self.activeDisposables.append(disposable)
    }

    private static func jsonData(_ object: Any) throws -> Data {
        return try JSONSerialization.data(withJSONObject: object, options: [])
    }

    private enum SignalOutcome<T, E> {
        case success(T)
        case failure(E)
    }

    private func awaitSignalResult<T, E>(_ signal: Signal<T, E>, timeout: TimeInterval = 5.0) -> SignalOutcome<T, E>? {
        let expectation = self.expectation(description: "signal")
        var outcome: SignalOutcome<T, E>?
        let disposable = signal.start(
            next: { value in
                outcome = .success(value)
            },
            error: { error in
                outcome = .failure(error)
                expectation.fulfill()
            },
            completed: {
                expectation.fulfill()
            }
        )
        self.track(disposable)
        self.wait(for: [expectation], timeout: timeout)
        return outcome
    }

    // MARK: - 1. Translator Entity Round-Trip & Provider Helpers

    func testProviderHelpers() {
        var config = AyuConfiguration()
        config.translationProvider = "telegram"
        XCTAssertEqual(ayuCurrentTranslationProvider(configuration: config), .telegram)
        XCTAssertFalse(ayuUsesCustomHttpTranslator(configuration: config))
        XCTAssertFalse(ayuUsesNativeTranslator(configuration: config))

        for custom in ["google", "yandex", "deepl", "llm"] {
            config.translationProvider = custom
            XCTAssertTrue(ayuUsesCustomHttpTranslator(configuration: config), "Expected custom HTTP for \(custom)")
            XCTAssertFalse(ayuUsesNativeTranslator(configuration: config))
        }

        config.translationProvider = "native"
        XCTAssertEqual(ayuCurrentTranslationProvider(configuration: config), .native)
        XCTAssertFalse(ayuUsesCustomHttpTranslator(configuration: config))
        XCTAssertTrue(ayuUsesNativeTranslator(configuration: config))
    }

    func testMessageTextEntityBidirectionalRoundTrip() {
        let mentionPeerId = PeerId(
            namespace: Namespaces.Peer.CloudUser,
            id: PeerId.Id._internalFromInt64Value(987654321)
        )
        let original: [MessageTextEntity] = [
            MessageTextEntity(range: 0..<4, type: .Bold),
            MessageTextEntity(range: 4..<8, type: .Italic),
            MessageTextEntity(range: 8..<12, type: .Underline),
            MessageTextEntity(range: 12..<16, type: .Strikethrough),
            MessageTextEntity(range: 16..<20, type: .Spoiler),
            MessageTextEntity(range: 20..<24, type: .Code),
            MessageTextEntity(range: 24..<30, type: .Pre(language: "swift")),
            MessageTextEntity(range: 30..<34, type: .Pre(language: nil)),
            MessageTextEntity(range: 34..<40, type: .BlockQuote(isCollapsed: true)),
            MessageTextEntity(range: 40..<45, type: .BlockQuote(isCollapsed: false)),
            MessageTextEntity(range: 45..<50, type: .TextUrl(url: "https://example.com")),
            MessageTextEntity(range: 50..<55, type: .Url),
            MessageTextEntity(range: 55..<60, type: .Email),
            MessageTextEntity(range: 60..<65, type: .Mention),
            MessageTextEntity(range: 65..<70, type: .Hashtag),
            MessageTextEntity(range: 70..<75, type: .BotCommand),
            MessageTextEntity(range: 75..<80, type: .PhoneNumber),
            MessageTextEntity(range: 80..<85, type: .BankCard),
            MessageTextEntity(range: 85..<90, type: .TextMention(peerId: mentionPeerId)),
            MessageTextEntity(range: 90..<92, type: .CustomEmoji(stickerPack: nil, fileId: 555666777)),
        ]

        let converted = ayuTranslationEntities(from: original)
        XCTAssertEqual(converted.count, original.count)

        let restored = ayuMessageTextEntities(from: converted)
        XCTAssertEqual(restored, original)

        // Cashtag maps to Hashtag (matching StoreMessage_Telegram.swift)
        let cashtag = ayuMessageTextEntity(from: AyuTranslationEntity(kind: .cashtag, range: 0..<4))
        XCTAssertEqual(cashtag, MessageTextEntity(range: 0..<4, type: .Hashtag))

        // Unsupported entities are filtered out cleanly
        XCTAssertNil(ayuTranslationEntity(from: MessageTextEntity(range: 0..<3, type: .Unknown)))
        XCTAssertNil(ayuTranslationEntity(from: MessageTextEntity(range: 0..<3, type: .TonAddress)))

        // Api.MessageEntity round-trip preserves TextMention and PhoneNumber too
        let apiEntities = ayuApiEntitiesForTranslatedResult([
            MessageTextEntity(range: 0..<5, type: .TextMention(peerId: mentionPeerId)),
            MessageTextEntity(range: 6..<14, type: .PhoneNumber),
            MessageTextEntity(range: 15..<20, type: .BlockQuote(isCollapsed: true)),
        ])
        let fromApi = messageTextEntitiesFromApiEntities(apiEntities)
        XCTAssertEqual(fromApi, [
            MessageTextEntity(range: 0..<5, type: .TextMention(peerId: mentionPeerId)),
            MessageTextEntity(range: 6..<14, type: .PhoneNumber),
            MessageTextEntity(range: 15..<20, type: .BlockQuote(isCollapsed: true)),
        ])
    }

    // MARK: - 2. Translator Signals & Error Mapping

    func testTranslateSingleSignalGooglePreservesEntities() throws {
        let transport = AyuM2MockHttpTransport { _, _ in
            let responseJson: [Any] = [
                [["<b id=\"1\">你好</b> <code id=\"2\" translate=\"no\">abc</code>"]],
            ]
            return AyuHttpResponse(statusCode: 200, data: try Self.jsonData(responseJson))
        }
        var config = AyuConfiguration()
        config.translationProvider = "google"

        let translator = AyuTranslator(
            transport: transport,
            secretStore: AyuInMemorySecretStore(),
            configurationProvider: { [config] in config },
            retryBaseDelaySeconds: 0
        )

        let outcome = self.awaitSignalResult(
            ayuTranslateSingleSignal(
                text: "Hello abc",
                entities: [
                    MessageTextEntity(range: 0..<5, type: .Bold),
                    MessageTextEntity(range: 6..<9, type: .Code),
                ],
                toLang: "zh-CN",
                translator: translator,
                configuration: config
            )
        )
        guard case let .success(result?) = outcome else {
            XCTFail("Expected successful Google translation, got \(String(describing: outcome))")
            return
        }
        XCTAssertEqual(result.0, "你好 abc")
        XCTAssertEqual(result.1, [
            MessageTextEntity(range: 0..<2, type: .Bold),
            MessageTextEntity(range: 3..<6, type: .Code),
        ])
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testTranslateBatchSignalDeepL() throws {
        let secretStore = AyuInMemorySecretStore()
        try secretStore.set("test-deepl-key:fx", forKey: .deepLApiKey)

        let transport = AyuM2MockHttpTransport { _, callIndex in
            let translated = callIndex == 0 ? "<b data-id=\"1\">Hallo</b>" : "Welt"
            return AyuHttpResponse(
                statusCode: 200,
                data: try Self.jsonData(["translations": [["text": translated]]])
            )
        }
        var config = AyuConfiguration()
        config.translationProvider = "deepl"
        config.deepLMode = "free"

        let translator = AyuTranslator(
            transport: transport,
            secretStore: secretStore,
            configurationProvider: { [config] in config },
            retryBaseDelaySeconds: 0
        )

        let outcome = self.awaitSignalResult(
            ayuTranslateBatchSignal(
                items: [
                    AyuTranslationItemInput(
                        text: "Hello",
                        entities: [AyuTranslationEntity(kind: .bold, range: 0..<5)]
                    ),
                    AyuTranslationItemInput(text: "World"),
                ],
                toLang: "de",
                translator: translator,
                configuration: config
            )
        )
        guard case let .success(results) = outcome else {
            XCTFail("Expected successful DeepL batch translation, got \(String(describing: outcome))")
            return
        }
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].0, "Hallo")
        XCTAssertEqual(results[0].1, [MessageTextEntity(range: 0..<5, type: .Bold)])
        XCTAssertEqual(results[1].0, "Welt")
        XCTAssertTrue(results[1].1.isEmpty)
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testComposeAITranslateSignalLlm() throws {
        let secretStore = AyuInMemorySecretStore()
        try secretStore.set("sk-test-llm-key", forKey: .llmApiKeys)

        let transport = AyuM2MockHttpTransport { _, _ in
            let payload: [String: Any] = [
                "choices": [
                    ["message": ["content": "<i>Bonjour</i>"]],
                ],
            ]
            return AyuHttpResponse(statusCode: 200, data: try Self.jsonData(payload))
        }
        var config = AyuConfiguration()
        config.translationProvider = "llm"
        config.llmApiFormat = "openai_chat"
        config.llmApiUrl = "https://api.openai.com/v1"
        config.llmModel = "gpt-4.1-mini"

        let translator = AyuTranslator(
            transport: transport,
            secretStore: secretStore,
            configurationProvider: { [config] in config },
            retryBaseDelaySeconds: 0
        )

        let outcome = self.awaitSignalResult(
            ayuComposeAITranslateSignal(
                text: "Hello",
                entities: [MessageTextEntity(range: 0..<5, type: .Italic)],
                toLang: "fr",
                translator: translator,
                configuration: config
            )
        )
        guard case let .success(result) = outcome else {
            XCTFail("Expected successful LLM AI compose translation, got \(String(describing: outcome))")
            return
        }
        XCTAssertEqual(
            result.text,
            ComposedRichMessage.plain(text: "Bonjour", entities: [MessageTextEntity(range: 0..<7, type: .Italic)])
        )
        XCTAssertTrue(result.diffRanges.isEmpty)
    }

    func testTranslationErrorMapping() throws {
        XCTAssertEqual(ayuMapTranslationError(AyuTranslationError.emptyText), .textIsEmpty)
        XCTAssertEqual(ayuMapTranslationError(AyuTranslationError.unsupportedLanguage("xx")), .invalidLanguage)
        XCTAssertEqual(ayuMapTranslationError(AyuTranslationError.rateLimited("429")), .limitExceeded)
        XCTAssertEqual(ayuMapTranslationError(AyuTranslationError.httpError(statusCode: 500, message: "boom")), .generic)
        XCTAssertEqual(ayuMapTranslationError(AyuTranslationError.invalidConfiguration("bad")), .generic)
        XCTAssertEqual(ayuMapTranslationError(AyuTranslationError.networkError("offline")), .generic)
        XCTAssertEqual(ayuMapAIComposeMessageError(AyuTranslationError.rateLimited("429")), .generic)

        // End-to-end error propagation through ayuTranslateSingleSignal
        var yandexConfig = AyuConfiguration()
        yandexConfig.translationProvider = "yandex"
        let noopTransport = AyuM2MockHttpTransport { _, _ in
            return AyuHttpResponse(statusCode: 200, data: Data())
        }
        let yandexTranslator = AyuTranslator(
            transport: noopTransport,
            secretStore: AyuInMemorySecretStore(),
            configurationProvider: { [yandexConfig] in yandexConfig },
            retryBaseDelaySeconds: 0
        )

        let emptyOutcome = self.awaitSignalResult(
            ayuTranslateSingleSignal(text: "   ", toLang: "en", translator: yandexTranslator, configuration: yandexConfig)
        )
        guard case .failure(.textIsEmpty) = emptyOutcome else {
            XCTFail("Expected .textIsEmpty, got \(String(describing: emptyOutcome))")
            return
        }

        let unsupportedOutcome = self.awaitSignalResult(
            ayuTranslateSingleSignal(text: "Hello", toLang: "zz-invalid", translator: yandexTranslator, configuration: yandexConfig)
        )
        guard case .failure(.invalidLanguage) = unsupportedOutcome else {
            XCTFail("Expected .invalidLanguage, got \(String(describing: unsupportedOutcome))")
            return
        }

        let rateLimitedTransport = AyuM2MockHttpTransport { _, _ in
            return AyuHttpResponse(statusCode: 429, data: Data("{\"error\":\"rate limited\"}".utf8))
        }
        var googleConfig = AyuConfiguration()
        googleConfig.translationProvider = "google"
        let rateLimitedTranslator = AyuTranslator(
            transport: rateLimitedTransport,
            secretStore: AyuInMemorySecretStore(),
            configurationProvider: { [googleConfig] in googleConfig },
            retryBaseDelaySeconds: 0
        )
        let rateOutcome = self.awaitSignalResult(
            ayuTranslateSingleSignal(text: "Hello", toLang: "es", translator: rateLimitedTranslator, configuration: googleConfig)
        )
        guard case .failure(.limitExceeded) = rateOutcome else {
            XCTFail("Expected .limitExceeded, got \(String(describing: rateOutcome))")
            return
        }

        let serverErrorTransport = AyuM2MockHttpTransport { _, _ in
            return AyuHttpResponse(statusCode: 500, data: Data("{\"error\":\"internal\"}".utf8))
        }
        let serverErrorTranslator = AyuTranslator(
            transport: serverErrorTransport,
            secretStore: AyuInMemorySecretStore(),
            configurationProvider: { [googleConfig] in googleConfig },
            retryBaseDelaySeconds: 0
        )
        let httpOutcome = self.awaitSignalResult(
            ayuTranslateSingleSignal(text: "Hello", toLang: "es", translator: serverErrorTranslator, configuration: googleConfig)
        )
        guard case .failure(.generic) = httpOutcome else {
            XCTFail("Expected .generic, got \(String(describing: httpOutcome))")
            return
        }
    }

    func testNativeSingleSignalAndNilFallback() {
        let successService = AyuM2MockNativeTranslationService { texts, _, _ in
            var out: [AnyHashable: String] = [:]
            for (k, v) in texts {
                out[k] = "TR:\(v)"
            }
            return out
        }
        guard let signal = ayuTranslateSingleNativeSignal(
            text: "Hello world, how are you today?",
            toLang: "es",
            localService: successService
        ) else {
            XCTFail("Expected native signal for English input")
            return
        }
        guard case let .success(translated?) = self.awaitSignalResult(signal) else {
            XCTFail("Expected native translation result")
            return
        }
        XCTAssertEqual(translated.0, "TR:Hello world, how are you today?")
        XCTAssertEqual(successService.lastToLang, "es")
        XCTAssertNotNil(successService.lastFromLang)

        XCTAssertNil(ayuTranslateSingleNativeSignal(text: "Hello world", toLang: "es", localService: nil))
    }

    // MARK: - 3. LLM Context Collection (Postbox)

    func testCollectLlmContextMessagesFiltersThreadServiceEmptyAndOrdersChronologically() {
        self.launchIdle()
        let peerId = StateSyncFixture.channelPeerId(500)
        self.seedChannel(500, pts: 1, storedMessageId: nil)

        let threadA: Int64 = 10
        let threadB: Int64 = 20

        self.fixture.transaction { transaction -> Void in
            let messages: [StoreMessage] = [
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "older-1", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 2, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "ctx-1", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 3), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadB, timestamp: self.baseDate + 3, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "other-thread", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 4), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 4, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "   \n\t ", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 5), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 5, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "service text", attributes: [], media: [TelegramMediaAction(action: .groupMigratedToChannel(channelId: peerId))]),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 6), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 6, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "  ctx-2  ", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 7, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "ctx-3", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 8), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 8, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "ctx-4", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 9), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 9, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "ctx-5", attributes: [], media: []),
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadA, timestamp: self.baseDate + 10, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "target", attributes: [], media: []),
            ]
            let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        }

        let context = self.fixture.transaction { transaction -> [String] in
            guard let target = transaction.getMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10)) else {
                return []
            }
            return ayuCollectLlmContextMessages(transaction: transaction, peerId: peerId, targetMessage: target)
        }

        XCTAssertEqual(context, ["ctx-1", "ctx-2", "ctx-3", "ctx-4", "ctx-5"])
    }

    // MARK: - 4. URL Preview Rewriting (1:1 Desktop Parity)

    func testLinkPreviewRewriteDisabledAndEnabled() {
        var disabledConfig = AyuConfiguration()
        disabledConfig.improveLinkPreviews = false

        let twitterUrl = "https://x.com/user/status/12345"
        let tiktokUrl = "https://vm.tiktok.com/ZM123456/"
        let plainUrl = "https://example.com/page"

        XCTAssertEqual(ayuRewriteLinkPreviewUrlIfEnabled(twitterUrl, configuration: disabledConfig), twitterUrl)
        XCTAssertEqual(ayuRewriteLinkPreviewUrlsIfEnabled([twitterUrl, tiktokUrl], configuration: disabledConfig), [twitterUrl, tiktokUrl])
        XCTAssertNil(ayuFirstRewrittenLinkPreviewUrl(in: "Check \(twitterUrl)", entities: [], configuration: disabledConfig))

        var enabledConfig = AyuConfiguration()
        enabledConfig.improveLinkPreviews = true

        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled(twitterUrl, configuration: enabledConfig),
            "https://fixupx.com/user/status/12345"
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled(tiktokUrl, configuration: enabledConfig),
            "https://vm.kktiktok.com/ZM123456/"
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled(plainUrl, configuration: enabledConfig),
            plainUrl
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlsIfEnabled([twitterUrl, tiktokUrl, plainUrl], configuration: enabledConfig),
            [
                "https://fixupx.com/user/status/12345",
                "https://vm.kktiktok.com/ZM123456/",
                plainUrl,
            ]
        )

        // Schemeless HTTP candidates match rules and return normalized rewritten URL; non-matching stay unchanged.
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled("x.com/user/status/123", configuration: enabledConfig),
            "https://fixupx.com/user/status/123"
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled("x.com:443/user/status/123", configuration: enabledConfig),
            "https://fixupx.com:443/user/status/123"
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled("example.com/path", configuration: enabledConfig),
            "example.com/path"
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled("mailto:a@x.com", configuration: enabledConfig),
            "mailto:a@x.com"
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlIfEnabled("javascript:x.com/1", configuration: enabledConfig),
            "javascript:x.com/1"
        )
        XCTAssertEqual(
            ayuRewriteLinkPreviewUrlsIfEnabled(["x.com/user/status/123", "example.com/path"], configuration: enabledConfig),
            ["https://fixupx.com/user/status/123", "example.com/path"]
        )
    }

    func testEditedMessageTranslationCacheKeyDistinctness() throws {
        let peerId = StateSyncFixture.channelPeerId(500)
        let messageId: MessageId.Id = 42
        let originalText = "Hello before edit"
        let editedText = "Hello after edit"

        let keyBefore = ayuMessageTranslationCacheKey(peerId: peerId, messageId: messageId, text: originalText)
        let keyAfter = ayuMessageTranslationCacheKey(peerId: peerId, messageId: messageId, text: editedText)
        let keySame = ayuMessageTranslationCacheKey(peerId: peerId, messageId: messageId, text: originalText)

        XCTAssertEqual(keyBefore, "\(peerId.toInt64())_\(messageId)_\(AyuTranslator.sha256Hex(originalText))")
        XCTAssertEqual(keyAfter, "\(peerId.toInt64())_\(messageId)_\(AyuTranslator.sha256Hex(editedText))")
        XCTAssertEqual(keyBefore, keySame)
        XCTAssertNotEqual(keyBefore, keyAfter)

        // End-to-end verification that editing message text bypasses stale pre-edit cached translation.
        let transport = AyuM2MockHttpTransport { _, callIndex in
            let text = callIndex == 0 ? "编辑前" : "编辑后"
            return AyuHttpResponse(statusCode: 200, data: try Self.jsonData([[[text]]]))
        }
        var config = AyuConfiguration()
        config.translationProvider = "google"
        let translator = AyuTranslator(
            transport: transport,
            secretStore: AyuInMemorySecretStore(),
            configurationProvider: { [config] in config },
            retryBaseDelaySeconds: 0
        )

        let first = self.awaitSignalResult(
            ayuTranslateSingleSignal(
                text: originalText,
                toLang: "zh-CN",
                cacheKey: keyBefore,
                translator: translator,
                configuration: config
            )
        )
        let edited = self.awaitSignalResult(
            ayuTranslateSingleSignal(
                text: editedText,
                toLang: "zh-CN",
                cacheKey: keyAfter,
                translator: translator,
                configuration: config
            )
        )
        guard case let .success(firstResult?) = first,
              case let .success(editedResult?) = edited else {
            XCTFail("Expected both translations to succeed")
            return
        }
        XCTAssertEqual(firstResult.0, "编辑前")
        XCTAssertEqual(editedResult.0, "编辑后")
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testFirstRewrittenLinkPreviewUrlAndPendingInputMedia() {
        var config = AyuConfiguration()
        config.improveLinkPreviews = true

        let originalText = "See https://example.com/a and https://x.com/user/status/99?s=20"
        let rewritten = ayuFirstRewrittenLinkPreviewUrl(in: originalText, entities: [], configuration: config)
        XCTAssertEqual(rewritten, "https://fixupx.com/user/status/99?s=20")
        // Original message text is never mutated (and tracking params are not stripped on send)
        XCTAssertEqual(originalText, "See https://example.com/a and https://x.com/user/status/99?s=20")

        // Document order across TextUrl + Url entities
        let entityText = "link1 and link2"
        let entities: [MessageTextEntity] = [
            MessageTextEntity(range: 10..<15, type: .TextUrl(url: "https://vm.tiktok.com/ZM9/")),
            MessageTextEntity(range: 0..<5, type: .TextUrl(url: "https://x.com/first/status/1")),
        ]
        XCTAssertEqual(
            ayuFirstRewrittenLinkPreviewUrl(in: entityText, entities: entities, configuration: config),
            "https://fixupx.com/first/status/1"
        )

        // URL inside .Code entity is ignored
        let codeText = "https://x.com/inside/code"
        XCTAssertNil(
            ayuFirstRewrittenLinkPreviewUrl(
                in: codeText,
                entities: [MessageTextEntity(range: 0..<codeText.utf16.count, type: .Code)],
                configuration: config
            )
        )

        // Non-matching URL returns nil
        XCTAssertNil(ayuFirstRewrittenLinkPreviewUrl(in: "Visit https://example.com/docs", entities: [], configuration: config))

        // Attached TelegramMediaWebpage clears optional flag (1 << 2) when rewritten, preserves it otherwise
        let rewrittenWebPage = ayuInputMediaWebPage(
            url: "https://x.com/u/status/1",
            attributes: [WebpagePreviewMessageAttribute(leadingPreview: false, forceLargeMedia: true, isManuallyAdded: false, isSafe: true)],
            configuration: config
        )
        if case let .inputMediaWebPage(data) = rewrittenWebPage {
            XCTAssertEqual(data.url, "https://fixupx.com/u/status/1")
            XCTAssertEqual(data.flags & (1 << 2), 0, "Optional flag must be cleared when URL is rewritten")
            XCTAssertNotEqual(data.flags & (1 << 0), 0, "forceLargeMedia flag must be preserved")
        } else {
            XCTFail("Expected .inputMediaWebPage")
        }

        let unchangedWebPage = ayuInputMediaWebPage(
            url: "https://example.com/post",
            attributes: [],
            configuration: config
        )
        if case let .inputMediaWebPage(data) = unchangedWebPage {
            XCTAssertEqual(data.url, "https://example.com/post")
            XCTAssertNotEqual(data.flags & (1 << 2), 0, "Optional flag must remain set when URL is unchanged")
        } else {
            XCTFail("Expected .inputMediaWebPage")
        }

        // Plain-text fast-send emits optional inputMediaWebPage unless disabled / secret / rich
        let cloudPeer = StateSyncFixture.userPeerId(42)
        let secretPeer = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(42))

        if case let .inputMediaWebPage(data) = ayuInputMediaWebPageForPendingText(
            peerId: cloudPeer,
            text: "https://x.com/u/status/7",
            media: [],
            attributes: [],
            configuration: config
        ) {
            XCTAssertEqual(data.url, "https://fixupx.com/u/status/7")
            XCTAssertNotEqual(data.flags & (1 << 2), 0, "Fast-send fallback must keep optional flag")
        } else {
            XCTFail("Expected optional .inputMediaWebPage for plain-text fast-send")
        }

        XCTAssertNil(
            ayuInputMediaWebPageForPendingText(
                peerId: cloudPeer,
                text: "https://x.com/u/status/7",
                media: [],
                attributes: [OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews])],
                configuration: config
            )
        )
        XCTAssertNil(
            ayuInputMediaWebPageForPendingText(
                peerId: secretPeer,
                text: "https://x.com/u/status/7",
                media: [],
                attributes: [],
                configuration: config
            )
        )
    }

    // MARK: - 5. Blocked Peers Cache & Sync

    func testUpdateBlockedPeerCacheAndNamespaceFiltering() {
        let cache = AyuBlockedPeersCache(notificationCenter: NotificationCenter())
        let accountPeerId = StateSyncFixture.userPeerId(1000)
        let userPeerId = StateSyncFixture.userPeerId(2001)
        let groupPeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(3001))
        let channelPeerId = StateSyncFixture.channelPeerId(4001)
        let secretPeerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(5001))

        XCTAssertEqual(ayuBlockedPeerDialogId(userPeerId), 2001)
        XCTAssertNil(ayuBlockedPeerDialogId(groupPeerId))
        XCTAssertNil(ayuBlockedPeerDialogId(channelPeerId))
        XCTAssertNil(ayuBlockedPeerDialogId(secretPeerId))

        ayuUpdateBlockedPeerCache(accountPeerId: accountPeerId, peerId: userPeerId, isBlocked: true, cache: cache)
        ayuUpdateBlockedPeerCache(accountPeerId: accountPeerId, peerId: groupPeerId, isBlocked: true, cache: cache)
        ayuUpdateBlockedPeerCache(accountPeerId: accountPeerId, peerId: channelPeerId, isBlocked: true, cache: cache)
        ayuUpdateBlockedPeerCache(accountPeerId: accountPeerId, peerId: secretPeerId, isBlocked: true, cache: cache)

        XCTAssertEqual(cache.blockedUserIds(forAccountUserId: 1000), [2001])
        XCTAssertTrue(cache.isBlocked(peerDialogId: 2001, forAccountUserId: 1000))

        ayuUpdateBlockedPeerCache(accountPeerId: accountPeerId, peerId: userPeerId, isBlocked: false, cache: cache)
        XCTAssertFalse(cache.isBlocked(peerDialogId: 2001, forAccountUserId: 1000))
        XCTAssertTrue(cache.blockedUserIds(forAccountUserId: 1000).isEmpty)
    }

    func testSyncBlockedPeersIfNeededRespectsSettingsAndPages() throws {
        self.launchIdle()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ayu-m2-blocked-sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let center = NotificationCenter()
        let storage = AyuSettingsStorage(settingsFileURL: tempDir.appendingPathComponent("settings.json"))
        let settingsManager = AyuSettingsManager(storage: storage, notificationCenter: center)
        let cache = AyuBlockedPeersCache(notificationCenter: center)
        let accountPeerId = StateSyncFixture.accountPeerId
        let accountUserId = accountPeerId.id._internalGetInt64Value()

        var pageCallCount = 0
        self.server.always("contacts.getBlocked") { _ in
            pageCallCount += 1
            if pageCallCount == 1 {
                return .result(
                    Api.contacts.Blocked.blockedSlice(
                        .init(
                            count: 3,
                            blocked: [
                                .peerBlocked(.init(peerId: .peerUser(.init(userId: 7001)), date: 1)),
                                .peerBlocked(.init(peerId: .peerChannel(.init(channelId: 8001)), date: 2)),
                            ],
                            chats: [],
                            users: []
                        )
                    )
                )
            }
            return .result(
                Api.contacts.Blocked.blocked(
                    .init(
                        blocked: [
                            .peerBlocked(.init(peerId: .peerUser(.init(userId: 7002)), date: 3)),
                        ],
                        chats: [],
                        users: []
                    )
                )
            )
        }

        // Default config has filtersEnabled = false -> must NOT issue any network call
        let disposable = ayuSyncBlockedPeersIfNeeded(
            postbox: self.fixture.postbox,
            network: self.network,
            accountPeerId: accountPeerId,
            cache: cache,
            settingsManager: settingsManager,
            notificationCenter: center,
            allowInTests: true
        )
        self.track(disposable)

        let noCallExp = self.expectation(description: "no initial call")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            noCallExp.fulfill()
        }
        self.wait(for: [noCallExp], timeout: 2.0)
        XCTAssertEqual(self.server.requestNames.filter { $0 == "contacts.getBlocked" }.count, 0)

        // Enabling filtersEnabled + hideFromBlocked triggers one-time paged sync via didChangeNotification
        try settingsManager.update { cfg in
            cfg.filtersEnabled = true
            cfg.hideFromBlocked = true
        }

        self.fixture.eventually {
            cache.blockedUserIds(forAccountUserId: accountUserId) == Set([7001, 7002])
        }
        XCTAssertEqual(cache.blockedUserIds(forAccountUserId: accountUserId), Set([7001, 7002]))
        XCTAssertEqual(self.server.requestNames.filter { $0 == "contacts.getBlocked" }.count, 2)

        // Subsequent settings update must NOT re-trigger another sync
        try settingsManager.update { cfg in
            cfg.hideRepliesToBlocked = true
        }
        let noRepeatExp = self.expectation(description: "no repeat sync")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            noRepeatExp.fulfill()
        }
        self.wait(for: [noRepeatExp], timeout: 2.0)
        XCTAssertEqual(self.server.requestNames.filter { $0 == "contacts.getBlocked" }.count, 2)
    }
}
