import Foundation

public struct AyuLinkPreviewRule: Codable, Equatable, Hashable, Sendable {
    public var match: String
    public var replacement: String
    public var isRegex: Bool
    public var enabled: Bool

    public init(
        match: String,
        replacement: String,
        isRegex: Bool = false,
        enabled: Bool = true
    ) {
        self.match = match
        self.replacement = replacement
        self.isRegex = isRegex
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case match
        case replacement
        case isRegex
        case enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.match = try container.decodeIfPresent(String.self, forKey: .match) ?? ""
        self.replacement = try container.decodeIfPresent(String.self, forKey: .replacement) ?? ""
        self.isRegex = try container.decodeIfPresent(Bool.self, forKey: .isRegex) ?? false
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct AyuGhostModeAccountSettings: Codable, Equatable, Hashable, Sendable {
    public var sendReadMessages: Bool
    public var sendReadStories: Bool
    public var sendOnlinePackets: Bool
    public var sendUploadProgress: Bool
    public var sendOfflinePacketAfterOnline: Bool
    public var markReadAfterAction: Bool
    public var useScheduledMessages: Bool
    public var sendWithoutSound: Int
    public var suggestGhostModeBeforeViewingStory: Bool
    public var sendReadMessagesLocked: Bool
    public var sendReadStoriesLocked: Bool
    public var sendOnlinePacketsLocked: Bool
    public var sendUploadProgressLocked: Bool
    public var sendOfflinePacketAfterOnlineLocked: Bool

    public init(
        sendReadMessages: Bool = true,
        sendReadStories: Bool = true,
        sendOnlinePackets: Bool = true,
        sendUploadProgress: Bool = true,
        sendOfflinePacketAfterOnline: Bool = false,
        markReadAfterAction: Bool = true,
        useScheduledMessages: Bool = false,
        sendWithoutSound: Int = 0,
        suggestGhostModeBeforeViewingStory: Bool = true,
        sendReadMessagesLocked: Bool = false,
        sendReadStoriesLocked: Bool = false,
        sendOnlinePacketsLocked: Bool = false,
        sendUploadProgressLocked: Bool = false,
        sendOfflinePacketAfterOnlineLocked: Bool = false
    ) {
        self.sendReadMessages = sendReadMessages
        self.sendReadStories = sendReadStories
        self.sendOnlinePackets = sendOnlinePackets
        self.sendUploadProgress = sendUploadProgress
        self.sendOfflinePacketAfterOnline = sendOfflinePacketAfterOnline
        self.markReadAfterAction = markReadAfterAction
        self.useScheduledMessages = useScheduledMessages
        self.sendWithoutSound = sendWithoutSound
        self.suggestGhostModeBeforeViewingStory = suggestGhostModeBeforeViewingStory
        self.sendReadMessagesLocked = sendReadMessagesLocked
        self.sendReadStoriesLocked = sendReadStoriesLocked
        self.sendOnlinePacketsLocked = sendOnlinePacketsLocked
        self.sendUploadProgressLocked = sendUploadProgressLocked
        self.sendOfflinePacketAfterOnlineLocked = sendOfflinePacketAfterOnlineLocked
    }

    private enum CodingKeys: String, CodingKey {
        case sendReadMessages
        case sendReadStories
        case sendOnlinePackets
        case sendUploadProgress
        case sendOfflinePacketAfterOnline
        case markReadAfterAction
        case useScheduledMessages
        case sendWithoutSound
        case suggestGhostModeBeforeViewingStory
        case sendReadMessagesLocked
        case sendReadStoriesLocked
        case sendOnlinePacketsLocked
        case sendUploadProgressLocked
        case sendOfflinePacketAfterOnlineLocked
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sendReadMessages = try container.decodeIfPresent(Bool.self, forKey: .sendReadMessages) ?? true
        self.sendReadStories = try container.decodeIfPresent(Bool.self, forKey: .sendReadStories) ?? true
        self.sendOnlinePackets = try container.decodeIfPresent(Bool.self, forKey: .sendOnlinePackets) ?? true
        self.sendUploadProgress = try container.decodeIfPresent(Bool.self, forKey: .sendUploadProgress) ?? true
        self.sendOfflinePacketAfterOnline = try container.decodeIfPresent(Bool.self, forKey: .sendOfflinePacketAfterOnline) ?? false
        self.markReadAfterAction = try container.decodeIfPresent(Bool.self, forKey: .markReadAfterAction) ?? true
        self.useScheduledMessages = try container.decodeIfPresent(Bool.self, forKey: .useScheduledMessages) ?? false
        if let intValue = try? container.decode(Int.self, forKey: .sendWithoutSound) {
            self.sendWithoutSound = intValue
        } else if let boolValue = try? container.decode(Bool.self, forKey: .sendWithoutSound) {
            self.sendWithoutSound = boolValue ? 2 : 0
        } else {
            self.sendWithoutSound = 0
        }
        self.suggestGhostModeBeforeViewingStory = try container.decodeIfPresent(Bool.self, forKey: .suggestGhostModeBeforeViewingStory) ?? true
        self.sendReadMessagesLocked = try container.decodeIfPresent(Bool.self, forKey: .sendReadMessagesLocked) ?? false
        self.sendReadStoriesLocked = try container.decodeIfPresent(Bool.self, forKey: .sendReadStoriesLocked) ?? false
        self.sendOnlinePacketsLocked = try container.decodeIfPresent(Bool.self, forKey: .sendOnlinePacketsLocked) ?? false
        self.sendUploadProgressLocked = try container.decodeIfPresent(Bool.self, forKey: .sendUploadProgressLocked) ?? false
        self.sendOfflinePacketAfterOnlineLocked = try container.decodeIfPresent(Bool.self, forKey: .sendOfflinePacketAfterOnlineLocked) ?? false
        self.validateValues()
    }

    public mutating func validateValues() {
        if self.sendWithoutSound < 0 || self.sendWithoutSound > 2 {
            self.sendWithoutSound = 0
        }
    }

    /// Convenience alias for `markReadAfterAction` (does not affect Codable serialization).
    public var markReadAfterSend: Bool {
        get { self.markReadAfterAction }
        set { self.markReadAfterAction = newValue }
    }
}

public struct AyuMessageShotSettings: Codable, Equatable, Hashable, Sendable {
    public var showBackground: Bool
    public var showDate: Bool
    public var showReactions: Bool
    public var showHeaderDecorations: Bool
    public var showColorfulReplies: Bool
    public var revealSpoilers: Bool
    public var embeddedThemeType: Int
    public var embeddedThemeAccentColor: UInt32
    public var cloudThemeId: UInt64
    public var cloudThemeAccessHash: UInt64
    public var cloudThemeDocumentId: UInt64
    public var cloudThemeTitle: String
    public var cloudThemeAccountId: UInt64

    public init(
        showBackground: Bool = true,
        showDate: Bool = false,
        showReactions: Bool = false,
        showHeaderDecorations: Bool = true,
        showColorfulReplies: Bool = true,
        revealSpoilers: Bool = true,
        embeddedThemeType: Int = -1,
        embeddedThemeAccentColor: UInt32 = 0,
        cloudThemeId: UInt64 = 0,
        cloudThemeAccessHash: UInt64 = 0,
        cloudThemeDocumentId: UInt64 = 0,
        cloudThemeTitle: String = "",
        cloudThemeAccountId: UInt64 = 0
    ) {
        self.showBackground = showBackground
        self.showDate = showDate
        self.showReactions = showReactions
        self.showHeaderDecorations = showHeaderDecorations
        self.showColorfulReplies = showColorfulReplies
        self.revealSpoilers = revealSpoilers
        self.embeddedThemeType = embeddedThemeType
        self.embeddedThemeAccentColor = embeddedThemeAccentColor
        self.cloudThemeId = cloudThemeId
        self.cloudThemeAccessHash = cloudThemeAccessHash
        self.cloudThemeDocumentId = cloudThemeDocumentId
        self.cloudThemeTitle = cloudThemeTitle
        self.cloudThemeAccountId = cloudThemeAccountId
    }

    private enum CodingKeys: String, CodingKey {
        case showBackground
        case showDate
        case showReactions
        case showHeaderDecorations
        case showColorfulReplies
        case revealSpoilers
        case embeddedThemeType
        case embeddedThemeAccentColor
        case cloudThemeId
        case cloudThemeAccessHash
        case cloudThemeDocumentId
        case cloudThemeTitle
        case cloudThemeAccountId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.showBackground = try container.decodeIfPresent(Bool.self, forKey: .showBackground) ?? true
        self.showDate = try container.decodeIfPresent(Bool.self, forKey: .showDate) ?? false
        self.showReactions = try container.decodeIfPresent(Bool.self, forKey: .showReactions) ?? false
        self.showHeaderDecorations = try container.decodeIfPresent(Bool.self, forKey: .showHeaderDecorations) ?? true
        self.showColorfulReplies = try container.decodeIfPresent(Bool.self, forKey: .showColorfulReplies) ?? true
        self.revealSpoilers = try container.decodeIfPresent(Bool.self, forKey: .revealSpoilers) ?? true
        self.embeddedThemeType = try container.decodeIfPresent(Int.self, forKey: .embeddedThemeType) ?? -1
        self.embeddedThemeAccentColor = try container.decodeIfPresent(UInt32.self, forKey: .embeddedThemeAccentColor) ?? 0
        self.cloudThemeId = try container.decodeIfPresent(UInt64.self, forKey: .cloudThemeId) ?? 0
        self.cloudThemeAccessHash = try container.decodeIfPresent(UInt64.self, forKey: .cloudThemeAccessHash) ?? 0
        self.cloudThemeDocumentId = try container.decodeIfPresent(UInt64.self, forKey: .cloudThemeDocumentId) ?? 0
        self.cloudThemeTitle = try container.decodeIfPresent(String.self, forKey: .cloudThemeTitle) ?? ""
        self.cloudThemeAccountId = try container.decodeIfPresent(UInt64.self, forKey: .cloudThemeAccountId) ?? 0
        self.validateValues()
    }

    public mutating func validateValues() {
        if self.embeddedThemeType < -1 || self.embeddedThemeType > 3 {
            self.embeddedThemeType = -1
            self.embeddedThemeAccentColor = 0
        }
    }
}

public struct AyuConfiguration: Codable, Equatable, Sendable {
    public static let maxAvatarCorners = 23

    public static let defaultLinkPreviewRules: [AyuLinkPreviewRule] = [
        AyuLinkPreviewRule(match: "twitter.com", replacement: "fixupx.com", isRegex: false, enabled: true),
        AyuLinkPreviewRule(match: "x.com", replacement: "fixupx.com", isRegex: false, enabled: true),
        AyuLinkPreviewRule(match: "tiktok.com", replacement: "kktiktok.com", isRegex: false, enabled: true),
        AyuLinkPreviewRule(match: "reddit.com", replacement: "vxreddit.com", isRegex: false, enabled: true),
        AyuLinkPreviewRule(match: "instagram.com", replacement: "kkclip.com", isRegex: false, enabled: true),
        AyuLinkPreviewRule(match: "pixiv.net", replacement: "phixiv.net", isRegex: false, enabled: true),
    ]

    public static let validTranslationProviders: Set<String> = [
        "telegram", "google", "yandex", "native", "deepl", "llm",
    ]
    public static let validDeepLModes: Set<String> = ["free", "pro", "deeplx"]
    public static let validDeepLFormality: Set<String> = ["default", "more", "less"]
    public static let validLlmApiFormats: Set<String> = [
        "openai_chat", "openai_responses", "anthropic", "custom",
    ]

    // Ghost mode
    public var ghostModeSettings: [String: AyuGhostModeAccountSettings]
    public var useGlobalGhostMode: Bool

    // History & filters
    public var saveDeletedMessages: Bool
    public var saveMessagesHistory: Bool
    public var saveForBots: Bool
    public var saveMediaInPrivateChats: Bool
    public var saveMediaInPublicGroups: Bool
    public var saveMediaInPrivateGroups: Bool
    public var saveMediaInPublicChannels: Bool
    public var saveMediaInPrivateChannels: Bool
    public var shadowBanIds: [Int64]
    public var filtersEnabled: Bool
    public var filtersEnabledInChats: Bool
    public var hideFromBlocked: Bool
    public var hideRepliesToBlocked: Bool
    public var semiTransparentDeletedMessages: Bool

    // Appearance & behavior
    public var disableAds: Bool
    public var disableStories: Bool
    public var disableCustomBackgrounds: Bool
    public var hidePremiumStatuses: Bool
    public var showOnlyAddedEmojisAndStickers: Bool
    public var collapseSimilarChannels: Bool
    public var hideSimilarChannels: Bool
    public var messageBubbleRadius: Int
    public var disableOpenLinkWarning: Bool
    public var wideMultiplier: Double
    public var spoofWebviewAsAndroid: Bool
    public var increaseWebviewHeight: Bool
    public var increaseWebviewWidth: Bool
    public var materialSwitches: Bool
    public var removeMessageTail: Bool
    public var disableNotificationsDelay: Bool
    public var localPremium: Bool
    public var showChannelReactions: Bool
    public var showGroupReactions: Bool
    public var showPrivateChatReactions: Bool
    public var appIcon: String
    public var simpleQuotesAndReplies: Bool
    public var hideFastShare: Bool
    public var replaceBottomInfoWithIcons: Bool
    public var deletedMark: String
    public var editedMark: String
    public var unlimitedRecentStickers: Bool

    // Context menu visibility (0 = Hidden, 1 = Visible, 2 = VisibleWithModifier)
    public var showReactionsPanelInContextMenu: Int
    public var showViewsPanelInContextMenu: Int
    public var showHideMessageInContextMenu: Int
    public var showUserMessagesInContextMenu: Int
    public var showMessageDetailsInContextMenu: Int
    public var showRepeatMessageInContextMenu: Int
    public var showAddFilterInContextMenu: Int
    public var showReminderInContextMenu: Int
    public var showDeleteDownloadedInContextMenu: Int

    // Message field buttons
    public var showAttachButtonInMessageField: Bool
    public var showCommandsButtonInMessageField: Bool
    public var showEmojiButtonInMessageField: Bool
    public var showMicrophoneButtonInMessageField: Bool
    public var showAutoDeleteButtonInMessageField: Bool
    public var showGiftButtonInMessageField: Bool
    public var showAiEditorButtonInMessageField: Bool
    public var showAttachPopup: Bool
    public var showEmojiPopup: Bool

    // Drawer / tray toggles
    public var showMyProfileInDrawer: Bool
    public var showBotsInDrawer: Bool
    public var showNewGroupInDrawer: Bool
    public var showNewChannelInDrawer: Bool
    public var showContactsInDrawer: Bool
    public var showCallsInDrawer: Bool
    public var showSavedMessagesInDrawer: Bool
    public var showLReadToggleInDrawer: Bool
    public var showSReadToggleInDrawer: Bool
    public var showNightModeToggleInDrawer: Bool
    public var showGhostToggleInDrawer: Bool
    public var showStreamerToggleInDrawer: Bool
    public var showGhostToggleInTray: Bool
    public var showStreamerToggleInTray: Bool

    // General QoL
    public var monoFont: String
    public var hideNotificationCounters: Bool
    public var hideNotificationBadge: Bool
    public var hideAllChatsFolder: Bool
    public var channelBottomButton: Int
    public var quickAdminShortcuts: Bool
    public var quickAdminOnAvatarRightClick: Bool
    public var disableGreetingSticker: Bool
    public var showPeerId: Int
    public var showMessageSeconds: Bool
    public var showMessageShot: Bool
    public var filterZalgo: Bool
    public var stickerConfirmation: Bool
    public var gifConfirmation: Bool
    public var voiceConfirmation: Bool
    public var roundConfirmation: Bool
    public var forceCopy: Bool

    // Translator, privacy, URL hygiene
    public var translationProvider: String
    public var adaptiveCoverColor: Bool
    public var improveLinkPreviews: Bool
    public var crashReporting: Bool
    public var avatarCorners: Int
    public var singleCornerRadius: Bool
    public var streamerMode: Bool
    public var keepOriginalAfterTranslation: Bool
    public var deepLMode: String
    public var deepLFormality: String
    public var deepLxCustomApi: String
    public var llmApiFormat: String
    public var llmApiUrl: String
    public var llmModel: String
    public var llmSystemPrompt: String
    public var llmTemperature: Double
    public var llmUseContext: Bool
    public var showForwardedOriginalDate: Bool
    public var showPollVoteCountBeforeVote: Bool
    public var blockDangerousAutoDownload: Bool
    public var stripUrlTrackingParams: Bool
    public var linkPreviewRules: [AyuLinkPreviewRule]
    public var messageShotSettings: AyuMessageShotSettings

    public init() {
        self.ghostModeSettings = [:]
        self.useGlobalGhostMode = true

        self.saveDeletedMessages = true
        self.saveMessagesHistory = true
        self.saveForBots = false
        self.saveMediaInPrivateChats = true
        self.saveMediaInPublicGroups = false
        self.saveMediaInPrivateGroups = true
        self.saveMediaInPublicChannels = false
        self.saveMediaInPrivateChannels = true
        self.shadowBanIds = []
        self.filtersEnabled = false
        self.filtersEnabledInChats = false
        self.hideFromBlocked = false
        self.hideRepliesToBlocked = false
        self.semiTransparentDeletedMessages = false

        self.disableAds = true
        self.disableStories = false
        self.disableCustomBackgrounds = false
        self.hidePremiumStatuses = false
        self.showOnlyAddedEmojisAndStickers = false
        self.collapseSimilarChannels = true
        self.hideSimilarChannels = false
        self.messageBubbleRadius = 16
        self.disableOpenLinkWarning = false
        self.wideMultiplier = 1.0
        self.spoofWebviewAsAndroid = false
        self.increaseWebviewHeight = false
        self.increaseWebviewWidth = false
        self.materialSwitches = true
        self.removeMessageTail = false
        self.disableNotificationsDelay = false
        self.localPremium = false
        self.showChannelReactions = true
        self.showGroupReactions = true
        self.showPrivateChatReactions = true
        self.appIcon = "default"
        self.simpleQuotesAndReplies = false
        self.hideFastShare = false
        self.replaceBottomInfoWithIcons = true
        self.deletedMark = "🧹"
        self.editedMark = "edited"
        self.unlimitedRecentStickers = false

        self.showReactionsPanelInContextMenu = 1
        self.showViewsPanelInContextMenu = 1
        self.showHideMessageInContextMenu = 0
        self.showUserMessagesInContextMenu = 2
        self.showMessageDetailsInContextMenu = 2
        self.showRepeatMessageInContextMenu = 0
        self.showAddFilterInContextMenu = 1
        self.showReminderInContextMenu = 1
        self.showDeleteDownloadedInContextMenu = 2

        self.showAttachButtonInMessageField = true
        self.showCommandsButtonInMessageField = true
        self.showEmojiButtonInMessageField = true
        self.showMicrophoneButtonInMessageField = true
        self.showAutoDeleteButtonInMessageField = true
        self.showGiftButtonInMessageField = true
        self.showAiEditorButtonInMessageField = true
        self.showAttachPopup = true
        self.showEmojiPopup = true

        self.showMyProfileInDrawer = true
        self.showBotsInDrawer = true
        self.showNewGroupInDrawer = true
        self.showNewChannelInDrawer = true
        self.showContactsInDrawer = true
        self.showCallsInDrawer = true
        self.showSavedMessagesInDrawer = true
        self.showLReadToggleInDrawer = false
        self.showSReadToggleInDrawer = true
        self.showNightModeToggleInDrawer = true
        self.showGhostToggleInDrawer = true
        self.showStreamerToggleInDrawer = false
        self.showGhostToggleInTray = true
        self.showStreamerToggleInTray = false

        self.monoFont = ""
        self.hideNotificationCounters = false
        self.hideNotificationBadge = false
        self.hideAllChatsFolder = false
        self.channelBottomButton = 2
        self.quickAdminShortcuts = true
        self.quickAdminOnAvatarRightClick = true
        self.disableGreetingSticker = false
        self.showPeerId = 2
        self.showMessageSeconds = false
        self.showMessageShot = true
        self.filterZalgo = false
        self.stickerConfirmation = false
        self.gifConfirmation = false
        self.voiceConfirmation = false
        self.roundConfirmation = false
        self.forceCopy = false

        self.translationProvider = "telegram"
        self.adaptiveCoverColor = true
        self.improveLinkPreviews = false
        self.crashReporting = true
        self.avatarCorners = Self.maxAvatarCorners
        self.singleCornerRadius = false
        self.streamerMode = false
        self.keepOriginalAfterTranslation = false
        self.deepLMode = "free"
        self.deepLFormality = "default"
        self.deepLxCustomApi = ""
        self.llmApiFormat = "openai_chat"
        self.llmApiUrl = "https://api.openai.com/v1"
        self.llmModel = "gpt-4.1-mini"
        self.llmSystemPrompt = ""
        self.llmTemperature = 0.3
        self.llmUseContext = false
        self.showForwardedOriginalDate = false
        self.showPollVoteCountBeforeVote = false
        self.blockDangerousAutoDownload = false
        self.stripUrlTrackingParams = false
        self.linkPreviewRules = Self.defaultLinkPreviewRules
        self.messageShotSettings = AyuMessageShotSettings()
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.ghostModeSettings = try container.decodeIfPresent([String: AyuGhostModeAccountSettings].self, forKey: .ghostModeSettings) ?? self.ghostModeSettings
        self.useGlobalGhostMode = try container.decodeIfPresent(Bool.self, forKey: .useGlobalGhostMode) ?? self.useGlobalGhostMode

        self.saveDeletedMessages = try container.decodeIfPresent(Bool.self, forKey: .saveDeletedMessages) ?? self.saveDeletedMessages
        self.saveMessagesHistory = try container.decodeIfPresent(Bool.self, forKey: .saveMessagesHistory) ?? self.saveMessagesHistory
        self.saveForBots = try container.decodeIfPresent(Bool.self, forKey: .saveForBots) ?? self.saveForBots
        self.saveMediaInPrivateChats = try container.decodeIfPresent(Bool.self, forKey: .saveMediaInPrivateChats) ?? self.saveMediaInPrivateChats
        self.saveMediaInPublicGroups = try container.decodeIfPresent(Bool.self, forKey: .saveMediaInPublicGroups) ?? self.saveMediaInPublicGroups
        self.saveMediaInPrivateGroups = try container.decodeIfPresent(Bool.self, forKey: .saveMediaInPrivateGroups) ?? self.saveMediaInPrivateGroups
        self.saveMediaInPublicChannels = try container.decodeIfPresent(Bool.self, forKey: .saveMediaInPublicChannels) ?? self.saveMediaInPublicChannels
        self.saveMediaInPrivateChannels = try container.decodeIfPresent(Bool.self, forKey: .saveMediaInPrivateChannels) ?? self.saveMediaInPrivateChannels
        self.shadowBanIds = try container.decodeIfPresent([Int64].self, forKey: .shadowBanIds) ?? self.shadowBanIds
        self.filtersEnabled = try container.decodeIfPresent(Bool.self, forKey: .filtersEnabled) ?? self.filtersEnabled
        self.filtersEnabledInChats = try container.decodeIfPresent(Bool.self, forKey: .filtersEnabledInChats) ?? self.filtersEnabledInChats
        self.hideFromBlocked = try container.decodeIfPresent(Bool.self, forKey: .hideFromBlocked) ?? self.hideFromBlocked
        self.hideRepliesToBlocked = try container.decodeIfPresent(Bool.self, forKey: .hideRepliesToBlocked) ?? self.hideRepliesToBlocked
        self.semiTransparentDeletedMessages = try container.decodeIfPresent(Bool.self, forKey: .semiTransparentDeletedMessages) ?? self.semiTransparentDeletedMessages

        self.disableAds = try container.decodeIfPresent(Bool.self, forKey: .disableAds) ?? self.disableAds
        self.disableStories = try container.decodeIfPresent(Bool.self, forKey: .disableStories) ?? self.disableStories
        self.disableCustomBackgrounds = try container.decodeIfPresent(Bool.self, forKey: .disableCustomBackgrounds) ?? self.disableCustomBackgrounds
        self.hidePremiumStatuses = try container.decodeIfPresent(Bool.self, forKey: .hidePremiumStatuses) ?? self.hidePremiumStatuses
        self.showOnlyAddedEmojisAndStickers = try container.decodeIfPresent(Bool.self, forKey: .showOnlyAddedEmojisAndStickers) ?? self.showOnlyAddedEmojisAndStickers
        self.collapseSimilarChannels = try container.decodeIfPresent(Bool.self, forKey: .collapseSimilarChannels) ?? self.collapseSimilarChannels
        self.hideSimilarChannels = try container.decodeIfPresent(Bool.self, forKey: .hideSimilarChannels) ?? self.hideSimilarChannels
        self.messageBubbleRadius = try container.decodeIfPresent(Int.self, forKey: .messageBubbleRadius) ?? self.messageBubbleRadius
        self.disableOpenLinkWarning = try container.decodeIfPresent(Bool.self, forKey: .disableOpenLinkWarning) ?? self.disableOpenLinkWarning
        self.wideMultiplier = try container.decodeIfPresent(Double.self, forKey: .wideMultiplier) ?? self.wideMultiplier
        self.spoofWebviewAsAndroid = try container.decodeIfPresent(Bool.self, forKey: .spoofWebviewAsAndroid) ?? self.spoofWebviewAsAndroid
        self.increaseWebviewHeight = try container.decodeIfPresent(Bool.self, forKey: .increaseWebviewHeight) ?? self.increaseWebviewHeight
        self.increaseWebviewWidth = try container.decodeIfPresent(Bool.self, forKey: .increaseWebviewWidth) ?? self.increaseWebviewWidth
        self.materialSwitches = try container.decodeIfPresent(Bool.self, forKey: .materialSwitches) ?? self.materialSwitches
        self.removeMessageTail = try container.decodeIfPresent(Bool.self, forKey: .removeMessageTail) ?? self.removeMessageTail
        self.disableNotificationsDelay = try container.decodeIfPresent(Bool.self, forKey: .disableNotificationsDelay) ?? self.disableNotificationsDelay
        self.localPremium = try container.decodeIfPresent(Bool.self, forKey: .localPremium) ?? self.localPremium
        self.showChannelReactions = try container.decodeIfPresent(Bool.self, forKey: .showChannelReactions) ?? self.showChannelReactions
        self.showGroupReactions = try container.decodeIfPresent(Bool.self, forKey: .showGroupReactions) ?? self.showGroupReactions
        self.showPrivateChatReactions = try container.decodeIfPresent(Bool.self, forKey: .showPrivateChatReactions) ?? self.showPrivateChatReactions
        self.appIcon = try container.decodeIfPresent(String.self, forKey: .appIcon) ?? self.appIcon
        self.simpleQuotesAndReplies = try container.decodeIfPresent(Bool.self, forKey: .simpleQuotesAndReplies) ?? self.simpleQuotesAndReplies
        self.hideFastShare = try container.decodeIfPresent(Bool.self, forKey: .hideFastShare) ?? self.hideFastShare
        self.replaceBottomInfoWithIcons = try container.decodeIfPresent(Bool.self, forKey: .replaceBottomInfoWithIcons) ?? self.replaceBottomInfoWithIcons
        self.deletedMark = try container.decodeIfPresent(String.self, forKey: .deletedMark) ?? self.deletedMark
        self.editedMark = try container.decodeIfPresent(String.self, forKey: .editedMark) ?? self.editedMark
        self.unlimitedRecentStickers = try container.decodeIfPresent(Bool.self, forKey: .unlimitedRecentStickers) ?? self.unlimitedRecentStickers

        self.showReactionsPanelInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showReactionsPanelInContextMenu) ?? self.showReactionsPanelInContextMenu
        self.showViewsPanelInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showViewsPanelInContextMenu) ?? self.showViewsPanelInContextMenu
        self.showHideMessageInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showHideMessageInContextMenu) ?? self.showHideMessageInContextMenu
        self.showUserMessagesInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showUserMessagesInContextMenu) ?? self.showUserMessagesInContextMenu
        self.showMessageDetailsInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showMessageDetailsInContextMenu) ?? self.showMessageDetailsInContextMenu
        self.showRepeatMessageInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showRepeatMessageInContextMenu) ?? self.showRepeatMessageInContextMenu
        self.showAddFilterInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showAddFilterInContextMenu) ?? self.showAddFilterInContextMenu
        self.showReminderInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showReminderInContextMenu) ?? self.showReminderInContextMenu
        self.showDeleteDownloadedInContextMenu = try container.decodeIfPresent(Int.self, forKey: .showDeleteDownloadedInContextMenu) ?? self.showDeleteDownloadedInContextMenu

        self.showAttachButtonInMessageField = try container.decodeIfPresent(Bool.self, forKey: .showAttachButtonInMessageField) ?? self.showAttachButtonInMessageField
        self.showCommandsButtonInMessageField = try container.decodeIfPresent(Bool.self, forKey: .showCommandsButtonInMessageField) ?? self.showCommandsButtonInMessageField
        self.showEmojiButtonInMessageField = try container.decodeIfPresent(Bool.self, forKey: .showEmojiButtonInMessageField) ?? self.showEmojiButtonInMessageField
        self.showMicrophoneButtonInMessageField = try container.decodeIfPresent(Bool.self, forKey: .showMicrophoneButtonInMessageField) ?? self.showMicrophoneButtonInMessageField
        self.showAutoDeleteButtonInMessageField = try container.decodeIfPresent(Bool.self, forKey: .showAutoDeleteButtonInMessageField) ?? self.showAutoDeleteButtonInMessageField
        self.showGiftButtonInMessageField = try container.decodeIfPresent(Bool.self, forKey: .showGiftButtonInMessageField) ?? self.showGiftButtonInMessageField
        self.showAiEditorButtonInMessageField = try container.decodeIfPresent(Bool.self, forKey: .showAiEditorButtonInMessageField) ?? self.showAiEditorButtonInMessageField
        self.showAttachPopup = try container.decodeIfPresent(Bool.self, forKey: .showAttachPopup) ?? self.showAttachPopup
        self.showEmojiPopup = try container.decodeIfPresent(Bool.self, forKey: .showEmojiPopup) ?? self.showEmojiPopup

        self.showMyProfileInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showMyProfileInDrawer) ?? self.showMyProfileInDrawer
        self.showBotsInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showBotsInDrawer) ?? self.showBotsInDrawer
        self.showNewGroupInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showNewGroupInDrawer) ?? self.showNewGroupInDrawer
        self.showNewChannelInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showNewChannelInDrawer) ?? self.showNewChannelInDrawer
        self.showContactsInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showContactsInDrawer) ?? self.showContactsInDrawer
        self.showCallsInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showCallsInDrawer) ?? self.showCallsInDrawer
        self.showSavedMessagesInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showSavedMessagesInDrawer) ?? self.showSavedMessagesInDrawer
        self.showLReadToggleInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showLReadToggleInDrawer) ?? self.showLReadToggleInDrawer
        self.showSReadToggleInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showSReadToggleInDrawer) ?? self.showSReadToggleInDrawer
        self.showNightModeToggleInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showNightModeToggleInDrawer) ?? self.showNightModeToggleInDrawer
        self.showGhostToggleInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showGhostToggleInDrawer) ?? self.showGhostToggleInDrawer
        self.showStreamerToggleInDrawer = try container.decodeIfPresent(Bool.self, forKey: .showStreamerToggleInDrawer) ?? self.showStreamerToggleInDrawer
        self.showGhostToggleInTray = try container.decodeIfPresent(Bool.self, forKey: .showGhostToggleInTray) ?? self.showGhostToggleInTray
        self.showStreamerToggleInTray = try container.decodeIfPresent(Bool.self, forKey: .showStreamerToggleInTray) ?? self.showStreamerToggleInTray

        self.monoFont = try container.decodeIfPresent(String.self, forKey: .monoFont) ?? self.monoFont
        self.hideNotificationCounters = try container.decodeIfPresent(Bool.self, forKey: .hideNotificationCounters) ?? self.hideNotificationCounters
        self.hideNotificationBadge = try container.decodeIfPresent(Bool.self, forKey: .hideNotificationBadge) ?? self.hideNotificationBadge
        self.hideAllChatsFolder = try container.decodeIfPresent(Bool.self, forKey: .hideAllChatsFolder) ?? self.hideAllChatsFolder
        self.channelBottomButton = try container.decodeIfPresent(Int.self, forKey: .channelBottomButton) ?? self.channelBottomButton
        self.quickAdminShortcuts = try container.decodeIfPresent(Bool.self, forKey: .quickAdminShortcuts) ?? self.quickAdminShortcuts
        self.quickAdminOnAvatarRightClick = try container.decodeIfPresent(Bool.self, forKey: .quickAdminOnAvatarRightClick) ?? self.quickAdminOnAvatarRightClick
        self.disableGreetingSticker = try container.decodeIfPresent(Bool.self, forKey: .disableGreetingSticker) ?? self.disableGreetingSticker
        self.showPeerId = try container.decodeIfPresent(Int.self, forKey: .showPeerId) ?? self.showPeerId
        self.showMessageSeconds = try container.decodeIfPresent(Bool.self, forKey: .showMessageSeconds) ?? self.showMessageSeconds
        self.showMessageShot = try container.decodeIfPresent(Bool.self, forKey: .showMessageShot) ?? self.showMessageShot
        self.filterZalgo = try container.decodeIfPresent(Bool.self, forKey: .filterZalgo) ?? self.filterZalgo
        self.stickerConfirmation = try container.decodeIfPresent(Bool.self, forKey: .stickerConfirmation) ?? self.stickerConfirmation
        self.gifConfirmation = try container.decodeIfPresent(Bool.self, forKey: .gifConfirmation) ?? self.gifConfirmation
        self.voiceConfirmation = try container.decodeIfPresent(Bool.self, forKey: .voiceConfirmation) ?? self.voiceConfirmation
        self.roundConfirmation = try container.decodeIfPresent(Bool.self, forKey: .roundConfirmation) ?? self.roundConfirmation
        self.forceCopy = try container.decodeIfPresent(Bool.self, forKey: .forceCopy) ?? self.forceCopy

        self.translationProvider = try container.decodeIfPresent(String.self, forKey: .translationProvider) ?? self.translationProvider
        self.adaptiveCoverColor = try container.decodeIfPresent(Bool.self, forKey: .adaptiveCoverColor) ?? self.adaptiveCoverColor
        self.improveLinkPreviews = try container.decodeIfPresent(Bool.self, forKey: .improveLinkPreviews) ?? self.improveLinkPreviews
        self.crashReporting = try container.decodeIfPresent(Bool.self, forKey: .crashReporting) ?? self.crashReporting
        self.avatarCorners = try container.decodeIfPresent(Int.self, forKey: .avatarCorners) ?? self.avatarCorners
        self.singleCornerRadius = try container.decodeIfPresent(Bool.self, forKey: .singleCornerRadius) ?? self.singleCornerRadius
        self.streamerMode = try container.decodeIfPresent(Bool.self, forKey: .streamerMode) ?? self.streamerMode
        self.keepOriginalAfterTranslation = try container.decodeIfPresent(Bool.self, forKey: .keepOriginalAfterTranslation) ?? self.keepOriginalAfterTranslation
        self.deepLMode = try container.decodeIfPresent(String.self, forKey: .deepLMode) ?? self.deepLMode
        self.deepLFormality = try container.decodeIfPresent(String.self, forKey: .deepLFormality) ?? self.deepLFormality
        self.deepLxCustomApi = try container.decodeIfPresent(String.self, forKey: .deepLxCustomApi) ?? self.deepLxCustomApi
        self.llmApiFormat = try container.decodeIfPresent(String.self, forKey: .llmApiFormat) ?? self.llmApiFormat
        self.llmApiUrl = try container.decodeIfPresent(String.self, forKey: .llmApiUrl) ?? self.llmApiUrl
        self.llmModel = try container.decodeIfPresent(String.self, forKey: .llmModel) ?? self.llmModel
        self.llmSystemPrompt = try container.decodeIfPresent(String.self, forKey: .llmSystemPrompt) ?? self.llmSystemPrompt
        self.llmTemperature = try container.decodeIfPresent(Double.self, forKey: .llmTemperature) ?? self.llmTemperature
        self.llmUseContext = try container.decodeIfPresent(Bool.self, forKey: .llmUseContext) ?? self.llmUseContext
        self.showForwardedOriginalDate = try container.decodeIfPresent(Bool.self, forKey: .showForwardedOriginalDate) ?? self.showForwardedOriginalDate
        self.showPollVoteCountBeforeVote = try container.decodeIfPresent(Bool.self, forKey: .showPollVoteCountBeforeVote) ?? self.showPollVoteCountBeforeVote
        self.blockDangerousAutoDownload = try container.decodeIfPresent(Bool.self, forKey: .blockDangerousAutoDownload) ?? self.blockDangerousAutoDownload
        self.stripUrlTrackingParams = try container.decodeIfPresent(Bool.self, forKey: .stripUrlTrackingParams) ?? self.stripUrlTrackingParams
        self.linkPreviewRules = try container.decodeIfPresent([AyuLinkPreviewRule].self, forKey: .linkPreviewRules) ?? self.linkPreviewRules
        self.messageShotSettings = try container.decodeIfPresent(AyuMessageShotSettings.self, forKey: .messageShotSettings) ?? self.messageShotSettings

        self.validateValues()
    }

    public mutating func validateValues() {
        for key in self.ghostModeSettings.keys {
            self.ghostModeSettings[key]?.validateValues()
        }

        if self.showPeerId < 0 || self.showPeerId > 2 {
            self.showPeerId = 2
        }
        if self.channelBottomButton < 0 || self.channelBottomButton > 2 {
            self.channelBottomButton = 2
        }

        func validateContextMenu(_ value: inout Int, defaultValue: Int) {
            if value < 0 || value > 2 {
                value = defaultValue
            }
        }
        validateContextMenu(&self.showReactionsPanelInContextMenu, defaultValue: 1)
        validateContextMenu(&self.showViewsPanelInContextMenu, defaultValue: 1)
        validateContextMenu(&self.showHideMessageInContextMenu, defaultValue: 0)
        validateContextMenu(&self.showUserMessagesInContextMenu, defaultValue: 2)
        validateContextMenu(&self.showMessageDetailsInContextMenu, defaultValue: 2)
        validateContextMenu(&self.showRepeatMessageInContextMenu, defaultValue: 0)
        validateContextMenu(&self.showAddFilterInContextMenu, defaultValue: 1)
        validateContextMenu(&self.showReminderInContextMenu, defaultValue: 1)
        validateContextMenu(&self.showDeleteDownloadedInContextMenu, defaultValue: 2)

        if !self.llmTemperature.isFinite || self.llmTemperature < 0.0 || self.llmTemperature > 2.0 {
            self.llmTemperature = 0.3
        }
        if self.messageBubbleRadius < 0 || self.messageBubbleRadius > 16 {
            self.messageBubbleRadius = 16
        }
        if !self.wideMultiplier.isFinite || self.wideMultiplier < 0.5 || self.wideMultiplier > 4.0 {
            self.wideMultiplier = 1.0
        }
        if self.avatarCorners < 0 || self.avatarCorners > Self.maxAvatarCorners {
            self.avatarCorners = Self.maxAvatarCorners
        }

        if !Self.validTranslationProviders.contains(self.translationProvider) {
            self.translationProvider = "telegram"
        }
        if !Self.validDeepLModes.contains(self.deepLMode) {
            self.deepLMode = "free"
        }
        if !Self.validDeepLFormality.contains(self.deepLFormality) {
            self.deepLFormality = "default"
        }
        if !Self.validLlmApiFormats.contains(self.llmApiFormat) {
            self.llmApiFormat = "openai_chat"
        }

        self.deepLxCustomApi = self.deepLxCustomApi.trimmingCharacters(in: .whitespacesAndNewlines)
        self.llmApiUrl = self.llmApiUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        self.llmModel = self.llmModel.trimmingCharacters(in: .whitespacesAndNewlines)

        self.linkPreviewRules = self.linkPreviewRules.compactMap { rule in
            let trimmedMatch = rule.match.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedReplacement = rule.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedMatch.isEmpty, !trimmedReplacement.isEmpty else {
                return nil
            }
            return AyuLinkPreviewRule(
                match: trimmedMatch,
                replacement: trimmedReplacement,
                isRegex: rule.isRegex,
                enabled: rule.enabled
            )
        }

        self.messageShotSettings.validateValues()
    }
}

