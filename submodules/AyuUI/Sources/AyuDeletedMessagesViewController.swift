#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

/// Deleted Messages Archive browser.
/// - When `dialogId == nil`, lists all dialogs with archived deleted message counts and drills down.
/// - When `dialogId != nil`, lists saved deleted messages for that dialog with tap-to-copy,
///   archived media badges, swipe-to-delete, and a Clear Dialog action.
public final class AyuDeletedMessagesViewController: UITableViewController, AyuThemeableViewController {
    private static let dialogCellIdentifier = "AyuDeletedDialogCell"
    private static let messageCellIdentifier = "AyuDeletedMessageCell"
    private static let clearActionCellIdentifier = "AyuDeletedClearActionCell"

    private let userId: Int64
    private let dialogId: Int64?
    private let peerTitle: String?
    private var palette: AyuThemePalette

    private var dialogRows: [AyuDeletedDialogRowPresentation] = []
    private var messageRows: [AyuDeletedMessageRowPresentation] = []
    private nonisolated(unsafe) var historyObserver: NSObjectProtocol?
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(
        userId: Int64,
        dialogId: Int64?,
        peerTitle: String? = nil,
        palette: AyuThemePalette = AyuThemePalette()
    ) {
        self.userId = userId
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
        if let observer = self.historyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.localizationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(AyuDeletedDialogCell.self, forCellReuseIdentifier: Self.dialogCellIdentifier)
        self.tableView.register(AyuDeletedMessageCell.self, forCellReuseIdentifier: Self.messageCellIdentifier)
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.clearActionCellIdentifier)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 76.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        if self.dialogId != nil {
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: AyuLocalization.string(.clear),
                style: .plain,
                target: self,
                action: #selector(self.clearDialogTapped)
            )
        } else {
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: Self.clearAllButtonTitle,
                style: .plain,
                target: self,
                action: #selector(self.clearAllTapped)
            )
        }

        self.historyObserver = NotificationCenter.default.addObserver(
            forName: AyuHistoryManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadArchive()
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
        self.reloadArchive()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if self.presentingViewController != nil,
           self.navigationController?.viewControllers.first === self,
           self.navigationItem.leftBarButtonItem == nil {
            self.navigationItem.leftBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .close,
                target: self,
                action: #selector(self.dismissModalTapped)
            )
            self.navigationItem.leftBarButtonItem?.tintColor = self.palette.accentColor
        }
        self.reloadArchive()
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
        self.navigationItem.rightBarButtonItem?.tintColor = palette.destructiveColor
        if self.isViewLoaded {
            self.updateEmptyState()
            self.tableView.reloadData()
        }
    }

    public func reloadLocalization() {
        self.updateLocalizedTitle()
        self.navigationItem.rightBarButtonItem?.title = self.dialogId != nil
            ? AyuLocalization.string(.clear)
            : Self.clearAllButtonTitle
        if self.isViewLoaded {
            self.reloadArchive()
        }
    }

    private static var clearAllButtonTitle: String {
        return AyuUIL10n.text(en: "Clear All", zhHans: "全部清除", ru: "Очистить всё")
    }

    private func updateLocalizedTitle() {
        if let dialogId = self.dialogId {
            let trimmedTitle = self.peerTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmedTitle.isEmpty {
                self.title = AyuUIL10n.format(
                    en: "Deleted (%lld)",
                    zhHans: "已撤回（%lld）",
                    ru: "Удалённые (%lld)",
                    dialogId
                )
            } else {
                self.title = trimmedTitle
            }
        } else {
            self.title = AyuLocalization.string(.deletedArchiveTitle)
        }
    }

    private func reloadArchive() {
        if let dialogId = self.dialogId {
            let snapshots = (try? AyuHistoryManager.shared.fetchDeletedMessages(
                userId: self.userId,
                dialogId: dialogId,
                limit: 500
            )) ?? []
            self.messageRows = AyuDeletedArchiveBuilder.buildMessageRows(snapshots: snapshots)
            self.dialogRows = []
            self.navigationItem.rightBarButtonItem?.isEnabled = !self.messageRows.isEmpty
        } else {
            let dialogs = (try? AyuHistoryManager.shared.fetchAllDialogsWithDeletedMessages(
                userId: self.userId
            )) ?? []
            self.dialogRows = AyuDeletedArchiveBuilder.buildDialogRows(dialogs: dialogs)
            self.messageRows = []
            self.navigationItem.rightBarButtonItem?.isEnabled = !self.dialogRows.isEmpty
        }

        self.updateEmptyState()
        self.tableView.reloadData()
    }

    private func updateEmptyState() {
        let isEmpty = self.dialogId == nil ? self.dialogRows.isEmpty : self.messageRows.isEmpty
        if isEmpty {
            let label = UILabel()
            label.text = self.dialogId == nil
                ? AyuLocalization.string(.deletedArchiveEmpty)
                : AyuUIL10n.text(
                    en: "No deleted messages saved for this chat.",
                    zhHans: "此聊天暂无已保存的撤回消息。",
                    ru: "Для этого чата нет сохранённых удалённых сообщений."
                )
            label.textAlignment = .center
            label.numberOfLines = 0
            label.font = UIFont.preferredFont(forTextStyle: .subheadline)
            label.textColor = self.palette.secondaryTextColor
            self.tableView.backgroundView = label
        } else {
            self.tableView.backgroundView = nil
        }
    }

    @objc private func clearDialogTapped() {
        guard let dialogId = self.dialogId else {
            return
        }
        let alert = UIAlertController(
            title: AyuUIL10n.text(
                en: "Clear Deleted Messages?",
                zhHans: "清除此聊天的防撤回记录？",
                ru: "Очистить удалённые сообщения?"
            ),
            message: AyuUIL10n.text(
                en: "This removes all saved deleted messages and archived media for this chat.",
                zhHans: "此操作将移除当前聊天中所有已保存的撤回消息和归档媒体。",
                ru: "Все сохранённые удалённые сообщения и архивные медиа этого чата будут удалены."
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
                try AyuHistoryManager.shared.clearDeletedMessages(
                    userId: self.userId,
                    dialogId: dialogId,
                    includeMedia: true
                )
                self.reloadArchive()
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "Cleared Chat Archive",
                        zhHans: "已清除聊天归档",
                        ru: "Архив чата очищен"
                    ),
                    in: self,
                    palette: self.palette
                )
            } catch {
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "Failed to Clear Archive",
                        zhHans: "清除归档失败",
                        ru: "Не удалось очистить архив"
                    ),
                    in: self,
                    palette: self.palette
                )
            }
        })
        self.present(alert, animated: true)
    }

    @objc private func clearAllTapped() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.clearSavedHistoryConfirmTitle),
            message: AyuLocalization.string(.clearSavedHistoryConfirmMessage),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: Self.clearAllButtonTitle, style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            do {
                try AyuHistoryManager.shared.clearAllHistory(
                    userId: self.userId,
                    includeMedia: true
                )
                self.reloadArchive()
                AyuToastHelper.show(
                    message: AyuLocalization.string(.historyCleared),
                    in: self,
                    palette: self.palette
                )
            } catch {
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "Failed to Clear History",
                        zhHans: "清除历史记录失败",
                        ru: "Не удалось очистить историю"
                    ),
                    in: self,
                    palette: self.palette
                )
            }
        })
        self.present(alert, animated: true)
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        let count = self.dialogId == nil ? self.dialogRows.count : self.messageRows.count
        return count == 0 ? 0 : 2
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 1 {
            return 1
        }
        return self.dialogId == nil ? self.dialogRows.count : self.messageRows.count
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard section == 0 else {
            return nil
        }
        if self.dialogId == nil {
            return AyuUIL10n.format(
                en: "Chats with Saved Deleted Messages (%d)",
                zhHans: "包含防撤回记录的聊天（%d）",
                ru: "Чаты с удалёнными сообщениями (%d)",
                self.dialogRows.count
            )
        }
        return AyuUIL10n.format(
            en: "Saved Deleted Messages (%d)",
            zhHans: "已保存的撤回消息（%d）",
            ru: "Сохранённые удалённые сообщения (%d)",
            self.messageRows.count
        )
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 else {
            return nil
        }
        if self.dialogId == nil {
            return AyuUIL10n.text(
                en: "Select a chat to inspect its saved deleted messages. Swipe left to clear a chat.",
                zhHans: "选择一个聊天以查看已保存的撤回消息。向左滑动可清除该聊天记录。",
                ru: "Выберите чат для просмотра удалённых сообщений. Смахните влево, чтобы очистить чат."
            )
        }
        return AyuUIL10n.text(
            en: "Newest first. Tap any message to copy its text, or swipe left to remove it.",
            zhHans: "最新消息在前。点击任意消息可复制内容，向左滑动可删除。",
            ru: "Сначала новые. Нажмите на сообщение, чтобы скопировать текст, или смахните влево для удаления."
        )
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        if indexPath.section == 1 {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.clearActionCellIdentifier,
                for: indexPath
            )
            var content = cell.defaultContentConfiguration()
            content.text = self.dialogId == nil
                ? AyuLocalization.string(.clearSavedHistory)
                : AyuUIL10n.text(
                    en: "Clear Chat Deleted Messages",
                    zhHans: "清除此聊天的撤回记录",
                    ru: "Очистить удалённые этого чата"
                )
            content.textProperties.color = self.palette.destructiveColor
            content.textProperties.alignment = .center
            content.textProperties.font = UIFont.systemFont(ofSize: 16.0, weight: .semibold)
            cell.contentConfiguration = content
            cell.backgroundColor = self.palette.sectionBackgroundColor
            return cell
        }
        if self.dialogId == nil {
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.dialogCellIdentifier,
                for: indexPath
            ) as? AyuDeletedDialogCell else {
                return UITableViewCell()
            }
            cell.configure(row: self.dialogRows[indexPath.row], palette: self.palette)
            return cell
        } else {
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.messageCellIdentifier,
                for: indexPath
            ) as? AyuDeletedMessageCell else {
                return UITableViewCell()
            }
            cell.configure(row: self.messageRows[indexPath.row], palette: self.palette)
            return cell
        }
    }

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return indexPath.section == 0
    }

    public override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard indexPath.section == 0, editingStyle == .delete else {
            return
        }
        if let dialogId = self.dialogId {
            let row = self.messageRows[indexPath.row]
            try? AyuHistoryManager.shared.removeDeletedMessage(
                userId: self.userId,
                dialogId: dialogId,
                messageId: row.messageId
            )
            self.reloadArchive()
        } else {
            let row = self.dialogRows[indexPath.row]
            try? AyuHistoryManager.shared.clearDeletedMessages(
                userId: self.userId,
                dialogId: row.dialogId,
                includeMedia: true
            )
            self.reloadArchive()
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            if self.dialogId == nil {
                self.clearAllTapped()
            } else {
                self.clearDialogTapped()
            }
            return
        }
        if self.dialogId == nil {
            let dialog = self.dialogRows[indexPath.row]
            let detailVC = AyuDeletedMessagesViewController(
                userId: self.userId,
                dialogId: dialog.dialogId,
                peerTitle: dialog.title,
                palette: self.palette
            )
            if let nav = self.navigationController {
                nav.pushViewController(detailVC, animated: true)
            } else {
                let nav = UINavigationController(rootViewController: detailVC)
                nav.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                self.present(nav, animated: true)
            }
        } else {
            let message = self.messageRows[indexPath.row]
            AyuToastHelper.copyToClipboard(
                message.copyText,
                feedbackMessage: AyuLocalization.format(.copiedValue, "#\(message.messageId)"),
                in: self,
                palette: self.palette
            )
        }
    }
}

