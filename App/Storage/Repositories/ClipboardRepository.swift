import Foundation
import GRDB

final class ClipboardRepository: Sendable {
    private let dbQueue: DatabaseQueue

    init(database: AppDatabase = .shared) {
        self.dbQueue = database.dbQueue
    }

    func recent(limit: Int = 200) throws -> [ClipItem] {
        try dbQueue.read { db in
            try Self.orderedHistory.limit(limit).fetchAll(db)
        }
    }

    private static let order = "pinned DESC, COALESCE(lastUsedAt, createdAt) DESC, id DESC"

    private static var orderedHistory: QueryInterfaceRequest<ClipItem> {
        ClipItem.order(sql: order)
    }

    // Keep the text byte limit in the SQL projection so loading the resident
    // cache does not decode and allocate large clips before discarding them.
    private static let historyColumns = """
        id, kind,
        CASE WHEN length(CAST(textContent AS BLOB)) < ? THEN textContent END AS textContent,
        imagePath, imageWidth, imageHeight, previewText, sourceApp,
        createdAt, pinned, contentHash, lastUsedAt, richTextPath
        """

    func recentForPopup(limit: Int, inlineBytes: Int) throws -> [ClipItem] {
        try dbQueue.read { db in
            try Self.orderedHistory
                .select(sql: Self.historyColumns, arguments: [inlineBytes])
                .limit(limit)
                .fetchAll(db)
        }
    }

