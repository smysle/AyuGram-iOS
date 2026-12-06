#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

/// Native `.insetGrouped` Translator Settings screen supporting all 6 AyuGram translation
/// providers (Telegram, Google, Yandex, Native, DeepL Free/Pro/DeepLX, and LLM OpenAI/Anthropic/Custom),
/// Keychain-isolated secret management with safe masking, async model discovery, and live connection testing.
public final class AyuTranslatorSettingsViewController: UITableViewController, AyuThemeableViewController {
    private enum SectionKind {
        case provider
        case deepL
        case llm
        case diagnostics
    }

    private enum ProviderRow: Int, CaseIterable {
        case activeProvider
        case keepOriginal
    }

    private enum DeepLRow {
        case mode
        case formality
        case customApiUrl
        case apiKey
    }

    private enum LlmRow: Int, CaseIterable {
        case apiFormat
        case apiBaseUrl
        case model
        case fetchModels
        case temperature
        case systemPrompt
        case useContext
        case apiKeys
    }

    private enum DiagnosticsRow: Int, CaseIterable {
        case testConnection
        case clearCache
    }

    private var palette: AyuThemePalette
    private var configuration: AyuConfiguration
    private var presentation: AyuTranslatorSettingsPresentation
    private var isTestingConnection: Bool = false
    private var isFetchingModels: Bool = false

    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var secretObserver: NSObjectProtocol?
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?
    private nonisolated(unsafe) var activeConnectionTask: Task<Void, Never>?
    private nonisolated(unsafe) var activeModelsTask: Task<Void, Never>?

