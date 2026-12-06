import AyuCore
import AyuSettings
import Foundation

// MARK: - Safe Secret Masking

/// Safe API key masking helpers ensuring raw credentials are never rendered in UI labels,
/// alerts, or toast messages.
public enum AyuSecretMasker {
    public static let notSetText = "Not set"
    public static let configuredText = "Configured"

    /// Masks a single API key safely for UI display.
    /// - Empty / `nil` -> `"Not set"`
    /// - Shorter than 8 characters -> `"Configured"` (never reveals characters)
    /// - 8...11 characters -> `"••••<last4>"`
    /// - 12+ characters -> `"<first3>•••<last4>"`
    public static func maskSingleKey(_ raw: String?) -> String {
        guard let sanitized = AyuSecretManager.sanitizeDeepLApiKey(raw) else {
            return Self.notSetText
        }
        let length = sanitized.count
        if length < 8 {
            return Self.configuredText
        }
        let suffix = String(sanitized.suffix(4))
        if length < 12 {
            return "••••\(suffix)"
        }
        let prefix = String(sanitized.prefix(3))
        return "\(prefix)•••\(suffix)"
    }

    /// Formats a safe summary for a single DeepL key row (e.g., `"Configured (••••1234)"` / `"Not set"`).
    public static func maskDeepLKeyStatus(_ raw: String?) -> String {
        let masked = Self.maskSingleKey(raw)
        if masked == Self.notSetText {
            return Self.notSetText
        }
        if masked == Self.configuredText {
            return Self.configuredText
        }
        return "\(Self.configuredText) (\(masked))"
    }

    /// Formats a safe summary for comma/newline-delimited LLM API keys.
    public static func maskKeyList(_ raw: String?) -> String {
        return Self.maskKeyList(AyuSecretManager.parseLlmApiKeys(raw))
    }

    /// Formats a safe summary for a pre-parsed list of API keys.
    public static func maskKeyList(_ keys: [String]) -> String {
        let sanitized = keys.compactMap { AyuSecretManager.sanitizeDeepLApiKey($0) }
        var unique: [String] = []
        var seen = Set<String>()
        for key in sanitized {
            if seen.insert(key).inserted {
                unique.append(key)
            }
        }
        guard !unique.isEmpty else {
            return Self.notSetText
        }
        if unique.count == 1 {
            let masked = Self.maskSingleKey(unique[0])
            if masked == Self.configuredText {
                return "\(Self.configuredText) (1 key)"
            }
            return "\(Self.configuredText) (\(masked))"
        }
        return "\(Self.configuredText) (\(unique.count) keys)"
    }
}

// MARK: - Regex Filters & Blocking Presentations

/// Pure Foundation summary for the Regex Filters & Shadow Ban management rows.
public struct AyuFilterSummaryPresentation: Equatable, Sendable {
    public let totalFilterCount: Int
    public let globalFilterCount: Int
    public let dialogFilterCount: Int
    public let enabledFilterCount: Int
    public let shadowBanCount: Int
    public let filtersEnabled: Bool
    public let activeFiltersBadge: String
    public let shadowBanBadge: String
    public let detailText: String

    public init(
        totalFilterCount: Int,
        globalFilterCount: Int,
        dialogFilterCount: Int,
        enabledFilterCount: Int,
        shadowBanCount: Int,
        filtersEnabled: Bool,
        activeFiltersBadge: String,
        shadowBanBadge: String,
        detailText: String
    ) {
        self.totalFilterCount = totalFilterCount
        self.globalFilterCount = globalFilterCount
        self.dialogFilterCount = dialogFilterCount
        self.enabledFilterCount = enabledFilterCount
        self.shadowBanCount = shadowBanCount
        self.filtersEnabled = filtersEnabled
        self.activeFiltersBadge = activeFiltersBadge
        self.shadowBanBadge = shadowBanBadge
        self.detailText = detailText
    }
}

/// Pure Foundation row presentation for a single `AyuRegexFilter`.
public struct AyuFilterRowPresentation: Equatable, Sendable {
    public let id: Data
    public let canonicalId: String
    public let pattern: String
    public let dialogId: Int64?
    public let scopeLabel: String
    public let flagsBadge: String
    public let enabled: Bool
    public let caseInsensitive: Bool
    public let reversed: Bool
    public let isExcludedForCurrentDialog: Bool

