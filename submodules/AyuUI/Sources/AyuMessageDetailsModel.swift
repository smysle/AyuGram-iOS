import AyuSettings
import Foundation

/// Pure data payload describing a message for the tap-to-copy Message Details inspector.
/// Constructed by the host app without exposing `Postbox` or `TelegramCore` types to `AyuUI`.
public struct AyuMessageDetailsPayload: Equatable, Sendable {
    public let messageId: Int64
    public let dialogId: Int64
    public let peerTitle: String
    public let peerBareId: Int64
    public let peerBotApiId: Int64
    public let fromId: Int64?
    public let fromName: String?
    public let isBotAuthor: Bool
    public let date: Int64
    public let editDate: Int64?
    public let isScheduled: Bool
    public let isDeletedSnapshot: Bool
    public let editRevisionCount: Int
    public let forwardAuthorName: String?
    public let forwardDate: Int64?
    public let mediaFileName: String?
    public let mediaMimeType: String?
    public let mediaSizeBytes: Int64?
    public let mediaDimensions: String?
    public let mediaDurationSeconds: Double?
    public let datacenterId: Int?

    public init(
        messageId: Int64,
        dialogId: Int64,
        peerTitle: String,
        peerBareId: Int64,
        peerBotApiId: Int64,
        fromId: Int64? = nil,
        fromName: String? = nil,
        isBotAuthor: Bool = false,
        date: Int64,
        editDate: Int64? = nil,
        isScheduled: Bool = false,
        isDeletedSnapshot: Bool = false,
        editRevisionCount: Int = 0,
        forwardAuthorName: String? = nil,
        forwardDate: Int64? = nil,
        mediaFileName: String? = nil,
        mediaMimeType: String? = nil,
        mediaSizeBytes: Int64? = nil,
        mediaDimensions: String? = nil,
        mediaDurationSeconds: Double? = nil,
        datacenterId: Int? = nil
    ) {
        self.messageId = messageId
        self.dialogId = dialogId
        self.peerTitle = peerTitle
        self.peerBareId = peerBareId
        self.peerBotApiId = peerBotApiId
        self.fromId = fromId
        self.fromName = fromName
        self.isBotAuthor = isBotAuthor
        self.date = date
        self.editDate = editDate
        self.isScheduled = isScheduled
        self.isDeletedSnapshot = isDeletedSnapshot
        self.editRevisionCount = editRevisionCount
        self.forwardAuthorName = forwardAuthorName
        self.forwardDate = forwardDate
        self.mediaFileName = mediaFileName
        self.mediaMimeType = mediaMimeType
        self.mediaSizeBytes = mediaSizeBytes
        self.mediaDimensions = mediaDimensions
        self.mediaDurationSeconds = mediaDurationSeconds
        self.datacenterId = datacenterId
    }
}

public struct AyuMessageDetailRow: Equatable, Sendable {
    public let id: String
    public let title: String
    public let value: String
    public let copyValue: String
    public let isMonospaced: Bool

    public init(
        id: String,
        title: String,
        value: String,
        copyValue: String? = nil,
        isMonospaced: Bool = false
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.copyValue = copyValue ?? value
        self.isMonospaced = isMonospaced
    }
}

public struct AyuMessageDetailSection: Equatable, Sendable {
    public let id: String
    public let title: String
    public let rows: [AyuMessageDetailRow]

    public init(id: String, title: String, rows: [AyuMessageDetailRow]) {
        self.id = id
        self.title = title
        self.rows = rows
    }
}

