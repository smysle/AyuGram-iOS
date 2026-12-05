import AyuSettings
import Foundation

/// Live thread-safe Ghost Mode runtime facade consumed by `TelegramCore` and `AyuUI` hooks.
///
/// Reads `AyuSettingsManager.shared.currentConfiguration` (or a test override configuration)
/// with zero disk I/O, and maintains an explicit per-`(accountUserId, dialogId)` one-shot/TTL
/// read-bypass registry so manual "Mark as Read" and `markReadAfterSend` succeed cleanly even
/// while `sendReadMessages == false`.
public enum AyuGhostRuntime {
    private struct ReadBypassKey: Hashable, Sendable {
        let accountUserId: String
        let dialogId: Int64
    }

    private struct ReadBypassEntry: Sendable {
        var remainingUses: Int
        var expiresAtUptime: TimeInterval
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var overrideConfiguration: AyuConfiguration?
        var readBypasses: [ReadBypassKey: ReadBypassEntry] = [:]

        func currentConfiguration() -> AyuConfiguration {
            self.lock.lock()
            let overrideConfig = self.overrideConfiguration
            self.lock.unlock()
            return overrideConfig ?? AyuSettingsManager.shared.currentConfiguration
        }

        func setOverrideConfiguration(_ configuration: AyuConfiguration?) {
            self.lock.lock()
            self.overrideConfiguration = configuration
            self.lock.unlock()
        }

        func swapOverrideConfiguration(_ configuration: AyuConfiguration?) -> AyuConfiguration? {
            self.lock.lock()
            let previous = self.overrideConfiguration
            self.overrideConfiguration = configuration
            self.lock.unlock()
            return previous
        }

        func mutateOverrideIfPresent(_ mutate: (inout AyuConfiguration) -> Void) -> Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            guard var config = self.overrideConfiguration else {
                return false
            }
            mutate(&config)
            config.validateValues()
            self.overrideConfiguration = config
            return true
        }

        func allowReadOnce(accountUserId: String, dialogId: Int64, ttl: TimeInterval) {
            let now = ProcessInfo.processInfo.systemUptime
            let key = ReadBypassKey(accountUserId: accountUserId, dialogId: dialogId)
            self.lock.lock()
            defer { self.lock.unlock() }
            self.pruneExpiredUnlocked(now: now)
            guard ttl > 0 else {
                self.readBypasses.removeValue(forKey: key)
                return
            }
            let expiresAt = now + ttl
            if var existing = self.readBypasses[key] {
                existing.remainingUses += 1
                existing.expiresAtUptime = max(existing.expiresAtUptime, expiresAt)
                self.readBypasses[key] = existing
            } else {
                self.readBypasses[key] = ReadBypassEntry(remainingUses: 1, expiresAtUptime: expiresAt)
            }
        }

