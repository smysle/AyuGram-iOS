import AyuSettings
import Foundation

/// Display mode for peer IDs matching Desktop `PeerIdDisplay`.
public enum AyuPeerIdDisplay: Int, Codable, Equatable, Hashable, Sendable {
    case hidden = 0
    case telegramApi = 1
    case botApi = 2
}

/// Canonical 1:1 AyuGram Desktop dialog ID helper.
///
/// Persisted cross-platform `dialogId` values always use signed bare IDs:
/// - `user(id)` -> `+abs(id)`
/// - `basicGroup(id)` -> `-abs(id)`
/// - `channel(id)` -> `-abs(id)` (never the `-100` Bot API prefix)
///
/// UI display formatting separately respects `showPeerId` (`0 = Hidden`, `1 = TelegramApi`, `2 = BotApi`).
public enum AyuDialogId: Equatable, Hashable, Sendable {
    case user(Int64)
    case basicGroup(Int64)
    case channel(Int64)

    /// Bot API channel offset (`-1000000000000 - bareChannelId`).
    public static let botApiChannelOffset: Int64 = 1_000_000_000_000

    /// Positive bare Telegram peer ID (`abs(rawId)`).
    public var bareId: Int64 {
        let raw: Int64
        switch self {
        case let .user(id), let .basicGroup(id), let .channel(id):
            raw = id
        }
        return Self.safeAbs(raw)
    }

    /// Canonical persisted AyuGram Desktop `dialogId`:
    /// - `user` -> `+bareId`
    /// - `basicGroup` -> `-bareId`
    /// - `channel` -> `-bareId` (no `-100` Bot API prefix)
    public var dialogId: Int64 {
        let bare = self.bareId
        switch self {
        case .user:
            return bare
        case .basicGroup, .channel:
            return -bare
        }
    }

    /// Bot API signed peer ID:
    /// - `user` -> `+bareId`
    /// - `basicGroup` -> `-bareId`
    /// - `channel` -> `-1000000000000 - bareId`
    public var botApiId: Int64 {
        let bare = self.bareId
        switch self {
        case .user:
            return bare
        case .basicGroup:
            return -bare
        case .channel:
            return -Self.botApiChannelOffset - bare
        }
    }

    /// Stringified bare peer ID (used as `ghostModeSettings` account map key for users).
    public var accountKey: String {
        return String(self.bareId)
    }

    /// Formats the peer ID for UI display according to `AyuPeerIdDisplay`.
    /// Returns `nil` when `mode == .hidden`.
    public func formattedDisplayId(mode: AyuPeerIdDisplay) -> String? {
        switch mode {
        case .hidden:
            return nil
        case .telegramApi:
            return String(self.bareId)
        case .botApi:
            return String(self.botApiId)
        }
    }

    /// Formats the peer ID using raw integer `showPeerId` (`0 = Hidden`, `1 = TelegramApi`, `2 = BotApi`).
    /// Invalid values fall back to `.botApi` (matching `AyuConfiguration.validateValues()`).
    public func formattedDisplayId(showPeerId: Int) -> String? {
        let mode = AyuPeerIdDisplay(rawValue: showPeerId) ?? .botApi
        return self.formattedDisplayId(mode: mode)
    }

    /// Formats the peer ID using `configuration.showPeerId`.
    public func formattedDisplayId(configuration: AyuConfiguration) -> String? {
        return self.formattedDisplayId(showPeerId: configuration.showPeerId)
    }

    public static func userDialogId(_ rawId: Int64) -> Int64 {
        return AyuDialogId.user(rawId).dialogId
    }

    public static func basicGroupDialogId(_ rawId: Int64) -> Int64 {
        return AyuDialogId.basicGroup(rawId).dialogId
    }

    public static func channelDialogId(_ rawId: Int64) -> Int64 {
        return AyuDialogId.channel(rawId).dialogId
    }

    public static func formatDisplayId(_ dialog: AyuDialogId, mode: AyuPeerIdDisplay) -> String? {
        return dialog.formattedDisplayId(mode: mode)
    }

    public static func formatDisplayId(_ dialog: AyuDialogId, showPeerId: Int) -> String? {
        return dialog.formattedDisplayId(showPeerId: showPeerId)
    }

    private static func safeAbs(_ value: Int64) -> Int64 {
        if value == Int64.min {
            return 0
        }
        return value < 0 ? -value : value
    }
}
