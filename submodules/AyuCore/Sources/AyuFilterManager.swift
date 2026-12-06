import AyuSettings
import Foundation

/// Cross-platform Telegram message type codes matching AyuGram Desktop / Android (`<type>N</type>`).
public enum AyuMessageTypeCode: Int, CaseIterable, Equatable, Hashable, Sendable {
    case text = 0
    case photo = 1
    case voice = 2
    case video = 3
    case geo = 4
    case roundVideo = 5
    case gif = 8
    case file = 9
    case dateOrService = 10
    case actionPhoto = 11
    case contact = 12
    case sticker = 13
    case music = 14
    case animatedSticker = 15
    case phoneCall = 16
    case poll = 17
    case giftPremium = 18
    case emojis = 19
    case extendedMediaPreview = 20
    case suggestPhoto = 21
    case actionWallpaper = 22
    case story = 23
    case storyMention = 24
    case giftPremiumChannel = 25
    case giveaway = 26
    case joinedChannel = 27
    case giveawayResults = 28
    case paidMedia = 29
    case giftStars = 30
    case giftThemeUpdate = 31
    case suggestBirthday = 32
    case giftOffer = 33
    case giftOfferRejected = 34
    case sharingOffer = 35
    case article = 36
    case communityChanged = 37
}

/// Pure value input describing a message for regex, shadowban, and blocked-peer evaluation.
/// Zero upstream storage coupling.
public struct AyuFilterMessageInput: Sendable {
    public let accountUserId: Int64
    public let dialogId: Int64
    public let isBroadcastChannel: Bool
    public let messageId: Int64
    public let isOutgoing: Bool
    public let authorDialogId: Int64?
    public let authorIsUser: Bool
    public let authorIsBroadcastChannel: Bool
    public let forwardedAuthorDialogId: Int64?
    public let forwardedAuthorIsUser: Bool
    public let forwardedAuthorIsBroadcastChannel: Bool
    public let viaBotDialogId: Int64?
    public let replyAuthorDialogId: Int64?
    public let replyAuthorIsUser: Bool
    public let replyAuthorIsBroadcastChannel: Bool
    public let text: String
    public let entityUrls: [String]
    public let replyMarkupButtons: [(text: String, data: String)]
    public let messageTypeCode: Int

    public init(
        accountUserId: Int64,
        dialogId: Int64,
        isBroadcastChannel: Bool = false,
        messageId: Int64 = 0,
        isOutgoing: Bool = false,
        authorDialogId: Int64? = nil,
        authorIsUser: Bool = false,
        authorIsBroadcastChannel: Bool = false,
        forwardedAuthorDialogId: Int64? = nil,
        forwardedAuthorIsUser: Bool = false,
        forwardedAuthorIsBroadcastChannel: Bool = false,
        viaBotDialogId: Int64? = nil,
        replyAuthorDialogId: Int64? = nil,
        replyAuthorIsUser: Bool = false,
        replyAuthorIsBroadcastChannel: Bool = false,
        text: String = "",
        entityUrls: [String] = [],
        replyMarkupButtons: [(text: String, data: String)] = [],
        messageTypeCode: Int = AyuMessageTypeCode.text.rawValue
    ) {
        self.accountUserId = accountUserId
        self.dialogId = dialogId
        self.isBroadcastChannel = isBroadcastChannel
        self.messageId = messageId
        self.isOutgoing = isOutgoing
        self.authorDialogId = authorDialogId
        self.authorIsUser = authorIsUser
        self.authorIsBroadcastChannel = authorIsBroadcastChannel
        self.forwardedAuthorDialogId = forwardedAuthorDialogId
        self.forwardedAuthorIsUser = forwardedAuthorIsUser
        self.forwardedAuthorIsBroadcastChannel = forwardedAuthorIsBroadcastChannel
        self.viaBotDialogId = viaBotDialogId
        self.replyAuthorDialogId = replyAuthorDialogId
        self.replyAuthorIsUser = replyAuthorIsUser
        self.replyAuthorIsBroadcastChannel = replyAuthorIsBroadcastChannel
        self.text = text
        self.entityUrls = entityUrls
        self.replyMarkupButtons = replyMarkupButtons
        self.messageTypeCode = messageTypeCode
    }
}

