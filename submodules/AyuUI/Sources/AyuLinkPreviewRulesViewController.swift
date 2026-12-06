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
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(palette: AyuThemePalette = AyuThemePalette()) {
        self.palette = palette
        self.configuration = AyuSettingsManager.shared.currentConfiguration
        super.init(style: .insetGrouped)
        self.title = AyuLocalization.string(.linkPreviewRulesTitle)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.settingsObserver {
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
        self.navigationItem.rightBarButtonItem?.tintColor = palette.accentColor
        self.navigationItem.leftBarButtonItem?.tintColor = palette.accentColor
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    public func reloadLocalization() {
        self.title = AyuLocalization.string(.linkPreviewRulesTitle)
        self.refreshState()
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
            AyuToastHelper.show(
                message: AyuLocalization.string(.couldNotSaveSetting),
                in: self,
                palette: self.palette
            )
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
            return AyuLocalization.string(.sectionUrlHygiene)
        case .rules:
            let summary = AyuUrlHygienePresentationBuilder.buildSummary(configuration: self.configuration)
            return "\(AyuLocalization.string(.linkPreviewRulesTitle)) (\(summary.activeRulesBadge))"
        case .ruleActions:
            return AyuUIL10n.text(en: "Manage Rules", zhHans: "管理规则", ru: "Управление правилами")
        case .liveTester:
            return AyuLocalization.string(.linkPreviewLiveTester)
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .toggles:
            return AyuUIL10n.text(
                en: "OAuth/login URLs and signed links (hmac, sig, x-amz-signature, etc.) are automatically preserved when stripping tracking parameters.",
                zhHans: "移除追踪参数时，会自动保留 OAuth 登录链接与签名参数（hmac、sig、x-amz-signature 等）。",
                ru: "Ссылки OAuth/входа и подписанные URL (hmac, sig, x-amz-signature и др.) автоматически сохраняются при очистке трекинг-параметров."
            )
        case .rules:
            return AyuUIL10n.text(
                en: "Tap a rule to edit it, toggle its switch to enable/disable, or swipe left to remove.",
                zhHans: "点击规则可编辑，切换开关可启用或停用，向左滑动可删除。",
                ru: "Нажмите на правило для редактирования, используйте переключатель или смахните влево для удаления."
            )
        case .ruleActions:
            return AyuUIL10n.text(
                en: "Raw text format: [#][regex:]<match>=<replacement> (one rule per line).",
                zhHans: "纯文本格式：[#][regex:]<匹配>=<替换>（每行一条规则）。",
                ru: "Текстовый формат: [#][regex:]<шаблон>=<замена> (по одному правилу в строке)."
            )
        case .liveTester:
            return AyuUIL10n.text(
                en: "Enter or paste any URL to verify unsafe scheme blocking, tracking removal, and link preview rewriting. Tap a result row to copy.",
                zhHans: "输入或粘贴任意链接以验证不安全协议拦截、追踪参数移除与预览改写。点击结果行即可复制。",
                ru: "Введите или вставьте любой URL для проверки блокировки опасных схем, удаления трекинга и перезаписи превью. Нажмите на результат, чтобы скопировать."
            )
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
                    title: AyuLocalization.string(.stripUrlTrackingParams),
                    subtitle: AyuLocalization.string(.stripUrlTrackingParamsSub),
                    isOn: self.configuration.stripUrlTrackingParams
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.stripUrlTrackingParams = isOn }
                }
            case .improveLinkPreviews:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.improveLinkPreviews),
                    subtitle: AyuLocalization.string(.improveLinkPreviewsSub),
                    isOn: self.configuration.improveLinkPreviews
                ) { [weak self] isOn in
                    self?.mutateConfiguration { $0.improveLinkPreviews = isOn }
                }
            case .disableOpenLinkWarning:
                return self.dequeueToggleCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.disableOpenLinkWarning),
                    subtitle: AyuLocalization.string(.disableOpenLinkWarningSub),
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
                content.text = AyuUIL10n.text(
                    en: "No link preview rules configured.",
                    zhHans: "尚未配置任何链接预览改写规则。",
                    ru: "Правила превью ссылок не настроены."
                )
                content.textProperties.color = self.palette.secondaryTextColor
                content.textProperties.font = UIFont.preferredFont(forTextStyle: .subheadline)
                cell.contentConfiguration = content
                return cell
            }

            let rule = self.configuration.linkPreviewRules[indexPath.row]
            let title = "\(rule.match) → \(rule.replacement)"
            let ruleKind = rule.isRegex
                ? AyuLocalization.string(.linkPreviewRegexRule)
                : AyuLocalization.string(.linkPreviewHostRule)
            let subtitle = rule.enabled
                ? ruleKind
                : "\(ruleKind) • \(AyuLocalization.string(.disabled))"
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
                    title: AyuLocalization.string(.linkPreviewAddRule),
                    isDestructive: false
                )
            case .editRawText:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.linkPreviewEditRaw),
                    isDestructive: false
                )
            case .resetDefaults:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.linkPreviewResetDefaults),
                    isDestructive: true
                )
            }

        case .liveTester:
            guard let row = TesterRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .promptInput:
                let title = self.lastTestResult == nil
                    ? AyuUIL10n.text(en: "Test a URL", zhHans: "测试链接", ru: "Проверить URL")
                    : AyuUIL10n.text(en: "Test Another URL", zhHans: "测试其他链接", ru: "Проверить другой URL")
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
                    title: AyuUIL10n.text(en: "Input URL", zhHans: "原始链接", ru: "Исходный URL"),
                    subtitle: self.lastTestResult?.originalUrl,
                    value: AyuLocalization.string(.copy),
                    valueColor: self.palette.accentColor
                )
            case .externalScheme:
                let isUnsafe = self.lastTestResult?.isUnsafeExternal ?? false
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuUIL10n.text(en: "External Scheme", zhHans: "外部协议检查", ru: "Внешняя схема"),
                    subtitle: isUnsafe
                        ? AyuUIL10n.text(
                            en: "Blocked scheme or malformed URL",
                            zhHans: "已拦截的不安全协议或无效 URL",
                            ru: "Заблокированная схема или некорректный URL"
                        )
                        : AyuUIL10n.text(
                            en: "Allowed external scheme",
                            zhHans: "安全的外部链接协议",
                            ru: "Безопасная внешняя схема"
                        ),
                    value: isUnsafe
                        ? AyuUIL10n.text(en: "Blocked", zhHans: "已拦截", ru: "Заблокировано")
                        : AyuUIL10n.text(en: "Safe", zhHans: "安全", ru: "Безопасно"),
                    valueColor: isUnsafe ? self.palette.destructiveColor : UIColor.systemGreen
                )
            case .strippedUrl:
                let result = self.lastTestResult
                let didStrip = result?.didStripTracking ?? false
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuUIL10n.text(
                        en: "Cleaned URL (Tracking Stripped)",
                        zhHans: "净化后链接（已去追踪）",
                        ru: "Очищенный URL (без трекинга)"
                    ),
                    subtitle: result?.strippedUrl,
                    value: didStrip
                        ? AyuUIL10n.text(en: "Cleaned", zhHans: "已净化", ru: "Очищен")
                        : AyuUIL10n.text(en: "Unchanged", zhHans: "未变更", ru: "Без изменений"),
                    valueColor: didStrip ? self.palette.accentColor : self.palette.secondaryTextColor
                )
            case .rewrittenUrl:
                let result = self.lastTestResult
                let didRewrite = result?.didRewritePreview ?? false
                return self.dequeueValueCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuUIL10n.text(
                        en: "Preview Rewrite URL",
                        zhHans: "预览改写后链接",
                        ru: "URL перезаписи превью"
                    ),
                    subtitle: result?.rewrittenPreviewUrl,
                    value: didRewrite
                        ? AyuUIL10n.text(en: "Rewritten", zhHans: "已改写", ru: "Перезаписан")
                        : AyuUIL10n.text(en: "Unchanged", zhHans: "未变更", ru: "Без изменений"),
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
                    AyuToastHelper.copyToClipboard(
                        url,
                        feedbackMessage: AyuLocalization.string(.copied),
                        in: self,
                        palette: self.palette
                    )
                }
            case .externalScheme:
                break
            case .strippedUrl:
                if let url = self.lastTestResult?.strippedUrl, !url.isEmpty {
                    AyuToastHelper.copyToClipboard(
                        url,
                        feedbackMessage: AyuLocalization.string(.copied),
                        in: self,
                        palette: self.palette
                    )
                }
            case .rewrittenUrl:
                if let url = self.lastTestResult?.rewrittenPreviewUrl, !url.isEmpty {
                    AyuToastHelper.copyToClipboard(
                        url,
                        feedbackMessage: AyuLocalization.string(.copied),
                        in: self,
                        palette: self.palette
                    )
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
                let message = existingRule == nil
                    ? AyuUIL10n.text(en: "Rule added", zhHans: "已添加规则", ru: "Правило добавлено")
                    : AyuUIL10n.text(en: "Rule updated", zhHans: "已更新规则", ru: "Правило обновлено")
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
            title: AyuLocalization.string(.linkPreviewEditRaw),
            headerText: AyuUIL10n.text(
                en: "One rule per line: host.com=replacement.com, regex:pattern=replacement, or prefix # to disable a rule.",
                zhHans: "每行一条规则：host.com=replacement.com、regex:pattern=replacement，或在行首加 # 停用规则。",
                ru: "По одному правилу в строке: host.com=replacement.com, regex:pattern=replacement или префикс # для отключения."
            ),
            initialText: currentText,
            defaultText: defaultText,
            isMonospaced: true,
            palette: self.palette,
            validator: { rawText in
                let result = AyuUrlHygiene.parseLinkPreviewRulesText(rawText)
                if !result.isValid {
                    return AyuUIL10n.format(
                        en: "Syntax error on line %d. Check host names, regex syntax, and safe replacement URLs.",
                        zhHans: "第 %d 行语法错误，请检查域名、正则表达式语法和安全的替换地址。",
                        ru: "Ошибка синтаксиса в строке %d. Проверьте домены, синтаксис regex и безопасные URL замены.",
                        result.errorLine
                    )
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
                    message: AyuUIL10n.format(
                        en: "Saved %d rules",
                        zhHans: "已保存 %d 条规则",
                        ru: "Сохранено правил: %d",
                        parsed.rules.count
                    ),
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
            title: AyuLocalization.string(.linkPreviewResetDefaults),
            message: AyuUIL10n.text(
                en: "Restores the built-in default rules (Twitter/X, TikTok, Reddit, Instagram, Pixiv).",
                zhHans: "将恢复内置默认改写规则（Twitter/X、TikTok、Reddit、Instagram、Pixiv）。",
                ru: "Восстанавливает встроенные правила по умолчанию (Twitter/X, TikTok, Reddit, Instagram, Pixiv)."
            ),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.reset), style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            self.mutateConfiguration { $0.linkPreviewRules = AyuConfiguration.defaultLinkPreviewRules }
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "Default rules restored",
                    zhHans: "已恢复默认规则",
                    ru: "Стандартные правила восстановлены"
                ),
                in: self,
                palette: self.palette
            )
        })
        self.present(alert, animated: true)
    }

    private func presentUrlTesterAlert() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.linkPreviewLiveTester),
            message: AyuUIL10n.text(
                en: "Enter or paste a URL to test external scheme safety, tracking removal, and link preview rewriting.",
                zhHans: "输入或粘贴一个 URL 以测试外链安全性、追踪参数移除与预览改写效果。",
                ru: "Введите или вставьте URL для проверки безопасности схемы, удаления трекинга и перезаписи превью."
            ),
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
        alert.addAction(
            UIAlertAction(
                title: AyuUIL10n.text(
                    en: "Test Clipboard",
                    zhHans: "测试剪贴板链接",
                    ru: "Проверить буфер обмена"
                ),
                style: .default
            ) { [weak self] _ in
                guard let self = self else {
                    return
                }
                let clipboard = UIPasteboard.general.string ?? ""
                self.runLiveUrlTest(rawUrl: clipboard)
            }
        )
        alert.addAction(
            UIAlertAction(
                title: AyuUIL10n.text(en: "Test", zhHans: "测试", ru: "Проверить"),
                style: .default
            ) { [weak self, weak alert] _ in
                guard let self = self else {
                    return
                }
                let raw = alert?.textFields?.first?.text ?? ""
                self.runLiveUrlTest(rawUrl: raw)
            }
        )
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        self.present(alert, animated: true)
    }

    private func runLiveUrlTest(rawUrl: String) {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "Enter a URL to test",
                    zhHans: "请输入要测试的 URL",
                    ru: "Введите URL для проверки"
                ),
                in: self,
                palette: self.palette
            )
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
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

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
        self.updateLocalizedTitle()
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

        self.tableView.register(AyuM2TextFieldCell.self, forCellReuseIdentifier: AyuM2TextFieldCell.reuseIdentifier)
        self.tableView.register(AyuM2ToggleCell.self, forCellReuseIdentifier: AyuM2ToggleCell.reuseIdentifier)
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.statusCellId)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 52.0
        self.tableView.keyboardDismissMode = .interactive

        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: AyuLocalization.string(.cancel),
            style: .plain,
            target: self,
            action: #selector(self.cancelTapped)
        )
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: AyuLocalization.string(.save),
            style: .done,
            target: self,
            action: #selector(self.saveTapped)
        )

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

    func reloadLocalization() {
        self.updateLocalizedTitle()
        self.navigationItem.leftBarButtonItem?.title = AyuLocalization.string(.cancel)
        self.navigationItem.rightBarButtonItem?.title = AyuLocalization.string(.save)
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private func updateLocalizedTitle() {
        self.title = self.existingRule == nil
            ? AyuLocalization.string(.linkPreviewAddRule)
            : AyuUIL10n.text(en: "Edit Rewrite Rule", zhHans: "编辑改写规则", ru: "Изменить правило")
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
                ? AyuUIL10n.text(
                    en: "Enter a regex pattern and replacement.",
                    zhHans: "请输入正则表达式与替换模板。",
                    ru: "Введите шаблон regex и строку замены."
                )
                : AyuUIL10n.text(
                    en: "Enter a source domain (e.g. x.com) and replacement domain (e.g. fixupx.com).",
                    zhHans: "请输入源域名（如 x.com）与替换域名（如 fixupx.com）。",
                    ru: "Введите исходный домен (напр. x.com) и домен замены (напр. fixupx.com)."
                )
            content.textProperties.color = self.palette.secondaryTextColor
        } else if isValid {
            content.text = AyuUIL10n.text(en: "Valid rule", zhHans: "规则有效", ru: "Корректное правило")
            content.textProperties.color = UIColor.systemGreen
        } else {
            content.text = self.isRegex
                ? AyuUIL10n.text(
                    en: "Invalid regex syntax or unsafe replacement scheme.",
                    zhHans: "正则表达式语法无效或替换协议不安全。",
                    ru: "Некорректный синтаксис regex или небезопасная схема замены."
                )
                : AyuUIL10n.text(
                    en: "Both fields must be valid DNS hostnames (e.g. twitter.com → fixupx.com).",
                    zhHans: "两个字段都必须是有效的域名（例如 twitter.com → fixupx.com）。",
                    ru: "Оба поля должны быть корректными доменами (напр. twitter.com → fixupx.com)."
                )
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
            return AyuUIL10n.text(en: "Match & Replacement", zhHans: "匹配与替换", ru: "Совпадение и замена")
        case .options:
            return AyuUIL10n.text(en: "Rule Options", zhHans: "规则选项", ru: "Параметры правила")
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
                    placeholder: self.isRegex
                        ? AyuUIL10n.text(
                            en: "Match regex (e.g. ^m\\.example\\.com$)",
                            zhHans: "匹配正则（如 ^m\\.example\\.com$）",
                            ru: "Regex совпадения (напр. ^m\\.example\\.com$)"
                        )
                        : AyuUIL10n.text(
                            en: "Match host (e.g. x.com)",
                            zhHans: "源域名（如 x.com）",
                            ru: "Исходный домен (напр. x.com)"
                        ),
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
                    placeholder: self.isRegex
                        ? AyuUIL10n.text(
                            en: "Replacement template",
                            zhHans: "替换模板",
                            ru: "Шаблон замены"
                        )
                        : AyuUIL10n.text(
                            en: "Replacement host (e.g. fixupx.com)",
                            zhHans: "替换域名（如 fixupx.com）",
                            ru: "Домен замены (напр. fixupx.com)"
                        ),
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
                    title: AyuLocalization.string(.linkPreviewRegexRule),
                    subtitle: AyuUIL10n.text(
                        en: "Match using regular expression instead of exact host name",
                        zhHans: "使用正则表达式而非精确域名进行匹配",
                        ru: "Использовать регулярное выражение вместо точного домена"
                    ),
                    isOn: self.isRegex,
                    palette: self.palette
                ) { [weak self] isOn in
                    self?.isRegex = isOn
                    self?.updateValidationUI()
                }
            } else {
                cell.configure(
                    title: AyuLocalization.string(.enabled),
                    subtitle: AyuUIL10n.text(
                        en: "Apply this rule when Improve Link Previews is turned on",
                        zhHans: "开启“链接预览改写”时启用此规则",
                        ru: "Применять правило, когда включено улучшение превью"
                    ),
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
