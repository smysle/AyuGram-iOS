import AyuCore
import AyuSettings
import Foundation

// MARK: - Ghost Mode X/5 Summary Presentation

public enum AyuGhostFlagKind: String, CaseIterable, Equatable, Sendable {
    case dontReadMessages
    case dontSendOnline
    case dontSendTyping
    case dontReadStories
    case sendOfflineAfterOnline
}

public struct AyuGhostFlagRowPresentation: Equatable, Sendable {
    public let kind: AyuGhostFlagKind
    public let title: String
    public let subtitle: String
    public let isEnabled: Bool
    public let isLocked: Bool

    public init(
        kind: AyuGhostFlagKind,
        title: String,
        subtitle: String,
        isEnabled: Bool,
        isLocked: Bool
    ) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.isEnabled = isEnabled
        self.isLocked = isLocked
    }
}

/// Pure Foundation presentation model for the Nagram-inspired expandable Ghost Mode `X/5` header
/// and its 5 lockable core sub-flags.
public struct AyuGhostSummaryPresentation: Equatable, Sendable {
    public static let totalFlagCount: Int = 5

    public let resolvedAccountKey: String
    public let useGlobalGhostMode: Bool
    public let isGhostModeActive: Bool
    public let activeCount: Int
    public let totalCount: Int
    public let badgeText: String
    public let statusSubtitle: String
    public let flags: [AyuGhostFlagRowPresentation]
    public let markReadAfterAction: Bool
    public let useScheduledMessages: Bool
    public let sendWithoutSound: AyuSendWithoutSoundOption

    public init(
        resolvedAccountKey: String,
        useGlobalGhostMode: Bool,
        isGhostModeActive: Bool,
        activeCount: Int,
        totalCount: Int = AyuGhostSummaryPresentation.totalFlagCount,
        badgeText: String,
        statusSubtitle: String,
        flags: [AyuGhostFlagRowPresentation],
        markReadAfterAction: Bool,
        useScheduledMessages: Bool,
        sendWithoutSound: AyuSendWithoutSoundOption
    ) {
        self.resolvedAccountKey = resolvedAccountKey
        self.useGlobalGhostMode = useGlobalGhostMode
        self.isGhostModeActive = isGhostModeActive
        self.activeCount = activeCount
        self.totalCount = totalCount
        self.badgeText = badgeText
        self.statusSubtitle = statusSubtitle
        self.flags = flags
        self.markReadAfterAction = markReadAfterAction
        self.useScheduledMessages = useScheduledMessages
        self.sendWithoutSound = sendWithoutSound
    }

    public static func make(
        configuration: AyuConfiguration,
        accountUserId: String
    ) -> AyuGhostSummaryPresentation {
        let evaluation = AyuGhostPolicy.evaluate(
            configuration: configuration,
            accountUserId: accountUserId
        )
        let settings = evaluation.settings
        let activeCount = AyuGhostPolicy.activeGhostFlagCount(settings)
        let badgeText = "\(activeCount)/\(Self.totalFlagCount)"

        let statusSubtitle: String
        if evaluation.isGhostModeActive {
            if activeCount == Self.totalFlagCount {
                statusSubtitle = "Active — all \(Self.totalFlagCount) protections enabled"
            } else {
                statusSubtitle = "Active (\(badgeText), locked flags preserved)"
            }
        } else if activeCount > 0 {
            statusSubtitle = "Partial (\(badgeText) protections active)"
        } else {
            statusSubtitle = "Off — normal Telegram presence"
        }

        let flags: [AyuGhostFlagRowPresentation] = [
            AyuGhostFlagRowPresentation(
                kind: .dontReadMessages,
                title: "Don't Read Messages",
                subtitle: "Suppress outgoing read receipts while clearing locally",
                isEnabled: !settings.sendReadMessages,
                isLocked: settings.sendReadMessagesLocked
            ),
            AyuGhostFlagRowPresentation(
                kind: .dontSendOnline,
                title: "Don't Send Online",
                subtitle: "Suppress online presence packets",
                isEnabled: !settings.sendOnlinePackets,
                isLocked: settings.sendOnlinePacketsLocked
            ),
            AyuGhostFlagRowPresentation(
                kind: .dontSendTyping,
                title: "Don't Send Typing/Upload",
                subtitle: "Hide typing, recording, and upload indicators",
                isEnabled: !settings.sendUploadProgress,
                isLocked: settings.sendUploadProgressLocked
            ),
            AyuGhostFlagRowPresentation(
                kind: .dontReadStories,
                title: "Don't Read Stories",
                subtitle: "View stories without marking them seen",
                isEnabled: !settings.sendReadStories,
                isLocked: settings.sendReadStoriesLocked
            ),
            AyuGhostFlagRowPresentation(
                kind: .sendOfflineAfterOnline,
                title: "Send Offline After Online",
                subtitle: "Send offline status shortly after going online",
                isEnabled: settings.sendOfflinePacketAfterOnline,
                isLocked: settings.sendOfflinePacketAfterOnlineLocked
            ),
        ]

        let silentOption = AyuSendWithoutSoundOption(rawValue: settings.sendWithoutSound) ?? .never

        return AyuGhostSummaryPresentation(
            resolvedAccountKey: evaluation.resolvedAccountKey,
            useGlobalGhostMode: configuration.useGlobalGhostMode,
            isGhostModeActive: evaluation.isGhostModeActive,
            activeCount: activeCount,
            totalCount: Self.totalFlagCount,
            badgeText: badgeText,
            statusSubtitle: statusSubtitle,
            flags: flags,
            markReadAfterAction: settings.markReadAfterAction,
            useScheduledMessages: settings.useScheduledMessages,
            sendWithoutSound: silentOption
        )
    }