/// Pure Foundation view-model builder for Message Details inspection and plain-text export.
public enum AyuMessageDetailsBuilder {
    /// Returns Desktop / Nagram aligned datacenter label with city name for `DC1`–`DC5`.
    public static func datacenterName(for dcId: Int) -> String {
        switch dcId {
        case 1:
            return AyuUIL10n.text(en: "DC1 — Miami", zhHans: "DC1 — 迈阿密", ru: "DC1 — Майами")
        case 2:
            return AyuUIL10n.text(en: "DC2 — Amsterdam", zhHans: "DC2 — 阿姆斯特丹", ru: "DC2 — Амстердам")
        case 3:
            return AyuUIL10n.text(en: "DC3 — Miami", zhHans: "DC3 — 迈阿密", ru: "DC3 — Майами")
        case 4:
            return AyuUIL10n.text(en: "DC4 — Amsterdam", zhHans: "DC4 — 阿姆斯特丹", ru: "DC4 — Амстердам")
        case 5:
            return AyuUIL10n.text(en: "DC5 — Singapore", zhHans: "DC5 — 新加坡", ru: "DC5 — Сингапур")
        default:
            if dcId > 0 {
                return "DC\(dcId)"
            }
            return AyuUIL10n.text(en: "Unknown", zhHans: "未知", ru: "Неизвестно")
        }
    }

