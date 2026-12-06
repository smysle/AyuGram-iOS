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

    public init(palette: AyuThemePalette = AyuThemePalette()) {
        self.palette = palette
        super.init(style: .insetGrouped)
        self.title = "Shadow Ban List"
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
            label.text = "No shadow-banned peers.\nTap + to add a User ID (+) or Channel ID (-)."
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
            title: "Add Shadow Ban",
            message: "Enter a signed bare Dialog ID (positive for a User, negative for a Channel).",
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.placeholder = "e.g. 123456789 or -123456789"
            textField.keyboardType = .numbersAndPunctuation
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Add", style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let rawText = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedId = Int64(rawText), parsedId != 0 else {
                AyuToastHelper.show(
                    message: "Enter a valid non-zero numeric Dialog ID",
                    in: self,
                    palette: self.palette
                )
                return
            }
            do {
                try AyuFilterManager.shared.addShadowBan(dialogId: parsedId)
                self.reloadEntries()
                AyuToastHelper.show(
                    message: "Shadow Banned \(parsedId)",
                    in: self,
                    palette: self.palette
                )
            } catch {
                AyuToastHelper.show(
                    message: "Failed to Add Shadow Ban",
                    in: self,
                    palette: self.palette
                )
            }
        })
        self.present(alert, animated: true)
    }

    private func presentClearAllConfirmation() {
        let alert = UIAlertController(
            title: "Clear Shadow Ban List?",
            message: "All \(self.rows.count) shadow-banned peers will be unbanned.",
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Clear All", style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            do {
                try AyuSettingsManager.shared.update { config in
                    config.shadowBanIds.removeAll()
                }
                AyuFilterManager.shared.clearHiddenMessagesTracking()
                self.reloadEntries()
                AyuToastHelper.show(message: "Shadow Ban List Cleared", in: self, palette: self.palette)
            } catch {
                AyuToastHelper.show(message: "Failed to Clear List", in: self, palette: self.palette)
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
        return "Shadow-Banned Peers (\(self.rows.count))"
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 else {
            return nil
        }
        return "Messages, forwards, and replies from these peers are hidden locally when Filters are enabled. Tap to copy ID or swipe left to unban."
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
                title: "Clear All Shadow Bans",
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
            subtitle: "Dialog ID",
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
                message: "Removed \(target.formattedId)",
                in: self,
                palette: self.palette
            )
        } catch {
            AyuToastHelper.show(message: "Failed to Remove Shadow Ban", in: self, palette: self.palette)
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
            feedbackMessage: "Copied ID \(row.formattedId)",
            in: self,
            palette: self.palette
        )
    }
}
#endif
