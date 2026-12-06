import Foundation

/// Supported UI languages for AyuGram-iOS localization.
public enum AyuLanguage: String, CaseIterable, Equatable, Hashable, Sendable {
    case en = "en"
    case zhHans = "zh-hans"
    case ru = "ru"

    /// Resolves a Telegram or BCP-47 language code to an `AyuLanguage`, or `nil` if unsupported.
    ///
    /// Normalization trims whitespace, lowercases, replaces `_` with `-`, and repeatedly strips
    /// trailing `-raw` and `-beta` Telegram localization suffixes. All Chinese variants (`zh`,
    /// `zh-hans`, `zh-cn`, `zh-sg`, `zh-hant`, `zh-tw`, `zh-hk`, `zh-mo`, etc.) map cleanly to
    /// `.zhHans` so Chinese-speaking users never fall back to English.
    public static func resolve(languageCode: String?) -> AyuLanguage? {
        guard let raw = languageCode else {
            return nil
        }
        var normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")

        while true {
            if normalized.hasSuffix("-raw") {
                normalized = String(normalized.dropLast(4))
            } else if normalized.hasSuffix("-beta") {
                normalized = String(normalized.dropLast(5))
            } else {
                break
            }
        }

        guard !normalized.isEmpty else {
            return nil
        }

        if normalized == "zh" || normalized.hasPrefix("zh-") {
            return .zhHans
        }
        if normalized == "ru" || normalized.hasPrefix("ru-") {
            return .ru
        }
        if normalized == "en" || normalized.hasPrefix("en-") {
            return .en
        }
        return nil
    }

    /// Resolves the effective `AyuLanguage` from primary and optional secondary Telegram language
    /// codes, inspecting `fallbackLocaleIdentifiers` only when `primaryCode` is `nil` or empty,
    /// and defaulting to `.en` otherwise.
    public static func resolve(
        primaryCode: String?,
        secondaryCode: String? = nil,
        fallbackLocaleIdentifiers: [String] = Locale.preferredLanguages
    ) -> AyuLanguage {
        if let resolvedPrimary = Self.resolve(languageCode: primaryCode) {
            return resolvedPrimary
        }
        if let resolvedSecondary = Self.resolve(languageCode: secondaryCode) {
            return resolvedSecondary
        }

        let trimmedPrimary = primaryCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedPrimary.isEmpty {
            for identifier in fallbackLocaleIdentifiers {
                if let resolvedFallback = Self.resolve(languageCode: identifier) {
                    return resolvedFallback
                }
            }
        }

        return .en
    }
}

/// Compile-time-checked localization keys covering M1, M2, and M3 surfaces.
public enum AyuL10nKey: String, CaseIterable, Equatable, Hashable, Sendable {
    // MARK: - General / Actions
    case preferencesTitle
    case done
    case cancel
    case save
    case delete
    case clear
    case reset
    case copy
    case copied
    case copiedValue
    case edit
    case add
    case ok
    case none
    case on
    case off
    case enabled
    case disabled
    case active
    case partial
    case error
    case success
    case couldNotSaveSetting
    case close

    // MARK: - Settings Row & Badges
    case settingsBadgeGhost
    case settingsBadgeStream
    case settingsBadgeGhostStream
    case quickToggleGhostTurnedOn
    case quickToggleGhostTurnedOff
    case quickToggleStreamerTurnedOn
    case quickToggleStreamerTurnedOff
    case quickMenuToggleGhost
    case quickMenuToggleStreamer
    case quickMenuOpenPreferences
    case quickToggleAccessibilityLabel

    // MARK: - Sections (Preferences)
    case sectionGhostMode
    case sectionGhostModeFooter
    case sectionStreamerAndQuickToggles
    case sectionStreamerAndQuickTogglesFooter
    case sectionAntiDeleteAndHistory
    case sectionAntiDeleteAndHistoryFooter
    case sectionFiltersAndBlocking
    case sectionFiltersAndBlockingFooter
    case sectionTranslator
    case sectionTranslatorFooter
    case sectionUrlHygiene
    case sectionUrlHygieneFooter
    case sectionAppearanceAndSideload
    case sectionAppearanceAndSideloadFooter
    case sectionChatAndInspector
    case sectionChatAndInspectorFooter
    case sectionBackupAndRestore
    case sectionBackupAndRestoreFooter

    // MARK: - Ghost Mode
    case ghostModeTitle
    case ghostStatusAllEnabled
    case ghostStatusLockedPreserved
    case ghostStatusPartial
    case ghostStatusOff
    case ghostFlagDontReadMessages
    case ghostFlagDontReadMessagesSub
    case ghostFlagDontSendOnline
    case ghostFlagDontSendOnlineSub
    case ghostFlagDontSendTyping
    case ghostFlagDontSendTypingSub
    case ghostFlagDontReadStories
    case ghostFlagDontReadStoriesSub
    case ghostFlagSendOfflineAfterOnline
    case ghostFlagSendOfflineAfterOnlineSub
    case ghostGlobalMode
    case ghostGlobalModeShared
    case ghostGlobalModePerAccount
    case ghostMarkReadAfterAction
    case ghostMarkReadAfterActionSub
    case ghostUseScheduledMessages
    case ghostUseScheduledMessagesSub
    case ghostSendWithoutSound
    case sendWithoutSoundNever
    case sendWithoutSoundInGhost
    case sendWithoutSoundAlways
    case ghostToggleFailed

    // MARK: - Streamer Mode & Quick Toggles
    case streamerModeTitle
    case streamerModeSubtitle
    case showGhostToggleInChatList
    case showGhostToggleInChatListSub
    case showStreamerToggleInChatList
    case showStreamerToggleInChatListSub
    case hideNotificationBadge
    case hideNotificationBadgeSub
    case hideNotificationCounters
    case hideNotificationCountersSub
    case streamerHiddenPhonePlaceholder

    // MARK: - Anti-Delete & History
    case saveDeletedMessages
    case saveDeletedMessagesSub
    case saveMessagesHistory
    case saveMessagesHistorySub
    case saveForBots
    case saveForBotsSub
    case semiTransparentDeleted
    case semiTransparentDeletedSub
    case deletedMark
    case deletedMarkPrompt
    case editedMark
    case editedMarkPrompt
    case archiveMediaPrivateChats
    case archiveMediaPrivateGroups
    case archiveMediaPublicGroups
    case archiveMediaPrivateChannels
    case archiveMediaPublicChannels
    case browseDeletedArchive
    case clearSavedHistory
    case clearSavedHistoryConfirmTitle
    case clearSavedHistoryConfirmMessage
    case historyCleared
    case marksPreviewDeletedSample
    case marksPreviewEditedSample
    case storageStatsSummary
    case storageStatsDetail

    // MARK: - Filters & Blocking
    case enableFilters
    case enableFiltersSub
    case filtersEnabledInChats
    case filtersEnabledInChatsSub
    case hideFromBlocked
    case hideFromBlockedSub
    case hideRepliesToBlocked
    case hideRepliesToBlockedSub
    case filterZalgo
    case filterZalgoSub
    case addFilterInContextMenu
    case manageRegexFilters
    case shadowBanList
    case filtersCountActive
    case shadowBanCountPeers
    case filtersTitle
    case filtersGlobalSection
    case filtersChatSection
    case filtersExclusionsSection
    case filtersLiveTesterSection
    case filtersAddTitle
    case filtersEditTitle
    case filtersPatternPlaceholder
    case filtersCaseInsensitive
    case filtersReversed
    case filtersScopeGlobal
    case filtersScopeThisChat
    case filtersInvalidRegex
    case filtersTestMatchesHide
    case filtersTestMatchesAllow
    case filtersTestNoMatchHide
    case filtersTestNoMatchAllow
    case filtersClearAll
    case filtersCleared
    case filtersExportV2
    case filtersImportV2
    case filtersImported
    case shadowBanTitle
    case shadowBanAddTitle
    case shadowBanAddPrompt
    case shadowBanEmpty
    case shadowBanUser
    case shadowBanChannel
    case quickAddFilterTitle
    case quickAddFilterMessage
    case quickAddFilterAsLiteral
    case quickAddFilterAsRegex
    case quickAddFilterSaved

    // MARK: - Translator
    case translatorTitle
    case translationProvider
    case keepOriginalAfterTranslation
    case keepOriginalAfterTranslationSub
    case providerTelegram
    case providerGoogle
    case providerYandex
    case providerNative
    case providerDeepL
    case providerLlm
    case deepLSection
    case deepLMode
    case deepLModeFree
    case deepLModePro
    case deepLModeDeepLX
    case deepLFormality
    case deepLFormalityDefault
    case deepLFormalityMore
    case deepLFormalityLess
    case deepLxCustomApi
    case deepLApiKey
    case llmSection
    case llmApiFormat
    case llmFormatOpenAiChat
    case llmFormatOpenAiResponses
    case llmFormatAnthropic
    case llmFormatCustom
    case llmApiUrl
    case llmModel
    case llmFetchModels
    case llmTemperature
    case llmSystemPrompt
    case llmUseContext
    case llmUseContextSub
    case llmApiKeys
    case translatorDiagnosticsSection
    case translatorTestConnection
    case translatorTesting
    case translatorClearCache
    case translatorCacheCleared
    case secretNotSet
    case secretConfigured
    case secretConfiguredCount
    case secretConfiguredMasked

    // MARK: - URL Hygiene
    case stripUrlTrackingParams
    case stripUrlTrackingParamsSub
    case improveLinkPreviews
    case improveLinkPreviewsSub
    case disableOpenLinkWarning
    case disableOpenLinkWarningSub
    case linkPreviewRulesTitle
    case linkPreviewRulesCount
    case linkPreviewAddRule
    case linkPreviewEditRaw
    case linkPreviewResetDefaults
    case linkPreviewLiveTester
    case linkPreviewHostRule
    case linkPreviewRegexRule

