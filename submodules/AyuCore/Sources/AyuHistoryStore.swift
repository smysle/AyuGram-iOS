import Foundation
import sqlcipher

public enum AyuHistoryStoreError: Error, Equatable, Sendable {
    case openFailed(code: Int32, message: String)
    case sqlFailed(code: Int32, message: String)
    case storeClosed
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
        mediaPath: String? = nil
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
    }
}

/// Standalone SQLCipher database for AyuGram anti-delete snapshots, edit history, and regex filters.
/// Completely isolated from upstream storage layers (zero Postbox dependency).
public final class AyuHistoryStore {
    public static let schemaUserVersion: Int32 = 101

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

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
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, "PRAGMA user_version;", -1, &stmt, nil)
        guard rc == SQLITE_OK, let statement = stmt else {
            throw AyuHistoryStoreError.sqlFailed(code: rc, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            return 0
        }
        return sqlite3_column_int(statement, 0)
    }

    public func recordDeletedMessage(_ snapshot: AyuStoredMessageSnapshot) throws {
        try self.insertMessage(table: "DeletedMessage", snapshot: snapshot)
    }

    public func recordEditedMessage(_ snapshot: AyuStoredMessageSnapshot) throws {
        try self.insertMessage(table: "EditedMessage", snapshot: snapshot)
    }

    public func fetchDeletedMessages(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64? = nil
    ) throws -> [AyuStoredMessageSnapshot] {
        return try self.fetchMessages(table: "DeletedMessage", userId: userId, dialogId: dialogId, messageId: messageId)
    }

    public func fetchEditedMessages(
        userId: Int64,
        dialogId: Int64,
        messageId: Int64
    ) throws -> [AyuStoredMessageSnapshot] {
        return try self.fetchMessages(table: "EditedMessage", userId: userId, dialogId: dialogId, messageId: messageId)
    }

    private func configureAndMigrateUnlocked() throws {
        try self.execUnlocked("PRAGMA journal_mode = WAL;")
        try self.execUnlocked("PRAGMA synchronous = NORMAL;")
        try self.execUnlocked("PRAGMA temp_store = MEMORY;")
        try self.execUnlocked("PRAGMA cache_size = -16000;")

        let schemaStatements: [String] = [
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
                mediaPath TEXT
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
                mediaPath TEXT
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
            "CREATE INDEX IF NOT EXISTS idx_deleted_msg_topic ON DeletedMessage (userId, dialogId, topicId, messageId);",
            "CREATE INDEX IF NOT EXISTS idx_deleted_msg_dialog ON DeletedMessage (userId, dialogId, messageId);",
            "CREATE INDEX IF NOT EXISTS idx_edited_msg_dialog ON EditedMessage (userId, dialogId, messageId);",
            "CREATE INDEX IF NOT EXISTS idx_regex_filter_dialog ON RegexFilter (dialogId);",
            "CREATE INDEX IF NOT EXISTS idx_regex_excl_pair ON RegexFilterGlobalExclusion (dialogId, filterId);",
            "CREATE INDEX IF NOT EXISTS idx_regex_excl_filter ON RegexFilterGlobalExclusion (filterId);",
            "PRAGMA user_version = \(Self.schemaUserVersion);",
        ]

        for sql in schemaStatements {
            try self.execUnlocked(sql)
        }
    }

    private func insertMessage(table: String, snapshot: AyuStoredMessageSnapshot) throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let handle = self.db else {
            throw AyuHistoryStoreError.storeClosed
        }

        let sql = """
        INSERT INTO \(table) (
            userId, dialogId, topicId, messageId, peerId, fromId, date, editDate, entityCreateDate, text, mediaPath
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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
        if let mediaPath = snapshot.mediaPath {
            sqlite3_bind_text(statement, 11, mediaPath, -1, Self.sqliteTransient)
        } else {
            sqlite3_bind_null(statement, 11)
        }

        let stepRc = sqlite3_step(statement)
        guard stepRc == SQLITE_DONE else {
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
            SELECT userId, dialogId, topicId, messageId, peerId, fromId, date, editDate, entityCreateDate, text, mediaPath
            FROM \(table)
            WHERE userId = ? AND dialogId = ? AND messageId = ?
            ORDER BY entityCreateDate ASC, fakeId ASC;
            """
        } else {
            sql = """
            SELECT userId, dialogId, topicId, messageId, peerId, fromId, date, editDate, entityCreateDate, text, mediaPath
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

        var results: [AyuStoredMessageSnapshot] = []
        while true {
            let stepRc = sqlite3_step(statement)
            if stepRc == SQLITE_ROW {
                let textPtr = sqlite3_column_text(statement, 9)
                let text = textPtr.map { String(cString: $0) } ?? ""
                let mediaPtr = sqlite3_column_text(statement, 10)
                let mediaPath = mediaPtr.map { String(cString: $0) }

                results.append(
                    AyuStoredMessageSnapshot(
                        userId: sqlite3_column_int64(statement, 0),
                        dialogId: sqlite3_column_int64(statement, 1),
                        topicId: sqlite3_column_int64(statement, 2),
                        messageId: sqlite3_column_int64(statement, 3),
                        peerId: sqlite3_column_int64(statement, 4),
                        fromId: sqlite3_column_int64(statement, 5),
                        date: sqlite3_column_int64(statement, 6),
                        editDate: sqlite3_column_int64(statement, 7),
                        entityCreateDate: sqlite3_column_int64(statement, 8),
                        text: text,
                        mediaPath: mediaPath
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
