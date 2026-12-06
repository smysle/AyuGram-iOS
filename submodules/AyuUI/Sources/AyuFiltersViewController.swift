#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

/// Native `.insetGrouped` Regex Filters management screen supporting both:
/// - Global management mode (`dialogId == nil`): manages global filters, grouped per-chat filters,
///   live regex tester, v2 JSON backup export/import, and Clear All.
/// - Per-chat mode (`dialogId != nil`): manages chat-scoped filters alongside per-chat global
///   filter exclusion switches.
public final class AyuFiltersViewController: UITableViewController, AyuThemeableViewController {
    private enum SectionModel {
        case globalFilters([AyuRegexFilter])
        case chatFilters(dialogId: Int64, title: String, filters: [AyuRegexFilter])
        case globalExclusions(dialogId: Int64, filters: [AyuRegexFilter])
        case liveTester
        case backupAndReset
    }

    private enum BackupRow: Int, CaseIterable {
        case exportBackup
        case importBackup
        case clearAll
    }

    private static let emptyCellId = "AyuFiltersEmptyCell"

    private let dialogId: Int64?
    private let peerTitle: String?
    private var palette: AyuThemePalette

    private var sections: [SectionModel] = []
    private var excludedGlobalFilterIds: Set<Data> = []
    private var filtersEnabled: Bool = false