    public init(palette: AyuThemePalette = AyuThemePalette()) {
        self.palette = palette
        let current = AyuSettingsManager.shared.currentConfiguration
        self.configuration = current
        self.presentation = AyuTranslatorSettingsPresentation.make(configuration: current)
        super.init(style: .insetGrouped)
        self.title = AyuLocalization.string(.translatorTitle)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.activeConnectionTask?.cancel()
        self.activeModelsTask?.cancel()
        if let observer = self.settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.secretObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.localizationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(AyuM2ToggleCell.self, forCellReuseIdentifier: AyuM2ToggleCell.reuseIdentifier)
        self.tableView.register(AyuM2ValueCell.self, forCellReuseIdentifier: AyuM2ValueCell.reuseIdentifier)
        self.tableView.register(AyuM2ActionCell.self, forCellReuseIdentifier: AyuM2ActionCell.reuseIdentifier)

        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 52.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshState()
            }
        }

        self.secretObserver = NotificationCenter.default.addObserver(
            forName: AyuSecretManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshState()
            }
        }

        self.localizationObserver = NotificationCenter.default.addObserver(
            forName: AyuLocalization.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadLocalization()
            }
        }

        self.applyThemePalette(self.palette)
        self.refreshState()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AyuM2PresentationHelper.installModalCloseButtonIfNeeded(
            on: self,
            palette: self.palette,
            action: #selector(self.dismissModalTapped)
        )
        self.refreshState()
    }

    @objc private func dismissModalTapped() {
        self.dismiss(animated: true)
    }

    public func applyThemePalette(_ palette: AyuThemePalette) {
        self.palette = palette
        self.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
        self.view.backgroundColor = palette.backgroundColor
        self.tableView.backgroundColor = palette.backgroundColor
        self.tableView.separatorColor = palette.separatorColor
        self.navigationItem.leftBarButtonItem?.tintColor = palette.accentColor
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    public func reloadLocalization() {
        self.title = AyuLocalization.string(.translatorTitle)
        self.refreshState()
    }

    // MARK: - State & Sections

    private func refreshState() {
        let current = AyuSettingsManager.shared.currentConfiguration
        self.configuration = current
        self.presentation = AyuTranslatorSettingsPresentation.make(configuration: current)
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private func mutateConfiguration(_ mutate: (inout AyuConfiguration) -> Void) {
        do {
            try AyuSettingsManager.shared.update(mutate)
        } catch {
            AyuToastHelper.show(
                message: AyuLocalization.string(.couldNotSaveSetting),
                in: self,
                palette: self.palette
            )
        }
    }

    private var activeSections: [SectionKind] {
        var list: [SectionKind] = [.provider]
        switch self.presentation.provider {
        case .deepl:
            list.append(.deepL)
        case .llm:
            list.append(.llm)
        case .telegram, .google, .yandex, .native:
            break
        }
        if self.presentation.isCustomHttpProvider {
            list.append(.diagnostics)
        }
        return list
    }

    private var activeDeepLRows: [DeepLRow] {
        if self.presentation.deepLMode == "deeplx" {
            return [.mode, .customApiUrl, .apiKey]
        }
        return [.mode, .formality, .apiKey]
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        return self.activeSections.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch self.activeSections[section] {
        case .provider:
            return ProviderRow.allCases.count
        case .deepL:
            return self.activeDeepLRows.count
        case .llm:
            return LlmRow.allCases.count
        case .diagnostics:
            return DiagnosticsRow.allCases.count
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch self.activeSections[section] {
        case .provider:
            return AyuLocalization.string(.translationProvider)
        case .deepL:
            return AyuLocalization.string(.deepLSection)
        case .llm:
            return AyuLocalization.string(.llmSection)
        case .diagnostics:
            return AyuLocalization.string(.translatorDiagnosticsSection)
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch self.activeSections[section] {
        case .provider:
            return AyuLocalization.string(.sectionTranslatorFooter)
        case .deepL:
            if self.presentation.deepLMode == "deeplx" {
                return AyuUIL10n.text(
                    en: "DeepLX connects to a custom DeepLX-compatible HTTP endpoint. API key is optional unless required by your instance.",
                    zhHans: "DeepLX 将连接到自定义的 DeepLX 兼容 HTTP 接口。除非您的服务端要求，否则 API 密钥为可选项。",
                    ru: "DeepLX подключается к пользовательской HTTP-конечной точке. API-ключ необязателен, если не требуется вашим сервером."
                )
            }
            return AyuUIL10n.text(
                en: "Free API uses api-free.deepl.com; Pro API uses api.deepl.com. Formality applies to supported target languages.",
                zhHans: "Free API 使用 api-free.deepl.com；Pro API 使用 api.deepl.com。语气风格仅对支持的目标语言生效。",
                ru: "Free API использует api-free.deepl.com; Pro API использует api.deepl.com. Стиль речи применяется для поддерживаемых языков."
            )
        case .llm:
            let note = self.presentation.llmApiFormat == "anthropic"
                ? AyuUIL10n.text(
                    en: "Anthropic Messages clamps temperature values above 1.0 to 1.0.",
                    zhHans: "Anthropic Messages 会将高于 1.0 的温度值自动限制为 1.0。",
                    ru: "Anthropic Messages ограничивает значения температуры выше 1.0 до 1.0."
                )
                : AyuUIL10n.text(
                    en: "Supports multiple comma/newline-separated API keys with automatic round-robin rotation.",
                    zhHans: "支持以逗号或换行分隔的多个 API 密钥，并自动轮询切换。",
                    ru: "Поддерживается несколько API-ключей через запятую или с новой строки с автоматической ротацией."
                )
            return note
        case .diagnostics:
            return AyuUIL10n.text(
                en: "Test Connection translates \"Hello\" (en → zh-CN) bypassing cache. Error messages automatically redact API keys.",
                zhHans: "连接测试将绕过缓存翻译 \"Hello\"（en → zh-CN）。报错信息会自动隐藏 API 密钥。",
                ru: "Проверка подключения переводит «Hello» (en → zh-CN) в обход кэша. API-ключи автоматически скрываются в ошибках."
            )
        }
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        switch self.activeSections[indexPath.section] {
        case .provider:
            guard let row = ProviderRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .activeProvider:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.translationProvider),
                    value: self.presentation.providerTitle,
                    showsDisclosure: true
                )
            case .keepOriginal:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.keepOriginalAfterTranslation),
                    subtitle: AyuLocalization.string(.keepOriginalAfterTranslationSub),
                    isOn: self.presentation.keepOriginalAfterTranslation
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.keepOriginalAfterTranslation = isOn }
                }
            }

        case .deepL:
            let row = self.activeDeepLRows[indexPath.row]
            switch row {
            case .mode:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.deepLMode),
                    value: self.presentation.deepLModeTitle,
                    showsDisclosure: true
                )
            case .formality:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.deepLFormality),
                    value: self.presentation.deepLFormalityTitle,
                    showsDisclosure: true
                )
            case .customApiUrl:
                let display = self.presentation.deepLxCustomApi.isEmpty
                    ? AyuLocalization.string(.secretNotSet)
                    : self.presentation.deepLxCustomApi
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.deepLxCustomApi),
                    value: display,
                    showsDisclosure: true
                )
            case .apiKey:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.deepLApiKey),
                    subtitle: AyuUIL10n.text(
                        en: "Stored securely in Keychain",
                        zhHans: "安全保存在系统钥匙串中",
                        ru: "Безопасно хранится в Связке ключей"
                    ),
                    value: self.presentation.deepLApiKeyStatus,
                    showsDisclosure: true
                )
            }

        case .llm:
            guard let row = LlmRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .apiFormat:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.llmApiFormat),
                    value: self.presentation.llmApiFormatTitle,
                    showsDisclosure: true
                )
            case .apiBaseUrl:
                let display = self.presentation.llmApiUrl.isEmpty
                    ? AyuLocalization.string(.secretNotSet)
                    : self.presentation.llmApiUrl
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.llmApiUrl),
                    value: display,
                    showsDisclosure: true
                )
            case .model:
                let display = self.presentation.llmModel.isEmpty
                    ? AyuLocalization.string(.secretNotSet)
                    : self.presentation.llmModel
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.llmModel),
                    value: display,
                    showsDisclosure: true
                )
            case .fetchModels:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: self.isFetchingModels
                        ? AyuUIL10n.text(
                            en: "Fetching Available Models…",
                            zhHans: "正在拉取模型列表…",
                            ru: "Загрузка списка моделей…"
                        )
                        : AyuLocalization.string(.llmFetchModels),
                    isDestructive: false,
                    isLoading: self.isFetchingModels,
                    isEnabled: !self.isFetchingModels
                )
            case .temperature:
                let subtitle = self.presentation.llmApiFormat == "anthropic"
                    ? AyuUIL10n.text(
                        en: "Range 0.0–2.0 (Anthropic clamps > 1.0 to 1.0)",
                        zhHans: "范围 0.0–2.0（Anthropic 会将 > 1.0 限制为 1.0）",
                        ru: "Диапазон 0.0–2.0 (Anthropic ограничивает > 1.0 до 1.0)"
                    )
                    : AyuUIL10n.text(en: "Range 0.0–2.0", zhHans: "范围 0.0–2.0", ru: "Диапазон 0.0–2.0")
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.llmTemperature),
                    subtitle: subtitle,
                    value: self.presentation.llmTemperatureText,
                    showsDisclosure: true
                )
            case .systemPrompt:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.llmSystemPrompt),
                    value: self.presentation.llmSystemPromptPreview,
                    showsDisclosure: true
                )
            case .useContext:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.llmUseContext),
                    subtitle: AyuLocalization.string(.llmUseContextSub),
                    isOn: self.presentation.llmUseContext
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.llmUseContext = isOn }
                }
            case .apiKeys:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.llmApiKeys),
                    subtitle: AyuUIL10n.text(
                        en: "Comma or newline separated; stored in Keychain",
                        zhHans: "以逗号或换行分隔，安全保存于钥匙串",
                        ru: "Через запятую или с новой строки; хранятся в Связке ключей"
                    ),
                    value: self.presentation.llmApiKeysStatus,
                    showsDisclosure: true
                )
            }

        case .diagnostics:
            guard let row = DiagnosticsRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .testConnection:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: self.isTestingConnection
                        ? AyuLocalization.string(.translatorTesting)
                        : AyuLocalization.string(.translatorTestConnection),
                    isDestructive: false,
                    isLoading: self.isTestingConnection,
                    isEnabled: !self.isTestingConnection
                )
            case .clearCache:
                let count = AyuTranslator.shared.cacheCount
                let baseTitle = AyuLocalization.string(.translatorClearCache)
                let title = count > 0 ? "\(baseTitle) (\(count))" : baseTitle
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: title,
                    isDestructive: true,
                    isLoading: false,
                    isEnabled: true
                )
            }
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch self.activeSections[indexPath.section] {
        case .provider:
            if ProviderRow(rawValue: indexPath.row) == .activeProvider {
                self.presentProviderPicker(sourceIndexPath: indexPath)
            }

        case .deepL:
            let row = self.activeDeepLRows[indexPath.row]
            switch row {
            case .mode:
                self.presentDeepLModePicker(sourceIndexPath: indexPath)
            case .formality:
                self.presentDeepLFormalityPicker(sourceIndexPath: indexPath)
            case .customApiUrl:
                self.presentTextEditorAlert(
                    title: AyuLocalization.string(.deepLxCustomApi),
                    message: AyuUIL10n.text(
                        en: "Enter your full DeepLX endpoint URL (http:// or https://).",
                        zhHans: "输入完整的 DeepLX 接口地址（http:// 或 https://）。",
                        ru: "Введите полный URL конечной точки DeepLX (http:// или https://)."
                    ),
                    currentValue: self.configuration.deepLxCustomApi,
                    placeholder: "https://your-deeplx.example/translate",
                    keyboardType: .URL
                ) { [weak self] newValue in
                    self?.mutateConfiguration { $0.deepLxCustomApi = newValue }
                }
            case .apiKey:
                self.presentDeepLApiKeyAlert()
            }

        case .llm:
            guard let row = LlmRow(rawValue: indexPath.row) else {
                return
            }
            switch row {
            case .apiFormat:
                self.presentLlmApiFormatPicker(sourceIndexPath: indexPath)
            case .apiBaseUrl:
                self.presentTextEditorAlert(
                    title: AyuLocalization.string(.llmApiUrl),
                    message: AyuUIL10n.text(
                        en: "Enter the base URL for your OpenAI-compatible, Anthropic, or custom endpoint.",
                        zhHans: "输入 OpenAI 兼容、Anthropic 或自定义端点的基础 URL。",
                        ru: "Введите базовый URL для OpenAI-совместимого, Anthropic или своего сервера."
                    ),
                    currentValue: self.configuration.llmApiUrl,
                    placeholder: AyuTranslatorLabels.defaultOpenAiBaseUrl,
                    keyboardType: .URL
                ) { [weak self] newValue in
                    self?.mutateConfiguration { $0.llmApiUrl = newValue }
                }
            case .model:
                self.presentTextEditorAlert(
                    title: AyuLocalization.string(.llmModel),
                    message: AyuUIL10n.text(
                        en: "Enter the model identifier (e.g. gpt-4.1-mini or claude-3-5-haiku-latest).",
                        zhHans: "输入模型标识（例如 gpt-4.1-mini 或 claude-3-5-haiku-latest）。",
                        ru: "Введите идентификатор модели (например, gpt-4.1-mini или claude-3-5-haiku-latest)."
                    ),
                    currentValue: self.configuration.llmModel,
                    placeholder: "gpt-4.1-mini",
                    keyboardType: .asciiCapable
                ) { [weak self] newValue in
                    self?.mutateConfiguration { $0.llmModel = newValue }
                }
            case .fetchModels:
                self.triggerFetchLlmModels()
            case .temperature:
                self.presentTemperatureEditor()
            case .systemPrompt:
                self.presentSystemPromptEditor()
            case .useContext:
                break
            case .apiKeys:
                self.presentLlmApiKeysAlert()
            }

        case .diagnostics:
            guard let row = DiagnosticsRow(rawValue: indexPath.row) else {
                return
            }
            switch row {
            case .testConnection:
                self.triggerTestConnection()
            case .clearCache:
                AyuTranslator.shared.clearCache()
                self.refreshState()
                AyuToastHelper.show(
                    message: AyuLocalization.string(.translatorCacheCleared),
                    in: self,
                    palette: self.palette
                )
            }
        }
    }

    // MARK: - Pickers & Editors

    private func presentProviderPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.translationProvider),
            message: AyuUIL10n.text(
                en: "Select the backend used to translate messages.",
                zhHans: "选择用于翻译消息的后端引擎。",
                ru: "Выберите движок для перевода сообщений."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        for provider in AyuTranslationProvider.allCases {
            let isSelected = self.presentation.provider == provider
            let label = isSelected
                ? "✓ \(AyuTranslatorLabels.providerTitle(provider))"
                : AyuTranslatorLabels.providerTitle(provider)
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.translationProvider = provider.rawValue }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        AyuM2PresentationHelper.configurePopover(
            for: sheet,
            in: self,
            tableView: self.tableView,
            sourceIndexPath: sourceIndexPath
        )
        self.present(sheet, animated: true)
    }

    private func presentDeepLModePicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.deepLMode),
            message: AyuUIL10n.text(
                en: "Choose between DeepL Free API, Pro API, or a custom DeepLX endpoint.",
                zhHans: "选择 DeepL Free API、Pro API 或自定义 DeepLX 端点。",
                ru: "Выберите DeepL Free API, Pro API или пользовательскую точку DeepLX."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        for mode in AyuTranslatorLabels.orderedDeepLModes {
            let isSelected = self.presentation.deepLMode == mode
            let label = isSelected
                ? "✓ \(AyuTranslatorLabels.deepLModeTitle(mode))"
                : AyuTranslatorLabels.deepLModeTitle(mode)
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.deepLMode = mode }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        AyuM2PresentationHelper.configurePopover(
            for: sheet,
            in: self,
            tableView: self.tableView,
            sourceIndexPath: sourceIndexPath
        )
        self.present(sheet, animated: true)
    }

    private func presentDeepLFormalityPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.deepLFormality),
            message: AyuUIL10n.text(
                en: "Choose tone formality for supported target languages.",
                zhHans: "为支持的目标语言选择译文语气风格。",
                ru: "Выберите стиль речи для поддерживаемых языков перевода."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        for formality in AyuTranslatorLabels.orderedDeepLFormalityOptions {
            let isSelected = self.presentation.deepLFormality == formality
            let label = isSelected
                ? "✓ \(AyuTranslatorLabels.deepLFormalityTitle(formality))"
                : AyuTranslatorLabels.deepLFormalityTitle(formality)
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.deepLFormality = formality }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        AyuM2PresentationHelper.configurePopover(
            for: sheet,
            in: self,
            tableView: self.tableView,
            sourceIndexPath: sourceIndexPath
        )
        self.present(sheet, animated: true)
    }

    private func presentLlmApiFormatPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.llmApiFormat),
            message: AyuUIL10n.text(
                en: "Select the request schema expected by your LLM endpoint.",
                zhHans: "选择您的 LLM 接口所需的请求协议格式。",
                ru: "Выберите формат запросов для вашей конечной точки LLM."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        for format in AyuTranslatorLabels.orderedLlmApiFormats {
            let isSelected = self.presentation.llmApiFormat == format
            let label = isSelected
                ? "✓ \(AyuTranslatorLabels.llmApiFormatTitle(format))"
                : AyuTranslatorLabels.llmApiFormatTitle(format)
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                guard let self = self else {
                    return
                }
                let suggestedUrl = AyuTranslatorLabels.suggestedLlmBaseUrl(
                    forFormat: format,
                    currentUrl: self.configuration.llmApiUrl
                )
                self.mutateConfiguration { config in
                    config.llmApiFormat = format
                    if let suggestedUrl = suggestedUrl {
                        config.llmApiUrl = suggestedUrl
                    }
                }
                if let suggestedUrl = suggestedUrl {
                    AyuToastHelper.show(
                        message: AyuUIL10n.format(
                            en: "Updated Base URL to %@",
                            zhHans: "已更新基础地址为 %@",
                            ru: "Базовый URL обновлён: %@",
                            suggestedUrl
                        ),
                        in: self,
                        palette: self.palette
                    )
                }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        AyuM2PresentationHelper.configurePopover(
            for: sheet,
            in: self,
            tableView: self.tableView,
            sourceIndexPath: sourceIndexPath
        )
        self.present(sheet, animated: true)
    }

    private func presentTextEditorAlert(
        title: String,
        message: String,
        currentValue: String,
        placeholder: String,
        keyboardType: UIKeyboardType,
        onSave: @escaping (String) -> Void
    ) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.text = currentValue
            textField.placeholder = placeholder
            textField.keyboardType = keyboardType
            textField.autocorrectionType = .no
            textField.autocapitalizationType = .none
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.save), style: .default) { [weak alert] _ in
            let text = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            onSave(text)
        })
        self.present(alert, animated: true)
    }

    private func presentTemperatureEditor() {
        let message = self.configuration.llmApiFormat == "anthropic"
            ? AyuUIL10n.text(
                en: "Enter a temperature between 0.0 and 2.0. Note: Anthropic Messages clamps values above 1.0 to 1.0.",
                zhHans: "请输入 0.0 到 2.0 之间的温度值。注意：Anthropic Messages 会将大于 1.0 的值限制为 1.0。",
                ru: "Введите температуру от 0.0 до 2.0. Примечание: Anthropic Messages ограничивает значения выше 1.0 до 1.0."
            )
            : AyuUIL10n.text(
                en: "Enter a temperature between 0.0 and 2.0 (default 0.3).",
                zhHans: "请输入 0.0 到 2.0 之间的温度值（默认 0.3）。",
                ru: "Введите температуру от 0.0 до 2.0 (по умолчанию 0.3)."
            )
        let alert = UIAlertController(
            title: AyuLocalization.string(.llmTemperature),
            message: message,
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.text = self.presentation.llmTemperatureText
            textField.placeholder = "0.3"
            textField.keyboardType = .decimalPad
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.save), style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let raw = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: ".")
            guard let parsed = Double(raw), parsed.isFinite, parsed >= 0.0, parsed <= 2.0 else {
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "Temperature must be between 0.0 and 2.0",
                        zhHans: "温度值必须介于 0.0 和 2.0 之间",
                        ru: "Температура должна быть от 0.0 до 2.0"
                    ),
                    in: self,
                    palette: self.palette
                )
                return
            }
            self.mutateConfiguration { $0.llmTemperature = parsed }
        })
        self.present(alert, animated: true)
    }

    private func presentSystemPromptEditor() {
        let editor = AyuM2RawTextEditorViewController(
            title: AyuLocalization.string(.llmSystemPrompt),
            headerText: AyuUIL10n.text(
                en: "Optional custom translation instructions appended inside <USER_INSTRUCTIONS>. Leave empty to use the built-in translator rules.",
                zhHans: "可选的自定义翻译指令（附加于 <USER_INSTRUCTIONS> 中）。留空则使用内置默认翻译规则。",
                ru: "Дополнительные инструкции перевода (внутри <USER_INSTRUCTIONS>). Оставьте пустым для стандартных правил."
            ),
            initialText: self.configuration.llmSystemPrompt,
            defaultText: "",
            isMonospaced: false,
            palette: self.palette
        ) { [weak self] newPrompt in
            self?.mutateConfiguration { $0.llmSystemPrompt = newPrompt }
        }
        let nav = UINavigationController(rootViewController: editor)
        nav.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        self.present(nav, animated: true)
    }

    private func presentDeepLApiKeyAlert() {
        let status = self.presentation.deepLApiKeyStatus
        let alert = UIAlertController(
            title: AyuLocalization.string(.deepLApiKey),
            message: AyuUIL10n.format(
                en: "Current status: %@.\nEnter a new API key to replace the stored credential, or clear it.",
                zhHans: "当前状态：%@。\n输入新的 API 密钥以替换已保存的凭据，或点击清除。",
                ru: "Текущий статус: %@.\nВведите новый API-ключ для замены или очистите сохранённый.",
                status
            ),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.placeholder = AyuLocalization.string(.deepLApiKey)
            textField.isSecureTextEntry = true
            textField.autocorrectionType = .no
            textField.autocapitalizationType = .none
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.save), style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let raw = alert?.textFields?.first?.text
            guard let sanitized = AyuSecretManager.sanitizeDeepLApiKey(raw) else {
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "API key is empty",
                        zhHans: "API 密钥为空",
                        ru: "API-ключ пуст"
                    ),
                    in: self,
                    palette: self.palette
                )
                return
            }
            AyuSecretManager.shared.set(sanitized, forKey: .deepLApiKey)
            self.refreshState()
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "DeepL API key saved",
                    zhHans: "已保存 DeepL API 密钥",
                    ru: "API-ключ DeepL сохранён"
                ),
                in: self,
                palette: self.palette
            )
        })
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.clear), style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            AyuSecretManager.shared.removeValue(forKey: .deepLApiKey)
            self.refreshState()
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "DeepL API key cleared",
                    zhHans: "已清除 DeepL API 密钥",
                    ru: "API-ключ DeepL очищен"
                ),
                in: self,
                palette: self.palette
            )
        })
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        self.present(alert, animated: true)
    }

    private func presentLlmApiKeysAlert() {
        let status = self.presentation.llmApiKeysStatus
        let alert = UIAlertController(
            title: AyuLocalization.string(.llmApiKeys),
            message: AyuUIL10n.format(
                en: "Current status: %@.\nEnter one or more comma-separated API keys (or paste a newline-separated list from clipboard) for automatic round-robin rotation.",
                zhHans: "当前状态：%@。\n输入一个或多个逗号分隔的 API 密钥（或从剪贴板粘贴换行分隔列表），将自动轮询使用。",
                ru: "Текущий статус: %@.\nВведите один или несколько API-ключей через запятую (или вставьте список из буфера обмена) для ротации.",
                status
            ),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.placeholder = "sk-key1, sk-key2"
            textField.isSecureTextEntry = true
            textField.autocorrectionType = .no
            textField.autocapitalizationType = .none
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.save), style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let raw = alert?.textFields?.first?.text
            self.saveLlmApiKeysRaw(raw)
        })
        alert.addAction(
            UIAlertAction(
                title: AyuUIL10n.text(
                    en: "Paste from Clipboard",
                    zhHans: "从剪贴板粘贴",
                    ru: "Вставить из буфера"
                ),
                style: .default
            ) { [weak self] _ in
                guard let self = self else {
                    return
                }
                let raw = UIPasteboard.general.string
                self.saveLlmApiKeysRaw(raw)
            }
        )
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.clear), style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            AyuSecretManager.shared.removeValue(forKey: .llmApiKeys)
            self.refreshState()
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "LLM API keys cleared",
                    zhHans: "已清除 LLM API 密钥",
                    ru: "API-ключи LLM очищены"
                ),
                in: self,
                palette: self.palette
            )
        })
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        self.present(alert, animated: true)
    }

    private func saveLlmApiKeysRaw(_ raw: String?) {
        let parsed = AyuSecretManager.parseLlmApiKeys(raw)
        guard !parsed.isEmpty else {
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "No valid API keys provided",
                    zhHans: "未提供有效的 API 密钥",
                    ru: "Не указаны корректные API-ключи"
                ),
                in: self,
                palette: self.palette
            )
            return
        }
        let normalized = parsed.joined(separator: "\n")
        AyuSecretManager.shared.set(normalized, forKey: .llmApiKeys)
        self.refreshState()
        let label = AyuUIL10n.format(
            en: parsed.count == 1 ? "Saved 1 LLM API key" : "Saved %d LLM API keys",
            zhHans: "已保存 %d 个 LLM API 密钥",
            ru: "Сохранено ключей LLM: %d",
            parsed.count
        )
        AyuToastHelper.show(message: label, in: self, palette: self.palette)
    }

    // MARK: - Async Network Operations

    private func triggerFetchLlmModels() {
        guard !self.isFetchingModels else {
            return
        }
        self.isFetchingModels = true
        self.tableView.reloadData()

        let configSnapshot = self.configuration
        self.activeModelsTask?.cancel()
        self.activeModelsTask = Task { @MainActor [weak self] in
            do {
                let models = try await AyuTranslator.shared.fetchLlmModels(configuration: configSnapshot)
                guard let self = self, !Task.isCancelled else {
                    return
                }
                self.isFetchingModels = false
                self.tableView.reloadData()
                self.presentFetchedModelsPicker(models: models)
            } catch {
                guard let self = self, !Task.isCancelled else {
                    return
                }
                self.isFetchingModels = false
                self.tableView.reloadData()
                let message = Self.redactedErrorMessage(for: error)
                let alert = UIAlertController(
                    title: AyuLocalization.string(.error),
                    message: message,
                    preferredStyle: .alert
                )
                alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                alert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
                self.present(alert, animated: true)
            }
        }
    }

    private func presentFetchedModelsPicker(models: [String]) {
        guard !models.isEmpty else {
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "No models returned by endpoint",
                    zhHans: "接口未返回可用模型",
                    ru: "Сервер не вернул список моделей"
                ),
                in: self,
                palette: self.palette
            )
            return
        }

        let picker = AyuModelPickerViewController(
            models: models,
            selectedModel: self.configuration.llmModel,
            palette: self.palette
        ) { [weak self] chosenModel in
            self?.mutateConfiguration { $0.llmModel = chosenModel }
        }
        let nav = UINavigationController(rootViewController: picker)
        nav.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        self.present(nav, animated: true)
    }

    private func triggerTestConnection() {
        guard !self.isTestingConnection else {
            return
        }
        self.isTestingConnection = true
        self.tableView.reloadData()

        let configSnapshot = self.configuration
        self.activeConnectionTask?.cancel()
        self.activeConnectionTask = Task { @MainActor [weak self] in
            do {
                let preview = try await AyuTranslator.shared.testConnection(configuration: configSnapshot)
                guard let self = self, !Task.isCancelled else {
                    return
                }
                self.isTestingConnection = false
                self.tableView.reloadData()

                let alert = UIAlertController(
                    title: AyuLocalization.string(.success),
                    message: "\"Hello\" → \"\(preview)\"",
                    preferredStyle: .alert
                )
                alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                alert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
                self.present(alert, animated: true)
                AyuToastHelper.show(
                    message: AyuLocalization.string(.success),
                    in: self,
                    palette: self.palette
                )
            } catch {
                guard let self = self, !Task.isCancelled else {
                    return
                }
                self.isTestingConnection = false
                self.tableView.reloadData()

                let message = Self.redactedErrorMessage(for: error)
                let alert = UIAlertController(
                    title: AyuLocalization.string(.error),
                    message: message,
                    preferredStyle: .alert
                )
                alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                alert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
                self.present(alert, animated: true)
            }
        }
    }

    private static func redactedErrorMessage(for error: Error) -> String {
        if let translationError = error as? AyuTranslationError {
            return translationError.userFacingMessage
        }
        var secrets = AyuSecretManager.shared.parsedLlmApiKeys()
        if let deepLKey = AyuSecretManager.shared.sanitizedDeepLApiKey() {
            secrets.append(deepLKey)
        }
        return AyuTranslator.sanitizeErrorMessage(
            error.localizedDescription,
            statusCode: nil,
            secrets: secrets,
            endpointUrl: nil
        )
    }

    // MARK: - Cell Helpers

    private func dequeueToggleCell(
        tableView: UITableView,
        indexPath: IndexPath,
        title: String,
        subtitle: String?,
        isOn: Bool,
        onToggle: @escaping (Bool) -> Void
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: AyuM2ToggleCell.reuseIdentifier,
            for: indexPath
        ) as? AyuM2ToggleCell else {
            return UITableViewCell()
        }
        cell.configure(
            title: title,
            subtitle: subtitle,
            isOn: isOn,
            palette: self.palette,
            onToggle: onToggle
        )
        return cell
    }

    private func dequeueValueCell(
        tableView: UITableView,
        indexPath: IndexPath,
        title: String,
        subtitle: String? = nil,
        value: String,
        showsDisclosure: Bool
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: AyuM2ValueCell.reuseIdentifier,
            for: indexPath
        ) as? AyuM2ValueCell else {
            return UITableViewCell()
        }
        cell.configure(
            title: title,
            subtitle: subtitle,
            value: value,
            showsDisclosure: showsDisclosure,
            palette: self.palette
        )
        return cell
    }

    private func dequeueActionCell(
        tableView: UITableView,
        indexPath: IndexPath,
        title: String,
        isDestructive: Bool,
        isLoading: Bool,
        isEnabled: Bool
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: AyuM2ActionCell.reuseIdentifier,
            for: indexPath
        ) as? AyuM2ActionCell else {
            return UITableViewCell()
        }
        cell.configure(
            title: title,
            isDestructive: isDestructive,
            isLoading: isLoading,
            isEnabled: isEnabled,
            palette: self.palette
        )
        return cell
    }
}

