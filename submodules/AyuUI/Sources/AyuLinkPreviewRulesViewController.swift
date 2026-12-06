#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

/// Native `.insetGrouped` URL Hygiene & Link Preview Rules management screen featuring:
/// - Tracking parameter stripping, link preview rewriting, and open-link warning toggles
/// - Interactive Link Preview Rules list (`match → replacement`, Regex badge, enable switches, swipe-to-delete)
/// - Add/Edit rule editor, multiline Raw Text editor with line-number validation, and Reset Default Rules
/// - Live URL Tester inspecting unsafe external scheme checks, tracking stripping, and preview rewrites
public final class AyuLinkPreviewRulesViewController: UITableViewController, AyuThemeableViewController {
    private enum Section: Int, CaseIterable {
        case toggles
        case rules
        case ruleActions
        case liveTester
    }

    private enum ToggleRow: Int, CaseIterable {
        case stripTrackingParams
        case improveLinkPreviews
        case disableOpenLinkWarning
    }

    private enum ActionRow: Int, CaseIterable {
        case addRule
        case editRawText
        case resetDefaults
    }

    private enum TesterRow: Int, CaseIterable {
        case promptInput
        case inputUrl
        case externalScheme
        case strippedUrl
        case rewrittenUrl
    }

    private static let emptyCellId = "AyuLinkPreviewEmptyCell"

    private var palette: AyuThemePalette
    private var configuration: AyuConfiguration
    private var lastTestResult: AyuUrlLiveTestResult?

    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?