/// Outcome of evaluating a message against AyuGram shadowban, blocked-user, and regex filter rules.
public enum AyuFilterEvaluationResult: Equatable, Sendable {
    case allowed
    case hiddenByShadowBan
    case hiddenByBlocked
    case hiddenByReplyToBlocked
    case hiddenByRegex(filterId: Data)

    public var isHidden: Bool {
        switch self {
        case .allowed:
            return false
        case .hiddenByShadowBan, .hiddenByBlocked, .hiddenByReplyToBlocked, .hiddenByRegex:
            return true
        }
    }
}

/// Thread-safe per-account cache of blocked user dialog IDs (positive bare user IDs).
public final class AyuBlockedPeersCache: @unchecked Sendable {
    public static let shared = AyuBlockedPeersCache()
    public static let didChangeNotification = Notification.Name("one.ayugram.ios.blockedPeersDidChange")
    public static let accountUserIdUserInfoKey = "accountUserId"

    private let lock = NSLock()
    private var blockedByAccount: [Int64: Set<Int64>] = [:]
    private let notificationCenter: NotificationCenter

    public init(notificationCenter: NotificationCenter = .default) {
        self.notificationCenter = notificationCenter
    }

    public func replaceBlockedUserIds(_ userIds: Set<Int64>, forAccountUserId accountUserId: Int64) {
        self.lock.lock()
        let previous = self.blockedByAccount[accountUserId] ?? []
        let changed = previous != userIds
        if userIds.isEmpty {
            self.blockedByAccount.removeValue(forKey: accountUserId)
        } else {
            self.blockedByAccount[accountUserId] = userIds
        }
        self.lock.unlock()

        if changed {
            self.notificationCenter.post(
                name: Self.didChangeNotification,
                object: self,
                userInfo: [Self.accountUserIdUserInfoKey: accountUserId]
            )
        }
    }

    public func setBlocked(_ blocked: Bool, peerDialogId: Int64, forAccountUserId accountUserId: Int64) {
        self.lock.lock()
        var current = self.blockedByAccount[accountUserId] ?? []
        let changed: Bool
        if blocked {
            changed = current.insert(peerDialogId).inserted
        } else {
            changed = current.remove(peerDialogId) != nil
        }
        if changed {
            if current.isEmpty {
                self.blockedByAccount.removeValue(forKey: accountUserId)
            } else {
                self.blockedByAccount[accountUserId] = current
            }
        }
        self.lock.unlock()

        if changed {
            self.notificationCenter.post(
                name: Self.didChangeNotification,
                object: self,
                userInfo: [Self.accountUserIdUserInfoKey: accountUserId]
            )
        }
    }

    public func isBlocked(peerDialogId: Int64, forAccountUserId accountUserId: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.blockedByAccount[accountUserId]?.contains(peerDialogId) ?? false
    }

    public func blockedUserIds(forAccountUserId accountUserId: Int64) -> Set<Int64> {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.blockedByAccount[accountUserId] ?? []
    }

    public func clear(forAccountUserId accountUserId: Int64? = nil) {
        self.lock.lock()
        let changed: Bool
        if let accountUserId = accountUserId {
            changed = self.blockedByAccount.removeValue(forKey: accountUserId) != nil
        } else {
            changed = !self.blockedByAccount.isEmpty
            self.blockedByAccount.removeAll()
        }
        self.lock.unlock()

        if changed {
            var userInfo: [AnyHashable: Any]? = nil
            if let accountUserId = accountUserId {
                userInfo = [Self.accountUserIdUserInfoKey: accountUserId]
            }
            self.notificationCenter.post(
                name: Self.didChangeNotification,
                object: self,
                userInfo: userInfo
            )
        }
    }
}