    // MARK: - Appearance, Icons & Sideload Diagnostics
    case appIconTitle
    case appIconDefault
    case appIconAyuDefault
    case appIconAyuDark
    case appIconAyuMonochrome
    case appIconAyuSunset
    case appIconAyuAurora
    case appIconAyuMinimal
    case appIconUnsupported
    case appIconChangeFailed
    case appIconUpdated
    case sideloadDiagnosticsTitle
    case sideloadDiagnosticsFooter
    case sideloadCopyReport
    case sideloadBundleId
    case sideloadAppGroup
    case sideloadStoragePath
    case sideloadStorageMode
    case sideloadStorageModeAppGroup
    case sideloadStorageModeFallback
    case sideloadStorageWritable
    case sideloadKeychain
    case sideloadAlternateIcons
    case sideloadExtensions
    case sideloadProfile
    case sideloadProfileFull
    case sideloadProfileMinimal
    case sideloadProfileFallback
    case sideloadAvailable
    case sideloadUnavailable
    case sideloadYes
    case sideloadNo

    // MARK: - Chat & Inspector + Context Menus
    case showMessageSeconds
    case showMessageSecondsSub
    case peerIdFormat
    case peerIdHidden
    case peerIdTelegramApi
    case peerIdBotApi
    case messageDetailsContextMenu
    case contextMenuHidden
    case contextMenuVisible
    case contextMenuExtended
    case forceCopyTitle
    case forceCopySubtitle
    case contextMenuEditHistory
    case contextMenuMessageDetails
    case contextMenuAddFilter
    case contextMenuShadowBan
    case contextMenuUnshadowBan
    case contextMenuShowFiltered
    case contextMenuHideFiltered
    case toastShadowBanned
    case toastUnshadowBanned
    case editHistoryTitle
    case editHistoryRevision
    case editHistoryCurrentVersion
    case editHistoryCopyAll
    case editHistoryEmpty
    case deletedArchiveTitle
    case deletedArchiveEmpty
    case messageDetailsTitle

    // MARK: - Backup & Restore
    case exportSettingsBackup
    case importSettingsBackup
    case resetSettings
    case resetSettingsConfirmTitle
    case resetSettingsConfirmMessage
    case settingsResetDone
    case backupImported
    case backupImportFailed
}

/// Zero-dependency, thread-safe trilingual localization engine (`en` / `zh-hans` / `ru`).
public final class AyuLocalization: @unchecked Sendable {
    public static let shared: AyuLocalization = {
        let env = ProcessInfo.processInfo.environment
        let isRunningTests = env["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        if isRunningTests {
            return AyuLocalization(initialLanguage: .en)
        }
        return AyuLocalization()
    }()

    public static let didChangeNotification = Notification.Name("one.ayugram.ios.languageDidChange")
    public static let languageUserInfoKey = "language"

    private let lock = NSLock()
    private var language: AyuLanguage
    private let notificationCenter: NotificationCenter

    public init(
        initialLanguage: AyuLanguage = AyuLanguage.resolve(primaryCode: nil, secondaryCode: nil),
        notificationCenter: NotificationCenter = .default
    ) {
        self.language = initialLanguage
        self.notificationCenter = notificationCenter
    }

    /// Returns the currently active localization language.
    public var currentLanguage: AyuLanguage {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.language
    }

    /// Resolves and applies the language from Telegram's primary/secondary language codes,
    /// posting `didChangeNotification` outside the lock if the effective language changed.
    public func syncLanguage(primaryCode: String?, secondaryCode: String? = nil) {
        let resolved = AyuLanguage.resolve(primaryCode: primaryCode, secondaryCode: secondaryCode)
        self.setLanguage(resolved)
    }

    /// Explicitly sets the active language and posts `didChangeNotification` outside the lock if changed.
    public func setLanguage(_ language: AyuLanguage) {
        self.lock.lock()
        let didChange = self.language != language
        self.language = language
        self.lock.unlock()

        if didChange {
            self.notificationCenter.post(
                name: Self.didChangeNotification,
                object: self,
                userInfo: [Self.languageUserInfoKey: language.rawValue]
            )
        }
    }

    /// Returns the localized string for `key` in `language` (or `currentLanguage` when `nil`).
    public func string(_ key: AyuL10nKey, language: AyuLanguage? = nil) -> String {
        let targetLanguage = language ?? self.currentLanguage
        return Self.lookup(key, language: targetLanguage)
    }

    /// Formats the localized template for `key` with the given arguments array.
    public func format(
        _ key: AyuL10nKey,
        language: AyuLanguage? = nil,
        arguments: [CVarArg]
    ) -> String {
        let template = self.string(key, language: language)
        guard !arguments.isEmpty else {
            return template
        }
        return String(format: template, arguments: arguments)
    }

    /// Formats the localized template for `key` with variadic arguments.
    public func format(
        _ key: AyuL10nKey,
        language: AyuLanguage? = nil,
        _ arguments: CVarArg...
    ) -> String {
        return self.format(key, language: language, arguments: arguments)
    }

    // MARK: - Static Shortcuts

    public static func string(_ key: AyuL10nKey, language: AyuLanguage? = nil) -> String {
        return Self.shared.string(key, language: language)
    }

    public static func format(
        _ key: AyuL10nKey,
        language: AyuLanguage? = nil,
        _ arguments: CVarArg...
    ) -> String {
        return Self.shared.format(key, language: language, arguments: arguments)
    }

    public static func syncLanguage(primaryCode: String?, secondaryCode: String? = nil) {
        Self.shared.syncLanguage(primaryCode: primaryCode, secondaryCode: secondaryCode)
    }

    /// Returns the full `[AyuL10nKey: String]` table for `language` (useful for verification & tests).
    public static func table(for language: AyuLanguage) -> [AyuL10nKey: String] {
        var result: [AyuL10nKey: String] = [:]
        result.reserveCapacity(AyuL10nKey.allCases.count)
        for key in AyuL10nKey.allCases {
            result[key] = Self.lookup(key, language: language)
        }
        return result
    }

    // MARK: - Compile-Time Exhaustive String Tables

    private static func lookup(_ key: AyuL10nKey, language: AyuLanguage) -> String {
        switch language {
        case .en:
            return Self.englishString(for: key)
        case .zhHans:
            return Self.simplifiedChineseString(for: key)
        case .ru:
            return Self.russianString(for: key)
        }
    }