    public init(
        id: Data,
        canonicalId: String,
        pattern: String,
        dialogId: Int64?,
        scopeLabel: String,
        flagsBadge: String,
        enabled: Bool,
        caseInsensitive: Bool,
        reversed: Bool,
        isExcludedForCurrentDialog: Bool
    ) {
        self.id = id
        self.canonicalId = canonicalId
        self.pattern = pattern
        self.dialogId = dialogId
        self.scopeLabel = scopeLabel
        self.flagsBadge = flagsBadge
        self.enabled = enabled
        self.caseInsensitive = caseInsensitive
        self.reversed = reversed
        self.isExcludedForCurrentDialog = isExcludedForCurrentDialog
    }
}

/// Pure Foundation row presentation for a shadow-banned peer entry.
public struct AyuShadowBanRowPresentation: Equatable, Sendable {
    public let dialogId: Int64
    public let formattedId: String
    public let kindLabel: String

    public init(dialogId: Int64, formattedId: String, kindLabel: String) {
        self.dialogId = dialogId
        self.formattedId = formattedId
        self.kindLabel = kindLabel
    }
}

/// Deterministic result of evaluating a regex pattern against sample text in the live tester.
public enum AyuFilterLiveTestResult: Equatable, Sendable {
    case invalidPattern(String)
    case matched(willHide: Bool)
    case notMatched(willHide: Bool)

    public var willHide: Bool {
        switch self {
        case .invalidPattern:
            return false
        case let .matched(willHide), let .notMatched(willHide):
            return willHide
        }
    }

    public var isValidPattern: Bool {
        if case .invalidPattern = self {
            return false
        }
        return true
    }

    public var statusText: String {
        switch self {
        case let .invalidPattern(message):
            return "Invalid regex: \(message)"
        case let .matched(willHide):
            return willHide
                ? "Matched — message will be hidden"
                : "Matched — message will be kept (Reversed)"
        case let .notMatched(willHide):
            return willHide
                ? "No match — message will be hidden (Reversed)"
                : "No match — message will be kept"
        }
    }
}

/// Pure Foundation builder for regex filter summaries, rows, shadow bans, and live regex tests.
public enum AyuFilterPresentationBuilder {
    public static func buildSummary(
        filters: [AyuRegexFilter],
        configuration: AyuConfiguration
    ) -> AyuFilterSummaryPresentation {
        let globalCount = filters.filter { $0.dialogId == nil }.count
        let dialogCount = filters.count - globalCount
        let enabledCount = filters.filter { $0.enabled }.count
        let shadowBanCount = configuration.shadowBanIds.count

        let activeBadge = "\(enabledCount) active"
        let shadowBadge = shadowBanCount == 1 ? "1 peer" : "\(shadowBanCount) peers"
        let detail = "\(globalCount) global • \(dialogCount) per-chat • \(enabledCount) enabled"

        return AyuFilterSummaryPresentation(
            totalFilterCount: filters.count,
            globalFilterCount: globalCount,
            dialogFilterCount: dialogCount,
            enabledFilterCount: enabledCount,
            shadowBanCount: shadowBanCount,
            filtersEnabled: configuration.filtersEnabled,
            activeFiltersBadge: activeBadge,
            shadowBanBadge: shadowBadge,
            detailText: detail
        )
    }

