import AppKit
import Combine
import Foundation
import SwiftUI

/// A single row shown in the unified popup list.
enum PopupResult: Identifiable, Equatable {
    case collection(SnippetCollection)
    case snippet(Snippet)
    case clip(ClipItem)

    var id: String {
        switch self {
        case .collection(let c): return "c:\(c.id ?? -1)"
        case .snippet(let s):    return "s:\(s.id ?? -1)"
        case .clip(let k):       return "k:\(k.id ?? -1)"
        }
    }
}

@MainActor
final class PopupViewModel: ObservableObject {
    @Published var query: String = "" {
        didSet { if query != oldValue, !isBatchingChanges { refreshResults() } }
    }

    /// nil = top level (collections + history); set = drilled into a collection
    @Published var currentCollection: SnippetCollection? {
        didSet { if currentCollection != oldValue, !isBatchingChanges { refreshResults() } }
    }

    /// Set while several of the properties above change together (`reset`,
    /// `enter`), so their `didSet`s don't each rebuild the results; the caller
    /// refreshes once at the end.
    private var isBatchingChanges = false

    private let clipPageSize = 50
    private var clipPageTask: Task<Void, Never>?
    @Published private(set) var isLoadingClips = false
    @Published private(set) var clipLoadFailed = false
    private(set) var hasMoreClips = false
    private var clipCursor: ClipboardRepository.HistoryCursor?

    @Published private(set) var results: [PopupResult] = []
    /// Pre-split sections so the list view doesn't re-filter `results` on every render.
    @Published private(set) var snippetResults: [PopupResult] = []
    @Published private(set) var clipResults: [PopupResult] = []
    @Published var selectedId: String? {
        didSet { if selectedId != oldValue { updateSelectedPreview() } }
    }

    /// Full text and counts of the selected text clip, resolved once per
    /// selection change (a clip over the cache's inline threshold costs a DB
    /// read) rather than on every render of the preview pane.
    @Published private(set) var selectedPreview: ClipTextPreview?
    /// Resolved file paths for a selected `.file` clip (fetched from DB when
    /// stripped from the cache for huge Finder multi-file copies).
    @Published private(set) var selectedFilePaths: [String] = []
    /// Cached highlighted `AttributedString` for the selected text clip + query,
    /// so `PreviewPane.body` doesn't re-scan megabytes of text on every redraw.
    private var highlightCache: (clipId: Int64?, query: String, attributed: AttributedString)?

    /// Whether the popup is on screen. While false, cache changes don't rebuild
    /// the results — `reset()` does that on the next show. Defaults to true so a
    /// view model nobody tells about visibility behaves as it always has.
    var isPanelVisible = true {
        didSet {
            if !isPanelVisible {
                cancelClipPage()
            } else if !oldValue, needsRefreshOnShow {
                scheduleCacheRefresh()
            }
        }
    }
    private var needsRefreshOnShow = false
    private var cacheRefreshQueued = false

    /// Invoked when an action requests the popup to close (set by the window controller).
    var onRequestClose: (() -> Void)?

    /// Header shown above the snippet/collection section.
    var snippetSectionHeader: String {
        currentCollection == nil && query.isEmpty ? "Collections" : "Snippets"
    }

    /// Bumped when the view should programmatically scroll the selection into view.
    @Published private(set) var scrollTick: Int = 0

    /// Bumped on every `reset()` (i.e. every popup open). The list view keys its
    /// `ScrollView` on this so it gets a fresh identity per open and starts at the
    /// top instantly — no animated scroll-up — with the first row selected.
    @Published private(set) var showGeneration: Int = 0

    private let snippetCache: SnippetCache
    private let clipboardCache: ClipboardCache
    private let snippetRepo: SnippetRepository

    private var cancellables: Set<AnyCancellable> = []

