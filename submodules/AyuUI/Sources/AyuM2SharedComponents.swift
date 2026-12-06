#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

// MARK: - Presentation & Popover Helpers

@MainActor
internal enum AyuM2PresentationHelper {
    static func pushOrPresent(
        _ destination: UIViewController,
        from host: UIViewController,
        palette: AyuThemePalette
    ) {
        if let nav = host.navigationController {
            nav.pushViewController(destination, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: destination)
            nav.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
            host.present(nav, animated: true)
        }
    }

    static func configurePopover(
        for controller: UIViewController,
        in host: UIViewController,
        tableView: UITableView? = nil,
        sourceIndexPath: IndexPath? = nil
    ) {
        guard let popover = controller.popoverPresentationController else {
            return
        }
        if let tableView = tableView,
           let sourceIndexPath = sourceIndexPath,
           let cell = tableView.cellForRow(at: sourceIndexPath) {
            popover.sourceView = cell
            popover.sourceRect = cell.bounds
        } else {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(
                x: host.view.bounds.midX,
                y: host.view.bounds.midY,
                width: 1.0,
                height: 1.0
            )
        }
    }

    static func installModalCloseButtonIfNeeded(
        on controller: UIViewController,
        palette: AyuThemePalette,
        action: Selector
    ) {
        if controller.presentingViewController != nil,
           controller.navigationController?.viewControllers.first === controller,
           controller.navigationItem.leftBarButtonItem == nil {
            let closeItem = UIBarButtonItem(
                barButtonSystemItem: .close,
                target: controller,
                action: action
            )
            closeItem.tintColor = palette.accentColor
            controller.navigationItem.leftBarButtonItem = closeItem
        }
    }
}

// MARK: - Shared Filters Backup Presenter (v2 JSON)

@MainActor
internal enum AyuM2FiltersBackupPresenter {
    static let defaultFilename = "ayu_filters_backup.json"

    static func exportFiltersBackup(
        from host: UIViewController,
        tableView: UITableView?,
        sourceIndexPath: IndexPath?,
        palette: AyuThemePalette
    ) {
        do {
            let data = try AyuFilterManager.shared.exportBackupJSON(prettyPrinted: true)
            guard let jsonString = String(data: data, encoding: .utf8) else {
                AyuToastHelper.show(message: "Filter Backup Encoding Failed", in: host, palette: palette)
                return
            }

            UIPasteboard.general.string = jsonString
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()

            var activityItems: [Any] = [jsonString]
            let tempFileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(Self.defaultFilename, isDirectory: false)
            if (try? data.write(to: tempFileURL, options: .atomic)) != nil {
                activityItems = [tempFileURL]
            }

            let activityVC = UIActivityViewController(
                activityItems: activityItems,
                applicationActivities: nil
            )
            AyuM2PresentationHelper.configurePopover(
                for: activityVC,
                in: host,
                tableView: tableView,
                sourceIndexPath: sourceIndexPath
            )
            host.present(activityVC, animated: true)
            AyuToastHelper.show(message: "Filters Backup Copied to Clipboard", in: host, palette: palette)
        } catch {
            AyuToastHelper.show(message: "Failed to Export Filters Backup", in: host, palette: palette)
        }
    }