    func textContent(id: Int64) throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, ClipItem.select(ClipItem.Columns.textContent).filter(key: id))
        }
    }

    struct HistoryPage {
        let items: [ClipItem]
        let hasMore: Bool
    }

    private static func history(after id: Int64?) -> QueryInterfaceRequest<ClipItem> {
        guard let id else { return orderedHistory }
        return orderedHistory.filter(sql: """
            (pinned, COALESCE(lastUsedAt, createdAt), id) < (
                SELECT pinned, COALESCE(lastUsedAt, createdAt), id FROM clip_items WHERE id = ?
            )
            """, arguments: [id])
    }

    /// Browses or searches retained history with a stable cursor in display order.
    func popupPage(query: String, after id: Int64?, limit: Int, inlineBytes: Int) async throws -> HistoryPage {
        try Task.checkCancellation()
        if query.isEmpty {
            let rows = try await dbQueue.read { db in
                try Self.history(after: id)
                    .select(sql: Self.historyColumns, arguments: [inlineBytes])
                    .limit(limit + 1)
                    .fetchAll(db)
            }
            return HistoryPage(items: Array(rows.prefix(limit)), hasMore: rows.count > limit)
        }

        // Swift's lowercased substring semantics match the resident cache's
        // historical behavior, including Unicode. Decode one searchable row at
        // a time and yield the DB queue between batches so writes can proceed.
        let needle = query.lowercased()
        var matches: [ClipItem] = []
        var after = id
        while matches.count < limit {
            try Task.checkCancellation()
            let start = after
            let remaining = limit - matches.count
            let batch = try await dbQueue.read { db in
                try Self.scanHistory(in: db, needle: needle, after: start,
                                     remaining: remaining, inlineBytes: inlineBytes)
            }
            matches.append(contentsOf: batch.matches)
            guard let lastID = batch.lastID else {
                return HistoryPage(items: matches, hasMore: false)
            }
            after = lastID
        }
        return HistoryPage(items: matches, hasMore: true)
    }

    private static func scanHistory(in db: Database, needle: String, after id: Int64?,
                                    remaining: Int, inlineBytes: Int) throws -> (matches: [ClipItem], lastID: Int64?) {
        let batchSize = 32
        let rows = try Row.fetchCursor(db, history(after: id)
            .select(sql: historyColumns + ", textContent AS searchText", arguments: [inlineBytes])
            .limit(batchSize))
        var scanned = 0
        var lastID: Int64?
        var matches: [ClipItem] = []
        func contains(_ text: String?) -> Bool {
            text?.lowercased().contains(needle) == true
        }
        while let row = try rows.next() {
            scanned += 1
            lastID = row[ClipItem.Columns.id.name]
            if contains(row[ClipItem.Columns.previewText.name])
                || contains(row[ClipItem.Columns.sourceApp.name])
                || contains(row["searchText"]) {
                matches.append(try ClipItem(row: row))
                if matches.count == remaining { return (matches, lastID) }
            }
        }
        return (matches, scanned == batchSize ? lastID : nil)
    }

    /// Translation must see the latest text even when the resident cache
    /// is filled with pinned items or newer images.
    func newestText() throws -> ClipItem? {
        try dbQueue.read { db in
            try ClipItem.filter(ClipItem.Columns.kind == ClipKind.text.rawValue)
                .order(sql: "COALESCE(lastUsedAt, createdAt) DESC, id DESC")
                .fetchOne(db)
        }
    }

    func fetchOne(id: Int64) throws -> ClipItem? {
        try dbQueue.read { db in
            try ClipItem.fetchOne(db, key: id)
        }
    }

    func fetchOne(contentHash: String) throws -> ClipItem? {
        try dbQueue.read { db in
            try ClipItem
                .filter(ClipItem.Columns.contentHash == contentHash)
                .fetchOne(db)
        }
    }

    func bumpLastUsed(id: Int64, at date: Date = Date()) throws {
        try dbQueue.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return }
            item.lastUsedAt = date
            try item.update(db)
        }
    }

    func updateTextContent(id: Int64, newContent: String, newHash: String) throws {
        // The stored RTF (if any) matched the old plain text; after a content
        // rewrite it would paste stale formatting, so drop it.
        let oldRTFPath: String? = try dbQueue.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return nil }
            let oldPath = item.richTextPath
            item.textContent = newContent
            item.contentHash = newHash
            item.previewText = String(newContent.prefix(200))
            item.lastUsedAt = Date()
            item.richTextPath = nil
            try item.update(db)
            return oldPath
        }
        if let path = oldRTFPath {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// Points a row at its RTF sidecar (or clears it with nil). Used when a re-copy
    /// brings formatting for a text row that was first stored plain, and to undo
    /// the reference when writing the file fails.
    func setRichTextPath(id: Int64, path: String?) throws {
        try dbQueue.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return }
            item.richTextPath = path
            try item.update(db)
        }
    }

    /// Deletes the files in `directories` that no row references (image PNGs and
    /// RTFs left behind by older builds, which wrote them before the insert).
    /// Returns how many were removed. Blocking file I/O — call it off the main thread.
    ///
    /// Race-free against live captures because of two orderings:
    ///  - captures insert the row *before* writing its file, so every file that
    ///    exists when the directories are listed already has its row;
    ///  - the references are read and the orphans deleted inside one database
    ///    access, which `DatabaseQueue` serialises with every write — a capture
    ///    can't insert a row for a just-listed name between our read and the delete
    ///    (it waits, then rewrites its file after the delete).
    /// Files are matched by name (they are hash-named and unique per directory), so
    /// a row whose stored absolute path went stale still protects its file.
    @discardableResult
    func removeOrphanedSidecarFiles(in directories: [URL]) throws -> Int {
        let fm = FileManager.default
        var candidates: [URL] = []
        for dir in directories {
            let urls = (try? fm.contentsOfDirectory(at: dir,
                                                    includingPropertiesForKeys: [.isRegularFileKey],
                                                    options: [.skipsHiddenFiles])) ?? []
            candidates += urls.filter {
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
        }
        guard !candidates.isEmpty else { return 0 }

        return try dbQueue.read { db in
            let rows = try Row.fetchAll(db, ClipItem
                .select(ClipItem.Columns.imagePath, ClipItem.Columns.richTextPath)
                .filter(ClipItem.Columns.imagePath != nil || ClipItem.Columns.richTextPath != nil))
            var referenced = Set<String>()
            for row in rows {
                for column in [ClipItem.Columns.imagePath, ClipItem.Columns.richTextPath] {
                    if let path: String = row[column.name] {
                        referenced.insert((path as NSString).lastPathComponent)
                    }
                }
            }
            var removed = 0
            for url in candidates where !referenced.contains(url.lastPathComponent) {
                if (try? fm.removeItem(at: url)) != nil { removed += 1 }
            }
            return removed
        }
    }

    /// Delete unpinned rows of `kind` whose effective timestamp predates `cutoff`.
    /// Returns the deleted items so the caller can remove on-disk images and/or
    /// archive their text. (Dates are filtered in Swift on decoded values — GRDB
    /// stores `Date` as text, so a numeric SQL comparison would not work reliably.)
    ///
    /// Victims are picked from just `id`/`createdAt`/`lastUsedAt`; only they are
    /// then fetched in full, so a sweep that deletes nothing never loads any text.
    @discardableResult
    func purgeOlderThan(kind: ClipKind, cutoff: Date) throws -> [ClipItem] {
        let removed: [ClipItem] = try dbQueue.write { db in
            let rows = try Row.fetchAll(db, ClipItem
                .select(ClipItem.Columns.id, ClipItem.Columns.createdAt, ClipItem.Columns.lastUsedAt)
                .filter(ClipItem.Columns.kind == kind.rawValue)
                .filter(ClipItem.Columns.pinned == false))
            let ids: [Int64] = rows.compactMap { row in
                let createdAt: Date = row[ClipItem.Columns.createdAt.name]
                let lastUsedAt: Date? = row[ClipItem.Columns.lastUsedAt.name]
                guard ClipItem.effectiveTimestamp(createdAt: createdAt, lastUsedAt: lastUsedAt) < cutoff
                else { return nil }
                return row[ClipItem.Columns.id.name]
            }
            guard !ids.isEmpty else { return [] }
            return try Self.fetchAndDelete(ids: ids, in: db)
        }
        removeSidecarFiles(of: removed)
        return removed
    }

    @discardableResult
    func insertIfNew(_ item: ClipItem) throws -> ClipItem? {
        try dbQueue.write { db in
            let existing = try ClipItem
                .filter(ClipItem.Columns.contentHash == item.contentHash)
                .fetchOne(db)
            if existing != nil { return nil }
            var copy = item
            try copy.insert(db)
            return copy
        }
    }

    func delete(id: Int64) throws {
        let deleted: ClipItem? = try dbQueue.write { db in
            let item = try ClipItem.fetchOne(db, key: id)
            try ClipItem.deleteOne(db, key: id)
            return item
        }
        if let deleted { removeSidecarFiles(of: [deleted]) }
    }

    /// Inspect each row without retaining every text body. A failed
    /// export rolls back the deletion and leaves all sidecars intact.
    func clearHistory(archive: ((ClipItem) throws -> Void)?) throws {
        let files = try dbQueue.write { db -> [String] in
            let unpinned = ClipItem.filter(ClipItem.Columns.pinned == false)
            var files = [String]()
            let cursor = try unpinned.fetchCursor(db)
            while let item = try cursor.next() {
                try archive?(item)
                files.append(contentsOf: item.sidecarPaths)
            }
            try unpinned.deleteAll(db)
            return files
        }
        for path in files { try? FileManager.default.removeItem(atPath: path) }
    }

    /// Approximate payload size, excluding the SQLite index and archived exports.
    func usage() throws -> (count: Int, bytes: Int64) {
        let summary = try dbQueue.read { db -> (Int, Int64, [String]) in
            let count = try ClipItem.fetchCount(db)
            let bytes = try Int64.fetchOne(db, sql: "SELECT SUM(length(CAST(textContent AS BLOB))) FROM clip_items") ?? 0
            let paths = try String.fetchAll(db, sql: """
                SELECT imagePath FROM clip_items WHERE imagePath IS NOT NULL
                UNION ALL SELECT richTextPath FROM clip_items WHERE richTextPath IS NOT NULL
                """)
            return (count, bytes, paths)
        }
        let bytes = summary.2.reduce(summary.1) { sum, path in
            let size = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return sum + Int64(size ?? 0)
        }
        return (summary.0, bytes)
    }

    func togglePinned(id: Int64) throws {
        try dbQueue.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return }
            item.pinned.toggle()
            try item.update(db)
        }
    }

    /// Limit history size by deleting the least-recently-used unpinned items above
    /// `maxItems` (same effective order as `recent`, so the visible top of history
    /// is never trimmed). Returns the deleted items so callers can archive them.
    @discardableResult
    func trim(to maxItems: Int) throws -> [ClipItem] {
        let victims: [ClipItem] = try dbQueue.write { db in
            let count = try ClipItem.filter(ClipItem.Columns.pinned == false).fetchCount(db)
            let excess = count - maxItems
            guard excess > 0 else { return [] }
            let victims = try ClipItem
                .filter(ClipItem.Columns.pinned == false)
                .order(sql: "COALESCE(lastUsedAt, createdAt) ASC")
                .limit(excess)
                .fetchAll(db)
            try Self.deleteInChunks(ids: victims.compactMap(\.id), in: db)
            return victims
        }
        removeSidecarFiles(of: victims)
        return victims
    }

    private static let idChunkSize = 500

    private static func fetchAndDelete(ids: [Int64], in db: Database) throws -> [ClipItem] {
        var victims: [ClipItem] = []
        victims.reserveCapacity(ids.count)
        for start in stride(from: 0, to: ids.count, by: idChunkSize) {
            let chunk = Array(ids[start..<min(start + idChunkSize, ids.count)])
            victims.append(contentsOf: try ClipItem.fetchAll(db, keys: chunk))
            try ClipItem.deleteAll(db, keys: chunk)
        }
        return victims
    }

    private static func deleteInChunks(ids: [Int64], in db: Database) throws {
        for start in stride(from: 0, to: ids.count, by: idChunkSize) {
            let chunk = Array(ids[start..<min(start + idChunkSize, ids.count)])
            try ClipItem.deleteAll(db, keys: chunk)
        }
    }

    /// Best-effort removal of the on-disk files (image PNG / RTF) owned by
    /// deleted rows. Content-hash dedupe guarantees one row per file, so a
    /// deleted row's sidecars are never shared with a surviving row.
    private func removeSidecarFiles(of items: [ClipItem]) {
        let fm = FileManager.default
        for path in items.flatMap(\.sidecarPaths) {
            try? fm.removeItem(atPath: path)
        }
    }
}
