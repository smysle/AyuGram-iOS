import AyuCore
import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
internal import TelegramApi

private typealias SignalKitTimer = SwiftSignalKit.Timer

/// Canonical stringified bare account user ID consumed by `AyuGhostPolicy` / `AyuGhostRuntime`.
func ayuAccountUserId(_ peerId: PeerId) -> String {
    return String(peerId.id._internalGetInt64Value())
}

/// Canonical Desktop-aligned `dialogId` for a Postbox `PeerId`:
/// - `CloudUser` -> `+bare`
/// - `CloudGroup` / `CloudChannel` -> `-bare` (never Bot API `-100` prefix)
/// - `SecretChat` -> `bare`
func ayuDialogId(_ peerId: PeerId) -> Int64 {
    let bare = peerId.id._internalGetInt64Value()
    switch peerId.namespace {
    case Namespaces.Peer.CloudUser:
        return AyuDialogId.user(bare).dialogId
    case Namespaces.Peer.CloudGroup:
        return AyuDialogId.basicGroup(bare).dialogId
    case Namespaces.Peer.CloudChannel:
        return AyuDialogId.channel(bare).dialogId
    case Namespaces.Peer.SecretChat:
        return bare
    default:
        return bare
    }
}

/// Whether `messages/channels.readMessageContents` must pass through even when `sendReadMessages == false`.
/// Mirrors AyuGram Desktop `apiwrap.cpp:1516`: TTL / view-once / self-destructing media still sends
/// content consumption receipts while regular voice/video notes are suppressed (and chat-level 24h+
/// auto-delete timers are NOT treated as media TTL timers).
func ayuMessageAllowsReadContentsPassthrough(_ message: Message) -> Bool {
    return message.containsSecretMedia || message.hasMediaViewTimer
}

/// Applies Ghost Mode outgoing attribute overrides (`sendWithoutSound`, `useScheduledMessages`)
/// to a message's requested attributes. Returns `attributes` unchanged under default configuration.
func ayuApplyGhostOutgoingAttributes(
    _ attributes: [MessageAttribute],
    accountPeerId: PeerId,
    peerId: PeerId,
    currentGlobalTime: Int32
) -> [MessageAttribute] {
    let accountUserId = ayuAccountUserId(accountPeerId)
    let dialogId = ayuDialogId(peerId)
    var updated = attributes

    if AyuGhostRuntime.shouldSendWithoutSound(accountUserId: accountUserId, dialogId: dialogId) {
        if !updated.contains(where: { $0 is NotificationInfoMessageAttribute }) {
            updated.append(NotificationInfoMessageAttribute(flags: [.muted]))
        }
    }

    if peerId.namespace != Namespaces.Peer.SecretChat,
       AyuGhostRuntime.isUseScheduledMessages(accountUserId: accountUserId, dialogId: dialogId),
       !updated.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute || $0 is OutgoingQuickReplyMessageAttribute }) {
        let scheduleTime = currentGlobalTime + AyuGhostPolicy.scheduleDelaySeconds()
        updated.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleTime, repeatPeriod: nil))
    }

    return updated
}

/// Per-account thread-safe debounced scheduler sending `account.updateStatus(offline: .boolTrue)`
/// after actions that mark the user online (matching AyuGram Desktop `AyuWorker`, `kOfflineDelay = 3000 ms`).
final class AyuOfflinePacketScheduler {
    static let shared = AyuOfflinePacketScheduler()

    static let defaultDebounceInterval: Double = 3.0
    static let defaultMaxRetries: Int = 3
    static let defaultRetryBaseDelay: Double = 1.0
    static let maxRetryDelay: Double = 60.0

    private final class AccountEntry {
        var generation: UInt64 = 0
        var debounceTimer: SignalKitTimer?
        var retryTimer: SignalKitTimer?
        let requestDisposable = MetaDisposable()