    static func presentImportFiltersBackupAlert(
        from host: UIViewController,
        palette: AyuThemePalette,
        onImported: (() -> Void)? = nil
    ) {
        let alert = UIAlertController(
            title: "Import Filters Backup",
            message: "Paste a v2 AyuGram filters JSON backup below or import directly from clipboard.",
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.placeholder = "{\"version\": 2, \"filters\": [ ... ]}"
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Merge from Clipboard", style: .default) { [weak host] _ in
            guard let host = host else {
                return
            }
            let pasted = UIPasteboard.general.string ?? ""
            Self.applyImportedFilters(
                jsonString: pasted,
                replaceExisting: false,
                host: host,
                palette: palette,
                onImported: onImported
            )
        })
        alert.addAction(UIAlertAction(title: "Replace from Clipboard", style: .destructive) { [weak host] _ in
            guard let host = host else {
                return
            }
            let pasted = UIPasteboard.general.string ?? ""
            Self.applyImportedFilters(
                jsonString: pasted,
                replaceExisting: true,
                host: host,
                palette: palette,
                onImported: onImported
            )
        })
        alert.addAction(UIAlertAction(title: "Merge Pasted Text", style: .default) { [weak host, weak alert] _ in
            guard let host = host else {
                return
            }
            let text = alert?.textFields?.first?.text ?? ""
            Self.applyImportedFilters(
                jsonString: text,
                replaceExisting: false,
                host: host,
                palette: palette,
                onImported: onImported
            )
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        host.present(alert, animated: true)
    }

    private static func applyImportedFilters(
        jsonString: String,
        replaceExisting: Bool,
        host: UIViewController,
        palette: AyuThemePalette,
        onImported: (() -> Void)?
    ) {
        let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            AyuToastHelper.show(message: "Filters JSON is empty", in: host, palette: palette)
            return
        }

        do {
            let backup = try AyuFilterManager.shared.importBackupJSON(
                trimmed,
                replaceExisting: replaceExisting
            )
            let count = backup.filters.count
            let label = count == 1 ? "1 filter" : "\(count) filters"
            let verb = replaceExisting ? "Replaced with" : "Imported"
            AyuToastHelper.show(message: "\(verb) \(label)", in: host, palette: palette)
            onImported?()
        } catch let backupError as AyuFilterBackupError {
            let reason: String
            switch backupError {
            case .invalidJSON:
                reason = "The provided text is not valid JSON."
            case .rootNotObject:
                reason = "Backup JSON root must be an object."
            case let .unsupportedVersion(version):
                reason = "Unsupported filter backup version \(version) (expected 1 or 2)."
            case .missingVersion:
                reason = "Missing required \"version\" field in filter backup."
            case let .invalidField(field):
                reason = "Invalid field \"\(field)\" in filter backup."
            case .encodingFailed:
                reason = "Failed to encode filter backup."
            }
            let errorAlert = UIAlertController(
                title: "Filter Import Failed",
                message: reason,
                preferredStyle: .alert
            )
            errorAlert.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
            errorAlert.addAction(UIAlertAction(title: "OK", style: .default))
            host.present(errorAlert, animated: true)
        } catch {
            let errorAlert = UIAlertController(
                title: "Filter Import Failed",
                message: "Could not apply imported filters backup.",
                preferredStyle: .alert
            )
            errorAlert.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
            errorAlert.addAction(UIAlertAction(title: "OK", style: .default))
            host.present(errorAlert, animated: true)
        }
    }
}

// MARK: - Reusable Table Cells

internal final class AyuM2ToggleCell: UITableViewCell {
    static let reuseIdentifier = "AyuM2ToggleCell"

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let toggleSwitch = UISwitch()
    private var onToggle: ((Bool) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.selectionStyle = .none

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 0

        self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.subtitleLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        self.subtitleLabel.numberOfLines = 0

        self.toggleSwitch.translatesAutoresizingMaskIntoConstraints = false
        self.toggleSwitch.addTarget(self, action: #selector(self.switchChanged), for: .valueChanged)
        self.toggleSwitch.setContentHuggingPriority(.required, for: .horizontal)
        self.toggleSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)

        let textStack = UIStackView(arrangedSubviews: [self.titleLabel, self.subtitleLabel])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2.0

        self.contentView.addSubview(textStack)
        self.contentView.addSubview(self.toggleSwitch)

        NSLayoutConstraint.activate([
            textStack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            textStack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0),
            textStack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            textStack.trailingAnchor.constraint(equalTo: self.toggleSwitch.leadingAnchor, constant: -12.0),

            self.toggleSwitch.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.toggleSwitch.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        subtitle: String?,
        isOn: Bool,
        isMonospacedTitle: Bool = false,
        isDimmed: Bool = false,
        palette: AyuThemePalette,
        onToggle: @escaping (Bool) -> Void
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = title
        self.titleLabel.font = isMonospacedTitle
            ? UIFont.monospacedSystemFont(ofSize: 15.0, weight: .medium)
            : UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.textColor = isDimmed ? palette.secondaryTextColor : palette.primaryTextColor

        if let subtitle = subtitle, !subtitle.isEmpty {
            self.subtitleLabel.isHidden = false
            self.subtitleLabel.text = subtitle
            self.subtitleLabel.textColor = palette.secondaryTextColor
        } else {
            self.subtitleLabel.isHidden = true
            self.subtitleLabel.text = nil
        }

        self.toggleSwitch.onTintColor = palette.accentColor
        self.toggleSwitch.isOn = isOn
        self.onToggle = onToggle
    }

    @objc private func switchChanged() {
        self.onToggle?(self.toggleSwitch.isOn)
    }
}

internal final class AyuM2ValueCell: UITableViewCell {
    static let reuseIdentifier = "AyuM2ValueCell"

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let valueLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 0