        func isReadExplicitlyAllowed(accountUserId: String, dialogId: Int64) -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            let key = ReadBypassKey(accountUserId: accountUserId, dialogId: dialogId)
            self.lock.lock()
            defer { self.lock.unlock() }
            self.pruneExpiredUnlocked(now: now)
            guard let entry = self.readBypasses[key] else {
                return false
            }
            return entry.remainingUses > 0 && entry.expiresAtUptime > now
        }

        func consumeAllowedRead(accountUserId: String, dialogId: Int64) -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            let key = ReadBypassKey(accountUserId: accountUserId, dialogId: dialogId)
            self.lock.lock()
            defer { self.lock.unlock() }
            self.pruneExpiredUnlocked(now: now)
            guard var entry = self.readBypasses[key], entry.remainingUses > 0, entry.expiresAtUptime > now else {
                return false
            }
            entry.remainingUses -= 1
            if entry.remainingUses <= 0 {
                self.readBypasses.removeValue(forKey: key)
            } else {
                self.readBypasses[key] = entry
            }
            return true
        }

        func clearAllowedReads(accountUserId: String?, dialogId: Int64?) {
            self.lock.lock()
            defer { self.lock.unlock() }
            if accountUserId == nil && dialogId == nil {
                self.readBypasses.removeAll()
                return
            }
            self.readBypasses = self.readBypasses.filter { key, _ in
                if let accountUserId = accountUserId, key.accountUserId != accountUserId {
                    return true
                }
                if let dialogId = dialogId, key.dialogId != dialogId {
                    return true
                }
                return false
            }
        }

        private func pruneExpiredUnlocked(now: TimeInterval) {
            if self.readBypasses.isEmpty {
                return
            }
            self.readBypasses = self.readBypasses.filter { _, entry in
                entry.remainingUses > 0 && entry.expiresAtUptime > now
            }
        }
    }

    private static let state = State()

    // MARK: - Configuration & Test Injection

    public static var currentConfiguration: AyuConfiguration {
        return self.state.currentConfiguration()
    }

    public static func setOverrideConfigurationForTesting(_ configuration: AyuConfiguration?) {
        self.state.setOverrideConfiguration(configuration)
    }

    public static func withOverrideConfiguration<T>(
        _ configuration: AyuConfiguration,
        _ body: () throws -> T
    ) rethrows -> T {
        let previous = self.state.swapOverrideConfiguration(configuration)
        defer { self.state.setOverrideConfiguration(previous) }
        return try body()
    }

    // MARK: - Explicit Read-Bypass Registry

    public static func allowReadOnce(
        accountUserId: String,
        dialogId: Int64,
        ttl: TimeInterval = 5.0
    ) {
        self.state.allowReadOnce(accountUserId: accountUserId, dialogId: dialogId, ttl: ttl)
    }

    public static func isReadExplicitlyAllowed(
        accountUserId: String,
        dialogId: Int64
    ) -> Bool {
        return self.state.isReadExplicitlyAllowed(accountUserId: accountUserId, dialogId: dialogId)
    }

    @discardableResult
    public static func consumeAllowedRead(
        accountUserId: String,
        dialogId: Int64
    ) -> Bool {
        return self.state.consumeAllowedRead(accountUserId: accountUserId, dialogId: dialogId)
    }

    public static func clearAllowedReads(
        accountUserId: String? = nil,
        dialogId: Int64? = nil
    ) {
        self.state.clearAllowedReads(accountUserId: accountUserId, dialogId: dialogId)
    }

    // MARK: - Evaluation & Hook Predicates

    public static func evaluation(forAccountUserId accountUserId: String) -> AyuGhostEvaluation {
        return AyuGhostPolicy.evaluate(
            configuration: self.currentConfiguration,
            accountUserId: accountUserId
        )
    }

    public static func isGhostModeActive(accountUserId: String) -> Bool {
        return self.evaluation(forAccountUserId: accountUserId).isGhostModeActive
    }

    /// Returns whether read receipts should be sent for `accountUserId` (and optional `dialogId`).
    /// When `sendReadMessages == false`, returns `true` only if an explicit read bypass is active
    /// for `(accountUserId, dialogId)`. Pass `consumeBypass: true` at the actual network send site
    /// to consume one-shot permission atomically.
    public static func shouldSendReadMessages(
        accountUserId: String,
        dialogId: Int64? = nil,
        consumeBypass: Bool = false
    ) -> Bool {
        let eval = self.evaluation(forAccountUserId: accountUserId)
        if eval.shouldSendReadMessages {
            return true
        }
        guard let dialogId = dialogId else {
            return false
        }
        if consumeBypass {
            return self.consumeAllowedRead(accountUserId: accountUserId, dialogId: dialogId)
        }
        return self.isReadExplicitlyAllowed(accountUserId: accountUserId, dialogId: dialogId)
    }

    public static func shouldSendReadStories(
        accountUserId: String,
        dialogId: Int64? = nil
    ) -> Bool {
        _ = dialogId
        return self.evaluation(forAccountUserId: accountUserId).shouldSendReadStories
    }

    public static func shouldSendOnlinePackets(
        accountUserId: String
    ) -> Bool {
        return self.evaluation(forAccountUserId: accountUserId).shouldSendOnlinePackets
    }

    public static func shouldSendUploadProgress(
        accountUserId: String,
        dialogId: Int64? = nil
    ) -> Bool {
        _ = dialogId
        return self.evaluation(forAccountUserId: accountUserId).shouldSendUploadProgress
    }

    public static func shouldSendOfflinePacketAfterOnline(
        accountUserId: String
    ) -> Bool {
        return self.evaluation(forAccountUserId: accountUserId).shouldSendOfflinePacketAfterOnline
    }

    public static func shouldMarkReadAfterSend(
        accountUserId: String,
        dialogId: Int64? = nil
    ) -> Bool {
        _ = dialogId
        return self.evaluation(forAccountUserId: accountUserId).shouldMarkReadAfterSend
    }

    public static func shouldMarkReadAfterAction(
        accountUserId: String,
        dialogId: Int64? = nil
    ) -> Bool {
        _ = dialogId
        return self.evaluation(forAccountUserId: accountUserId).shouldMarkReadAfterAction
    }

    public static func isUseScheduledMessages(
        accountUserId: String,
        dialogId: Int64? = nil
    ) -> Bool {
        _ = dialogId
        return self.evaluation(forAccountUserId: accountUserId).isUseScheduledMessages
    }

    public static func shouldSendWithoutSound(
        accountUserId: String,
        dialogId: Int64? = nil
    ) -> Bool {
        _ = dialogId
        return self.evaluation(forAccountUserId: accountUserId).shouldSendWithoutSound
    }

    // MARK: - Ghost Mode Toggle

    /// Toggles Ghost Mode for `accountUserId` (resolving global key `"0"` when `useGlobalGhostMode == true`),
    /// respecting all `*Locked` flags. Persists via `AyuSettingsManager.shared` unless a test override
    /// configuration is active. Returns the new `isGhostModeActive` value.
    @discardableResult
    public static func toggleGhostMode(forAccountUserId accountUserId: String) throws -> Bool {
        let currentlyActive = self.isGhostModeActive(accountUserId: accountUserId)
        return try self.setGhostModeEnabled(!currentlyActive, forAccountUserId: accountUserId)
    }

    /// Sets Ghost Mode enabled/disabled for `accountUserId`, respecting all `*Locked` flags.
    /// Returns the resulting `isGhostModeActive` value.
    @discardableResult
    public static func setGhostModeEnabled(
        _ enable: Bool,
        forAccountUserId accountUserId: String
    ) throws -> Bool {
        var resultActive = false
        let applyMutation: (inout AyuConfiguration) -> Void = { config in
            let resolved = AyuGhostPolicy.resolveAccountSettings(
                useGlobalGhostMode: config.useGlobalGhostMode,
                accountUserId: accountUserId,
                accounts: config.ghostModeSettings
            )
            let updated = AyuGhostPolicy.toggledGhostModeSettings(resolved.settings, enable: enable)
            config.ghostModeSettings[resolved.accountKey] = updated
            resultActive = AyuGhostPolicy.isGhostModeActive(updated)
        }

        if self.state.mutateOverrideIfPresent(applyMutation) {
            return resultActive
        }

        try AyuSettingsManager.shared.update(applyMutation)
        return resultActive
    }
}