    private nonisolated(unsafe) var filterObserver: NSObjectProtocol?
    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(
        dialogId: Int64? = nil,
        peerTitle: String? = nil,
        palette: AyuThemePalette = AyuThemePalette()
    ) {
        self.dialogId = dialogId
        self.peerTitle = peerTitle
        self.palette = palette
        super.init(style: .insetGrouped)
        self.updateLocalizedTitle()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.filterObserver {
            NotificationCenter.default.removeObserver(observer)
        }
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
        self.tableView.register(AyuM2ActionCell.self, forCellReuseIdentifier: AyuM2ActionCell.reuseIdentifier)
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.emptyCellId)

        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 56.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add,
            target: self,
            action: #selector(self.addFilterTapped)
        )

        self.filterObserver = NotificationCenter.default.addObserver(
            forName: AyuFilterManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadFilters()
            }
        }

        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadFilters()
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
        self.reloadFilters()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AyuM2PresentationHelper.installModalCloseButtonIfNeeded(
            on: self,
            palette: self.palette,
            action: #selector(self.dismissModalTapped)
        )
        self.reloadFilters()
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
        self.updateLocalizedTitle()
        self.reloadFilters()
    }

    private func updateLocalizedTitle() {
        if let dialogId = self.dialogId {
            let trimmed = self.peerTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                self.title = "\(AyuLocalization.string(.filtersChatSection)) (\(dialogId))"
            } else {
                self.title = AyuUIL10n.format(
                    en: "%@ Filters",
                    zhHans: "%@ 过滤规则",
                    ru: "Фильтры: %@",
                    trimmed
                )
            }
        } else {
            self.title = AyuLocalization.string(.filtersTitle)
        }
    }

    // MARK: - Data Loading

    private func reloadFilters() {
        self.filtersEnabled = AyuSettingsManager.shared.currentConfiguration.filtersEnabled
        let all = AyuFilterManager.shared.allFilters()
        let globalFilters = all.filter { $0.dialogId == nil }

        var builtSections: [SectionModel] = []
        if let dialogId = self.dialogId {
            let chatFilters = all.filter { $0.dialogId == dialogId }
            self.excludedGlobalFilterIds = AyuFilterManager.shared.exclusions(forDialogId: dialogId)
            let trimmedTitle = self.peerTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let chatHeader = trimmedTitle.isEmpty
                ? AyuLocalization.string(.filtersChatSection)
                : "\(AyuLocalization.string(.filtersChatSection)) — \(trimmedTitle)"
            builtSections.append(.chatFilters(dialogId: dialogId, title: chatHeader, filters: chatFilters))
            builtSections.append(.globalExclusions(dialogId: dialogId, filters: globalFilters))
            builtSections.append(.liveTester)
        } else {
            self.excludedGlobalFilterIds = []
            builtSections.append(.globalFilters(globalFilters))

            var groupedByDialog: [Int64: [AyuRegexFilter]] = [:]
            for filter in all {
                if let filterDialogId = filter.dialogId {
                    groupedByDialog[filterDialogId, default: []].append(filter)
                }
            }
            for filterDialogId in groupedByDialog.keys.sorted() {
                let items = groupedByDialog[filterDialogId] ?? []
                builtSections.append(
                    .chatFilters(
                        dialogId: filterDialogId,
                        title: AyuUIL10n.format(
                            en: "Chat %lld Filters",
                            zhHans: "聊天 %lld 过滤规则",
                            ru: "Фильтры чата %lld",
                            filterDialogId
                        ),
                        filters: items
                    )
                )
            }

            builtSections.append(.liveTester)
            builtSections.append(.backupAndReset)
        }

        self.sections = builtSections
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    // MARK: - Actions

    @objc private func addFilterTapped() {
        self.presentFilterEditor(existingFilter: nil, isTesterOnly: false)
    }

    private func presentFilterEditor(existingFilter: AyuRegexFilter?, isTesterOnly: Bool) {
        let editor = AyuFilterEditorViewController(
            existingFilter: existingFilter,
            defaultDialogId: self.dialogId,
            peerTitle: self.peerTitle,
            isTesterMode: isTesterOnly,
            palette: self.palette
        ) { [weak self] savedFilter in
            guard let self = self else {
                return
            }
            do {
                try AyuFilterManager.shared.upsertFilter(savedFilter)
                self.reloadFilters()
                let message = existingFilter == nil
                    ? AyuLocalization.string(.quickAddFilterSaved)
                    : AyuUIL10n.text(en: "Filter updated", zhHans: "过滤规则已更新", ru: "Фильтр обновлён")
                AyuToastHelper.show(message: message, in: self, palette: self.palette)
            } catch {
                AyuToastHelper.show(
                    message: AyuLocalization.string(.couldNotSaveSetting),
                    in: self,
                    palette: self.palette
                )
            }
        }
        let nav = UINavigationController(rootViewController: editor)
        nav.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        self.present(nav, animated: true)
    }

    private func toggleFilterEnabled(_ filter: AyuRegexFilter, isEnabled: Bool) {
        let updated = AyuRegexFilter(
            id: filter.id,
            text: filter.text,
            enabled: isEnabled,
            reversed: filter.reversed,
            caseInsensitive: filter.caseInsensitive,
            dialogId: filter.dialogId
        )
        do {
            try AyuFilterManager.shared.upsertFilter(updated)
        } catch {
            AyuToastHelper.show(
                message: AyuLocalization.string(.couldNotSaveSetting),
                in: self,
                palette: self.palette
            )
            self.reloadFilters()
        }
    }

    private func setGlobalFilterAppliedInChat(_ applied: Bool, filter: AyuRegexFilter, dialogId: Int64) {
        do {
            try AyuFilterManager.shared.setGlobalFilterExcluded(
                !applied,
                filterId: filter.id,
                dialogId: dialogId
            )
        } catch {
            AyuToastHelper.show(
                message: AyuLocalization.string(.couldNotSaveSetting),
                in: self,
                palette: self.palette
            )
            self.reloadFilters()
        }
    }

    private func presentClearAllConfirmation() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.filtersClearAll),
            message: AyuUIL10n.text(
                en: "This permanently removes all global filters, per-chat filters, and per-chat exclusions.",
                zhHans: "此操作将永久删除所有全局规则、按聊天规则以及聊天排除项。",
                ru: "Все глобальные фильтры, фильтры чатов и исключения будут безвозвратно удалены."
            ),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.clear), style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            do {
                try AyuFilterManager.shared.clearAllFilters()
                self.reloadFilters()
                AyuToastHelper.show(
                    message: AyuLocalization.string(.filtersCleared),
                    in: self,
                    palette: self.palette
                )
            } catch {
                AyuToastHelper.show(
                    message: AyuLocalization.string(.couldNotSaveSetting),
                    in: self,
                    palette: self.palette
                )
            }
        })
        self.present(alert, animated: true)
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        return self.sections.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch self.sections[section] {
        case let .globalFilters(filters):
            return max(1, filters.count)
        case let .chatFilters(_, _, filters):
            return max(1, filters.count)
        case let .globalExclusions(_, filters):
            return max(1, filters.count)
        case .liveTester:
            return 1
        case .backupAndReset:
            return BackupRow.allCases.count
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch self.sections[section] {
        case let .globalFilters(filters):
            return "\(AyuLocalization.string(.filtersGlobalSection)) (\(filters.count))"
        case let .chatFilters(_, title, filters):
            return "\(title) (\(filters.count))"
        case let .globalExclusions(_, filters):
            return "\(AyuLocalization.string(.filtersExclusionsSection)) (\(filters.count))"
        case .liveTester:
            return AyuLocalization.string(.filtersLiveTesterSection)
        case .backupAndReset:
            return AyuLocalization.string(.sectionBackupAndRestore)
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch self.sections[section] {
        case .globalFilters:
            if !self.filtersEnabled {
                return AyuUIL10n.text(
                    en: "Filters are currently disabled in AyuGram Preferences. Enable Filters to apply rules. Tap a filter to edit or swipe left to delete.",
                    zhHans: "正则过滤当前已在 AyuGram 设置中关闭。请先启用过滤以使规则生效。点击规则可编辑，向左滑动可删除。",
                    ru: "Фильтры сейчас отключены в настройках AyuGram. Включите их, чтобы правила работали. Нажмите для редактирования или смахните влево для удаления."
                )
            }
            return AyuUIL10n.text(
                en: "Tap any filter to edit its pattern and flags, or swipe left to delete.",
                zhHans: "点击任意规则可编辑表达式与选项，向左滑动可删除。",
                ru: "Нажмите на фильтр для редактирования шаблона и флагов, или смахните влево для удаления."
            )
        case .chatFilters:
            return AyuUIL10n.text(
                en: "Applies only inside this chat. Tap to edit or swipe left to delete.",
                zhHans: "仅在当前聊天生效。点击可编辑，向左滑动可删除。",
                ru: "Применяется только в этом чате. Нажмите для редактирования или смахните влево для удаления."
            )
        case .globalExclusions:
            return AyuUIL10n.text(
                en: "Turn off a global filter switch to exclude it in this chat without affecting other chats.",
                zhHans: "关闭某条全局规则开关即可仅在当前聊天排除它，不影响其他聊天。",
                ru: "Выключите глобальный фильтр, чтобы исключить его в этом чате, не затрагивая остальные."
            )
        case .liveTester:
            return AyuUIL10n.text(
                en: "Test regular expressions against sample message text before saving.",
                zhHans: "在保存前使用示例消息文本实时测试正则表达式。",
                ru: "Проверьте регулярные выражения на примере сообщения перед сохранением."
            )
        case .backupAndReset:
            return AyuUIL10n.text(
                en: "Exports and imports v2 JSON filter backups compatible with AyuGram Desktop.",
                zhHans: "支持导出和导入与 AyuGram Desktop 兼容的 v2 JSON 过滤规则备份。",
                ru: "Экспорт и импорт резервных копий фильтров v2 JSON, совместимых с AyuGram Desktop."
            )
        }
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        switch self.sections[indexPath.section] {
        case let .globalFilters(filters):
            if filters.isEmpty {
                return self.dequeueEmptyCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    text: AyuUIL10n.text(
                        en: "No global filters yet. Tap + to add one.",
                        zhHans: "暂无全局规则，点击右上角 + 添加。",
                        ru: "Глобальных фильтров пока нет. Нажмите +, чтобы добавить."
                    )
                )
            }
            let filter = filters[indexPath.row]
            let row = AyuFilterPresentationBuilder.buildRow(for: filter)
            return self.dequeueFilterToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: row.pattern,
                subtitle: row.flagsBadge,
                isOn: row.enabled,
                isDimmed: !row.enabled
            ) { [weak self] isOn in
                self?.toggleFilterEnabled(filter, isEnabled: isOn)
            }

        case let .chatFilters(_, _, filters):
            if filters.isEmpty {
                return self.dequeueEmptyCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    text: AyuUIL10n.text(
                        en: "No chat-specific filters yet. Tap + to add one.",
                        zhHans: "当前聊天暂无专属规则，点击右上角 + 添加。",
                        ru: "Фильтров для этого чата пока нет. Нажмите +, чтобы добавить."
                    )
                )
            }
            let filter = filters[indexPath.row]
            let row = AyuFilterPresentationBuilder.buildRow(for: filter)
            return self.dequeueFilterToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: row.pattern,
                subtitle: row.flagsBadge,
                isOn: row.enabled,
                isDimmed: !row.enabled
            ) { [weak self] isOn in
                self?.toggleFilterEnabled(filter, isEnabled: isOn)
            }

        case let .globalExclusions(dialogId, filters):
            if filters.isEmpty {
                return self.dequeueEmptyCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    text: AyuUIL10n.text(
                        en: "No global filters configured.",
                        zhHans: "尚未配置任何全局过滤规则。",
                        ru: "Глобальные фильтры не настроены."
                    )
                )
            }
            let filter = filters[indexPath.row]
            let row = AyuFilterPresentationBuilder.buildRow(
                for: filter,
                excludedFilterIds: self.excludedGlobalFilterIds
            )
            let isApplied = !row.isExcludedForCurrentDialog
            let statusPrefix = isApplied
                ? AyuUIL10n.text(en: "Active in this chat", zhHans: "在此聊天生效", ru: "Активен в этом чате")
                : AyuUIL10n.text(en: "Excluded in this chat", zhHans: "在此聊天已排除", ru: "Исключён в этом чате")
            return self.dequeueFilterToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: row.pattern,
                subtitle: "\(statusPrefix) • \(row.flagsBadge)",
                isOn: isApplied,
                isDimmed: !isApplied || !row.enabled
            ) { [weak self] isOn in
                self?.setGlobalFilterAppliedInChat(isOn, filter: filter, dialogId: dialogId)
            }

        case .liveTester:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.filtersLiveTesterSection),
                isDestructive: false
            )

        case .backupAndReset:
            guard let row = BackupRow(rawValue: indexPath.row) else {
                return UITableViewCell()
            }
            switch row {
            case .exportBackup:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.filtersExportV2),
                    isDestructive: false
                )
            case .importBackup:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.filtersImportV2),
                    isDestructive: false
                )
            case .clearAll:
                return self.dequeueActionCell(
                    tableView: tableView,
                    indexPath: indexPath,
                    title: AyuLocalization.string(.filtersClearAll),
                    isDestructive: true
                )
            }
        }
    }

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        switch self.sections[indexPath.section] {
        case let .globalFilters(filters):
            return !filters.isEmpty
        case let .chatFilters(_, _, filters):
            return !filters.isEmpty
        case .globalExclusions, .liveTester, .backupAndReset:
            return false
        }
    }

    public override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard editingStyle == .delete else {
            return
        }
        let targetFilter: AyuRegexFilter?
        switch self.sections[indexPath.section] {
        case let .globalFilters(filters):
            targetFilter = filters.indices.contains(indexPath.row) ? filters[indexPath.row] : nil
        case let .chatFilters(_, _, filters):
            targetFilter = filters.indices.contains(indexPath.row) ? filters[indexPath.row] : nil
        case .globalExclusions, .liveTester, .backupAndReset:
            targetFilter = nil
        }

        guard let filter = targetFilter else {
            return
        }
        do {
            try AyuFilterManager.shared.deleteFilter(id: filter.id)
            self.reloadFilters()
        } catch {
            AyuToastHelper.show(
                message: AyuLocalization.string(.couldNotSaveSetting),
                in: self,
                palette: self.palette
            )
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch self.sections[indexPath.section] {
        case let .globalFilters(filters):
            guard filters.indices.contains(indexPath.row) else {
                return
            }
            self.presentFilterEditor(existingFilter: filters[indexPath.row], isTesterOnly: false)

        case let .chatFilters(_, _, filters):
            guard filters.indices.contains(indexPath.row) else {
                return
            }
            self.presentFilterEditor(existingFilter: filters[indexPath.row], isTesterOnly: false)

        case let .globalExclusions(_, filters):
            guard filters.indices.contains(indexPath.row) else {
                return
            }
            self.presentFilterEditor(existingFilter: filters[indexPath.row], isTesterOnly: false)

        case .liveTester:
            self.presentFilterEditor(existingFilter: nil, isTesterOnly: true)

        case .backupAndReset:
            guard let row = BackupRow(rawValue: indexPath.row) else {
                return
            }
            switch row {
            case .exportBackup:
                AyuM2FiltersBackupPresenter.exportFiltersBackup(
                    from: self,
                    tableView: tableView,
                    sourceIndexPath: indexPath,
                    palette: self.palette
                )
            case .importBackup:
                AyuM2FiltersBackupPresenter.presentImportFiltersBackupAlert(
                    from: self,
                    palette: self.palette
                ) { [weak self] in
                    self?.reloadFilters()
                }
            case .clearAll:
                self.presentClearAllConfirmation()
            }
        }
    }

    // MARK: - Cell Helpers

    private func dequeueEmptyCell(
        tableView: UITableView,
        indexPath: IndexPath,
        text: String
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.emptyCellId, for: indexPath)
        cell.selectionStyle = .none
        cell.backgroundColor = self.palette.sectionBackgroundColor
        var content = cell.defaultContentConfiguration()
        content.text = text
        content.textProperties.color = self.palette.secondaryTextColor
        content.textProperties.font = UIFont.preferredFont(forTextStyle: .subheadline)
        cell.contentConfiguration = content
        return cell
    }

    private func dequeueFilterToggleCell(
        tableView: UITableView,
        indexPath: IndexPath,
        title: String,
        subtitle: String,
        isOn: Bool,
        isDimmed: Bool,
        onToggle: @escaping (Bool) -> Void
    ) -> UITableViewCell {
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
            isOn: isOn,
            isMonospacedTitle: true,
            isDimmed: isDimmed,
            palette: self.palette,
            onToggle: onToggle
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

// MARK: - Quick Add Filter Presenter (Chat Context Menu Ready)

/// Presents a fast alert flow from a chat message context menu to create an escaped literal
/// or raw regular expression filter scoped to the current chat or globally.
@MainActor
public enum AyuQuickAddFilterPresenter {
    public static func present(
        from presenter: UIViewController,
        initialText: String,
        dialogId: Int64?,
        peerTitle: String?,
        palette: AyuThemePalette,
        onSaved: (() -> Void)? = nil
    ) {
        let trimmedInitial = initialText.trimmingCharacters(in: .whitespacesAndNewlines)
        let chatLabel: String
        if let peerTitle = peerTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !peerTitle.isEmpty {
            chatLabel = "\(AyuLocalization.string(.filtersScopeThisChat)) (\(peerTitle))"
        } else {
            chatLabel = AyuLocalization.string(.filtersScopeThisChat)
        }
        let globalLabel = AyuLocalization.string(.filtersScopeGlobal)
        let literalLabel = AyuLocalization.string(.quickAddFilterAsLiteral)
        let regexLabel = AyuLocalization.string(.quickAddFilterAsRegex)

        let alert = UIAlertController(
            title: AyuLocalization.string(.quickAddFilterTitle),
            message: AyuLocalization.string(.quickAddFilterMessage),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.text = trimmedInitial
            textField.placeholder = AyuLocalization.string(.filtersPatternPlaceholder)
            textField.clearButtonMode = .whileEditing
            textField.autocorrectionType = .no
            textField.autocapitalizationType = .none
        }

        if let dialogId = dialogId {
            alert.addAction(UIAlertAction(title: "\(chatLabel) — \(literalLabel)", style: .default) { [weak presenter, weak alert] _ in
                guard let presenter = presenter else {
                    return
                }
                let rawText = alert?.textFields?.first?.text ?? ""
                Self.createAndSave(
                    rawInput: rawText,
                    escapeLiteral: true,
                    dialogId: dialogId,
                    presenter: presenter,
                    palette: palette,
                    onSaved: onSaved
                )
            })
            alert.addAction(UIAlertAction(title: "\(chatLabel) — \(regexLabel)", style: .default) { [weak presenter, weak alert] _ in
                guard let presenter = presenter else {
                    return
                }
                let rawText = alert?.textFields?.first?.text ?? ""
                Self.createAndSave(
                    rawInput: rawText,
                    escapeLiteral: false,
                    dialogId: dialogId,
                    presenter: presenter,
                    palette: palette,
                    onSaved: onSaved
                )
            })
        }

        alert.addAction(UIAlertAction(title: "\(globalLabel) — \(literalLabel)", style: .default) { [weak presenter, weak alert] _ in
            guard let presenter = presenter else {
                return
            }
            let rawText = alert?.textFields?.first?.text ?? ""
            Self.createAndSave(
                rawInput: rawText,
                escapeLiteral: true,
                dialogId: nil,
                presenter: presenter,
                palette: palette,
                onSaved: onSaved
            )
        })
        alert.addAction(UIAlertAction(title: "\(globalLabel) — \(regexLabel)", style: .default) { [weak presenter, weak alert] _ in
            guard let presenter = presenter else {
                return
            }
            let rawText = alert?.textFields?.first?.text ?? ""
            Self.createAndSave(
                rawInput: rawText,
                escapeLiteral: false,
                dialogId: nil,
                presenter: presenter,
                palette: palette,
                onSaved: onSaved
            )
        })
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))

        presenter.present(alert, animated: true)
    }

    private static func createAndSave(
        rawInput: String,
        escapeLiteral: Bool,
        dialogId: Int64?,
        presenter: UIViewController,
        palette: AyuThemePalette,
        onSaved: (() -> Void)?
    ) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "Filter pattern cannot be empty",
                    zhHans: "过滤规则不能为空",
                    ru: "Шаблон фильтра не может быть пустым"
                ),
                in: presenter,
                palette: palette
            )
            return
        }

        let finalPattern = escapeLiteral ? NSRegularExpression.escapedPattern(for: trimmed) : trimmed
        if let validationError = AyuFilterManager.validateRegexPattern(finalPattern, caseInsensitive: true) {
            let errorAlert = UIAlertController(
                title: AyuLocalization.string(.error),
                message: AyuLocalization.format(.filtersInvalidRegex, validationError),
                preferredStyle: .alert
            )
            errorAlert.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
            errorAlert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
            presenter.present(errorAlert, animated: true)
            return
        }

        do {
            _ = try AyuFilterManager.shared.createFilter(
                text: finalPattern,
                enabled: true,
                reversed: false,
                caseInsensitive: true,
                dialogId: dialogId
            )
            AyuToastHelper.show(
                message: AyuLocalization.string(.quickAddFilterSaved),
                in: presenter,
                palette: palette
            )
            onSaved?()
        } catch {
            AyuToastHelper.show(
                message: AyuLocalization.string(.couldNotSaveSetting),
                in: presenter,
                palette: palette
            )
        }
    }
}

