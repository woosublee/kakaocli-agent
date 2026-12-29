import CSQLCipher
import Foundation

/// Reads KakaoTalk's encrypted SQLite database using SQLCipher.
public final class DatabaseReader: @unchecked Sendable {
    private var db: OpaquePointer?
    public let databasePath: String

    public init(databasePath: String) {
        self.databasePath = databasePath
    }

    deinit {
        close()
    }

    /// Open the database. If a key is provided, attempts PRAGMA key (requires SQLCipher).
    /// Tries cipher compatibility modes 3 and 4 (for newer KakaoTalk versions).
    public func open(key: String? = nil) throws {
        guard FileManager.default.fileExists(atPath: databasePath) else {
            throw KakaoError.databaseNotFound(databasePath)
        }

        if let key {
            // Try compatibility mode 3 first (legacy), then 4 (newer versions)
            let compatModes = [3, 4]
            for compat in compatModes {
                // Close previous attempt if any
                if db != nil { sqlite3_close(db); db = nil }

                let result = sqlite3_open_v2(
                    databasePath, &db,
                    SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil
                )
                guard result == SQLITE_OK else {
                    let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
                    throw KakaoError.databaseOpenFailed(msg)
                }

                do {
                    try exec("PRAGMA cipher_default_compatibility = \(compat)")
                    try exec("PRAGMA KEY='\(key)'")
                    try exec("SELECT count(*) FROM sqlite_master")
                    return // success
                } catch {
                    continue
                }
            }
            throw KakaoError.databaseOpenFailed(
                "PRAGMA key failed with all cipher compatibility modes — " +
                "database is encrypted and key may be wrong, or SQLCipher may not be linked. " +
                "Install via: brew install sqlcipher"
            )
        } else {
            let result = sqlite3_open_v2(
                databasePath, &db,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil
            )
            guard result == SQLITE_OK else {
                let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
                throw KakaoError.databaseOpenFailed(msg)
            }
        }
    }

    /// Try opening the database with a key. Returns true if the key is valid.
    public func tryOpen(key: String) -> Bool {
        do {
            try open(key: key)
            return true
        } catch {
            close()
            return false
        }
    }

    public func close() {
        if let db {
            sqlite3_close(db)
        }
        db = nil
    }

    // MARK: - Queries

    /// List chat rooms, most recently active first. A nil limit returns every room.
    public func chats(limit: Int? = 50) throws -> [Chat] {
        struct Raw {
            let id: Int64, type: Chat.ChatType, name: String?, memberIds: [Int64]
            let memberCount: Int, lastId: Int64?, lastAt: Date?, unread: Int
        }
        // chatName is the name I gave the room; NTChatMeta type 3 is the title shared by its members.
        let sql = """
            SELECT r.chatId, r.type,
                   COALESCE(NULLIF(r.chatName, ''), NULLIF(t.content, ''), NULLIF(u.displayName, ''), NULLIF(u.friendNickName, ''),
                            NULLIF(u.nickName, ''), NULLIF(o.linkName, '')),
                   r.displayMemberIds, r.activeMembersCount, r.lastLogId, r.lastUpdatedAt, r.countOfNewMessage
            FROM NTChatRoom r
            LEFT JOIN NTUser u ON r.directChatMemberUserId = u.userId AND u.linkId = 0 AND u.userId != 0
            LEFT JOIN NTOpenLink o ON r.linkId = o.linkId AND r.linkId != 0
            LEFT JOIN NTChatMeta t ON t.chatId = r.chatId AND t.type = 3
            ORDER BY r.lastUpdatedAt DESC, r.chatId
            LIMIT ?
            """
        let raws = try query(sql, bind: [.int64(Int64(limit ?? -1))]) { row in
            Raw(id: row.int64(0), type: Chat.ChatType(code: row.int(1)), name: row.string(2),
                memberIds: row.int64Array(3), memberCount: row.int(4), lastId: row.optionalInt64(5),
                lastAt: row.optionalKakaoDate(6), unread: row.int(7))
        }

        var names: [Int64: String] = [:]
        if raws.contains(where: { $0.name == nil && !$0.memberIds.isEmpty }) {
            let users = try query("""
                SELECT userId, COALESCE(NULLIF(displayName, ''), NULLIF(friendNickName, ''), NULLIF(nickName, ''))
                FROM NTUser WHERE linkId = 0
                """, bind: []) { (id: $0.int64(0), name: $0.string(1)) }
            for user in users { names[user.id] = user.name }
        }

        return raws.map { raw in
            let name: String
            switch raw.type {
            case .selfChat: name = raw.name ?? "나와의 채팅"
            case .system: name = raw.name ?? "(system)"
            default: name = raw.name ?? Self.memberLabel(raw.memberIds, names: names, memberCount: raw.memberCount)
            }
            return Chat(id: raw.id, type: raw.type, displayName: name, memberCount: raw.memberCount,
                        lastMessageId: raw.lastId, lastMessageAt: raw.lastAt, unreadCount: raw.unread)
        }
    }

