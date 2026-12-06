import Foundation
import sqlcipher

public enum AyuHistoryStoreError: Error, Equatable, Sendable {
    case openFailed(code: Int32, message: String)
    case sqlFailed(code: Int32, message: String)
    case storeClosed
}

public struct AyuHistoryStats: Equatable, Sendable {
    public let deletedCount: Int
    public let editedCount: Int
    public let databaseSizeBytes: Int64

    public init(
        deletedCount: Int,
        editedCount: Int,
        databaseSizeBytes: Int64
    ) {
        self.deletedCount = deletedCount
        self.editedCount = editedCount
        self.databaseSizeBytes = databaseSizeBytes
    }
}

public struct AyuStoredMessageSnapshot: Equatable, Sendable {
    public let userId: Int64
    public let dialogId: Int64
    public let topicId: Int64
    public let messageId: Int64
    public let peerId: Int64
    public let fromId: Int64
    public let date: Int64
    public let editDate: Int64
    public let entityCreateDate: Int64
    public let text: String
    public let mediaPath: String?
    public let authorName: String?
    public let isOutgoing: Bool
    public let replyToMsgId: Int64
    public let groupedId: Int64
    public let mediaType: String?
    public let mimeType: String?
    public let fileName: String?
    public let entitiesJson: String?

    public init(
        userId: Int64,
        dialogId: Int64,
        topicId: Int64 = 0,
        messageId: Int64,
        peerId: Int64,
        fromId: Int64,
        date: Int64,
        editDate: Int64 = 0,
        entityCreateDate: Int64,
        text: String,
        mediaPath: String? = nil,
        authorName: String? = nil,
        isOutgoing: Bool = false,
        replyToMsgId: Int64 = 0,
        groupedId: Int64 = 0,
        mediaType: String? = nil,
        mimeType: String? = nil,
        fileName: String? = nil,
        entitiesJson: String? = nil
    ) {
        self.userId = userId
        self.dialogId = dialogId
        self.topicId = topicId
        self.messageId = messageId
        self.peerId = peerId
        self.fromId = fromId
        self.date = date
        self.editDate = editDate
        self.entityCreateDate = entityCreateDate
        self.text = text
        self.mediaPath = mediaPath
        self.authorName = authorName
        self.isOutgoing = isOutgoing
        self.replyToMsgId = replyToMsgId
        self.groupedId = groupedId
        self.mediaType = mediaType
        self.mimeType = mimeType
        self.fileName = fileName
        self.entitiesJson = entitiesJson
    }
}

/// Standalone SQLCipher database for AyuGram anti-delete snapshots, edit history, and regex filters.
/// Completely isolated from upstream storage layers (zero upstream storage coupling).
public final class AyuHistoryStore: @unchecked Sendable {
    public static let schemaUserVersion: Int32 = 102

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let batchQueryChunkSize = 500

    private static let messageSelectColumns = """
    userId, dialogId, topicId, messageId, peerId, fromId, date, editDate, entityCreateDate, text, mediaPath, \
    authorName, isOutgoing, replyToMsgId, groupedId, mediaType, mimeType, fileName, entitiesJson
    """

    private static let v102MessageColumns: [(name: String, definition: String)] = [
        ("authorName", "TEXT"),
        ("isOutgoing", "INTEGER NOT NULL DEFAULT 0"),
        ("replyToMsgId", "INTEGER NOT NULL DEFAULT 0"),
        ("groupedId", "INTEGER NOT NULL DEFAULT 0"),
        ("mediaType", "TEXT"),
        ("mimeType", "TEXT"),
        ("fileName", "TEXT"),
        ("entitiesJson", "TEXT"),
    ]

    public let databasePath: String
    private var db: OpaquePointer?
    private let lock = NSLock()

    public init(databasePath: String, passphrase: String? = nil) throws {
        self.databasePath = databasePath

        if databasePath != ":memory:" {
            let parentDir = (databasePath as NSString).deletingLastPathComponent
            if !parentDir.isEmpty && !FileManager.default.fileExists(atPath: parentDir) {
                try FileManager.default.createDirectory(
                    atPath: parentDir,
                    withIntermediateDirectories: true
                )
            }
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let openRc = sqlite3_open_v2(databasePath, &handle, flags, nil)
        guard openRc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let handle = handle {
                sqlite3_close_v2(handle)
            }
            throw AyuHistoryStoreError.openFailed(code: openRc, message: msg)
        }
        self.db = opened
        sqlite3_busy_timeout(opened, 5000)

        do {
            if let passphrase = passphrase, !passphrase.isEmpty {
                let escaped = passphrase.replacingOccurrences(of: "'", with: "''")
                try self.execUnlocked("PRAGMA key = '\(escaped)';")
            }
            try self.configureAndMigrateUnlocked()
        } catch {
            sqlite3_close_v2(opened)
            self.db = nil
            throw error
        }
    }

    deinit {
        self.close()
    }

    public func close() {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let handle = self.db {
            sqlite3_close_v2(handle)
            self.db = nil
        }
    }

    public func currentUserVersion() throws -> Int32 {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        return try self.queryInt32PragmaUnlocked(handle, sql: "PRAGMA user_version;")
    }

    // MARK: - Writes (with Deduplication)

