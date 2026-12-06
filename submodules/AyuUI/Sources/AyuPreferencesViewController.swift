#if canImport(UIKit)
import AyuCore
import AyuSettings
import Foundation
import UIKit

/// Native `.insetGrouped` AyuGram Preferences screen inspired by Nagram UX:
/// - Expandable Master Ghost Mode switch with live `X/5` badge and 5 lockable core sub-flags
/// - Live Message Marks preview card for Anti-Delete & Edit History
/// - Per-chat-type Media Archival toggles, live SQLCipher + Media size readout, and Deleted Archive browser
/// - Regex Filters, Shadow Ban, Blocked User & Zalgo filtering management
/// - Multi-provider Translator & URL Hygiene / Link Preview Rules configuration
/// - Chat & Inspector controls (Force Copy, Message Seconds, Peer ID Format, Context Menu visibility)
/// - Diff-only v1 Settings JSON Backup, v2 Filters JSON Backup Export / Import & Reset
public final class AyuPreferencesViewController: UITableViewController, AyuThemeableViewController {
    private enum Section: Int, CaseIterable {
        case ghostMode
        case streamerAndQuickToggles
        case antiDeleteAndHistory
        case filtersAndBlocking
        case translator
        case urlHygiene
        case appearanceAndSideload
        case chatAndInspector
        case backupAndRestore

        var headerTitle: String {
            switch self {
            case .ghostMode:
                return AyuLocalization.string(.sectionGhostMode)
            case .streamerAndQuickToggles:
                return AyuLocalization.string(.sectionStreamerAndQuickToggles)
            case .antiDeleteAndHistory:
                return AyuLocalization.string(.sectionAntiDeleteAndHistory)
            case .filtersAndBlocking:
                return AyuLocalization.string(.sectionFiltersAndBlocking)
            case .translator:
                return AyuLocalization.string(.sectionTranslator)
            case .urlHygiene:
                return AyuLocalization.string(.sectionUrlHygiene)
            case .appearanceAndSideload:
                return AyuLocalization.string(.sectionAppearanceAndSideload)
            case .chatAndInspector:
                return AyuLocalization.string(.sectionChatAndInspector)
            case .backupAndRestore:
                return AyuLocalization.string(.sectionBackupAndRestore)
            }
        }

        var footerTitle: String? {
            switch self {
            case .ghostMode:
                return AyuLocalization.string(.sectionGhostModeFooter)
            case .streamerAndQuickToggles:
                return AyuLocalization.string(.sectionStreamerAndQuickTogglesFooter)
            case .antiDeleteAndHistory:
                return AyuLocalization.string(.sectionAntiDeleteAndHistoryFooter)
            case .filtersAndBlocking:
                return AyuLocalization.string(.sectionFiltersAndBlockingFooter)
            case .translator:
                return AyuLocalization.string(.sectionTranslatorFooter)
            case .urlHygiene:
                return AyuLocalization.string(.sectionUrlHygieneFooter)
            case .appearanceAndSideload:
                return AyuLocalization.string(.sectionAppearanceAndSideloadFooter)
            case .chatAndInspector:
                return AyuLocalization.string(.sectionChatAndInspectorFooter)
            case .backupAndRestore:
                return AyuLocalization.string(.sectionBackupAndRestoreFooter)
            }
        }
    }

    private enum Row {
        // Ghost Mode
        case masterGhost
        case ghostFlag(AyuGhostFlagKind)
        case globalGhostMode
        case markReadAfterAction
        case useScheduledMessages
        case sendWithoutSound

        // Streamer Mode & Quick Toggles
        case streamerMode
        case showGhostToggleInChatList
        case showStreamerToggleInChatList
        case hideNotificationBadge
        case hideNotificationCounters

        // Anti-Delete & Edit History
        case marksPreview
        case saveDeletedMessages
        case saveMessagesHistory
        case saveForBots
        case semiTransparentDeleted
        case deletedMark
        case editedMark
        case saveMediaPrivateChats
        case saveMediaPrivateGroups
        case saveMediaPublicGroups
        case saveMediaPrivateChannels
        case saveMediaPublicChannels
        case storageReadout
        case browseDeletedArchive
        case clearSavedHistory

        // Filters & Blocking
        case filtersEnabled
        case filtersEnabledInChats
        case hideFromBlocked
        case hideRepliesToBlocked
        case filterZalgo
        case addFilterContextMenu
        case manageRegexFilters
        case shadowBanList

        // Translator
        case translationProvider
        case keepOriginalAfterTranslation

        // URL Hygiene
        case stripUrlTrackingParams
        case improveLinkPreviews
        case disableOpenLinkWarning
        case linkPreviewRulesAndTester

        // Appearance & Sideload
        case appIcon
        case sideloadDiagnostics

        // Chat & Inspector
        case forceCopy
        case showMessageSeconds
        case peerIdFormat
        case messageDetailsContextMenu

        // Backup & Restore
        case exportBackup
        case importBackup
        case exportFiltersBackup
        case importFiltersBackup
        case resetSettings
    }

    private static let masterGhostCellId = "AyuMasterGhostCell"
    private static let ghostFlagCellId = "AyuGhostFlagCell"
    private static let toggleCellId = "AyuToggleCell"
    private static let valueCellId = "AyuValueCell"
    private static let actionCellId = "AyuActionCell"
    private static let previewCellId = "AyuMarksPreviewCell"
    private static let storageCellId = "AyuStorageStatsCell"

    private let accountUserId: String
    private let numericUserId: Int64
    private let onDismiss: (() -> Void)?
    private let currentAlternateIconName: (() -> String?)?
    private let onSelectAppIcon: ((String?, @escaping (Bool) -> Void) -> Void)?
    private var palette: AyuThemePalette

    private var configuration: AyuConfiguration
    private var ghostSummary: AyuGhostSummaryPresentation
    private var marksPreview: AyuMarksPreviewPresentation
    private var storageStats: AyuStorageStatsPresentation
    private var filterSummary: AyuFilterSummaryPresentation
    private var urlHygieneSummary: AyuUrlHygieneSummaryPresentation
    private var sideloadProfile: AyuSideloadProfile
    private var isGhostFlagsExpanded: Bool = false

    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var historyObserver: NSObjectProtocol?
    private nonisolated(unsafe) var filterObserver: NSObjectProtocol?
    private nonisolated(unsafe) var localizationObserver: NSObjectProtocol?