    /// Label for a room without a stored name, e.g. "A, B 외 3명". The count excludes me.
    static func memberLabel(_ ids: [Int64], names: [Int64: String], memberCount: Int) -> String {
        let shown = ids.compactMap { names[$0] }.prefix(4)
        guard !shown.isEmpty else { return "(unknown)" }
        let rest = memberCount - 1 - shown.count
        return shown.joined(separator: ", ") + (rest > 0 ? " 외 \(rest)명" : "")
    }

    /// Read messages matching the filter, newest first.
    public func messages(_ filter: MessageFilter) throws -> [Message] {
        let deletedFlag = Message.MessageType.deletedFlag
        var conditions: [String] = []
        var bindings: [SQLValue] = []

        if let chatId = filter.chatId {
            conditions.append("m.chatId = ?")
            bindings.append(.int64(chatId))
        }
        // KakaoTalk stores timestamps as seconds since epoch
        if let since = filter.since {
            conditions.append("m.sentAt >= ?")
            bindings.append(.int64(Int64(since.timeIntervalSince1970)))
        }
        if let until = filter.until {
            conditions.append("m.sentAt < ?")
            bindings.append(.int64(Int64(until.timeIntervalSince1970)))
        }
        if let before = filter.beforeMessageId {
            let found = try query("SELECT sentAt FROM NTChatMessage WHERE logId = ? LIMIT 1",
                                  bind: [.int64(before)]) { $0.int64(0) }
            guard let sentAt = found.first else { throw KakaoError.sqlError("message \(before) not found") }
            conditions.append("(m.sentAt, m.logId) < (?, ?)")
            bindings += [.int64(sentAt), .int64(before)]
        }
        if !filter.keywords.isEmpty {
            let likes = filter.keywords.map { _ in "m.message LIKE ? ESCAPE '\\'" }
            conditions.append("(" + likes.joined(separator: " OR ") + ")")
            bindings += filter.keywords.map { .string("%\(Self.escapeLike($0))%") }
            // A hit would reveal what a deleted message said, so skip them here.
            if !filter.includeDeleted { conditions.append("(m.type & \(deletedFlag)) = 0") }
        }
        if filter.excludeChannels {
            conditions.append("m.chatId NOT IN (SELECT chatId FROM NTChatRoom WHERE type = 2)")
        }

        // Page first, then look up names, so the lookups only run for returned rows.
        // Open chat users are stored under the room's linkId, everyone else under 0.
        let sql = """
            WITH page AS (
                SELECT m.logId, m.chatId, m.authorId, m.message, m.type, m.sentAt, m.attachment
                FROM NTChatMessage m
                \(conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND "))
                ORDER BY m.sentAt DESC, m.logId DESC
                LIMIT ?
            )
            SELECT p.logId, p.chatId, p.authorId,
                   (SELECT COALESCE(NULLIF(u.displayName, ''), NULLIF(u.friendNickName, ''), NULLIF(u.nickName, ''))
                    FROM NTUser u WHERE u.userId = p.authorId
                    ORDER BY u.linkId IN (SELECT r.linkId FROM NTChatRoom r WHERE r.chatId = p.chatId) DESC, u.linkId
                    LIMIT 1),
                   p.message, p.type, p.sentAt, p.attachment
            FROM page p
            ORDER BY p.sentAt DESC, p.logId DESC
            """
        bindings.append(.int64(Int64(filter.limit)))

        let myUserId = try self.myUserId()
        return try query(sql, bind: bindings) { row in
            let code = row.int(5)
            let deleted = code & deletedFlag != 0
            let type = Message.MessageType(code: code)
            let visible = !deleted || filter.includeDeleted
            var extra: [String: Any] = [:]
            if visible, type == .reply || type == .file, let json = row.string(7) {
                extra = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
            }
            return Message(
                id: row.int64(0),
                chatId: row.int64(1),
                senderId: row.int64(2),
                senderName: row.string(3),
                text: visible ? row.string(4) : nil,
                type: type,
                typeCode: code,
                isDeleted: deleted,
                createdAt: row.kakaoDate(6),
                isFromMe: row.int64(2) == myUserId,
                replyTo: type == .reply ? extra["src_message"] as? String : nil,
                fileName: type == .file ? extra["name"] as? String : nil
            )
        }
    }

