import AyuSettings
import Foundation

public enum AyuSendWithoutSoundOption: Int, Codable, Equatable, Sendable {
    case never = 0
    case inGhostMode = 1
    case always = 2
}

public struct AyuGhostEvaluation: Equatable, Sendable {
    public let resolvedAccountKey: String
    public let isGhostModeActive: Bool
    public let isUseScheduledMessages: Bool
    public let shouldSendWithoutSound: Bool

    public init(
        resolvedAccountKey: String,
        isGhostModeActive: Bool,
        isUseScheduledMessages: Bool,
        shouldSendWithoutSound: Bool
    ) {
        self.resolvedAccountKey = resolvedAccountKey
        self.isGhostModeActive = isGhostModeActive
        self.isUseScheduledMessages = isUseScheduledMessages
        self.shouldSendWithoutSound = shouldSendWithoutSound
    }
}

public enum AyuGhostPolicy {
    public static let globalAccountKey = "0"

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

    /// Exact cross-platform AyuGram Desktop `isGhostModeActive` predicate.
    public static func isGhostModeActive(_ settings: AyuGhostModeAccountSettings) -> Bool {
        return (settings.sendReadMessagesLocked || !settings.sendReadMessages)
            && (settings.sendReadStoriesLocked || !settings.sendReadStories)
            && (settings.sendOnlinePacketsLocked || !settings.sendOnlinePackets)
            && (settings.sendUploadProgressLocked || !settings.sendUploadProgress)
            && (settings.sendOfflinePacketAfterOnlineLocked || settings.sendOfflinePacketAfterOnline)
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
        let active = Self.isGhostModeActive(resolved.settings)
        let scheduled = active && resolved.settings.useScheduledMessages
        let silent = Self.shouldSendWithoutSound(resolved.settings)
        return AyuGhostEvaluation(
            resolvedAccountKey: resolved.accountKey,
            isGhostModeActive: active,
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