/// Thread-safe regex filter, shadowban, and blocked-peer evaluation engine with 1:1 Desktop parity.
///
/// Persists all regex filters and global exclusions through `AyuHistoryManager`'s single SQLCipher
/// connection, compiles enabled patterns into an immutable in-memory snapshot for fast hot-path
/// evaluation, and tracks per-dialog temporary "Show Filtered Messages" bypasses.
public final class AyuFilterManager: @unchecked Sendable {
    public static let didChangeNotification = Notification.Name("one.ayugram.ios.filtersDidChange")
    public static let maxMatchTextUTF16Length: Int = 16_384

    private struct CompiledFilter: @unchecked Sendable {
        let filter: AyuRegexFilter
        let regex: NSRegularExpression
    }

    private struct CompiledSnapshot: Sendable {
        let allFilters: [AyuRegexFilter]
        let allExclusions: [AyuFilterExclusion]
        let sharedPatterns: [CompiledFilter]
        let patternsByDialogId: [Int64: [CompiledFilter]]
        let exclusionsByDialogId: [Int64: Set<Data>]

        static let empty = CompiledSnapshot(
            allFilters: [],
            allExclusions: [],
            sharedPatterns: [],
            patternsByDialogId: [:],
            exclusionsByDialogId: [:]
        )

        static func build(
            filters: [AyuRegexFilter],
            exclusions: [AyuFilterExclusion]
        ) -> CompiledSnapshot {
            var sharedPatterns: [CompiledFilter] = []
            var patternsByDialogId: [Int64: [CompiledFilter]] = [:]

            for filter in filters {
                guard filter.enabled, !filter.text.isEmpty else {
                    continue
                }
                let options: NSRegularExpression.Options = filter.caseInsensitive
                    ? [.anchorsMatchLines, .caseInsensitive]
                    : [.anchorsMatchLines]
                guard let regex = try? NSRegularExpression(pattern: filter.text, options: options) else {
                    // Invalid patterns fail open cleanly.
                    continue
                }
                let compiled = CompiledFilter(filter: filter, regex: regex)
                if let dialogId = filter.dialogId {
                    patternsByDialogId[dialogId, default: []].append(compiled)
                } else {
                    sharedPatterns.append(compiled)
                }
            }

            var exclusionsByDialogId: [Int64: Set<Data>] = [:]
            for exclusion in exclusions {
                exclusionsByDialogId[exclusion.dialogId, default: []].insert(exclusion.filterId)
            }

            return CompiledSnapshot(
                allFilters: filters,
                allExclusions: exclusions,
                sharedPatterns: sharedPatterns,
                patternsByDialogId: patternsByDialogId,
                exclusionsByDialogId: exclusionsByDialogId
            )
        }
    }

    private final class SharedBox: @unchecked Sendable {
        let lock = NSLock()
        var defaultInstance: AyuFilterManager?
        var overrideInstance: AyuFilterManager?

        func current() -> AyuFilterManager {
            self.lock.lock()
            defer { self.lock.unlock() }
            if let overrideInstance = self.overrideInstance {
                return overrideInstance
            }
            if let existing = self.defaultInstance {
                return existing
            }
            let created = AyuFilterManager()
            self.defaultInstance = created
            return created
        }

        func setOverride(_ manager: AyuFilterManager?) {
            self.lock.lock()
            self.overrideInstance = manager
            self.lock.unlock()
        }