// MARK: - Private Filter Editor & Live Regex Tester

private final class AyuFilterEditorViewController: UITableViewController, AyuThemeableViewController {
    private enum Section: Int, CaseIterable {
        case pattern
        case options
        case liveTest
    }

    private static let statusCellId = "AyuFilterStatusCell"

    private let existingFilter: AyuRegexFilter?
    private let defaultDialogId: Int64?
    private let peerTitle: String?
    private let isTesterMode: Bool
    private let onSave: (AyuRegexFilter) -> Void
    private var palette: AyuThemePalette

    private var patternText: String
    private var isEnabledFlag: Bool
    private var isCaseInsensitive: Bool
    private var isReversed: Bool
    private var scopedToCurrentDialog: Bool
    private var sampleText: String = "Check out this promo link!"
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    init(
        existingFilter: AyuRegexFilter?,
        defaultDialogId: Int64?,
        peerTitle: String?,
        isTesterMode: Bool,
        palette: AyuThemePalette,
        onSave: @escaping (AyuRegexFilter) -> Void
    ) {
        self.existingFilter = existingFilter
        self.defaultDialogId = defaultDialogId
        self.peerTitle = peerTitle
        self.isTesterMode = isTesterMode
        self.palette = palette
        self.onSave = onSave

        self.patternText = existingFilter?.text ?? ""
        self.isEnabledFlag = existingFilter?.enabled ?? true
        self.isCaseInsensitive = existingFilter?.caseInsensitive ?? true
        self.isReversed = existingFilter?.reversed ?? false
        if let existing = existingFilter {
            self.scopedToCurrentDialog = existing.dialogId != nil
        } else {
            self.scopedToCurrentDialog = defaultDialogId != nil
        }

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
        self.updateValidationState()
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
        if self.isTesterMode {
            self.title = AyuLocalization.string(.filtersLiveTesterSection)
        } else if self.existingFilter != nil {
            self.title = AyuLocalization.string(.filtersEditTitle)
        } else {
            self.title = AyuLocalization.string(.filtersAddTitle)
        }
    }