    public init(
        accountUserId: String,
        palette: AyuThemePalette = AyuThemePalette(),
        onDismiss: (() -> Void)? = nil,
        currentAlternateIconName: (() -> String?)? = nil,
        onSelectAppIcon: ((String?, @escaping (Bool) -> Void) -> Void)? = nil
    ) {
        self.accountUserId = accountUserId
        self.numericUserId = Int64(accountUserId) ?? 0
        self.palette = palette
        self.onDismiss = onDismiss
        self.currentAlternateIconName = currentAlternateIconName
        self.onSelectAppIcon = onSelectAppIcon

        let currentConfig = AyuSettingsManager.shared.currentConfiguration
        self.configuration = currentConfig
        self.ghostSummary = AyuGhostSummaryPresentation.make(
            configuration: currentConfig,
            accountUserId: accountUserId
        )
        self.marksPreview = AyuMarksPreviewPresentation.make(configuration: currentConfig)
        self.storageStats = Self.loadStorageStats(userId: Int64(accountUserId) ?? 0)
        self.filterSummary = AyuFilterPresentationBuilder.buildSummary(
            filters: AyuFilterManager.shared.allFilters(),
            configuration: currentConfig
        )
        self.urlHygieneSummary = AyuUrlHygienePresentationBuilder.buildSummary(configuration: currentConfig)
        self.sideloadProfile = AyuSideloadEnvironment.inspect(
            supportsAlternateIcons: UIApplication.shared.supportsAlternateIcons
        ).profile

        super.init(style: .insetGrouped)
        self.title = AyuLocalization.string(.preferencesTitle)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = self.settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.historyObserver {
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

        self.tableView.register(AyuMasterGhostCell.self, forCellReuseIdentifier: Self.masterGhostCellId)
        self.tableView.register(AyuGhostFlagCell.self, forCellReuseIdentifier: Self.ghostFlagCellId)
        self.tableView.register(AyuToggleCell.self, forCellReuseIdentifier: Self.toggleCellId)
        self.tableView.register(AyuValueCell.self, forCellReuseIdentifier: Self.valueCellId)
        self.tableView.register(AyuActionCell.self, forCellReuseIdentifier: Self.actionCellId)
        self.tableView.register(AyuMarksPreviewCell.self, forCellReuseIdentifier: Self.previewCellId)
        self.tableView.register(AyuStorageStatsCell.self, forCellReuseIdentifier: Self.storageCellId)

        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 52.0
        self.tableView.cellLayoutMarginsFollowReadableWidth = true

        if self.onDismiss != nil {
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: AyuLocalization.string(.done),
                style: .done,
                target: self,
                action: #selector(self.doneTapped)
            )
        }

        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: AyuSettingsManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshFromManagers()
            }
        }

        self.historyObserver = NotificationCenter.default.addObserver(
            forName: AyuHistoryManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStorageStats()
            }
        }

        self.filterObserver = NotificationCenter.default.addObserver(
            forName: AyuFilterManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshFromManagers()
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
        self.refreshFromManagers()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.refreshFromManagers()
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
        self.title = AyuLocalization.string(.preferencesTitle)
        self.navigationItem.rightBarButtonItem?.title = AyuLocalization.string(.done)
        self.refreshFromManagers()
    }

    @objc private func doneTapped() {
        self.onDismiss?()
    }

    // MARK: - State Refresh & Mutations

    private static func loadStorageStats(userId: Int64) -> AyuStorageStatsPresentation {
        let stats = (try? AyuHistoryManager.shared.historyStats(userId: userId))
            ?? AyuHistoryStats(deletedCount: 0, editedCount: 0, databaseSizeBytes: 0)
        let mediaBytes = AyuHistoryManager.shared.totalMediaArchiveSizeBytes(userId: userId)
        return AyuStorageStatsPresentation.make(stats: stats, mediaArchiveSizeBytes: mediaBytes)
    }

    private func refreshFromManagers() {
        let currentConfig = AyuSettingsManager.shared.currentConfiguration
        self.configuration = currentConfig
        self.ghostSummary = AyuGhostSummaryPresentation.make(
            configuration: currentConfig,
            accountUserId: self.accountUserId
        )
        self.marksPreview = AyuMarksPreviewPresentation.make(configuration: currentConfig)
        self.storageStats = Self.loadStorageStats(userId: self.numericUserId)
        self.filterSummary = AyuFilterPresentationBuilder.buildSummary(
            filters: AyuFilterManager.shared.allFilters(),
            configuration: currentConfig
        )
        self.urlHygieneSummary = AyuUrlHygienePresentationBuilder.buildSummary(configuration: currentConfig)
        if self.isViewLoaded {
            self.tableView.reloadData()
        }
    }

    private func refreshStorageStats() {
        self.storageStats = Self.loadStorageStats(userId: self.numericUserId)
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

    private func mutateGhostAccountSettings(_ mutate: (inout AyuGhostModeAccountSettings) -> Void) {
        let accountId = self.accountUserId
        self.mutateConfiguration { config in
            let resolved = AyuGhostPolicy.resolveAccountSettings(
                useGlobalGhostMode: config.useGlobalGhostMode,
                accountUserId: accountId,
                accounts: config.ghostModeSettings
            )
            var updated = resolved.settings
            mutate(&updated)
            config.ghostModeSettings[resolved.accountKey] = updated
        }
    }

    private func rows(for section: Section) -> [Row] {
        switch section {
        case .ghostMode:
            var result: [Row] = [.masterGhost]
            if self.isGhostFlagsExpanded {
                result.append(contentsOf: AyuGhostFlagKind.allCases.map { .ghostFlag($0) })
            }
            result.append(contentsOf: [
                .globalGhostMode,
                .markReadAfterAction,
                .useScheduledMessages,
                .sendWithoutSound,
            ])
            return result

        case .streamerAndQuickToggles:
            return [
                .streamerMode,
                .showGhostToggleInChatList,
                .showStreamerToggleInChatList,
                .hideNotificationBadge,
                .hideNotificationCounters,
            ]

        case .antiDeleteAndHistory:
            return [
                .marksPreview,
                .saveDeletedMessages,
                .saveMessagesHistory,
                .saveForBots,
                .semiTransparentDeleted,
                .deletedMark,
                .editedMark,
                .saveMediaPrivateChats,
                .saveMediaPrivateGroups,
                .saveMediaPublicGroups,
                .saveMediaPrivateChannels,
                .saveMediaPublicChannels,
                .storageReadout,
                .browseDeletedArchive,
                .clearSavedHistory,
            ]

        case .filtersAndBlocking:
            return [
                .filtersEnabled,
                .filtersEnabledInChats,
                .hideFromBlocked,
                .hideRepliesToBlocked,
                .filterZalgo,
                .addFilterContextMenu,
                .manageRegexFilters,
                .shadowBanList,
            ]

        case .translator:
            return [
                .translationProvider,
                .keepOriginalAfterTranslation,
            ]

        case .urlHygiene:
            return [
                .stripUrlTrackingParams,
                .improveLinkPreviews,
                .disableOpenLinkWarning,
                .linkPreviewRulesAndTester,
            ]

        case .appearanceAndSideload:
            return [
                .appIcon,
                .sideloadDiagnostics,
            ]

        case .chatAndInspector:
            return [
                .forceCopy,
                .showMessageSeconds,
                .peerIdFormat,
                .messageDetailsContextMenu,
            ]

        case .backupAndRestore:
            return [
                .exportBackup,
                .importBackup,
                .exportFiltersBackup,
                .importFiltersBackup,
                .resetSettings,
            ]
        }
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let typedSection = Section(rawValue: section) else {
            return 0
        }
        return self.rows(for: typedSection).count
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return Section(rawValue: section)?.headerTitle
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        return Section(rawValue: section)?.footerTitle
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let typedSection = Section(rawValue: indexPath.section) else {
            return UITableViewCell()
        }
        let row = self.rows(for: typedSection)[indexPath.row]

        switch row {
        case .masterGhost:
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.masterGhostCellId,
                for: indexPath
            ) as? AyuMasterGhostCell else {
                return UITableViewCell()
            }
            cell.configure(
                summary: self.ghostSummary,
                isExpanded: self.isGhostFlagsExpanded,
                palette: self.palette
            ) { [weak self] isOn in
                guard let self = self else {
                    return
                }
                do {
                    _ = try AyuGhostRuntime.setGhostModeEnabled(isOn, forAccountUserId: self.accountUserId)
                } catch {
                    AyuToastHelper.show(
                        message: AyuLocalization.string(.ghostToggleFailed),
                        in: self,
                        palette: self.palette
                    )
                }
            }
            return cell

        case let .ghostFlag(kind):
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.ghostFlagCellId,
                for: indexPath
            ) as? AyuGhostFlagCell else {
                return UITableViewCell()
            }
            if let flagRow = self.ghostSummary.flags.first(where: { $0.kind == kind }) {
                cell.configure(
                    flag: flagRow,
                    palette: self.palette,
                    onToggle: { [weak self] isOn in
                        self?.mutateGhostAccountSettings { settings in
                            settings = AyuGhostSummaryPresentation.settingFlag(kind, enabled: isOn, in: settings)
                        }
                    },
                    onToggleLock: { [weak self] in
                        let generator = UIImpactFeedbackGenerator(style: .light)
                        generator.impactOccurred()
                        self?.mutateGhostAccountSettings { settings in
                            settings = AyuGhostSummaryPresentation.togglingLock(kind, in: settings)
                        }
                    }
                )
            }
            return cell

        case .globalGhostMode:
            let subtitle = self.configuration.useGlobalGhostMode
                ? AyuLocalization.string(.ghostGlobalModeShared)
                : AyuLocalization.format(.ghostGlobalModePerAccount, self.accountUserId)
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.ghostGlobalMode),
                subtitle: subtitle,
                isOn: self.configuration.useGlobalGhostMode
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.useGlobalGhostMode = isOn }
            }

        case .markReadAfterAction:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.ghostMarkReadAfterAction),
                subtitle: AyuLocalization.string(.ghostMarkReadAfterActionSub),
                isOn: self.ghostSummary.markReadAfterAction
            ) { [weak self] isOn in
                self?.mutateGhostAccountSettings { $0.markReadAfterAction = isOn }
            }

        case .useScheduledMessages:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.ghostUseScheduledMessages),
                subtitle: AyuLocalization.string(.ghostUseScheduledMessagesSub),
                isOn: self.ghostSummary.useScheduledMessages
            ) { [weak self] isOn in
                self?.mutateGhostAccountSettings { $0.useScheduledMessages = isOn }
            }

        case .sendWithoutSound:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.ghostSendWithoutSound),
                value: AyuPreferencesLabels.sendWithoutSoundTitle(self.ghostSummary.sendWithoutSound),
                showsDisclosure: true
            )

        case .streamerMode:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.streamerModeTitle),
                subtitle: AyuLocalization.string(.streamerModeSubtitle),
                isOn: self.configuration.streamerMode
            ) { [weak self] isOn in
                guard let self = self else {
                    return
                }
                do {
                    try AyuStreamerModeRuntime.setEnabled(isOn)
                } catch {
                    AyuToastHelper.show(
                        message: AyuLocalization.string(.couldNotSaveSetting),
                        in: self,
                        palette: self.palette
                    )
                    self.refreshFromManagers()
                }
            }

        case .showGhostToggleInChatList:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.showGhostToggleInChatList),
                subtitle: AyuLocalization.string(.showGhostToggleInChatListSub),
                isOn: self.configuration.showGhostToggleInDrawer
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.showGhostToggleInDrawer = isOn }
            }

        case .showStreamerToggleInChatList:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.showStreamerToggleInChatList),
                subtitle: AyuLocalization.string(.showStreamerToggleInChatListSub),
                isOn: self.configuration.showStreamerToggleInDrawer
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.showStreamerToggleInDrawer = isOn }
            }

        case .hideNotificationBadge:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.hideNotificationBadge),
                subtitle: AyuLocalization.string(.hideNotificationBadgeSub),
                isOn: self.configuration.hideNotificationBadge
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.hideNotificationBadge = isOn }
            }

        case .hideNotificationCounters:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.hideNotificationCounters),
                subtitle: AyuLocalization.string(.hideNotificationCountersSub),
                isOn: self.configuration.hideNotificationCounters
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.hideNotificationCounters = isOn }
            }

        case .marksPreview:
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.previewCellId,
                for: indexPath
            ) as? AyuMarksPreviewCell else {
                return UITableViewCell()
            }
            cell.configure(preview: self.marksPreview, palette: self.palette)
            return cell

        case .saveDeletedMessages:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.saveDeletedMessages),
                subtitle: AyuLocalization.string(.saveDeletedMessagesSub),
                isOn: self.configuration.saveDeletedMessages
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveDeletedMessages = isOn }
            }

        case .saveMessagesHistory:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.saveMessagesHistory),
                subtitle: AyuLocalization.string(.saveMessagesHistorySub),
                isOn: self.configuration.saveMessagesHistory
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMessagesHistory = isOn }
            }

        case .saveForBots:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.saveForBots),
                subtitle: AyuLocalization.string(.saveForBotsSub),
                isOn: self.configuration.saveForBots
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveForBots = isOn }
            }

        case .semiTransparentDeleted:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.semiTransparentDeleted),
                subtitle: AyuLocalization.string(.semiTransparentDeletedSub),
                isOn: self.configuration.semiTransparentDeletedMessages
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.semiTransparentDeletedMessages = isOn }
            }

        case .deletedMark:
            let display = self.configuration.deletedMark.isEmpty
                ? "(\(AyuLocalization.string(.none)))"
                : self.configuration.deletedMark
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.deletedMark),
                value: display,
                showsDisclosure: true
            )

        case .editedMark:
            let display = self.configuration.editedMark.isEmpty
                ? "(\(AyuLocalization.string(.none)))"
                : self.configuration.editedMark
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.editedMark),
                value: display,
                showsDisclosure: true
            )

        case .saveMediaPrivateChats:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.archiveMediaPrivateChats),
                subtitle: nil,
                isOn: self.configuration.saveMediaInPrivateChats
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPrivateChats = isOn }
            }

        case .saveMediaPrivateGroups:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.archiveMediaPrivateGroups),
                subtitle: nil,
                isOn: self.configuration.saveMediaInPrivateGroups
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPrivateGroups = isOn }
            }

        case .saveMediaPublicGroups:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.archiveMediaPublicGroups),
                subtitle: nil,
                isOn: self.configuration.saveMediaInPublicGroups
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPublicGroups = isOn }
            }

        case .saveMediaPrivateChannels:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.archiveMediaPrivateChannels),
                subtitle: nil,
                isOn: self.configuration.saveMediaInPrivateChannels
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPrivateChannels = isOn }
            }

        case .saveMediaPublicChannels:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.archiveMediaPublicChannels),
                subtitle: nil,
                isOn: self.configuration.saveMediaInPublicChannels
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPublicChannels = isOn }
            }

        case .storageReadout:
            guard let cell = tableView.dequeueReusableCell(
                withIdentifier: Self.storageCellId,
                for: indexPath
            ) as? AyuStorageStatsCell else {
                return UITableViewCell()
            }
            cell.configure(stats: self.storageStats, palette: self.palette)
            return cell

        case .browseDeletedArchive:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.browseDeletedArchive),
                value: "\(self.storageStats.deletedCount)",
                showsDisclosure: true
            )

        case .clearSavedHistory:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.clearSavedHistory),
                isDestructive: true
            )

        case .filtersEnabled:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.enableFilters),
                subtitle: AyuLocalization.string(.enableFiltersSub),
                isOn: self.configuration.filtersEnabled
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.filtersEnabled = isOn }
            }

        case .filtersEnabledInChats:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.filtersEnabledInChats),
                subtitle: AyuLocalization.string(.filtersEnabledInChatsSub),
                isOn: self.configuration.filtersEnabledInChats
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.filtersEnabledInChats = isOn }
            }

        case .hideFromBlocked:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.hideFromBlocked),
                subtitle: AyuLocalization.string(.hideFromBlockedSub),
                isOn: self.configuration.hideFromBlocked
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.hideFromBlocked = isOn }
            }

        case .hideRepliesToBlocked:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.hideRepliesToBlocked),
                subtitle: AyuLocalization.string(.hideRepliesToBlockedSub),
                isOn: self.configuration.hideRepliesToBlocked
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.hideRepliesToBlocked = isOn }
            }

        case .filterZalgo:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.filterZalgo),
                subtitle: AyuLocalization.string(.filterZalgoSub),
                isOn: self.configuration.filterZalgo
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.filterZalgo = isOn }
            }

        case .addFilterContextMenu:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.addFilterInContextMenu),
                value: AyuPreferencesLabels.contextMenuVisibilityTitle(
                    self.configuration.showAddFilterInContextMenu
                ),
                showsDisclosure: true
            )

        case .manageRegexFilters:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.manageRegexFilters),
                value: self.filterSummary.activeFiltersBadge,
                showsDisclosure: true
            )

        case .shadowBanList:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.shadowBanList),
                value: self.filterSummary.shadowBanBadge,
                showsDisclosure: true
            )

        case .translationProvider:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.translationProvider),
                value: AyuTranslatorLabels.providerTitle(self.configuration.translationProvider),
                showsDisclosure: true
            )

        case .keepOriginalAfterTranslation:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.keepOriginalAfterTranslation),
                subtitle: AyuLocalization.string(.keepOriginalAfterTranslationSub),
                isOn: self.configuration.keepOriginalAfterTranslation
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.keepOriginalAfterTranslation = isOn }
            }

        case .stripUrlTrackingParams:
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

        case .linkPreviewRulesAndTester:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.linkPreviewRulesTitle),
                value: self.urlHygieneSummary.activeRulesBadge,
                showsDisclosure: true
            )

        case .appIcon:
            let iconTitle: String
            if let currentAlternateIconName = self.currentAlternateIconName {
                let rawName = currentAlternateIconName()?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let rawName, !rawName.isEmpty {
                    iconTitle = AyuAppIconCatalog.localizedTitle(forAlternateIconName: rawName) ?? rawName
                } else {
                    iconTitle = AyuAppIconCatalog.allIcons[0].localizedTitle
                }
            } else {
                iconTitle = AyuAppIconCatalog.descriptor(
                    forId: self.configuration.appIcon
                ).localizedTitle
            }
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.appIconTitle),
                value: iconTitle,
                showsDisclosure: true
            )

        case .sideloadDiagnostics:
            let profileTitle = AyuSideloadDiagnosticsViewController.profileDisplayTitle(
                for: self.sideloadProfile
            )
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.sideloadDiagnosticsTitle),
                value: profileTitle,
                showsDisclosure: true
            )

        case .forceCopy:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.forceCopyTitle),
                subtitle: AyuLocalization.string(.forceCopySubtitle),
                isOn: self.configuration.forceCopy
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.forceCopy = isOn }
            }

        case .showMessageSeconds:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.showMessageSeconds),
                subtitle: AyuLocalization.string(.showMessageSecondsSub),
                isOn: self.configuration.showMessageSeconds
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.showMessageSeconds = isOn }
            }

        case .peerIdFormat:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.peerIdFormat),
                value: AyuPreferencesLabels.peerIdDisplayTitle(self.configuration.showPeerId),
                showsDisclosure: true
            )

        case .messageDetailsContextMenu:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.messageDetailsContextMenu),
                value: AyuPreferencesLabels.contextMenuVisibilityTitle(
                    self.configuration.showMessageDetailsInContextMenu
                ),
                showsDisclosure: true
            )

        case .exportBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.exportSettingsBackup),
                isDestructive: false
            )

        case .importBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.importSettingsBackup),
                isDestructive: false
            )

        case .exportFiltersBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.filtersExportV2),
                isDestructive: false
            )

        case .importFiltersBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.filtersImportV2),
                isDestructive: false
            )

        case .resetSettings:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: AyuLocalization.string(.resetSettings),
                isDestructive: true
            )
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let typedSection = Section(rawValue: indexPath.section) else {
            return
        }
        let row = self.rows(for: typedSection)[indexPath.row]

        switch row {
        case .masterGhost:
            self.toggleGhostFlagsExpanded()

        case .sendWithoutSound:
            self.presentSendWithoutSoundPicker(sourceIndexPath: indexPath)

        case .deletedMark:
            self.presentMarkEditor(
                title: AyuLocalization.string(.deletedMark),
                message: AyuLocalization.string(.deletedMarkPrompt),
                currentValue: self.configuration.deletedMark,
                defaultValue: "🧹"
            ) { [weak self] newValue in
                self?.mutateConfiguration { $0.deletedMark = newValue }
            }

        case .editedMark:
            self.presentMarkEditor(
                title: AyuLocalization.string(.editedMark),
                message: AyuLocalization.string(.editedMarkPrompt),
                currentValue: self.configuration.editedMark,
                defaultValue: "edited"
            ) { [weak self] newValue in
                self?.mutateConfiguration { $0.editedMark = newValue }
            }

        case .browseDeletedArchive:
            let archiveVC = AyuDeletedMessagesViewController(
                userId: self.numericUserId,
                dialogId: nil,
                palette: self.palette
            )
            AyuM2PresentationHelper.pushOrPresent(archiveVC, from: self, palette: self.palette)

        case .clearSavedHistory:
            self.presentClearHistoryConfirmation()

        case .addFilterContextMenu:
            self.presentAddFilterContextMenuVisibilityPicker(sourceIndexPath: indexPath)

        case .manageRegexFilters:
            let filtersVC = AyuFiltersViewController(
                dialogId: nil,
                peerTitle: nil,
                palette: self.palette
            )
            AyuM2PresentationHelper.pushOrPresent(filtersVC, from: self, palette: self.palette)

        case .shadowBanList:
            let shadowBanVC = AyuShadowBanViewController(palette: self.palette)
            AyuM2PresentationHelper.pushOrPresent(shadowBanVC, from: self, palette: self.palette)

        case .translationProvider:
            let translatorVC = AyuTranslatorSettingsViewController(palette: self.palette)
            AyuM2PresentationHelper.pushOrPresent(translatorVC, from: self, palette: self.palette)

        case .linkPreviewRulesAndTester:
            let urlHygieneVC = AyuLinkPreviewRulesViewController(palette: self.palette)
            AyuM2PresentationHelper.pushOrPresent(urlHygieneVC, from: self, palette: self.palette)

        case .appIcon:
            let appIconVC = AyuAppIconViewController(
                palette: self.palette,
                currentAlternateIconName: self.currentAlternateIconName,
                onSelectIcon: self.onSelectAppIcon
            )
            AyuM2PresentationHelper.pushOrPresent(appIconVC, from: self, palette: self.palette)

        case .sideloadDiagnostics:
            let diagnosticsVC = AyuSideloadDiagnosticsViewController(palette: self.palette)
            AyuM2PresentationHelper.pushOrPresent(diagnosticsVC, from: self, palette: self.palette)

        case .peerIdFormat:
            self.presentPeerIdFormatPicker(sourceIndexPath: indexPath)

        case .messageDetailsContextMenu:
            self.presentContextMenuVisibilityPicker(sourceIndexPath: indexPath)

        case .exportBackup:
            self.exportBackupJSON(sourceIndexPath: indexPath)

        case .importBackup:
            self.presentImportBackupAlert()

        case .exportFiltersBackup:
            AyuM2FiltersBackupPresenter.exportFiltersBackup(
                from: self,
                tableView: tableView,
                sourceIndexPath: indexPath,
                palette: self.palette
            )

        case .importFiltersBackup:
            AyuM2FiltersBackupPresenter.presentImportFiltersBackupAlert(
                from: self,
                palette: self.palette
            ) { [weak self] in
                self?.refreshFromManagers()
            }

        case .resetSettings:
            self.presentResetSettingsConfirmation()

        case .ghostFlag, .globalGhostMode, .markReadAfterAction, .useScheduledMessages,
             .streamerMode, .showGhostToggleInChatList, .showStreamerToggleInChatList,
             .hideNotificationBadge, .hideNotificationCounters,
             .marksPreview, .saveDeletedMessages, .saveMessagesHistory, .saveForBots,
             .semiTransparentDeleted, .saveMediaPrivateChats, .saveMediaPrivateGroups,
             .saveMediaPublicGroups, .saveMediaPrivateChannels, .saveMediaPublicChannels,
             .storageReadout, .filtersEnabled, .filtersEnabledInChats, .hideFromBlocked,
             .hideRepliesToBlocked, .filterZalgo, .keepOriginalAfterTranslation,
             .stripUrlTrackingParams, .improveLinkPreviews, .disableOpenLinkWarning,
             .forceCopy, .showMessageSeconds:
            break
        }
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
            withIdentifier: Self.toggleCellId,
            for: indexPath
        ) as? AyuToggleCell else {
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
        value: String,
        showsDisclosure: Bool
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: Self.valueCellId,
            for: indexPath
        ) as? AyuValueCell else {
            return UITableViewCell()
        }
        cell.configure(
            title: title,
            value: value,
            showsDisclosure: showsDisclosure,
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
            withIdentifier: Self.actionCellId,
            for: indexPath
        ) as? AyuActionCell else {
            return UITableViewCell()
        }
        cell.configure(title: title, isDestructive: isDestructive, palette: self.palette)
        return cell
    }

    // MARK: - Interactive Flows

    private func toggleGhostFlagsExpanded() {
        let wasExpanded = self.isGhostFlagsExpanded
        self.isGhostFlagsExpanded.toggle()

        let flagIndexPaths = (1...AyuGhostFlagKind.allCases.count).map {
            IndexPath(row: $0, section: Section.ghostMode.rawValue)
        }
        self.tableView.performBatchUpdates {
            if wasExpanded {
                self.tableView.deleteRows(at: flagIndexPaths, with: .fade)
            } else {
                self.tableView.insertRows(at: flagIndexPaths, with: .fade)
            }
            self.tableView.reloadRows(
                at: [IndexPath(row: 0, section: Section.ghostMode.rawValue)],
                with: .none
            )
        }
    }

    private func configurePopover(for alert: UIAlertController, sourceIndexPath: IndexPath) {
        if let popover = alert.popoverPresentationController {
            if let cell = self.tableView.cellForRow(at: sourceIndexPath) {
                popover.sourceView = cell
                popover.sourceRect = cell.bounds
            } else {
                popover.sourceView = self.view
                popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1.0, height: 1.0)
            }
        }
    }

    private func presentSendWithoutSoundPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.ghostSendWithoutSound),
            message: AyuUIL10n.text(
                en: "Choose when outgoing messages are sent silently by default.",
                zhHans: "选择默认静音发送消息的条件。",
                ru: "Выберите, когда исходящие сообщения отправляются без звука."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        let options: [AyuSendWithoutSoundOption] = [.never, .inGhostMode, .always]
        for option in options {
            let isSelected = self.ghostSummary.sendWithoutSound == option
            let label = isSelected
                ? "✓ \(AyuPreferencesLabels.sendWithoutSoundTitle(option))"
                : AyuPreferencesLabels.sendWithoutSoundTitle(option)
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                self?.mutateGhostAccountSettings { $0.sendWithoutSound = option.rawValue }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        self.configurePopover(for: sheet, sourceIndexPath: sourceIndexPath)
        self.present(sheet, animated: true)
    }

    private func presentPeerIdFormatPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.peerIdFormat),
            message: AyuUIL10n.text(
                en: "Choose how peer IDs are formatted across AyuGram inspector and profile surfaces.",
                zhHans: "选择 AyuGram 资料页与消息详情中 Peer ID 的显示格式。",
                ru: "Выберите формат отображения Peer ID в профилях и инспекторе AyuGram."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        for raw in [0, 1, 2] {
            let isSelected = self.configuration.showPeerId == raw
            let title = isSelected
                ? "✓ \(AyuPreferencesLabels.peerIdDisplayTitle(raw))"
                : AyuPreferencesLabels.peerIdDisplayTitle(raw)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.showPeerId = raw }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        self.configurePopover(for: sheet, sourceIndexPath: sourceIndexPath)
        self.present(sheet, animated: true)
    }

    private func presentContextMenuVisibilityPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.messageDetailsContextMenu),
            message: AyuUIL10n.text(
                en: "Control when Message Details appears in the chat message context menu.",
                zhHans: "控制在聊天消息长按菜单中何时显示「消息详情」。",
                ru: "Управляет отображением «Детали сообщения» в контекстном меню чата."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        for raw in [0, 1, 2] {
            let isSelected = self.configuration.showMessageDetailsInContextMenu == raw
            let title = isSelected
                ? "✓ \(AyuPreferencesLabels.contextMenuVisibilityTitle(raw))"
                : AyuPreferencesLabels.contextMenuVisibilityTitle(raw)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.showMessageDetailsInContextMenu = raw }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        self.configurePopover(for: sheet, sourceIndexPath: sourceIndexPath)
        self.present(sheet, animated: true)
    }

    private func presentAddFilterContextMenuVisibilityPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: AyuLocalization.string(.addFilterInContextMenu),
            message: AyuUIL10n.text(
                en: "Control when \"Add Filter\" appears in the chat message context menu.",
                zhHans: "控制在聊天消息长按菜单中何时显示「添加过滤」。",
                ru: "Управляет отображением «Добавить фильтр» в контекстном меню чата."
            ),
            preferredStyle: .actionSheet
        )
        sheet.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        for raw in [0, 1, 2] {
            let isSelected = self.configuration.showAddFilterInContextMenu == raw
            let title = isSelected
                ? "✓ \(AyuPreferencesLabels.contextMenuVisibilityTitle(raw))"
                : AyuPreferencesLabels.contextMenuVisibilityTitle(raw)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.showAddFilterInContextMenu = raw }
            })
        }
        sheet.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        self.configurePopover(for: sheet, sourceIndexPath: sourceIndexPath)
        self.present(sheet, animated: true)
    }

    private func presentMarkEditor(
        title: String,
        message: String,
        currentValue: String,
        defaultValue: String,
        onSave: @escaping (String) -> Void
    ) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.text = currentValue
            textField.placeholder = defaultValue
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(
            UIAlertAction(
                title: "\(AyuLocalization.string(.deepLFormalityDefault)) (\(defaultValue))",
                style: .default
            ) { _ in
                onSave(defaultValue)
            }
        )
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.save), style: .default) { [weak alert] _ in
            let nextText = alert?.textFields?.first?.text ?? ""
            onSave(nextText)
        })
        self.present(alert, animated: true)
    }

    private func presentClearHistoryConfirmation() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.clearSavedHistoryConfirmTitle),
            message: AyuLocalization.string(.clearSavedHistoryConfirmMessage),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.clear), style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            do {
                try AyuHistoryManager.shared.clearAllHistory(
                    userId: self.numericUserId,
                    includeMedia: true
                )
                self.refreshStorageStats()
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

    private func exportBackupJSON(sourceIndexPath: IndexPath) {
        do {
            let data = try AyuBackupCodec.exportDiffJSON(
                from: self.configuration,
                prettyPrinted: true
            )
            guard let jsonString = String(data: data, encoding: .utf8) else {
                AyuToastHelper.show(
                    message: AyuUIL10n.text(
                        en: "Backup encoding failed",
                        zhHans: "备份编码失败",
                        ru: "Ошибка кодирования резервной копии"
                    ),
                    in: self,
                    palette: self.palette
                )
                return
            }

            UIPasteboard.general.string = jsonString
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()

            var activityItems: [Any] = [jsonString]
            let tempFileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(AyuBackupCodec.defaultFilename, isDirectory: false)
            if (try? data.write(to: tempFileURL, options: .atomic)) != nil {
                activityItems = [tempFileURL]
            }

            let activityVC = UIActivityViewController(
                activityItems: activityItems,
                applicationActivities: nil
            )
            if let popover = activityVC.popoverPresentationController {
                if let cell = self.tableView.cellForRow(at: sourceIndexPath) {
                    popover.sourceView = cell
                    popover.sourceRect = cell.bounds
                } else {
                    popover.sourceView = self.view
                    popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1.0, height: 1.0)
                }
            }
            self.present(activityVC, animated: true)
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "Backup JSON copied to clipboard",
                    zhHans: "设置备份 JSON 已复制到剪贴板",
                    ru: "JSON резервной копии скопирован"
                ),
                in: self,
                palette: self.palette
            )
        } catch {
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "Failed to export backup",
                    zhHans: "导出备份失败",
                    ru: "Не удалось экспортировать резервную копию"
                ),
                in: self,
                palette: self.palette
            )
        }
    }

    private func presentImportBackupAlert() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.importSettingsBackup),
            message: AyuUIL10n.text(
                en: "Paste a v1 AyuGram JSON backup below or import directly from clipboard.",
                zhHans: "在下方粘贴 v1 格式的 AyuGram 设置 JSON 备份，或直接从剪贴板导入。",
                ru: "Вставьте резервную копию настроек AyuGram (v1 JSON) ниже или импортируйте из буфера обмена."
            ),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addTextField { textField in
            textField.placeholder = "{\"schemaVersion\": 1, \"settings\": { ... }}"
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(
            UIAlertAction(
                title: AyuUIL10n.text(
                    en: "Import from Clipboard",
                    zhHans: "从剪贴板导入",
                    ru: "Импорт из буфера"
                ),
                style: .default
            ) { [weak self] _ in
                guard let self = self else {
                    return
                }
                let pasted = UIPasteboard.general.string ?? ""
                self.applyImportedBackup(jsonString: pasted)
            }
        )
        alert.addAction(
            UIAlertAction(
                title: AyuUIL10n.text(en: "Import", zhHans: "导入", ru: "Импорт"),
                style: .default
            ) { [weak self, weak alert] _ in
                guard let self = self else {
                    return
                }
                let text = alert?.textFields?.first?.text ?? ""
                self.applyImportedBackup(jsonString: text)
            }
        )
        self.present(alert, animated: true)
    }

    private func applyImportedBackup(jsonString: String) {
        let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            AyuToastHelper.show(
                message: AyuUIL10n.text(
                    en: "Backup JSON is empty",
                    zhHans: "备份 JSON 为空",
                    ru: "JSON резервной копии пуст"
                ),
                in: self,
                palette: self.palette
            )
            return
        }
        do {
            let imported = try AyuBackupCodec.importBackup(from: trimmed)
            try AyuSettingsManager.shared.replaceConfiguration(imported)
            AyuToastHelper.show(
                message: AyuLocalization.string(.backupImported),
                in: self,
                palette: self.palette
            )
        } catch let codecError as AyuBackupCodecError {
            let reason: String
            switch codecError {
            case .payloadTooLarge:
                reason = AyuUIL10n.text(
                    en: "Backup file exceeds 5 MB limit.",
                    zhHans: "备份文件超过 5 MB 限制。",
                    ru: "Размер файла резервной копии превышает 5 МБ."
                )
            case .invalidJSON:
                reason = AyuUIL10n.text(
                    en: "The provided text is not valid JSON.",
                    zhHans: "提供的内容不是有效的 JSON 格式。",
                    ru: "Указанный текст не является корректным JSON."
                )
            case .rootNotObject:
                reason = AyuUIL10n.text(
                    en: "Backup JSON root must be an object.",
                    zhHans: "备份 JSON 的根节点必须是一个对象。",
                    ru: "Корневой элемент JSON должен быть объектом."
                )
            case .invalidSchemaVersion:
                reason = AyuUIL10n.text(
                    en: "Unsupported backup schemaVersion (expected 1).",
                    zhHans: "不支持的备份 schemaVersion（应为 1）。",
                    ru: "Неподдерживаемая версия схемы резервной копии (ожидается 1)."
                )
            case .settingsNotObject:
                reason = AyuUIL10n.text(
                    en: "Backup \"settings\" field must be an object.",
                    zhHans: "备份中的 \"settings\" 字段必须是一个对象。",
                    ru: "Поле \"settings\" в резервной копии должно быть объектом."
                )
            case .encodingFailed:
                reason = AyuUIL10n.text(
                    en: "Failed to encode sanitized settings.",
                    zhHans: "设置编码失败。",
                    ru: "Не удалось закодировать настройки."
                )
            }
            let errorAlert = UIAlertController(
                title: AyuLocalization.string(.backupImportFailed),
                message: reason,
                preferredStyle: .alert
            )
            errorAlert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
            errorAlert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
            self.present(errorAlert, animated: true)
        } catch {
            let errorAlert = UIAlertController(
                title: AyuLocalization.string(.backupImportFailed),
                message: AyuUIL10n.text(
                    en: "Could not apply imported configuration.",
                    zhHans: "无法应用导入的配置。",
                    ru: "Не удалось применить импортированную конфигурацию."
                ),
                preferredStyle: .alert
            )
            errorAlert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
            errorAlert.addAction(UIAlertAction(title: AyuLocalization.string(.ok), style: .default))
            self.present(errorAlert, animated: true)
        }
    }

    private func presentResetSettingsConfirmation() {
        let alert = UIAlertController(
            title: AyuLocalization.string(.resetSettingsConfirmTitle),
            message: AyuLocalization.string(.resetSettingsConfirmMessage),
            preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: AyuLocalization.string(.reset), style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            do {
                try AyuSettingsManager.shared.resetToDefaults()
                AyuToastHelper.show(
                    message: AyuLocalization.string(.settingsResetDone),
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
}

// MARK: - Private Cells

private final class AyuMasterGhostCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let badgeLabel = UILabel()
    private let chevronView = UIImageView()
    private let toggleSwitch = UISwitch()
    private var onToggle: ((Bool) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        self.titleLabel.text = "Ghost Mode"

        self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.subtitleLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        self.subtitleLabel.numberOfLines = 0

        self.badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        self.badgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .bold)
        self.badgeLabel.textAlignment = .center
        self.badgeLabel.layer.cornerRadius = 10.0
        self.badgeLabel.layer.masksToBounds = true
        self.badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        self.chevronView.translatesAutoresizingMaskIntoConstraints = false
        self.chevronView.contentMode = .scaleAspectFit
        self.chevronView.setContentHuggingPriority(.required, for: .horizontal)
        self.chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        self.toggleSwitch.translatesAutoresizingMaskIntoConstraints = false
        self.toggleSwitch.addTarget(self, action: #selector(self.switchChanged), for: .valueChanged)
        self.toggleSwitch.setContentHuggingPriority(.required, for: .horizontal)
        self.toggleSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleRow = UIStackView(arrangedSubviews: [self.titleLabel, self.badgeLabel, self.chevronView])
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 8.0

        let leftStack = UIStackView(arrangedSubviews: [titleRow, self.subtitleLabel])
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftStack.axis = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 4.0

        self.contentView.addSubview(leftStack)
        self.contentView.addSubview(self.toggleSwitch)

        NSLayoutConstraint.activate([
            leftStack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 12.0),
            leftStack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -12.0),
            leftStack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: self.toggleSwitch.leadingAnchor, constant: -12.0),

            self.badgeLabel.heightAnchor.constraint(equalToConstant: 20.0),
            self.badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 36.0),

            self.chevronView.widthAnchor.constraint(equalToConstant: 12.0),
            self.chevronView.heightAnchor.constraint(equalToConstant: 12.0),

            self.toggleSwitch.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.toggleSwitch.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        summary: AyuGhostSummaryPresentation,
        isExpanded: Bool,
        palette: AyuThemePalette,
        onToggle: @escaping (Bool) -> Void
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = AyuLocalization.string(.ghostModeTitle)
        self.titleLabel.textColor = palette.primaryTextColor
        self.subtitleLabel.text = summary.statusSubtitle
        self.subtitleLabel.textColor = palette.secondaryTextColor

        self.badgeLabel.text = " \(summary.badgeText) "
        if summary.activeCount > 0 {
            self.badgeLabel.textColor = palette.accentColor
            self.badgeLabel.backgroundColor = palette.accentColor.withAlphaComponent(0.15)
        } else {
            self.badgeLabel.textColor = palette.secondaryTextColor
            self.badgeLabel.backgroundColor = palette.secondaryTextColor.withAlphaComponent(0.14)
        }

        let symbolName = isExpanded ? "chevron.down" : "chevron.right"
        self.chevronView.image = UIImage(systemName: symbolName)
        self.chevronView.tintColor = palette.secondaryTextColor

        self.toggleSwitch.onTintColor = palette.accentColor
        self.toggleSwitch.isOn = summary.isGhostModeActive
        self.onToggle = onToggle
    }

    @objc private func switchChanged() {
        self.onToggle?(self.toggleSwitch.isOn)
    }
}