    /// Returns a mutated copy of `settings` with the given ghost flag set to `enabled`
    /// (`enabled == true` means ghost protection is active for that flag).
    public static func settingFlag(
        _ kind: AyuGhostFlagKind,
        enabled: Bool,
        in settings: AyuGhostModeAccountSettings
    ) -> AyuGhostModeAccountSettings {
        var next = settings
        switch kind {
        case .dontReadMessages:
            next.sendReadMessages = !enabled
        case .dontSendOnline:
            next.sendOnlinePackets = !enabled
        case .dontSendTyping:
            next.sendUploadProgress = !enabled
        case .dontReadStories:
            next.sendReadStories = !enabled
        case .sendOfflineAfterOnline:
            next.sendOfflinePacketAfterOnline = enabled
        }
        return next
    }

    /// Returns a mutated copy of `settings` with the lock state for `kind` toggled.
    public static func togglingLock(
        _ kind: AyuGhostFlagKind,
        in settings: AyuGhostModeAccountSettings
    ) -> AyuGhostModeAccountSettings {
        var next = settings
        switch kind {
        case .dontReadMessages:
            next.sendReadMessagesLocked.toggle()
        case .dontSendOnline:
            next.sendOnlinePacketsLocked.toggle()
        case .dontSendTyping:
            next.sendUploadProgressLocked.toggle()
        case .dontReadStories:
            next.sendReadStoriesLocked.toggle()
        case .sendOfflineAfterOnline:
            next.sendOfflinePacketAfterOnlineLocked.toggle()
        }
        return next
    }
}

// MARK: - Live Message Marks Preview Presentation

/// Pure Foundation presentation model for the live Anti-Delete & Edited Marks preview cell.
public struct AyuMarksPreviewPresentation: Equatable, Sendable {
    public static let semiTransparentAlpha: Double = 0.55

    public let deletedSampleText: String
    public let deletedTimestampLine: String
    public let deletedBubbleAlpha: Double
    public let editedSampleText: String
    public let editedTimestampLine: String
    public let deletedMark: String
    public let editedMark: String
    public let semiTransparentDeletedMessages: Bool
    public let showMessageSeconds: Bool

    public init(
        deletedSampleText: String,
        deletedTimestampLine: String,
        deletedBubbleAlpha: Double,
        editedSampleText: String,
        editedTimestampLine: String,
        deletedMark: String,
        editedMark: String,
        semiTransparentDeletedMessages: Bool,
        showMessageSeconds: Bool
    ) {
        self.deletedSampleText = deletedSampleText
        self.deletedTimestampLine = deletedTimestampLine
        self.deletedBubbleAlpha = deletedBubbleAlpha
        self.editedSampleText = editedSampleText
        self.editedTimestampLine = editedTimestampLine
        self.deletedMark = deletedMark
        self.editedMark = editedMark
        self.semiTransparentDeletedMessages = semiTransparentDeletedMessages
        self.showMessageSeconds = showMessageSeconds
    }

