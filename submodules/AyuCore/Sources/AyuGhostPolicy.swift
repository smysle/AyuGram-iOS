import AyuSettings
import Foundation

public enum AyuSendWithoutSoundOption: Int, Codable, Equatable, Sendable {
    case never = 0
    case inGhostMode = 1
    case always = 2
}

public struct AyuGhostEvaluation: Equatable, Sendable {
    public let resolvedAccountKey: String
    public let settings: AyuGhostModeAccountSettings
    public let isGhostModeActive: Bool
    public let shouldSendReadMessages: Bool
    public let shouldSendReadStories: Bool
    public let shouldSendOnlinePackets: Bool
    public let shouldSendUploadProgress: Bool
    public let shouldSendOfflinePacketAfterOnline: Bool
    public let shouldMarkReadAfterSend: Bool
    public let shouldMarkReadAfterAction: Bool
    public let isUseScheduledMessages: Bool
    public let shouldSendWithoutSound: Bool

    public init(
        resolvedAccountKey: String,
        settings: AyuGhostModeAccountSettings = AyuGhostModeAccountSettings(),
        isGhostModeActive: Bool,
        shouldSendReadMessages: Bool = true,
        shouldSendReadStories: Bool = true,
        shouldSendOnlinePackets: Bool = true,
        shouldSendUploadProgress: Bool = true,
        shouldSendOfflinePacketAfterOnline: Bool = false,
        shouldMarkReadAfterSend: Bool = false,
        shouldMarkReadAfterAction: Bool = false,
        isUseScheduledMessages: Bool,
        shouldSendWithoutSound: Bool
    ) {
        self.resolvedAccountKey = resolvedAccountKey
        self.settings = settings
        self.isGhostModeActive = isGhostModeActive
        self.shouldSendReadMessages = shouldSendReadMessages
        self.shouldSendReadStories = shouldSendReadStories
        self.shouldSendOnlinePackets = shouldSendOnlinePackets
        self.shouldSendUploadProgress = shouldSendUploadProgress
        self.shouldSendOfflinePacketAfterOnline = shouldSendOfflinePacketAfterOnline
        self.shouldMarkReadAfterSend = shouldMarkReadAfterSend
        self.shouldMarkReadAfterAction = shouldMarkReadAfterAction
        self.isUseScheduledMessages = isUseScheduledMessages
        self.shouldSendWithoutSound = shouldSendWithoutSound
    }
}

public enum AyuGhostPolicy {
    public static let globalAccountKey = "0"
    public static let defaultScheduledMessageDelaySeconds: Int32 = 12

    public static func resolveAccountKey(
        useGlobalGhostMode: Bool,
        accountUserId: String
    ) -> String {
        return useGlobalGhostMode ? Self.globalAccountKey : accountUserId
    }

    public static func resolveAccountSettings(
        useGlobalGhostMode: Bool,
        accountUserId: String,
        accounts: [String: AyuGhostModeAccountSettings]
    ) -> (accountKey: String, settings: AyuGhostModeAccountSettings) {
        let key = Self.resolveAccountKey(
            useGlobalGhostMode: useGlobalGhostMode,
            accountUserId: accountUserId
        )
        return (key, accounts[key] ?? AyuGhostModeAccountSettings())
    }

    /// Mirrors Desktop `GhostModeAccountSettings::setGhostModeEnabled(bool)`.
    /// Only unlocked flags are flipped; any flag whose `*Locked` property is `true` keeps its existing value.
    public static func toggledGhostModeSettings(
        _ settings: AyuGhostModeAccountSettings,
        enable: Bool
    ) -> AyuGhostModeAccountSettings {
        var next = settings
        if !next.sendReadMessagesLocked {
            next.sendReadMessages = !enable
        }
        if !next.sendReadStoriesLocked {
            next.sendReadStories = !enable
        }
        if !next.sendOnlinePacketsLocked {
            next.sendOnlinePackets = !enable
        }
        if !next.sendUploadProgressLocked {
            next.sendUploadProgress = !enable
        }
        if !next.sendOfflinePacketAfterOnlineLocked {
            next.sendOfflinePacketAfterOnline = enable
        }
        return next
    }

    /// Exact cross-platform AyuGram Desktop `isGhostModeActive` predicate.
    public static func isGhostModeActive(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return (settings.sendReadMessagesLocked || !settings.sendReadMessages)
            && (settings.sendReadStoriesLocked || !settings.sendReadStories)
            && (settings.sendOnlinePacketsLocked || !settings.sendOnlinePackets)
            && (settings.sendUploadProgressLocked || !settings.sendUploadProgress)
            && (settings.sendOfflinePacketAfterOnlineLocked || settings.sendOfflinePacketAfterOnline)
    }

