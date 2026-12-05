import AyuCore
import AyuSettings
import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

final class AyuGhostHooksTests: StateSyncTestCase {
    private let userId: Int64 = 200
    private let channelId: Int64 = 300
    private var activeDisposables: [Disposable] = []
    private var activePresenceManager: AccountPresenceManager?
    private var activeOfflineScheduler: AyuOfflinePacketScheduler?

    private var userPeerId: PeerId {
        return StateSyncFixture.userPeerId(self.userId)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        AyuGhostRuntime.setOverrideConfigurationForTesting(nil)
        AyuGhostRuntime.clearAllowedReads()
        AyuOfflinePacketScheduler.shared.cancelAll()
    }

    override func tearDown() {
        for disposable in self.activeDisposables {
            disposable.dispose()
        }
        self.activeDisposables.removeAll()
        self.activePresenceManager = nil
        self.activeOfflineScheduler?.cancelAll()
        self.activeOfflineScheduler = nil
        AyuOfflinePacketScheduler.shared.cancelAll()
        AyuGhostRuntime.clearAllowedReads()
        AyuGhostRuntime.setOverrideConfigurationForTesting(nil)
        super.tearDown()
    }

    // MARK: - Helpers

    private func track(_ disposable: Disposable) {
        self.activeDisposables.append(disposable)
    }

    private func makeGhostConfiguration(
        mutate: (inout AyuGhostModeAccountSettings) -> Void
    ) -> AyuConfiguration {
        var config = AyuConfiguration()
        config.useGlobalGhostMode = true
        var ghost = AyuGhostModeAccountSettings()
        mutate(&ghost)
        config.ghostModeSettings[AyuGhostPolicy.globalAccountKey] = ghost
        return config
    }

    private func makeFullGhostConfiguration(
        markReadAfterAction: Bool = true,
        useScheduledMessages: Bool = false,
        sendWithoutSound: Int = 0
    ) -> AyuConfiguration {
        return self.makeGhostConfiguration { ghost in
            ghost = AyuGhostPolicy.toggledGhostModeSettings(ghost, enable: true)
            ghost.markReadAfterAction = markReadAfterAction
            ghost.useScheduledMessages = useScheduledMessages
            ghost.sendWithoutSound = sendWithoutSound
        }
    }

    private func launchWithUnreadUserChat(top: Int32 = 2) {
        self.launchIdle()
        self.seedUserChat(self.userId)
        for id in 1 ... top {
            self.fixture.storeMessage(
                peerId: self.userPeerId,
                id: id,
                timestamp: self.baseDate + id,
                authorId: self.userPeerId,
                text: "msg \(id)"
            )
        }
        self.fixture.removeAllHoles(peerId: self.userPeerId)
        self.fixture.seedReadState(
            peerId: self.userPeerId,
            maxIncomingReadId: 0,
            maxOutgoingReadId: 0,
            maxKnownId: top,
            count: top
        )
    }

    private func readUserLocally(_ id: Int32) {
        let index = self.fixture.message(self.messageId(self.userPeerId, id))!.index
        let stateManager = self.stateManager!
        self.fixture.transaction { transaction -> Void in
            _internal_applyMaxReadIndexInteractively(transaction: transaction, stateManager: stateManager, index: index)
        }
    }

    private func readSlot(_ peerId: PeerId) -> PeerReadStateSynchronizationOperation? {
        return self.fixture.wait(
            self.fixture.postbox.synchronizePeerReadStatesView()
            |> map { $0.operations[peerId] }
        ) ?? nil
    }

    private func cloudReadState(_ peerId: PeerId) -> PeerReadState? {
        return self.fixture.transaction { transaction -> PeerReadState? in
            return transaction.getPeerReadStates(peerId)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1
        } ?? nil
    }

    private func pendingThreadReads() -> [PendingThreadReads.Item] {
        return self.fixture.transaction { transaction -> [PendingThreadReads.Item] in
            return transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []
        } ?? []
    }

