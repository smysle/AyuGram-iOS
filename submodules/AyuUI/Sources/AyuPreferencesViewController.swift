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
        case antiDeleteAndHistory
        case filtersAndBlocking
        case translator
        case urlHygiene
        case chatAndInspector
        case backupAndRestore

        var headerTitle: String {
            switch self {
            case .ghostMode:
                return "Ghost Mode"
            case .antiDeleteAndHistory:
                return "Anti-Delete & Edit History"
            case .filtersAndBlocking:
                return "Filters & Blocking"
            case .translator:
                return "Translator"
            case .urlHygiene:
                return "URL Hygiene & Link Previews"
            case .chatAndInspector:
                return "Chat & Inspector"
            case .backupAndRestore:
                return "Backup & Restore"
            }
        }

        var footerTitle: String? {
            switch self {
            case .ghostMode:
                return "Tap the Ghost Mode row to expand all 5 flags. Lock individual flags to preserve them when toggling Master Ghost Mode."
            case .antiDeleteAndHistory:
                return "Deleted messages and edit revisions are stored locally in an encrypted SQLCipher database isolated from Telegram storage."
            case .filtersAndBlocking:
                return "Regex filters, shadow bans, and blocked-peer hiding run locally. When \"Apply Regex in Chats & Groups\" is off, regex filters apply only in broadcast channels."
            case .translator:
                return "Configure Google, Yandex, Apple Native, DeepL, or custom LLM providers for message translation."
            case .urlHygiene:
                return "Clean tracking query parameters and rewrite social media URLs for richer link previews."
            case .chatAndInspector:
                return "Controls Force Copy in protected chats, exact timestamp seconds, Peer ID display format, and Message Details availability in message context menus."
            case .backupAndRestore:
                return "Settings backup exports only non-default values in v1 JSON and strips all 10 secret keys. Filters backup uses v2 JSON compatible with AyuGram Desktop."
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
    private var palette: AyuThemePalette

    private var configuration: AyuConfiguration
    private var ghostSummary: AyuGhostSummaryPresentation
    private var marksPreview: AyuMarksPreviewPresentation
    private var storageStats: AyuStorageStatsPresentation
    private var filterSummary: AyuFilterSummaryPresentation
    private var urlHygieneSummary: AyuUrlHygieneSummaryPresentation
    private var isGhostFlagsExpanded: Bool = false

    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var historyObserver: NSObjectProtocol?
    private nonisolated(unsafe) var filterObserver: NSObjectProtocol?

    public init(
        accountUserId: String,
        palette: AyuThemePalette = AyuThemePalette(),
        onDismiss: (() -> Void)? = nil
    ) {
        self.accountUserId = accountUserId
        self.numericUserId = Int64(accountUserId) ?? 0
        self.palette = palette
        self.onDismiss = onDismiss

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

        super.init(style: .insetGrouped)
        self.title = "AyuGram Preferences"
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
                barButtonSystemItem: .done,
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
                message: "Could not save setting",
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
                    AyuToastHelper.show(message: "Failed to toggle Ghost Mode", in: self, palette: self.palette)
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
                ? "Shared across all accounts"
                : "Per-account (Account #\(self.accountUserId))"
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Global Ghost Mode",
                subtitle: subtitle,
                isOn: self.configuration.useGlobalGhostMode
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.useGlobalGhostMode = isOn }
            }

        case .markReadAfterAction:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Mark Read After Action",
                subtitle: "Mark chat read when sending a message or reacting",
                isOn: self.ghostSummary.markReadAfterAction
            ) { [weak self] isOn in
                self?.mutateGhostAccountSettings { $0.markReadAfterAction = isOn }
            }

        case .useScheduledMessages:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Use Scheduled Messages (+12s)",
                subtitle: "Schedule outgoing messages briefly while Ghost Mode is active",
                isOn: self.ghostSummary.useScheduledMessages
            ) { [weak self] isOn in
                self?.mutateGhostAccountSettings { $0.useScheduledMessages = isOn }
            }

        case .sendWithoutSound:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Send Without Sound",
                value: AyuPreferencesLabels.sendWithoutSoundTitle(self.ghostSummary.sendWithoutSound),
                showsDisclosure: true
            )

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
                title: "Save Deleted Messages",
                subtitle: "Preserve messages deleted by peers and display them inline",
                isOn: self.configuration.saveDeletedMessages
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveDeletedMessages = isOn }
            }

        case .saveMessagesHistory:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Save Edit History",
                subtitle: "Record previous versions whenever a message is edited",
                isOn: self.configuration.saveMessagesHistory
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMessagesHistory = isOn }
            }

        case .saveForBots:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Save for Bots",
                subtitle: "Also retain deleted messages and edits in bot chats",
                isOn: self.configuration.saveForBots
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveForBots = isOn }
            }

        case .semiTransparentDeleted:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Semi-Transparent Deleted Messages",
                subtitle: "Render saved deleted bubbles at 55% opacity",
                isOn: self.configuration.semiTransparentDeletedMessages
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.semiTransparentDeletedMessages = isOn }
            }

        case .deletedMark:
            let display = self.configuration.deletedMark.isEmpty ? "(None)" : self.configuration.deletedMark
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Deleted Mark",
                value: display,
                showsDisclosure: true
            )

        case .editedMark:
            let display = self.configuration.editedMark.isEmpty ? "(None)" : self.configuration.editedMark
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Edited Mark",
                value: display,
                showsDisclosure: true
            )

        case .saveMediaPrivateChats:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Archive Media: Private Chats",
                subtitle: nil,
                isOn: self.configuration.saveMediaInPrivateChats
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPrivateChats = isOn }
            }

        case .saveMediaPrivateGroups:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Archive Media: Private Groups",
                subtitle: nil,
                isOn: self.configuration.saveMediaInPrivateGroups
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPrivateGroups = isOn }
            }

        case .saveMediaPublicGroups:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Archive Media: Public Groups",
                subtitle: nil,
                isOn: self.configuration.saveMediaInPublicGroups
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPublicGroups = isOn }
            }

        case .saveMediaPrivateChannels:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Archive Media: Private Channels",
                subtitle: nil,
                isOn: self.configuration.saveMediaInPrivateChannels
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.saveMediaInPrivateChannels = isOn }
            }

        case .saveMediaPublicChannels:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Archive Media: Public Channels",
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
                title: "Browse Deleted Archive",
                value: "\(self.storageStats.deletedCount)",
                showsDisclosure: true
            )

        case .clearSavedHistory:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Clear Saved History",
                isDestructive: true
            )

        case .filtersEnabled:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Enable Filters",
                subtitle: "Enable regex filters, shadow bans, and blocked-user hiding",
                isOn: self.configuration.filtersEnabled
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.filtersEnabled = isOn }
            }

        case .filtersEnabledInChats:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Apply Regex in Chats & Groups",
                subtitle: "When off, regex patterns apply only in broadcast channels",
                isOn: self.configuration.filtersEnabledInChats
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.filtersEnabledInChats = isOn }
            }

        case .hideFromBlocked:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Hide Messages from Blocked Users",
                subtitle: "Hide messages and forwards authored by blocked peers",
                isOn: self.configuration.hideFromBlocked
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.hideFromBlocked = isOn }
            }

        case .hideRepliesToBlocked:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Hide Replies to Blocked Users",
                subtitle: "Also hide replies directed at blocked or shadow-banned peers",
                isOn: self.configuration.hideRepliesToBlocked
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.hideRepliesToBlocked = isOn }
            }

        case .filterZalgo:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Filter Zalgo Text",
                subtitle: "Strip excessive combining diacritics from incoming messages",
                isOn: self.configuration.filterZalgo
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.filterZalgo = isOn }
            }

        case .addFilterContextMenu:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Add Filter in Context Menu",
                value: AyuPreferencesLabels.contextMenuVisibilityTitle(
                    self.configuration.showAddFilterInContextMenu
                ),
                showsDisclosure: true
            )

        case .manageRegexFilters:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Manage Regex Filters",
                value: self.filterSummary.activeFiltersBadge,
                showsDisclosure: true
            )

        case .shadowBanList:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Shadow Ban List",
                value: self.filterSummary.shadowBanBadge,
                showsDisclosure: true
            )

        case .translationProvider:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Translation Provider",
                value: AyuTranslatorLabels.providerTitle(self.configuration.translationProvider),
                showsDisclosure: true
            )

        case .keepOriginalAfterTranslation:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Keep Original After Translation",
                subtitle: "Display translated text beneath the original message",
                isOn: self.configuration.keepOriginalAfterTranslation
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.keepOriginalAfterTranslation = isOn }
            }

        case .stripUrlTrackingParams:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Strip URL Tracking Params",
                subtitle: "Remove utm_*, fbclid, si, and similar tracking query parameters",
                isOn: self.configuration.stripUrlTrackingParams
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.stripUrlTrackingParams = isOn }
            }

        case .improveLinkPreviews:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Improve Link Previews",
                subtitle: "Rewrite supported domains (X, TikTok, Reddit, Instagram, Pixiv)",
                isOn: self.configuration.improveLinkPreviews
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.improveLinkPreviews = isOn }
            }

        case .disableOpenLinkWarning:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Disable Open Link Warning",
                subtitle: "Skip external URL confirmation alerts for safe http/https links",
                isOn: self.configuration.disableOpenLinkWarning
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.disableOpenLinkWarning = isOn }
            }

        case .linkPreviewRulesAndTester:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Link Preview Rules & Tester",
                value: self.urlHygieneSummary.activeRulesBadge,
                showsDisclosure: true
            )

        case .forceCopy:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Force Copy in Protected Chats",
                subtitle: "Allow copying text and saving media in copy-protected chats",
                isOn: self.configuration.forceCopy
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.forceCopy = isOn }
            }

        case .showMessageSeconds:
            return self.dequeueToggleCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Show Message Seconds",
                subtitle: "Display HH:mm:ss timestamps on chat messages",
                isOn: self.configuration.showMessageSeconds
            ) { [weak self] isOn in
                self?.mutateConfiguration { $0.showMessageSeconds = isOn }
            }

        case .peerIdFormat:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Peer ID Format",
                value: AyuPreferencesLabels.peerIdDisplayTitle(self.configuration.showPeerId),
                showsDisclosure: true
            )

        case .messageDetailsContextMenu:
            return self.dequeueValueCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Message Details in Context Menu",
                value: AyuPreferencesLabels.contextMenuVisibilityTitle(
                    self.configuration.showMessageDetailsInContextMenu
                ),
                showsDisclosure: true
            )

        case .exportBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Export Settings Backup (JSON)",
                isDestructive: false
            )

        case .importBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Import Settings Backup (JSON)",
                isDestructive: false
            )

        case .exportFiltersBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Export Filters Backup (v2 JSON)",
                isDestructive: false
            )

        case .importFiltersBackup:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Import Filters Backup (v2 JSON)",
                isDestructive: false
            )

        case .resetSettings:
            return self.dequeueActionCell(
                tableView: tableView,
                indexPath: indexPath,
                title: "Reset AyuGram Settings",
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
                title: "Deleted Mark",
                message: "Prefix shown before deleted message timestamps.",
                currentValue: self.configuration.deletedMark,
                defaultValue: "🧹"
            ) { [weak self] newValue in
                self?.mutateConfiguration { $0.deletedMark = newValue }
            }

        case .editedMark:
            self.presentMarkEditor(
                title: "Edited Mark",
                message: "Label shown beside edited message timestamps.",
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
            if let nav = self.navigationController {
                nav.pushViewController(archiveVC, animated: true)
            } else {
                let nav = UINavigationController(rootViewController: archiveVC)
                nav.overrideUserInterfaceStyle = self.palette.overrideUserInterfaceStyle
                self.present(nav, animated: true)
            }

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
            title: "Send Without Sound",
            message: "Choose when outgoing messages are sent silently by default.",
            preferredStyle: .actionSheet
        )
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
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        self.configurePopover(for: sheet, sourceIndexPath: sourceIndexPath)
        self.present(sheet, animated: true)
    }

    private func presentPeerIdFormatPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: "Peer ID Format",
            message: "Choose how peer IDs are formatted across AyuGram inspector and profile surfaces.",
            preferredStyle: .actionSheet
        )
        for raw in [0, 1, 2] {
            let isSelected = self.configuration.showPeerId == raw
            let title = isSelected
                ? "✓ \(AyuPreferencesLabels.peerIdDisplayTitle(raw))"
                : AyuPreferencesLabels.peerIdDisplayTitle(raw)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.showPeerId = raw }
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        self.configurePopover(for: sheet, sourceIndexPath: sourceIndexPath)
        self.present(sheet, animated: true)
    }

    private func presentContextMenuVisibilityPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: "Message Details in Context Menu",
            message: "Control when Message Details appears in the chat message context menu.",
            preferredStyle: .actionSheet
        )
        for raw in [0, 1, 2] {
            let isSelected = self.configuration.showMessageDetailsInContextMenu == raw
            let title = isSelected
                ? "✓ \(AyuPreferencesLabels.contextMenuVisibilityTitle(raw))"
                : AyuPreferencesLabels.contextMenuVisibilityTitle(raw)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.showMessageDetailsInContextMenu = raw }
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        self.configurePopover(for: sheet, sourceIndexPath: sourceIndexPath)
        self.present(sheet, animated: true)
    }

    private func presentAddFilterContextMenuVisibilityPicker(sourceIndexPath: IndexPath) {
        let sheet = UIAlertController(
            title: "Add Filter in Context Menu",
            message: "Control when \"Add Filter\" appears in the chat message context menu.",
            preferredStyle: .actionSheet
        )
        for raw in [0, 1, 2] {
            let isSelected = self.configuration.showAddFilterInContextMenu == raw
            let title = isSelected
                ? "✓ \(AyuPreferencesLabels.contextMenuVisibilityTitle(raw))"
                : AyuPreferencesLabels.contextMenuVisibilityTitle(raw)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.mutateConfiguration { $0.showAddFilterInContextMenu = raw }
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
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
        alert.addTextField { textField in
            textField.text = currentValue
            textField.placeholder = defaultValue
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Default (\(defaultValue))", style: .default) { _ in
            onSave(defaultValue)
        })
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak alert] _ in
            let nextText = alert?.textFields?.first?.text ?? ""
            onSave(nextText)
        })
        self.present(alert, animated: true)
    }

    private func presentClearHistoryConfirmation() {
        let alert = UIAlertController(
            title: "Clear Saved History?",
            message: "This permanently deletes all saved deleted messages, edit revisions, and archived media for this account.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Clear History", style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            do {
                try AyuHistoryManager.shared.clearAllHistory(
                    userId: self.numericUserId,
                    includeMedia: true
                )
                self.refreshStorageStats()
                AyuToastHelper.show(message: "Saved History Cleared", in: self, palette: self.palette)
            } catch {
                AyuToastHelper.show(message: "Failed to Clear History", in: self, palette: self.palette)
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
                AyuToastHelper.show(message: "Backup Encoding Failed", in: self, palette: self.palette)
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
            AyuToastHelper.show(message: "Backup JSON Copied to Clipboard", in: self, palette: self.palette)
        } catch {
            AyuToastHelper.show(message: "Failed to Export Backup", in: self, palette: self.palette)
        }
    }

    private func presentImportBackupAlert() {
        let alert = UIAlertController(
            title: "Import Settings Backup",
            message: "Paste a v1 AyuGram JSON backup below or import directly from clipboard.",
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.placeholder = "{\"schemaVersion\": 1, \"settings\": { ... }}"
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Import from Clipboard", style: .default) { [weak self] _ in
            guard let self = self else {
                return
            }
            let pasted = UIPasteboard.general.string ?? ""
            self.applyImportedBackup(jsonString: pasted)
        })
        alert.addAction(UIAlertAction(title: "Import", style: .default) { [weak self, weak alert] _ in
            guard let self = self else {
                return
            }
            let text = alert?.textFields?.first?.text ?? ""
            self.applyImportedBackup(jsonString: text)
        })
        self.present(alert, animated: true)
    }

    private func applyImportedBackup(jsonString: String) {
        let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            AyuToastHelper.show(message: "Backup JSON is empty", in: self, palette: self.palette)
            return
        }
        do {
            let imported = try AyuBackupCodec.importBackup(from: trimmed)
            try AyuSettingsManager.shared.replaceConfiguration(imported)
            AyuToastHelper.show(message: "Settings Backup Imported", in: self, palette: self.palette)
        } catch let codecError as AyuBackupCodecError {
            let reason: String
            switch codecError {
            case .payloadTooLarge:
                reason = "Backup file exceeds 5 MB limit."
            case .invalidJSON:
                reason = "The provided text is not valid JSON."
            case .rootNotObject:
                reason = "Backup JSON root must be an object."
            case .invalidSchemaVersion:
                reason = "Unsupported backup schemaVersion (expected 1)."
            case .settingsNotObject:
                reason = "Backup \"settings\" field must be an object."
            case .encodingFailed:
                reason = "Failed to encode sanitized settings."
            }
            let errorAlert = UIAlertController(title: "Import Failed", message: reason, preferredStyle: .alert)
            errorAlert.addAction(UIAlertAction(title: "OK", style: .default))
            self.present(errorAlert, animated: true)
        } catch {
            let errorAlert = UIAlertController(
                title: "Import Failed",
                message: "Could not apply imported configuration.",
                preferredStyle: .alert
            )
            errorAlert.addAction(UIAlertAction(title: "OK", style: .default))
            self.present(errorAlert, animated: true)
        }
    }

    private func presentResetSettingsConfirmation() {
        let alert = UIAlertController(
            title: "Reset AyuGram Settings?",
            message: "All AyuGram preferences will be restored to their default values.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Reset", style: .destructive) { [weak self] _ in
            guard let self = self else {
                return
            }
            do {
                try AyuSettingsManager.shared.resetToDefaults()
                AyuToastHelper.show(message: "Settings Reset to Defaults", in: self, palette: self.palette)
            } catch {
                AyuToastHelper.show(message: "Failed to Reset Settings", in: self, palette: self.palette)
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
            ? "Unlock \(flag.title)"
            : "Lock \(flag.title)"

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