    /// Counts how many of the 5 core Ghost Mode toggles are currently in their ghost-active state (`0...5`).
    public static func activeGhostFlagCount(_ settings: AyuGhostModeAccountSettings) -> Int {
        var count = 0
        if !settings.sendReadMessages { count += 1 }
        if !settings.sendReadStories { count += 1 }
        if !settings.sendOnlinePackets { count += 1 }
        if !settings.sendUploadProgress { count += 1 }
        if settings.sendOfflinePacketAfterOnline { count += 1 }
        return count
    }

    /// Computes Desktop-aligned scheduled-message delay in seconds (`12s` for text, upload-scaled for media).
    public static func scheduleDelaySeconds(mediaBytes: Int64 = 0, useProxy: Bool = false) -> Int32 {
        let baseDelay: Int32
        if mediaBytes > 0 {
            let mb = Double(mediaBytes) / 1024.0 / 1024.0
            let uploadEstimate = ceil(max(6.0, ceil(mb * 0.7)))
            baseDelay = Self.defaultScheduledMessageDelaySeconds + Int32(uploadEstimate) + 1
        } else {
            baseDelay = Self.defaultScheduledMessageDelaySeconds
        }
        if useProxy {
            return (baseDelay * 6 + 4) / 5
        }
        return baseDelay
    }

    public static func shouldSendReadMessages(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return settings.sendReadMessages
    }

    public static func shouldSendReadStories(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return settings.sendReadStories
    }

    public static func shouldSendOnlinePackets(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return settings.sendOnlinePackets
    }

    public static func shouldSendUploadProgress(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return settings.sendUploadProgress
    }

    public static func shouldSendOfflinePacketAfterOnline(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return settings.sendOfflinePacketAfterOnline
    }

    /// True when `markReadAfterSend` (`markReadAfterAction`) is enabled and Ghost Mode is active.
    public static func shouldMarkReadAfterSend(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return settings.markReadAfterAction && Self.isGhostModeActive(settings)
    }

    /// Desktop exact `markReadAfterAction` trigger: true when read receipts are suppressed
    /// (`!sendReadMessages`) and `markReadAfterAction` is enabled (works even in partial ghost mode).
    public static func shouldMarkReadAfterAction(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return !settings.sendReadMessages && settings.markReadAfterAction
    }

    public static func isUseScheduledMessages(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return Self.isGhostModeActive(settings) && settings.useScheduledMessages
    }

    public static func shouldSendWithoutSound(_ settings: AyuGhostModeAccountSettings) -> Bool {
        switch AyuSendWithoutSoundOption(rawValue: settings.sendWithoutSound) ?? .never {
        case .never:
            return false
        case .inGhostMode:
            return Self.isGhostModeActive(settings)
        case .always:
            return true
        }
    }

    public static func evaluate(
        useGlobalGhostMode: Bool,
        accountUserId: String,
        accounts: [String: AyuGhostModeAccountSettings]
    ) -> AyuGhostEvaluation {
        let resolved = Self.resolveAccountSettings(
            useGlobalGhostMode: useGlobalGhostMode,
            accountUserId: accountUserId,
            accounts: accounts
        )
        let settings = resolved.settings
        let active = Self.isGhostModeActive(settings)
        let scheduled = active && settings.useScheduledMessages
        let silent = Self.shouldSendWithoutSound(settings)
        return AyuGhostEvaluation(
            resolvedAccountKey: resolved.accountKey,
            settings: settings,
            isGhostModeActive: active,
            shouldSendReadMessages: Self.shouldSendReadMessages(settings),
            shouldSendReadStories: Self.shouldSendReadStories(settings),
            shouldSendOnlinePackets: Self.shouldSendOnlinePackets(settings),
            shouldSendUploadProgress: Self.shouldSendUploadProgress(settings),
            shouldSendOfflinePacketAfterOnline: Self.shouldSendOfflinePacketAfterOnline(settings),
            shouldMarkReadAfterSend: settings.markReadAfterAction && active,
            shouldMarkReadAfterAction: Self.shouldMarkReadAfterAction(settings),
            isUseScheduledMessages: scheduled,
            shouldSendWithoutSound: silent
        )
    }

    public static func evaluate(
        configuration: AyuConfiguration,
        accountUserId: String
    ) -> AyuGhostEvaluation {
        return Self.evaluate(
            useGlobalGhostMode: configuration.useGlobalGhostMode,
            accountUserId: accountUserId,
            accounts: configuration.ghostModeSettings
        )
    }
}