private final class AyuGhostFlagCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let lockButton = UIButton(type: .system)
    private let toggleSwitch = UISwitch()
    private var onToggle: ((Bool) -> Void)?
    private var onToggleLock: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.selectionStyle = .none

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 1

        self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.subtitleLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        self.subtitleLabel.numberOfLines = 0

        self.lockButton.translatesAutoresizingMaskIntoConstraints = false
        self.lockButton.layer.cornerRadius = 14.0
        self.lockButton.layer.masksToBounds = true
        self.lockButton.addTarget(self, action: #selector(self.lockTapped), for: .touchUpInside)
        self.lockButton.setContentHuggingPriority(.required, for: .horizontal)
        self.lockButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        self.toggleSwitch.translatesAutoresizingMaskIntoConstraints = false
        self.toggleSwitch.addTarget(self, action: #selector(self.switchChanged), for: .valueChanged)
        self.toggleSwitch.setContentHuggingPriority(.required, for: .horizontal)
        self.toggleSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)

        let textStack = UIStackView(arrangedSubviews: [self.titleLabel, self.subtitleLabel])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2.0

        self.contentView.addSubview(textStack)
        self.contentView.addSubview(self.lockButton)
        self.contentView.addSubview(self.toggleSwitch)

        NSLayoutConstraint.activate([
            textStack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            textStack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0),
            textStack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor, constant: 12.0),
            textStack.trailingAnchor.constraint(equalTo: self.lockButton.leadingAnchor, constant: -10.0),

            self.lockButton.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.lockButton.trailingAnchor.constraint(equalTo: self.toggleSwitch.leadingAnchor, constant: -10.0),
            self.lockButton.widthAnchor.constraint(equalToConstant: 32.0),
            self.lockButton.heightAnchor.constraint(equalToConstant: 32.0),

            self.toggleSwitch.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.toggleSwitch.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        flag: AyuGhostFlagRowPresentation,
        palette: AyuThemePalette,
        onToggle: @escaping (Bool) -> Void,
        onToggleLock: @escaping () -> Void
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = flag.title
        self.titleLabel.textColor = palette.primaryTextColor
        self.subtitleLabel.text = flag.subtitle
        self.subtitleLabel.textColor = palette.secondaryTextColor

        let lockSymbol = flag.isLocked ? "lock.fill" : "lock.open"
        self.lockButton.setImage(UIImage(systemName: lockSymbol), for: .normal)
        self.lockButton.tintColor = flag.isLocked ? palette.accentColor : palette.secondaryTextColor
        self.lockButton.backgroundColor = flag.isLocked
            ? palette.accentColor.withAlphaComponent(0.14)
            : palette.secondaryTextColor.withAlphaComponent(0.10)
        self.lockButton.accessibilityLabel = flag.isLocked
            ? AyuUIL10n.format(en: "Unlock %@", zhHans: "解锁 %@", ru: "Разблокировать %@", flag.title)
            : AyuUIL10n.format(en: "Lock %@", zhHans: "锁定 %@", ru: "Закрепить %@", flag.title)

        self.toggleSwitch.onTintColor = palette.accentColor
        self.toggleSwitch.isOn = flag.isEnabled
        self.onToggle = onToggle
        self.onToggleLock = onToggleLock
    }

    @objc private func switchChanged() {
        self.onToggle?(self.toggleSwitch.isOn)
    }

    @objc private func lockTapped() {
        self.onToggleLock?()
    }
}