private final class AyuDeletedDialogCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let badgeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.accessoryType = .disclosureIndicator

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 1

        self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.subtitleLabel.font = UIFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
        self.subtitleLabel.numberOfLines = 1

        self.badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        self.badgeLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
        self.badgeLabel.textAlignment = .center
        self.badgeLabel.layer.cornerRadius = 10.0
        self.badgeLabel.layer.masksToBounds = true
        self.badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let textStack = UIStackView(arrangedSubviews: [self.titleLabel, self.subtitleLabel])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 3.0

        self.contentView.addSubview(textStack)
        self.contentView.addSubview(self.badgeLabel)

        NSLayoutConstraint.activate([
            textStack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            textStack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0),
            textStack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            textStack.trailingAnchor.constraint(equalTo: self.badgeLabel.leadingAnchor, constant: -10.0),

            self.badgeLabel.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.badgeLabel.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
            self.badgeLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 22.0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(row: AyuDeletedDialogRowPresentation, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = row.title
        self.titleLabel.textColor = palette.primaryTextColor
        self.subtitleLabel.text = row.subtitle
        self.subtitleLabel.textColor = palette.secondaryTextColor
        self.badgeLabel.text = "  \(row.countText)  "
        self.badgeLabel.textColor = palette.accentColor
        self.badgeLabel.backgroundColor = palette.accentColor.withAlphaComponent(0.14)
    }
}

