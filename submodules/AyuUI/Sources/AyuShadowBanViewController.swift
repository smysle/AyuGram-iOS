#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

/// Native `.insetGrouped` Shadow Ban management screen listing `shadowBanIds` with manual
/// signed `dialogId` entry, swipe-to-unban, tap-to-copy, and Clear All.
public final class AyuShadowBanViewController: UITableViewController, AyuThemeableViewController {
    private var palette: AyuThemePalette
    private var rows: [AyuShadowBanRowPresentation] = []

    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var filterObserver: NSObjectProtocol?
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(palette: AyuThemePalette = AyuThemePalette()) {
        self.palette = palette
        super.init(style: .insetGrouped)
        self.title = AyuLocalization.string(.shadowBanList)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.filterObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.localizationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(AyuM2ValueCell.self, forCellReuseIdentifier: AyuM2ValueCell.reuseIdentifier)
        self.tableView.register(AyuM2ActionCell.self, forCellReuseIdentifier: AyuM2ActionCell.reuseIdentifier)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 52.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add,
            target: self,
            action: #selector(self.addShadowBanTapped)
        )

        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadEntries()
            }
        }

        self.filterObserver = NotificationCenter.default.addObserver(
            forName: AyuFilterManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadEntries()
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
        self.reloadEntries()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AyuM2PresentationHelper.installModalCloseButtonIfNeeded(
            on: self,
            palette: self.palette,
            action: #selector(self.dismissModalTapped)
        )
        self.reloadEntries()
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
            self.updateEmptyState()
            self.tableView.reloadData()
        }
    }

    public func reloadLocalization() {
        self.title = AyuLocalization.string(.shadowBanList)
        self.reloadEntries()
    }

    // MARK: - Data Loading

    private func reloadEntries() {
        let ids = AyuSettingsManager.shared.currentConfiguration.shadowBanIds
        self.rows = AyuFilterPresentationBuilder.buildShadowBanRows(ids: ids)
        if self.isViewLoaded {
            self.updateEmptyState()
            self.tableView.reloadData()
        }
    }

    private func updateEmptyState() {
        if self.rows.isEmpty {
            let label = UILabel()
            label.text = "\(AyuLocalization.string(.shadowBanEmpty))\n\(AyuLocalization.string(.shadowBanAddPrompt))"
            label.textAlignment = .center
            label.numberOfLines = 0
            label.font = UIFont.preferredFont(forTextStyle: .subheadline)
            label.textColor = self.palette.secondaryTextColor
            self.tableView.backgroundView = label
        } else {
            self.tableView.backgroundView = nil
        }
    }

    // MARK: - Actions

    @objc private func addShadowBanTapped() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.shadowBanAddTitle),
            message: AyuLocalization.string(.shadowBanAddPrompt),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.placeholder = "123456789 / -123456789"
            textField.keyboardType = .numbersAndPunctuation
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.add), style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let rawText = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedId = Int64(rawText), parsedId != 0 else {
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "Enter a valid non-zero numeric Dialog ID",
                        zhHans: "请输入有效的非零数字对话 ID",
                        ru: "Введите корректный ненулевой числовой ID"
                    ),
                    in: self,
                    palette: self.palette
                )
                return
            }
            do {
                try AyuFilterManager.shared.addShadowBan(dialogId: parsedId)
                self.reloadEntries()
                AyuToastHelper.show(
                    message: AyuLocalization.string(.toastShadowBanned),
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

    private func presentClearAllConfirmation() {
        let alert = UIAlertController(
            title: AyuUIL10n.text(
                en: "Clear Shadow Ban List?",
                zhHans: "清空暗影屏蔽列表？",
                ru: "Очистить список теневого бана?"
            ),
            message: AyuUIL10n.format(
                en: "All %d shadow-banned peers will be unbanned.",
                zhHans: "将取消屏蔽全部 %d 个对象。",
                ru: "Теневой бан будет снят со всех объектов (%d).",
                self.rows.count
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
                try AyuSettingsManager.shared.update { config in
                    config.shadowBanIds.removeAll()
                }
                AyuFilterManager.shared.clearHiddenMessagesTracking()
                self.reloadEntries()
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "Shadow Ban List Cleared",
                        zhHans: "已清空暗影屏蔽列表",
                        ru: "Список теневого бана очищен"
                    ),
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
        return self.rows.isEmpty ? 0 : 2
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return section == 0 ? self.rows.count : 1
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard section == 0 else {
            return nil
        }
        return "\(AyuLocalization.string(.shadowBanTitle)) (\(self.rows.count))"
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 else {
            return nil
        }
        return AyuUIL10n.text(
            en: "Messages, forwards, and replies from these peers are hidden locally when Filters are enabled. Tap to copy ID or swipe left to unban.",
            zhHans: "启用过滤后，来自这些对象的消息、转发和回复将在本地隐藏。点击可复制 ID，向左滑动可取消屏蔽。",
            ru: "Сообщения, пересылки и ответы от этих пользователей скрываются локально при включённых фильтрах. Нажмите для копирования ID или смахните влево для удаления."
        )
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        if indexPath.section == 1 {
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: AyuM2ActionCell.reuseIdentifier,
                for: indexPath
            ) as? AyuM2ActionCell else {
                return UITableViewCell()
            }
            cell.configure(
                title: AyuUIL10n.text(
                    en: "Clear All Shadow Bans",
                    zhHans: "清空全部暗影屏蔽",
                    ru: "Очистить весь теневой бан"
                ),
                isDestructive: true,
                palette: self.palette
            )
            return cell
        }

        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: AyuM2ValueCell.reuseIdentifier,
            for: indexPath
        ) as? AyuM2ValueCell else {
            return UITableViewCell()
        }
        let row = self.rows[indexPath.row]
        cell.configure(
            title: row.formattedId,
            subtitle: AyuUIL10n.text(en: "Dialog ID", zhHans: "对话 ID", ru: "ID диалога"),
            value: row.kindLabel,
            valueColor: self.palette.accentColor,
            showsDisclosure: false,
            palette: self.palette
        )
        return cell
    }

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return indexPath.section == 0
    }

    public override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard indexPath.section == 0,
              editingStyle == .delete,
              self.rows.indices.contains(indexPath.row) else {
            return
        }
        let target = self.rows[indexPath.row]
        do {
            try AyuFilterManager.shared.removeShadowBan(dialogId: target.dialogId)
            self.reloadEntries()
            AyuToastHelper.show(
                message: AyuLocalization.string(.toastUnshadowBanned),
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
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            self.presentClearAllConfirmation()
            return
        }
        guard self.rows.indices.contains(indexPath.row) else {
            return
        }
        let row = self.rows[indexPath.row]
        AyuToastHelper.copyToClipboard(
            row.formattedId,
            feedbackMessage: AyuLocalization.format(.copiedValue, row.formattedId),
            in: self,
            palette: self.palette
        )
    }
}
#endif