    private static func englishString(for key: AyuL10nKey) -> String {
        switch key {
        // General / Actions
        case .preferencesTitle:
            return "AyuGram Preferences"
        case .done:
            return "Done"
        case .cancel:
            return "Cancel"
        case .save:
            return "Save"
        case .delete:
            return "Delete"
        case .clear:
            return "Clear"
        case .reset:
            return "Reset"
        case .copy:
            return "Copy"
        case .copied:
            return "Copied"
        case .copiedValue:
            return "Copied: %@"
        case .edit:
            return "Edit"
        case .add:
            return "Add"
        case .ok:
            return "OK"
        case .none:
            return "None"
        case .on:
            return "On"
        case .off:
            return "Off"
        case .enabled:
            return "Enabled"
        case .disabled:
            return "Disabled"
        case .active:
            return "Active"
        case .partial:
            return "Partial"
        case .error:
            return "Error"
        case .success:
            return "Success"
        case .couldNotSaveSetting:
            return "Could not save setting"
        case .close:
            return "Close"

        // Settings Row & Badges
        case .settingsBadgeGhost:
            return "GHOST"
        case .settingsBadgeStream:
            return "STREAM"
        case .settingsBadgeGhostStream:
            return "GHOST · STREAM"
        case .quickToggleGhostTurnedOn:
            return "Ghost Mode enabled"
        case .quickToggleGhostTurnedOff:
            return "Ghost Mode disabled"
        case .quickToggleStreamerTurnedOn:
            return "Streamer Mode enabled"
        case .quickToggleStreamerTurnedOff:
            return "Streamer Mode disabled"
        case .quickMenuToggleGhost:
            return "Toggle Ghost Mode"
        case .quickMenuToggleStreamer:
            return "Toggle Streamer Mode"
        case .quickMenuOpenPreferences:
            return "Open AyuGram Preferences"
        case .quickToggleAccessibilityLabel:
            return "AyuGram Quick Controls"

        // Sections (Preferences)
        case .sectionGhostMode:
            return "Ghost Mode"
        case .sectionGhostModeFooter:
            return "Suppress outgoing read receipts, online status, typing indicators, and story views. Tap a lock icon to keep a flag unchanged when toggling Ghost Mode."
        case .sectionStreamerAndQuickToggles:
            return "Streamer Mode & Quick Toggles"
        case .sectionStreamerAndQuickTogglesFooter:
            return "Mask your phone number, suppress in-app notification previews, and show quick privacy controls in the chat list."
        case .sectionAntiDeleteAndHistory:
            return "Anti-Delete & History"
        case .sectionAntiDeleteAndHistoryFooter:
            return "Store deleted messages, edit revisions, and archived media in a local encrypted SQLCipher database."
        case .sectionFiltersAndBlocking:
            return "Filters & Blocking"
        case .sectionFiltersAndBlockingFooter:
            return "Hide unwanted messages with regular expressions, Zalgo text filtering, blocked-user rules, and local Shadow Ban."
        case .sectionTranslator:
            return "Translator"
        case .sectionTranslatorFooter:
            return "Choose a translation provider including DeepL, DeepLX, and OpenAI or Anthropic LLM endpoints. API keys stay isolated in the Keychain."
        case .sectionUrlHygiene:
            return "URL Hygiene"
        case .sectionUrlHygieneFooter:
            return "Strip tracking query parameters, rewrite social links for richer previews, and control external link warnings."
        case .sectionAppearanceAndSideload:
            return "Appearance & Sideload"
        case .sectionAppearanceAndSideloadFooter:
            return "Customize the app icon and inspect App Group, Keychain, extension, and storage availability for sideloaded installs."
        case .sectionChatAndInspector:
            return "Chat & Inspector"
        case .sectionChatAndInspectorFooter:
            return "Show timestamps with seconds, display peer IDs, inspect raw message details, and enable Force Copy in restricted chats."
        case .sectionBackupAndRestore:
            return "Backup & Restore"
        case .sectionBackupAndRestoreFooter:
            return "Export or import AyuGram settings as JSON. API keys and Keychain secrets are never included in backups."

        // Ghost Mode
        case .ghostModeTitle:
            return "Ghost Mode"
        case .ghostStatusAllEnabled:
            return "Active — all %d protections enabled"
        case .ghostStatusLockedPreserved:
            return "Active (%@, locked flags preserved)"
        case .ghostStatusPartial:
            return "Partial (%@ protections active)"
        case .ghostStatusOff:
            return "Off — normal Telegram presence"
        case .ghostFlagDontReadMessages:
            return "Don't Read Messages"
        case .ghostFlagDontReadMessagesSub:
            return "Suppress outgoing read receipts while clearing locally"
        case .ghostFlagDontSendOnline:
            return "Don't Send Online"
        case .ghostFlagDontSendOnlineSub:
            return "Suppress online presence packets"
        case .ghostFlagDontSendTyping:
            return "Don't Send Typing/Upload"
        case .ghostFlagDontSendTypingSub:
            return "Hide typing, recording, and upload indicators"
        case .ghostFlagDontReadStories:
            return "Don't Read Stories"
        case .ghostFlagDontReadStoriesSub:
            return "View stories without marking them seen"
        case .ghostFlagSendOfflineAfterOnline:
            return "Send Offline After Online"
        case .ghostFlagSendOfflineAfterOnlineSub:
            return "Send offline status shortly after going online"
        case .ghostGlobalMode:
            return "Global Ghost Mode"
        case .ghostGlobalModeShared:
            return "Shared across all accounts"
        case .ghostGlobalModePerAccount:
            return "Per-account (Account #%@)"
        case .ghostMarkReadAfterAction:
            return "Mark Read After Send"
        case .ghostMarkReadAfterActionSub:
            return "Send a read receipt after you reply or react in a chat"
        case .ghostUseScheduledMessages:
            return "Use Scheduled Messages"
        case .ghostUseScheduledMessagesSub:
            return "Send messages via a short schedule delay while in Ghost Mode"
        case .ghostSendWithoutSound:
            return "Send Without Sound"
        case .sendWithoutSoundNever:
            return "Never"
        case .sendWithoutSoundInGhost:
            return "In Ghost Mode"
        case .sendWithoutSoundAlways:
            return "Always"
        case .ghostToggleFailed:
            return "Could not toggle Ghost Mode"

        // Streamer Mode & Quick Toggles
        case .streamerModeTitle:
            return "Streamer Mode"
        case .streamerModeSubtitle:
            return "Hide your phone number, suppress in-app banners, and conceal badges"
        case .showGhostToggleInChatList:
            return "Show Ghost Toggle in Chat List"
        case .showGhostToggleInChatListSub:
            return "Display a quick Ghost Mode control in the chat list header"
        case .showStreamerToggleInChatList:
            return "Show Streamer Toggle in Chat List"
        case .showStreamerToggleInChatListSub:
            return "Display a quick Streamer Mode control in the chat list header"
        case .hideNotificationBadge:
            return "Hide App Icon Badge"
        case .hideNotificationBadgeSub:
            return "Hide the unread badge number on the home screen icon"
        case .hideNotificationCounters:
            return "Hide Unread Counters"
        case .hideNotificationCountersSub:
            return "Hide unread message counters in tabs and folders"
        case .streamerHiddenPhonePlaceholder:
            return "Hidden"

        // Anti-Delete & History
        case .saveDeletedMessages:
            return "Save Deleted Messages"
        case .saveDeletedMessagesSub:
            return "Preserve messages deleted remotely by the sender"
        case .saveMessagesHistory:
            return "Save Edit History"
        case .saveMessagesHistorySub:
            return "Record previous versions whenever a message is edited"
        case .saveForBots:
            return "Save for Bots"
        case .saveForBotsSub:
            return "Also archive deleted and edited messages in bot chats"
        case .semiTransparentDeleted:
            return "Semi-Transparent Deleted"
        case .semiTransparentDeletedSub:
            return "Render preserved deleted messages with reduced opacity"
        case .deletedMark:
            return "Deleted Mark"
        case .deletedMarkPrompt:
            return "Enter the label or emoji shown beside deleted messages."
        case .editedMark:
            return "Edited Mark"
        case .editedMarkPrompt:
            return "Enter the label shown beside edited messages."
        case .archiveMediaPrivateChats:
            return "Archive Media in Private Chats"
        case .archiveMediaPrivateGroups:
            return "Archive Media in Private Groups"
        case .archiveMediaPublicGroups:
            return "Archive Media in Public Groups"
        case .archiveMediaPrivateChannels:
            return "Archive Media in Private Channels"
        case .archiveMediaPublicChannels:
            return "Archive Media in Public Channels"
        case .browseDeletedArchive:
            return "Browse Deleted Archive"
        case .clearSavedHistory:
            return "Clear Saved History"
        case .clearSavedHistoryConfirmTitle:
            return "Clear Saved History?"
        case .clearSavedHistoryConfirmMessage:
            return "This permanently removes all saved deleted messages, edit revisions, and archived media for this account."
        case .historyCleared:
            return "Saved history cleared"
        case .marksPreviewDeletedSample:
            return "This message was deleted by the sender."
        case .marksPreviewEditedSample:
            return "Edited message with saved revision history."
        case .storageStatsSummary:
            return "%d deleted • %d edited"
        case .storageStatsDetail:
            return "DB %@ • Media %@ • Total %@"

        // Filters & Blocking
        case .enableFilters:
            return "Enable Regex Filters"
        case .enableFiltersSub:
            return "Evaluate saved regular expression rules against incoming messages"
        case .filtersEnabledInChats:
            return "Apply Filters in Private Chats"
        case .filtersEnabledInChatsSub:
            return "Also run regex filters inside one-on-one chats"
        case .hideFromBlocked:
            return "Hide From Blocked Users"
        case .hideFromBlockedSub:
            return "Hide messages sent by users on your block list"
        case .hideRepliesToBlocked:
            return "Hide Replies to Blocked"
        case .hideRepliesToBlockedSub:
            return "Hide messages replying to blocked users"
        case .filterZalgo:
            return "Filter Zalgo Text"
        case .filterZalgoSub:
            return "Strip excessive combining diacritical marks from messages"
        case .addFilterInContextMenu:
            return "Show \"Add Filter\" in Context Menu"
        case .manageRegexFilters:
            return "Manage Regex Filters"
        case .shadowBanList:
            return "Shadow Ban List"
        case .filtersCountActive:
            return "%d active"
        case .shadowBanCountPeers:
            return "%d peers"
        case .filtersTitle:
            return "Regex Filters"
        case .filtersGlobalSection:
            return "Global Filters"
        case .filtersChatSection:
            return "Per-Chat Filters"
        case .filtersExclusionsSection:
            return "Chat Exclusions"
        case .filtersLiveTesterSection:
            return "Live Pattern Tester"
        case .filtersAddTitle:
            return "Add Filter"
        case .filtersEditTitle:
            return "Edit Filter"
        case .filtersPatternPlaceholder:
            return "Regular expression pattern"
        case .filtersCaseInsensitive:
            return "Case-Insensitive"
        case .filtersReversed:
            return "Reversed (Allow Only Matches)"
        case .filtersScopeGlobal:
            return "Global"
        case .filtersScopeThisChat:
            return "This Chat Only"
        case .filtersInvalidRegex:
            return "Invalid regex: %@"
        case .filtersTestMatchesHide:
            return "Matched — message will be hidden"
        case .filtersTestMatchesAllow:
            return "Matched — message will be kept (Reversed)"
        case .filtersTestNoMatchHide:
            return "No match — message will be hidden (Reversed)"
        case .filtersTestNoMatchAllow:
            return "No match — message will be kept"
        case .filtersClearAll:
            return "Clear All Filters"
        case .filtersCleared:
            return "All filters cleared"
        case .filtersExportV2:
            return "Export Filters (v2 JSON)"
        case .filtersImportV2:
            return "Import Filters (v2 JSON)"
        case .filtersImported:
            return "Imported %d filters"
        case .shadowBanTitle:
            return "Shadow Ban"
        case .shadowBanAddTitle:
            return "Add Shadow Ban ID"
        case .shadowBanAddPrompt:
            return "Enter a numeric Telegram user or channel ID to hide locally."
        case .shadowBanEmpty:
            return "No shadow-banned peers"
        case .shadowBanUser:
            return "User"
        case .shadowBanChannel:
            return "Channel"
        case .quickAddFilterTitle:
            return "Add Filter From Message"
        case .quickAddFilterMessage:
            return "Choose whether to match this text literally or edit it as a regular expression."
        case .quickAddFilterAsLiteral:
            return "Match Literal Text"
        case .quickAddFilterAsRegex:
            return "Use as Regex"
        case .quickAddFilterSaved:
            return "Filter added"

        // Translator
        case .translatorTitle:
            return "Translator"
        case .translationProvider:
            return "Translation Provider"
        case .keepOriginalAfterTranslation:
            return "Keep Original Text"
        case .keepOriginalAfterTranslationSub:
            return "Display the original message above the translated result"
        case .providerTelegram:
            return "Telegram (Default)"
        case .providerGoogle:
            return "Google Translate"
        case .providerYandex:
            return "Yandex Translate"
        case .providerNative:
            return "Apple Translate (Native)"
        case .providerDeepL:
            return "DeepL"
        case .providerLlm:
            return "LLM (AI)"
        case .deepLSection:
            return "DeepL Settings"
        case .deepLMode:
            return "API Mode"
        case .deepLModeFree:
            return "Free API"
        case .deepLModePro:
            return "Pro API"
        case .deepLModeDeepLX:
            return "DeepLX Custom"
        case .deepLFormality:
            return "Formality"
        case .deepLFormalityDefault:
            return "Default"
        case .deepLFormalityMore:
            return "More Formal"
        case .deepLFormalityLess:
            return "Less Formal"
        case .deepLxCustomApi:
            return "DeepLX Endpoint URL"
        case .deepLApiKey:
            return "DeepL API Key"
        case .llmSection:
            return "LLM Settings"
        case .llmApiFormat:
            return "API Format"
        case .llmFormatOpenAiChat:
            return "OpenAI Chat Completions"
        case .llmFormatOpenAiResponses:
            return "OpenAI Responses"
        case .llmFormatAnthropic:
            return "Anthropic Messages"
        case .llmFormatCustom:
            return "Custom Endpoint"
        case .llmApiUrl:
            return "Base API URL"
        case .llmModel:
            return "Model"
        case .llmFetchModels:
            return "Fetch Available Models"
        case .llmTemperature:
            return "Temperature"
        case .llmSystemPrompt:
            return "System Prompt"
        case .llmUseContext:
            return "Include Chat Context"
        case .llmUseContextSub:
            return "Send surrounding messages to improve translation accuracy"
        case .llmApiKeys:
            return "LLM API Keys"
        case .translatorDiagnosticsSection:
            return "Diagnostics & Cache"
        case .translatorTestConnection:
            return "Test Translation Connection"
        case .translatorTesting:
            return "Testing…"
        case .translatorClearCache:
            return "Clear Translation Cache"
        case .translatorCacheCleared:
            return "Translation cache cleared"
        case .secretNotSet:
            return "Not set"
        case .secretConfigured:
            return "Configured"
        case .secretConfiguredCount:
            return "Configured (%d keys)"
        case .secretConfiguredMasked:
            return "Configured (%@)"

        // URL Hygiene
        case .stripUrlTrackingParams:
            return "Strip Tracking Parameters"
        case .stripUrlTrackingParamsSub:
            return "Remove UTM, fbclid, igsh, and similar tracking query parameters"
        case .improveLinkPreviews:
            return "Improve Link Previews"
        case .improveLinkPreviewsSub:
            return "Rewrite supported social URLs using preview proxy rules"
        case .disableOpenLinkWarning:
            return "Disable Open Link Warning"
        case .disableOpenLinkWarningSub:
            return "Skip the confirmation prompt for safe HTTP and HTTPS links"
        case .linkPreviewRulesTitle:
            return "Link Preview Rules"
        case .linkPreviewRulesCount:
            return "%d/%d active"
        case .linkPreviewAddRule:
            return "Add Rewrite Rule"
        case .linkPreviewEditRaw:
            return "Edit Rules JSON"
        case .linkPreviewResetDefaults:
            return "Reset Default Rules"
        case .linkPreviewLiveTester:
            return "Live URL Tester"
        case .linkPreviewHostRule:
            return "Host Rule"
        case .linkPreviewRegexRule:
            return "Regex Rule"

        // Appearance, Icons & Sideload Diagnostics
        case .appIconTitle:
            return "App Icon"
        case .appIconDefault:
            return "Default"
        case .appIconAyuDefault:
            return "Ayu Default"
        case .appIconAyuDark:
            return "Ayu Dark"
        case .appIconAyuMonochrome:
            return "Ayu Monochrome"
        case .appIconAyuSunset:
            return "Ayu Sunset"
        case .appIconAyuAurora:
            return "Ayu Aurora"
        case .appIconAyuMinimal:
            return "Ayu Minimal"
        case .appIconUnsupported:
            return "Alternate app icons are not supported on this device or install"
        case .appIconChangeFailed:
            return "Failed to change app icon"
        case .appIconUpdated:
            return "App icon updated"
        case .sideloadDiagnosticsTitle:
            return "Sideload & Storage Diagnostics"
        case .sideloadDiagnosticsFooter:
            return "Read-only inspection of the current bundle, App Group container, local storage writability, Keychain access, and embedded extensions."
        case .sideloadCopyReport:
            return "Copy Diagnostic Report"
        case .sideloadBundleId:
            return "Bundle Identifier"
        case .sideloadAppGroup:
            return "App Group"
        case .sideloadStoragePath:
            return "Storage Path"
        case .sideloadStorageMode:
            return "Storage Mode"
        case .sideloadStorageModeAppGroup:
            return "Shared App Group Container"
        case .sideloadStorageModeFallback:
            return "Application Support Fallback"
        case .sideloadStorageWritable:
            return "Storage Writable"
        case .sideloadKeychain:
            return "Keychain Access"
        case .sideloadAlternateIcons:
            return "Alternate App Icons"
        case .sideloadExtensions:
            return "Embedded Extensions"
        case .sideloadProfile:
            return "Install Profile"
        case .sideloadProfileFull:
            return "Full (App Group)"
        case .sideloadProfileMinimal:
            return "Minimal (Single App ID)"
        case .sideloadProfileFallback:
            return "Sandbox Fallback"
        case .sideloadAvailable:
            return "Available"
        case .sideloadUnavailable:
            return "Unavailable"
        case .sideloadYes:
            return "Yes"
        case .sideloadNo:
            return "No"

        // Chat & Inspector + Context Menus
        case .showMessageSeconds:
            return "Show Message Seconds"
        case .showMessageSecondsSub:
            return "Include seconds in chat message timestamps"
        case .peerIdFormat:
            return "Peer ID Display"
        case .peerIdHidden:
            return "Hidden"
        case .peerIdTelegramApi:
            return "Telegram API"
        case .peerIdBotApi:
            return "Bot API"
        case .messageDetailsContextMenu:
            return "Message Details in Menu"
        case .contextMenuHidden:
            return "Hidden"
        case .contextMenuVisible:
            return "Visible"
        case .contextMenuExtended:
            return "Extended"
        case .forceCopyTitle:
            return "Force Copy"
        case .forceCopySubtitle:
            return "Allow copying text in chats with content protection enabled"
        case .contextMenuEditHistory:
            return "Edit History"
        case .contextMenuMessageDetails:
            return "Message Details"
        case .contextMenuAddFilter:
            return "Add Filter"
        case .contextMenuShadowBan:
            return "Shadow Ban"
        case .contextMenuUnshadowBan:
            return "Remove Shadow Ban"
        case .contextMenuShowFiltered:
            return "Show Filtered Message"
        case .contextMenuHideFiltered:
            return "Hide Filtered Message"
        case .toastShadowBanned:
            return "Added to Shadow Ban list"
        case .toastUnshadowBanned:
            return "Removed from Shadow Ban list"
        case .editHistoryTitle:
            return "Edit History"
        case .editHistoryRevision:
            return "Revision %d"
        case .editHistoryCurrentVersion:
            return "Current Version"
        case .editHistoryCopyAll:
            return "Copy All Revisions"
        case .editHistoryEmpty:
            return "No saved edit revisions"
        case .deletedArchiveTitle:
            return "Deleted Archive"
        case .deletedArchiveEmpty:
            return "No saved deleted messages"
        case .messageDetailsTitle:
            return "Message Details"

        // Backup & Restore
        case .exportSettingsBackup:
            return "Export Settings Backup"
        case .importSettingsBackup:
            return "Import Settings Backup"
        case .resetSettings:
            return "Reset All Settings"
        case .resetSettingsConfirmTitle:
            return "Reset AyuGram Settings?"
        case .resetSettingsConfirmMessage:
            return "All AyuGram preferences will be restored to their defaults. Keychain API keys and saved message history are kept."
        case .settingsResetDone:
            return "Settings reset to defaults"
        case .backupImported:
            return "Settings backup imported"
        case .backupImportFailed:
            return "Could not import settings backup"
        }
    }