    /// Make a keyword literal inside LIKE ... ESCAPE '\\'. Stored Korean text is precomposed (NFC).
    static func escapeLike(_ keyword: String) -> String {
        var out = keyword.precomposedStringWithCanonicalMapping
        for special in ["\\", "%", "_"] { out = out.replacingOccurrences(of: special, with: "\\" + special) }
        return out
    }

    // MARK: - Sending support

    /// Every room with what KakaoTalk uses for its title, most recently active first.
    public func chatLabels() throws -> [ChatLabel] {
        let users = try query("""
            SELECT userId, COALESCE(NULLIF(displayName, ''), NULLIF(friendNickName, ''), NULLIF(nickName, ''))
            FROM NTUser WHERE linkId = 0
            """, bind: []) { (id: $0.int64(0), name: $0.string(1)) }
        var names: [Int64: String] = [:]
        for user in users { names[user.id] = user.name }
        return try query("""
            SELECT r.chatId, r.type,
                   COALESCE(NULLIF(r.chatName, ''), NULLIF(t.content, ''), NULLIF(u.displayName, ''), NULLIF(u.friendNickName, ''),
                            NULLIF(u.nickName, ''), NULLIF(o.linkName, '')),
                   r.displayMemberIds
            FROM NTChatRoom r
            LEFT JOIN NTUser u ON r.directChatMemberUserId = u.userId AND u.linkId = 0 AND u.userId != 0
            LEFT JOIN NTOpenLink o ON r.linkId = o.linkId AND r.linkId != 0
            LEFT JOIN NTChatMeta t ON t.chatId = r.chatId AND t.type = 3
            ORDER BY r.lastUpdatedAt DESC, r.chatId
            """, bind: []) { row in
            let ids = row.int64Array(3)
            let members = ids.compactMap { names[$0] }
            // An unknown member makes the title unknowable, so leave the names out.
            return ChatLabel(chatId: row.int64(0), type: Chat.ChatType(code: row.int(1)), name: row.string(2),
                             memberNames: members.count == ids.count ? members : [])
        }
    }

    /// The newest plain text messages of a chat, newest first.
    public func recentTexts(chatId: Int64, limit: Int) throws -> [String] {
        try query("""
            SELECT message FROM NTChatMessage
            WHERE chatId = ? AND type = 1 AND message != ''
            ORDER BY sentAt DESC, logId DESC LIMIT ?
            """, bind: [.int64(chatId), .int64(Int64(limit))]) { $0.string(0) ?? "" }
    }

    /// The newest message of a chat if it is plain text, otherwise nil.
    public func newestText(chatId: Int64) throws -> String? {
        try query("""
            SELECT CASE WHEN type = 1 THEN message END FROM NTChatMessage
            WHERE chatId = ? ORDER BY sentAt DESC, logId DESC LIMIT 1
            """, bind: [.int64(chatId)]) { $0.string(0) }.first ?? nil
    }

