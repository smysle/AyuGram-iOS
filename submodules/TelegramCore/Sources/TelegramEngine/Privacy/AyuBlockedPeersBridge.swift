import AyuCore
import AyuSettings
import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

// MARK: - Blocked Peers Cache Helpers

/// Converts a `CloudUser` `PeerId` into its positive Desktop-aligned `AyuDialogId` value.
/// Returns `nil` for non-user namespaces (groups, channels, secret chats).
func ayuBlockedPeerDialogId(_ peerId: PeerId) -> Int64? {
    guard peerId.namespace == Namespaces.Peer.CloudUser else {
        return nil
    }
    return AyuDialogId.user(peerId.id._internalGetInt64Value()).dialogId
}

/// Applies an incremental blocked/unblocked change for a single `CloudUser` peer into `AyuBlockedPeersCache`.
func ayuUpdateBlockedPeerCache(
    accountPeerId: PeerId,
    peerId: PeerId,
    isBlocked: Bool,
    cache: AyuBlockedPeersCache = .shared
) {
    guard let accountUserId = ayuBlockedPeerDialogId(accountPeerId),
          let peerDialogId = ayuBlockedPeerDialogId(peerId) else {
        return
    }
    cache.setBlocked(isBlocked, peerDialogId: peerDialogId, forAccountUserId: accountUserId)
}

/// Replaces the cached blocked user IDs for `accountPeerId` from a complete set of `PeerId`s.
func ayuReplaceBlockedPeersCache(
    accountPeerId: PeerId,
    peerIds: Set<PeerId>,
    cache: AyuBlockedPeersCache = .shared
) {
    guard let accountUserId = ayuBlockedPeerDialogId(accountPeerId) else {
        return
    }
    var blockedUserIds = Set<Int64>()
    blockedUserIds.reserveCapacity(peerIds.count)
    for peerId in peerIds {
        if let dialogId = ayuBlockedPeerDialogId(peerId) {
            blockedUserIds.insert(dialogId)
        }
    }
    cache.replaceBlockedUserIds(blockedUserIds, forAccountUserId: accountUserId)
}

// MARK: - Account-Lifecycle Blocked Peers Sync