    public static func make(
        configuration: AyuConfiguration,
        sampleDeletedTime: String = "14:32",
        sampleDeletedTimeWithSeconds: String = "14:32:08",
        sampleEditedTime: String = "14:35",
        sampleEditedTimeWithSeconds: String = "14:35:42"
    ) -> AyuMarksPreviewPresentation {
        let deletedTime = configuration.showMessageSeconds ? sampleDeletedTimeWithSeconds : sampleDeletedTime
        let editedTime = configuration.showMessageSeconds ? sampleEditedTimeWithSeconds : sampleEditedTime

        let trimmedDeletedMark = configuration.deletedMark.trimmingCharacters(in: .whitespacesAndNewlines)
        let deletedLine = trimmedDeletedMark.isEmpty ? deletedTime : "\(trimmedDeletedMark) \(deletedTime)"

        let trimmedEditedMark = configuration.editedMark.trimmingCharacters(in: .whitespacesAndNewlines)
        let editedLine = trimmedEditedMark.isEmpty ? editedTime : "\(trimmedEditedMark) \(editedTime)"

        return AyuMarksPreviewPresentation(
            deletedSampleText: "This message was deleted by the sender.",
            deletedTimestampLine: deletedLine,
            deletedBubbleAlpha: configuration.semiTransparentDeletedMessages ? Self.semiTransparentAlpha : 1.0,
            editedSampleText: "Edited message with saved revision history.",
            editedTimestampLine: editedLine,
            deletedMark: configuration.deletedMark,
            editedMark: configuration.editedMark,
            semiTransparentDeletedMessages: configuration.semiTransparentDeletedMessages,
            showMessageSeconds: configuration.showMessageSeconds
        )
    }
}

// MARK: - Storage Stats Presentation

/// Human-readable storage summary for the SQLCipher history database and archived media directory.
public struct AyuStorageStatsPresentation: Equatable, Sendable {
    public let deletedCount: Int
    public let editedCount: Int
    public let databaseSizeBytes: Int64
    public let mediaArchiveSizeBytes: Int64
    public let totalSizeBytes: Int64
    public let databaseSizeText: String
    public let mediaArchiveSizeText: String
    public let totalSizeText: String
    public let summaryText: String
    public let detailText: String

    public init(
        deletedCount: Int,
        editedCount: Int,
        databaseSizeBytes: Int64,
        mediaArchiveSizeBytes: Int64,
        totalSizeBytes: Int64,
        databaseSizeText: String,
        mediaArchiveSizeText: String,
        totalSizeText: String,
        summaryText: String,
        detailText: String
    ) {
        self.deletedCount = deletedCount
        self.editedCount = editedCount
        self.databaseSizeBytes = databaseSizeBytes
        self.mediaArchiveSizeBytes = mediaArchiveSizeBytes
        self.totalSizeBytes = totalSizeBytes
        self.databaseSizeText = databaseSizeText
        self.mediaArchiveSizeText = mediaArchiveSizeText
        self.totalSizeText = totalSizeText
        self.summaryText = summaryText
        self.detailText = detailText
    }

    public static func make(
        stats: AyuHistoryStats,
        mediaArchiveSizeBytes: Int64
    ) -> AyuStorageStatsPresentation {
        let clampedDb = max(Int64(0), stats.databaseSizeBytes)
        let clampedMedia = max(Int64(0), mediaArchiveSizeBytes)
        let total = clampedDb + clampedMedia

        let dbText = AyuMessageDetailsBuilder.formatByteCount(clampedDb)
        let mediaText = AyuMessageDetailsBuilder.formatByteCount(clampedMedia)
        let totalText = AyuMessageDetailsBuilder.formatByteCount(total)

        let summary = "\(stats.deletedCount) deleted • \(stats.editedCount) edited"
        let detail = "DB \(dbText) • Media \(mediaText) • Total \(totalText)"

        return AyuStorageStatsPresentation(
            deletedCount: stats.deletedCount,
            editedCount: stats.editedCount,
            databaseSizeBytes: clampedDb,
            mediaArchiveSizeBytes: clampedMedia,
            totalSizeBytes: total,
            databaseSizeText: dbText,
            mediaArchiveSizeText: mediaText,
            totalSizeText: totalText,
            summaryText: summary,
            detailText: detail
        )
    }
}