    public static func buildRow(
        for filter: AyuRegexFilter,
        excludedFilterIds: Set<Data> = [],
        peerTitles: [Int64: String] = [:]
    ) -> AyuFilterRowPresentation {
        let scopeLabel: String
        if let dialogId = filter.dialogId {
            if let title = peerTitles[dialogId]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !title.isEmpty {
                scopeLabel = "\(title) (\(dialogId))"
            } else {
                scopeLabel = "Chat \(dialogId)"
            }
        } else {
            scopeLabel = "Global"
        }

        let isExcluded = filter.dialogId == nil && excludedFilterIds.contains(filter.id)

        var flagParts: [String] = [
            filter.caseInsensitive ? "Case-insensitive" : "Case-sensitive",
        ]
        if filter.reversed {
            flagParts.append("Reversed")
        }
        if !filter.enabled {
            flagParts.append("Disabled")
        }
        if isExcluded {
            flagParts.append("Excluded")
        }

        return AyuFilterRowPresentation(
            id: filter.id,
            canonicalId: filter.canonicalId,
            pattern: filter.text,
            dialogId: filter.dialogId,
            scopeLabel: scopeLabel,
            flagsBadge: flagParts.joined(separator: " • "),
            enabled: filter.enabled,
            caseInsensitive: filter.caseInsensitive,
            reversed: filter.reversed,
            isExcludedForCurrentDialog: isExcluded
        )
    }

    public static func buildRows(
        filters: [AyuRegexFilter],
        excludedFilterIds: Set<Data> = [],
        peerTitles: [Int64: String] = [:]
    ) -> [AyuFilterRowPresentation] {
        return filters.map {
            Self.buildRow(
                for: $0,
                excludedFilterIds: excludedFilterIds,
                peerTitles: peerTitles
            )
        }
    }

    public static func shadowBanPeerKind(for dialogId: Int64) -> String {
        return dialogId >= 0 ? "User" : "Channel"
    }

    public static func buildShadowBanRows(ids: [Int64]) -> [AyuShadowBanRowPresentation] {
        return ids.map { dialogId in
            AyuShadowBanRowPresentation(
                dialogId: dialogId,
                formattedId: String(dialogId),
                kindLabel: Self.shadowBanPeerKind(for: dialogId)
            )
        }
    }

    public static func testPattern(
        _ pattern: String,
        against sampleText: String,
        caseInsensitive: Bool = true,
        reversed: Bool = false
    ) -> AyuFilterLiveTestResult {
        if let validationError = AyuFilterManager.validateRegexPattern(
            pattern,
            caseInsensitive: caseInsensitive
        ) {
            return .invalidPattern(validationError)
        }

        let options: NSRegularExpression.Options = caseInsensitive
            ? [.anchorsMatchLines, .caseInsensitive]
            : [.anchorsMatchLines]
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            return .invalidPattern(error.localizedDescription)
        }

        let nsText = sampleText as NSString
        let totalLength = nsText.length
        var boundedLength = min(totalLength, AyuFilterManager.maxMatchTextUTF16Length)
        if boundedLength < totalLength && boundedLength > 0 {
            let lastUnit = nsText.character(at: boundedLength - 1)
            if lastUnit >= 0xD800 && lastUnit <= 0xDBFF {
                boundedLength -= 1
            }
        }
        let range = NSRange(location: 0, length: boundedLength)
        let matched = regex.firstMatch(in: sampleText, options: [], range: range) != nil

        if matched {
            return .matched(willHide: !reversed)
        } else {
            return .notMatched(willHide: reversed)
        }
    }
}

// MARK: - Translator Settings Presentations

/// Human-readable titles and defaults for Translator configuration options.
public enum AyuTranslatorLabels {
    public static let defaultOpenAiBaseUrl = "https://api.openai.com/v1"
    public static let defaultAnthropicBaseUrl = "https://api.anthropic.com/v1"

    public static let orderedDeepLModes: [String] = ["free", "pro", "deeplx"]
    public static let orderedDeepLFormalityOptions: [String] = ["default", "more", "less"]
    public static let orderedLlmApiFormats: [String] = [
        "openai_chat",
        "openai_responses",
        "anthropic",
        "custom",
    ]

    public static func providerTitle(_ provider: AyuTranslationProvider) -> String {
        switch provider {
        case .telegram:
            return "Telegram (Default)"
        case .google:
            return "Google Translate"
        case .yandex:
            return "Yandex Translate"
        case .native:
            return "Apple Translate (Native)"
        case .deepl:
            return "DeepL"
        case .llm:
            return "LLM (AI)"
        }
    }

    public static func providerTitle(_ rawValue: String) -> String {
        return Self.providerTitle(AyuTranslationProvider.resolve(from: rawValue))
    }