    @objc private func cancelTapped() {
        self.dismiss(animated: true)
    }

    @objc private func saveTapped() {
        let error = AyuFilterManager.validateRegexPattern(
            self.patternText,
            caseInsensitive: self.isCaseInsensitive
        )
        guard error == nil else {
            let alert = UIAlertController(
                title: AyuLocalization.string(.error),
                message: AyuLocalization.format(.filtersInvalidRegex, error ?? ""),
                preferredStyle: .alert
            )
            alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
            alert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
            self.present(alert, animated: true)
            return
        }

        let targetDialogId: Int64?
        if let existing = self.existingFilter {
            targetDialogId = existing.dialogId
        } else if self.scopedToCurrentDialog, let defaultDialogId = self.defaultDialogId {
            targetDialogId = defaultDialogId
        } else {
            targetDialogId = nil
        }

        let filter = AyuRegexFilter(
            id: self.existingFilter?.id ?? AyuFilterManager.generateFilterId(),
            text: self.patternText,
            enabled: self.isEnabledFlag,
            reversed: self.isReversed,
            caseInsensitive: self.isCaseInsensitive,
            dialogId: targetDialogId
        )
        self.onSave(filter)
        self.dismiss(animated: true)
    }

    private func updateValidationState() {
        let validationError = AyuFilterManager.validateRegexPattern(
            self.patternText,
            caseInsensitive: self.isCaseInsensitive
        )
        self.navigationItem.rightBarButtonItem?.isEnabled = (validationError == nil)

        // Update status rows directly without disturbing active textField focus.
        let validationIndexPath = IndexPath(row: 1, section: Section.pattern.rawValue)
        if let cell = self.tableView.cellForRow(at: validationIndexPath) {
            self.configureValidationCell(cell, error: validationError)
        }

        let liveResultIndexPath = IndexPath(row: 1, section: Section.liveTest.rawValue)
        if let cell = self.tableView.cellForRow(at: liveResultIndexPath) {
            self.configureLiveResultCell(cell)
        }
    }