        func hasOverride() -> Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.overrideInstance != nil
        }
    }

    private static let sharedBox = SharedBox()

    public static var shared: AyuFilterManager {
        return self.sharedBox.current()
    }

    public static var hasSharedOverrideForTesting: Bool {
        return self.sharedBox.hasOverride()
    }

    public static func setSharedForTesting(_ manager: AyuFilterManager?) {
        self.sharedBox.setOverride(manager)
    }

    private let lock = NSLock()
    private let historyManager: AyuHistoryManager
    private let settingsManager: AyuSettingsManager
    private let notificationCenter: NotificationCenter

    private var snapshot: CompiledSnapshot?
    private var showingFilteredDialogs: Set<Int64> = []
    private var dialogsWithHiddenMessages: Set<Int64> = []

    public init(
        historyManager: AyuHistoryManager = AyuHistoryManager.shared,
        settingsManager: AyuSettingsManager = .shared,
        notificationCenter: NotificationCenter = .default
    ) {
        self.historyManager = historyManager
        self.settingsManager = settingsManager
        self.notificationCenter = notificationCenter
    }

    // MARK: - Validation & Helpers

    /// Validates a regex pattern for UI feedback. Returns `nil` when valid, or an error string otherwise.
    public static func validateRegexPattern(_ pattern: String, caseInsensitive: Bool) -> String? {
        guard !pattern.isEmpty else {
            return "Regular expression pattern cannot be empty."
        }
        let options: NSRegularExpression.Options = caseInsensitive
            ? [.anchorsMatchLines, .caseInsensitive]
            : [.anchorsMatchLines]
        do {
            _ = try NSRegularExpression(pattern: pattern, options: options)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Generates a new 16-byte raw UUID identifier for a regex filter.
    public static func generateFilterId() -> Data {
        var uuid = UUID().uuid
        return withUnsafeBytes(of: &uuid) { Data($0) }
    }

    /// Builds the canonical Desktop `extractAllText` matching payload for a message or album group:
    /// - For each item: trimmed `text` + `\n` + each entity URL; joins non-empty item texts with `\n`.
    /// - Appends `<button>\(btn.text) \(btn.data)</button>\n` for reply markup buttons.
    /// - Always appends `\n<type>\(primary.messageTypeCode)</type>`.
    public func buildMatchText(for inputs: [AyuFilterMessageInput]) -> String {
        return Self.buildMatchText(for: inputs)
    }

    public static func buildMatchText(for inputs: [AyuFilterMessageInput]) -> String {
        guard let primary = inputs.first else {
            return ""
        }

        var itemTexts: [String] = []
        itemTexts.reserveCapacity(inputs.count)
        for item in inputs {
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            var parts: [String] = []
            if !trimmed.isEmpty {
                parts.append(trimmed)
            }
            for url in item.entityUrls {
                let trimmedUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedUrl.isEmpty {
                    parts.append(trimmedUrl)
                }
            }
            if !parts.isEmpty {
                itemTexts.append(parts.joined(separator: "\n"))
            }
        }

        var result = itemTexts.joined(separator: "\n")

        var allButtons: [(text: String, data: String)] = []
        for item in inputs {
            if !item.replyMarkupButtons.isEmpty {
                allButtons.append(contentsOf: item.replyMarkupButtons)
            }
        }
        if !allButtons.isEmpty {
            if !result.isEmpty {
                result.append("\n")
            }
            for button in allButtons {
                result.append("<button>\(button.text) \(button.data)</button>\n")
            }
        }

        result.append("\n<type>\(primary.messageTypeCode)</type>")
        return result
    }

    // MARK: - Evaluation (1:1 Desktop Precedence)

    private static func canonicalGroupInputs(
        input: AyuFilterMessageInput,
        groupInputs: [AyuFilterMessageInput]
    ) -> [AyuFilterMessageInput] {
        guard !groupInputs.isEmpty else {
            return [input]
        }

        var combined: [AyuFilterMessageInput] = []
        combined.reserveCapacity(groupInputs.count + 1)
        var seenMessageIds: Set<Int64> = []
        for item in [input] + groupInputs {
            if item.messageId != 0 {
                guard seenMessageIds.insert(item.messageId).inserted else {
                    continue
                }
            }
            combined.append(item)
        }

        return combined.enumerated().sorted { lhs, rhs in
            if lhs.element.messageId != rhs.element.messageId {
                return lhs.element.messageId < rhs.element.messageId
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    public func evaluate(
        _ input: AyuFilterMessageInput,
        groupInputs: [AyuFilterMessageInput] = [],
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration,
        blockedCache: AyuBlockedPeersCache = .shared
    ) -> AyuFilterEvaluationResult {
        // 1. Master switch disables regex filters, shadowban, and blocked hiding.
        if !configuration.filtersEnabled {
            return .allowed
        }

        // 2. Temporary per-dialog "Show Filtered Messages" bypass.
        if self.isShowingFilteredMessages(forDialogId: input.dialogId) {
            return .allowed
        }

        // Build canonical ascending-messageId album inputs so every sibling evaluates identically.
        let effectiveInputs = Self.canonicalGroupInputs(input: input, groupInputs: groupInputs)

        // 3. Outgoing messages are always exempt.
        if effectiveInputs.contains(where: { $0.isOutgoing }) {
            return .allowed
        }

        // 4. Shadowban & blocked-peer checks across every item in canonical order
        //    (run BEFORE `filtersEnabledInChats`).
        let shadowBanSet = Set(configuration.shadowBanIds)

        func isShadowBanned(dialogId: Int64?, isUser: Bool, isBroadcastChannel: Bool) -> Bool {
            guard let id = dialogId, (isUser || isBroadcastChannel) else {
                return false
            }
            return shadowBanSet.contains(id)
        }

        // 4a. Sender (`authorDialogId != nil && authorDialogId != item.dialogId`).
        for item in effectiveInputs {
            if let authorId = item.authorDialogId, authorId != item.dialogId {
                if isShadowBanned(
                    dialogId: authorId,
                    isUser: item.authorIsUser,
                    isBroadcastChannel: item.authorIsBroadcastChannel
                ) {
                    self.recordDialogWithHiddenMessages(input.dialogId)
                    return .hiddenByShadowBan
                }
                if configuration.hideFromBlocked
                    && item.authorIsUser
                    && blockedCache.isBlocked(peerDialogId: authorId, forAccountUserId: item.accountUserId) {
                    self.recordDialogWithHiddenMessages(input.dialogId)
                    return .hiddenByBlocked
                }
            }
        }

        // 4b. Forwarded author (`forwardedAuthorDialogId != nil`, even if `== item.dialogId`).
        for item in effectiveInputs {
            if let forwardedId = item.forwardedAuthorDialogId {
                if isShadowBanned(
                    dialogId: forwardedId,
                    isUser: item.forwardedAuthorIsUser,
                    isBroadcastChannel: item.forwardedAuthorIsBroadcastChannel
                ) {
                    self.recordDialogWithHiddenMessages(input.dialogId)
                    return .hiddenByShadowBan
                }
                if configuration.hideFromBlocked
                    && item.forwardedAuthorIsUser
                    && blockedCache.isBlocked(peerDialogId: forwardedId, forAccountUserId: item.accountUserId) {
                    self.recordDialogWithHiddenMessages(input.dialogId)
                    return .hiddenByBlocked
                }
            }
        }

        // 4c. Inline bot (`viaBotDialogId` is always a user/bot peer).
        for item in effectiveInputs {
            if let viaBotId = item.viaBotDialogId {
                if shadowBanSet.contains(viaBotId) {
                    self.recordDialogWithHiddenMessages(input.dialogId)
                    return .hiddenByShadowBan
                }
                if configuration.hideFromBlocked
                    && blockedCache.isBlocked(peerDialogId: viaBotId, forAccountUserId: item.accountUserId) {
                    self.recordDialogWithHiddenMessages(input.dialogId)
                    return .hiddenByBlocked
                }
            }
        }

        // 4d. Replies to blocked or shadowbanned authors (independent of `hideFromBlocked`).
        if configuration.hideRepliesToBlocked {
            for item in effectiveInputs {
                if let replyAuthorId = item.replyAuthorDialogId,
                   replyAuthorId != item.dialogId {
                    let replyShadowBanned = isShadowBanned(
                        dialogId: replyAuthorId,
                        isUser: item.replyAuthorIsUser,
                        isBroadcastChannel: item.replyAuthorIsBroadcastChannel
                    )
                    let replyBlocked = item.replyAuthorIsUser
                        && blockedCache.isBlocked(peerDialogId: replyAuthorId, forAccountUserId: item.accountUserId)
                    if replyShadowBanned || replyBlocked {
                        self.recordDialogWithHiddenMessages(input.dialogId)
                        return .hiddenByReplyToBlocked
                    }
                }
            }
        }

        // 5. Regex filter scope: when `filtersEnabledInChats == false`, regexes apply only to broadcast channels.
        let isBroadcastChannel = effectiveInputs.contains(where: { $0.isBroadcastChannel })
        if !(configuration.filtersEnabledInChats || isBroadcastChannel) {
            return .allowed
        }

        // 6. Regex pattern evaluation: per-dialog first, then non-excluded global patterns.
        let currentSnapshot = self.currentSnapshot()
        let dialogPatterns = currentSnapshot.patternsByDialogId[input.dialogId] ?? []
        let sharedPatterns = currentSnapshot.sharedPatterns
        let excludedIds = currentSnapshot.exclusionsByDialogId[input.dialogId] ?? []

        if dialogPatterns.isEmpty && sharedPatterns.isEmpty {
            return .allowed
        }

        let hasActiveSharedPattern = sharedPatterns.contains { !excludedIds.contains($0.filter.id) }
        if dialogPatterns.isEmpty && !hasActiveSharedPattern {
            return .allowed
        }

        let matchText = Self.buildMatchText(for: effectiveInputs)

        for compiled in dialogPatterns {
            let matched = Self.matches(compiled.regex, in: matchText)
            if (!compiled.filter.reversed && matched) || (compiled.filter.reversed && !matched) {
                self.recordDialogWithHiddenMessages(input.dialogId)
                return .hiddenByRegex(filterId: compiled.filter.id)
            }
        }

        for compiled in sharedPatterns {
            if excludedIds.contains(compiled.filter.id) {
                continue
            }
            let matched = Self.matches(compiled.regex, in: matchText)
            if (!compiled.filter.reversed && matched) || (compiled.filter.reversed && !matched) {
                self.recordDialogWithHiddenMessages(input.dialogId)
                return .hiddenByRegex(filterId: compiled.filter.id)
            }
        }

        return .allowed
    }

    public func shouldHide(
        _ input: AyuFilterMessageInput,
        groupInputs: [AyuFilterMessageInput] = [],
        configuration: AyuConfiguration = AyuSettingsManager.shared.currentConfiguration,
        blockedCache: AyuBlockedPeersCache = .shared
    ) -> Bool {
        return self.evaluate(
            input,
            groupInputs: groupInputs,
            configuration: configuration,
            blockedCache: blockedCache
        ).isHidden
    }

    // MARK: - Per-Dialog Bypass & Hidden Tracking

    @discardableResult
    public func toggleShowingFilteredMessages(forDialogId dialogId: Int64) -> Bool {
        self.lock.lock()
        let nowShowing: Bool
        if self.showingFilteredDialogs.contains(dialogId) {
            self.showingFilteredDialogs.remove(dialogId)
            nowShowing = false
        } else {
            self.showingFilteredDialogs.insert(dialogId)
            nowShowing = true
        }
        self.lock.unlock()

        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
        return nowShowing
    }

    public func setShowingFilteredMessages(_ showing: Bool, forDialogId dialogId: Int64) {
        self.lock.lock()
        let changed: Bool
        if showing {
            changed = self.showingFilteredDialogs.insert(dialogId).inserted
        } else {
            changed = self.showingFilteredDialogs.remove(dialogId) != nil
        }
        self.lock.unlock()

        if changed {
            self.notificationCenter.post(name: Self.didChangeNotification, object: self)
        }
    }

    public func isShowingFilteredMessages(forDialogId dialogId: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.showingFilteredDialogs.contains(dialogId)
    }

    public func hasHiddenMessages(forDialogId dialogId: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.dialogsWithHiddenMessages.contains(dialogId)
    }

    public func clearHiddenMessagesTracking(forDialogId dialogId: Int64? = nil) {
        self.lock.lock()
        if let dialogId = dialogId {
            self.dialogsWithHiddenMessages.remove(dialogId)
        } else {
            self.dialogsWithHiddenMessages.removeAll()
        }
        self.lock.unlock()
    }

    // MARK: - Filter CRUD & Backups

    public func allFilters() -> [AyuRegexFilter] {
        return self.currentSnapshot().allFilters
    }

    public func globalFilters() -> [AyuRegexFilter] {
        return self.currentSnapshot().allFilters.filter { $0.dialogId == nil }
    }

    public func dialogFilters(dialogId: Int64) -> [AyuRegexFilter] {
        return self.currentSnapshot().allFilters.filter { $0.dialogId == dialogId }
    }

    public func allExclusions() -> [AyuFilterExclusion] {
        return self.currentSnapshot().allExclusions
    }

    public func exclusions(forDialogId dialogId: Int64) -> Set<Data> {
        return self.currentSnapshot().exclusionsByDialogId[dialogId] ?? []
    }

    public func isGlobalFilterExcluded(filterId: Data, dialogId: Int64) -> Bool {
        return self.currentSnapshot().exclusionsByDialogId[dialogId]?.contains(filterId) ?? false
    }

    public func upsertFilter(_ filter: AyuRegexFilter) throws {
        self.lock.lock()
        do {
            try self.historyManager.upsertRegexFilter(filter)
            try self.rebuildSnapshotUnlocked()
            self.dialogsWithHiddenMessages.removeAll()
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    @discardableResult
    public func createFilter(
        text: String,
        enabled: Bool = true,
        reversed: Bool = false,
        caseInsensitive: Bool = true,
        dialogId: Int64? = nil
    ) throws -> AyuRegexFilter {
        let filter = AyuRegexFilter(
            id: Self.generateFilterId(),
            text: text,
            enabled: enabled,
            reversed: reversed,
            caseInsensitive: caseInsensitive,
            dialogId: dialogId
        )
        try self.upsertFilter(filter)
        return filter
    }

    public func deleteFilter(id: Data) throws {
        self.lock.lock()
        do {
            try self.historyManager.deleteRegexFilter(id: id)
            try self.rebuildSnapshotUnlocked()
            self.dialogsWithHiddenMessages.removeAll()
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    public func clearAllFilters() throws {
        self.lock.lock()
        do {
            try self.historyManager.clearRegexFilters()
            try self.rebuildSnapshotUnlocked()
            self.dialogsWithHiddenMessages.removeAll()
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    public func setGlobalFilterExcluded(_ excluded: Bool, filterId: Data, dialogId: Int64) throws {
        let exclusion = AyuFilterExclusion(dialogId: dialogId, filterId: filterId)
        self.lock.lock()
        do {
            if excluded {
                try self.historyManager.addGlobalFilterExclusion(exclusion)
            } else {
                try self.historyManager.removeGlobalFilterExclusion(exclusion)
            }
            try self.rebuildSnapshotUnlocked()
            self.dialogsWithHiddenMessages.removeAll()
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    public func exportBackupJSON(
        peers: [Int64: String] = [:],
        prettyPrinted: Bool = true
    ) throws -> Data {
        let backup = try self.historyManager.exportFilterBackup(peers: peers)
        return try AyuFilterBackupCodec.encode(backup, prettyPrinted: prettyPrinted)
    }

    @discardableResult
    public func importBackupJSON(_ data: Data, replaceExisting: Bool = false) throws -> AyuFilterBackup {
        let backup = try AyuFilterBackupCodec.decode(from: data)
        self.lock.lock()
        do {
            try self.historyManager.applyFilterBackup(backup, replaceExisting: replaceExisting)
            try self.rebuildSnapshotUnlocked()
            self.dialogsWithHiddenMessages.removeAll()
            self.lock.unlock()
        } catch {
            self.lock.unlock()
            throw error
        }
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
        return backup
    }

    @discardableResult
    public func importBackupJSON(_ jsonString: String, replaceExisting: Bool = false) throws -> AyuFilterBackup {
        guard let data = jsonString.data(using: .utf8) else {
            throw AyuFilterBackupError.invalidJSON
        }
        return try self.importBackupJSON(data, replaceExisting: replaceExisting)
    }

    /// Reloads filters and exclusions from the backing SQLCipher store into the compiled cache.
    public func reload() {
        self.lock.lock()
        let filters = (try? self.historyManager.fetchRegexFilters()) ?? []
        let exclusions = (try? self.historyManager.fetchGlobalFilterExclusions()) ?? []
        self.snapshot = CompiledSnapshot.build(filters: filters, exclusions: exclusions)
        self.dialogsWithHiddenMessages.removeAll()
        self.lock.unlock()

        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    // MARK: - Shadowban Helpers

    public func isShadowBanned(dialogId: Int64) -> Bool {
        return self.settingsManager.currentConfiguration.shadowBanIds.contains(dialogId)
    }

    public func addShadowBan(dialogId: Int64) throws {
        try self.settingsManager.update { config in
            if !config.shadowBanIds.contains(dialogId) {
                config.shadowBanIds.append(dialogId)
            }
        }
        self.lock.lock()
        self.dialogsWithHiddenMessages.removeAll()
        self.lock.unlock()
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    public func removeShadowBan(dialogId: Int64) throws {
        try self.settingsManager.update { config in
            config.shadowBanIds.removeAll { $0 == dialogId }
        }
        self.lock.lock()
        self.dialogsWithHiddenMessages.removeAll()
        self.lock.unlock()
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    @discardableResult
    public func toggleShadowBan(dialogId: Int64) throws -> Bool {
        var nowBanned = false
        try self.settingsManager.update { config in
            if let existingIndex = config.shadowBanIds.firstIndex(of: dialogId) {
                config.shadowBanIds.remove(at: existingIndex)
                nowBanned = false
            } else {
                config.shadowBanIds.append(dialogId)
                nowBanned = true
            }
        }
        self.lock.lock()
        self.dialogsWithHiddenMessages.removeAll()
        self.lock.unlock()
        self.notificationCenter.post(name: Self.didChangeNotification, object: self)
        return nowBanned
    }

    // MARK: - Internal Helpers

    private func currentSnapshot() -> CompiledSnapshot {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let existing = self.snapshot {
            return existing
        }
        let filters = (try? self.historyManager.fetchRegexFilters()) ?? []
        let exclusions = (try? self.historyManager.fetchGlobalFilterExclusions()) ?? []
        let built = CompiledSnapshot.build(filters: filters, exclusions: exclusions)
        self.snapshot = built
        return built
    }

    private func rebuildSnapshotUnlocked() throws {
        let filters = try self.historyManager.fetchRegexFilters()
        let exclusions = try self.historyManager.fetchGlobalFilterExclusions()
        self.snapshot = CompiledSnapshot.build(filters: filters, exclusions: exclusions)
    }

    private func recordDialogWithHiddenMessages(_ dialogId: Int64) {
        self.lock.lock()
        self.dialogsWithHiddenMessages.insert(dialogId)
        self.lock.unlock()
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        let nsText = text as NSString
        let totalLength = nsText.length
        var boundedLength = min(totalLength, Self.maxMatchTextUTF16Length)
        if boundedLength < totalLength && boundedLength > 0 {
            let lastUnit = nsText.character(at: boundedLength - 1)
            if lastUnit >= 0xD800 && lastUnit <= 0xDBFF {
                boundedLength -= 1
            }
        }
        let range = NSRange(location: 0, length: boundedLength)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