private final class AyuToggleCell: UITableViewCell {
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
        palette: AyuThemePalette,
        onToggle: @escaping (Bool) -> Void
    ) {
        self.backgroundColor = palette.sectionBackgroundColor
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
        self.toggleSwitch.onTintColor = palette.accentColor
        self.toggleSwitch.isOn = isOn
        self.onToggle = onToggle
    }

    @objc private func switchChanged() {
        self.onToggle?(self.toggleSwitch.isOn)
    }
}

private final class AyuValueCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 0

        self.valueLabel.translatesAutoresizingMaskIntoConstraints = false
        self.valueLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.valueLabel.textAlignment = .right
        self.valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        self.contentView.addSubview(self.titleLabel)
        self.contentView.addSubview(self.valueLabel)

        NSLayoutConstraint.activate([
            self.titleLabel.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 12.0),
            self.titleLabel.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -12.0),
            self.titleLabel.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            self.titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: self.valueLabel.leadingAnchor, constant: -12.0),

            self.valueLabel.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
            self.valueLabel.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, value: String, showsDisclosure: Bool, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.accessoryType = showsDisclosure ? .disclosureIndicator : .none
        self.titleLabel.text = title
        self.titleLabel.textColor = palette.primaryTextColor
        self.valueLabel.text = value
        self.valueLabel.textColor = palette.secondaryTextColor
    }
}

