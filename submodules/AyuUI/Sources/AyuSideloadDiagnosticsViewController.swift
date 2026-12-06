#if canImport(UIKit)
import AyuSettings
import Foundation
import UIKit

/// Read-only `.insetGrouped` Sideload & Storage Diagnostics screen inspecting bundle identity,
/// App Group container availability, active storage mode/path, writability, Keychain access,
/// alternate icon support, and embedded `.appex` plugins without mutating any user settings.
public final class AyuSideloadDiagnosticsViewController: UITableViewController, AyuThemeableViewController {
    private enum Section: Int, CaseIterable {
        case diagnostics
        case actions
    }

    private enum DiagnosticRow: Int, CaseIterable {
        case profile
        case bundleIdentifier
        case appGroup
        case storageMode
        case storagePath
        case storageWritable
        case keychainAccess
        case alternateIcons
        case embeddedExtensions
    }

    private var palette: AyuThemePalette
    private let diagnosticsProvider: (() -> AyuSideloadDiagnostics)?
    private var diagnostics: AyuSideloadDiagnostics

    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(
        palette: AyuThemePalette = AyuThemePalette(),
        diagnosticsProvider: (() -> AyuSideloadDiagnostics)? = nil
    ) {
        self.palette = palette
        self.diagnosticsProvider = diagnosticsProvider
        self.diagnostics = diagnosticsProvider?() ?? AyuSideloadEnvironment.inspect(
            supportsAlternateIcons: UIApplication.shared.supportsAlternateIcons
        )
        super.init(style: .insetGrouped)
        self.title = AyuLocalization.string(.sideloadDiagnosticsTitle)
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

        self.tableView.register(AyuM2ValueCell.self, forCellReuseIdentifier: AyuM2ValueCell.reuseIdentifier)
        self.tableView.register(AyuM2ActionCell.self, forCellReuseIdentifier: AyuM2ActionCell.reuseIdentifier)
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 56.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: AyuLocalization.string(.copy),
            style: .plain,
            target: self,
            action: #selector(self.copyReportTapped)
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

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AyuM2PresentationHelper.installModalCloseButtonIfNeeded(
            on: self,
            palette: self.palette,
            action: #selector(self.dismissModalTapped)
        )
        self.refreshDiagnostics()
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
        self.title = AyuLocalization.string(.sideloadDiagnosticsTitle)
        self.navigationItem.rightBarButtonItem?.title = AyuLocalization.string(.copy)
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private func refreshDiagnostics() {
        self.diagnostics = self.diagnosticsProvider?() ?? AyuSideloadEnvironment.inspect(
            supportsAlternateIcons: UIApplication.shared.supportsAlternateIcons
        )
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    @objc private func copyReportTapped() {
        let report = self.diagnostics.formattedReport()
        AyuToastHelper.copyToClipboard(
            report,
            feedbackMessage: AyuLocalization.format(
                .copiedValue,
                AyuLocalization.string(.sideloadDiagnosticsTitle)
            ),
            in: self,
            palette: self.palette
        )
    }

    // MARK: - Labels

    internal static func profileDisplayTitle(for profile: AyuSideloadProfile) -> String {
        switch profile {
        case .fullWithAppGroup:
            return AyuLocalization.string(.sideloadProfileFull)
        case .minimalSingleAppId:
            return AyuLocalization.string(.sideloadProfileMinimal)
        case .sandboxFallback:
            return AyuLocalization.string(.sideloadProfileFallback)
        }
    }

    private static func profileDetailSubtitle(for profile: AyuSideloadProfile) -> String {
        switch profile {
        case .fullWithAppGroup:
            return AyuUIL10n.text(
                en: "TrollStore / Paid Developer Cert",
                zhHans: "TrollStore / 付费开发者证书",
                ru: "TrollStore / платный сертификат разработчика"
            )
        case .minimalSingleAppId:
            return AyuUIL10n.text(
                en: "AltStore / SideStore (Single App ID)",
                zhHans: "AltStore / SideStore（单 App ID）",
                ru: "AltStore / SideStore (один App ID)"
            )
        case .sandboxFallback:
            return AyuUIL10n.text(
                en: "LiveContainer / Sandbox Fallback",
                zhHans: "LiveContainer / 沙盒回退模式",
                ru: "LiveContainer / резервная песочница"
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
        case .diagnostics:
            return DiagnosticRow.allCases.count
        case .actions:
            return 1
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .diagnostics:
            return AyuLocalization.string(.sideloadDiagnosticsTitle)
        case .actions:
            return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard let typed = Section(rawValue: section) else {
            return nil
        }
        switch typed {
        case .diagnostics:
            return AyuLocalization.string(.sideloadDiagnosticsFooter)
        case .actions:
            return AyuUIL10n.text(
                en: "Copies a plain-text report without any API keys or personal credentials.",
                zhHans: "复制不含任何 API 密钥或个人凭据的纯文本诊断报告。",
                ru: "Копирует текстовый отчёт без API-ключей и личных учётных данных."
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
        case .actions:
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: AyuM2ActionCell.reuseIdentifier,
                for: indexPath
            ) as? AyuM2ActionCell else {
                return UITableViewCell()
            }
            cell.configure(
                title: AyuLocalization.string(.sideloadCopyReport),
                isDestructive: false,
                palette: self.palette
            )
            return cell

        case .diagnostics:
            guard let row = DiagnosticRow(rawValue: indexPath.row),
                  let cell = tableView.dequeueReusableCell(
                      withIdentifier: AyuM2ValueCell.reuseIdentifier,
                      for: indexPath
                  ) as? AyuM2ValueCell else {
                return UITableViewCell()
            }

            switch row {
            case .profile:
                let profileColor: UIColor
                switch self.diagnostics.profile {
                case .fullWithAppGroup:
                    profileColor = UIColor.systemGreen
                case .minimalSingleAppId:
                    profileColor = self.palette.accentColor
                case .sandboxFallback:
                    profileColor = UIColor.systemOrange
                }
                cell.configure(
                    title: AyuLocalization.string(.sideloadProfile),
                    subtitle: Self.profileDetailSubtitle(for: self.diagnostics.profile),
                    value: Self.profileDisplayTitle(for: self.diagnostics.profile),
                    valueColor: profileColor,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .bundleIdentifier:
                cell.configure(
                    title: AyuLocalization.string(.sideloadBundleId),
                    subtitle: self.diagnostics.bundleIdentifier,
                    value: AyuLocalization.string(.copy),
                    valueColor: self.palette.accentColor,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .appGroup:
                let available = self.diagnostics.appGroupAvailable
                cell.configure(
                    title: AyuLocalization.string(.sideloadAppGroup),
                    subtitle: self.diagnostics.expectedAppGroupIdentifier,
                    value: available
                        ? AyuLocalization.string(.sideloadAvailable)
                        : AyuLocalization.string(.sideloadUnavailable),
                    valueColor: available ? UIColor.systemGreen : UIColor.systemOrange,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .storageMode:
                let usesAppGroup = self.diagnostics.usesAppGroupStorage
                cell.configure(
                    title: AyuLocalization.string(.sideloadStorageMode),
                    subtitle: nil,
                    value: usesAppGroup
                        ? AyuLocalization.string(.sideloadStorageModeAppGroup)
                        : AyuLocalization.string(.sideloadStorageModeFallback),
                    valueColor: usesAppGroup ? UIColor.systemGreen : self.palette.secondaryTextColor,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .storagePath:
                cell.configure(
                    title: AyuLocalization.string(.sideloadStoragePath),
                    subtitle: self.diagnostics.storageDirectoryPath,
                    value: AyuLocalization.string(.copy),
                    valueColor: self.palette.accentColor,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .storageWritable:
                let writable = self.diagnostics.isStorageWritable
                cell.configure(
                    title: AyuLocalization.string(.sideloadStorageWritable),
                    subtitle: nil,
                    value: writable
                        ? AyuLocalization.string(.sideloadYes)
                        : AyuLocalization.string(.sideloadNo),
                    valueColor: writable ? UIColor.systemGreen : self.palette.destructiveColor,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .keychainAccess:
                let available = self.diagnostics.keychainAvailable
                cell.configure(
                    title: AyuLocalization.string(.sideloadKeychain),
                    subtitle: nil,
                    value: available
                        ? AyuLocalization.string(.sideloadAvailable)
                        : AyuLocalization.string(.sideloadUnavailable),
                    valueColor: available ? UIColor.systemGreen : self.palette.destructiveColor,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .alternateIcons:
                let valueText: String
                let valueColor: UIColor
                if let supported = self.diagnostics.supportsAlternateIcons {
                    valueText = supported
                        ? AyuLocalization.string(.sideloadYes)
                        : AyuLocalization.string(.sideloadNo)
                    valueColor = supported ? UIColor.systemGreen : self.palette.secondaryTextColor
                } else {
                    valueText = AyuLocalization.string(.sideloadUnavailable)
                    valueColor = self.palette.secondaryTextColor
                }
                cell.configure(
                    title: AyuLocalization.string(.sideloadAlternateIcons),
                    subtitle: nil,
                    value: valueText,
                    valueColor: valueColor,
                    showsDisclosure: false,
                    palette: self.palette
                )

            case .embeddedExtensions:
                let names = self.diagnostics.embeddedExtensionNames
                let valueText = names.isEmpty ? AyuLocalization.string(.none) : "\(names.count)"
                let subtitle = names.isEmpty ? nil : names.joined(separator: ", ")
                cell.configure(
                    title: AyuLocalization.string(.sideloadExtensions),
                    subtitle: subtitle,
                    value: valueText,
                    valueColor: self.palette.secondaryTextColor,
                    showsDisclosure: false,
                    palette: self.palette
                )
            }

            return cell
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let typed = Section(rawValue: indexPath.section) else {
            return
        }

        switch typed {
        case .actions:
            self.copyReportTapped()

        case .diagnostics:
            guard let row = DiagnosticRow(rawValue: indexPath.row) else {
                return
            }
            switch row {
            case .bundleIdentifier:
                AyuToastHelper.copyToClipboard(
                    self.diagnostics.bundleIdentifier,
                    feedbackMessage: AyuLocalization.format(
                        .copiedValue,
                        AyuLocalization.string(.sideloadBundleId)
                    ),
                    in: self,
                    palette: self.palette
                )
            case .appGroup:
                AyuToastHelper.copyToClipboard(
                    self.diagnostics.expectedAppGroupIdentifier,
                    feedbackMessage: AyuLocalization.format(
                        .copiedValue,
                        AyuLocalization.string(.sideloadAppGroup)
                    ),
                    in: self,
                    palette: self.palette
                )
            case .storagePath:
                AyuToastHelper.copyToClipboard(
                    self.diagnostics.storageDirectoryPath,
                    feedbackMessage: AyuLocalization.format(
                        .copiedValue,
                        AyuLocalization.string(.sideloadStoragePath)
                    ),
                    in: self,
                    palette: self.palette
                )
            case .embeddedExtensions:
                guard !self.diagnostics.embeddedExtensionNames.isEmpty else {
                    return
                }
                AyuToastHelper.copyToClipboard(
                    self.diagnostics.embeddedExtensionNames.joined(separator: ", "),
                    feedbackMessage: AyuLocalization.format(
                        .copiedValue,
                        AyuLocalization.string(.sideloadExtensions)
                    ),
                    in: self,
                    palette: self.palette
                )
            case .profile, .storageMode, .storageWritable, .keychainAccess, .alternateIcons:
                break
            }
        }
    }
}
#endif