    private func configureValidationCell(_ cell: UITableViewCell, error: String?) {
        cell.selectionStyle = .none
        cell.backgroundColor = self.palette.sectionBackgroundColor
        var content = cell.defaultContentConfiguration()
        content.textProperties.font = UIFont.systemFont(ofSize: 13.0, weight: .medium)
        content.textProperties.numberOfLines = 0
        if self.patternText.isEmpty {
            content.text = AyuLocalization.string(.filtersPatternPlaceholder)
            content.textProperties.color = self.palette.secondaryTextColor
        } else if let error = error {
            content.text = AyuLocalization.format(.filtersInvalidRegex, error)
            content.textProperties.color = self.palette.destructiveColor
        } else {
            content.text = AyuUIL10n.text(
                en: "Valid regular expression",
                zhHans: "正则表达式有效",
                ru: "Корректное регулярное выражение"
            )
            content.textProperties.color = UIColor.systemGreen
        }
        cell.contentConfiguration = content
    }

    private func configureLiveResultCell(_ cell: UITableViewCell) {
        cell.selectionStyle = .none
        cell.backgroundColor = self.palette.sectionBackgroundColor
        let result = AyuFilterPresentationBuilder.testPattern(
            self.patternText,
            against: self.sampleText,
            caseInsensitive: self.isCaseInsensitive,
            reversed: self.isReversed
        )
        var content = cell.defaultContentConfiguration()
        content.text = result.statusText
        content.textProperties.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        content.textProperties.numberOfLines = 0
        switch result {
        case .invalidPattern:
            content.textProperties.color = self.palette.destructiveColor
        case let .matched(willHide), let .notMatched(willHide):
            content.textProperties.color = willHide ? self.palette.destructiveColor : UIColor.systemGreen
        }
        cell.contentConfiguration = content
    }