        self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.subtitleLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        self.subtitleLabel.numberOfLines = 0

        self.valueLabel.translatesAutoresizingMaskIntoConstraints = false
        self.valueLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.valueLabel.textAlignment = .right
        self.valueLabel.numberOfLines = 1
        self.valueLabel.lineBreakMode = .byTruncatingMiddle
        self.valueLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        self.valueLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let leftStack = UIStackView(arrangedSubviews: [self.titleLabel, self.subtitleLabel])
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftStack.axis = .vertical
        leftStack.spacing = 2.0

        self.contentView.addSubview(leftStack)
        self.contentView.addSubview(self.valueLabel)

        NSLayoutConstraint.activate([
            leftStack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 11.0),
            leftStack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -11.0),
            leftStack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: self.valueLabel.leadingAnchor, constant: -10.0),

            self.valueLabel.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.valueLabel.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
            self.valueLabel.widthAnchor.constraint(lessThanOrEqualTo: self.contentView.widthAnchor, multiplier: 0.52),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        subtitle: String? = nil,
        value: String,
        valueColor: UIColor? = nil,
        showsDisclosure: Bool,
        palette: AyuThemePalette
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.accessoryType = showsDisclosure ? .disclosureIndicator : .none
        self.titleLabel.text = title
        self.titleLabel.textColor = palette.primaryTextColor

        if let subtitle = subtitle, !subtitle.isEmpty {
            self.subtitleLabel.isHidden = false
            self.subtitleLabel.text = subtitle
            self.subtitleLabel.textColor = palette.secondaryTextColor
        } else {
            self.subtitleLabel.isHidden = true
            self.subtitleLabel.text = nil
        }

        self.valueLabel.text = value
        self.valueLabel.textColor = valueColor ?? palette.secondaryTextColor
    }
}

internal final class AyuM2ActionCell: UITableViewCell {
    static let reuseIdentifier = "AyuM2ActionCell"

    private let titleLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 0

        self.spinner.translatesAutoresizingMaskIntoConstraints = false
        self.spinner.hidesWhenStopped = true

        self.contentView.addSubview(self.titleLabel)
        self.contentView.addSubview(self.spinner)

        NSLayoutConstraint.activate([
            self.titleLabel.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 12.0),
            self.titleLabel.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -12.0),
            self.titleLabel.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            self.titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: self.spinner.leadingAnchor, constant: -8.0),

            self.spinner.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.spinner.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        isDestructive: Bool,
        isLoading: Bool = false,
        isEnabled: Bool = true,
        palette: AyuThemePalette
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = title
        if !isEnabled {
            self.titleLabel.textColor = palette.secondaryTextColor
        } else {
            self.titleLabel.textColor = isDestructive ? palette.destructiveColor : palette.accentColor
        }
        self.selectionStyle = isEnabled ? .default : .none
        self.spinner.color = palette.secondaryTextColor
        if isLoading {
            self.spinner.startAnimating()
        } else {
            self.spinner.stopAnimating()
        }
    }
}

internal final class AyuM2TextFieldCell: UITableViewCell {
    static let reuseIdentifier = "AyuM2TextFieldCell"

    let textField = UITextField()
    private var onTextChanged: ((String) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.selectionStyle = .none

        self.textField.translatesAutoresizingMaskIntoConstraints = false
        self.textField.clearButtonMode = .whileEditing
        self.textField.autocorrectionType = .no
        self.textField.autocapitalizationType = .none
        self.textField.spellCheckingType = .no
        self.textField.addTarget(self, action: #selector(self.editingChanged), for: .editingChanged)

        self.contentView.addSubview(self.textField)

        NSLayoutConstraint.activate([
            self.textField.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            self.textField.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0),
            self.textField.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            self.textField.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
            self.textField.heightAnchor.constraint(greaterThanOrEqualToConstant: 28.0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        text: String,
        placeholder: String,
        isMonospaced: Bool,
        palette: AyuThemePalette,
        onTextChanged: @escaping (String) -> Void
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
        if self.textField.text != text {
            self.textField.text = text
        }
        self.textField.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: palette.secondaryTextColor]
        )
        self.textField.textColor = palette.primaryTextColor
        self.textField.tintColor = palette.accentColor
        self.textField.font = isMonospaced
            ? UIFont.monospacedSystemFont(ofSize: 15.0, weight: .regular)
            : UIFont.preferredFont(forTextStyle: .body)
        self.onTextChanged = onTextChanged
    }

    @objc private func editingChanged() {
        self.onTextChanged?(self.textField.text ?? "")
    }
}

// MARK: - Multiline Raw Text Editor

internal final class AyuM2RawTextEditorViewController: UIViewController, AyuThemeableViewController {
    private let headerText: String
    private let initialText: String
    private let defaultText: String?
    private let isMonospaced: Bool
    private let validator: ((String) -> String?)?
    private let onSave: (String) -> Void
    private var palette: AyuThemePalette