    private static func simplifiedChineseString(for key: AyuL10nKey) -> String {
        switch key {
        // General / Actions
        case .preferencesTitle:
            return "AyuGram 设置"
        case .done:
            return "完成"
        case .cancel:
            return "取消"
        case .save:
            return "保存"
        case .delete:
            return "删除"
        case .clear:
            return "清除"
        case .reset:
            return "重置"
        case .copy:
            return "复制"
        case .copied:
            return "已复制"
        case .copiedValue:
            return "已复制：%@"
        case .edit:
            return "编辑"
        case .add:
            return "添加"
        case .ok:
            return "好"
        case .none:
            return "无"
        case .on:
            return "开启"
        case .off:
            return "关闭"
        case .enabled:
            return "已启用"
        case .disabled:
            return "已停用"
        case .active:
            return "已激活"
        case .partial:
            return "部分开启"
        case .error:
            return "错误"
        case .success:
            return "成功"
        case .couldNotSaveSetting:
            return "无法保存设置"
        case .close:
            return "关闭"

        // Settings Row & Badges
        case .settingsBadgeGhost:
            return "幽灵"
        case .settingsBadgeStream:
            return "直播"
        case .settingsBadgeGhostStream:
            return "幽灵 · 直播"
        case .quickToggleGhostTurnedOn:
            return "已开启幽灵模式"
        case .quickToggleGhostTurnedOff:
            return "已关闭幽灵模式"
        case .quickToggleStreamerTurnedOn:
            return "已开启主播模式"
        case .quickToggleStreamerTurnedOff:
            return "已关闭主播模式"
        case .quickMenuToggleGhost:
            return "切换幽灵模式"
        case .quickMenuToggleStreamer:
            return "切换主播模式"
        case .quickMenuOpenPreferences:
            return "打开 AyuGram 设置"
        case .quickToggleAccessibilityLabel:
            return "AyuGram 快捷开关"

        // Sections (Preferences)
        case .sectionGhostMode:
            return "幽灵模式"
        case .sectionGhostModeFooter:
            return "阻止发送已读回执、在线状态、正在输入状态和动态已读标记。点击锁图标可在切换幽灵模式时保持该项不变。"
        case .sectionStreamerAndQuickToggles:
            return "主播模式与快捷开关"
        case .sectionStreamerAndQuickTogglesFooter:
            return "隐藏手机号、屏蔽应用内通知横幅，并在聊天列表顶部显示隐私快捷开关。"
        case .sectionAntiDeleteAndHistory:
            return "防撤回与编辑历史"
        case .sectionAntiDeleteAndHistoryFooter:
            return "在本地 SQLCipher 加密数据库中保留被撤回的消息、编辑历史及归档媒体。"
        case .sectionFiltersAndBlocking:
            return "正则过滤与暗影屏蔽"
        case .sectionFiltersAndBlockingFooter:
            return "通过正则表达式、Zalgo 乱码过滤、黑名单隐藏规则和本地暗影屏蔽过滤不需要的消息。"
        case .sectionTranslator:
            return "翻译器"
        case .sectionTranslatorFooter:
            return "选择翻译引擎（支持 DeepL、DeepLX 及 OpenAI / Anthropic 等大模型接口）。API 密钥仅安全保存在钥匙串中。"
        case .sectionUrlHygiene:
            return "链接净化"
        case .sectionUrlHygieneFooter:
            return "自动移除链接追踪参数、启用链接预览改写规则，并控制外部链接跳转确认弹窗。"
        case .sectionAppearanceAndSideload:
            return "外观与侧载诊断"
        case .sectionAppearanceAndSideloadFooter:
            return "切换自定义应用图标，并检查当前侧载环境的 App Group、钥匙串、扩展和存储状态。"
        case .sectionChatAndInspector:
            return "聊天增强与消息检查器"
        case .sectionChatAndInspectorFooter:
            return "显示消息秒数、展示 Peer ID、在菜单中查看消息详情，并在受保护聊天中启用强制复制。"
        case .sectionBackupAndRestore:
            return "备份与恢复"
        case .sectionBackupAndRestoreFooter:
            return "以 JSON 格式导出或导入 AyuGram 设置。钥匙串中的 API 密钥和敏感凭据不会被包含在备份中。"

        // Ghost Mode
        case .ghostModeTitle:
            return "幽灵模式"
        case .ghostStatusAllEnabled:
            return "已启用 — 全部 %d 项保护已开启"
        case .ghostStatusLockedPreserved:
            return "已启用（%@，已保留锁定项）"
        case .ghostStatusPartial:
            return "部分启用（已开启 %@ 项保护）"
        case .ghostStatusOff:
            return "已关闭 — 正常 Telegram 状态"
        case .ghostFlagDontReadMessages:
            return "不发送已读回执"
        case .ghostFlagDontReadMessagesSub:
            return "拦截消息已读上报，同时在本地清除未读计数"
        case .ghostFlagDontSendOnline:
            return "不发送在线状态"
        case .ghostFlagDontSendOnlineSub:
            return "阻止向服务器发送上线状态包"
        case .ghostFlagDontSendTyping:
            return "不发送输入/上传状态"
        case .ghostFlagDontSendTypingSub:
            return "隐藏正在输入、录音和上传文件提示"
        case .ghostFlagDontReadStories:
            return "不标记动态已读"
        case .ghostFlagDontReadStoriesSub:
            return "隐身查看动态，不留下浏览记录"
        case .ghostFlagSendOfflineAfterOnline:
            return "上线后立即发送离线"
        case .ghostFlagSendOfflineAfterOnlineSub:
            return "在触发上线后尽快补发离线状态"
        case .ghostGlobalMode:
            return "全局幽灵模式"
        case .ghostGlobalModeShared:
            return "所有账号共用同一配置"
        case .ghostGlobalModePerAccount:
            return "按账号独立（账号 #%@）"
        case .ghostMarkReadAfterAction:
            return "操作后标记已读"
        case .ghostMarkReadAfterActionSub:
            return "回复消息或回应表情后自动标记当前对话为已读"
        case .ghostUseScheduledMessages:
            return "使用定时消息发送"
        case .ghostUseScheduledMessagesSub:
            return "在幽灵模式下通过短暂延迟的定时消息发送"
        case .ghostSendWithoutSound:
            return "静音发送"
        case .sendWithoutSoundNever:
            return "从不"
        case .sendWithoutSoundInGhost:
            return "仅幽灵模式"
        case .sendWithoutSoundAlways:
            return "始终"
        case .ghostToggleFailed:
            return "切换幽灵模式失败"

        // Streamer Mode & Quick Toggles
        case .streamerModeTitle:
            return "主播模式"
        case .streamerModeSubtitle:
            return "隐藏个人手机号、屏蔽应用内通知横幅并隐藏角标"
        case .showGhostToggleInChatList:
            return "聊天列表显示幽灵开关"
        case .showGhostToggleInChatListSub:
            return "在聊天列表顶部显示幽灵模式快捷按钮"
        case .showStreamerToggleInChatList:
            return "聊天列表显示主播开关"
        case .showStreamerToggleInChatListSub:
            return "在聊天列表顶部显示主播模式快捷按钮"
        case .hideNotificationBadge:
            return "隐藏应用图标角标"
        case .hideNotificationBadgeSub:
            return "隐藏主屏幕应用图标上的未读数字红点"
        case .hideNotificationCounters:
            return "隐藏未读计数器"
        case .hideNotificationCountersSub:
            return "隐藏底部标签栏和分组文件夹的未读数量"
        case .streamerHiddenPhonePlaceholder:
            return "已隐藏"

        // Anti-Delete & History
        case .saveDeletedMessages:
            return "保留被撤回的消息"
        case .saveDeletedMessagesSub:
            return "防撤回：对方删除消息时保留本地副本"
        case .saveMessagesHistory:
            return "保存编辑历史"
        case .saveMessagesHistorySub:
            return "记录消息被修改前的每一次历史版本"
        case .saveForBots:
            return "为机器人保留记录"
        case .saveForBotsSub:
            return "同时保存机器人聊天中的撤回与编辑记录"
        case .semiTransparentDeleted:
            return "已撤回消息半透明显示"
        case .semiTransparentDeletedSub:
            return "以降低不透明度的方式区分本地保留的已撤回消息"
        case .deletedMark:
            return "已撤回标记"
        case .deletedMarkPrompt:
            return "输入显示在已撤回消息旁的文字或表情符号。"
        case .editedMark:
            return "已编辑标记"
        case .editedMarkPrompt:
            return "输入显示在已编辑消息旁的标签文字。"
        case .archiveMediaPrivateChats:
            return "私聊归档媒体"
        case .archiveMediaPrivateGroups:
            return "私有群组归档媒体"
        case .archiveMediaPublicGroups:
            return "公开群组归档媒体"
        case .archiveMediaPrivateChannels:
            return "私有频道归档媒体"
        case .archiveMediaPublicChannels:
            return "公开频道归档媒体"
        case .browseDeletedArchive:
            return "浏览防撤回归档"
        case .clearSavedHistory:
            return "清除已保存的历史记录"
        case .clearSavedHistoryConfirmTitle:
            return "清除已保存的历史记录？"
        case .clearSavedHistoryConfirmMessage:
            return "此操作将永久删除当前账号的所有防撤回消息、编辑历史和归档媒体文件。"
        case .historyCleared:
            return "已清除保存的历史记录"
        case .marksPreviewDeletedSample:
            return "此消息已被发送者撤回。"
        case .marksPreviewEditedSample:
            return "已保存修订历史的编辑消息。"
        case .storageStatsSummary:
            return "%d 条已删除 • %d 条已编辑"
        case .storageStatsDetail:
            return "数据库 %@ • 媒体 %@ • 共计 %@"

        // Filters & Blocking
        case .enableFilters:
            return "启用正则过滤"
        case .enableFiltersSub:
            return "使用已保存的正则表达式规则过滤收到的消息"
        case .filtersEnabledInChats:
            return "在私聊中启用过滤"
        case .filtersEnabledInChatsSub:
            return "将正则过滤规则同时应用于一对一私聊"
        case .hideFromBlocked:
            return "隐藏已拉黑用户的消息"
        case .hideFromBlockedSub:
            return "在群组和回复中隐藏黑名单用户发出的消息"
        case .hideRepliesToBlocked:
            return "隐藏对已拉黑用户的回复"
        case .hideRepliesToBlockedSub:
            return "隐藏其他成员回复黑名单用户的消息"
        case .filterZalgo:
            return "过滤 Zalgo 乱码字符"
        case .filterZalgoSub:
            return "清除消息中过多的组合变音符号"
        case .addFilterInContextMenu:
            return "在长按菜单中显示「添加过滤」"
        case .manageRegexFilters:
            return "管理正则过滤规则"
        case .shadowBanList:
            return "暗影屏蔽列表"
        case .filtersCountActive:
            return "%d 条已启用"
        case .shadowBanCountPeers:
            return "%d 个对象"
        case .filtersTitle:
            return "正则过滤规则"
        case .filtersGlobalSection:
            return "全局规则"
        case .filtersChatSection:
            return "按聊天规则"
        case .filtersExclusionsSection:
            return "聊天排除项"
        case .filtersLiveTesterSection:
            return "正则实时测试"
        case .filtersAddTitle:
            return "添加过滤规则"
        case .filtersEditTitle:
            return "编辑过滤规则"
        case .filtersPatternPlaceholder:
            return "输入正则表达式"
        case .filtersCaseInsensitive:
            return "忽略大小写"
        case .filtersReversed:
            return "反转匹配（仅保留命中项）"
        case .filtersScopeGlobal:
            return "全局生效"
        case .filtersScopeThisChat:
            return "仅限当前聊天"
        case .filtersInvalidRegex:
            return "正则表达式无效：%@"
        case .filtersTestMatchesHide:
            return "已匹配 — 该消息将被隐藏"
        case .filtersTestMatchesAllow:
            return "已匹配 — 该消息将被保留（反转模式）"
        case .filtersTestNoMatchHide:
            return "未匹配 — 该消息将被隐藏（反转模式）"
        case .filtersTestNoMatchAllow:
            return "未匹配 — 该消息将被保留"
        case .filtersClearAll:
            return "清空所有过滤规则"
        case .filtersCleared:
            return "已清空所有过滤规则"
        case .filtersExportV2:
            return "导出过滤规则（v2 JSON）"
        case .filtersImportV2:
            return "导入过滤规则（v2 JSON）"
        case .filtersImported:
            return "已导入 %d 条过滤规则"
        case .shadowBanTitle:
            return "暗影屏蔽"
        case .shadowBanAddTitle:
            return "添加暗影屏蔽 ID"
        case .shadowBanAddPrompt:
            return "输入要在本地隐藏的 Telegram 用户或频道数字 ID。"
        case .shadowBanEmpty:
            return "暂无暗影屏蔽对象"
        case .shadowBanUser:
            return "用户"
        case .shadowBanChannel:
            return "频道"
        case .quickAddFilterTitle:
            return "从消息添加过滤规则"
        case .quickAddFilterMessage:
            return "选择按纯文本精确匹配，或将其作为正则表达式编辑。"
        case .quickAddFilterAsLiteral:
            return "按纯文本匹配"
        case .quickAddFilterAsRegex:
            return "作为正则表达式"
        case .quickAddFilterSaved:
            return "过滤规则已添加"

        // Translator
        case .translatorTitle:
            return "翻译器"
        case .translationProvider:
            return "翻译引擎"
        case .keepOriginalAfterTranslation:
            return "翻译后保留原文"
        case .keepOriginalAfterTranslationSub:
            return "在译文上方同时显示消息原文"
        case .providerTelegram:
            return "Telegram（默认）"
        case .providerGoogle:
            return "Google 翻译"
        case .providerYandex:
            return "Yandex 翻译"
        case .providerNative:
            return "Apple 翻译（系统原生）"
        case .providerDeepL:
            return "DeepL"
        case .providerLlm:
            return "LLM（大语言模型）"
        case .deepLSection:
            return "DeepL 设置"
        case .deepLMode:
            return "接口模式"
        case .deepLModeFree:
            return "Free API"
        case .deepLModePro:
            return "Pro API"
        case .deepLModeDeepLX:
            return "DeepLX 自定义"
        case .deepLFormality:
            return "语气风格"
        case .deepLFormalityDefault:
            return "默认"
        case .deepLFormalityMore:
            return "更正式"
        case .deepLFormalityLess:
            return "更口语"
        case .deepLxCustomApi:
            return "DeepLX 接口地址"
        case .deepLApiKey:
            return "DeepL API 密钥"
        case .llmSection:
            return "LLM 设置"
        case .llmApiFormat:
            return "API 格式"
        case .llmFormatOpenAiChat:
            return "OpenAI Chat Completions"
        case .llmFormatOpenAiResponses:
            return "OpenAI Responses"
        case .llmFormatAnthropic:
            return "Anthropic Messages"
        case .llmFormatCustom:
            return "自定义端点"
        case .llmApiUrl:
            return "API 基础地址"
        case .llmModel:
            return "模型名称"
        case .llmFetchModels:
            return "拉取可用模型列表"
        case .llmTemperature:
            return "温度（Temperature）"
        case .llmSystemPrompt:
            return "系统提示词"
        case .llmUseContext:
            return "携带上下文消息"
        case .llmUseContextSub:
            return "附带周边聊天上下文以提升翻译准确度"
        case .llmApiKeys:
            return "LLM API 密钥"
        case .translatorDiagnosticsSection:
            return "连接诊断与缓存"
        case .translatorTestConnection:
            return "测试翻译连接"
        case .translatorTesting:
            return "正在测试…"
        case .translatorClearCache:
            return "清除翻译缓存"
        case .translatorCacheCleared:
            return "已清除翻译缓存"
        case .secretNotSet:
            return "未设置"
        case .secretConfigured:
            return "已配置"
        case .secretConfiguredCount:
            return "已配置（%d 个密钥）"
        case .secretConfiguredMasked:
            return "已配置（%@）"

        // URL Hygiene
        case .stripUrlTrackingParams:
            return "移除链接追踪参数"
        case .stripUrlTrackingParamsSub:
            return "自动清除 UTM、fbclid、igsh 等追踪参数"
        case .improveLinkPreviews:
            return "链接预览改写"
        case .improveLinkPreviewsSub:
            return "按规则改写社交平台链接以获取更完整的预览"
        case .disableOpenLinkWarning:
            return "关闭外链打开警告"
        case .disableOpenLinkWarningSub:
            return "直接打开安全的 HTTP/HTTPS 链接，跳过确认弹窗"
        case .linkPreviewRulesTitle:
            return "链接预览改写规则"
        case .linkPreviewRulesCount:
            return "已启用 %d/%d"
        case .linkPreviewAddRule:
            return "添加改写规则"
        case .linkPreviewEditRaw:
            return "编辑规则 JSON"
        case .linkPreviewResetDefaults:
            return "恢复默认规则"
        case .linkPreviewLiveTester:
            return "链接净化实时测试"
        case .linkPreviewHostRule:
            return "域名规则"
        case .linkPreviewRegexRule:
            return "正则规则"

        // Appearance, Icons & Sideload Diagnostics
        case .appIconTitle:
            return "应用图标"
        case .appIconDefault:
            return "默认"
        case .appIconAyuDefault:
            return "Ayu 默认"
        case .appIconAyuDark:
            return "Ayu 深色"
        case .appIconAyuMonochrome:
            return "Ayu 单色"
        case .appIconAyuSunset:
            return "Ayu 日落"
        case .appIconAyuAurora:
            return "Ayu 极光"
        case .appIconAyuMinimal:
            return "Ayu 极简"
        case .appIconUnsupported:
            return "当前设备或安装方式不支持切换备用应用图标"
        case .appIconChangeFailed:
            return "更改应用图标失败"
        case .appIconUpdated:
            return "应用图标已更新"
        case .sideloadDiagnosticsTitle:
            return "侧载与存储诊断"
        case .sideloadDiagnosticsFooter:
            return "只读检测当前包标识符、App Group 容器、本地存储可写性、钥匙串访问权限以及内嵌扩展状态。"
        case .sideloadCopyReport:
            return "复制诊断报告"
        case .sideloadBundleId:
            return "Bundle ID"
        case .sideloadAppGroup:
            return "App Group"
        case .sideloadStoragePath:
            return "存储路径"
        case .sideloadStorageMode:
            return "存储模式"
        case .sideloadStorageModeAppGroup:
            return "共享 App Group 容器"
        case .sideloadStorageModeFallback:
            return "Application Support 回退目录"
        case .sideloadStorageWritable:
            return "存储可写"
        case .sideloadKeychain:
            return "钥匙串访问"
        case .sideloadAlternateIcons:
            return "备用应用图标"
        case .sideloadExtensions:
            return "内嵌扩展"
        case .sideloadProfile:
            return "安装模式"
        case .sideloadProfileFull:
            return "完整模式（App Group）"
        case .sideloadProfileMinimal:
            return "精简模式（单 App ID）"
        case .sideloadProfileFallback:
            return "沙盒回退模式"
        case .sideloadAvailable:
            return "可用"
        case .sideloadUnavailable:
            return "不可用"
        case .sideloadYes:
            return "是"
        case .sideloadNo:
            return "否"

        // Chat & Inspector + Context Menus
        case .showMessageSeconds:
            return "消息时间显示秒数"
        case .showMessageSecondsSub:
            return "在聊天消息时间戳中显示精确秒数"
        case .peerIdFormat:
            return "Peer ID 显示格式"
        case .peerIdHidden:
            return "隐藏"
        case .peerIdTelegramApi:
            return "Telegram API"
        case .peerIdBotApi:
            return "Bot API"
        case .messageDetailsContextMenu:
            return "长按菜单显示消息详情"
        case .contextMenuHidden:
            return "隐藏"
        case .contextMenuVisible:
            return "显示"
        case .contextMenuExtended:
            return "扩展菜单"
        case .forceCopyTitle:
            return "强制复制"
        case .forceCopySubtitle:
            return "允许在开启内容保护的聊天中复制消息文本"
        case .contextMenuEditHistory:
            return "编辑历史"
        case .contextMenuMessageDetails:
            return "消息详情"
        case .contextMenuAddFilter:
            return "添加过滤"
        case .contextMenuShadowBan:
            return "暗影屏蔽"
        case .contextMenuUnshadowBan:
            return "取消暗影屏蔽"
        case .contextMenuShowFiltered:
            return "显示已过滤消息"
        case .contextMenuHideFiltered:
            return "隐藏已过滤消息"
        case .toastShadowBanned:
            return "已添加到暗影屏蔽列表"
        case .toastUnshadowBanned:
            return "已从暗影屏蔽列表移除"
        case .editHistoryTitle:
            return "编辑历史"
        case .editHistoryRevision:
            return "历史版本 %d"
        case .editHistoryCurrentVersion:
            return "当前版本"
        case .editHistoryCopyAll:
            return "复制全部历史版本"
        case .editHistoryEmpty:
            return "暂无已保存的编辑记录"
        case .deletedArchiveTitle:
            return "防撤回归档"
        case .deletedArchiveEmpty:
            return "暂无已保存的撤回消息"
        case .messageDetailsTitle:
            return "消息详情"

        // Backup & Restore
        case .exportSettingsBackup:
            return "导出设置备份"
        case .importSettingsBackup:
            return "导入设置备份"
        case .resetSettings:
            return "重置所有设置"
        case .resetSettingsConfirmTitle:
            return "重置 AyuGram 设置？"
        case .resetSettingsConfirmMessage:
            return "所有 AyuGram 偏好设置将恢复为默认值。钥匙串中的 API 密钥与本地保存的消息历史将被保留。"
        case .settingsResetDone:
            return "设置已恢复为默认值"
        case .backupImported:
            return "设置备份已导入"
        case .backupImportFailed:
            return "无法导入设置备份"
        }
    }