    // MARK: - UITableViewDataSource

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let typed = Section(rawValue: section) else {
            return 0
        }
        switch typed {
        case .pattern:
            return 2
        case .options:
            let showScopeToggle = (self.existingFilter == nil && self.defaultDialogId != nil)
            return showScopeToggle ? 4 : 3
        case .liveTest:
            return 2
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .pattern:
            return AyuLocalization.string(.filtersPatternPlaceholder)
        case .options:
            return AyuUIL10n.text(en: "Filter Options", zhHans: "过滤选项", ru: "Параметры фильтра")
        case .liveTest:
            return AyuLocalization.string(.filtersLiveTesterSection)
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .pattern:
            return AyuUIL10n.text(
                en: "Uses ICU regular expressions with multiline anchors enabled. You can also match message type tags like <type>1</type>.",
                zhHans: "使用支持多行锚点的 ICU 正则表达式，也支持匹配如 <type>1</type> 的消息类型标签。",
                ru: "Используются регулярные выражения ICU с многострочными якорями. Также поддерживаются теги типов сообщений, например <type>1</type>."
            )
        case .options:
            return nil
        case .liveTest:
            return AyuUIL10n.text(
                en: "Evaluates the pattern above against sample text in real time.",
                zhHans: "根据示例文本实时测试上方正则表达式的匹配结果。",
                ru: "Проверяет шаблон выше на примере текста в реальном времени."
            )
        }
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let typed = Section(rawValue: indexPath.section) else {
            return UITableViewCell()
        }