    /// Records a deleted message snapshot, avoiding duplicate `(userId, dialogId, messageId)` rows.
    /// If a row already exists for `(userId, dialogId, messageId)`, updates any missing or richer fields
    /// (such as non-empty text or newly archived `mediaPath`) in place; otherwise skips.
    public func recordDeletedMessage(_ snapshot: AyuStoredMessageSnapshot) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        try self.recordDeletedMessageUnlocked(handle: handle, snapshot: snapshot)
    }

    /// Records a batch of deleted message snapshots inside a single `BEGIN IMMEDIATE ... COMMIT`
    /// SQLite transaction (rolling back cleanly on error).
    public func recordDeletedMessages(_ snapshots: [AyuStoredMessageSnapshot]) throws {
        guard !snapshots.isEmpty else {
            return
        }
        if snapshots.count == 1 {
            try self.recordDeletedMessage(snapshots[0])
            return
        }

        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        try self.execUnlocked("BEGIN IMMEDIATE;")
        do {
            for snapshot in snapshots {
                try self.recordDeletedMessageUnlocked(handle: handle, snapshot: snapshot)
            }
            try self.execUnlocked("COMMIT;")
        } catch {
            try? self.execUnlocked("ROLLBACK;")
            throw error
        }
    }

    private func recordDeletedMessageUnlocked(
        handle: OpaquePointer,
        snapshot: AyuStoredMessageSnapshot
    ) throws {
        if let existing = try self.fetchFirstDeletedRowUnlocked(
            handle: handle,
            userId: snapshot.userId,
            dialogId: snapshot.dialogId,
            messageId: snapshot.messageId
        ) {
            let mergedText: String
            if existing.snapshot.text.isEmpty && !snapshot.text.isEmpty {
                mergedText = snapshot.text
            } else if !snapshot.text.isEmpty && snapshot.text.count > existing.snapshot.text.count {
                mergedText = snapshot.text
            } else {
                mergedText = existing.snapshot.text
            }

            let mergedMediaPath = Self.pickRicherOptional(existing.snapshot.mediaPath, snapshot.mediaPath)
            let mergedAuthorName = Self.pickRicherOptional(existing.snapshot.authorName, snapshot.authorName)
            let mergedMediaType = Self.pickRicherOptional(existing.snapshot.mediaType, snapshot.mediaType)
            let mergedMimeType = Self.pickRicherOptional(existing.snapshot.mimeType, snapshot.mimeType)
            let mergedFileName = Self.pickRicherOptional(existing.snapshot.fileName, snapshot.fileName)
            let mergedEntitiesJson = Self.pickRicherOptional(existing.snapshot.entitiesJson, snapshot.entitiesJson)
            let mergedTopicId = existing.snapshot.topicId != 0 ? existing.snapshot.topicId : snapshot.topicId
            let mergedEditDate = existing.snapshot.editDate != 0 ? existing.snapshot.editDate : snapshot.editDate
            let mergedReplyToMsgId = existing.snapshot.replyToMsgId != 0 ? existing.snapshot.replyToMsgId : snapshot.replyToMsgId
            let mergedGroupedId = existing.snapshot.groupedId != 0 ? existing.snapshot.groupedId : snapshot.groupedId
            let mergedIsOutgoing = existing.snapshot.isOutgoing || snapshot.isOutgoing

            let changed = mergedText != existing.snapshot.text
                || mergedMediaPath != existing.snapshot.mediaPath
                || mergedAuthorName != existing.snapshot.authorName
                || mergedMediaType != existing.snapshot.mediaType
                || mergedMimeType != existing.snapshot.mimeType
                || mergedFileName != existing.snapshot.fileName
                || mergedEntitiesJson != existing.snapshot.entitiesJson
                || mergedTopicId != existing.snapshot.topicId
                || mergedEditDate != existing.snapshot.editDate
                || mergedReplyToMsgId != existing.snapshot.replyToMsgId
                || mergedGroupedId != existing.snapshot.groupedId
                || mergedIsOutgoing != existing.snapshot.isOutgoing

            guard changed else {
                return
            }

            let sql = """
            UPDATE DeletedMessage
            SET topicId = ?, editDate = ?, text = ?, mediaPath = ?, authorName = ?, isOutgoing = ?, \
                replyToMsgId = ?, groupedId = ?, mediaType = ?, mimeType = ?, fileName = ?, entitiesJson = ?
            WHERE fakeId = ?;
            """
            var stmt: OpaquePointer?
            let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
            guard prepareRc == SQLITE_OK, let statement = stmt else {
                throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
            }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_int64(statement, 1, mergedTopicId)
            sqlite3_bind_int64(statement, 2, mergedEditDate)
            sqlite3_bind_text(statement, 3, mergedText, -1, Self.sqliteTransient)
            Self.bindOptionalText(statement, index: 4, value: mergedMediaPath)
            Self.bindOptionalText(statement, index: 5, value: mergedAuthorName)
            sqlite3_bind_int64(statement, 6, mergedIsOutgoing ? 1 : 0)
            sqlite3_bind_int64(statement, 7, mergedReplyToMsgId)
            sqlite3_bind_int64(statement, 8, mergedGroupedId)
            Self.bindOptionalText(statement, index: 9, value: mergedMediaType)
            Self.bindOptionalText(statement, index: 10, value: mergedMimeType)
            Self.bindOptionalText(statement, index: 11, value: mergedFileName)
            Self.bindOptionalText(statement, index: 12, value: mergedEntitiesJson)
            sqlite3_bind_int64(statement, 13, existing.fakeId)

            let stepRc = sqlite3_step(statement)
            guard stepRc == SQLITE_DONE else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
            return
        }

        try self.insertMessageUnlocked(handle: handle, table: "DeletedMessage", snapshot: snapshot)
    }

    /// Records an edited message revision, skipping back-to-back duplicates with identical
    /// `(text, mediaPath, editDate)` for the same `(userId, dialogId, messageId)`.
    public func recordEditedMessage(_ snapshot: AyuStoredMessageSnapshot) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        if let latest = try self.fetchLatestEditedFingerprintUnlocked(
            handle: handle,
            userId: snapshot.userId,
            dialogId: snapshot.dialogId,
            messageId: snapshot.messageId
        ) {
            if latest.text == snapshot.text
                && latest.mediaPath == snapshot.mediaPath
                && latest.editDate == snapshot.editDate {
                return
            }
        }

        try self.insertMessageUnlocked(handle: handle, table: "EditedMessage", snapshot: snapshot)
    }

    /// Records a deleted dialog entry, updating existing `(userId, dialogId)` metadata if already recorded.
    public func recordDeletedDialog(
        userId: Int64,
        dialogId: Int64,
        peerId: Int64,
        entityCreateDate: Int64,
        topMessage: Int64 = 0
    ) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let checkSql = """
        SELECT fakeId FROM DeletedDialog
        WHERE userId = ? AND dialogId = ?
        ORDER BY fakeId ASC LIMIT 1;
        """
        var checkStmt: OpaquePointer?
        let checkPrepareRc = sqlite3_prepare_v2(handle, checkSql, -1, &checkStmt, nil)
        guard checkPrepareRc == SQLITE_OK, let checkStatement = checkStmt else {
            throw AyuHistoryStoreError.sqlFailed(code: checkPrepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(checkStatement) }

        sqlite3_bind_int64(checkStatement, 1, userId)
        sqlite3_bind_int64(checkStatement, 2, dialogId)

        let existingFakeId: Int64?
        let checkStepRc = sqlite3_step(checkStatement)
        if checkStepRc == SQLITE_ROW {
            existingFakeId = sqlite3_column_int64(checkStatement, 0)
        } else if checkStepRc == SQLITE_DONE {
            existingFakeId = nil
        } else {
            throw AyuHistoryStoreError.sqlFailed(code: checkStepRc, message: String(cString: sqlite3_errmsg(handle)))
        }

        if let fakeId = existingFakeId {
            let updateSql = """
            UPDATE DeletedDialog
            SET peerId = ?, entityCreateDate = ?, topMessage = ?
            WHERE fakeId = ?;
            """
            var updateStmt: OpaquePointer?
            let prepareRc = sqlite3_prepare_v2(handle, updateSql, -1, &updateStmt, nil)
            guard prepareRc == SQLITE_OK, let statement = updateStmt else {
                throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
            }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, peerId)
            sqlite3_bind_int64(statement, 2, entityCreateDate)
            sqlite3_bind_int64(statement, 3, topMessage)
            sqlite3_bind_int64(statement, 4, fakeId)
            let stepRc = sqlite3_step(statement)
            guard stepRc == SQLITE_DONE else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
            return
        }

        let insertSql = """
        INSERT INTO DeletedDialog (userId, dialogId, peerId, entityCreateDate, topMessage)
        VALUES (?, ?, ?, ?, ?);
        """
        var insertStmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, insertSql, -1, &insertStmt, nil)
        guard prepareRc == SQLITE_OK, let statement = insertStmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)
        sqlite3_bind_int64(statement, 3, peerId)
        sqlite3_bind_int64(statement, 4, entityCreateDate)
        sqlite3_bind_int64(statement, 5, topMessage)

        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    // MARK: - Queries

    /// Fetches deleted message snapshot(s) for a specific `messageId` (or all in dialog if `nil`).
    public func fetchDeletedMessages(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64?
    ) throws -> [AyuStoredMessageSnapshot] {
        return try self.fetchMessages(table: "DeletedMessage", userId: userId, dialogId: dialogId, messageId: messageId)
    }

    /// Windowed deleted-messages query for `ChatHistoryEntriesForView` projection and the Deleted Messages viewer.
    /// `minMessageId` and `maxMessageId` bounds are inclusive (`>=` / `<=`).
    /// Passing `topicId: nil` or `topicId: 0` matches messages across all topics in the dialog.
    /// When `limit` is specified, selects the NEWEST `limit` matching rows (`ORDER BY messageId DESC, fakeId DESC LIMIT ?`)
    /// and reverses them in Swift so callers always receive ascending chronological order.
    public func fetchDeletedMessages(
        userId: Int64,
        dialogId: Int64,
        topicId: Int64? = nil,
        minMessageId: Int64? = nil,
        maxMessageId: Int64? = nil,
        limit: Int? = nil
    ) throws -> [AyuStoredMessageSnapshot] {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        var clauses = ["userId = ?", "dialogId = ?"]
        var bindings: [Int64] = [userId, dialogId]

        if let topicId = topicId, topicId != 0 {
            clauses.append("topicId = ?")
            bindings.append(topicId)
        }
        if let minMessageId = minMessageId {
            clauses.append("messageId >= ?")
            bindings.append(minMessageId)
        }
        if let maxMessageId = maxMessageId {
            clauses.append("messageId <= ?")
            bindings.append(maxMessageId)
        }

        var sql = """
        SELECT \(Self.messageSelectColumns)
        FROM DeletedMessage
        WHERE \(clauses.joined(separator: " AND "))
        ORDER BY messageId DESC, fakeId DESC
        """
        if let limit = limit, limit > 0 {
            sql += " LIMIT ?"
            bindings.append(Int64(limit))
        }
        sql += ";"

        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        for (index, value) in bindings.enumerated() {
            sqlite3_bind_int64(statement, Int32(index + 1), value)
        }

        var rows = try self.readMessageRowsUnlocked(handle: handle, statement: statement)
        rows.reverse()
        return rows
    }

    public func fetchDeletedMessageIds(
        userId: Int64,
        dialogId: Int64
    ) throws -> Set<Int64> {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql = "SELECT DISTINCT messageId FROM DeletedMessage WHERE userId = ? AND dialogId = ?;"
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)

        var ids = Set<Int64>()
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                ids.insert(sqlite3_column_int64(statement, 0))
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return ids
    }

    public func fetchEditedMessages(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64
    ) throws -> [AyuStoredMessageSnapshot] {
        return try self.fetchMessages(table: "EditedMessage", userId: userId, dialogId: dialogId, messageId: messageId)
    }

    /// Returns all message IDs in `(userId, dialogId)` that have at least one stored edit revision.
    public func fetchEditedMessageIds(
        userId: Int64,
        dialogId: Int64
    ) throws -> Set<Int64> {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql = "SELECT DISTINCT messageId FROM EditedMessage WHERE userId = ? AND dialogId = ?;"
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)

        var ids = Set<Int64>()
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                ids.insert(sqlite3_column_int64(statement, 0))
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return ids
    }

    /// Batch lookup returning the subset of `messageIds` that have stored edit history in `(userId, dialogId)`.
    public func fetchEditedMessageIds(
        userId: Int64,
        dialogId: Int64,
        messageIds: [Int64]
    ) throws -> Set<Int64> {
        guard !messageIds.isEmpty else {
            return []
        }

        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let uniqueIds = Array(Set(messageIds))
        var result = Set<Int64>()
        var offset = 0

        while offset < uniqueIds.count {
            let end = min(offset + Self.batchQueryChunkSize, uniqueIds.count)
            let chunk = uniqueIds[offset..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
            let sql = """
            SELECT DISTINCT messageId
            FROM EditedMessage
            WHERE userId = ? AND dialogId = ? AND messageId IN (\(placeholders));
            """

            var stmt: OpaquePointer?
            let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
            guard prepareRc == SQLITE_OK, let statement = stmt else {
                throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
            }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_int64(statement, 1, userId)
            sqlite3_bind_int64(statement, 2, dialogId)
            for (idx, msgId) in chunk.enumerated() {
                sqlite3_bind_int64(statement, Int32(idx + 3), msgId)
            }

            while true {
                let stepRc = sqlite3_step(statement)
                if stepRc == SQLITE_ROW {
                    result.insert(sqlite3_column_int64(statement, 0))
                } else if stepRc == SQLITE_DONE {
                    break
                } else {
                    throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
                }
            }

            offset = end
        }

        return result
    }

    public func fetchAllDialogsWithDeletedMessages(
        userId: Int64
    ) throws -> [(dialogId: Int64, count: Int, latestTimestamp: Int64)] {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql = """
        SELECT dialogId, COUNT(*) AS cnt,
               MAX(CASE WHEN entityCreateDate > 0 THEN entityCreateDate ELSE date END) AS latestTs
        FROM DeletedMessage
        WHERE userId = ?
        GROUP BY dialogId
        ORDER BY latestTs DESC, dialogId ASC;
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)

        var results: [(dialogId: Int64, count: Int, latestTimestamp: Int64)] = []
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                let dialogId = sqlite3_column_int64(statement, 0)
                let count = Int(sqlite3_column_int64(statement, 1))
                let latestTimestamp = sqlite3_column_int64(statement, 2)
                results.append((dialogId: dialogId, count: count, latestTimestamp: latestTimestamp))
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return results
    }

    public func fetchDeletedDialogs(
        userId: Int64
    ) throws -> [(dialogId: Int64, peerId: Int64, entityCreateDate: Int64, topMessage: Int64)] {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql = """
        SELECT dialogId, peerId, entityCreateDate, topMessage
        FROM DeletedDialog
        WHERE userId = ?
        ORDER BY entityCreateDate DESC, fakeId DESC;
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)

        var results: [(dialogId: Int64, peerId: Int64, entityCreateDate: Int64, topMessage: Int64)] = []
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                results.append((
                    dialogId: sqlite3_column_int64(statement, 0),
                    peerId: sqlite3_column_int64(statement, 1),
                    entityCreateDate: sqlite3_column_int64(statement, 2),
                    topMessage: sqlite3_column_int64(statement, 3)
                ))
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return results
    }

    // MARK: - Clearing & Stats

    public func removeDeletedMessage(userId: Int64, dialogId: Int64, messageId: Int64) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql = "DELETE FROM DeletedMessage WHERE userId = ? AND dialogId = ? AND messageId = ?;"
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)
        sqlite3_bind_int64(statement, 3, messageId)

        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    public func clearDeletedMessages(userId: Int64, dialogId: Int64) throws {
        try self.deleteByDialog(table: "DeletedMessage", userId: userId, dialogId: dialogId)
    }

    public func clearEditedMessages(userId: Int64, dialogId: Int64) throws {
        try self.deleteByDialog(table: "EditedMessage", userId: userId, dialogId: dialogId)
    }

    public func clearAllHistory(userId: Int64) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        for table in ["DeletedMessage", "EditedMessage", "DeletedDialog"] {
            let sql = "DELETE FROM \(table) WHERE userId = ?;"
            var stmt: OpaquePointer?
            let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
            guard prepareRc == SQLITE_OK, let statement = stmt else {
                throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
            }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_int64(statement, 1, userId)
            let stepRc = sqlite3_step(statement)
            guard stepRc == SQLITE_DONE else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
    }

    public func historyStats(userId: Int64) throws -> AyuHistoryStats {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let deletedCount = try self.countRowsUnlocked(handle: handle, table: "DeletedMessage", userId: userId)
        let editedCount = try self.countRowsUnlocked(handle: handle, table: "EditedMessage", userId: userId)
        let dbSizeBytes = try self.computeDatabaseSizeBytesUnlocked(handle: handle)

        return AyuHistoryStats(
            deletedCount: deletedCount,
            editedCount: editedCount,
            databaseSizeBytes: dbSizeBytes
        )
    }

    // MARK: - Regex Filters & Exclusions

    public func fetchRegexFilters() throws -> [AyuRegexFilter] {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        return try self.fetchRegexFiltersUnlocked(handle: handle)
    }

    public func upsertRegexFilter(_ filter: AyuRegexFilter) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        try self.upsertRegexFilterUnlocked(handle: handle, filter: filter)
    }

    public func deleteRegexFilter(id: Data) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        try self.execUnlocked("BEGIN IMMEDIATE;")
        do {
            try self.deleteRegexFilterUnlocked(handle: handle, id: id)
            try self.execUnlocked("COMMIT;")
        } catch {
            try? self.execUnlocked("ROLLBACK;")
            throw error
        }
    }

    public func clearRegexFilters() throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.db != nil else {
            throw AyuHistoryStoreError.storeClosed
        }

        try self.execUnlocked("BEGIN IMMEDIATE;")
        do {
            try self.clearRegexFiltersUnlocked()
            try self.execUnlocked("COMMIT;")
        } catch {
            try? self.execUnlocked("ROLLBACK;")
            throw error
        }
    }

    public func fetchGlobalFilterExclusions() throws -> [AyuFilterExclusion] {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        return try self.fetchGlobalFilterExclusionsUnlocked(handle: handle)
    }

    public func addGlobalFilterExclusion(_ exclusion: AyuFilterExclusion) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        try self.addGlobalFilterExclusionUnlocked(handle: handle, exclusion: exclusion)
    }

    public func removeGlobalFilterExclusion(_ exclusion: AyuFilterExclusion) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        try self.removeGlobalFilterExclusionUnlocked(handle: handle, exclusion: exclusion)
    }

    public func applyFilterBackup(_ backup: AyuFilterBackup, replaceExisting: Bool = false) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        try self.execUnlocked("BEGIN IMMEDIATE;")
        do {
            if replaceExisting {
                try self.clearRegexFiltersUnlocked()
            }
            if let removeIds = backup.removeFiltersById {
                for id in removeIds {
                    try self.deleteRegexFilterUnlocked(handle: handle, id: id)
                }
            }
            if let removeExclusions = backup.removeExclusions {
                for exclusion in removeExclusions {
                    try self.removeGlobalFilterExclusionUnlocked(handle: handle, exclusion: exclusion)
                }
            }
            for filter in backup.filters {
                try self.upsertRegexFilterUnlocked(handle: handle, filter: filter)
            }
            for exclusion in backup.exclusions {
                try self.addGlobalFilterExclusionUnlocked(handle: handle, exclusion: exclusion)
            }
            try self.execUnlocked("COMMIT;")
        } catch {
            try? self.execUnlocked("ROLLBACK;")
            throw error
        }
    }

    public func exportFilterBackup(peers: [Int64: String] = [:]) throws -> AyuFilterBackup {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let filters = try self.fetchRegexFiltersUnlocked(handle: handle)
        let exclusions = try self.fetchGlobalFilterExclusionsUnlocked(handle: handle)
        return AyuFilterBackup(
            version: AyuFilterBackupCodec.backupVersion,
            filters: filters,
            exclusions: exclusions,
            removeFiltersById: nil,
            removeExclusions: nil,
            peers: peers
        )
    }

    // MARK: - Schema & Migration

    private func configureAndMigrateUnlocked() throws {
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        try self.execUnlocked("PRAGMA journal_mode = WAL;")
        try self.execUnlocked("PRAGMA synchronous = NORMAL;")
        try self.execUnlocked("PRAGMA temp_store = MEMORY;")
        try self.execUnlocked("PRAGMA cache_size = -16000;")

        let tableStatements: [String] = [
            """
            CREATE TABLE IF NOT EXISTS SchemaVersion (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                version INTEGER NOT NULL
            );
            """,
            """
            INSERT OR IGNORE INTO SchemaVersion (id, version) VALUES (1, 1);
            """,
            """
            CREATE TABLE IF NOT EXISTS DeletedMessage (
                fakeId INTEGER PRIMARY KEY AUTOINCREMENT,
                userId INTEGER NOT NULL,
                dialogId INTEGER NOT NULL,
                topicId INTEGER NOT NULL DEFAULT 0,
                messageId INTEGER NOT NULL,
                peerId INTEGER NOT NULL,
                fromId INTEGER NOT NULL,
                date INTEGER NOT NULL,
                editDate INTEGER NOT NULL DEFAULT 0,
                entityCreateDate INTEGER NOT NULL,
                text TEXT NOT NULL DEFAULT '',
                mediaPath TEXT,
                authorName TEXT,
                isOutgoing INTEGER NOT NULL DEFAULT 0,
                replyToMsgId INTEGER NOT NULL DEFAULT 0,
                groupedId INTEGER NOT NULL DEFAULT 0,
                mediaType TEXT,
                mimeType TEXT,
                fileName TEXT,
                entitiesJson TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS EditedMessage (
                fakeId INTEGER PRIMARY KEY AUTOINCREMENT,
                userId INTEGER NOT NULL,
                dialogId INTEGER NOT NULL,
                topicId INTEGER NOT NULL DEFAULT 0,
                messageId INTEGER NOT NULL,
                peerId INTEGER NOT NULL,
                fromId INTEGER NOT NULL,
                date INTEGER NOT NULL,
                editDate INTEGER NOT NULL DEFAULT 0,
                entityCreateDate INTEGER NOT NULL,
                text TEXT NOT NULL DEFAULT '',
                mediaPath TEXT,
                authorName TEXT,
                isOutgoing INTEGER NOT NULL DEFAULT 0,
                replyToMsgId INTEGER NOT NULL DEFAULT 0,
                groupedId INTEGER NOT NULL DEFAULT 0,
                mediaType TEXT,
                mimeType TEXT,
                fileName TEXT,
                entitiesJson TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS DeletedDialog (
                fakeId INTEGER PRIMARY KEY AUTOINCREMENT,
                userId INTEGER NOT NULL,
                dialogId INTEGER NOT NULL,
                peerId INTEGER NOT NULL,
                entityCreateDate INTEGER NOT NULL,
                topMessage INTEGER NOT NULL DEFAULT 0
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS RegexFilter (
                id BLOB PRIMARY KEY,
                text TEXT NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                reversed INTEGER NOT NULL DEFAULT 0,
                caseInsensitive INTEGER NOT NULL DEFAULT 1,
                dialogId INTEGER
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS RegexFilterGlobalExclusion (
                fakeId INTEGER PRIMARY KEY AUTOINCREMENT,
                dialogId INTEGER NOT NULL,
                filterId BLOB NOT NULL
            );
            """,
        ]

        for sql in tableStatements {
            try self.execUnlocked(sql)
        }

        // Idempotent v101 -> v102 column migration.
        try self.migrateMessageTableColumnsUnlocked(handle: handle, table: "DeletedMessage")
        try self.migrateMessageTableColumnsUnlocked(handle: handle, table: "EditedMessage")

        let indexStatements: [String] = [
            "CREATE INDEX IF NOT EXISTS idx_deleted_msg_topic ON DeletedMessage (userId, dialogId, topicId, messageId);",
            "CREATE INDEX IF NOT EXISTS idx_deleted_msg_dialog ON DeletedMessage (userId, dialogId, messageId);",
            "CREATE INDEX IF NOT EXISTS idx_edited_msg_dialog ON EditedMessage (userId, dialogId, messageId);",
            "CREATE INDEX IF NOT EXISTS idx_deleted_dialog_user ON DeletedDialog (userId, dialogId);",
            "CREATE INDEX IF NOT EXISTS idx_regex_filter_dialog ON RegexFilter (dialogId);",
            "CREATE INDEX IF NOT EXISTS idx_regex_excl_pair ON RegexFilterGlobalExclusion (dialogId, filterId);",
            "CREATE INDEX IF NOT EXISTS idx_regex_excl_filter ON RegexFilterGlobalExclusion (filterId);",
            "PRAGMA user_version = \(Self.schemaUserVersion);",
        ]

        for sql in indexStatements {
            try self.execUnlocked(sql)
        }
    }

    private func migrateMessageTableColumnsUnlocked(handle: OpaquePointer, table: String) throws {
        var existingColumns = Set<String>()
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, "PRAGMA table_info(\(table));", -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                if let namePtr = sqlite3_column_text(statement, 1) {
                    existingColumns.insert(String(cString: namePtr))
                }
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }

        for column in Self.v102MessageColumns where !existingColumns.contains(column.name) {
            try self.execUnlocked("ALTER TABLE \(table) ADD COLUMN \(column.name) \(column.definition);")
        }
    }

    // MARK: - Internal SQL Helpers

    private func insertMessageUnlocked(
        handle: OpaquePointer,
        table: String,
        snapshot: AyuStoredMessageSnapshot
    ) throws {
        let sql = """
        INSERT INTO \(table) (
            \(Self.messageSelectColumns)
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, snapshot.userId)
        sqlite3_bind_int64(statement, 2, snapshot.dialogId)
        sqlite3_bind_int64(statement, 3, snapshot.topicId)
        sqlite3_bind_int64(statement, 4, snapshot.messageId)
        sqlite3_bind_int64(statement, 5, snapshot.peerId)
        sqlite3_bind_int64(statement, 6, snapshot.fromId)
        sqlite3_bind_int64(statement, 7, snapshot.date)
        sqlite3_bind_int64(statement, 8, snapshot.editDate)
        sqlite3_bind_int64(statement, 9, snapshot.entityCreateDate)
        sqlite3_bind_text(statement, 10, snapshot.text, -1, Self.sqliteTransient)
        Self.bindOptionalText(statement, index: 11, value: snapshot.mediaPath)
        Self.bindOptionalText(statement, index: 12, value: snapshot.authorName)
        sqlite3_bind_int64(statement, 13, snapshot.isOutgoing ? 1 : 0)
        sqlite3_bind_int64(statement, 14, snapshot.replyToMsgId)
        sqlite3_bind_int64(statement, 15, snapshot.groupedId)
        Self.bindOptionalText(statement, index: 16, value: snapshot.mediaType)
        Self.bindOptionalText(statement, index: 17, value: snapshot.mimeType)
        Self.bindOptionalText(statement, index: 18, value: snapshot.fileName)
        Self.bindOptionalText(statement, index: 19, value: snapshot.entitiesJson)

        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func fetchFirstDeletedRowUnlocked(
        handle: OpaquePointer,
        userId: Int64,
        dialogId: Int64,
        messageId: Int64
    ) throws -> (fakeId: Int64, snapshot: AyuStoredMessageSnapshot)? {
        let sql = """
        SELECT fakeId, \(Self.messageSelectColumns)
        FROM DeletedMessage
        WHERE userId = ? AND dialogId = ? AND messageId = ?
        ORDER BY fakeId ASC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)
        sqlite3_bind_int64(statement, 3, messageId)

        let stepRc = sqlite3_step(statement)
        if stepRc == SQLITE_ROW {
            let fakeId = sqlite3_column_int64(statement, 0)
            let snapshot = Self.readSnapshot(from: statement, columnOffset: 1)
            return (fakeId: fakeId, snapshot: snapshot)
        } else if stepRc == SQLITE_DONE {
            return nil
        } else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func fetchLatestEditedFingerprintUnlocked(
        handle: OpaquePointer,
        userId: Int64,
        dialogId: Int64,
        messageId: Int64
    ) throws -> (text: String, mediaPath: String?, editDate: Int64)? {
        let sql = """
        SELECT text, mediaPath, editDate
        FROM EditedMessage
        WHERE userId = ? AND dialogId = ? AND messageId = ?
        ORDER BY fakeId DESC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)
        sqlite3_bind_int64(statement, 3, messageId)

        let stepRc = sqlite3_step(statement)
        if stepRc == SQLITE_ROW {
            let text = Self.readOptionalText(statement, index: 0) ?? ""
            let mediaPath = Self.readOptionalText(statement, index: 1)
            let editDate = sqlite3_column_int64(statement, 2)
            return (text: text, mediaPath: mediaPath, editDate: editDate)
        } else if stepRc == SQLITE_DONE {
            return nil
        } else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func fetchMessages(
        table: String,
        userId: Int64,
        dialogId: Int64,
        messageId: Int64?
    ) throws -> [AyuStoredMessageSnapshot] {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql: String
        if messageId != nil {
            sql = """
            SELECT \(Self.messageSelectColumns)
            FROM \(table)
            WHERE userId = ? AND dialogId = ? AND messageId = ?
            ORDER BY entityCreateDate ASC, fakeId ASC;
            """
        } else {
            sql = """
            SELECT \(Self.messageSelectColumns)
            FROM \(table)
            WHERE userId = ? AND dialogId = ?
            ORDER BY messageId ASC, fakeId ASC;
            """
        }

        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)
        if let messageId = messageId {
            sqlite3_bind_int64(statement, 3, messageId)
        }

        return try self.readMessageRowsUnlocked(handle: handle, statement: statement)
    }

    private func deleteByDialog(table: String, userId: Int64, dialogId: Int64) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql = "DELETE FROM \(table) WHERE userId = ? AND dialogId = ?;"
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        sqlite3_bind_int64(statement, 2, dialogId)

        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func countRowsUnlocked(handle: OpaquePointer, table: String, userId: Int64) throws -> Int {
        let sql = "SELECT COUNT(*) FROM \(table) WHERE userId = ?;"
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, userId)
        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_ROW else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func computeDatabaseSizeBytesUnlocked(handle: OpaquePointer) throws -> Int64 {
        if self.databasePath != ":memory:" {
            let fileManager = FileManager.default
            var total: Int64 = 0
            for suffix in ["", "-wal", "-shm"] {
                let candidate = self.databasePath + suffix
                if let attrs = try? fileManager.attributesOfItem(atPath: candidate),
                   let size = attrs[.size] as? NSNumber {
                    total += size.int64Value
                }
            }
            if total > 0 {
                return total
            }
        }
        let pageCount = Int64(try self.queryInt32PragmaUnlocked(handle, sql: "PRAGMA page_count;"))
        let pageSize = Int64(try self.queryInt32PragmaUnlocked(handle, sql: "PRAGMA page_size;"))
        return max(0, pageCount * pageSize)
    }

    private func queryInt32PragmaUnlocked(_ handle: OpaquePointer, sql: String) throws -> Int32 {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: rc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            return 0
        }
        return sqlite3_column_int(statement, 0)
    }

    private func readMessageRowsUnlocked(
        handle: OpaquePointer,
        statement: OpaquePointer
    ) throws -> [AyuStoredMessageSnapshot] {
        var results: [AyuStoredMessageSnapshot] = []
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                results.append(Self.readSnapshot(from: statement, columnOffset: 0))
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return results
    }

    private static func readSnapshot(from statement: OpaquePointer, columnOffset offset: Int32) -> AyuStoredMessageSnapshot {
        return AyuStoredMessageSnapshot(
            userId: sqlite3_column_int64(statement, offset + 0),
            dialogId: sqlite3_column_int64(statement, offset + 1),
            topicId: sqlite3_column_int64(statement, offset + 2),
            messageId: sqlite3_column_int64(statement, offset + 3),
            peerId: sqlite3_column_int64(statement, offset + 4),
            fromId: sqlite3_column_int64(statement, offset + 5),
            date: sqlite3_column_int64(statement, offset + 6),
            editDate: sqlite3_column_int64(statement, offset + 7),
            entityCreateDate: sqlite3_column_int64(statement, offset + 8),
            text: Self.readOptionalText(statement, index: offset + 9) ?? "",
            mediaPath: Self.readOptionalText(statement, index: offset + 10),
            authorName: Self.readOptionalText(statement, index: offset + 11),
            isOutgoing: sqlite3_column_int64(statement, offset + 12) != 0,
            replyToMsgId: sqlite3_column_int64(statement, offset + 13),
            groupedId: sqlite3_column_int64(statement, offset + 14),
            mediaType: Self.readOptionalText(statement, index: offset + 15),
            mimeType: Self.readOptionalText(statement, index: offset + 16),
            fileName: Self.readOptionalText(statement, index: offset + 17),
            entitiesJson: Self.readOptionalText(statement, index: offset + 18)
        )
    }

    // MARK: - Internal Regex Filter SQL Helpers

    private func fetchRegexFiltersUnlocked(handle: OpaquePointer) throws -> [AyuRegexFilter] {
        let sql = """
        SELECT id, text, enabled, reversed, caseInsensitive, dialogId
        FROM RegexFilter
        ORDER BY rowid ASC;
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        var results: [AyuRegexFilter] = []
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                let id = Self.readBlob(statement, index: 0)
                let text = Self.readOptionalText(statement, index: 1) ?? ""
                let enabled = sqlite3_column_int64(statement, 2) != 0
                let reversed = sqlite3_column_int64(statement, 3) != 0
                let caseInsensitive = sqlite3_column_int64(statement, 4) != 0
                let dialogId: Int64? = sqlite3_column_type(statement, 5) == SQLITE_NULL
                    ? nil
                    : sqlite3_column_int64(statement, 5)
                results.append(
                    AyuRegexFilter(
                        id: id,
                        text: text,
                        enabled: enabled,
                        reversed: reversed,
                        caseInsensitive: caseInsensitive,
                        dialogId: dialogId
                    )
                )
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return results
    }

    private func upsertRegexFilterUnlocked(handle: OpaquePointer, filter: AyuRegexFilter) throws {
        let sql = """
        INSERT OR REPLACE INTO RegexFilter (id, text, enabled, reversed, caseInsensitive, dialogId)
        VALUES (?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        Self.bindBlob(statement, index: 1, value: filter.id)
        sqlite3_bind_text(statement, 2, filter.text, -1, Self.sqliteTransient)
        sqlite3_bind_int64(statement, 3, filter.enabled ? 1 : 0)
        sqlite3_bind_int64(statement, 4, filter.reversed ? 1 : 0)
        sqlite3_bind_int64(statement, 5, filter.caseInsensitive ? 1 : 0)
        if let dialogId = filter.dialogId {
            sqlite3_bind_int64(statement, 6, dialogId)
        } else {
            sqlite3_bind_null(statement, 6)
        }

        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func deleteRegexFilterUnlocked(handle: OpaquePointer, id: Data) throws {
        let deleteFilterSql = "DELETE FROM RegexFilter WHERE id = ?;"
        var filterStmt: OpaquePointer?
        let filterPrepareRc = sqlite3_prepare_v2(handle, deleteFilterSql, -1, &filterStmt, nil)
        guard filterPrepareRc == SQLITE_OK, let filterStatement = filterStmt else {
            throw AyuHistoryStoreError.sqlFailed(code: filterPrepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(filterStatement) }

        Self.bindBlob(filterStatement, index: 1, value: id)
        let filterStepRc = sqlite3_step(filterStatement)
        guard filterStepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: filterStepRc, message: String(cString: sqlite3_errmsg(handle)))
        }

        let deleteExclusionsSql = "DELETE FROM RegexFilterGlobalExclusion WHERE filterId = ?;"
        var exclStmt: OpaquePointer?
        let exclPrepareRc = sqlite3_prepare_v2(handle, deleteExclusionsSql, -1, &exclStmt, nil)
        guard exclPrepareRc == SQLITE_OK, let exclStatement = exclStmt else {
            throw AyuHistoryStoreError.sqlFailed(code: exclPrepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(exclStatement) }

        Self.bindBlob(exclStatement, index: 1, value: id)
        let exclStepRc = sqlite3_step(exclStatement)
        guard exclStepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: exclStepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func clearRegexFiltersUnlocked() throws {
        try self.execUnlocked("DELETE FROM RegexFilterGlobalExclusion;")
        try self.execUnlocked("DELETE FROM RegexFilter;")
    }

    private func fetchGlobalFilterExclusionsUnlocked(handle: OpaquePointer) throws -> [AyuFilterExclusion] {
        let sql = """
        SELECT dialogId, filterId
        FROM RegexFilterGlobalExclusion
        ORDER BY fakeId ASC;
        """
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        var results: [AyuFilterExclusion] = []
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                let dialogId = sqlite3_column_int64(statement, 0)
                let filterId = Self.readBlob(statement, index: 1)
                results.append(AyuFilterExclusion(dialogId: dialogId, filterId: filterId))
            } else if stepRc == SQLITE_DONE {
                break
            } else {
                throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return results
    }

    private func addGlobalFilterExclusionUnlocked(handle: OpaquePointer, exclusion: AyuFilterExclusion) throws {
        let existsSql = """
        SELECT 1 FROM RegexFilterGlobalExclusion
        WHERE dialogId = ? AND filterId = ?
        LIMIT 1;
        """
        var existsStmt: OpaquePointer?
        let existsPrepareRc = sqlite3_prepare_v2(handle, existsSql, -1, &existsStmt, nil)
        guard existsPrepareRc == SQLITE_OK, let existsStatement = existsStmt else {
            throw AyuHistoryStoreError.sqlFailed(code: existsPrepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(existsStatement) }

        sqlite3_bind_int64(existsStatement, 1, exclusion.dialogId)
        Self.bindBlob(existsStatement, index: 2, value: exclusion.filterId)

        let existsStepRc = sqlite3_step(existsStatement)
        if existsStepRc == SQLITE_ROW {
            return
        }
        guard existsStepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: existsStepRc, message: String(cString: sqlite3_errmsg(handle)))
        }

        let insertSql = """
        INSERT INTO RegexFilterGlobalExclusion (dialogId, filterId)
        VALUES (?, ?);
        """
        var insertStmt: OpaquePointer?
        let insertPrepareRc = sqlite3_prepare_v2(handle, insertSql, -1, &insertStmt, nil)
        guard insertPrepareRc == SQLITE_OK, let insertStatement = insertStmt else {
            throw AyuHistoryStoreError.sqlFailed(code: insertPrepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(insertStatement) }

        sqlite3_bind_int64(insertStatement, 1, exclusion.dialogId)
        Self.bindBlob(insertStatement, index: 2, value: exclusion.filterId)

        let insertStepRc = sqlite3_step(insertStatement)
        guard insertStepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: insertStepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func removeGlobalFilterExclusionUnlocked(handle: OpaquePointer, exclusion: AyuFilterExclusion) throws {
        let sql = "DELETE FROM RegexFilterGlobalExclusion WHERE dialogId = ? AND filterId = ?;"
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: prepareRc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, exclusion.dialogId)
        Self.bindBlob(statement, index: 2, value: exclusion.filterId)

        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_DONE else {
            throw AyuHistoryStoreError.sqlFailed(code: stepRc, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    private static func bindBlob(_ statement: OpaquePointer, index: Int32, value: Data) {
        if value.isEmpty {
            var emptyByte: UInt8 = 0
            sqlite3_bind_blob(statement, index, &emptyByte, 0, Self.sqliteTransient)
            return
        }
        value.withUnsafeBytes { rawBuffer in
            _ = sqlite3_bind_blob(statement, index, rawBuffer.baseAddress, Int32(rawBuffer.count), Self.sqliteTransient)
        }
    }

    private static func readBlob(_ statement: OpaquePointer, index: Int32) -> Data {
        let byteCount = Int(sqlite3_column_bytes(statement, index))
        guard byteCount > 0, let ptr = sqlite3_column_blob(statement, index) else {
            return Data()
        }
        return Data(bytes: ptr, count: byteCount)
    }

    private static func bindOptionalText(_ statement: OpaquePointer, index: Int32, value: String?) {
        if let value = value {
            sqlite3_bind_text(statement, index, value, -1, Self.sqliteTransient)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private static func readOptionalText(_ statement: OpaquePointer, index: Int32) -> String? {
        guard let ptr = sqlite3_column_text(statement, index) else {
            return nil
        }
        return String(cString: ptr)
    }

    private static func pickRicherOptional(_ existing: String?, _ incoming: String?) -> String? {
        if let existing = existing, !existing.isEmpty {
            return existing
        }
        if let incoming = incoming, !incoming.isEmpty {
            return incoming
        }
        return existing ?? incoming
    }

    private func execUnlocked(_ sql: String) throws {
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            if let errMsg = errMsg {
                sqlite3_free(errMsg)
            }
            throw AyuHistoryStoreError.sqlFailed(code: rc, message: message)
        }
    }
}
