import AyuSettings
import Foundation

/// High-level peer chat classification used by anti-delete, edit-history, and media archival policies.
public enum AyuPeerChatKind: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case privateChat
    case bot
    case publicGroup
    case privateGroup
    case publicChannel
    case privateChannel
}

/// Manages local archival of cached media files for deleted/edited messages and exposes
/// canonical saving policies for deleted messages, edited messages, and media attachments.
public final class AyuMediaArchiver: Sendable {
    /// Maximum single archived media file size (50 MiB). Larger files are skipped.
    public static let maxArchivedFileBytes: Int64 = 50 * 1024 * 1024

    public let baseDirectoryURL: URL

    public init(baseDirectoryURL: URL = AyuSettingsStorage.mediaArchiveDirectoryURL()) {
        self.baseDirectoryURL = baseDirectoryURL
    }

    // MARK: - Saving Policy Predicates

    /// Desktop-aligned deleted-message saving predicate (`saveDeletedMessages` + `saveForBots`).
    public static func shouldSaveDeletedMessage(
        configuration: AyuConfiguration,
        peerKind: AyuPeerChatKind
    ) -> Bool {
        guard configuration.saveDeletedMessages else {
            return false
        }
        if peerKind == .bot {
            return configuration.saveForBots
        }
        return true
    }

    /// Desktop-aligned edit-history saving predicate (`saveMessagesHistory` + `saveForBots`).
    public static func shouldSaveEditedMessage(
        configuration: AyuConfiguration,
        peerKind: AyuPeerChatKind
    ) -> Bool {
        guard configuration.saveMessagesHistory else {
            return false
        }
        if peerKind == .bot {
            return configuration.saveForBots
        }
        return true
    }

    /// Media archival policy combining master history toggles, `saveForBots`, and per-chat-kind media toggles.
    public static func shouldArchiveMedia(
        configuration: AyuConfiguration,
        peerKind: AyuPeerChatKind
    ) -> Bool {
        guard configuration.saveDeletedMessages || configuration.saveMessagesHistory else {
            return false
        }
        switch peerKind {
        case .privateChat:
            return configuration.saveMediaInPrivateChats
        case .bot:
            return configuration.saveForBots && configuration.saveMediaInPrivateChats
        case .publicGroup:
            return configuration.saveMediaInPublicGroups
        case .privateGroup:
            return configuration.saveMediaInPrivateGroups
        case .publicChannel:
            return configuration.saveMediaInPublicChannels
        case .privateChannel:
            return configuration.saveMediaInPrivateChannels
        }
    }

    // MARK: - Filename Sanitization & Paths