    public init(palette: AyuThemePalette = AyuThemePalette()) {
        self.palette = palette
        self.configuration = AyuSettingsManager.shared.currentConfiguration
        super.init(style: .insetGrouped)
        self.title = "URL Hygiene & Previews"
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(AyuM2ToggleCell.self, forCellReuseIdentifier: AyuM2ToggleCell.reuseIdentifier)
        self.tableView.register(AyuM2ValueCell.self, forCellReuseIdentifier: AyuM2ValueCell.reuseIdentifier)
        self.tableView.register(AyuM2ActionCell.self, forCellReuseIdentifier: AyuM2ActionCell.reuseIdentifier)
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.emptyCellId)

        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 54.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add,
            target: self,
            action: #selector(self.addRuleTapped)
        )

        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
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
        self.navigationItem.rightBarButtonItem?.tintColor = palette.accentColor
        self.navigationItem.leftBarButtonItem?.tintColor = palette.accentColor
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    // MARK: - State

    private func refreshState() {
        self.configuration = AyuSettingsManager.shared.currentConfiguration
        if let previous = self.lastTestResult, !previous.originalUrl.isEmpty {
            self.lastTestResult = AyuUrlHygienePresentationBuilder.testUrl(
                previous.originalUrl,
                configuration: self.configuration
            )
        }
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private func mutateConfiguration(_ mutate: (inout AyuConfiguration) -> Void) {
        do {
            try AyuSettingsManager.shared.update(mutate)
        } catch {
            AyuToastHelper.show(message: "Could not save URL Hygiene setting", in: self, palette: self.palette)
        }
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let typed = Section(rawValue: section) else {
            return 0
        }
        switch typed {
        case .toggles:
            return ToggleRow.allCases.count
        case .rules:
            return max(1, self.configuration.linkPreviewRules.count)
        case .ruleActions:
            return ActionRow.allCases.count
        case .liveTester:
            return self.lastTestResult == nil ? 1 : TesterRow.allCases.count
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .toggles:
            return "URL Hygiene"
        case .rules:
            let summary = AyuUrlHygienePresentationBuilder.buildSummary(configuration: self.configuration)
            return "Link Preview Rules (\(summary.activeRulesBadge))"
        case .ruleActions:
            return "Manage Rules"
        case .liveTester:
            return "Live URL Tester"
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .toggles:
            return "OAuth/login URLs and signed links (hmac, sig, x-amz-signature, etc.) are automatically preserved when stripping tracking parameters."
        case .rules:
            return "Tap a rule to edit it, toggle its switch to enable/disable, or swipe left to remove."
        case .ruleActions:
            return "Raw text format: [#][regex:]<match>=<replacement> (one rule per line)."
        case .liveTester:
            return "Enter or paste any URL to verify unsafe scheme blocking, tracking removal, and link preview rewriting. Tap a result row to copy."
        }
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let typed = Section(rawValue: indexPath.section) else {
            return UITableViewCell()
        }

        switch typed {
        case .toggles:
            guard let row = ToggleRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .stripTrackingParams:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Strip URL Tracking Parameters",
                    subtitle: "Remove utm_*, fbclid, si, share_*, and X/Twitter tracking params",
                    isOn: self.configuration.stripUrlTrackingParams
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.stripUrlTrackingParams = isOn }
                }
            case .improveLinkPreviews:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Improve Link Previews",
                    subtitle: "Rewrite supported social media URLs using enabled rules below",
                    isOn: self.configuration.improveLinkPreviews
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.improveLinkPreviews = isOn }
                }
            case .disableOpenLinkWarning:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Disable Open Link Warning",
                    subtitle: "Skip Telegram's external link confirmation prompt (unsafe schemes remain blocked)",
                    isOn: self.configuration.disableOpenLinkWarning
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.disableOpenLinkWarning = isOn }
                }
            }

        case .rules:
            if self.configuration.linkPreviewRules.isEmpty {
                let cell = tableView.dequeueReusableCell(withIdentifier: Self.emptyCellId, for: indexPath)
                cell.selectionStyle = .none
                cell.backgroundColor = self.palette.sectionBackgroundColor
                var content = cell.defaultContentConfiguration()
                content.text = "No link preview rules configured."
                content.textProperties.color = self.palette.secondaryTextColor
                content.textProperties.font = UIFont.preferredFont(forTextStyle: .subheadline)
                cell.contentConfiguration = content
                return cell
            }

            let rule = self.configuration.linkPreviewRules[indexPath.row]
            let title = "\(rule.match) → \(rule.replacement)"
            let subtitle: String
            if rule.isRegex {
                subtitle = rule.enabled ? "Regex Rule" : "Regex Rule • Disabled"
            } else {
                subtitle = rule.enabled ? "Host Rule" : "Host Rule • Disabled"
            }
            let ruleIndex = indexPath.row
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: AyuM2ToggleCell.reuseIdentifier,
                for: indexPath
            ) as? AyuM2ToggleCell else {
                return UITableViewCell()
            }
            cell.selectionStyle = .default
            cell.configure(
                title: title,
                subtitle: subtitle,
                isOn: rule.enabled,
                isMonospacedTitle: true,
                isDimmed: !rule.enabled,
                palette: self.palette
            ) { [weak self] isOn in
                self?.mutateConfiguration { config in
                    guard config.linkPreviewRules.indices.contains(ruleIndex) else {
                        return
                    }
                    config.linkPreviewRules[ruleIndex].enabled = isOn
                }
            }
            return cell

        case .ruleActions:
            guard let row = ActionRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .addRule:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Add Rule",
                    isDestructive: false
                )
            case .editRawText:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Edit as Raw Text",
                    isDestructive: false
                )
            case .resetDefaults:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Reset Default Rules",
                    isDestructive: true
                )
            }

        case .liveTester:
            guard let row = TesterRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .promptInput:
                let title = self.lastTestResult == nil ? "Test a URL" : "Test Another URL"
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: title,
                    isDestructive: false
                )
            case .inputUrl:
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Input URL",
                    subtitle: self.lastTestResult?.originalUrl,
                    value: "Copy",
                    valueColor: self.palette.accentColor
                )
            case .externalScheme:
                let isUnsafe = self.lastTestResult?.isUnsafeExternal ?? false
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Unsafe External",
                    subtitle: isUnsafe ? "Blocked scheme or malformed URL" : "Allowed external scheme",
                    value: isUnsafe ? "Blocked" : "Safe",
                    valueColor: isUnsafe ? self.palette.destructiveColor : UIColor.systemGreen
                )
            case .strippedUrl:
                let result = self.lastTestResult
                let didStrip = result?.didStripTracking ?? false
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Cleaned URL (Tracking Stripped)",
                    subtitle: result?.strippedUrl,
                    value: didStrip ? "Cleaned" : "Unchanged",
                    valueColor: didStrip ? self.palette.accentColor : self.palette.secondaryTextColor
                )
            case .rewrittenUrl:
                let result = self.lastTestResult
                let didRewrite = result?.didRewritePreview ?? false
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: "Preview Rewrite URL",
                    subtitle: result?.rewrittenPreviewUrl,
                    value: didRewrite ? "Rewritten" : "Unchanged",
                    valueColor: didRewrite ? self.palette.accentColor : self.palette.secondaryTextColor
                )
            }
        }
    }

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return Section(rawValue: indexPath.section) == .rules && !self.configuration.linkPreviewRules.isEmpty
    }

    public override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard Section(rawValue: indexPath.section) == .rules,
              editingStyle == .delete,
              self.configuration.linkPreviewRules.indices.contains(indexPath.row) else {
            return
        }
        let targetIndex = indexPath.row
        self.mutateConfiguration { config in
            if config.linkPreviewRules.indices.contains(targetIndex) {
                config.linkPreviewRules.remove(at: targetIndex)
            }
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let typed = Section(rawValue: indexPath.section) else {
            return
        }

        switch typed {
        case .toggles:
            break

        case .rules:
            guard self.configuration.linkPreviewRules.indices.contains(indexPath.row) else {
                return
            }
            let rule = self.configuration.linkPreviewRules[indexPath.row]
            self.presentRuleEditor(existingRule: rule, existingIndex: indexPath.row)

        case .ruleActions:
            guard let row = ActionRow(rawValue: indexPath.row) else {
                return
            }
            switch row {
            case .addRule:
                self.presentRuleEditor(existingRule: nil, existingIndex: nil)
            case .editRawText:
                self.presentRawTextEditor()
            case .resetDefaults:
                self.presentResetDefaultsConfirmation()
            }

        case .liveTester:
            guard let row = TesterRow(rawValue: indexPath.row) else {
                return
            }
            switch row {
            case .promptInput:
                self.presentUrlTesterAlert()
            case .inputUrl:
                if let url = self.lastTestResult?.originalUrl, !url.isEmpty {
                    AyuToastHelper.copyToClipboard(url, feedbackMessage: "Copied Input URL", in: self, palette: self.palette)
                }
            case .externalScheme:
                break
            case .strippedUrl:
                if let url = self.lastTestResult?.strippedUrl, !url.isEmpty {
                    AyuToastHelper.copyToClipboard(url, feedbackMessage: "Copied Cleaned URL", in: self, palette: self.palette)
                }
            case .rewrittenUrl:
                if let url = self.lastTestResult?.rewrittenPreviewUrl, !url.isEmpty {
                    AyuToastHelper.copyToClipboard(url, feedbackMessage: "Copied Preview Rewrite URL", in: self, palette: self.palette)
                }
            }
        }
    }

    // MARK: - Actions & Editors

    @objc private func addRuleTapped() {
        self.presentRuleEditor(existingRule: nil, existingIndex: nil)
    }

    private func presentRuleEditor(existingRule: AyuLinkPreviewRule?, existingIndex: Int?) {
        let editor = AyuLinkPreviewRuleEditorViewController(
            existingRule: existingRule,
            palette: self.palette
        ) { [weak self] savedRule in
            self?.mutateConfiguration { config in
                if let index = existingIndex, config.linkPreviewRules.indices.contains(index) {
                    config.linkPreviewRules[index] = savedRule
                } else {
                    config.linkPreviewRules.append(savedRule)
                }
            }
            if let self = self {
                let message = existingRule == nil ? "Rule Added" : "Rule Updated"
                AyuToastHelper.show(message: message, in: self, palette: self.palette)
            }
        }
        let nav = UINavigationController(rootViewController: editor)
        nav.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        self.present(nav, animated: true)
    }

    private func presentRawTextEditor() {
        let currentText = AyuUrlHygiene.formatLinkPreviewRulesText(self.configuration.linkPreviewRules)
        let defaultText = AyuUrlHygiene.formatLinkPreviewRulesText(AyuConfiguration.defaultLinkPreviewRules)

        let editor = AyuM2RawTextEditorViewController(
            title: "Edit Rules (Raw Text)",
            headerText: "One rule per line: host.com=replacement.com, regex:pattern=replacement, or prefix # to disable a rule.",
            initialText: currentText,
            defaultText: defaultText,
            isMonospaced: true,
            palette: self.palette,
            validator: { rawText in
                let result = AyuUrlHygiene.parseLinkPreviewRulesText(rawText)
                if !result.isValid {
                    return "Syntax error on line \(result.errorLine). Check host names, regex syntax, and safe replacement URLs."
                }
                return nil
            }
        ) { [weak self] rawText in
            let parsed = AyuUrlHygiene.parseLinkPreviewRulesText(rawText)
            guard parsed.isValid else {
                return
            }
            self?.mutateConfiguration { $0.linkPreviewRules = parsed.rules }
            if let self = self {
                AyuToastHelper.show(
                    message: "Saved \(parsed.rules.count) Rules",
                    in: self,
                    palette: self.palette
                )
            }
        }
        let nav = UINavigationController(rootViewController: editor)
        nav.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        self.present(nav, animated: true)
    }

    private func presentResetDefaultsConfirmation() {
        let alert = UIAlertController(
            title: "Reset Link Preview Rules?",
            message: "Restores the built-in default rules (Twitter/X, TikTok, Reddit, Instagram, Pixiv).",
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Reset Defaults", style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            self.mutateConfiguration { $0.linkPreviewRules = AyuConfiguration.defaultLinkPreviewRules }
            AyuToastHelper.show(message: "Default Rules Restored", in: self, palette: self.palette)
        })
        self.present(alert, animated: true)
    }

    private func presentUrlTesterAlert() {
        let alert = UIAlertController(
            title: "Live URL Tester",
            message: "Enter or paste a URL to test external scheme safety, tracking removal, and link preview rewriting.",
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.text = self.lastTestResult?.originalUrl
            textField.placeholder = "https://x.com/user/status/123?s=20&t=abc"
            textField.keyboardType = .URL
            textField.autocorrectionType = .no
            textField.autocapitalizationType = .none
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Test Clipboard", style: .default) { [weak self] _ in
            guard let self = self else {
                return
            }
            let clipboard = UIPasteboard.general.string ?? ""
            self.runLiveUrlTest(rawUrl: clipboard)
        })
        alert.addAction(UIAlertAction(title: "Test", style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let raw = alert?.textFields?.first?.text ?? ""
            self.runLiveUrlTest(rawUrl: raw)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        self.present(alert, animated: true)
    }

    private func runLiveUrlTest(rawUrl: String) {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            AyuToastHelper.show(message: "Enter a URL to test", in: self, palette: self.palette)
            return
        }
        self.lastTestResult = AyuUrlHygienePresentationBuilder.testUrl(
            trimmed,
            configuration: self.configuration
        )
        self.tableView.reloadData()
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
        subtitle: String?,
        value: String,
        valueColor: UIColor?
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
            valueColor: valueColor,
            showsDisclosure: false,
            palette: self.palette
        )
        return cell
    }

    private func dequeueActionCell(
        tableView: UITableView,
        indexPath: IndexPath,
        title: String,
        isDestructive: Bool
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: AyuM2ActionCell.reuseIdentifier,
            for: indexPath
        ) as? AyuM2ActionCell else {
            return UITableViewCell()
        }
        cell.configure(title: title, isDestructive: isDestructive, palette: self.palette)
        return cell
    }
}