    init(snippetCache: SnippetCache? = nil,
         clipboardCache: ClipboardCache? = nil,
         snippetRepository: SnippetRepository = SnippetRepository()) {
        let snippetCache = snippetCache ?? .shared
        let clipboardCache = clipboardCache ?? .shared
        self.snippetCache = snippetCache
        self.clipboardCache = clipboardCache
        self.snippetRepo = snippetRepository

        // Keep results in sync when the underlying caches change.
        snippetCache.objectWillChange
            .merge(with: clipboardCache.objectWillChange)
            .sink { [weak self] _ in self?.cacheWillChange() }
            .store(in: &cancellables)
    }

    /// `objectWillChange` fires *before* the cache mutates, so the refresh is
    /// deferred to see the new contents; a burst of publishes (a capture plus
    /// its trim, a snippet reload) queues one refresh, not one per publish.
    private func cacheWillChange() {
        guard isPanelVisible else {
            needsRefreshOnShow = true
            return
        }
        cancelClipPage()
        scheduleCacheRefresh()
    }

    private func scheduleCacheRefresh() {
        guard !cacheRefreshQueued else { return }
        cacheRefreshQueued = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.cacheRefreshQueued = false
            guard self.isPanelVisible else {
                self.needsRefreshOnShow = true
                return
            }
            self.needsRefreshOnShow = false
            self.refreshResults(keepingClipCount: self.clipResults.count)
        }
    }

    /// Reset to a clean state for every popup show: top level, empty query,
    /// selection on the first row. Never restores where the user left off.
    /// Rebuilds the results exactly once.
    func reset() {
        isBatchingChanges = true
        selectedId = nil            // clear before refresh so no stale row is preserved
        currentCollection = nil
        query = ""
        isBatchingChanges = false
        needsRefreshOnShow = false
        refreshResults()            // selects results.first
        showGeneration &+= 1        // fresh ScrollView identity → starts at the top
    }

    /// Forces the selection back to the first row. Called right after the popup is
    /// shown so every reopen lands on the top row, even if a queued background cache
    /// refresh nudged the selection. No scroll bump: the list's fresh `showGeneration`
    /// identity already starts at the top, so we never animate a scroll-up.
    func selectFirstRow() {
        selectedId = results.first?.id
    }

    func refreshResults() {
        refreshResults(keepingClipCount: clipPageSize)
    }

    private func refreshResults(keepingClipCount count: Int) {
        cancelClipPage()
        clipLoadFailed = false
        clipCursor = nil
        let previousSelection = selectedId
        let snippetRows: [PopupResult]
        if query.isEmpty {
            if let collection = currentCollection {
                snippetRows = snippetCache.snippets(in: collection.id).map(PopupResult.snippet)
            } else {
                snippetRows = snippetCache.collections.map(PopupResult.collection)
            }
        } else {
            snippetRows = snippetCache.filterByName(query, in: currentCollection?.id).map(PopupResult.snippet)
        }

        let limit = max(count, clipPageSize)
        if query.isEmpty {
            let recent = clipboardCache.items
            let rows = recent.prefix(limit).map(PopupResult.clip)
            hasMoreClips = recent.count > rows.count || clipboardCache.mayHaveOlderItems
            applyResults(snippets: snippetRows, clips: rows)
            if rows.count < limit, hasMoreClips {
                requestClipPage(limit: limit - rows.count, restoring: previousSelection)
            }
        } else {
            // Publish matching snippets immediately. Rows from an earlier
            // query must be out of the list before accepting another action.
            hasMoreClips = false
            applyResults(snippets: snippetRows, clips: [])
            requestClipPage(limit: limit, restoring: previousSelection, debounce: true)
        }
    }

    private func applyResults(snippets: [PopupResult], clips: [PopupResult], preferredSelection: String? = nil) {
        let previousSelection = selectedId
        let previousIndex = selectedIndex
        snippetResults = snippets
        clipResults = clips
        results = snippets + clips
        if let preferredSelection, results.contains(where: { $0.id == preferredSelection }) {
            selectedId = preferredSelection
        } else if let selectedId, results.contains(where: { $0.id == selectedId }) {
            updateSelectedPreview()
        } else {
            selectedId = results.first?.id
        }
        if selectedId != previousSelection || selectedIndex != previousIndex {
            scrollTick &+= 1
        }
    }

    private func cancelClipPage() {
        clipPageTask?.cancel()
        clipPageTask = nil
        isLoadingClips = false
    }

    private func requestClipPage(limit: Int, restoring preferredSelection: String? = nil, debounce: Bool = false) {
        guard isPanelVisible, clipPageTask == nil else { return }
        let query = self.query
        let selection = selectedId
        let cache = clipboardCache
        let after: ClipboardRepository.HistoryCursor?
        if let clipCursor {
            after = clipCursor
        } else if case .clip(let last)? = clipResults.last {
            after = cache.popupCursor(for: last)
        } else {
            after = nil
        }
        isLoadingClips = true
        clipLoadFailed = false
        clipPageTask = Task { [weak self] in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(120)) }
                let page = try await cache.popupPage(query: query, after: after, limit: limit)
                try Task.checkCancellation()
                guard let self else { return }
                self.clipPageTask = nil
                self.hasMoreClips = page.hasMore
                self.clipCursor = page.nextCursor
                let visibleIDs = Set(self.clipResults.map(\.id))
                let additions = page.items.map(PopupResult.clip).filter { !visibleIDs.contains($0.id) }
                self.applyResults(snippets: self.snippetResults,
                                  clips: self.clipResults + additions,
                                  preferredSelection: self.selectedId == selection ? preferredSelection : nil)
                self.isLoadingClips = false
                if additions.isEmpty, page.hasMore { self.loadMoreClips() }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.clipPageTask = nil
                self.clipLoadFailed = true
                self.isLoadingClips = false
                Log.clipboard.error("Popup history read failed: \(error.localizedDescription)")
            }
        }
    }

    func waitForClipPage() async {
        await clipPageTask?.value
    }

    private var selectedIndex: Int? {
        guard let id = selectedId else { return nil }
        return results.firstIndex(where: { $0.id == id })
    }

    // MARK: Preview

    /// Resolves `selectedPreview` / `selectedFilePaths` for the current selection.
    /// Cheap when the selected clip hasn't changed since the last call.
    private func updateSelectedPreview() {
        guard case .clip(let item)? = selectedResult else {
            if selectedPreview != nil { selectedPreview = nil }
            if !selectedFilePaths.isEmpty { selectedFilePaths = [] }
            highlightCache = nil
            return
        }
        switch item.kind {
        case .text:
            if !selectedFilePaths.isEmpty { selectedFilePaths = [] }
            if let current = selectedPreview, current.item == item { return }
            let text = item.textContent ?? clipboardCache.fullText(for: item) ?? (item.previewText ?? "")
            selectedPreview = ClipTextPreview(item: item, text: text)
            highlightCache = nil
        case .file:
            if selectedPreview != nil { selectedPreview = nil }
            highlightCache = nil
            let joined = item.textContent ?? clipboardCache.fullText(for: item) ?? ""
            selectedFilePaths = joined.split(separator: "\n").map(String.init)
        case .image:
            if selectedPreview != nil { selectedPreview = nil }
            if !selectedFilePaths.isEmpty { selectedFilePaths = [] }
            highlightCache = nil
        }
    }

    /// Cached highlighted preview text for `item` and the current `query`,
    /// bounded so single-character queries on large clips stay instant.
    func highlightedText(for item: ClipItem, text: String) -> AttributedString {
        if let cached = highlightCache, cached.clipId == item.id, cached.query == query {
            return cached.attributed
        }
        let attr = PreviewPane.highlighted(text, query: query, maxMatches: 500)
        highlightCache = (item.id, query, attr)
        return attr
    }

    // MARK: Navigation

    func moveSelection(by delta: Int) {
        guard !results.isEmpty else { return }
        let next = selectedIndex.map { max(0, min(results.count - 1, $0 + delta)) } ?? 0
        selectedId = results[next].id
        if delta > 0, selectedId == clipResults.last?.id { loadMoreClips() }
        scrollTick &+= 1
    }

    func loadMoreClips() {
        guard hasMoreClips, clipPageTask == nil, !clipLoadFailed else { return }
        if query.isEmpty, clipResults.count < clipboardCache.items.count {
            let recent = clipboardCache.items
            let count = min(clipResults.count + clipPageSize, recent.count)
            hasMoreClips = count < recent.count || clipboardCache.mayHaveOlderItems
            applyResults(snippets: snippetResults, clips: recent.prefix(count).map(PopupResult.clip))
        } else {
            requestClipPage(limit: clipPageSize)
        }
    }

    func retryClipPage() {
        requestClipPage(limit: clipPageSize)
    }

    /// The last row enters view before scrolling reaches the end of the page.
    func onClipRowAppear(_ result: PopupResult) {
        guard result.id == clipResults.last?.id, hasMoreClips else { return }
        Task { [weak self] in
            guard let self, result.id == self.clipResults.last?.id else { return }
            self.loadMoreClips()
        }
    }

    var selectedResult: PopupResult? {
        guard let id = selectedId else { return nil }
        return results.first(where: { $0.id == id })
    }

    /// Drills into a collection (no paste).
    func enter(_ collection: SnippetCollection) {
        isBatchingChanges = true
        currentCollection = collection
        query = ""
        isBatchingChanges = false
        refreshResults()
    }

    /// Exits the current collection (back to top level). Returns true if drill-out happened.
    @discardableResult
    func exitCollection() -> Bool {
        guard let collection = currentCollection else { return false }
        currentCollection = nil
        select(.collection(collection))
        return true
    }

    // MARK: Add a clip to snippets

    enum AddClipError: LocalizedError {
        case noText
        case emptyCollectionName

        var errorDescription: String? {
            switch self {
            case .noText: return "This clip has no text to save as a snippet."
            case .emptyCollectionName: return "The collection needs a name."
            }
        }
    }

    /// The name offered by default when a clip is added to snippets.
    func suggestedSnippetName(for item: ClipItem) -> String {
        SnippetNaming.defaultName(from: fullText(of: item) ?? item.previewText ?? "")
    }

    /// Adds a text clip's content as a snippet named `name` (normalised; an
    /// empty name falls back to the suggested one) in an existing collection.
    func addClip(_ item: ClipItem, toCollectionId cid: Int64, name: String) throws {
        guard let text = fullText(of: item), !text.isEmpty else { throw AddClipError.noText }
        let snippetName = SnippetNaming.normalized(name, fallback: SnippetNaming.defaultName(from: text))
        try snippetRepo.createSnippet(collectionId: cid, name: snippetName, keyword: nil, content: text)
        snippetCache.loadAll()
    }

    /// Creates a collection named `collectionName` and adds the text clip into
    /// it as a snippet named `snippetName` (normalised as above).
    func addClip(_ item: ClipItem, toNewCollection collectionName: String, snippetName: String) throws {
        guard let colName = SnippetNaming.validated(collectionName) else {
            throw AddClipError.emptyCollectionName
        }
        guard let text = fullText(of: item), !text.isEmpty else { throw AddClipError.noText }
        let name = SnippetNaming.normalized(snippetName, fallback: SnippetNaming.defaultName(from: text))
        let col = try snippetRepo.createCollection(name: colName)
        defer { snippetCache.loadAll() }
        if let cid = col.id {
            try snippetRepo.createSnippet(collectionId: cid, name: name, keyword: nil, content: text)
        }
    }

    /// Full text for a clip, fetching from the DB when the cache stripped it.
    private func fullText(of item: ClipItem) -> String? {
        if let t = item.textContent { return t }
        return clipboardCache.fullText(for: item)
    }

    /// The item with its full text restored when the cache stripped it (text
    /// or file-list items over the inline threshold); other items pass through.
    private func resolvedForPaste(_ item: ClipItem) -> ClipItem? {
        guard (item.kind == .text || item.kind == .file), item.textContent == nil else { return item }
        guard let text = clipboardCache.fullText(for: item) else { return nil }
        var copy = item
        copy.textContent = text
        return copy
    }

    // MARK: Intent (called from the view; keeps logic out of the view body)

    /// Enter pressed in the search field, or a row was double-clicked.
    func submit() {
        if confirmSelection() { onRequestClose?() }
    }

    /// Selects a currently displayed row and ignores events from removed rows.
    func select(_ result: PopupResult) {
        guard results.contains(where: { $0.id == result.id }) else { return }
        selectedId = result.id
    }

    /// A specific row was activated by double-click or VoiceOver.
    func activate(_ result: PopupResult) {
        guard results.contains(where: { $0.id == result.id }) else { return }
        selectedId = result.id
        if confirmSelection() { onRequestClose?() }
    }

    /// Esc pressed: always close the popup (drilling out stays available via the
    /// breadcrumb button or left-arrow at the caret start).
    func cancel() {
        onRequestClose?()
    }

    /// Backspace at the start of an empty field, or left-arrow at the caret start: drill out.
    func drillOutIfEmpty() {
        if query.isEmpty { _ = exitCollection() }
    }

    /// Right-arrow at the caret end: drill into the selected collection.
    func drillInIfCollection() {
        if case .collection = selectedResult { _ = confirmSelection() }
    }

    /// ⌘C: copy the selected snippet/clip to the clipboard WITHOUT pasting, then
    /// close the popup. Collections have nothing to copy, so they're ignored.
    func copySelection() {
        guard let result = selectedResult else { return }
        switch result {
        case .collection:
            return
        case .snippet(let snip):
            Paster.shared.pasteText(snip.content, autoPaste: false)
            onRequestClose?()
        case .clip(let item):
            guard let item = resolvedForPaste(item) else { return }
            Paster.shared.paste(item, autoPaste: false)
            onRequestClose?()
        }
    }

    /// ⌘⇧V: paste the selected item as PLAIN text (strip formatting), then close.
    /// Honors `autoPasteEnabled` like Enter (copies-only when auto-paste is off).
    func pastePlainSelection() {
        guard let result = selectedResult else { return }
        let autoPaste = ClipboardSettings.shared.autoPasteEnabled
        switch result {
        case .collection:
            return
        case .snippet(let snip):
            Paster.shared.pasteText(snip.content, autoPaste: autoPaste)
            onRequestClose?()
        case .clip(let item):
            // Route through `Paster.paste(..., plainText: true)` so plain-text
            // pasting still calls `suppressNextChange()` and honors `moveToTopOnUse`.
            guard let item = resolvedForPaste(item) else { return }
            Paster.shared.paste(item, autoPaste: autoPaste, plainText: item.kind == .text)
            onRequestClose?()
        }
    }

    /// Acts on the current selection. Returns true if the popup should close after.
    /// Drill-in returns false (popup stays open).
    func confirmSelection() -> Bool {
        guard let result = selectedResult else { return false }
        let autoPaste = ClipboardSettings.shared.autoPasteEnabled
        switch result {
        case .collection(let col):
            enter(col)
            return false
        case .snippet(let snip):
            Paster.shared.pasteText(snip.content, autoPaste: autoPaste)
            return true
        case .clip(let item):
            guard let item = resolvedForPaste(item) else { return false }
            Paster.shared.paste(item, autoPaste: autoPaste)
            return true
        }
    }
}

/// The selected text clip's full text and its counts, computed once per
/// selection instead of on every preview render.
struct ClipTextPreview: Equatable {
    /// The cached item this was resolved from (identifies the selection and
    /// detects a changed item).
    let item: ClipItem
    let text: String
    let hasRTFFile: Bool
    let words: Int
    let characters: Int
    let bytes: Int

    init(item: ClipItem, text: String) {
        self.item = item
        self.text = text
        self.hasRTFFile = item.richTextPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        words = text.split { $0.isWhitespace || $0.isNewline }.count
        characters = text.count
        bytes = text.utf8.count
    }

    /// "12 words; 80 chars; 80 bytes", plus " • rich text" for a formatted clip.
    var countsLine: String {
        let base = "\(words) words; \(characters) chars; \(bytes) bytes"
        return item.richTextPath == nil ? base : base + " • rich text"
    }
}
