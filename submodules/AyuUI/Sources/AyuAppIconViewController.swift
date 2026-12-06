#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

/// Native `.insetGrouped` App Icon picker displaying the default app icon and AyuGram's 6
/// custom alternate icons (`AyuDefault`, `AyuDark`, `AyuMonochrome`, `AyuSunset`, `AyuAurora`,
/// `AyuMinimal`) with crisp 40×40 preview thumbnails and graceful LiveContainer / unentitled
/// sideload handling.
public final class AyuAppIconViewController: UITableViewController, AyuThemeableViewController {
    private static let iconCellIdentifier = "AyuAppIconCell"

    private var palette: AyuThemePalette
    private let currentAlternateIconName: (() -> String?)?
    private let onSelectIcon: ((String?, @escaping (Bool) -> Void) -> Void)?
    private let supportsAlternateIcons: () -> Bool

    private let icons: [AyuAppIconDescriptor] = AyuAppIconCatalog.allIcons
    private var thumbnailCache: [String: UIImage] = [:]
    private var isApplyingIcon: Bool = false

    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(
        palette: AyuThemePalette = AyuThemePalette(),
        currentAlternateIconName: (() -> String?)? = nil,
        onSelectIcon: ((String?, @escaping (Bool) -> Void) -> Void)? = nil,
        supportsAlternateIcons: (() -> Bool)? = nil
    ) {
        self.palette = palette
        self.currentAlternateIconName = currentAlternateIconName
        self.onSelectIcon = onSelectIcon
        self.supportsAlternateIcons = supportsAlternateIcons ?? { UIApplication.shared.supportsAlternateIcons }
        super.init(style: .insetGrouped)
        self.title = AyuLocalization.string(.appIconTitle)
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

        self.tableView.register(AyuAppIconCell.self, forCellReuseIdentifier: Self.iconCellIdentifier)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 60.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded else {
                    return
                }
                self.tableView.reloadData()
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
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AyuM2PresentationHelper.installModalCloseButtonIfNeeded(
            on: self,
            palette: self.palette,
            action: #selector(self.dismissModalTapped)
        )
        self.reloadLocalization()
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

    public func reloadLocalization() {
        self.title = AyuLocalization.string(.appIconTitle)
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    // MARK: - Active Icon Resolution

    private var activeIconId: String? {
        let rawAlternateName: String?
        if let provider = self.currentAlternateIconName {
            rawAlternateName = provider()
        } else if self.supportsAlternateIcons() {
            rawAlternateName = UIApplication.shared.alternateIconName
        } else {
            return AyuAppIconCatalog.allIcons[0].id
        }

        guard let rawAlternateName else {
            return AyuAppIconCatalog.allIcons[0].id
        }
        let trimmed = rawAlternateName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return AyuAppIconCatalog.allIcons[0].id
        }
        if let exact = AyuAppIconCatalog.allIcons.first(where: { descriptor in
            guard let altName = descriptor.alternateIconName else {
                return false
            }
            return altName.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return exact.id
        }
        // A non-Ayu built-in Telegram alternate icon is currently active: do not falsely
        // check "Default", so tapping "Default" will invoke setAlternateIconName(nil).
        return nil
    }

    // MARK: - Icon Thumbnail Rendering

    private func previewImage(for descriptor: AyuAppIconDescriptor) -> UIImage {
        if let cached = self.thumbnailCache[descriptor.id] {
            return cached
        }

        if let altName = descriptor.alternateIconName,
           let bundleImage = UIImage(named: altName, in: .main, compatibleWith: nil) {
            self.thumbnailCache[descriptor.id] = bundleImage
            return bundleImage
        }

        let rendered = Self.renderFallbackSwatch(for: descriptor)
        self.thumbnailCache[descriptor.id] = rendered
        return rendered
    }

    private static func renderFallbackSwatch(for descriptor: AyuAppIconDescriptor) -> UIImage {
        let size = CGSize(width: 40.0, height: 40.0)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { rendererContext in
            let cgContext = rendererContext.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let clipPath = UIBezierPath(roundedRect: rect, cornerRadius: 9.0)
            clipPath.addClip()

            let topColor = AyuThemePalette.color(hex: descriptor.topColorHex)
            let bottomColor = AyuThemePalette.color(hex: descriptor.bottomColorHex)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                cgContext.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0.0, y: 0.0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            } else {
                topColor.setFill()
                cgContext.fill(rect)
            }

            // Subtle radial sheen in upper-left corner for icon depth
            cgContext.saveGState()
            let sheenColor = UIColor.white.withAlphaComponent(0.14)
            sheenColor.setFill()
            UIBezierPath(ovalIn: CGRect(x: -6.0, y: -12.0, width: 32.0, height: 24.0)).fill()
            cgContext.restoreGState()

            // Crisp geometric emblem
            let glyphColor = AyuThemePalette.color(hex: descriptor.glyphColorHex)
            glyphColor.setFill()
            glyphColor.setStroke()

            if descriptor.alternateIconName == nil {
                // Classic Telegram paper-plane geometric silhouette
                let plane = UIBezierPath()
                plane.move(to: CGPoint(x: 30.5, y: 11.0))
                plane.addLine(to: CGPoint(x: 9.0, y: 19.3))
                plane.addLine(to: CGPoint(x: 16.2, y: 21.8))
                plane.addLine(to: CGPoint(x: 26.8, y: 14.8))
                plane.addLine(to: CGPoint(x: 19.0, y: 23.4))
                plane.addLine(to: CGPoint(x: 26.2, y: 29.0))
                plane.close()
                plane.fill()
            } else {
                // Stylized AyuGram geometric "A" crest + chevron accent
                let crest = UIBezierPath()
                crest.move(to: CGPoint(x: 20.0, y: 9.5))
                crest.addLine(to: CGPoint(x: 30.5, y: 29.5))
                crest.addLine(to: CGPoint(x: 25.4, y: 29.5))
                crest.addLine(to: CGPoint(x: 20.0, y: 18.6))
                crest.addLine(to: CGPoint(x: 14.6, y: 29.5))
                crest.addLine(to: CGPoint(x: 9.5, y: 29.5))
                crest.close()
                crest.fill()

                let diamond = UIBezierPath()
                diamond.move(to: CGPoint(x: 20.0, y: 22.8))
                diamond.addLine(to: CGPoint(x: 23.0, y: 26.8))
                diamond.addLine(to: CGPoint(x: 20.0, y: 30.2))
                diamond.addLine(to: CGPoint(x: 17.0, y: 26.8))
                diamond.close()
                glyphColor.withAlphaComponent(0.75).setFill()
                diamond.fill()
            }
        }
    }

    // MARK: - Selection Flow

    private func selectIcon(_ descriptor: AyuAppIconDescriptor) {
        guard !self.isApplyingIcon else {
            return
        }

        if self.activeIconId == descriptor.id {
            if AyuSettingsManager.shared.currentConfiguration.appIcon != descriptor.id {
                try? AyuSettingsManager.shared.update { config in
                    config.appIcon = descriptor.id
                }
            }
            return
        }

        guard self.supportsAlternateIcons() else {
            self.presentUnsupportedAlert()
            return
        }

        if let onSelectIcon = self.onSelectIcon {
            self.isApplyingIcon = true
            onSelectIcon(descriptor.alternateIconName) { [weak self] success in
                Task { @MainActor [weak self] in
                    self?.completeIconChange(
                        descriptor: descriptor,
                        success: success,
                        failureDetail: nil
                    )
                }
            }
            return
        }

        self.isApplyingIcon = true
        UIApplication.shared.setAlternateIconName(descriptor.alternateIconName) { [weak self] error in
            let succeeded = (error == nil)
            let detail = error?.localizedDescription
            Task { @MainActor [weak self] in
                self?.completeIconChange(
                    descriptor: descriptor,
                    success: succeeded,
                    failureDetail: detail
                )
            }
        }
    }

    private func completeIconChange(
        descriptor: AyuAppIconDescriptor,
        success: Bool,
        failureDetail: String?
    ) {
        self.isApplyingIcon = false
        if success {
            do {
                try AyuSettingsManager.shared.update { config in
                    config.appIcon = descriptor.id
                }
            } catch {
                AyuToastHelper.show(
                    message: AyuLocalization.string(.couldNotSaveSetting),
                    in: self,
                    palette: self.palette
                )
                self.tableView.reloadData()
                return
            }
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
            self.tableView.reloadData()
            AyuToastHelper.show(
                message: AyuLocalization.string(.appIconUpdated),
                in: self,
                palette: self.palette
            )
        } else {
            self.tableView.reloadData()
            let message: String
            if let detail = failureDetail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                message = "\(AyuLocalization.string(.appIconChangeFailed)): \(detail)"
            } else {
                message = AyuLocalization.string(.appIconChangeFailed)
            }
            let alert = UIAlertController(
                title: AyuLocalization.string(.appIconTitle),
                message: message,
                preferredStyle: .alert
            )
            alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
            alert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
            self.present(alert, animated: true)
        }
    }