    private func queuedOperationCount(_ tag: PeerOperationLogTag) -> Int {
        return self.fixture.wait(
            self.fixture.postbox.mergedOperationLogView(tag: tag, limit: 1000)
            |> take(1)
            |> map { $0.entries.count }
        ) ?? -1
    }

    private func requestCount(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    private func affectedMessagesAnswer() -> ScriptedAnswer {
        return .result(Api.messages.AffectedMessages.affectedMessages(.init(pts: 100, ptsCount: 0)))
    }

    private func makeTestMessage(
        peerId: PeerId? = nil,
        attributes: [MessageAttribute] = [],
        media: [Media] = []
    ) -> Message {
        return Message(
            stableId: 1,
            stableVersion: 0,
            id: MessageId(peerId: peerId ?? self.userPeerId, namespace: Namespaces.Message.Cloud, id: 1),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: self.baseDate,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: attributes,
            media: media,
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    // MARK: - Mapping & Pure Helpers

    func testAccountUserIdAndDialogIdMapping() {
        let account = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(123456789))
        XCTAssertEqual(ayuAccountUserId(account), "123456789")

        let user = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))
        let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(777))
        let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(100998877))
        let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(555))

        XCTAssertEqual(ayuDialogId(user), 42)
        XCTAssertEqual(ayuDialogId(group), -777)
        XCTAssertEqual(ayuDialogId(channel), -100998877)
        XCTAssertEqual(ayuDialogId(secret), 555)
    }

    func testDefaultConfigOutgoingAttributesAndTtlPassthrough() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(AyuConfiguration())
        let account = StateSyncFixture.accountPeerId
        let attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: [])]

        let result = ayuApplyGhostOutgoingAttributes(
            attributes,
            accountPeerId: account,
            peerId: self.userPeerId,
            currentGlobalTime: 1_700_000_000
        )
        XCTAssertEqual(result.count, 1)
        XCTAssertFalse(result.contains(where: { $0 is NotificationInfoMessageAttribute }))
        XCTAssertFalse(result.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }))

        let normalVoice = self.makeTestMessage(attributes: [ConsumableContentMessageAttribute(consumed: false)])
        XCTAssertFalse(ayuMessageAllowsReadContentsPassthrough(normalVoice))

        let chatAutoDeleteVoice = self.makeTestMessage(
            attributes: [
                ConsumableContentMessageAttribute(consumed: false),
                AutoremoveTimeoutMessageAttribute(timeout: 24 * 60 * 60, countdownBeginTime: self.baseDate),
            ]
        )
        XCTAssertFalse(ayuMessageAllowsReadContentsPassthrough(chatAutoDeleteVoice))

        let viewOncePhoto = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1),
            representations: [],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let ttlMessage = self.makeTestMessage(
            attributes: [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)],
            media: [viewOncePhoto]
        )
        XCTAssertTrue(ayuMessageAllowsReadContentsPassthrough(ttlMessage))

        let shortAutoremoveMessage = self.makeTestMessage(
            attributes: [AutoremoveTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil)],
            media: [viewOncePhoto]
        )
        XCTAssertTrue(ayuMessageAllowsReadContentsPassthrough(shortAutoremoveMessage))
    }

    func testGhostActiveOutgoingAttributesSilentAndScheduled() {
        let account = StateSyncFixture.accountPeerId
        let secretPeer = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(99))
        let now: Int32 = 1_700_000_500

        // Full ghost mode + sendWithoutSound = inGhostMode (1) + useScheduledMessages = true
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeFullGhostConfiguration(useScheduledMessages: true, sendWithoutSound: 1)
        )

        let cloudResult = ayuApplyGhostOutgoingAttributes(
            [],
            accountPeerId: account,
            peerId: self.userPeerId,
            currentGlobalTime: now
        )
        let notif = cloudResult.first(where: { $0 is NotificationInfoMessageAttribute }) as? NotificationInfoMessageAttribute
        let schedule = cloudResult.first(where: { $0 is OutgoingScheduleInfoMessageAttribute }) as? OutgoingScheduleInfoMessageAttribute
        XCTAssertEqual(notif?.flags, [.muted])
        XCTAssertEqual(schedule?.scheduleTime, now + AyuGhostPolicy.scheduleDelaySeconds())
        XCTAssertNil(schedule?.repeatPeriod)

        // Explicit NotificationInfoMessageAttribute and OutgoingScheduleInfoMessageAttribute are preserved
        let explicitNotif = NotificationInfoMessageAttribute(flags: [])
        let explicitSchedule = OutgoingScheduleInfoMessageAttribute(scheduleTime: now + 3600, repeatPeriod: nil)
        let preserved = ayuApplyGhostOutgoingAttributes(
            [explicitNotif, explicitSchedule],
            accountPeerId: account,
            peerId: self.userPeerId,
            currentGlobalTime: now
        )
        let preservedNotifs = preserved.compactMap { $0 as? NotificationInfoMessageAttribute }
        let preservedSchedules = preserved.compactMap { $0 as? OutgoingScheduleInfoMessageAttribute }
        XCTAssertEqual(preservedNotifs.count, 1)
        XCTAssertEqual(preservedNotifs.first?.flags, [])
        XCTAssertEqual(preservedSchedules.count, 1)
        XCTAssertEqual(preservedSchedules.first?.scheduleTime, now + 3600)

        // SecretChat skips scheduling but still applies muted notification attribute
        let secretResult = ayuApplyGhostOutgoingAttributes(
            [],
            accountPeerId: account,
            peerId: secretPeer,
            currentGlobalTime: now
        )
        XCTAssertEqual(
            (secretResult.first(where: { $0 is NotificationInfoMessageAttribute }) as? NotificationInfoMessageAttribute)?.flags,
            [.muted]
        )
        XCTAssertFalse(secretResult.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }))

        // QuickReply skips scheduling
        let quickReplyResult = ayuApplyGhostOutgoingAttributes(
            [OutgoingQuickReplyMessageAttribute(shortcut: "greet")],
            accountPeerId: account,
            peerId: self.userPeerId,
            currentGlobalTime: now
        )
        XCTAssertFalse(quickReplyResult.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }))

        // Partial ghost mode (not all 5 flags active) does NOT schedule and does NOT mute when mode == inGhostMode
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendReadMessages = false
                ghost.useScheduledMessages = true
                ghost.sendWithoutSound = 1
            }
        )
        let partialResult = ayuApplyGhostOutgoingAttributes(
            [],
            accountPeerId: account,
            peerId: self.userPeerId,
            currentGlobalTime: now
        )
        XCTAssertTrue(partialResult.isEmpty)

        // sendWithoutSound == always (2) mutes even when Ghost Mode is off
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendWithoutSound = 2
            }
        )
        let alwaysMuteResult = ayuApplyGhostOutgoingAttributes(
            [],
            accountPeerId: account,
            peerId: self.userPeerId,
            currentGlobalTime: now
        )
        XCTAssertEqual(
            (alwaysMuteResult.first(where: { $0 is NotificationInfoMessageAttribute }) as? NotificationInfoMessageAttribute)?.flags,
            [.muted]
        )
    }

    // MARK: - Read Receipts (Legacy & Lean SyncCore)

    func testDefaultConfigPeerReadPushSendsReadHistory() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(AyuConfiguration())
        self.launchWithUnreadUserChat(top: 2)
        self.readUserLocally(2)
        self.server.always("messages.readHistory", { _ in self.affectedMessagesAnswer() })

        self.track(managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start())
        self.fixture.eventually { self.readSlot(self.userPeerId) == nil }

        XCTAssertEqual(self.requestCount("messages.readHistory"), 1)
    }

    func testGhostReadSuppressionSettlesCleanlyAndSupportsOneShotBypass() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendReadMessages = false
            }
        )
        self.launchWithUnreadUserChat(top: 3)
        self.readUserLocally(2)
        self.server.always("messages.readHistory", { _ in self.affectedMessagesAnswer() })

        self.track(managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start())
        self.fixture.eventually { self.readSlot(self.userPeerId) == nil }

        // Local unread count cleared (Desktop parity), zero network readHistory sent, slot settled!
        XCTAssertEqual(self.requestCount("messages.readHistory"), 0)
        if case let .idBased(maxIncomingReadId, _, _, count, _)? = self.cloudReadState(self.userPeerId) {
            XCTAssertEqual(maxIncomingReadId, 2)
            XCTAssertEqual(count, 1)
        } else {
            XCTFail("missing cloud read state")
        }

        // Explicit one-shot bypass sends exactly one readHistory for this dialog
        AyuGhostRuntime.allowReadOnce(
            accountUserId: ayuAccountUserId(StateSyncFixture.accountPeerId),
            dialogId: ayuDialogId(self.userPeerId)
        )
        self.readUserLocally(3)
        self.fixture.eventually {
            self.readSlot(self.userPeerId) == nil && self.requestCount("messages.readHistory") == 1
        }
        XCTAssertEqual(self.requestCount("messages.readHistory"), 1)
    }

    func testGhostReadSuppressionStillSendsMarkDialogUnread() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendReadMessages = false
            }
        )
        self.launchWithUnreadUserChat(top: 2)
        self.readUserLocally(2)
        self.fixture.transaction { transaction -> Void in
            transaction.applyMarkUnread(peerId: self.userPeerId, namespace: Namespaces.Message.Cloud, value: true, interactive: true)
        }
        self.server.always("messages.readHistory", { _ in self.affectedMessagesAnswer() })
        self.server.always("messages.markDialogUnread", { _ in .result(Api.Bool.boolTrue) })

        self.track(managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start())
        self.fixture.eventually {
            self.readSlot(self.userPeerId) == nil && self.requestCount("messages.markDialogUnread") == 1
        }

        XCTAssertEqual(self.requestCount("messages.readHistory"), 0)
        XCTAssertEqual(self.requestCount("messages.markDialogUnread"), 1)
    }

    func testGhostThreadReadSuppressionSettlesPendingThreadReads() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendReadMessages = false
            }
        )
        self.launchIdle()
        let channel = self.seedChannel(self.channelId, pts: 10, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            addPendingThreadRead(transaction: transaction, peerId: channel, threadId: 5, maxId: 20)
        }
        self.server.always("messages.readDiscussion", { _ in .result(Api.Bool.boolTrue) })

        self.track(managedThreadReadPushes(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager).start())
        self.fixture.eventually { self.pendingThreadReads().isEmpty }

        XCTAssertEqual(self.requestCount("messages.readDiscussion"), 0)
    }

    func testGhostConsumeMessageContentsSuppressesNormalAndPassesThroughTtl() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendReadMessages = false
            }
        )
        self.launchIdle()
        self.seedUserChat(self.userId)
        self.fixture.storeMessage(
            peerId: self.userPeerId,
            id: 10,
            timestamp: self.baseDate + 10,
            authorId: self.userPeerId,
            text: "normal voice"
        )
        let normalId = self.messageId(self.userPeerId, 10)
        let ttlId = self.messageId(self.userPeerId, 11)
        let viewOncePhoto = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 11),
            representations: [],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([
                StoreMessage(
                    id: ttlId,
                    customStableId: nil,
                    globallyUniqueId: nil,
                    groupingKey: nil,
                    threadId: nil,
                    timestamp: self.baseDate + 11,
                    flags: [.Incoming],
                    tags: [],
                    globalTags: [],
                    localTags: [],
                    forwardInfo: nil,
                    authorId: self.userPeerId,
                    text: "",
                    attributes: [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)],
                    media: [viewOncePhoto]
                )
            ], location: .UpperHistoryBlock)
            addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: [normalId])
        }
        self.server.always("messages.readMessageContents", { _ in self.affectedMessagesAnswer() })

        self.track(managedSynchronizeConsumeMessageContentOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager).start())
        self.fixture.eventually { self.queuedOperationCount(OperationLogTags.SynchronizeConsumeMessageContents) == 0 }
        XCTAssertEqual(self.requestCount("messages.readMessageContents"), 0)

        // TTL media passes through even when sendReadMessages == false
        self.fixture.transaction { transaction -> Void in
            addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: [ttlId])
        }
        self.fixture.eventually {
            self.queuedOperationCount(OperationLogTags.SynchronizeConsumeMessageContents) == 0
                && self.requestCount("messages.readMessageContents") == 1
        }
        XCTAssertEqual(self.requestCount("messages.readMessageContents"), 1)
    }

    // MARK: - Stories Read Suppression

    func testGhostStoriesReadSuppressionSettlesOutbox() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendReadStories = false
            }
        )
        self.launchIdle()
        self.seedUserChat(self.userId)
        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizeViewStoriesOperation(peerId: self.userPeerId, storyId: 42, transaction: transaction)
        }
        self.server.always("stories.readStories", { _ in .result([Int32(42)]) })

        self.track(managedSynchronizeViewStoriesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager).start())
        self.fixture.eventually { self.queuedOperationCount(OperationLogTags.SynchronizeViewStories) == 0 }

        XCTAssertEqual(self.requestCount("stories.readStories"), 0)
    }

    // MARK: - Typing / Upload Progress Suppression

    func testGhostTypingSuppressionBlocksSetTyping() {
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeGhostConfiguration { ghost in
                ghost.sendUploadProgress = false
            }
        )
        self.launchIdle()
        self.seedUserChat(self.userId)
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerPresencesInternal(
                presences: [self.userPeerId: TelegramUserPresence(status: .recently(isHidden: false), lastActivity: 0)],
                merge: { _, updated in updated }
            )
        }
        self.server.always("messages.setTyping", { _ in .result(Api.Bool.boolTrue) })

        let space = PeerActivitySpace(peerId: self.userPeerId, category: .global)
        let record = PeerInputActivityRecord(activity: .typingText, updateId: 1)
        let activities = Promise<[PeerActivitySpace: [(PeerId, PeerInputActivityRecord)]]>([space: [(self.userPeerId, record)]])

        self.track(managedLocalTypingActivities(activities: activities.get(), postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId).start())
        Thread.sleep(forTimeInterval: 0.25)
        XCTAssertEqual(self.requestCount("messages.setTyping"), 0)

        // Turning sendUploadProgress back on allows messages.setTyping to be sent
        AyuGhostRuntime.setOverrideConfigurationForTesting(AyuConfiguration())
        let record2 = PeerInputActivityRecord(activity: .typingText, updateId: 2)
        activities.set(.single([space: [(self.userPeerId, record2)]]))
        XCTAssertTrue(self.server.waitForRequest("messages.setTyping", count: 1))
    }

    // MARK: - Online Presence & Live Toggle

    func testGhostOnlinePresenceSuppressionAndLiveToggleSendsOffline() {
        let notificationCenter = NotificationCenter()
        let onlinePromise = ValuePromise<Bool>(false)
        let onlinePayload = Api.functions.account.updateStatus(offline: .boolFalse).1.makeData()
        let offlinePayload = Api.functions.account.updateStatus(offline: .boolTrue).1.makeData()

        self.server.always("account.updateStatus", { _ in .result(Api.Bool.boolTrue) })

        // Start in default mode: becoming online sends offline: false
        AyuGhostRuntime.setOverrideConfigurationForTesting(AyuConfiguration())
        self.activePresenceManager = AccountPresenceManager(
            accountPeerId: StateSyncFixture.accountPeerId,
            shouldKeepOnlinePresence: onlinePromise.get(),
            network: self.network,
            notificationCenter: notificationCenter
        )
        onlinePromise.set(true)
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus", count: 1))
        XCTAssertEqual(self.server.requests.first(where: { $0.name == "account.updateStatus" })?.payload, onlinePayload)

        // Toggle Ghost Mode ON while app is active: immediately sends offline: true
        AyuGhostRuntime.setOverrideConfigurationForTesting(self.makeFullGhostConfiguration())
        notificationCenter.post(name: AyuSettingsManager.didChangeNotification, object: nil)
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus", count: 2))
        let statusRequests = self.server.requests.filter { $0.name == "account.updateStatus" }
        XCTAssertEqual(statusRequests.last?.payload, offlinePayload)

        // While already in Ghost Mode, starting fresh and becoming active sends zero updateStatus requests
        self.activePresenceManager = nil
        let silentOnline = ValuePromise<Bool>(false)
        self.activePresenceManager = AccountPresenceManager(
            accountPeerId: StateSyncFixture.accountPeerId,
            shouldKeepOnlinePresence: silentOnline.get(),
            network: self.network,
            notificationCenter: notificationCenter
        )
        silentOnline.set(true)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(self.requestCount("account.updateStatus"), 2)
    }

    // MARK: - Mark Read After Action & Offline Packet Scheduler

    func testMarkReadAfterActionAndDebouncedOfflineScheduler() {
        let scheduler = AyuOfflinePacketScheduler(debounceInterval: 0.05, maxRetries: 2, retryBaseDelay: 0.02)
        self.activeOfflineScheduler = scheduler

        self.launchWithUnreadUserChat(top: 4)
        self.server.always("messages.readHistory", { _ in self.affectedMessagesAnswer() })
        self.server.on("account.updateStatus", .error(code: 500, text: "INTERNAL"))
        self.server.on("account.updateStatus", .result(Api.Bool.boolTrue))

        // Default config: no-op
        AyuGhostRuntime.setOverrideConfigurationForTesting(AyuConfiguration())
        let _ = self.fixture.wait(
            ayuMarkReadAfterActionSignal(
                postbox: self.fixture.postbox,
                network: self.network,
                accountPeerId: StateSyncFixture.accountPeerId,
                peerId: self.userPeerId,
                stateManager: self.stateManager,
                offlineScheduler: scheduler
            )
            |> then(Signal<Void, NoError>.single(Void()))
        )
        XCTAssertEqual(self.requestCount("messages.readHistory"), 0)
        XCTAssertEqual(self.requestCount("account.updateStatus"), 0)

        // Ghost active with markReadAfterAction + sendOfflinePacketAfterOnline:
        // sends direct readHistory AND triggers debounced offline packet (with transient retry!)
        AyuGhostRuntime.setOverrideConfigurationForTesting(
            self.makeFullGhostConfiguration(markReadAfterAction: true)
        )
        let _ = self.fixture.wait(
            ayuMarkReadAfterActionSignal(
                postbox: self.fixture.postbox,
                network: self.network,
                accountPeerId: StateSyncFixture.accountPeerId,
                peerId: self.userPeerId,
                stateManager: self.stateManager,
                offlineScheduler: scheduler
            )
            |> then(Signal<Void, NoError>.single(Void()))
        )
        XCTAssertEqual(self.requestCount("messages.readHistory"), 1)
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus", count: 2, timeout: 3.0))

        // Verify FLOOD_WAIT parser
        XCTAssertEqual(
            AyuOfflinePacketScheduler.parseFloodWaitDelay(MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_15")),
            16.0
        )
        XCTAssertNil(
            AyuOfflinePacketScheduler.parseFloodWaitDelay(MTRpcError(errorCode: 400, errorDescription: "AUTH_KEY_UNREGISTERED"))
        )
    }
}
