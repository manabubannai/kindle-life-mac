import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct Book: Identifiable, Hashable {
    public var id: Int64
    public var title: String
    public var author: String?
    public var highlightCount: Int
    /// コピー上限で本文が取れなかったハイライトの件数（ウォールにはまとめて1枚だけ出す）
    public var limitedCount: Int = 0
}

public struct Highlight: Identifiable, Hashable {
    public var id: Int64
    public var bookId: Int64
    public var bookTitle: String
    public var page: String?
    public var locStart: Int?
    public var locEnd: Int?
    public var addedAt: Date
    public var content: String
    public var hash: String
    /// 紐付くメモ（あれば）
    public var noteContent: String?
    public var noteId: Int64?
    /// 本文がAmazonのコピー上限で取れていない（位置と日付だけが有効）
    public var isLimited: Bool = false
}

public struct TaskRow: Identifiable, Hashable {
    public enum Status: String {
        case pending, running, done, failed
        /// ユーザーが片付けたタスク。一覧に出さないが行は残す
        /// （行を消すと次回同期で同じメモから再検出・再実行されてしまうため）
        case dismissed
        /// ユーザーが完全削除したタスク。dismissedと同様に行は残し、
        /// 再同期で復活しないようにする（一覧にも完了済みにも出さない）
        case deleted
    }
    public var id: Int64
    public var noteId: Int64
    public var bookTitle: String
    public var noteContent: String
    public var highlightContent: String?
    public var status: Status
    public var result: String?
    public var error: String?
    public var model: String?
    public var createdAt: Date
    public var executedAt: Date?
}

public struct SyncStats {
    public var newHighlights: Int
    public var newOrUpdatedNotes: Int
    public var newTasks: Int
    /// コピー上限で欠けていた本文を、Web版ノートブックから埋められた件数
    public var filledFromNotebook: Int = 0
    /// 埋められず、位置だけが残った件数
    public var stillLimited: Int = 0
}