    public static func deepLModeTitle(_ rawValue: String) -> String {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "free":
            return "Free API"
        case "pro":
            return "Pro API"
        case "deeplx":
            return "DeepLX Custom"
        default:
            return "Free API"
        }
    }

    public static func deepLFormalityTitle(_ rawValue: String) -> String {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "default":
            return "Default"
        case "more":
            return "More Formal"
        case "less":
            return "Less Formal"
        default:
            return "Default"
        }
    }

    public static func llmApiFormatTitle(_ rawValue: String) -> String {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "openai_chat":
            return "OpenAI Chat Completions"
        case "openai_responses":
            return "OpenAI Responses"
        case "anthropic":
            return "Anthropic Messages"
        case "custom":
            return "Custom Endpoint"
        default:
            return "OpenAI Chat Completions"
        }
    }

    /// Returns a suggested default base URL when switching LLM API formats if the current URL
    /// is empty or matches the opposite provider's built-in default; otherwise returns `nil`.
    public static func suggestedLlmBaseUrl(forFormat format: String, currentUrl: String) -> String? {
        let normalizedFormat = format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedCurrent = Self.normalizeBaseUrlForComparison(currentUrl)
        let normalizedOpenAi = Self.normalizeBaseUrlForComparison(Self.defaultOpenAiBaseUrl)
        let normalizedAnthropic = Self.normalizeBaseUrlForComparison(Self.defaultAnthropicBaseUrl)

        switch normalizedFormat {
        case "anthropic":
            if normalizedCurrent.isEmpty || normalizedCurrent == normalizedOpenAi {
                return Self.defaultAnthropicBaseUrl
            }
            return nil
        case "openai_chat", "openai_responses":
            if normalizedCurrent.isEmpty || normalizedCurrent == normalizedAnthropic {
                return Self.defaultOpenAiBaseUrl
            }
            return nil
        default:
            return nil
        }
    }

    public static func formatTemperature(_ temperature: Double) -> String {
        guard temperature.isFinite else {
            return "0.3"
        }
        let formatted = String(format: "%.2f", temperature)
        if formatted.hasSuffix("0") && !formatted.hasSuffix(".0") {
            return String(formatted.dropLast())
        }
        return formatted
    }

    public static func systemPromptPreview(_ prompt: String, maxLength: Int = 48) -> String {
        let collapsed = prompt
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else {
            return "Default"
        }
        guard maxLength > 3, collapsed.count > maxLength else {
            return collapsed
        }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }

    private static func normalizeBaseUrlForComparison(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }
}

/// Pure Foundation presentation snapshot for the Translator Settings screen.
public struct AyuTranslatorSettingsPresentation: Equatable, Sendable {
    public let provider: AyuTranslationProvider
    public let providerTitle: String
    public let isCustomHttpProvider: Bool
    public let keepOriginalAfterTranslation: Bool
    public let deepLMode: String
    public let deepLModeTitle: String
    public let deepLFormality: String
    public let deepLFormalityTitle: String
    public let deepLxCustomApi: String
    public let deepLApiKeyStatus: String
    public let llmApiFormat: String
    public let llmApiFormatTitle: String
    public let llmApiUrl: String
    public let llmModel: String
    public let llmTemperature: Double
    public let llmTemperatureText: String
    public let llmSystemPromptPreview: String
    public let llmUseContext: Bool
    public let llmApiKeysStatus: String
    public let llmApiKeyCount: Int

