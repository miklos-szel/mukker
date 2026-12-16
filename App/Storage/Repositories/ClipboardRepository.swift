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

    private static let historyTimestamp = "COALESCE(lastUsedAt, createdAt)"
    private static let historyCursorColumn = "historyTimestamp"

    struct HistoryCursor: Sendable {
        let pinned: Bool
        let id: Int64
        fileprivate let timestamp: DatabaseValue

        fileprivate init(row: Row) {
            pinned = row[ClipItem.Columns.pinned.name]
            id = row[ClipItem.Columns.id.name]
            timestamp = row[ClipboardRepository.historyCursorColumn]
        }

        init?(item: ClipItem, storedCursor: HistoryCursor? = nil) {
            guard let id = item.id else { return nil }
            self.id = id
            pinned = item.pinned
            timestamp = storedCursor?.timestamp ?? (item.lastUsedAt ?? item.createdAt).databaseValue
        }
    }

    struct HistoryRow {
        let item: ClipItem
        let cursor: HistoryCursor

        fileprivate init(row: Row) throws {
            item = try ClipItem(row: row)
            cursor = HistoryCursor(row: row)
        }
    }

    struct HistoryPage {
        let items: [ClipItem]
        let nextCursor: HistoryCursor?
        var hasMore: Bool { nextCursor != nil }
    }

    private static var projectedHistoryColumns: String {
        historyColumns + ", " + historyTimestamp + " AS " + historyCursorColumn
    }

    func recentForPopup(limit: Int, inlineBytes: Int) throws -> [HistoryRow] {
        try dbQueue.read { db in
            let rows = try Row.fetchCursor(db, Self.orderedHistory
                .select(sql: Self.projectedHistoryColumns, arguments: [inlineBytes])
                .limit(limit))
            var recent: [HistoryRow] = []
            while let row = try rows.next() {
                recent.append(try HistoryRow(row: row))
            }
            return recent
        }
    }

    func textContent(id: Int64) throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, ClipItem.select(ClipItem.Columns.textContent).filter(key: id))
        }
    }

    static func popupHistoryRequest(pinned: Bool, after: HistoryCursor?, limit: Int, inlineBytes: Int,
                                    searching: Bool) -> QueryInterfaceRequest<ClipItem> {
        let projection = searching ? projectedHistoryColumns + ", textContent AS searchText" : projectedHistoryColumns
        var history = orderedHistory
            .select(sql: projection, arguments: [inlineBytes])
            .filter(ClipItem.Columns.pinned == (pinned ? 1 : 0))
            .limit(limit)
        if let after, after.pinned == pinned {
            // The scalar timestamp bound lets SQLite seek into the expression
            // index. The tuple comparison also orders rows sharing that date.
            history = history.filter(sql: """
                \(historyTimestamp) <= ? AND (\(historyTimestamp), id) < (?, ?)
                """, arguments: [after.timestamp, after.timestamp, after.id])
        }
        return history
    }

    /// Browses or searches retained history with an observed cursor in display order.
    func popupPage(query: String, after cursor: HistoryCursor?, limit: Int,
                   inlineBytes: Int) async throws -> HistoryPage {
        try Task.checkCancellation()
        // Swift's lowercased substring semantics match the resident cache's
        // historical behavior, including Unicode. Yield the DB queue between
        // search batches so writes can proceed.
        let needle = query.lowercased()
        let searching = !needle.isEmpty
        let target = searching ? limit : limit + 1
        var matches: [HistoryRow] = []
        var seen = Set(cursor.map { [$0.id] } ?? [])
        var after = cursor
        while matches.count < target {
            try Task.checkCancellation()
            let start = after
            let remaining = target - matches.count
            let previouslyMatched = seen
            let batch = try await dbQueue.read { db in
                try Self.scanHistory(in: db, needle: needle, after: start,
                                     limit: searching ? 32 : target, remaining: remaining,
                                     inlineBytes: inlineBytes, excluding: previouslyMatched)
            }
            matches.append(contentsOf: batch.matches)
            guard let continuation = batch.continuation else { break }
            after = continuation
            seen.formUnion(batch.matches.map(\.cursor.id))
        }
        let page = matches.prefix(limit)
        let hasMore = searching ? matches.count == limit : matches.count > limit
        return HistoryPage(items: page.map(\.item), nextCursor: hasMore ? page.last?.cursor : nil)
    }

    private static func scanHistory(in db: Database, needle: String, after: HistoryCursor?,
                                    limit: Int, remaining: Int, inlineBytes: Int,
                                    excluding seen: Set<Int64>) throws -> (matches: [HistoryRow], continuation: HistoryCursor?) {
        var scanned = 0
        var matches: [HistoryRow] = []
        func contains(_ text: String?) -> Bool {
            text?.lowercased().contains(needle) == true
        }
        // Keep the equality on pinned in each query so the timestamp bound
        // remains indexable as the scan crosses into the unpinned partition.
        for pinned in after?.pinned == false ? [false] : [true, false] {
            let rows = try Row.fetchCursor(db, popupHistoryRequest(pinned: pinned, after: after,
                limit: limit - scanned, inlineBytes: inlineBytes, searching: !needle.isEmpty))
            while let row = try rows.next() {
                scanned += 1
                let cursor = HistoryCursor(row: row)
                if !seen.contains(cursor.id),
                   needle.isEmpty || contains(row[ClipItem.Columns.previewText.name])
                    || contains(row[ClipItem.Columns.sourceApp.name]) || contains(row["searchText"]) {
                    matches.append(try HistoryRow(row: row))
                }
                if matches.count == remaining || scanned == limit { return (matches, cursor) }
            }
        }
        return (matches, nil)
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

    private static func rewrite(_ item: inout ClipItem, text: String, hash: String, in db: Database) throws {
        item.textContent = text
        item.contentHash = hash
        item.previewText = String(text.prefix(200))
        item.lastUsedAt = Date()
        item.richTextPath = nil // The formatting belongs to the old text.
        try item.update(db)
    }

    func updateTextContent(id: Int64, newContent: String, newHash: String) throws {
        let oldRTFPath: String? = try dbQueue.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return nil }
            let oldPath = item.richTextPath
            try Self.rewrite(&item, text: newContent, hash: newHash, in: db)
            return oldPath
        }
        if let path = oldRTFPath { try? FileManager.default.removeItem(atPath: path) }
    }

    /// The cache is only a proposal. A purge, edit or newer copy may have
    /// committed before its cache notification reaches the main run loop.
    func mergeText(target: ClipItem, fragment: ClipItem, merged: String, hash: String) throws -> ClipItem? {
        let result = try dbQueue.write { db -> (ClipItem, [String])? in
            let rows = try ClipItem.filter(ClipItem.Columns.kind == ClipKind.text.rawValue)
                .order(sql: "COALESCE(lastUsedAt, createdAt) DESC, id DESC").limit(2).fetchAll(db)
            guard rows.count == 2, let fragmentID = fragment.id,
                  rows[0].id == fragmentID, rows[0].contentHash == fragment.contentHash,
                  rows[0].pinned == fragment.pinned, rows[1].id == target.id,
                  rows[1].contentHash == target.contentHash, rows[1].pinned == target.pinned else { return nil }

            var stalePaths = [String]()
            var result = rows[1]
            if var existing = try ClipItem.filter(ClipItem.Columns.contentHash == hash).fetchOne(db),
               existing.id != target.id {
                guard existing.id != fragmentID else { return nil }
                existing.lastUsedAt = Date()
                try existing.update(db)
                result = existing
            } else {
                if let path = result.richTextPath { stalePaths.append(path) }
                try Self.rewrite(&result, text: merged, hash: hash, in: db)
            }
            if !fragment.pinned {
                try ClipItem.deleteOne(db, key: fragmentID)
                stalePaths += rows[0].sidecarPaths
            }
            return (result, stalePaths)
        }
        guard let (item, paths) = result else { return nil }
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
        return item
    }

    /// Reserve the path only for the unchanged, still-plain row. Keep the
    /// write inside the transaction so a merge cannot race the file creation.
    func attachRichText(id: Int64, hash: String, path: String, write: () throws -> Void) throws -> Bool {
        try dbQueue.write { db in
            guard var item = try ClipItem.fetchOne(db, key: id), item.kind == .text,
                  item.contentHash == hash, item.richTextPath == nil else { return false }
            item.richTextPath = path
            try item.update(db)
            try write()
            return true
        }
    }

    func clearFailedRichText(id: Int64, hash: String, path: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE clip_items SET richTextPath = NULL WHERE id = ? AND contentHash = ? AND richTextPath = ?",
                           arguments: [id, hash, path])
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
    /// Archive before deleting, and remove sidecars only after commit.
    /// (Dates are filtered in Swift on decoded values — GRDB
    /// stores `Date` as text, so a numeric SQL comparison would not work reliably.)
    ///
    /// Victims are picked from just `id`/`createdAt`/`lastUsedAt`; only they are
    /// then fetched in full, so a sweep that deletes nothing never loads any text.
    @discardableResult
    func purgeOlderThan(kind: ClipKind, cutoff: Date,
                        archive: ([ClipItem]) throws -> Void = { _ in },
                        stillCurrent: () -> Bool = { true }) throws -> [ClipItem] {
        let removed: [ClipItem] = try dbQueue.write { db in
            guard stillCurrent() else { return [] }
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
            let victims = try Self.fetchInChunks(ids: ids, in: db)
            guard stillCurrent() else { return [] }
            try archive(victims)
            guard stillCurrent() else { return [] }
            try Self.deleteInChunks(ids: ids, in: db)
            return victims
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
    func usage() throws -> (count: Int, bytes: Int64, unpinned: Int) {
        let summary = try dbQueue.read { db -> (Int, Int64, [String], Int) in
            let count = try ClipItem.fetchCount(db)
            let bytes = try Int64.fetchOne(db, sql: "SELECT SUM(length(CAST(textContent AS BLOB))) FROM clip_items") ?? 0
            let paths = try String.fetchAll(db, sql: """
                SELECT imagePath FROM clip_items WHERE imagePath IS NOT NULL
                UNION ALL SELECT richTextPath FROM clip_items WHERE richTextPath IS NOT NULL
                """)
            let unpinned = try ClipItem.filter(ClipItem.Columns.pinned == false).fetchCount(db)
            return (count, bytes, paths, unpinned)
        }
        let bytes = summary.2.reduce(summary.1) { sum, path in
            let size = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return sum + Int64(size ?? 0)
        }
        return (summary.0, bytes, summary.3)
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
    /// is never trimmed).
    @discardableResult
    func trim(to maxItems: Int, archive: ([ClipItem]) throws -> Void = { _ in },
              stillCurrent: () -> Bool = { true }) throws -> [ClipItem] {
        let victims: [ClipItem] = try dbQueue.write { db in
            let count = try ClipItem.filter(ClipItem.Columns.pinned == false).fetchCount(db)
            let excess = count - maxItems
            guard excess > 0 else { return [] }
            let victims = try ClipItem
                .filter(ClipItem.Columns.pinned == false)
                .order(sql: "COALESCE(lastUsedAt, createdAt) ASC")
                .limit(excess)
                .fetchAll(db)
            guard stillCurrent() else { return [] }
            try archive(victims)
            guard stillCurrent() else { return [] }
            try Self.deleteInChunks(ids: victims.compactMap(\.id), in: db)
            return victims
        }
        removeSidecarFiles(of: victims)
        return victims
    }

    private static let idChunkSize = 500

    private static func fetchInChunks(ids: [Int64], in db: Database) throws -> [ClipItem] {
        var victims: [ClipItem] = []
        victims.reserveCapacity(ids.count)
        for start in stride(from: 0, to: ids.count, by: idChunkSize) {
            let chunk = Array(ids[start..<min(start + idChunkSize, ids.count)])
            victims.append(contentsOf: try ClipItem.fetchAll(db, keys: chunk))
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
