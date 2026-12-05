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
            return "DC1 — Miami"
        case 2:
            return "DC2 — Amsterdam"
        case 3:
            return "DC3 — Miami"
        case 4:
            return "DC4 — Amsterdam"
        case 5:
            return "DC5 — Singapore"
        default:
            if dcId > 0 {
                return "DC\(dcId)"
            }
            return "Unknown"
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
                title: "Message ID",
                value: String(payload.messageId),
                isMonospaced: true
            ),
            AyuMessageDetailRow(
                id: "dialog_id",
                title: "Dialog ID",
                value: String(payload.dialogId),
                isMonospaced: true
            ),
        ]
        if payload.isScheduled {
            messageRows.append(
                AyuMessageDetailRow(
                    id: "scheduled",
                    title: "Scheduled",
                    value: "Yes"
                )
            )
        }
        if payload.isDeletedSnapshot {
            messageRows.append(
                AyuMessageDetailRow(
                    id: "deleted_snapshot",
                    title: "Anti-Delete",
                    value: "Deleted Snapshot"
                )
            )
        }
        if payload.editRevisionCount > 0 {
            messageRows.append(
                AyuMessageDetailRow(
                    id: "edit_revisions",
                    title: "Saved Edit Revisions",
                    value: String(payload.editRevisionCount),
                    isMonospaced: true
                )
            )
        }
        sections.append(AyuMessageDetailSection(id: "message", title: "Message", rows: messageRows))

        // 2. Peer & Author
        var peerRows: [AyuMessageDetailRow] = []
        let trimmedPeerTitle = payload.peerTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPeerTitle.isEmpty {
            peerRows.append(
                AyuMessageDetailRow(
                    id: "peer_title",
                    title: "Chat / Peer",
                    value: trimmedPeerTitle
                )
            )
        }
        peerRows.append(
            AyuMessageDetailRow(
                id: "peer_bare_id",
                title: "Telegram API ID",
                value: String(payload.peerBareId),
                isMonospaced: true
            )
        )
        peerRows.append(
            AyuMessageDetailRow(
                id: "peer_bot_api_id",
                title: "Bot API ID",
                value: String(payload.peerBotApiId),
                isMonospaced: true
            )
        )
        if let fromName = payload.fromName?.trimmingCharacters(in: .whitespacesAndNewlines), !fromName.isEmpty {
            let displayAuthor = payload.isBotAuthor ? "\(fromName) [Bot]" : fromName
            peerRows.append(
                AyuMessageDetailRow(
                    id: "from_name",
                    title: "Author",
                    value: displayAuthor,
                    copyValue: fromName
                )
            )
        } else if payload.isBotAuthor {
            peerRows.append(
                AyuMessageDetailRow(
                    id: "author_bot",
                    title: "Author Type",
                    value: "Bot"
                )
            )
        }
        if let fromId = payload.fromId {
            peerRows.append(
                AyuMessageDetailRow(
                    id: "from_id",
                    title: "Author ID",
                    value: String(fromId),
                    isMonospaced: true
                )
            )
        }
        sections.append(AyuMessageDetailSection(id: "peer_author", title: "Peer & Author", rows: peerRows))

        // 3. Timestamps
        var timeRows: [AyuMessageDetailRow] = [
            AyuMessageDetailRow(
                id: "date",
                title: "Date",
                value: Self.formatTimestamp(payload.date, timeZone: timeZone),
                isMonospaced: true
            ),
            AyuMessageDetailRow(
                id: "unix_date",
                title: "Unix Timestamp",
                value: String(payload.date),
                isMonospaced: true
            ),
        ]
        if let editDate = payload.editDate, editDate > 0 {
            timeRows.append(
                AyuMessageDetailRow(
                    id: "edit_date",
                    title: "Edited Date",
                    value: Self.formatTimestamp(editDate, timeZone: timeZone),
                    isMonospaced: true
                )
            )
        }
        sections.append(AyuMessageDetailSection(id: "timestamps", title: "Timestamps", rows: timeRows))

        // 4. Forwarding
        var forwardRows: [AyuMessageDetailRow] = []
        if let fwdAuthor = payload.forwardAuthorName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fwdAuthor.isEmpty {
            forwardRows.append(
                AyuMessageDetailRow(
                    id: "forward_author",
                    title: "Original Author",
                    value: fwdAuthor
                )
            )
        }
        if let fwdDate = payload.forwardDate, fwdDate > 0 {
            forwardRows.append(
                AyuMessageDetailRow(
                    id: "forward_date",
                    title: "Original Date",
                    value: Self.formatTimestamp(fwdDate, timeZone: timeZone),
                    isMonospaced: true
                )
            )
        }
        if !forwardRows.isEmpty {
            sections.append(AyuMessageDetailSection(id: "forwarding", title: "Forwarding", rows: forwardRows))
        }

        // 5. Media
        var mediaRows: [AyuMessageDetailRow] = []
        if let fileName = payload.mediaFileName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fileName.isEmpty {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_file_name",
                    title: "File Name",
                    value: fileName
                )
            )
        }
        if let mimeType = payload.mediaMimeType?.trimmingCharacters(in: .whitespacesAndNewlines),
           !mimeType.isEmpty {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_mime_type",
                    title: "MIME Type",
                    value: mimeType,
                    isMonospaced: true
                )
            )
        }
        if let sizeBytes = payload.mediaSizeBytes {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_size",
                    title: "File Size",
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
                    title: "Dimensions",
                    value: dimensions,
                    isMonospaced: true
                )
            )
        }
        if let duration = payload.mediaDurationSeconds, duration.isFinite, duration >= 0 {
            mediaRows.append(
                AyuMessageDetailRow(
                    id: "media_duration",
                    title: "Duration",
                    value: Self.formatDuration(duration),
                    isMonospaced: true
                )
            )
        }
        if !mediaRows.isEmpty {
            sections.append(AyuMessageDetailSection(id: "media", title: "Media", rows: mediaRows))
        }

        // 6. Datacenter
        if let dcId = payload.datacenterId {
            let dcName = Self.datacenterName(for: dcId)
            sections.append(
                AyuMessageDetailSection(
                    id: "datacenter",
                    title: "Datacenter",
                    rows: [
                        AyuMessageDetailRow(
                            id: "datacenter_id",
                            title: "Datacenter",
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