/// SQLite永続化（依存ゼロ・OS同梱のsqlite3を直接使用）
public final class Store {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "kindlelife.store")

    public init(path: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true)
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            throw StoreError.openFailed(path)
        }
        try exec("PRAGMA journal_mode=WAL")
        try exec("PRAGMA foreign_keys=ON")
        try migrate()
    }

    deinit { sqlite3_close(db) }

    public enum StoreError: Error, LocalizedError {
        case openFailed(String)
        case sql(String)
        public var errorDescription: String? {
            switch self {
            case .openFailed(let p): return "データベースを開けません: \(p)"
            case .sql(let m): return "DBエラー: \(m)"
            }
        }
    }

    private func migrate() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS books(
            id INTEGER PRIMARY KEY,
            title TEXT NOT NULL UNIQUE,
            author TEXT
        );
        CREATE TABLE IF NOT EXISTS highlights(
            id INTEGER PRIMARY KEY,
            book_id INTEGER NOT NULL REFERENCES books(id),
            page TEXT,
            loc_start INTEGER,
            loc_end INTEGER,
            added_at REAL NOT NULL,
            content TEXT NOT NULL,
            hash TEXT NOT NULL UNIQUE
        );
        CREATE TABLE IF NOT EXISTS notes(
            id INTEGER PRIMARY KEY,
            book_id INTEGER NOT NULL REFERENCES books(id),
            position_key TEXT NOT NULL,
            page TEXT,
            location INTEGER,
            added_at REAL NOT NULL,
            content TEXT NOT NULL,
            highlight_hash TEXT,
            UNIQUE(book_id, position_key)
        );
        CREATE TABLE IF NOT EXISTS tasks(
            id INTEGER PRIMARY KEY,
            note_id INTEGER NOT NULL UNIQUE REFERENCES notes(id),
            status TEXT NOT NULL DEFAULT 'pending',
            note_content TEXT NOT NULL,
            result TEXT,
            error TEXT,
            model TEXT,
            created_at REAL NOT NULL,
            executed_at REAL
        );
        """)

        // v0.5.1: コピー上限で本文が取れないハイライトに印を付ける列。
        // 既存DBには placeholder のまま入っているので、ここで拾って印を付ける
        if try !columnExists(table: "highlights", column: "is_limited") {
            try exec("ALTER TABLE highlights ADD COLUMN is_limited INTEGER NOT NULL DEFAULT 0")
            try run("UPDATE highlights SET is_limited=1 WHERE content LIKE ?",
                    [.text("%clipping limit for this item%")])
        }
    }

    private func columnExists(table: String, column: String) throws -> Bool {
        var found = false
        try query("PRAGMA table_info(\(table))", []) { s in
            if colText(s, 1) == column { found = true }
        }
        return found
    }

    // MARK: - 取り込み

    /// 統合済みクリッピングを差分投入し、新規メモから「タスク」を検出して登録する
    public func ingest(_ c: ConsolidatedClippings, taskKeyword: String) throws -> SyncStats {
        try queue.sync {
            try exec("BEGIN")
            defer { try? exec("COMMIT") }

            var bookIds: [String: Int64] = [:]
            for b in c.books {
                try run("INSERT INTO books(title, author) VALUES(?,?) ON CONFLICT(title) DO UPDATE SET author=COALESCE(books.author, excluded.author)",
                        [.text(b.title), .textOrNull(b.author)])
                bookIds[b.title] = try scalarInt("SELECT id FROM books WHERE title=?", [.text(b.title)])
            }

            var newHighlights = 0
            // 本文ありを先に入れる。同じ位置に本文が入ったら、上限ぶんは入れない
            // （入れてから消すと、次の同期でまた入って差分が出続ける）
            for h in c.highlights.sorted(by: { !$0.isLimited && $1.isLimited }) {
                guard let bid = bookIds[h.bookTitle] else { continue }
                if h.isLimited {
                    // 位置No. は端末側とWeb側で数ずれるので、穴埋めと同じ許容で見る
                    let tol = Int64(NotebookIndex.locTolerance)
                    let loc = h.locStart.map(Int64.init)
                    let filled = try scalarInt("""
                        SELECT COUNT(*) FROM highlights
                        WHERE book_id=? AND is_limited=0
                          AND loc_start IS NOT NULL AND loc_start BETWEEN ? AND ?
                        """, [.int(bid), .intOrNull(loc.map { $0 - tol }), .intOrNull(loc.map { $0 + tol })])
                    if filled > 0 { continue }
                }
                let before = try scalarInt("SELECT COUNT(*) FROM highlights WHERE hash=?", [.text(h.hash)])
                if before == 0 {
                    try run("""
                        INSERT OR IGNORE INTO highlights(book_id,page,loc_start,loc_end,added_at,content,hash,is_limited)
                        VALUES(?,?,?,?,?,?,?,?)
                        """,
                        [.int(bid), .textOrNull(h.page), .intOrNull(h.locStart.map(Int64.init)),
                         .intOrNull(h.locEnd.map(Int64.init)), .real(h.addedAt.timeIntervalSince1970),
                         .text(h.content), .text(h.hash), .int(h.isLimited ? 1 : 0)])
                    newHighlights += 1
                }
            }

            var changedNotes = 0
            var newTasks = 0
            for n in c.notes {
                guard let bid = bookIds[n.bookTitle] else { continue }
                let existing = try queryOne(
                    "SELECT id, content FROM notes WHERE book_id=? AND position_key=?",
                    [.int(bid), .text(n.positionKey)])

                var noteId: Int64
                var contentChanged = false
                if let ex = existing {
                    noteId = ex.0
                    if ex.1 != n.content {
                        try run("UPDATE notes SET content=?, added_at=?, page=?, location=?, highlight_hash=? WHERE id=?",
                                [.text(n.content), .real(n.addedAt.timeIntervalSince1970),
                                 .textOrNull(n.page), .intOrNull(n.location.map(Int64.init)),
                                 .textOrNull(n.highlightHash), .int(noteId)])
                        contentChanged = true
                        changedNotes += 1
                    }
                } else {
                    try run("""
                        INSERT INTO notes(book_id,position_key,page,location,added_at,content,highlight_hash)
                        VALUES(?,?,?,?,?,?,?)
                        """,
                        [.int(bid), .text(n.positionKey), .textOrNull(n.page),
                         .intOrNull(n.location.map(Int64.init)), .real(n.addedAt.timeIntervalSince1970),
                         .text(n.content), .textOrNull(n.highlightHash)])
                    noteId = sqlite3_last_insert_rowid(db)
                    contentChanged = true
                    changedNotes += 1
                }

                // タスク検出: メモ本文にキーワード（例:「タスク」）を含む
                if n.content.contains(taskKeyword) {
                    let hasTask = try scalarInt("SELECT COUNT(*) FROM tasks WHERE note_id=?", [.int(noteId)]) > 0
                    if !hasTask {
                        try run("INSERT INTO tasks(note_id,status,note_content,created_at) VALUES(?,'pending',?,?)",
                                [.int(noteId), .text(n.content), .real(Date().timeIntervalSince1970)])
                        newTasks += 1
                    } else if contentChanged {
                        // メモが編集されたら未実行に戻す。
                        // ただし running（実行中）・dismissed（完了済み）・deleted（削除済み）は
                        // 状態を維持する（片付けたタスクが再同期で復活しないように）。
                        // 本文の追従だけは全ステータスで行う。
                        let reset = try run("""
                            UPDATE tasks SET status='pending', note_content=?, result=NULL, error=NULL
                            WHERE note_id=? AND status NOT IN ('running','dismissed','deleted')
                            """, [.text(n.content), .int(noteId)])
                        if reset > 0 { newTasks += 1 }
                        try run("""
                            UPDATE tasks SET note_content=?
                            WHERE note_id=? AND status IN ('dismissed','deleted')
                            """, [.text(n.content), .int(noteId)])
                    }
                }
            }
            // 旧バージョンで入った placeholder 行の後始末。
            // 同じ本・同じ位置に本文つきの行があるなら、印つきの方は要らない
            try run("""
                DELETE FROM highlights WHERE is_limited=1 AND EXISTS(
                    SELECT 1 FROM highlights f
                    WHERE f.is_limited=0 AND f.book_id=highlights.book_id
                      AND f.loc_start IS NOT NULL AND highlights.loc_start IS NOT NULL
                      AND f.loc_start BETWEEN highlights.loc_start - ? AND highlights.loc_start + ?
                )
                """, [.int(Int64(NotebookIndex.locTolerance)), .int(Int64(NotebookIndex.locTolerance))])

            return SyncStats(newHighlights: newHighlights, newOrUpdatedNotes: changedNotes, newTasks: newTasks)
        }
    }

    // MARK: - 読み出し

    public func books() throws -> [Book] {
        try queue.sync {
            var out: [Book] = []
            let sql = """
                SELECT b.id, b.title, b.author,
                       SUM(CASE WHEN h.is_limited=0 THEN 1 ELSE 0 END),
                       SUM(CASE WHEN h.is_limited=1 THEN 1 ELSE 0 END)
                FROM books b LEFT JOIN highlights h ON h.book_id = b.id
                GROUP BY b.id
                HAVING COUNT(h.id) > 0
                ORDER BY MAX(h.added_at) DESC
                """
            try query(sql, []) { s in
                out.append(Book(
                    id: sqlite3_column_int64(s, 0),
                    title: colText(s, 1) ?? "",
                    author: colText(s, 2),
                    highlightCount: Int(sqlite3_column_int64(s, 3)),
                    limitedCount: Int(sqlite3_column_int64(s, 4))))
            }
            return out
        }
    }

    /// ハイライト一覧（新しい順）。bookId指定で絞り込み
    public func highlights(bookId: Int64? = nil) throws -> [Highlight] {
        try queue.sync {
            var sql = """
                SELECT h.id, h.book_id, b.title, h.page, h.loc_start, h.loc_end, h.added_at, h.content, h.hash,
                       n.content, n.id, h.is_limited
                FROM highlights h
                JOIN books b ON b.id = h.book_id
                LEFT JOIN notes n ON n.highlight_hash = h.hash
                """
            var binds: [Bind] = []
            if let bid = bookId {
                sql += " WHERE h.book_id = ?"
                binds.append(.int(bid))
            }
            sql += " ORDER BY h.added_at DESC"
            var out: [Highlight] = []
            try query(sql, binds) { s in
                out.append(Highlight(
                    id: sqlite3_column_int64(s, 0),
                    bookId: sqlite3_column_int64(s, 1),
                    bookTitle: colText(s, 2) ?? "",
                    page: colText(s, 3),
                    locStart: colInt(s, 4),
                    locEnd: colInt(s, 5),
                    addedAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 6)),
                    content: colText(s, 7) ?? "",
                    hash: colText(s, 8) ?? "",
                    noteContent: colText(s, 9),
                    noteId: sqlite3_column_type(s, 10) == SQLITE_NULL ? nil : sqlite3_column_int64(s, 10),
                    isLimited: sqlite3_column_int64(s, 11) != 0))
            }
            return out
        }
    }

    /// タスク一覧（dismissed/deletedは除く、新しい順）
    public func tasks() throws -> [TaskRow] {
        try taskRows(where: "t.status NOT IN ('dismissed','deleted')")
    }

    /// 完了済み（dismissed）タスク一覧（新しい順）
    public func dismissedTasks() throws -> [TaskRow] {
        try taskRows(where: "t.status = 'dismissed'")
    }

    private func taskRows(where condition: String) throws -> [TaskRow] {
        try queue.sync {
            let sql = """
                SELECT t.id, t.note_id, b.title, t.note_content, h.content,
                       t.status, t.result, t.error, t.model, t.created_at, t.executed_at
                FROM tasks t
                JOIN notes n ON n.id = t.note_id
                JOIN books b ON b.id = n.book_id
                LEFT JOIN highlights h ON h.hash = n.highlight_hash
                WHERE \(condition)
                ORDER BY t.created_at DESC
                """
            var out: [TaskRow] = []
            try query(sql, []) { s in
                out.append(TaskRow(
                    id: sqlite3_column_int64(s, 0),
                    noteId: sqlite3_column_int64(s, 1),
                    bookTitle: colText(s, 2) ?? "",
                    noteContent: colText(s, 3) ?? "",
                    highlightContent: colText(s, 4),
                    status: TaskRow.Status(rawValue: colText(s, 5) ?? "pending") ?? .pending,
                    result: colText(s, 6),
                    error: colText(s, 7),
                    model: colText(s, 8),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 9)),
                    executedAt: sqlite3_column_type(s, 10) == SQLITE_NULL ? nil
                        : Date(timeIntervalSince1970: sqlite3_column_double(s, 10))))
            }
            return out
        }
    }

    public func pendingTaskIds() throws -> [Int64] {
        try queue.sync {
            var out: [Int64] = []
            try query("SELECT id FROM tasks WHERE status='pending' ORDER BY created_at", []) { s in
                out.append(sqlite3_column_int64(s, 0))
            }
            return out
        }
    }

    public func markTask(_ id: Int64, status: TaskRow.Status,
                         result: String? = nil, error: String? = nil, model: String? = nil) throws {
        _ = try queue.sync {
            try run("""
                UPDATE tasks SET status=?, result=COALESCE(?, result), error=?,
                    model=COALESCE(?, model), executed_at=?
                WHERE id=?
                """,
                [.text(status.rawValue), .textOrNull(result), .textOrNull(error),
                 .textOrNull(model), .real(Date().timeIntervalSince1970), .int(id)])
        }
    }

    /// 前回終了時に「実行中」のまま取り残されたタスクを待機中に戻す（起動時の復旧用）
    public func recoverStuckTasks() throws {
        _ = try queue.sync {
            try run("UPDATE tasks SET status='pending' WHERE status='running'", [])
        }
    }

    public func resetTask(_ id: Int64) throws {
        _ = try queue.sync {
            try run("UPDATE tasks SET status='pending', result=NULL, error=NULL WHERE id=?", [.int(id)])
        }
    }

    /// タスクを一覧から片付ける（行は残す = 再同期での再実行を防ぐ）
    public func dismissTask(_ id: Int64) throws {
        _ = try queue.sync {
            try run("UPDATE tasks SET status='dismissed' WHERE id=?", [.int(id)])
        }
    }

    /// 完了済みタスクを一覧に戻す
    public func restoreTask(_ id: Int64) throws {
        _ = try queue.sync {
            try run("UPDATE tasks SET status='pending', result=NULL, error=NULL WHERE id=?", [.int(id)])
        }
    }

    /// タスクを完全削除する。
    /// 行自体は status='deleted' として残す（物理DELETEすると
    /// 次回同期で同じメモから新規タスクとして再挿入されてしまうため）
    public func deleteTask(_ id: Int64) throws {
        _ = try queue.sync {
            try run("UPDATE tasks SET status='deleted' WHERE id=?", [.int(id)])
        }
    }

    /// 完了済みタスクをすべて削除する（deleteTaskと同じく'deleted'化）
    @discardableResult
    public func deleteAllDismissed() throws -> Int {
        try queue.sync {
            try run("UPDATE tasks SET status='deleted' WHERE status='dismissed'", [])
        }
    }

    // MARK: - SQLヘルパ

    enum Bind {
        case text(String)
        case textOrNull(String?)
        case int(Int64)
        case intOrNull(Int64?)
        case real(Double)
    }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw StoreError.sql(msg)
        }
    }

    private func prepare(_ sql: String, _ binds: [Bind]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw StoreError.sql(String(cString: sqlite3_errmsg(db)) + " in: \(sql)")
        }
        for (i, b) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch b {
            case .text(let v): sqlite3_bind_text(s, idx, v, -1, SQLITE_TRANSIENT)
            case .textOrNull(let v):
                if let v { sqlite3_bind_text(s, idx, v, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(s, idx) }
            case .int(let v): sqlite3_bind_int64(s, idx, v)
            case .intOrNull(let v):
                if let v { sqlite3_bind_int64(s, idx, v) } else { sqlite3_bind_null(s, idx) }
            case .real(let v): sqlite3_bind_double(s, idx, v)
            }
        }
        return s
    }

    /// 実行して変更行数を返す
    @discardableResult
    private func run(_ sql: String, _ binds: [Bind]) throws -> Int {
        let s = try prepare(sql, binds)
        defer { sqlite3_finalize(s) }
        guard sqlite3_step(s) == SQLITE_DONE else {
            throw StoreError.sql(String(cString: sqlite3_errmsg(db)))
        }
        return Int(sqlite3_changes(db))
    }

    private func query(_ sql: String, _ binds: [Bind], row: (OpaquePointer) -> Void) throws {
        let s = try prepare(sql, binds)
        defer { sqlite3_finalize(s) }
        while sqlite3_step(s) == SQLITE_ROW {
            row(s)
        }
    }

    private func queryOne(_ sql: String, _ binds: [Bind]) throws -> (Int64, String)? {
        let s = try prepare(sql, binds)
        defer { sqlite3_finalize(s) }
        if sqlite3_step(s) == SQLITE_ROW {
            return (sqlite3_column_int64(s, 0), colText(s, 1) ?? "")
        }
        return nil
    }

    private func scalarInt(_ sql: String, _ binds: [Bind]) throws -> Int64 {
        let s = try prepare(sql, binds)
        defer { sqlite3_finalize(s) }
        guard sqlite3_step(s) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int64(s, 0)
    }

    private func colText(_ s: OpaquePointer, _ i: Int32) -> String? {
        guard let c = sqlite3_column_text(s, i) else { return nil }
        return String(cString: c)
    }

    private func colInt(_ s: OpaquePointer, _ i: Int32) -> Int? {
        sqlite3_column_type(s, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, i))
    }
}
