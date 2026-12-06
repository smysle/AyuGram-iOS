#if canImport(UIKit)
import AyuSettings
import Foundation
import UIKit

/// Nagram-inspired Tap-to-Copy Message Details inspector sheet.
public final class AyuMessageDetailsViewController: UITableViewController, AyuThemeableViewController {
    private static let cellReuseIdentifier = "AyuMessageDetailCell"
    private static let copyAllCellReuseIdentifier = "AyuMessageDetailCopyAllCell"

    private let payload: AyuMessageDetailsPayload
    private var sections: [AyuMessageDetailSection]
    private var palette: AyuThemePalette
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(
        payload: AyuMessageDetailsPayload,
        palette: AyuThemePalette = AyuThemePalette()
    ) {
        self.payload = payload
        self.sections = AyuMessageDetailsBuilder.buildSections(from: payload)
        self.palette = palette
        super.init(style: .insetGrouped)
        self.title = AyuLocalization.string(.messageDetailsTitle)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.localizationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.tableView.register(AyuDetailValueCell.self, forCellReuseIdentifier: Self.cellReuseIdentifier)
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.copyAllCellReuseIdentifier)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 56.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: Self.copyAllButtonTitle,
            style: .plain,
            target: self,
            action: #selector(self.copyAllTapped)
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

    public func reloadLocalization() {
        self.title = AyuLocalization.string(.messageDetailsTitle)
        self.navigationItem.rightBarButtonItem?.title = Self.copyAllButtonTitle
        self.sections = AyuMessageDetailsBuilder.buildSections(from: self.payload)
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private static var copyAllButtonTitle: String {
        return AyuUIL10n.text(en: "Copy All", zhHans: "全部复制", ru: "Копировать всё")
    }

    @objc private func copyAllTapped() {
        let allText = AyuMessageDetailsBuilder.buildCopyAllText(from: self.payload)
        AyuToastHelper.copyToClipboard(
            allText,
            feedbackMessage: AyuLocalization.format(
                .copiedValue,
                AyuLocalization.string(.messageDetailsTitle)
            ),
            in: self,
            palette: self.palette
        )
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        return self.sections.count + 1
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == self.sections.count {
            return 1
        }
        return self.sections[section].rows.count
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == self.sections.count {
            return nil
        }
        return self.sections[section].title
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == self.sections.count {
            return AyuUIL10n.text(
                en: "Tap any detail row above to copy its value, or tap Copy All.",
                zhHans: "点击上方任意详情行即可复制对应值，或点击“全部复制”。",
                ru: "Нажмите на любую строку выше, чтобы скопировать значение, или выберите «Копировать всё»."
            )
        }
        return nil
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        if indexPath.section == self.sections.count {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.copyAllCellReuseIdentifier,
                for: indexPath
            )
            var content = cell.defaultContentConfiguration()
            content.text = AyuUIL10n.text(
                en: "Copy All Details",
                zhHans: "复制全部详情",
                ru: "Копировать все детали"
            )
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
        ) as? AyuDetailValueCell else {
            return UITableViewCell()
        }
        let row = self.sections[indexPath.section].rows[indexPath.row]
        cell.configure(
            title: row.title,
            value: row.value,
            isMonospaced: row.isMonospaced,
            palette: self.palette
        )
        return cell
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == self.sections.count {
            self.copyAllTapped()
            return
        }
        let row = self.sections[indexPath.section].rows[indexPath.row]
        AyuToastHelper.copyToClipboard(
            row.copyValue,
            feedbackMessage: AyuLocalization.format(.copiedValue, row.title),
            in: self,
            palette: self.palette
        )
    }
}

private final class AyuDetailValueCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private let copyIconView = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        self.titleLabel.numberOfLines = 1

        self.valueLabel.translatesAutoresizingMaskIntoConstraints = false
        self.valueLabel.numberOfLines = 0

        self.copyIconView.translatesAutoresizingMaskIntoConstraints = false
        self.copyIconView.image = UIImage(systemName: "doc.on.doc")
        self.copyIconView.contentMode = .scaleAspectFit
        self.copyIconView.setContentHuggingPriority(.required, for: .horizontal)
        self.copyIconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let textStack = UIStackView(arrangedSubviews: [self.titleLabel, self.valueLabel])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 3.0

        self.contentView.addSubview(textStack)
        self.contentView.addSubview(self.copyIconView)

        NSLayoutConstraint.activate([
            textStack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            textStack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0),
            textStack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            textStack.trailingAnchor.constraint(equalTo: self.copyIconView.leadingAnchor, constant: -12.0),

            self.copyIconView.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.copyIconView.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
            self.copyIconView.widthAnchor.constraint(equalToConstant: 16.0),
            self.copyIconView.heightAnchor.constraint(equalToConstant: 16.0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, value: String, isMonospaced: Bool, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = title
        self.titleLabel.textColor = palette.secondaryTextColor
        self.valueLabel.text = value
        self.valueLabel.textColor = palette.primaryTextColor
        if isMonospaced {
            self.valueLabel.font = UIFont.monospacedSystemFont(ofSize: 15.0, weight: .regular)
        } else {
            self.valueLabel.font = UIFont.preferredFont(forTextStyle: .body)
        }
        self.copyIconView.tintColor = palette.secondaryTextColor.withAlphaComponent(0.65)
    }
}
#endif