        func invalidateTimersAndRequest() {
            self.debounceTimer?.invalidate()
            self.debounceTimer = nil
            self.retryTimer?.invalidate()
            self.retryTimer = nil
            self.requestDisposable.set(nil)
        }

        deinit {
            self.invalidateTimersAndRequest()
        }
    }

    private let queue = Queue()
    private let debounceInterval: Double
    private let maxRetries: Int
    private let retryBaseDelay: Double
    private var entries: [PeerId: AccountEntry] = [:]

    init(
        debounceInterval: Double = AyuOfflinePacketScheduler.defaultDebounceInterval,
        maxRetries: Int = AyuOfflinePacketScheduler.defaultMaxRetries,
        retryBaseDelay: Double = AyuOfflinePacketScheduler.defaultRetryBaseDelay
    ) {
        self.debounceInterval = debounceInterval
        self.maxRetries = maxRetries
        self.retryBaseDelay = retryBaseDelay
    }

    /// Schedules a debounced `account.updateStatus(offline: .boolTrue)` packet if
    /// `AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId:)` is enabled.
    func scheduleOfflineIfNeeded(accountPeerId: PeerId, network: Network) {
        let accountUserId = ayuAccountUserId(accountPeerId)
        guard AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: accountUserId) else {
            return
        }

        self.queue.async { [weak self, weak network] in
            guard let strongSelf = self, let network = network else {
                return
            }
            guard AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: accountUserId) else {
                strongSelf.cancelOnQueue(accountPeerId: accountPeerId)
                return
            }

            let entry: AccountEntry
            if let existing = strongSelf.entries[accountPeerId] {
                entry = existing
            } else {
                entry = AccountEntry()
                strongSelf.entries[accountPeerId] = entry
            }

            entry.generation &+= 1
            let generation = entry.generation
            entry.invalidateTimersAndRequest()

