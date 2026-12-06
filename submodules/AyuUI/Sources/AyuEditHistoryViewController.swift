#if canImport(UIKit)
import AyuCore
import Foundation
import UIKit

/// Chronological Edit History viewer displaying saved revisions from `AyuHistoryManager`
/// followed by the current live message text.
public final class AyuEditHistoryViewController: UITableViewController, AyuThemeableViewController {
    private static let cellReuseIdentifier = "AyuEditRevisionCell"
    private static let copyAllCellIdentifier = "AyuEditCopyAllCell"

    private let userId: Int64
    private let dialogId: Int64
    private let messageId: Int64
    private let currentText: String?
    private let currentEditDate: Int64?
    private var palette: AyuThemePalette
    private var rows: [AyuEditRevisionRowPresentation] = []
    private nonisolated(unsafe) var historyObserver: NSObjectProtocol?

    public init(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        currentText: String?,
        currentEditDate: Int64?,
        palette: AyuThemePalette = AyuThemePalette()
    ) {
        self.userId = userId
        self.dialogId = dialogId
        self.messageId = messageId
        self.currentText = currentText
        self.currentEditDate = currentEditDate
        self.palette = palette
        super.init(style: .insetGrouped)
        self.title = "Edit History"
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.historyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(AyuEditRevisionCell.self, forCellReuseIdentifier: Self.cellReuseIdentifier)
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.copyAllCellIdentifier)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 76.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Copy All",
            style: .plain,
            target: self,
            action: #selector(self.copyAllTapped)
        )

        self.historyObserver = NotificationCenter.default.addObserver(
            forName: AyuHistoryManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadRevisions()
            }
        }

        self.applyThemePalette(self.palette)
        self.reloadRevisions()
    }

    public func applyThemePalette(_ palette: AyuThemePalette) {
        self.palette = palette
        self.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
        self.view.backgroundColor = palette.backgroundColor
        self.tableView.backgroundColor = palette.backgroundColor
        self.tableView.separatorColor = palette.separatorColor
        self.navigationItem.rightBarButtonItem?.tintColor = palette.accentColor
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private func reloadRevisions() {
        let fetched = (try? AyuHistoryManager.shared.fetchEditedMessages(
            userId: self.userId,
            dialogId: self.dialogId,
            messageId: self.messageId
        )) ?? []
        self.rows = AyuEditHistoryBuilder.buildRows(
            revisions: fetched,
            currentText: self.currentText,
            currentEditDate: self.currentEditDate
        )
        self.navigationItem.rightBarButtonItem?.isEnabled = !self.rows.isEmpty
        self.updateEmptyState()
        self.tableView.reloadData()
    }

    private func updateEmptyState() {
        if self.rows.isEmpty {
            let label = UILabel()
            label.text = "No edit revisions saved for this message."
            label.textAlignment = .center
            label.numberOfLines = 0
            label.font = UIFont.preferredFont(forTextStyle: .subheadline)
            label.textColor = self.palette.secondaryTextColor
            self.tableView.backgroundView = label
        } else {
            self.tableView.backgroundView = nil
        }
    }

    @objc private func copyAllTapped() {
        guard !self.rows.isEmpty else {
            return
        }
        let text = AyuEditHistoryBuilder.buildCopyAllText(messageId: self.messageId, rows: self.rows)
        AyuToastHelper.copyToClipboard(
            text,
            feedbackMessage: "Copied Edit History",
            in: self,
            palette: self.palette
        )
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
        return "Message #\(self.messageId) (\(self.rows.count) \(self.rows.count == 1 ? "version" : "versions"))"
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 else {
            return nil
        }
        return "Chronological order (oldest first). Tap any revision to copy its text."
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        if indexPath.section == 1 {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.copyAllCellIdentifier,
                for: indexPath
            )
            var content = cell.defaultContentConfiguration()
            content.text = "Copy All Revisions"
            content.textProperties.color = self.palette.accentColor
            content.textProperties.alignment = .center
            content.textProperties.font = UIFont.systemFont(ofSize: 16.0, weight: .semibold)
            cell.contentConfiguration = content
            cell.backgroundColor = self.palette.sectionBackgroundColor
            return cell
        }
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: Self.cellReuseIdentifier,
            for: indexPath
        ) as? AyuEditRevisionCell else {
            return UITableViewCell()
        }
        let row = self.rows[indexPath.row]
        cell.configure(row: row, palette: self.palette)
        return cell
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            self.copyAllTapped()
            return
        }
        let row = self.rows[indexPath.row]
        AyuToastHelper.copyToClipboard(
            row.bodyText,
            feedbackMessage: "Copied \(row.title)",
            in: self,
            palette: self.palette
        )
    }
}

private final class AyuEditRevisionCell: UITableViewCell {
    private let headerLabel = UILabel()
    private let timestampLabel = UILabel()
    private let bodyLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.headerLabel.translatesAutoresizingMaskIntoConstraints = false
        self.headerLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        self.headerLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        self.timestampLabel.translatesAutoresizingMaskIntoConstraints = false
        self.timestampLabel.font = UIFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
        self.timestampLabel.textAlignment = .right

        self.bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        self.bodyLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.bodyLabel.numberOfLines = 0

        let topRow = UIStackView(arrangedSubviews: [self.headerLabel, self.timestampLabel])
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topRow.axis = .horizontal
        topRow.alignment = .firstBaseline
        topRow.spacing = 8.0

        let stack = UIStackView(arrangedSubviews: [topRow, self.bodyLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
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

    func configure(row: AyuEditRevisionRowPresentation, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.headerLabel.text = row.title
        self.headerLabel.textColor = row.isCurrent ? palette.accentColor : palette.secondaryTextColor
        self.timestampLabel.text = row.timestampText
        self.timestampLabel.textColor = palette.secondaryTextColor
        self.bodyLabel.text = row.bodyText
        self.bodyLabel.textColor = palette.primaryTextColor
    }
}
#endif