    public init(
        provider: AyuTranslationProvider,
        providerTitle: String,
        isCustomHttpProvider: Bool,
        keepOriginalAfterTranslation: Bool,
        deepLMode: String,
        deepLModeTitle: String,
        deepLFormality: String,
        deepLFormalityTitle: String,
        deepLxCustomApi: String,
        deepLApiKeyStatus: String,
        llmApiFormat: String,
        llmApiFormatTitle: String,
        llmApiUrl: String,
        llmModel: String,
        llmTemperature: Double,
        llmTemperatureText: String,
        llmSystemPromptPreview: String,
        llmUseContext: Bool,
        llmApiKeysStatus: String,
        llmApiKeyCount: Int
    ) {
        self.provider = provider
        self.providerTitle = providerTitle
        self.isCustomHttpProvider = isCustomHttpProvider
        self.keepOriginalAfterTranslation = keepOriginalAfterTranslation
        self.deepLMode = deepLMode
        self.deepLModeTitle = deepLModeTitle
        self.deepLFormality = deepLFormality
        self.deepLFormalityTitle = deepLFormalityTitle
        self.deepLxCustomApi = deepLxCustomApi
        self.deepLApiKeyStatus = deepLApiKeyStatus
        self.llmApiFormat = llmApiFormat
        self.llmApiFormatTitle = llmApiFormatTitle
        self.llmApiUrl = llmApiUrl
        self.llmModel = llmModel
        self.llmTemperature = llmTemperature
        self.llmTemperatureText = llmTemperatureText
        self.llmSystemPromptPreview = llmSystemPromptPreview
        self.llmUseContext = llmUseContext
        self.llmApiKeysStatus = llmApiKeysStatus
        self.llmApiKeyCount = llmApiKeyCount
    }

    public static func make(
        configuration: AyuConfiguration,
        deepLApiKey: String?,
        llmApiKeysRaw: String?
    ) -> AyuTranslatorSettingsPresentation {
        let provider = AyuTranslationProvider.resolve(from: configuration.translationProvider)
        let parsedLlmKeys = AyuSecretManager.parseLlmApiKeys(llmApiKeysRaw)

        return AyuTranslatorSettingsPresentation(
            provider: provider,
            providerTitle: AyuTranslatorLabels.providerTitle(provider),
            isCustomHttpProvider: provider.isCustomHttpProvider,
            keepOriginalAfterTranslation: configuration.keepOriginalAfterTranslation,
            deepLMode: configuration.deepLMode,
            deepLModeTitle: AyuTranslatorLabels.deepLModeTitle(configuration.deepLMode),
            deepLFormality: configuration.deepLFormality,
            deepLFormalityTitle: AyuTranslatorLabels.deepLFormalityTitle(configuration.deepLFormality),
            deepLxCustomApi: configuration.deepLxCustomApi,
            deepLApiKeyStatus: AyuSecretMasker.maskDeepLKeyStatus(deepLApiKey),
            llmApiFormat: configuration.llmApiFormat,
            llmApiFormatTitle: AyuTranslatorLabels.llmApiFormatTitle(configuration.llmApiFormat),
            llmApiUrl: configuration.llmApiUrl,
            llmModel: configuration.llmModel,
            llmTemperature: configuration.llmTemperature,
            llmTemperatureText: AyuTranslatorLabels.formatTemperature(configuration.llmTemperature),
            llmSystemPromptPreview: AyuTranslatorLabels.systemPromptPreview(configuration.llmSystemPrompt),
            llmUseContext: configuration.llmUseContext,
            llmApiKeysStatus: AyuSecretMasker.maskKeyList(parsedLlmKeys),
            llmApiKeyCount: parsedLlmKeys.count
        )
    }

    public static func make(
        configuration: AyuConfiguration,
        secretManager: AyuSecretManager = .shared
    ) -> AyuTranslatorSettingsPresentation {
        return Self.make(
            configuration: configuration,
            deepLApiKey: secretManager.string(forKey: .deepLApiKey),
            llmApiKeysRaw: secretManager.string(forKey: .llmApiKeys)
        )
    }
}

// MARK: - URL Hygiene & Link Preview Presentations

/// Pure Foundation summary for URL Hygiene & Link Preview Rules.
public struct AyuUrlHygieneSummaryPresentation: Equatable, Sendable {
    public let stripUrlTrackingParams: Bool
    public let improveLinkPreviews: Bool
    public let disableOpenLinkWarning: Bool
    public let enabledRulesCount: Int
    public let totalRulesCount: Int
    public let activeRulesBadge: String
    public let detailText: String