private final class AyuActionCell: UITableViewCell {
    private let titleLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.numberOfLines = 1

        self.contentView.addSubview(self.titleLabel)

        NSLayoutConstraint.activate([
            self.titleLabel.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 12.0),
            self.titleLabel.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -12.0),
            self.titleLabel.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            self.titleLabel.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, isDestructive: Bool, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = title
        self.titleLabel.textColor = isDestructive ? palette.destructiveColor : palette.accentColor
    }
}

private final class AyuStorageStatsCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let summaryLabel = UILabel()
    private let detailLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.selectionStyle = .none

        self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.titleLabel.text = "Local Archive Storage"

        self.summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        self.summaryLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .medium)

        self.detailLabel.translatesAutoresizingMaskIntoConstraints = false
        self.detailLabel.font = UIFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
        self.detailLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [self.titleLabel, self.summaryLabel, self.detailLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 4.0

        self.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            stack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0),
            stack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(stats: AyuStorageStatsPresentation, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.titleLabel.text = AyuUIL10n.text(
            en: "Local Archive Storage",
            zhHans: "本地归档存储",
            ru: "Локальный архив"
        )
        self.titleLabel.textColor = palette.primaryTextColor
        self.summaryLabel.text = stats.summaryText
        self.summaryLabel.textColor = palette.accentColor
        self.detailLabel.text = stats.detailText
        self.detailLabel.textColor = palette.secondaryTextColor
    }
}