private func ayuIsRunningUnderXCTest() -> Bool {
    let env = ProcessInfo.processInfo.environment
    return env["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil
}

private final class AyuBlockedPeersSyncController {
    private static let pageLimit: Int32 = 200
    private static let maxPages: Int = 5

    private let queue = Queue(name: "AyuBlockedPeersSync")
    private weak var network: Network?
    private let accountUserId: Int64
    private let cache: AyuBlockedPeersCache
    private let settingsManager: AyuSettingsManager
    private let notificationCenter: NotificationCenter
    private let requestDisposable = MetaDisposable()
    private let observerToken = Atomic<NSObjectProtocol?>(value: nil)

    private var hasSyncedOnce: Bool = false
    private var isSyncing: Bool = false
    private var isDisposed: Bool = false

    init(
        network: Network,
        accountUserId: Int64,
        cache: AyuBlockedPeersCache,
        settingsManager: AyuSettingsManager,
        notificationCenter: NotificationCenter
    ) {
        self.network = network
        self.accountUserId = accountUserId
        self.cache = cache
        self.settingsManager = settingsManager
        self.notificationCenter = notificationCenter
    }

    func start() {
        let token = self.notificationCenter.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let strongSelf = self else {
                return
            }
            strongSelf.queue.async { [weak strongSelf] in
                strongSelf?.triggerSyncIfNeededOnQueue()
            }
        }
        let _ = self.observerToken.swap(token)

        self.queue.async { [weak self] in
            self?.triggerSyncIfNeededOnQueue()
        }
    }

    func dispose() {
        if let token = self.observerToken.swap(nil) {
            self.notificationCenter.removeObserver(token)
        }
        self.requestDisposable.dispose()
        self.queue.async { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.isDisposed = true
            strongSelf.isSyncing = false
            strongSelf.requestDisposable.set(nil)
        }
    }

    deinit {
        if let token = self.observerToken.swap(nil) {
            self.notificationCenter.removeObserver(token)
        }
        self.requestDisposable.dispose()
    }

    private static func shouldSync(_ configuration: AyuConfiguration) -> Bool {
        return configuration.filtersEnabled
            && (configuration.hideFromBlocked || configuration.hideRepliesToBlocked)
    }

    private func triggerSyncIfNeededOnQueue() {
        assert(self.queue.isCurrent())
        guard !self.isDisposed, !self.hasSyncedOnce, !self.isSyncing else {
            return
        }
        guard Self.shouldSync(self.settingsManager.currentConfiguration) else {
            return
        }
        guard let network = self.network else {
            return
        }
        self.isSyncing = true
        self.fetchPageOnQueue(network: network, offset: 0, pageIndex: 0, accumulated: Set<Int64>())
    }

    private func fetchPageOnQueue(
        network: Network,
        offset: Int32,
        pageIndex: Int,
        accumulated: Set<Int64>
    ) {
        assert(self.queue.isCurrent())
        guard !self.isDisposed else {
            self.isSyncing = false
            return
        }

        let signal = network.request(
            Api.functions.contacts.getBlocked(flags: 0, offset: offset, limit: Self.pageLimit)
        )
        |> deliverOn(self.queue)

        self.requestDisposable.set(signal.start(
            next: { [weak self] result in
                guard let strongSelf = self, !strongSelf.isDisposed else {
                    return
                }
                let blocked: [Api.PeerBlocked]
                let totalCount: Int
                let isSlice: Bool
                switch result {
                case let .blocked(data):
                    blocked = data.blocked
                    totalCount = Int(offset) + blocked.count
                    isSlice = false
                case let .blockedSlice(data):
                    blocked = data.blocked
                    totalCount = max(0, Int(data.count))
                    isSlice = true
                }

                var updated = accumulated
                for entry in blocked {
                    switch entry {
                    case let .peerBlocked(data):
                        if let dialogId = ayuBlockedPeerDialogId(data.peerId.peerId) {
                            updated.insert(dialogId)
                        }
                    }
                }

                let nextOffset = Int32(clamping: Int64(offset) + Int64(blocked.count))
                let nextPageIndex = pageIndex + 1
                let hasMore = isSlice
                    && !blocked.isEmpty
                    && Int(nextOffset) < totalCount
                    && nextPageIndex < Self.maxPages

                if hasMore, let activeNetwork = strongSelf.network {
                    strongSelf.fetchPageOnQueue(
                        network: activeNetwork,
                        offset: nextOffset,
                        pageIndex: nextPageIndex,
                        accumulated: updated
                    )
                } else {
                    strongSelf.isSyncing = false
                    strongSelf.hasSyncedOnce = true
                    strongSelf.cache.replaceBlockedUserIds(
                        updated,
                        forAccountUserId: strongSelf.accountUserId
                    )
                }
            },
            error: { [weak self] _ in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.isSyncing = false
            }
        ))
    }
}

/// Starts a lazy blocked-peers cache sync for `accountPeerId`.
///
/// Only issues `contacts.getBlocked` requests when `filtersEnabled && (hideFromBlocked || hideRepliesToBlocked)`
/// is enabled (either immediately or later upon `AyuSettingsManager.didChangeNotification`).
/// Never runs automatically under XCTest unless `allowInTests` is explicitly set to `true`.
func ayuSyncBlockedPeersIfNeeded(
    postbox: Postbox,
    network: Network,
    accountPeerId: PeerId,
    cache: AyuBlockedPeersCache = .shared,
    settingsManager: AyuSettingsManager = .shared,
    notificationCenter: NotificationCenter = .default,
    allowInTests: Bool = false
) -> Disposable {
    let _ = postbox
    if !allowInTests && ayuIsRunningUnderXCTest() {
        return EmptyDisposable
    }
    guard let accountUserId = ayuBlockedPeerDialogId(accountPeerId) else {
        return EmptyDisposable
    }
    let controller = AyuBlockedPeersSyncController(
        network: network,
        accountUserId: accountUserId,
        cache: cache,
        settingsManager: settingsManager,
        notificationCenter: notificationCenter
    )
    controller.start()
    return ActionDisposable {
        controller.dispose()
    }
}