public struct AyuSettingsStorage: Sendable {
    public let settingsFileURL: URL

    public init(settingsFileURL: URL) {
        self.settingsFileURL = settingsFileURL
    }

    /// Resolves the shared AyuGram data directory:
    /// 1. App Group container `group.<bundleId>/ayugram/` when available (standard & TrollStore builds).
    /// 2. Application Support fallback `Application Support/ayugram/` for LiveContainer or unentitled sideloads.
    public static func resolveAyuDirectory(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "one.ayugram.ios",
        fileManager: FileManager = .default
    ) -> URL {
        let appGroupId = "group.\(bundleIdentifier)"
        if let groupContainer = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupId) {
            return groupContainer.appendingPathComponent("ayugram", isDirectory: true)
        }
        if let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            return appSupport.appendingPathComponent("ayugram", isDirectory: true)
        }
        return fileManager.temporaryDirectory.appendingPathComponent("ayugram", isDirectory: true)
    }

    public static func historyDatabaseURL(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "one.ayugram.ios",
        fileManager: FileManager = .default
    ) -> URL {
        return Self.resolveAyuDirectory(bundleIdentifier: bundleIdentifier, fileManager: fileManager)
            .appendingPathComponent("history.sqlite", isDirectory: false)
    }

    public static func mediaArchiveDirectoryURL(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "one.ayugram.ios",
        fileManager: FileManager = .default
    ) -> URL {
        return Self.resolveAyuDirectory(bundleIdentifier: bundleIdentifier, fileManager: fileManager)
            .appendingPathComponent("media", isDirectory: true)
    }

    public var ayuDirectoryURL: URL {
        return self.settingsFileURL.deletingLastPathComponent()
    }

    public var historyDatabaseURL: URL {
        return self.ayuDirectoryURL.appendingPathComponent("history.sqlite", isDirectory: false)
    }

    public var mediaArchiveDirectoryURL: URL {
        return self.ayuDirectoryURL.appendingPathComponent("media", isDirectory: true)
    }

    public init(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "one.ayugram.ios",
        fileManager: FileManager = .default
    ) {
        let directory = Self.resolveAyuDirectory(bundleIdentifier: bundleIdentifier, fileManager: fileManager)
        self.settingsFileURL = directory.appendingPathComponent("settings.json", isDirectory: false)
    }

    public func load(fileManager: FileManager = .default) -> AyuConfiguration {
        guard fileManager.fileExists(atPath: self.settingsFileURL.path),
              let data = try? Data(contentsOf: self.settingsFileURL) else {
            return AyuConfiguration()
        }
        if let decoded = try? JSONDecoder().decode(AyuConfiguration.self, from: data) {
            var config = decoded
            config.validateValues()
            return config
        }
        return AyuConfiguration()
    }

    public func save(_ configuration: AyuConfiguration, fileManager: FileManager = .default) throws {
        var sanitized = configuration
        sanitized.validateValues()
        let directory = self.settingsFileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(sanitized)
        try data.write(to: self.settingsFileURL, options: [.atomic])
    }
}