// MARK: - Option Labels

public enum AyuPreferencesLabels {
    public static func sendWithoutSoundTitle(_ option: AyuSendWithoutSoundOption) -> String {
        switch option {
        case .never:
            return "Never"
        case .inGhostMode:
            return "In Ghost Mode"
        case .always:
            return "Always"
        }
    }

    public static func peerIdDisplayTitle(_ value: Int) -> String {
        switch AyuPeerIdDisplay(rawValue: value) ?? .botApi {
        case .hidden:
            return "Hidden"
        case .telegramApi:
            return "Telegram API"
        case .botApi:
            return "Bot API"
        }
    }

    public static func contextMenuVisibilityTitle(_ value: Int) -> String {
        switch value {
        case 0:
            return "Hidden"
        case 1:
            return "Visible"
        case 2:
            return "Extended"
        default:
            return "Extended"
        }
    }
}

// MARK: - Edit History & Deleted Archive Presentations

public struct AyuEditRevisionRowPresentation: Equatable, Sendable {
    public let title: String
    public let timestampText: String
    public let bodyText: String
    public let isCurrent: Bool

    public init(
        title: String,
        timestampText: String,
        bodyText: String,
        isCurrent: Bool
    ) {
        self.title = title
        self.timestampText = timestampText
        self.bodyText = bodyText
        self.isCurrent = isCurrent
    }
}

public enum AyuEditHistoryBuilder {
    public static func buildRows(
        revisions: [AyuStoredMessageSnapshot],
        currentText: String?,
        currentEditDate: Int64?,
        timeZone: TimeZone = .current
    ) -> [AyuEditRevisionRowPresentation] {
        let sorted = revisions.sorted { lhs, rhs in
            if lhs.entityCreateDate != rhs.entityCreateDate {
                return lhs.entityCreateDate < rhs.entityCreateDate
            }
            if lhs.editDate != rhs.editDate {
                return lhs.editDate < rhs.editDate
            }
            return lhs.date < rhs.date
        }

        var rows: [AyuEditRevisionRowPresentation] = []
        rows.reserveCapacity(sorted.count + 1)

        for (index, snapshot) in sorted.enumerated() {
            let effectiveTimestamp = snapshot.editDate > 0
                ? snapshot.editDate
                : (snapshot.entityCreateDate > 0 ? snapshot.entityCreateDate : snapshot.date)
            let timestampText = AyuMessageDetailsBuilder.formatTimestamp(effectiveTimestamp, timeZone: timeZone)
            let body = snapshot.text.isEmpty ? "(Empty text)" : snapshot.text
            rows.append(
                AyuEditRevisionRowPresentation(
                    title: "Revision \(index + 1)",
                    timestampText: timestampText,
                    bodyText: body,
                    isCurrent: false
                )
            )
        }

        if let currentText = currentText {
            let timestampText: String
            if let currentEditDate = currentEditDate, currentEditDate > 0 {
                timestampText = AyuMessageDetailsBuilder.formatTimestamp(currentEditDate, timeZone: timeZone)
            } else {
                timestampText = "Latest"
            }
            let body = currentText.isEmpty ? "(Empty text)" : currentText
            rows.append(
                AyuEditRevisionRowPresentation(
                    title: "Current Version",
                    timestampText: timestampText,
                    bodyText: body,
                    isCurrent: true
                )
            )
        }

        return rows
    }

    public static func buildCopyAllText(
        messageId: Int64,
        rows: [AyuEditRevisionRowPresentation]
    ) -> String {
        var lines: [String] = ["Edit History — Message #\(messageId)"]
        for row in rows {
            lines.append("")
            lines.append("[\(row.title)] \(row.timestampText)")
            lines.append(row.bodyText)
        }
        return lines.joined(separator: "\n")
    }
}