            let timer = SignalKitTimer(
                timeout: strongSelf.debounceInterval,
                repeat: false,
                completion: { [weak strongSelf, weak network] in
                    guard let strongSelf = strongSelf, let network = network else {
                        return
                    }
                    strongSelf.fireDebouncedOnQueue(
                        accountPeerId: accountPeerId,
                        accountUserId: accountUserId,
                        network: network,
                        generation: generation
                    )
                },
                queue: strongSelf.queue
            )
            entry.debounceTimer = timer
            timer.start()
        }
    }

    func cancel(accountPeerId: PeerId) {
        self.queue.async { [weak self] in
            self?.cancelOnQueue(accountPeerId: accountPeerId)
        }
    }

    func cancelAll() {
        self.queue.async { [weak self] in
            guard let strongSelf = self else {
                return
            }
            for (_, entry) in strongSelf.entries {
                entry.generation &+= 1
                entry.invalidateTimersAndRequest()
            }
            strongSelf.entries.removeAll()
        }
    }

    private func cancelOnQueue(accountPeerId: PeerId) {
        assert(self.queue.isCurrent())
        if let entry = self.entries.removeValue(forKey: accountPeerId) {
            entry.generation &+= 1
            entry.invalidateTimersAndRequest()
        }
    }

    private func fireDebouncedOnQueue(
        accountPeerId: PeerId,
        accountUserId: String,
        network: Network,
        generation: UInt64
    ) {
        assert(self.queue.isCurrent())
        guard let entry = self.entries[accountPeerId], entry.generation == generation else {
            return
        }
        entry.debounceTimer = nil
        guard AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: accountUserId) else {
            self.cancelOnQueue(accountPeerId: accountPeerId)
            return
        }
        self.sendOfflineAttemptOnQueue(
            accountPeerId: accountPeerId,
            accountUserId: accountUserId,
            network: network,
            generation: generation,
            attempt: 0
        )
    }

    private func sendOfflineAttemptOnQueue(
        accountPeerId: PeerId,
        accountUserId: String,
        network: Network,
        generation: UInt64,
        attempt: Int
    ) {
        assert(self.queue.isCurrent())
        guard let entry = self.entries[accountPeerId], entry.generation == generation else {
            return
        }
        entry.retryTimer = nil
        guard AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: accountUserId) else {
            self.cancelOnQueue(accountPeerId: accountPeerId)
            return
        }

        let request = network.request(Api.functions.account.updateStatus(offline: .boolTrue))
        |> deliverOn(self.queue)

        entry.requestDisposable.set(request.start(
            next: { [weak self] _ in
                guard let strongSelf = self else {
                    return
                }
                if let current = strongSelf.entries[accountPeerId], current.generation == generation {
                    strongSelf.entries.removeValue(forKey: accountPeerId)
                }
            },
            error: { [weak self, weak network] error in
                guard let strongSelf = self else {
                    return
                }
                guard let current = strongSelf.entries[accountPeerId], current.generation == generation else {
                    return
                }
                guard let network = network,
                      attempt < strongSelf.maxRetries,
                      !historyFillRequestErrorIsDefinite(error),
                      AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: accountUserId) else {
                    strongSelf.entries.removeValue(forKey: accountPeerId)
                    return
                }

                let delay = strongSelf.retryDelay(for: error, attempt: attempt)
                let nextAttempt = attempt + 1
                let retryTimer = SignalKitTimer(
                    timeout: delay,
                    repeat: false,
                    completion: { [weak strongSelf, weak network] in
                        guard let strongSelf = strongSelf, let network = network else {
                            return
                        }
                        strongSelf.sendOfflineAttemptOnQueue(
                            accountPeerId: accountPeerId,
                            accountUserId: accountUserId,
                            network: network,
                            generation: generation,
                            attempt: nextAttempt
                        )
                    },
                    queue: strongSelf.queue
                )
                current.retryTimer = retryTimer
                retryTimer.start()
            }
        ))
    }

    private func retryDelay(for error: MTRpcError, attempt: Int) -> Double {
        let shift = min(attempt, 5)
        let exponential = min(self.retryBaseDelay * Double(1 << shift), Self.maxRetryDelay)
        if let floodWait = Self.parseFloodWaitDelay(error) {
            return min(max(exponential, floodWait), Self.maxRetryDelay)
        }
        return exponential
    }

    static func parseFloodWaitDelay(_ error: MTRpcError) -> Double? {
        let description = error.errorDescription ?? ""
        guard description.hasPrefix("FLOOD_") else {
            return nil
        }
        guard let separator = description.lastIndex(of: "_") else {
            return nil
        }
        let suffix = description[description.index(after: separator)...]
        guard let seconds = Int(suffix), seconds > 0 else {
            return nil
        }
        return Double(seconds) + 1.0
    }
}

/// Returns whether `ayuPerformMarkReadAfterAction` should execute for `(accountPeerId, peerId)`.
func ayuShouldPerformMarkReadAfterAction(accountPeerId: PeerId, peerId: PeerId) -> Bool {
    guard peerId.namespace == Namespaces.Peer.CloudUser
        || peerId.namespace == Namespaces.Peer.CloudGroup
        || peerId.namespace == Namespaces.Peer.CloudChannel else {
        return false
    }
    return AyuGhostRuntime.shouldMarkReadAfterAction(
        accountUserId: ayuAccountUserId(accountPeerId),
        dialogId: ayuDialogId(peerId)
    )
}