    private let headerLabel = UILabel()
    private let errorLabel = UILabel()
    private let textView = UITextView()

    init(
        title: String,
        headerText: String,
        initialText: String,
        defaultText: String? = nil,
        isMonospaced: Bool = true,
        palette: AyuThemePalette,
        validator: ((String) -> String?)? = nil,
        onSave: @escaping (String) -> Void
    ) {
        self.headerText = headerText
        self.initialText = initialText
        self.defaultText = defaultText
        self.isMonospaced = isMonospaced
        self.palette = palette
        self.validator = validator
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel,
            target: self,
            action: #selector(self.cancelTapped)
        )

        var rightItems: [UIBarButtonItem] = [
            UIBarButtonItem(
                barButtonSystemItem: .save,
                target: self,
                action: #selector(self.saveTapped)
            ),
        ]
        if self.defaultText != nil {
            rightItems.append(
                UIBarButtonItem(
                    title: "Default",
                    style: .plain,
                    target: self,
                    action: #selector(self.resetDefaultTapped)
                )
            )
        }
        self.navigationItem.rightBarButtonItems = rightItems

        self.headerLabel.translatesAutoresizingMaskIntoConstraints = false
        self.headerLabel.text = self.headerText
        self.headerLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        self.headerLabel.numberOfLines = 0

        self.errorLabel.translatesAutoresizingMaskIntoConstraints = false
        self.errorLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        self.errorLabel.numberOfLines = 0
        self.errorLabel.isHidden = true

        self.textView.translatesAutoresizingMaskIntoConstraints = false
        self.textView.text = self.initialText
        self.textView.font = self.isMonospaced
            ? UIFont.monospacedSystemFont(ofSize: 14.0, weight: .regular)
            : UIFont.preferredFont(forTextStyle: .body)
        self.textView.autocorrectionType = .no
        self.textView.autocapitalizationType = .none
        self.textView.smartQuotesType = .no
        self.textView.smartDashesType = .no
        self.textView.layer.cornerRadius = 12.0
        self.textView.layer.masksToBounds = true
        self.textView.textContainerInset = UIEdgeInsets(top: 12.0, left: 10.0, bottom: 12.0, right: 10.0)

        let stack = UIStackView(arrangedSubviews: [self.headerLabel, self.errorLabel, self.textView])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 10.0

        self.view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor, constant: 14.0),
            stack.leadingAnchor.constraint(equalTo: self.view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: self.view.layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: self.view.keyboardLayoutGuide.topAnchor, constant: -14.0),
        ])

        self.applyThemePalette(self.palette)
    }

    func applyThemePalette(_ palette: AyuThemePalette) {
        self.palette = palette
        self.overrideUserInterfaceStyle = palette.overrideUserInterfaceStyle
        self.view.backgroundColor = palette.backgroundColor
        self.headerLabel.textColor = palette.secondaryTextColor
        self.errorLabel.textColor = palette.destructiveColor
        self.textView.backgroundColor = palette.sectionBackgroundColor
        self.textView.textColor = palette.primaryTextColor
        self.textView.tintColor = palette.accentColor
        self.navigationItem.leftBarButtonItem?.tintColor = palette.accentColor
        self.navigationItem.rightBarButtonItems?.forEach { $0.tintColor = palette.accentColor }
    }

    @objc private func cancelTapped() {
        self.dismiss(animated: true)
    }

    @objc private func resetDefaultTapped() {
        if let defaultText = self.defaultText {
            self.textView.text = defaultText
            self.errorLabel.isHidden = true
            self.errorLabel.text = nil
        }
    }

    @objc private func saveTapped() {
        let currentText = self.textView.text ?? ""
        if let validator = self.validator, let errorMessage = validator(currentText) {
            self.errorLabel.text = errorMessage
            self.errorLabel.isHidden = false
            return
        }
        self.errorLabel.isHidden = true
        self.onSave(currentText)
        self.dismiss(animated: true)
    }
}
#endif