    public init(
        stripUrlTrackingParams: Bool,
        improveLinkPreviews: Bool,
        disableOpenLinkWarning: Bool,
        enabledRulesCount: Int,
        totalRulesCount: Int,
        activeRulesBadge: String,
        detailText: String
    ) {
        self.stripUrlTrackingParams = stripUrlTrackingParams
        self.improveLinkPreviews = improveLinkPreviews
        self.disableOpenLinkWarning = disableOpenLinkWarning
        self.enabledRulesCount = enabledRulesCount
        self.totalRulesCount = totalRulesCount
        self.activeRulesBadge = activeRulesBadge
        self.detailText = detailText
    }
}

/// Pure Foundation result of evaluating a sample URL against `AyuUrlHygiene`.
public struct AyuUrlLiveTestResult: Equatable, Sendable {
    public let originalUrl: String
    public let isUnsafeExternal: Bool
    public let strippedUrl: String
    public let didStripTracking: Bool
    public let rewrittenPreviewUrl: String
    public let didRewritePreview: Bool
    public let combinedUrl: String
    public let summaryLines: [String]

    public init(
        originalUrl: String,
        isUnsafeExternal: Bool,
        strippedUrl: String,
        didStripTracking: Bool,
        rewrittenPreviewUrl: String,
        didRewritePreview: Bool,
        combinedUrl: String,
        summaryLines: [String]
    ) {
        self.originalUrl = originalUrl
        self.isUnsafeExternal = isUnsafeExternal
        self.strippedUrl = strippedUrl
        self.didStripTracking = didStripTracking
        self.rewrittenPreviewUrl = rewrittenPreviewUrl
        self.didRewritePreview = didRewritePreview
        self.combinedUrl = combinedUrl
        self.summaryLines = summaryLines
    }
}

/// Pure Foundation builder for URL Hygiene summaries and live URL testing.
public enum AyuUrlHygienePresentationBuilder {
    public static func buildSummary(
        configuration: AyuConfiguration
    ) -> AyuUrlHygieneSummaryPresentation {
        let total = configuration.linkPreviewRules.count
        let enabled = configuration.linkPreviewRules.filter { $0.enabled }.count
        let badge = "\(enabled)/\(total) active"
        let detail = "\(enabled) of \(total) preview rules enabled"

        return AyuUrlHygieneSummaryPresentation(
            stripUrlTrackingParams: configuration.stripUrlTrackingParams,
            improveLinkPreviews: configuration.improveLinkPreviews,
            disableOpenLinkWarning: configuration.disableOpenLinkWarning,
            enabledRulesCount: enabled,
            totalRulesCount: total,
            activeRulesBadge: badge,
            detailText: detail
        )
    }

    public static func testUrl(
        _ rawUrl: String,
        configuration: AyuConfiguration
    ) -> AyuUrlLiveTestResult {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUnsafe = AyuUrlHygiene.isUnsafeExternalUrl(trimmed)
        let stripped = AyuUrlHygiene.stripTrackingParams(trimmed)
        let didStrip = stripped != trimmed
        let rewritten = AyuUrlHygiene.rewriteLinkPreviewUrl(
            stripped,
            rules: configuration.linkPreviewRules
        )
        let didRewrite = rewritten != stripped
        let combined = AyuUrlHygiene.cleanAndRewrite(
            trimmed,
            stripTracking: configuration.stripUrlTrackingParams,
            improvePreviews: configuration.improveLinkPreviews,
            rules: configuration.linkPreviewRules
        )

        var lines: [String] = [
            isUnsafe ? "Unsafe External Scheme: Blocked" : "External Scheme: Safe",
            didStrip
                ? "Tracking Stripped: \(stripped)"
                : "Tracking Stripped: No tracking parameters removed",
            didRewrite
                ? "Preview Rewrite: \(rewritten)"
                : "Preview Rewrite: No enabled rule matched",
        ]
        if combined != trimmed {
            lines.append("Effective Output (Current Toggles): \(combined)")
        }

        return AyuUrlLiveTestResult(
            originalUrl: trimmed,
            isUnsafeExternal: isUnsafe,
            strippedUrl: stripped,
            didStripTracking: didStrip,
            rewrittenPreviewUrl: rewritten,
            didRewritePreview: didRewrite,
            combinedUrl: combined,
            summaryLines: lines
        )
    }
}