private final class AyuDeletedMessageCell: UITableViewCell {
    private let authorLabel = UILabel()
    private let timestampLabel = UILabel()
    private let bodyLabel = UILabel()
    private let mediaBadgeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.authorLabel.translatesAutoresizingMaskIntoConstraints = false
        self.authorLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        self.authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        self.timestampLabel.translatesAutoresizingMaskIntoConstraints = false
        self.timestampLabel.font = UIFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
        self.timestampLabel.textAlignment = .right
        self.timestampLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        self.bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        self.bodyLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.bodyLabel.numberOfLines = 0

        self.mediaBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        self.mediaBadgeLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .medium)
        self.mediaBadgeLabel.numberOfLines = 1
        self.mediaBadgeLabel.layer.cornerRadius = 8.0
        self.mediaBadgeLabel.layer.masksToBounds = true

        let topRow = UIStackView(arrangedSubviews: [self.authorLabel, self.timestampLabel])
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topRow.axis = .horizontal
        topRow.alignment = .firstBaseline
        topRow.spacing = 8.0

        let stack = UIStackView(arrangedSubviews: [topRow, self.bodyLabel, self.mediaBadgeLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 6.0

        self.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 11.0),
            stack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -11.0),
            stack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(row: AyuDeletedMessageRowPresentation, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.authorLabel.text = "\(row.authorTitle)  #\(row.messageId)"
        self.authorLabel.textColor = palette.accentColor
        self.timestampLabel.text = row.timestampText
        self.timestampLabel.textColor = palette.secondaryTextColor
        self.bodyLabel.text = row.bodyText
        self.bodyLabel.textColor = palette.primaryTextColor

        if let badge = row.mediaBadgeText {
            self.mediaBadgeLabel.isHidden = false
            self.mediaBadgeLabel.text = "  \(badge)  "
            self.mediaBadgeLabel.textColor = palette.accentColor
            self.mediaBadgeLabel.backgroundColor = palette.accentColor.withAlphaComponent(0.12)
        } else {
            self.mediaBadgeLabel.isHidden = true
            self.mediaBadgeLabel.text = nil
        }
    }
}
#endif