    private static func russianString(for key: AyuL10nKey) -> String {
        switch key {
        // General / Actions
        case .preferencesTitle:
            return "Настройки AyuGram"
        case .done:
            return "Готово"
        case .cancel:
            return "Отмена"
        case .save:
            return "Сохранить"
        case .delete:
            return "Удалить"
        case .clear:
            return "Очистить"
        case .reset:
            return "Сбросить"
        case .copy:
            return "Копировать"
        case .copied:
            return "Скопировано"
        case .copiedValue:
            return "Скопировано: %@"
        case .edit:
            return "Изменить"
        case .add:
            return "Добавить"
        case .ok:
            return "ОК"
        case .none:
            return "Нет"
        case .on:
            return "Вкл."
        case .off:
            return "Выкл."
        case .enabled:
            return "Включено"
        case .disabled:
            return "Отключено"
        case .active:
            return "Активен"
        case .partial:
            return "Частично"
        case .error:
            return "Ошибка"
        case .success:
            return "Успешно"
        case .couldNotSaveSetting:
            return "Не удалось сохранить настройку"
        case .close:
            return "Закрыть"

        // Settings Row & Badges
        case .settingsBadgeGhost:
            return "ПРИЗРАК"
        case .settingsBadgeStream:
            return "СТРИМ"
        case .settingsBadgeGhostStream:
            return "ПРИЗРАК · СТРИМ"
        case .quickToggleGhostTurnedOn:
            return "Режим призрака включён"
        case .quickToggleGhostTurnedOff:
            return "Режим призрака выключен"
        case .quickToggleStreamerTurnedOn:
            return "Режим стримера включён"
        case .quickToggleStreamerTurnedOff:
            return "Режим стримера выключен"
        case .quickMenuToggleGhost:
            return "Переключить режим призрака"
        case .quickMenuToggleStreamer:
            return "Переключить режим стримера"
        case .quickMenuOpenPreferences:
            return "Открыть настройки AyuGram"
        case .quickToggleAccessibilityLabel:
            return "Быстрое управление AyuGram"

        // Sections (Preferences)
        case .sectionGhostMode:
            return "Режим призрака"
        case .sectionGhostModeFooter:
            return "Блокирует отправку статусов прочтения, онлайна, набора текста и просмотра историй. Нажмите на замок, чтобы зафиксировать флаг при переключении режима призрака."
        case .sectionStreamerAndQuickToggles:
            return "Режим стримера и быстрые переключатели"
        case .sectionStreamerAndQuickTogglesFooter:
            return "Скрывает номер телефона, отключает внутренние баннеры уведомлений и добавляет быстрые кнопки приватности в список чатов."
        case .sectionAntiDeleteAndHistory:
            return "Анти-удаление и история изменений"
        case .sectionAntiDeleteAndHistoryFooter:
            return "Сохраняет удалённые сообщения, историю изменений и медиафайлы в локальной зашифрованной базе SQLCipher."
        case .sectionFiltersAndBlocking:
            return "Фильтры и теневой бан"
        case .sectionFiltersAndBlockingFooter:
            return "Скрывайте нежелательные сообщения с помощью регулярных выражений, фильтра Zalgo, скрытия заблокированных и локального теневого бана."
        case .sectionTranslator:
            return "Переводчик"
        case .sectionTranslatorFooter:
            return "Выберите провайдера перевода, включая DeepL, DeepLX и LLM-конечные точки OpenAI или Anthropic. API-ключи изолированы в Связке ключей."
        case .sectionUrlHygiene:
            return "Очистка ссылок"
        case .sectionUrlHygieneFooter:
            return "Удаляет трекинг-параметры из ссылок, включает улучшение превью ссылок и управляет предупреждениями при открытии внешних URL."
        case .sectionAppearanceAndSideload:
            return "Оформление и сайдлоадинг"
        case .sectionAppearanceAndSideloadFooter:
            return "Меняйте иконку приложения и проверяйте доступность App Group, Связки ключей, расширений и локального хранилища."
        case .sectionChatAndInspector:
            return "Чат и инспектор"
        case .sectionChatAndInspectorFooter:
            return "Отображайте секунды во времени сообщений, Peer ID, подробности сообщений и принудительное копирование в защищённых чатах."
        case .sectionBackupAndRestore:
            return "Резервная копия и сброс"
        case .sectionBackupAndRestoreFooter:
            return "Экспортируйте или импортируйте настройки AyuGram в формате JSON. API-ключи и секреты Связки ключей никогда не попадают в резервную копию."

        // Ghost Mode
        case .ghostModeTitle:
            return "Режим призрака"
        case .ghostStatusAllEnabled:
            return "Активен — включены все %d опций защиты"
        case .ghostStatusLockedPreserved:
            return "Активен (%@, закреплённые флаги сохранены)"
        case .ghostStatusPartial:
            return "Частично (активно %@)"
        case .ghostStatusOff:
            return "Выключен — обычный статус Telegram"
        case .ghostFlagDontReadMessages:
            return "Не читать сообщения"
        case .ghostFlagDontReadMessagesSub:
            return "Не отправлять подтверждения прочтения, очищая счётчик локально"
        case .ghostFlagDontSendOnline:
            return "Не отправлять онлайн"
        case .ghostFlagDontSendOnlineSub:
            return "Блокировать отправку пакетов статуса «в сети»"
        case .ghostFlagDontSendTyping:
            return "Не отправлять «печатает» и загрузку"
        case .ghostFlagDontSendTypingSub:
            return "Скрывать индикаторы набора текста, записи и отправки медиа"
        case .ghostFlagDontReadStories:
            return "Не читать истории"
        case .ghostFlagDontReadStoriesSub:
            return "Просматривать истории без отметки о просмотре"
        case .ghostFlagSendOfflineAfterOnline:
            return "Отправлять офлайн после онлайна"
        case .ghostFlagSendOfflineAfterOnlineSub:
            return "Сразу отправлять статус «не в сети» после выхода в сеть"
        case .ghostGlobalMode:
            return "Глобальный режим призрака"
        case .ghostGlobalModeShared:
            return "Общий для всех аккаунтов"
        case .ghostGlobalModePerAccount:
            return "Для каждого аккаунта (Аккаунт #%@)"
        case .ghostMarkReadAfterAction:
            return "Помечать прочитанным после действия"
        case .ghostMarkReadAfterActionSub:
            return "Отправлять прочтение после ответа или реакции в чате"
        case .ghostUseScheduledMessages:
            return "Использовать отложенные сообщения"
        case .ghostUseScheduledMessagesSub:
            return "Отправлять сообщения с короткой отложенной задержкой в режиме призрака"
        case .ghostSendWithoutSound:
            return "Отправлять без звука"
        case .sendWithoutSoundNever:
            return "Никогда"
        case .sendWithoutSoundInGhost:
            return "В режиме призрака"
        case .sendWithoutSoundAlways:
            return "Всегда"
        case .ghostToggleFailed:
            return "Не удалось переключить режим призрака"

        // Streamer Mode & Quick Toggles
        case .streamerModeTitle:
            return "Режим стримера"
        case .streamerModeSubtitle:
            return "Скрывает номер телефона, отключает баннеры внутри приложения и прячет бейджи"
        case .showGhostToggleInChatList:
            return "Кнопка «Призрак» в списке чатов"
        case .showGhostToggleInChatListSub:
            return "Показывать быстрый переключатель режима призрака в шапке списка чатов"
        case .showStreamerToggleInChatList:
            return "Кнопка «Стример» в списке чатов"
        case .showStreamerToggleInChatListSub:
            return "Показывать быстрый переключатель режима стримера в шапке списка чатов"
        case .hideNotificationBadge:
            return "Скрыть бейдж на иконке"
        case .hideNotificationBadgeSub:
            return "Скрывать счётчик непрочитанных на иконке приложения"
        case .hideNotificationCounters:
            return "Скрыть счётчики непрочитанных"
        case .hideNotificationCountersSub:
            return "Скрывать счётчики непрочитанных сообщений во вкладках и папках"
        case .streamerHiddenPhonePlaceholder:
            return "Скрыто"

        // Anti-Delete & History
        case .saveDeletedMessages:
            return "Сохранять удалённые сообщения"
        case .saveDeletedMessagesSub:
            return "Анти-удаление: сохранять сообщения, удалённые собеседником"
        case .saveMessagesHistory:
            return "Сохранять историю изменений"
        case .saveMessagesHistorySub:
            return "Записывать предыдущие версии при каждом редактировании сообщения"
        case .saveForBots:
            return "Сохранять для ботов"
        case .saveForBotsSub:
            return "Также сохранять удалённые и изменённые сообщения в чатах с ботами"
        case .semiTransparentDeleted:
            return "Полупрозрачные удалённые"
        case .semiTransparentDeletedSub:
            return "Отображать сохранённые удалённые сообщения с пониженной прозрачностью"
        case .deletedMark:
            return "Метка удалённого"
        case .deletedMarkPrompt:
            return "Введите текст или эмодзи для отметки удалённых сообщений."
        case .editedMark:
            return "Метка изменённого"
        case .editedMarkPrompt:
            return "Введите текст метки для отредактированных сообщений."
        case .archiveMediaPrivateChats:
            return "Архивировать медиа в личных чатах"
        case .archiveMediaPrivateGroups:
            return "Архивировать медиа в приватных группах"
        case .archiveMediaPublicGroups:
            return "Архивировать медиа в публичных группах"
        case .archiveMediaPrivateChannels:
            return "Архивировать медиа в приватных каналах"
        case .archiveMediaPublicChannels:
            return "Архивировать медиа в публичных каналах"
        case .browseDeletedArchive:
            return "Открыть архив удалённых"
        case .clearSavedHistory:
            return "Очистить сохранённую историю"
        case .clearSavedHistoryConfirmTitle:
            return "Очистить сохранённую историю?"
        case .clearSavedHistoryConfirmMessage:
            return "Все сохранённые удалённые сообщения, история изменений и архивные медиа этого аккаунта будут удалены безвозвратно."
        case .historyCleared:
            return "Сохранённая история очищена"
        case .marksPreviewDeletedSample:
            return "Это сообщение было удалено отправителем."
        case .marksPreviewEditedSample:
            return "Изменённое сообщение с сохранённой историей правок."
        case .storageStatsSummary:
            return "%d удалённых • %d изменённых"
        case .storageStatsDetail:
            return "БД %@ • Медиа %@ • Всего %@"

        // Filters & Blocking
        case .enableFilters:
            return "Включить regex-фильтры"
        case .enableFiltersSub:
            return "Проверять входящие сообщения по сохранённым регулярным выражениям"
        case .filtersEnabledInChats:
            return "Применять фильтры в личных чатах"
        case .filtersEnabledInChatsSub:
            return "Также запускать regex-фильтры в личных переписках"
        case .hideFromBlocked:
            return "Скрывать сообщения заблокированных"
        case .hideFromBlockedSub:
            return "Скрывать сообщения от пользователей из вашего чёрного списка"
        case .hideRepliesToBlocked:
            return "Скрывать ответы заблокированным"
        case .hideRepliesToBlockedSub:
            return "Скрывать сообщения, отвечающие заблокированным пользователям"
        case .filterZalgo:
            return "Фильтр Zalgo-текста"
        case .filterZalgoSub:
            return "Удалять избыточные комбинируемые диакритические знаки из сообщений"
        case .addFilterInContextMenu:
            return "«Добавить фильтр» в контекстном меню"
        case .manageRegexFilters:
            return "Управление regex-фильтрами"
        case .shadowBanList:
            return "Список теневого бана"
        case .filtersCountActive:
            return "%d активн."
        case .shadowBanCountPeers:
            return "%d объектов"
        case .filtersTitle:
            return "Regex-фильтры"
        case .filtersGlobalSection:
            return "Глобальные фильтры"
        case .filtersChatSection:
            return "Фильтры чата"
        case .filtersExclusionsSection:
            return "Исключения чата"
        case .filtersLiveTesterSection:
            return "Проверка шаблона"
        case .filtersAddTitle:
            return "Добавить фильтр"
        case .filtersEditTitle:
            return "Изменить фильтр"
        case .filtersPatternPlaceholder:
            return "Шаблон регулярного выражения"
        case .filtersCaseInsensitive:
            return "Без учёта регистра"
        case .filtersReversed:
            return "Инвертировать (оставлять только совпадения)"
        case .filtersScopeGlobal:
            return "Глобально"
        case .filtersScopeThisChat:
            return "Только этот чат"
        case .filtersInvalidRegex:
            return "Некорректное регулярное выражение: %@"
        case .filtersTestMatchesHide:
            return "Совпало — сообщение будет скрыто"
        case .filtersTestMatchesAllow:
            return "Совпало — сообщение будет оставлено (инверсия)"
        case .filtersTestNoMatchHide:
            return "Нет совпадения — сообщение будет скрыто (инверсия)"
        case .filtersTestNoMatchAllow:
            return "Нет совпадения — сообщение будет оставлено"
        case .filtersClearAll:
            return "Удалить все фильтры"
        case .filtersCleared:
            return "Все фильтры удалены"
        case .filtersExportV2:
            return "Экспорт фильтров (v2 JSON)"
        case .filtersImportV2:
            return "Импорт фильтров (v2 JSON)"
        case .filtersImported:
            return "Импортировано фильтров: %d"
        case .shadowBanTitle:
            return "Теневой бан"
        case .shadowBanAddTitle:
            return "Добавить ID в теневой бан"
        case .shadowBanAddPrompt:
            return "Введите числовой ID пользователя или канала Telegram для локального скрытия."
        case .shadowBanEmpty:
            return "Список теневого бана пуст"
        case .shadowBanUser:
            return "Пользователь"
        case .shadowBanChannel:
            return "Канал"
        case .quickAddFilterTitle:
            return "Добавить фильтр из сообщения"
        case .quickAddFilterMessage:
            return "Выберите точное совпадение текста или редактирование как регулярного выражения."
        case .quickAddFilterAsLiteral:
            return "Точный текст"
        case .quickAddFilterAsRegex:
            return "Как регулярное выражение"
        case .quickAddFilterSaved:
            return "Фильтр добавлен"

        // Translator
        case .translatorTitle:
            return "Переводчик"
        case .translationProvider:
            return "Провайдер перевода"
        case .keepOriginalAfterTranslation:
            return "Сохранять оригинал"
        case .keepOriginalAfterTranslationSub:
            return "Показывать исходный текст над переводом"
        case .providerTelegram:
            return "Telegram (по умолчанию)"
        case .providerGoogle:
            return "Google Переводчик"
        case .providerYandex:
            return "Яндекс Переводчик"
        case .providerNative:
            return "Apple Перевод (системный)"
        case .providerDeepL:
            return "DeepL"
        case .providerLlm:
            return "LLM (ИИ)"
        case .deepLSection:
            return "Настройки DeepL"
        case .deepLMode:
            return "Режим API"
        case .deepLModeFree:
            return "Free API"
        case .deepLModePro:
            return "Pro API"
        case .deepLModeDeepLX:
            return "DeepLX (свой)"
        case .deepLFormality:
            return "Стиль речи"
        case .deepLFormalityDefault:
            return "По умолчанию"
        case .deepLFormalityMore:
            return "Более формальный"
        case .deepLFormalityLess:
            return "Менее формальный"
        case .deepLxCustomApi:
            return "URL конечной точки DeepLX"
        case .deepLApiKey:
            return "API-ключ DeepL"
        case .llmSection:
            return "Настройки LLM"
        case .llmApiFormat:
            return "Формат API"
        case .llmFormatOpenAiChat:
            return "OpenAI Chat Completions"
        case .llmFormatOpenAiResponses:
            return "OpenAI Responses"
        case .llmFormatAnthropic:
            return "Anthropic Messages"
        case .llmFormatCustom:
            return "Своя конечная точка"
        case .llmApiUrl:
            return "Базовый URL API"
        case .llmModel:
            return "Модель"
        case .llmFetchModels:
            return "Загрузить список моделей"
        case .llmTemperature:
            return "Температура"
        case .llmSystemPrompt:
            return "Системный промпт"
        case .llmUseContext:
            return "Учитывать контекст чата"
        case .llmUseContextSub:
            return "Передавать соседние сообщения для более точного перевода"
        case .llmApiKeys:
            return "API-ключи LLM"
        case .translatorDiagnosticsSection:
            return "Диагностика и кэш"
        case .translatorTestConnection:
            return "Проверить подключение"
        case .translatorTesting:
            return "Проверка…"
        case .translatorClearCache:
            return "Очистить кэш переводов"
        case .translatorCacheCleared:
            return "Кэш переводов очищен"
        case .secretNotSet:
            return "Не задано"
        case .secretConfigured:
            return "Настроено"
        case .secretConfiguredCount:
            return "Настроено (%d ключей)"
        case .secretConfiguredMasked:
            return "Настроено (%@)"

        // URL Hygiene
        case .stripUrlTrackingParams:
            return "Очищать трекинг-параметры"
        case .stripUrlTrackingParamsSub:
            return "Удалять UTM, fbclid, igsh и аналогичные параметры отслеживания"
        case .improveLinkPreviews:
            return "Улучшение превью ссылок"
        case .improveLinkPreviewsSub:
            return "Подменять домены соцсетей по правилам для корректного предпросмотра"
        case .disableOpenLinkWarning:
            return "Отключить предупреждение о ссылках"
        case .disableOpenLinkWarningSub:
            return "Открывать безопасные ссылки HTTP и HTTPS без окна подтверждения"
        case .linkPreviewRulesTitle:
            return "Правила превью ссылок"
        case .linkPreviewRulesCount:
            return "Активно %d/%d"
        case .linkPreviewAddRule:
            return "Добавить правило"
        case .linkPreviewEditRaw:
            return "Редактировать JSON правил"
        case .linkPreviewResetDefaults:
            return "Сбросить стандартные правила"
        case .linkPreviewLiveTester:
            return "Тест очистки URL"
        case .linkPreviewHostRule:
            return "Правило домена"
        case .linkPreviewRegexRule:
            return "Regex-правило"

        // Appearance, Icons & Sideload Diagnostics
        case .appIconTitle:
            return "Иконка приложения"
        case .appIconDefault:
            return "Стандартная"
        case .appIconAyuDefault:
            return "Ayu Стандартная"
        case .appIconAyuDark:
            return "Ayu Тёмная"
        case .appIconAyuMonochrome:
            return "Ayu Монохром"
        case .appIconAyuSunset:
            return "Ayu Закат"
        case .appIconAyuAurora:
            return "Ayu Сияние"
        case .appIconAyuMinimal:
            return "Ayu Минимал"
        case .appIconUnsupported:
            return "Альтернативные иконки не поддерживаются на этом устройстве или сборке"
        case .appIconChangeFailed:
            return "Не удалось изменить иконку приложения"
        case .appIconUpdated:
            return "Иконка приложения обновлена"
        case .sideloadDiagnosticsTitle:
            return "Диагностика сайдлоадинга"
        case .sideloadDiagnosticsFooter:
            return "Проверка только для чтения: Bundle ID, контейнер App Group, запись в хранилище, доступ к Связке ключей и встроенные расширения."
        case .sideloadCopyReport:
            return "Копировать отчёт диагностики"
        case .sideloadBundleId:
            return "Bundle ID"
        case .sideloadAppGroup:
            return "App Group"
        case .sideloadStoragePath:
            return "Путь хранилища"
        case .sideloadStorageMode:
            return "Режим хранилища"
        case .sideloadStorageModeAppGroup:
            return "Общий контейнер App Group"
        case .sideloadStorageModeFallback:
            return "Резервный каталог Application Support"
        case .sideloadStorageWritable:
            return "Запись в хранилище"
        case .sideloadKeychain:
            return "Доступ к Связке ключей"
        case .sideloadAlternateIcons:
            return "Альтернативные иконки"
        case .sideloadExtensions:
            return "Встроенные расширения"
        case .sideloadProfile:
            return "Профиль установки"
        case .sideloadProfileFull:
            return "Полный (App Group)"
        case .sideloadProfileMinimal:
            return "Минимальный (один App ID)"
        case .sideloadProfileFallback:
            return "Резервный режим песочницы"
        case .sideloadAvailable:
            return "Доступно"
        case .sideloadUnavailable:
            return "Недоступно"
        case .sideloadYes:
            return "Да"
        case .sideloadNo:
            return "Нет"

        // Chat & Inspector + Context Menus
        case .showMessageSeconds:
            return "Показывать секунды в сообщениях"
        case .showMessageSecondsSub:
            return "Отображать секунды во времени сообщений в чате"
        case .peerIdFormat:
            return "Формат Peer ID"
        case .peerIdHidden:
            return "Скрыт"
        case .peerIdTelegramApi:
            return "Telegram API"
        case .peerIdBotApi:
            return "Bot API"
        case .messageDetailsContextMenu:
            return "Детали сообщения в меню"
        case .contextMenuHidden:
            return "Скрыто"
        case .contextMenuVisible:
            return "Видимо"
        case .contextMenuExtended:
            return "Расширенное"
        case .forceCopyTitle:
            return "Принудительное копирование"
        case .forceCopySubtitle:
            return "Разрешить копирование текста в чатах с защитой контента"
        case .contextMenuEditHistory:
            return "История изменений"
        case .contextMenuMessageDetails:
            return "Детали сообщения"
        case .contextMenuAddFilter:
            return "Добавить фильтр"
        case .contextMenuShadowBan:
            return "Теневой бан"
        case .contextMenuUnshadowBan:
            return "Снять теневой бан"
        case .contextMenuShowFiltered:
            return "Показать скрытое сообщение"
        case .contextMenuHideFiltered:
            return "Скрыть сообщение снова"
        case .toastShadowBanned:
            return "Добавлено в список теневого бана"
        case .toastUnshadowBanned:
            return "Удалено из списка теневого бана"
        case .editHistoryTitle:
            return "История изменений"
        case .editHistoryRevision:
            return "Версия %d"
        case .editHistoryCurrentVersion:
            return "Текущая версия"
        case .editHistoryCopyAll:
            return "Копировать все версии"
        case .editHistoryEmpty:
            return "Сохранённых версий нет"
        case .deletedArchiveTitle:
            return "Архив удалённых"
        case .deletedArchiveEmpty:
            return "Сохранённых удалённых сообщений нет"
        case .messageDetailsTitle:
            return "Детали сообщения"

        // Backup & Restore
        case .exportSettingsBackup:
            return "Экспорт настроек"
        case .importSettingsBackup:
            return "Импорт настроек"
        case .resetSettings:
            return "Сбросить все настройки"
        case .resetSettingsConfirmTitle:
            return "Сбросить настройки AyuGram?"
        case .resetSettingsConfirmMessage:
            return "Все настройки AyuGram будут сброшены к значениям по умолчанию. API-ключи в Связке ключей и сохранённая история сообщений останутся нетронутыми."
        case .settingsResetDone:
            return "Настройки сброшены по умолчанию"
        case .backupImported:
            return "Резервная копия настроек импортирована"
        case .backupImportFailed:
            return "Не удалось импортировать резервную копию"
        }
    }
}
