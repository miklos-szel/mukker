import Combine
import Foundation

/// In-memory cache of recent clipboard items, newest first.
/// For text items, the full `textContent` is kept only when under `textInlineThreshold` bytes
/// (default 3 KB). Larger text items keep `textContent == nil` in the cache; consumers fetch
/// the full content lazily from the DB when previewing.
/// Image items keep paths + metadata; the PNG stays on disk.
@MainActor
final class ClipboardCache: ObservableObject {
    static let shared = ClipboardCache()

    /// Threshold in bytes for inlining text content into the cache.
    let textInlineThreshold: Int = 3 * 1024

    /// Maximum number of items kept resident.
    let maxResident: Int = 500
    private(set) var mayHaveOlderItems = false

    @Published private(set) var items: [ClipItem] = [] {
        didSet { searchKeys = nil }
    }

    /// Lowercased copies of the searched fields, parallel to `items`. Built on
    /// the first search after `items` changes, so a keystroke lowercases only
    /// the query rather than every cached string. (Kept as `lowercased()` +
    /// `contains` rather than a `.caseInsensitive` search: the latter folds
    /// case differently — "ß" matches "ss", "ﬁ" matches "fi" — and would change
    /// which items a query finds.)
    private var searchKeys: [SearchKey]?

    private struct SearchKey {
        let preview: String?
        let text: String?
        let app: String?

        init(_ item: ClipItem) {
            preview = item.previewText?.lowercased()
            text = item.textContent?.lowercased()
            app = item.sourceApp?.lowercased()
        }
    }

    private let repo: ClipboardRepository
    private var loadedCursors: [Int64: (date: Date, cursor: ClipboardRepository.HistoryCursor)] = [:]

    init(repository: ClipboardRepository = ClipboardRepository()) {
        self.repo = repository
    }

    func loadAll() {
        do {
            let recent = try repo.recentForPopup(limit: maxResident + 1, inlineBytes: textInlineThreshold)
            mayHaveOlderItems = recent.count > maxResident
            let resident = recent.prefix(maxResident)
            loadedCursors = Dictionary(uniqueKeysWithValues: resident.map { row in
                (row.cursor.id, (row.item.lastUsedAt ?? row.item.createdAt, row.cursor))
            })
            items = resident.map(\.item)
        } catch {
            Log.clipboard.error("ClipboardCache loadAll failed: \(error.localizedDescription)")
        }
    }

    func popupCursor(for item: ClipItem) -> ClipboardRepository.HistoryCursor? {
        guard let id = item.id else { return nil }
        let loaded = loadedCursors[id]
        let date = item.lastUsedAt ?? item.createdAt
        let storedCursor = loaded?.date == date ? loaded?.cursor : nil
        return ClipboardRepository.HistoryCursor(item: item, storedCursor: storedCursor)
    }

    func popupPage(query: String, after: ClipboardRepository.HistoryCursor?,
                   limit: Int) async throws -> ClipboardRepository.HistoryPage {
        try await repo.popupPage(query: query, after: after, limit: limit, inlineBytes: textInlineThreshold)
    }

    /// Insert a newly captured item at the front. Pinned items stay above unpinned by sort.
    func insertNew(_ item: ClipItem) {
        var next = items
        next.insert(stripLargeText(item), at: 0)
        Self.resort(&next)
        if next.count > maxResident {
            mayHaveOlderItems = true
            next.removeLast(next.count - maxResident)
        }
        items = next
    }

    func remove(id: Int64) {
        items.removeAll { $0.id == id }
    }

    func remove(ids: Set<Int64>) {
        guard !ids.isEmpty else { return }
        items.removeAll { item in
            guard let id = item.id else { return false }
            return ids.contains(id)
        }
    }

    func togglePinned(id: Int64) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var next = items
        next[idx].pinned.toggle()
        Self.resort(&next)
        items = next
    }

    func bumpLastUsed(id: Int64) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var next = items
        next[idx].lastUsedAt = Date()
        Self.resort(&next)
        items = next
    }

    /// Formatting may finish after a merge, pin or paste has been published.
    func attachRichText(id: Int64, hash: String, path: String) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].contentHash == hash, items[index].richTextPath == nil else { return }
        items[index].richTextPath = path
    }

    func refreshDuplicate(_ saved: ClipItem, moveToTop: Bool) {
        guard let id = saved.id else { return }
        guard let original = items.first(where: { $0.id == id }) else {
            if moveToTop { insertNew(saved) }
            return
        }
        guard original.contentHash == saved.contentHash else { return }
        var current = original
        if current.richTextPath == nil { current.richTextPath = saved.richTextPath }
        if moveToTop, saved.effectiveTimestamp > current.effectiveTimestamp {
            current.lastUsedAt = saved.lastUsedAt
        }
        if current != original { update(current) }
    }

    func update(_ item: ClipItem) {
        guard let id = item.id, let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var next = items
        next[idx] = stripLargeText(item)
        Self.resort(&next)
        items = next
    }

    /// Update the cached copy if resident, else insert it (e.g. a re-copied
    /// duplicate that had already fallen out of the resident window).
    func upsert(_ item: ClipItem) {
        if let id = item.id, items.contains(where: { $0.id == id }) {
            update(item)
        } else {
            insertNew(item)
        }
    }

    /// Filter newest-first by query against previewText, inlined textContent (when present), and sourceApp.
    func filter(_ query: String) -> [ClipItem] {
        guard !query.isEmpty else { return items }
        let q = query.lowercased()
        let keys = searchKeys ?? items.map(SearchKey.init)
        searchKeys = keys
        var matches: [ClipItem] = []
        for (item, key) in zip(items, keys) {
            if let preview = key.preview, preview.contains(q) { matches.append(item); continue }
            if let text = key.text, text.contains(q) { matches.append(item); continue }
            if let app = key.app, app.contains(q) { matches.append(item) }
        }
        return matches
    }

    /// Returns the full text content for an item, fetching from DB if not cached inline.
    func fullText(for item: ClipItem) -> String? {
        if item.kind == .text || item.kind == .file {
            if let t = item.textContent { return t }
            guard let id = item.id else { return nil }
            do {
                return try repo.textContent(id: id)
            } catch {
                Log.clipboard.error("fullText fetch failed: \(error.localizedDescription)")
            }
        }
        return nil
    }

    // MARK: Private

    private func stripLargeText(_ item: ClipItem) -> ClipItem {
        guard item.kind == .text || item.kind == .file else { return item }
        guard let txt = item.textContent else { return item }
        if txt.utf8.count >= textInlineThreshold {
            var copy = item
            copy.textContent = nil
            return copy
        }
        return item
    }

    private static func resort(_ list: inout [ClipItem]) {
        list.sort { a, b in
            if a.pinned != b.pinned { return a.pinned && !b.pinned }
            let aDate = a.lastUsedAt ?? a.createdAt
            let bDate = b.lastUsedAt ?? b.createdAt
            if aDate != bDate { return aDate > bDate }
            return (a.id ?? 0) > (b.id ?? 0)
        }
    }
}