public struct AyuDeletedDialogRowPresentation: Equatable, Sendable {
    public let dialogId: Int64
    public let title: String
    public let subtitle: String
    public let countText: String

    public init(dialogId: Int64, title: String, subtitle: String, countText: String) {
        self.dialogId = dialogId
        self.title = title
        self.subtitle = subtitle
        self.countText = countText
    }
}

public struct AyuDeletedMessageRowPresentation: Equatable, Sendable {
    public let messageId: Int64
    public let authorTitle: String
    public let timestampText: String
    public let bodyText: String
    public let copyText: String
    public let mediaBadgeText: String?

    public init(
        messageId: Int64,
        authorTitle: String,
        timestampText: String,
        bodyText: String,
        copyText: String,
        mediaBadgeText: String?
    ) {
        self.messageId = messageId
        self.authorTitle = authorTitle
        self.timestampText = timestampText
        self.bodyText = bodyText
        self.copyText = copyText
        self.mediaBadgeText = mediaBadgeText
    }
}

public enum AyuDeletedArchiveBuilder {
    public static func buildDialogRows(
        dialogs: [(dialogId: Int64, count: Int, latestTimestamp: Int64)],
        timeZone: TimeZone = .current
    ) -> [AyuDeletedDialogRowPresentation] {
        return dialogs.map { entry in
            let kindLabel = entry.dialogId >= 0 ? "Chat" : "Group / Channel"
            let title = "\(kindLabel) \(entry.dialogId)"
            let latestText = entry.latestTimestamp > 0
                ? "Latest: \(AyuMessageDetailsBuilder.formatTimestamp(entry.latestTimestamp, timeZone: timeZone))"
                : "Saved deleted messages"
            let countLabel = entry.count == 1 ? "1 deleted" : "\(entry.count) deleted"
            return AyuDeletedDialogRowPresentation(
                dialogId: entry.dialogId,
                title: title,
                subtitle: latestText,
                countText: countLabel
            )
        }
    }

    public static func buildMessageRows(
        snapshots: [AyuStoredMessageSnapshot],
        timeZone: TimeZone = .current
    ) -> [AyuDeletedMessageRowPresentation] {
        let sorted = snapshots.sorted { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date > rhs.date
            }
            return lhs.messageId > rhs.messageId
        }
        return sorted.map { snapshot in
            let authorTitle: String
            if let authorName = snapshot.authorName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !authorName.isEmpty {
                authorTitle = authorName
            } else if snapshot.isOutgoing {
                authorTitle = "You"
            } else if snapshot.fromId != 0 {
                authorTitle = "User \(snapshot.fromId)"
            } else {
                authorTitle = "Message #\(snapshot.messageId)"
            }

            let effectiveDate = snapshot.date > 0 ? snapshot.date : snapshot.entityCreateDate
            let timestampText = AyuMessageDetailsBuilder.formatTimestamp(effectiveDate, timeZone: timeZone)

            let mediaBadgeText: String?
            if let fileName = snapshot.fileName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !fileName.isEmpty {
                mediaBadgeText = "Archived Media: \(fileName)"
            } else if let mediaPath = snapshot.mediaPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !mediaPath.isEmpty {
                let lastComponent = (mediaPath as NSString).lastPathComponent
                mediaBadgeText = lastComponent.isEmpty ? "Archived Media" : "Archived Media: \(lastComponent)"
            } else if let mediaType = snapshot.mediaType?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !mediaType.isEmpty {
                mediaBadgeText = "Media: \(mediaType)"
            } else {
                mediaBadgeText = nil
            }

            let trimmedText = snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let bodyText: String
            let copyText: String
            if !trimmedText.isEmpty {
                bodyText = snapshot.text
                copyText = snapshot.text
            } else if let mediaBadgeText = mediaBadgeText {
                bodyText = "[\(mediaBadgeText)]"
                copyText = "[\(mediaBadgeText)]"
            } else {
                bodyText = "(No text content)"
                copyText = "Message #\(snapshot.messageId)"
            }

            return AyuDeletedMessageRowPresentation(
                messageId: snapshot.messageId,
                authorTitle: authorTitle,
                timestampText: timestampText,
                bodyText: bodyText,
                copyText: copyText,
                mediaBadgeText: mediaBadgeText
            )
        }
    }
}