// MARK: - Searchable LLM Model Picker

private final class AyuModelPickerViewController: UITableViewController, UISearchResultsUpdating, AyuThemeableViewController {
    private static let cellId = "AyuModelPickerCell"

    private let allModels: [String]
    private var filteredModels: [String]
    private let selectedModel: String
    private let onSelect: (String) -> Void
    private var palette: AyuThemePalette
    private let searchController = UISearchController(searchResultsController: nil)
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    init(
        models: [String],
        selectedModel: String,
        palette: AyuThemePalette,
        onSelect: @escaping (String) -> Void
    ) {
        self.allModels = models
        self.filteredModels = models
        self.selectedModel = selectedModel
        self.palette = palette
        self.onSelect = onSelect
        super.init(style: .insetGrouped)
        self.updateLocalizedChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.localizationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellId)
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: AyuLocalization.string(.cancel),
            style: .plain,
            target: self,
            action: #selector(self.cancelTapped)
        )

        self.searchController.searchResultsUpdater = self
        self.searchController.obscuresBackgroundDuringPresentation = false
        self.searchController.searchBar.placeholder = AyuUIL10n.text(
            en: "Filter models",
            zhHans: "搜索模型",
            ru: "Поиск моделей"
        )
        self.navigationItem.searchController = self.searchController
        self.navigationItem.hidesSearchBarWhenScrolling = false
        self.definesPresentationContext = true

        self.localizationObserver = NotificationCenter.default.addObserver(
            forName: AyuLocalization.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadLocalization()
            }
        }

        self.applyThemePalette(self.palette)
    }

    func applyThemePalette(_ palette: AyuThemePalette) {
        self.palette = palette
        self.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
        self.view.backgroundColor = palette.backgroundColor
        self.tableView.backgroundColor = palette.backgroundColor
        self.tableView.separatorColor = palette.separatorColor
        self.navigationItem.leftBarButtonItem?.tintColor = palette.accentColor
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    func reloadLocalization() {
        self.updateLocalizedChrome()
        self.navigationItem.leftBarButtonItem?.title = AyuLocalization.string(.cancel)
        self.searchController.searchBar.placeholder = AyuUIL10n.text(
            en: "Filter models",
            zhHans: "搜索模型",
            ru: "Поиск моделей"
        )
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private func updateLocalizedChrome() {
        self.title = "\(AyuLocalization.string(.llmModel)) (\(self.allModels.count))"
    }

    @objc private func cancelTapped() {
        self.dismiss(animated: true)
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if query.isEmpty {
            self.filteredModels = self.allModels
        } else {
            self.filteredModels = self.allModels.filter { $0.lowercased().contains(query) }
        }
        self.tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.filteredModels.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellId, for: indexPath)
        let model = self.filteredModels[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = model
        content.textProperties.font = UIFont.monospacedSystemFont(ofSize: 14.0, weight: .regular)
        content.textProperties.color = self.palette.primaryTextColor
        cell.contentConfiguration = content
        cell.backgroundColor = self.palette.sectionBackgroundColor
        cell.tintColor = self.palette.accentColor
        cell.accessoryType = (model == self.selectedModel) ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let model = self.filteredModels[indexPath.row]
        self.onSelect(model)
        if self.searchController.isActive {
            self.searchController.isActive = false
        }
        self.dismiss(animated: true)
    }
}
#endif