    /// ID of the newest message the server has acknowledged in a chat.
    public func lastMessageId(chatId: Int64) throws -> Int64 {
        try query("SELECT COALESCE(MAX(logId), 0) FROM NTChatMessage WHERE chatId = ? AND logId < ?",
                  bind: [.int64(chatId), .int64(.max)]) { $0.int64(0) }.first ?? 0
    }

    /// ID of my message with exactly this text, newer than the given one. Messages still
    /// on their way carry a placeholder ID (Int64.max) and do not count.
    public func sentMessageId(_ text: String, chatId: Int64, after baseline: Int64) throws -> Int64? {
        try query("""
            SELECT logId FROM NTChatMessage
            WHERE chatId = ? AND logId > ? AND logId < ? AND authorId = ? AND message = ?
            ORDER BY logId LIMIT 1
            """, bind: [.int64(chatId), .int64(baseline), .int64(.max), .int64(try myUserId()), .string(text)]) {
            $0.int64(0)
        }.first
    }

    /// One person's text messages in a chat since a moment, oldest first, without deleted ones.
    public func texts(from sender: Int64, chatId: Int64, since: Date) throws -> [String] {
        try query("""
            SELECT message FROM NTChatMessage
            WHERE chatId = ? AND authorId = ? AND sentAt >= ? AND type = 1 AND message != ''
            ORDER BY sentAt, logId
            """, bind: [.int64(chatId), .int64(sender), .int64(Int64(since.timeIntervalSince1970))]) { $0.string(0) ?? "" }
    }

    /// Whether I sent the chat a message starting with the given text since a moment.
    public func didSend(prefix: String, chatId: Int64, since: Date) throws -> Bool {
        try !query("""
            SELECT 1 FROM NTChatMessage
            WHERE chatId = ? AND authorId = ? AND sentAt >= ? AND (type & 16384) = 0
              AND message LIKE ? ESCAPE '\\'
            LIMIT 1
            """, bind: [.int64(chatId), .int64(try myUserId()), .int64(Int64(since.timeIntervalSince1970)),
                        .string(Self.escapeLike(prefix) + "%")]) { _ in true }.isEmpty
    }

    /// Get the logged-in user's ID from NTChatContext.
    public func myUserId() throws -> Int64 {
        let results = try query("SELECT userId FROM NTChatContext LIMIT 1", bind: []) { row in
            row.int64(0)
        }
        return results.first ?? 0
    }

    /// Get the maximum logId in the messages table (used by DatabaseWatcher).
    public func maxLogId() throws -> Int64 {
        let results = try query("SELECT MAX(logId) FROM NTChatMessage", bind: []) { row in
            row.optionalInt64(0)
        }
        return results.first.flatMap { $0 } ?? 0
    }

    /// Get messages with logId strictly greater than the given value.
    /// Returns SyncMessage structs suitable for JSON streaming.
    public func messagesSince(logId: Int64, myUserId: Int64) throws -> [SyncMessage] {
        let sql = """
            SELECT m.logId, m.chatId,
                   COALESCE(r.chatName, u.displayName, u.friendNickName, u.nickName) as chatName,
                   m.authorId,
                   COALESCE(u2.displayName, u2.friendNickName, u2.nickName) as senderName,
                   m.message, m.type, m.sentAt
            FROM NTChatMessage m
            LEFT JOIN NTChatRoom r ON m.chatId = r.chatId
            LEFT JOIN NTUser u ON r.directChatMemberUserId = u.userId AND u.linkId = 0
            LEFT JOIN NTUser u2 ON m.authorId = u2.userId AND u2.linkId = 0
            WHERE m.logId > ?
            ORDER BY m.logId ASC
            LIMIT 100
            """
        let formatter = ISO8601DateFormatter()
        return try query(sql, bind: [.int64(logId)]) { row in
            SyncMessage(
                type: "message",
                logId: row.int64(0),
                chatId: row.int64(1),
                chatName: row.string(2),
                senderId: row.int64(3),
                senderName: row.string(4),
                text: row.string(5),
                messageType: row.int(6),
                timestamp: formatter.string(from: row.kakaoDate(7)),
                isFromMe: row.int64(3) == myUserId
            )
        }
    }