    /// Sanitizes an arbitrary filename into a safe single path component (prevents path traversal and control chars).
    public static func sanitizeFileName(_ rawName: String?) -> String {
        guard let rawName = rawName else {
            return "media"
        }
        // Take the final path component across both POSIX and Windows separators.
        let lastComponent = rawName
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .last
            .map(String.init) ?? ""

        var cleanedScalars: [UnicodeScalar] = []
        cleanedScalars.reserveCapacity(lastComponent.unicodeScalars.count)
        for scalar in lastComponent.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                continue
            }
            if scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "*" || scalar == "?"
                || scalar == "\"" || scalar == "<" || scalar == ">" || scalar == "|" {
                cleanedScalars.append("_")
            } else {
                cleanedScalars.append(scalar)
            }
        }

        var sanitized = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        while sanitized.hasPrefix(".") {
            sanitized.removeFirst()
        }

        if sanitized.isEmpty {
            return "media"
        }

        let maxLength = 120
        if sanitized.count > maxLength {
            let ext = (sanitized as NSString).pathExtension
            if !ext.isEmpty && ext.count <= 16 {
                let stemLimit = max(1, maxLength - ext.count - 1)
                let stem = String(sanitized.prefix(stemLimit))
                sanitized = "\(stem).\(ext)"
            } else {
                sanitized = String(sanitized.prefix(maxLength))
            }
        }

        return sanitized
    }

    public func dialogDirectoryURL(userId: Int64, dialogId: Int64) -> URL {
        return self.baseDirectoryURL
            .appendingPathComponent(String(userId), isDirectory: true)
            .appendingPathComponent(String(dialogId), isDirectory: true)
    }

    public func destinationURL(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        preferredFileName: String?
    ) -> URL {
        let sanitized = Self.sanitizeFileName(preferredFileName)
        return self.dialogDirectoryURL(userId: userId, dialogId: dialogId)
            .appendingPathComponent("\(messageId)_\(sanitized)", isDirectory: false)
    }

    /// Ensures `<mediaDir>/<userId>/<dialogId>/` exists and returns the sanitized target archive URL
    /// `<mediaDir>/<userId>/<dialogId>/<messageId>_<sanitizedName>` so callers can export directly
    /// to a sibling temp file and atomically rename without double-copying across `/tmp`.
    public func prepareArchiveFileURL(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        preferredFileName: String? = nil
    ) throws -> URL {
        let fileManager = FileManager()
        let dialogDir = self.dialogDirectoryURL(userId: userId, dialogId: dialogId)
        if !fileManager.fileExists(atPath: dialogDir.path) {
            try fileManager.createDirectory(at: dialogDir, withIntermediateDirectories: true)
        }
        return self.destinationURL(
            userId: userId,
            dialogId: dialogId,
            messageId: messageId,
            preferredFileName: preferredFileName
        )
    }

    // MARK: - Archival & Cleanup

    /// Atomically copies a cached local media file into `<mediaDir>/<userId>/<dialogId>/<messageId>_<sanitizedName>`.
    /// Returns `nil` if the source does not exist, is a directory, or exceeds `maxBytes` (default 50 MiB).
    public func archiveMedia(
        from sourceURL: URL,
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        preferredFileName: String? = nil,
        maxBytes: Int64 = AyuMediaArchiver.maxArchivedFileBytes
    ) throws -> URL? {
        let fileManager = FileManager()
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return nil
        }

        let attributes = try fileManager.attributesOfItem(atPath: sourceURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        if fileSize > maxBytes {
            return nil
        }

        let chosenName: String?
        if let preferred = preferredFileName, !preferred.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chosenName = preferred
        } else {
            chosenName = sourceURL.lastPathComponent
        }

        let dialogDir = self.dialogDirectoryURL(userId: userId, dialogId: dialogId)
        if !fileManager.fileExists(atPath: dialogDir.path) {
            try fileManager.createDirectory(at: dialogDir, withIntermediateDirectories: true)
        }

        let destination = self.destinationURL(
            userId: userId,
            dialogId: dialogId,
            messageId: messageId,
            preferredFileName: chosenName
        )

        if fileManager.fileExists(atPath: destination.path),
           let existingAttrs = try? fileManager.attributesOfItem(atPath: destination.path),
           let existingSize = (existingAttrs[.size] as? NSNumber)?.int64Value,
           existingSize == fileSize {
            return destination
        }

        let tempURL = dialogDir.appendingPathComponent(".\(messageId)_\(UUID().uuidString).tmp", isDirectory: false)
        do {
            try fileManager.copyItem(at: sourceURL, to: tempURL)
            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: destination)
            }
            return destination
        } catch {
            try? fileManager.removeItem(at: tempURL)
            throw error
        }
    }

    /// Convenience wrapper accepting a source file path and returning the archived path string.
    public func archiveMedia(
        fromPath sourcePath: String,
        userId: Int64,
        dialogId: Int64,
        messageId: Int64,
        preferredFileName: String? = nil,
        maxBytes: Int64 = AyuMediaArchiver.maxArchivedFileBytes
    ) throws -> String? {
        let url = try self.archiveMedia(
            from: URL(fileURLWithPath: sourcePath),
            userId: userId,
            dialogId: dialogId,
            messageId: messageId,
            preferredFileName: preferredFileName,
            maxBytes: maxBytes
        )
        return url?.path
    }

    public func clearArchivedMedia(userId: Int64, dialogId: Int64) throws {
        let fileManager = FileManager()
        let dialogDir = self.dialogDirectoryURL(userId: userId, dialogId: dialogId)
        if fileManager.fileExists(atPath: dialogDir.path) {
            try fileManager.removeItem(at: dialogDir)
        }
    }

    public func clearAllArchivedMedia(userId: Int64) throws {
        let fileManager = FileManager()
        let userDir = self.baseDirectoryURL.appendingPathComponent(String(userId), isDirectory: true)
        if fileManager.fileExists(atPath: userDir.path) {
            try fileManager.removeItem(at: userDir)
        }
    }

    public func clearAllArchivedMedia() throws {
        let fileManager = FileManager()
        if fileManager.fileExists(atPath: self.baseDirectoryURL.path) {
            try fileManager.removeItem(at: self.baseDirectoryURL)
        }
    }

    public func totalArchiveSizeBytes(userId: Int64? = nil) -> Int64 {
        let fileManager = FileManager()
        let targetDir: URL
        if let userId = userId {
            targetDir = self.baseDirectoryURL.appendingPathComponent(String(userId), isDirectory: true)
        } else {
            targetDir = self.baseDirectoryURL
        }
        guard fileManager.fileExists(atPath: targetDir.path) else {
            return 0
        }
        guard let enumerator = fileManager.enumerator(
            at: targetDir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
    }
}