    private func presentUnsupportedAlert() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.appIconTitle),
            message: AyuLocalization.string(.appIconUnsupported),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
        self.present(alert, animated: true)
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.icons.count
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return AyuLocalization.string(.appIconTitle)
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if !self.supportsAlternateIcons() {
            return AyuLocalization.string(.appIconUnsupported)
        }
        return AyuUIL10n.text(
            en: "Choose the primary or an alternate AyuGram icon for your home screen.",
            zhHans: "选择主屏幕上显示的默认或自定义 AyuGram 应用图标。",
            ru: "Выберите стандартную или альтернативную иконку AyuGram для экрана «Домой»."
        )
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: Self.iconCellIdentifier,
            for: indexPath
        ) as? AyuAppIconCell else {
            return UITableViewCell()
        }
        let descriptor = self.icons[indexPath.row]
        let isSelected = (descriptor.id == self.activeIconId)
        cell.configure(
            title: descriptor.localizedTitle,
            previewImage: self.previewImage(for: descriptor),
            isSelected: isSelected,
            palette: self.palette
        )
        return cell
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard self.icons.indices.contains(indexPath.row) else {
            return
        }
        self.selectIcon(self.icons[indexPath.row])
    }
}

private final class AyuAppIconCell: UITableViewCell {
    private let previewImageView = UIImageView()
    private let titleLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.previewImageView.translatesAutoresizingMaskIntoConstraints = false
        self.previewImageView.contentMode = .scaleAspectFill
        self.previewImageView.layer.cornerRadius = 9.0
        self.previewImageView.layer.cornerCurve = .continuous
        self.previewImageView.layer.masksToBounds = true
        self.previewImageView.layer.borderWidth = 0.5

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 1

        self.contentView.addSubview(self.previewImageView)
        self.contentView.addSubview(self.titleLabel)

        NSLayoutConstraint.activate([
            self.previewImageView.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            self.previewImageView.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            self.previewImageView.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0),
            self.previewImageView.widthAnchor.constraint(equalToConstant: 40.0),
            self.previewImageView.heightAnchor.constraint(equalToConstant: 40.0),

            self.titleLabel.leadingAnchor.constraint(equalTo: self.previewImageView.trailingAnchor, constant: 14.0),
            self.titleLabel.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
            self.titleLabel.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        previewImage: UIImage,
        isSelected: Bool,
        palette: AyuThemePalette
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.tintColor = palette.accentColor
        self.accessoryType = isSelected ? .checkmark : .none
        self.previewImageView.image = previewImage
        self.previewImageView.layer.borderColor = palette.separatorColor.withAlphaComponent(0.5).cgColor
        self.titleLabel.text = title
        self.titleLabel.textColor = palette.primaryTextColor
    }
}
#endif