    /// Formats a Unix timestamp (seconds) as `yyyy-MM-dd HH:mm:ss` using POSIX locale.
    public static func formatTimestamp(_ unixSeconds: Int64, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(unixSeconds)))
    }

    /// Formats a byte count into a human-readable string (e.g. `"1.50 MB"`).
    public static func formatByteCount(_ bytes: Int64) -> String {
        let clamped = max(Int64(0), bytes)
        if clamped < 1024 {
            return "\(clamped) B"
        }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(clamped) / 1024.0
        var unitIndex = 0
        while value >= 1024.0 && unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        return String(format: "%.2f %@", locale: Locale(identifier: "en_US_POSIX"), value, units[unitIndex])
    }

    /// Formats a media file size with raw byte count in Nagram style (e.g. `"1.50 MB (1572864 B)"`).
    public static func formatFileSize(_ bytes: Int64) -> String {
        let clamped = max(Int64(0), bytes)
        if clamped < 1024 {
            return "\(clamped) B"
        }
        return "\(Self.formatByteCount(clamped)) (\(clamped) B)"
    }

    /// Formats a media duration in seconds into `m:ss` or `h:mm:ss`.
    public static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else {
            return "0:00"
        }
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let remainingSeconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        }
        return String(format: "%d:%02d", minutes, remainingSeconds)
    }

    /// Builds grouped Message Details sections from `payload`.
    public static func buildSections(
        from payload: AyuMessageDetailsPayload,
        timeZone: TimeZone = .current
    ) -> [AyuMessageDetailSection] {
        var sections: [AyuMessageDetailSection] = []

        // 1. Message
        var messageRows: [AyuMessageDetailRow] = [
            AyuMessageDetailRow(
                id: "message_id",
                title: AyuUIL10n.text(en: "Message ID", zhHans: "消息 ID", ru: "ID сообщения"),
                value: String(payload.messageId),
                isMonospaced: true
            ),
            AyuMessageDetailRow(
                id: "dialog_id",
                title: AyuUIL10n.text(en: "Dialog ID", zhHans: "对话 ID", ru: "ID диалога"),
                value: String(payload.dialogId),
                isMonospaced: true
            ),
        ]
        if payload.isScheduled {
            messageRows.append(
                AyuMessageDetailRow(
                    id: "scheduled",
                    title: AyuUIL10n.text(en: "Scheduled", zhHans: "定时消息", ru: "Отложенное"),
                    value: AyuLocalization.string(.sideloadYes)
                )
            )
        }
        if payload.isDeletedSnapshot {
            messageRows.append(
                AyuMessageDetailRow(
                    id: "deleted_snapshot",
                    title: AyuUIL10n.text(en: "Anti-Delete", zhHans: "防撤回", ru: "Анти-удаление"),
                    value: AyuUIL10n.text(en: "Deleted Snapshot", zhHans: "已撤回快照", ru: "Снимок удалённого")
                )
            )
        }
        if payload.editRevisionCount > 0 {
            messageRows.append(
                AyuMessageDetailRow(
                    id: "edit_revisions",
                    title: AyuUIL10n.text(en: "Saved Edit Revisions", zhHans: "已保存编辑版本数", ru: "Сохранённых правок"),
                    value: String(payload.editRevisionCount),
                    isMonospaced: true
                )
            )
        }
        sections.append(
            AyuMessageDetailSection(
                id: "message",
                title: AyuUIL10n.text(en: "Message", zhHans: "消息", ru: "Сообщение"),
                rows: messageRows
            )
        )

        // 2. Peer & Author
        var peerRows: [AyuMessageDetailRow] = []
        let trimmedPeerTitle = payload.peerTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPeerTitle.isEmpty {
            peerRows.append(
                AyuMessageDetailRow(
                    id: "peer_title",
                    title: AyuUIL10n.text(en: "Chat / Peer", zhHans: "会话 / 对象", ru: "Чат / Собеседник"),
                    value: trimmedPeerTitle
                )
            )
        }
        peerRows.append(
            AyuMessageDetailRow(
                id: "peer_bare_id",
                title: AyuUIL10n.text(en: "Telegram API ID", zhHans: "Telegram API ID", ru: "Telegram API ID"),
                value: String(payload.peerBareId),
                isMonospaced: true
            )
        )
        peerRows.append(
            AyuMessageDetailRow(
                id: "peer_bot_api_id",
                title: AyuUIL10n.text(en: "Bot API ID", zhHans: "Bot API ID", ru: "Bot API ID"),
                value: String(payload.peerBotApiId),
                isMonospaced: true
            )
        )
        let botLabel = AyuUIL10n.text(en: "Bot", zhHans: "机器人", ru: "Бот")
        if let fromName = payload.fromName?.trimmingCharacters(in: .whitespacesAndNewlines), !fromName.isEmpty {
            let displayAuthor = payload.isBotAuthor ? "\(fromName) [\(botLabel)]" : fromName
            peerRows.append(
                AyuMessageDetailRow(
                    id: "from_name",
                    title: AyuUIL10n.text(en: "Author", zhHans: "发送者", ru: "Автор"),
                    value: displayAuthor,
                    copyValue: fromName
                )
            )
        } else if payload.isBotAuthor {
            peerRows.append(
                AyuMessageDetailRow(
                    id: "author_bot",
                    title: AyuUIL10n.text(en: "Author Type", zhHans: "发送者类型", ru: "Тип автора"),
                    value: botLabel
                )
            )
        }
        if let fromId = payload.fromId {
            peerRows.append(
                AyuMessageDetailRow(
                    id: "from_id",
                    title: AyuUIL10n.text(en: "Author ID", zhHans: "发送者 ID", ru: "ID автора"),
                    value: String(fromId),
                    isMonospaced: true
                )
            )
        }
        sections.append(
            AyuMessageDetailSection(
                id: "peer_author",
                title: AyuUIL10n.text(en: "Peer & Author", zhHans: "会话与作者", ru: "Чат и автор"),
                rows: peerRows
            )
        )

        // 3. Timestamps
        var timeRows: [AyuMessageDetailRow] = [
            AyuMessageDetailRow(
                id: "date",
                title: AyuUIL10n.text(en: "Date", zhHans: "时间", ru: "Дата"),
                value: Self.formatTimestamp(payload.date, timeZone: timeZone),
                isMonospaced: true
            ),
            AyuMessageDetailRow(
                id: "unix_date",
                title: AyuUIL10n.text(en: "Unix Timestamp", zhHans: "Unix 时间戳", ru: "Unix-метка"),
                value: String(payload.date),
                isMonospaced: true
            ),
        ]
        if let editDate = payload.editDate, editDate > 0 {
            timeRows.append(
                AyuMessageDetailRow(
                    id: "edit_date",
                    title: AyuUIL10n.text(en: "Edited Date", zhHans: "编辑时间", ru: "Дата изменения"),
                    value: Self.formatTimestamp(editDate, timeZone: timeZone),
                    isMonospaced: true
                )
            )
        }
        sections.append(
            AyuMessageDetailSection(
                id: "timestamps",
                title: AyuUIL10n.text(en: "Timestamps", zhHans: "时间戳", ru: "Время"),
                rows: timeRows
            )
        )

        // 4. Forwarding
        var forwardRows: [AyuMessageDetailRow] = []
        if let fwdAuthor = payload.forwardAuthorName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fwdAuthor.isEmpty {
            forwardRows.append(
                AyuMessageDetailRow(
                    id: "forward_author",
                    title: AyuUIL10n.text(en: "Original Author", zhHans: "原作者", ru: "Исходный автор"),
                    value: fwdAuthor
                )
            )
        }
        if let fwdDate = payload.forwardDate, fwdDate > 0 {
            forwardRows.append(
                AyuMessageDetailRow(
                    id: "forward_date",
                    title: AyuUIL10n.text(en: "Original Date", zhHans: "原始时间", ru: "Исходная дата"),
                    value: Self.formatTimestamp(fwdDate, timeZone: timeZone),
                    isMonospaced: true
                )
            )
        }
        if !forwardRows.isEmpty {
            sections.append(
                AyuMessageDetailSection(
                    id: "forwarding",
                    title: AyuUIL10n.text(en: "Forwarding", zhHans: "转发信息", ru: "Пересылка"),
                    rows: forwardRows
                )
            )
        }

        // 5. Media
        var mediaRows: [AyuMessageDetailRow] = []
        if let fileName = payload.mediaFileName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fileName.isEmpty {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_file_name",
                    title: AyuUIL10n.text(en: "File Name", zhHans: "文件名", ru: "Имя файла"),
                    value: fileName
                )
            )
        }
        if let mimeType = payload.mediaMimeType?.trimmingCharacters(in: .whitespacesAndNewlines),
           !mimeType.isEmpty {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_mime_type",
                    title: AyuUIL10n.text(en: "MIME Type", zhHans: "MIME 类型", ru: "MIME-тип"),
                    value: mimeType,
                    isMonospaced: true
                )
            )
        }
        if let sizeBytes = payload.mediaSizeBytes {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_size",
                    title: AyuUIL10n.text(en: "File Size", zhHans: "文件大小", ru: "Размер файла"),
                    value: Self.formatFileSize(sizeBytes),
                    isMonospaced: true
                )
            )
        }
        if let dimensions = payload.mediaDimensions?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dimensions.isEmpty {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_dimensions",
                    title: AyuUIL10n.text(en: "Dimensions", zhHans: "分辨率", ru: "Размеры"),
                    value: dimensions,
                    isMonospaced: true
                )
            )
        }
        if let duration = payload.mediaDurationSeconds, duration.isFinite, duration >= 0 {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_duration",
                    title: AyuUIL10n.text(en: "Duration", zhHans: "时长", ru: "Длительность"),
                    value: Self.formatDuration(duration),
                    isMonospaced: true
                )
            )
        }
        if !mediaRows.isEmpty {
            sections.append(
                AyuMessageDetailSection(
                    id: "media",
                    title: AyuUIL10n.text(en: "Media", zhHans: "媒体", ru: "Медиа"),
                    rows: mediaRows
                )
            )
        }

        // 6. Datacenter
        if let dcId = payload.datacenterId {
            let dcName = Self.datacenterName(for: dcId)
            let dcTitle = AyuUIL10n.text(en: "Datacenter", zhHans: "数据中心", ru: "Дата-центр")
            sections.append(
                AyuMessageDetailSection(
                    id: "datacenter",
                    title: dcTitle,
                    rows: [
                        AyuMessageDetailRow(
                            id: "datacenter_id",
                            title: dcTitle,
                            value: dcName
                        ),
                    ]
                )
            )
        }

        return sections
    }

    /// Formats all sections into a clean plain-text report for `"Copy All"`.
    public static func buildCopyAllText(
        from payload: AyuMessageDetailsPayload,
        timeZone: TimeZone = .current
    ) -> String {
        let sections = Self.buildSections(from: payload, timeZone: timeZone)
        return sections.map { section in
            let header = "[\(section.title)]"
            let body = section.rows.map { "\($0.title): \($0.value)" }.joined(separator: "\n")
            return "\(header)\n\(body)"
        }.joined(separator: "\n\n")
    }
}
