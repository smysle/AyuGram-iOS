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
    private nonisolated(unsafe) var activeConnectionTask: Task<Void, Never>?
    private nonisolated(unsafe) var activeModelsTask: Task<Void, Never>?

    public init(palette: AyuThemePalette = AyuThemePalette()) {
        self.palette = palette
        let current = AyuSettingsManager.shared.currentConfiguration
        self.configuration = current
        self.presentation = AyuTranslatorSettingsPresentation.make(configuration: current)
        super.init(style: .insetGrouped)
        self.title = "Translator Settings"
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
            AyuToastHelper.show(message: "Could not save translator setting", in: self, palette: self.palette)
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
            return "Translation Provider"
        case .deepL:
            return "DeepL Configuration"
        case .llm:
            return "LLM Configuration"
        case .diagnostics:
            return "Diagnostics & Cache"
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch self.activeSections[section] {
        case .provider:
            return "Choose which engine handles message translation. API keys are stored in the iOS Keychain and excluded from JSON backups."
        case .deepL:
            if self.presentation.deepLMode == "deeplx" {
                return "DeepLX connects to a custom DeepLX-compatible HTTP endpoint. API key is optional unless required by your instance."
            }
            return "Free API uses api-free.deepl.com; Pro API uses api.deepl.com. Formality applies to supported target languages."
        case .llm:
            let note = self.presentation.llmApiFormat == "anthropic"
                ? "Anthropic Messages clamps temperature values above 1.0 to 1.0."
                : "Supports multiple comma/newline-separated API keys with automatic round-robin rotation."
            return note
        case .diagnostics:
            return "Test Connection translates \"Hello\" (en → zh-CN) bypassing cache. Error messages automatically redact API keys."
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
                    title: "Provider",
                    value: self.presentation.providerTitle,
                    showsDisclosure: true
                )
            case .keepOriginal:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Keep Original After Translation",
                    subtitle: "Keep the original message above a divider when displaying translations",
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
                    title: "DeepL Mode",
                    value: self.presentation.deepLModeTitle,
                    showsDisclosure: true
                )
            case .formality:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Formality",
                    value: self.presentation.deepLFormalityTitle,
                    showsDisclosure: true
                )
            case .customApiUrl:
                let display = self.presentation.deepLxCustomApi.isEmpty
                    ? "Not set"
                    : self.presentation.deepLxCustomApi
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "DeepLX Custom API URL",
                    value: display,
                    showsDisclosure: true
                )
            case .apiKey:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "DeepL API Key",
                    subtitle: "Stored securely in Keychain",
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
                    title: "API Format",
                    value: self.presentation.llmApiFormatTitle,
                    showsDisclosure: true
                )
            case .apiBaseUrl:
                let display = self.presentation.llmApiUrl.isEmpty
                    ? "Not set"
                    : self.presentation.llmApiUrl
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "API Base URL",
                    value: display,
                    showsDisclosure: true
                )
            case .model:
                let display = self.presentation.llmModel.isEmpty
                    ? "Not set"
                    : self.presentation.llmModel
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Model",
                    value: display,
                    showsDisclosure: true
                )
            case .fetchModels:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: self.isFetchingModels ? "Fetching Available Models..." : "Fetch Available Models",
                    isDestructive: false,
                    isLoading: self.isFetchingModels,
                    isEnabled: !self.isFetchingModels
                )
            case .temperature:
                let subtitle = self.presentation.llmApiFormat == "anthropic"
                    ? "Range 0.0–2.0 (Anthropic clamps > 1.0 to 1.0)"
                    : "Range 0.0–2.0"
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Temperature",
                    subtitle: subtitle,
                    value: self.presentation.llmTemperatureText,
                    showsDisclosure: true
                )
            case .systemPrompt:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "System Prompt",
                    value: self.presentation.llmSystemPromptPreview,
                    showsDisclosure: true
                )
            case .useContext:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Include Conversation Context (Up to 5 Messages)",
                    subtitle: "Send recent chat messages as untrusted context for better accuracy",
                    isOn: self.presentation.llmUseContext
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.llmUseContext = isOn }
                }
            case .apiKeys:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "LLM API Keys",
                    subtitle: "Comma or newline separated; stored in Keychain",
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
                    title: self.isTestingConnection ? "Testing..." : "Test Connection",
                    isDestructive: false,
                    isLoading: self.isTestingConnection,
                    isEnabled: !self.isTestingConnection
                )
            case .clearCache:
                let count = AyuTranslator.shared.cacheCount
                let title = count > 0
                    ? "Clear Translation Cache (\(count))"
                    : "Clear Translation Cache"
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
                    title: "DeepLX Custom API URL",
                    message: "Enter your full DeepLX endpoint URL (http:// or https://).",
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
                    title: "LLM API Base URL",
                    message: "Enter the base URL for your OpenAI-compatible, Anthropic, or custom endpoint.",
                    currentValue: self.configuration.llmApiUrl,
                    placeholder: AyuTranslatorLabels.defaultOpenAiBaseUrl,
                    keyboardType: .URL
                ) { [weak self] newValue in
                    self?.mutateConfiguration { $0.llmApiUrl = newValue }
                }
            case .model:
                self.presentTextEditorAlert(
                    title: "LLM Model",
                    message: "Enter the model identifier (e.g. gpt-4.1-mini or claude-3-5-haiku-latest).",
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
                AyuToastHelper.show(message: "Translation Cache Cleared", in: self, palette: self.palette)
            }
        }
    }

    // MARK: - Pickers & Editors

    private func presentProviderPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: "Translation Provider",
            message: "Select the backend used to translate messages.",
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
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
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
            title: "DeepL Mode",
            message: "Choose between DeepL Free API, Pro API, or a custom DeepLX endpoint.",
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
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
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
            title: "DeepL Formality",
            message: "Choose tone formality for supported target languages.",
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
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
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
            title: "LLM API Format",
            message: "Select the request schema expected by your LLM endpoint.",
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
                        message: "Updated Base URL to \(suggestedUrl)",
                        in: self,
                        palette: self.palette
                    )
                }
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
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
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak alert] _ in
            let text = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            onSave(text)
        })
        self.present(alert, animated: true)
    }

    private func presentTemperatureEditor() {
        let message = self.configuration.llmApiFormat == "anthropic"
            ? "Enter a temperature between 0.0 and 2.0. Note: Anthropic Messages clamps values above 1.0 to 1.0."
            : "Enter a temperature between 0.0 and 2.0 (default 0.3)."
        let alert = UIAlertController(title: "Temperature", message: message, preferredStyle: .alert)
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.text = self.presentation.llmTemperatureText
            textField.placeholder = "0.3"
            textField.keyboardType = .decimalPad
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let raw = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: ".")
            guard let parsed = Double(raw), parsed.isFinite, parsed >= 0.0, parsed <= 2.0 else {
                AyuToastHelper.show(
                    message: "Temperature must be between 0.0 and 2.0",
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
            title: "LLM System Prompt",
            headerText: "Optional custom translation instructions appended inside <USER_INSTRUCTIONS>. Leave empty to use the built-in translator rules.",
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
            title: "DeepL API Key",
            message: "Current status: \(status).\nEnter a new API key to replace the stored credential, or clear it.",
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.placeholder = "Enter DeepL API key"
            textField.isSecureTextEntry = true
            textField.autocorrectionType = .no
            textField.autocapitalizationType = .none
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let raw = alert?.textFields?.first?.text
            guard let sanitized = AyuSecretManager.sanitizeDeepLApiKey(raw) else {
                AyuToastHelper.show(message: "API key is empty", in: self, palette: self.palette)
                return
            }
            AyuSecretManager.shared.set(sanitized, forKey: .deepLApiKey)
            self.refreshState()
            AyuToastHelper.show(message: "DeepL API Key Saved", in: self, palette: self.palette)
        })
        alert.addAction(UIAlertAction(title: "Clear Key", style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            AyuSecretManager.shared.removeValue(forKey: .deepLApiKey)
            self.refreshState()
            AyuToastHelper.show(message: "DeepL API Key Cleared", in: self, palette: self.palette)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        self.present(alert, animated: true)
    }

    private func presentLlmApiKeysAlert() {
        let status = self.presentation.llmApiKeysStatus
        let alert = UIAlertController(
            title: "LLM API Keys",
            message: "Current status: \(status).\nEnter one or more comma-separated API keys (or paste a newline-separated list from clipboard) for automatic round-robin rotation.",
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
        alert.addAction(UIAlertAction(title: "Save Keys", style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let raw = alert?.textFields?.first?.text
            self.saveLlmApiKeysRaw(raw)
        })
        alert.addAction(UIAlertAction(title: "Paste from Clipboard", style: .default) { [weak self] _ in
            guard let self = self else {
                return
            }
            let raw = UIPasteboard.general.string
            self.saveLlmApiKeysRaw(raw)
        })
        alert.addAction(UIAlertAction(title: "Clear All Keys", style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            AyuSecretManager.shared.removeValue(forKey: .llmApiKeys)
            self.refreshState()
            AyuToastHelper.show(message: "LLM API Keys Cleared", in: self, palette: self.palette)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        self.present(alert, animated: true)
    }

    private func saveLlmApiKeysRaw(_ raw: String?) {
        let parsed = AyuSecretManager.parseLlmApiKeys(raw)
        guard !parsed.isEmpty else {
            AyuToastHelper.show(message: "No valid API keys provided", in: self, palette: self.palette)
            return
        }
        let normalized = parsed.joined(separator: "\n")
        AyuSecretManager.shared.set(normalized, forKey: .llmApiKeys)
        self.refreshState()
        let label = parsed.count == 1 ? "Saved 1 LLM API Key" : "Saved \(parsed.count) LLM API Keys"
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
                    title: "Could Not Fetch Models",
                    message: message,
                    preferredStyle: .alert
                )
                alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                self.present(alert, animated: true)
            }
        }
    }

    private func presentFetchedModelsPicker(models: [String]) {
        guard !models.isEmpty else {
            AyuToastHelper.show(message: "No models returned by endpoint", in: self, palette: self.palette)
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
                    title: "Connection Successful",
                    message: "\"Hello\" → \"\(preview)\"",
                    preferredStyle: .alert
                )
                alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                self.present(alert, animated: true)
                AyuToastHelper.show(message: "Translator Connected", in: self, palette: self.palette)
            } catch {
                guard let self = self, !Task.isCancelled else {
                    return
                }
                self.isTestingConnection = false
                self.tableView.reloadData()

                let message = Self.redactedErrorMessage(for: error)
                let alert = UIAlertController(
                    title: "Connection Failed",
                    message: message,
                    preferredStyle: .alert
                )
                alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                alert.addAction(UIAlertAction(title: "OK", style: .default))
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
        self.title = "Select Model (\(models.count))"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellId)
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel,
            target: self,
            action: #selector(self.cancelTapped)
        )

        self.searchController.searchResultsUpdater = self
        self.searchController.obscuresBackgroundDuringPresentation = false
        self.searchController.searchBar.placeholder = "Filter models"
        self.navigationItem.searchController = self.searchController
        self.navigationItem.hidesSearchBarWhenScrolling = false
        self.definesPresentationContext = true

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