        switch typed {
        case .pattern:
            if indexPath.row == 0 {
                guard let cell = tableView.dequeueReusableCell(
                    withIdentifier: AyuM2TextFieldCell.reuseIdentifier,
                    for: indexPath
                ) as? AyuM2TextFieldCell else {
                    return UITableViewCell()
                }
                cell.configure(
                    text: self.patternText,
                    placeholder: AyuLocalization.string(.filtersPatternPlaceholder),
                    isMonospaced: true,
                    palette: self.palette
                ) { [weak self] newText in
                    self?.patternText = newText
                    self?.updateValidationState()
                }
                return cell
            } else {
                let cell = tableView.dequeueReusableCell(withIdentifier: Self.statusCellId, for: indexPath)
                let validationError = AyuFilterManager.validateRegexPattern(
                    self.patternText,
                    caseInsensitive: self.isCaseInsensitive
                )
                self.configureValidationCell(cell, error: validationError)
                return cell
            }

        case .options:
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: AyuM2ToggleCell.reuseIdentifier,
                for: indexPath
            ) as? AyuM2ToggleCell else {
                return UITableViewCell()
            }
            switch indexPath.row {
            case 0:
                cell.configure(
                    title: AyuLocalization.string(.enabled),
                    subtitle: AyuUIL10n.text(
                        en: "Evaluate this pattern while Filters are active",
                        zhHans: "在启用过滤功能时应用此规则",
                        ru: "Проверять этот шаблон при включённых фильтрах"
                    ),
                    isOn: self.isEnabledFlag,
                    palette: self.palette
                ) { [weak self] isOn in
                    self?.isEnabledFlag = isOn
                }
            case 1:
                cell.configure(
                    title: AyuLocalization.string(.filtersCaseInsensitive),
                    subtitle: AyuUIL10n.text(
                        en: "Match uppercase and lowercase letters identically",
                        zhHans: "匹配时不区分英文字母大小写",
                        ru: "Игнорировать регистр букв при совпадении"
                    ),
                    isOn: self.isCaseInsensitive,
                    palette: self.palette
                ) { [weak self] isOn in
                    self?.isCaseInsensitive = isOn
                    self?.updateValidationState()
                }
            case 2:
                cell.configure(
                    title: AyuLocalization.string(.filtersReversed),
                    subtitle: AyuUIL10n.text(
                        en: "Hide messages that do NOT match this pattern",
                        zhHans: "隐藏未命中此正则表达式的消息",
                        ru: "Скрывать сообщения, НЕ совпадающие с шаблоном"
                    ),
                    isOn: self.isReversed,
                    palette: self.palette
                ) { [weak self] isOn in
                    self?.isReversed = isOn
                    self?.updateValidationState()
                }
            default:
                let chatName = self.peerTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let scopeSubtitle = chatName.isEmpty
                    ? AyuUIL10n.text(
                        en: "Off = Global filter across all chats",
                        zhHans: "关闭 = 对所有聊天全局生效",
                        ru: "Выкл. = Глобальный фильтр для всех чатов"
                    )
                    : AyuUIL10n.format(
                        en: "On = %@ only; Off = Global",
                        zhHans: "开启 = 仅 %@；关闭 = 全局生效",
                        ru: "Вкл. = Только %@; Выкл. = Глобально",
                        chatName
                    )
                cell.configure(
                    title: AyuLocalization.string(.filtersScopeThisChat),
                    subtitle: scopeSubtitle,
                    isOn: self.scopedToCurrentDialog,
                    palette: self.palette
                ) { [weak self] isOn in
                    self?.scopedToCurrentDialog = isOn
                }
            }
            return cell

        case .liveTest:
            if indexPath.row == 0 {
                guard let cell = tableView.dequeueReusableCell(
                    withIdentifier: AyuM2TextFieldCell.reuseIdentifier,
                    for: indexPath
                ) as? AyuM2TextFieldCell else {
                    return UITableViewCell()
                }
                cell.configure(
                    text: self.sampleText,
                    placeholder: AyuUIL10n.text(
                        en: "Enter sample message text",
                        zhHans: "输入测试消息文本",
                        ru: "Введите пример текста сообщения"
                    ),
                    isMonospaced: false,
                    palette: self.palette
                ) { [weak self] newText in
                    self?.sampleText = newText
                    self?.updateValidationState()
                }
                return cell
            } else {
                let cell = tableView.dequeueReusableCell(withIdentifier: Self.statusCellId, for: indexPath)
                self.configureLiveResultCell(cell)
                return cell
            }
        }
    }
}
#endif
