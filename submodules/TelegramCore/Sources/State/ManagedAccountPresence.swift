import AyuCore
import AyuSettings
import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import MtProtoKit

private typealias SignalKitTimer = SwiftSignalKit.Timer


private final class AccountPresenceManagerImpl {
    private let queue: Queue
    private let network: Network
    private let accountPeerId: PeerId
    private let notificationCenter: NotificationCenter
    let isPerformingUpdate = ValuePromise<Bool>(false, ignoreRepeated: true)
    
    private var shouldKeepOnlinePresenceDisposable: Disposable?
    private let currentRequestDisposable = MetaDisposable()
    private var onlineTimer: SignalKitTimer?
    private var ayuSettingsObserver: NSObjectProtocol?
    
    private var wasOnline: Bool = false
    private var sentOnlineToServer: Bool = false
    private var lastShouldSendOnlinePackets: Bool
    private var lastShouldSendOfflineAfterOnline: Bool
    
    init(queue: Queue, accountPeerId: PeerId, shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network, notificationCenter: NotificationCenter) {
        self.queue = queue
        self.network = network
        self.accountPeerId = accountPeerId
        self.notificationCenter = notificationCenter
        
        let accountUserId = ayuAccountUserId(accountPeerId)
        self.lastShouldSendOnlinePackets = AyuGhostRuntime.shouldSendOnlinePackets(accountUserId: accountUserId)
        self.lastShouldSendOfflineAfterOnline = AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: accountUserId)
        
        self.shouldKeepOnlinePresenceDisposable = (shouldKeepOnlinePresence
        |> distinctUntilChanged
        |> deliverOn(self.queue)).start(next: { [weak self] value in
            guard let `self` = self else {
                return
            }
            if self.wasOnline != value {
                self.wasOnline = value
                self.updatePresence(value)
            }
        })
        
        let observerQueue = self.queue
        self.ayuSettingsObserver = notificationCenter.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            observerQueue.async {
                self?.handleAyuSettingsDidChange()
            }
        }
    }
    
    deinit {
        assert(self.queue.isCurrent())
        if let observer = self.ayuSettingsObserver {
            self.notificationCenter.removeObserver(observer)
        }
        self.shouldKeepOnlinePresenceDisposable?.dispose()
        self.currentRequestDisposable.dispose()
        self.onlineTimer?.invalidate()
        AyuOfflinePacketScheduler.shared.cancel(accountPeerId: self.accountPeerId)
    }
    
    private func handleAyuSettingsDidChange() {
        assert(self.queue.isCurrent())
        let accountUserId = ayuAccountUserId(self.accountPeerId)
        let shouldSendOnline = AyuGhostRuntime.shouldSendOnlinePackets(accountUserId: accountUserId)
        let shouldSendOfflineAfterOnline = AyuGhostRuntime.shouldSendOfflinePacketAfterOnline(accountUserId: accountUserId)
        let previousShouldSendOnline = self.lastShouldSendOnlinePackets
        let previousShouldSendOfflineAfterOnline = self.lastShouldSendOfflineAfterOnline
        self.lastShouldSendOnlinePackets = shouldSendOnline
        self.lastShouldSendOfflineAfterOnline = shouldSendOfflineAfterOnline
        
        if !shouldSendOnline {
            self.onlineTimer?.invalidate()
            self.onlineTimer = nil
            let turnedOnlineOff = previousShouldSendOnline && !shouldSendOnline
            let turnedOfflineAfterOnlineOn = !previousShouldSendOfflineAfterOnline && shouldSendOfflineAfterOnline
            if (turnedOnlineOff || turnedOfflineAfterOnlineOn || self.sentOnlineToServer) && (self.wasOnline || self.sentOnlineToServer || shouldSendOfflineAfterOnline) {
                AyuOfflinePacketScheduler.shared.cancel(accountPeerId: self.accountPeerId)
                self.sentOnlineToServer = false
                self.sendStatus(offline: true)
            }
        } else {
            if !shouldSendOfflineAfterOnline {
                AyuOfflinePacketScheduler.shared.cancel(accountPeerId: self.accountPeerId)
            }
            if self.wasOnline && self.onlineTimer == nil {
                self.updatePresence(true)
            }
        }
    }
    
    private func updatePresence(_ isOnline: Bool) {
        if isOnline {
            let accountUserId = ayuAccountUserId(self.accountPeerId)
            if !AyuGhostRuntime.shouldSendOnlinePackets(accountUserId: accountUserId) {
                self.onlineTimer?.invalidate()
                self.onlineTimer = nil
                if self.sentOnlineToServer {
                    self.sentOnlineToServer = false
                    self.sendStatus(offline: true)
                }
                return
            }
            self.onlineTimer?.invalidate()
            let timer = SignalKitTimer(timeout: 30.0, repeat: false, completion: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.updatePresence(true)
            }, queue: self.queue)
            self.onlineTimer = timer
            timer.start()
            self.sentOnlineToServer = true
            self.sendStatus(offline: false)
        } else {
            self.onlineTimer?.invalidate()
            self.onlineTimer = nil
            self.sentOnlineToServer = false
            self.sendStatus(offline: true)
        }
    }
    
    private func sendStatus(offline: Bool) {
        let request: Signal<Api.Bool, MTRpcError> = self.network.request(Api.functions.account.updateStatus(offline: offline ? .boolTrue : .boolFalse))
        self.isPerformingUpdate.set(true)
        self.currentRequestDisposable.set((request
        |> `catch` { _ -> Signal<Api.Bool, NoError> in
            return .single(.boolFalse)
        }
        |> deliverOn(self.queue)).start(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.isPerformingUpdate.set(false)
        }))
    }
}

final class AccountPresenceManager {
    private let queue = Queue()
    private let impl: QueueLocalObject<AccountPresenceManagerImpl>
    
    init(accountPeerId: PeerId, shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network, notificationCenter: NotificationCenter = .default) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: self.queue, generate: {
            return AccountPresenceManagerImpl(queue: queue, accountPeerId: accountPeerId, shouldKeepOnlinePresence: shouldKeepOnlinePresence, network: network, notificationCenter: notificationCenter)
        })
    }
    
    func isPerformingUpdate() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.isPerformingUpdate.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
}