/// Signal that directly sends `channels.readHistory` / `messages.readHistory` for `peerId`
/// when `AyuGhostRuntime.shouldMarkReadAfterAction(accountUserId:dialogId:)` is true,
/// then triggers `offlineScheduler.scheduleOfflineIfNeeded`.
func ayuMarkReadAfterActionSignal(
    postbox: Postbox,
    network: Network,
    accountPeerId: PeerId,
    peerId: PeerId,
    stateManager: AccountStateManager? = nil,
    offlineScheduler: AyuOfflinePacketScheduler = .shared
) -> Signal<Void, NoError> {
    guard ayuShouldPerformMarkReadAfterAction(accountPeerId: accountPeerId, peerId: peerId) else {
        return .complete()
    }

    return postbox.transaction { transaction -> (Api.InputPeer, Int32)? in
        guard let peer = transaction.getPeer(peerId),
              peerKeepsReadState(peer),
              let inputPeer = apiInputPeer(peer) else {
            return nil
        }
        var maxId = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud)?.id.id ?? 0
        if let states = transaction.getPeerReadStates(peerId) {
            for (namespace, state) in states where namespace == Namespaces.Message.Cloud {
                if case let .idBased(maxIncomingReadId, _, maxKnownId, _, _) = state, maxKnownId < Int32.max - 1 {
                    maxId = max(maxId, max(maxKnownId, maxIncomingReadId))
                }
            }
        }
        guard maxId > 0 else {
            return nil
        }
        return (inputPeer, maxId)
    }
    |> mapToSignal { [weak stateManager, weak network] target -> Signal<Void, NoError> in
        guard let (inputPeer, maxId) = target, let network = network else {
            return .complete()
        }
        let readSignal: Signal<Void, NoError>
        switch inputPeer {
        case let .inputPeerChannel(inputPeerChannelData):
            let inputChannel = Api.InputChannel.inputChannel(
                .init(channelId: inputPeerChannelData.channelId, accessHash: inputPeerChannelData.accessHash)
            )
            readSignal = network.request(Api.functions.channels.readHistory(channel: inputChannel, maxId: maxId))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.Bool?, NoError> in
                return .single(nil)
            }
            |> mapToSignal { [weak network] result -> Signal<Void, NoError> in
                if result != nil, let network = network {
                    offlineScheduler.scheduleOfflineIfNeeded(accountPeerId: accountPeerId, network: network)
                }
                return .complete()
            }
        default:
            readSignal = network.request(Api.functions.messages.readHistory(peer: inputPeer, maxId: maxId))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.AffectedMessages?, NoError> in
                return .single(nil)
            }
            |> mapToSignal { [weak stateManager, weak network] result -> Signal<Void, NoError> in
                if let result = result {
                    switch result {
                    case let .affectedMessages(affectedMessagesData):
                        stateManager?.addUpdateGroups([.updatePts(pts: affectedMessagesData.pts, ptsCount: affectedMessagesData.ptsCount)])
                    }
                    if let network = network {
                        offlineScheduler.scheduleOfflineIfNeeded(accountPeerId: accountPeerId, network: network)
                    }
                }
                return .complete()
            }
        }
        return readSignal
    }
}

/// Starts `ayuMarkReadAfterActionSignal` when `shouldMarkReadAfterAction` is true and returns
/// its `Disposable` so callers can cancel it on teardown; returns `EmptyDisposable` immediately
/// with zero Postbox/network overhead otherwise.
@discardableResult
func ayuPerformMarkReadAfterAction(
    postbox: Postbox,
    network: Network,
    accountPeerId: PeerId,
    peerId: PeerId,
    stateManager: AccountStateManager? = nil,
    offlineScheduler: AyuOfflinePacketScheduler = .shared,
    onDisposed: (() -> Void)? = nil
) -> Disposable {
    guard ayuShouldPerformMarkReadAfterAction(accountPeerId: accountPeerId, peerId: peerId) else {
        onDisposed?()
        return EmptyDisposable
    }
    var signal = ayuMarkReadAfterActionSignal(
        postbox: postbox,
        network: network,
        accountPeerId: accountPeerId,
        peerId: peerId,
        stateManager: stateManager,
        offlineScheduler: offlineScheduler
    )
    if let onDisposed = onDisposed {
        signal = signal |> afterDisposed {
            onDisposed()
        }
    }
    return signal.start()
}