    /// Run an arbitrary read-only SQL query and return results as arrays of Any.
    public func rawQuery(_ sql: String) throws -> [[Any]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            throw KakaoError.sqlError("prepare: \(msg)")
        }
        defer { sqlite3_finalize(stmt) }

        let colCount = sqlite3_column_count(stmt)
        var results: [[Any]] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            defer { status = sqlite3_step(stmt) }
            var row: [Any] = []
            for i in 0..<colCount {
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER:
                    row.append(sqlite3_column_int64(stmt, i))
                case SQLITE_FLOAT:
                    row.append(sqlite3_column_double(stmt, i))
                case SQLITE_TEXT:
                    row.append(String(cString: sqlite3_column_text(stmt, i)))
                case SQLITE_NULL:
                    row.append("")
                default:
                    row.append("")
                }
            }
            results.append(row)
        }
        try checkDone(status)
        return results
    }

    /// Discover the actual database schema.
    public func schema() throws -> [(name: String, sql: String)] {
        try query(
            "SELECT name, sql FROM sqlite_master WHERE type='table' ORDER BY name",
            bind: []
        ) { row in
            (name: row.string(0) ?? "", sql: row.string(1) ?? "")
        }
    }

    // MARK: - SQLite Helpers

    enum SQLValue {
        case int(Int)
        case int64(Int64)
        case double(Double)
        case string(String)
        case null
    }

    private func exec(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if result != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(errMsg)
            throw KakaoError.sqlError(msg)
        }
    }

    private func query<T>(_ sql: String, bind: [SQLValue], transform: (Row) -> T) throws -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            throw KakaoError.sqlError("prepare: \(msg)")
        }
        defer { sqlite3_finalize(stmt) }

        for (i, value) in bind.enumerated() {
            let idx = Int32(i + 1)
            switch value {
            case .int(let v): sqlite3_bind_int(stmt, idx, Int32(v))
            case .int64(let v): sqlite3_bind_int64(stmt, idx, v)
            case .double(let v): sqlite3_bind_double(stmt, idx, v)
            case .string(let v): sqlite3_bind_text(stmt, idx, v, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }

        var results: [T] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            results.append(transform(Row(stmt: stmt!)))
            status = sqlite3_step(stmt)
        }
        try checkDone(status)
        return results
    }

    /// Fail when a read stopped early, so a partial result never looks complete.
    private func checkDone(_ status: Int32) throws {
        guard status == SQLITE_DONE else {
            throw KakaoError.sqlError("step: " + (db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"))
        }
    }

    struct Row {
        let stmt: OpaquePointer

        func int(_ col: Int32) -> Int {
            Int(sqlite3_column_int(stmt, col))
        }

        func int64(_ col: Int32) -> Int64 {
            sqlite3_column_int64(stmt, col)
        }

        func optionalInt64(_ col: Int32) -> Int64? {
            sqlite3_column_type(stmt, col) == SQLITE_NULL ? nil : int64(col)
        }

        func string(_ col: Int32) -> String? {
            guard let ptr = sqlite3_column_text(stmt, col) else { return nil }
            return String(cString: ptr)
        }

        /// Decode a binary plist holding an array of integers (e.g. displayMemberIds).
        func int64Array(_ col: Int32) -> [Int64] {
            guard let ptr = sqlite3_column_blob(stmt, col) else { return [] }
            let data = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, col)))
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [NSNumber]
            return (list ?? []).map(\.int64Value)
        }

        func bool(_ col: Int32) -> Bool {
            sqlite3_column_int(stmt, col) != 0
        }

        /// KakaoTalk stores timestamps as seconds since epoch.
        func kakaoDate(_ col: Int32) -> Date {
            let ts = sqlite3_column_int64(stmt, col)
            return Date(timeIntervalSince1970: Double(ts))
        }

        func optionalKakaoDate(_ col: Int32) -> Date? {
            let val = sqlite3_column_int64(stmt, col)
            return val == 0 ? nil : Date(timeIntervalSince1970: Double(val))
        }
    }
}