private final class AyuMarksPreviewCell: UITableViewCell {
    private let headerLabel = UILabel()
    private let deletedBubble = UIView()
    private let deletedTextLabel = UILabel()
    private let deletedTimestampLabel = UILabel()
    private let editedBubble = UIView()
    private let editedTextLabel = UILabel()
    private let editedTimestampLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.selectionStyle = .none

        self.headerLabel.translatesAutoresizingMaskIntoConstraints = false
        self.headerLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
        self.headerLabel.text = "LIVE MARKS PREVIEW"

        Self.setupBubble(
            bubble: self.deletedBubble,
            textLabel: self.deletedTextLabel,
            timestampLabel: self.deletedTimestampLabel
        )
        Self.setupBubble(
            bubble: self.editedBubble,
            textLabel: self.editedTextLabel,
            timestampLabel: self.editedTimestampLabel
        )

        let stack = UIStackView(arrangedSubviews: [self.headerLabel, self.deletedBubble, self.editedBubble])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 8.0

        self.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 12.0),
            stack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -12.0),
            stack.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func setupBubble(bubble: UIView, textLabel: UILabel, timestampLabel: UILabel) {
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.layer.cornerRadius = 14.0
        bubble.layer.masksToBounds = true

        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.font = UIFont.systemFont(ofSize: 14.0, weight: .regular)
        textLabel.numberOfLines = 0

        timestampLabel.translatesAutoresizingMaskIntoConstraints = false
        timestampLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        timestampLabel.textAlignment = .right

        let innerStack = UIStackView(arrangedSubviews: [textLabel, timestampLabel])
        innerStack.translatesAutoresizingMaskIntoConstraints = false
        innerStack.axis = .vertical
        innerStack.spacing = 4.0

        bubble.addSubview(innerStack)
        NSLayoutConstraint.activate([
            innerStack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9.0),
            innerStack.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -8.0),
            innerStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 12.0),
            innerStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -12.0),
        ])
    }

    func configure(preview: AyuMarksPreviewPresentation, palette: AyuThemePalette) {
        self.backgroundColor = palette.sectionBackgroundColor
        self.headerLabel.text = AyuUIL10n.text(
            en: "LIVE MARKS PREVIEW",
            zhHans: "实时标记预览",
            ru: "ПРЕДПРОСМОТР МЕТОК"
        )
        self.headerLabel.textColor = palette.secondaryTextColor

        let bubbleFill = palette.isDark
            ? UIColor(white: 1.0, alpha: 0.08)
            : palette.accentColor.withAlphaComponent(0.09)

        self.deletedBubble.backgroundColor = bubbleFill
        self.deletedBubble.alpha = CGFloat(preview.deletedBubbleAlpha)
        self.deletedTextLabel.text = preview.deletedSampleText
        self.deletedTextLabel.textColor = palette.primaryTextColor
        self.deletedTimestampLabel.text = preview.deletedTimestampLine
        self.deletedTimestampLabel.textColor = palette.secondaryTextColor

        self.editedBubble.backgroundColor = bubbleFill
        self.editedBubble.alpha = 1.0
        self.editedTextLabel.text = preview.editedSampleText
        self.editedTextLabel.textColor = palette.primaryTextColor
        self.editedTimestampLabel.text = preview.editedTimestampLine
        self.editedTimestampLabel.textColor = palette.accentColor
    }
}
#endif