// MARK: - Single Link Preview Rule Editor

private final class AyuLinkPreviewRuleEditorViewController: UITableViewController, AyuThemeableViewController {
    private enum Section: Int, CaseIterable {
        case fields
        case options
    }

    private static let statusCellId = "AyuRuleValidationStatusCell"

    private let existingRule: AyuLinkPreviewRule?
    private let onSave: (AyuLinkPreviewRule) -> Void
    private var palette: AyuThemePalette

    private var matchText: String
    private var replacementText: String
    private var isRegex: Bool
    private var isEnabledFlag: Bool

    init(
        existingRule: AyuLinkPreviewRule?,
        palette: AyuThemePalette,
        onSave: @escaping (AyuLinkPreviewRule) -> Void
    ) {
        self.existingRule = existingRule
        self.palette = palette
        self.onSave = onSave
        self.matchText = existingRule?.match ?? ""
        self.replacementText = existingRule?.replacement ?? ""
        self.isRegex = existingRule?.isRegex ?? false
        self.isEnabledFlag = existingRule?.enabled ?? true
        super.init(style: .insetGrouped)
        self.title = existingRule == nil ? "Add Preview Rule" : "Edit Preview Rule"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(AyuM2TextFieldCell.self, forCellReuseIdentifier: AyuM2TextFieldCell.reuseIdentifier)
        self.tableView.register(AyuM2ToggleCell.self, forCellReuseIdentifier: AyuM2ToggleCell.reuseIdentifier)
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.statusCellId)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 52.0
        self.tableView.keyboardDismissMode = .interactive

        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel,
            target: self,
            action: #selector(self.cancelTapped)
        )
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .save,
            target: self,
            action: #selector(self.saveTapped)
        )

        self.applyThemePalette(self.palette)
        self.updateValidationUI()
    }

    func applyThemePalette(_ palette: AyuThemePalette) {
        self.palette = palette
        self.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
        self.view.backgroundColor = palette.backgroundColor
        self.tableView.backgroundColor = palette.backgroundColor
        self.tableView.separatorColor = palette.separatorColor
        self.navigationItem.leftBarButtonItem?.tintColor = palette.accentColor
        self.navigationItem.rightBarButtonItem?.tintColor = palette.accentColor
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    @objc private func cancelTapped() {
        self.dismiss(animated: true)
    }

    @objc private func saveTapped() {
        guard let validated = self.validateCandidateRule() else {
            return
        }
        self.onSave(validated)
        self.dismiss(animated: true)
    }

    private func validateCandidateRule() -> AyuLinkPreviewRule? {
        let trimmedMatch = self.matchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReplacement = self.replacementText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMatch.isEmpty, !trimmedReplacement.isEmpty else {
            return nil
        }
        let candidate = AyuLinkPreviewRule(
            match: trimmedMatch,
            replacement: trimmedReplacement,
            isRegex: self.isRegex,
            enabled: self.isEnabledFlag
        )
        let formattedLine = AyuUrlHygiene.formatLinkPreviewRulesText([candidate])
        let parsed = AyuUrlHygiene.parseLinkPreviewRulesText(formattedLine)
        guard parsed.isValid, let validRule = parsed.rules.first else {
            return nil
        }
        return validRule
    }

    private func updateValidationUI() {
        let validRule = self.validateCandidateRule()
        self.navigationItem.rightBarButtonItem?.isEnabled = (validRule != nil)
        let statusIndexPath = IndexPath(row: 2, section: Section.fields.rawValue)
        if let cell = self.tableView.cellForRow(at: statusIndexPath) {
            self.configureStatusCell(cell, isValid: validRule != nil)
        }
    }

    private func configureStatusCell(_ cell: UITableViewCell, isValid: Bool) {
        cell.selectionStyle = .none
        cell.backgroundColor = self.palette.sectionBackgroundColor
        var content = cell.defaultContentConfiguration()
        content.textProperties.font = UIFont.systemFont(ofSize: 13.0, weight: .medium)
        content.textProperties.numberOfLines = 0

        let trimmedMatch = self.matchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReplacement = self.replacementText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedMatch.isEmpty || trimmedReplacement.isEmpty {
            content.text = self.isRegex
                ? "Enter a regex pattern and replacement."
                : "Enter a source domain (e.g. x.com) and replacement domain (e.g. fixupx.com)."
            content.textProperties.color = self.palette.secondaryTextColor
        } else if isValid {
            content.text = "Valid rule"
            content.textProperties.color = UIColor.systemGreen
        } else {
            content.text = self.isRegex
                ? "Invalid regex syntax or unsafe replacement scheme."
                : "Both fields must be valid DNS hostnames (e.g. twitter.com → fixupx.com)."
            content.textProperties.color = self.palette.destructiveColor
        }
        cell.contentConfiguration = content
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let typed = Section(rawValue: section) else {
            return 0
        }
        switch typed {
        case .fields:
            return 3
        case .options:
            return 2
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .fields:
            return "Match & Replacement"
        case .options:
            return "Rule Options"
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let typed = Section(rawValue: indexPath.section) else {
            return UITableViewCell()
        }
        switch typed {
        case .fields:
            if indexPath.row == 0 {
                guard let cell = tableView.dequeueReusableCell(
                    withIdentifier: AyuM2TextFieldCell.reuseIdentifier,
                    for: indexPath
                ) as? AyuM2TextFieldCell else {
                    return UITableViewCell()
                }
                cell.configure(
                    text: self.matchText,
                    placeholder: self.isRegex ? "Match regex (e.g. ^m\\.example\\.com$)" : "Match host (e.g. x.com)",
                    isMonospaced: true,
                    palette: self.palette
                ) { [weak self] text in
                    self?.matchText = text
                    self?.updateValidationUI()
                }
                return cell
            } else if indexPath.row == 1 {
                guard let cell = tableView.dequeueReusableCell(
                    withIdentifier: AyuM2TextFieldCell.reuseIdentifier,
                    for: indexPath
                ) as? AyuM2TextFieldCell else {
                    return UITableViewCell()
                }
                cell.configure(
                    text: self.replacementText,
                    placeholder: self.isRegex ? "Replacement template" : "Replacement host (e.g. fixupx.com)",
                    isMonospaced: true,
                    palette: self.palette
                ) { [weak self] text in
                    self?.replacementText = text
                    self?.updateValidationUI()
                }
                return cell
            } else {
                let cell = tableView.dequeueReusableCell(withIdentifier: Self.statusCellId, for: indexPath)
                self.configureStatusCell(cell, isValid: self.validateCandidateRule() != nil)
                return cell
            }

        case .options:
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: AyuM2ToggleCell.reuseIdentifier,
                for: indexPath
            ) as? AyuM2ToggleCell else {
                return UITableViewCell()
            }
            if indexPath.row == 0 {
                cell.configure(
                    title: "Regex Rule",
                    subtitle: "Match using regular expression instead of exact host name",
                    isOn: self.isRegex,
                    palette: self.palette
                ) { [weak self] isOn in
                    self?.isRegex = isOn
                    self?.updateValidationUI()
                }
            } else {
                cell.configure(
                    title: "Enabled",
                    subtitle: "Apply this rule when Improve Link Previews is turned on",
                    isOn: self.isEnabledFlag,
                    palette: self.palette
                ) { [weak self] isOn in
                    self?.isEnabledFlag = isOn
                }
            }
            return cell
        }
    }
}
#endif
