import AppKit
import SwiftUI

struct PreviewPane: View {
    @EnvironmentObject var vm: PopupViewModel
    @State private var justAddedClipId: Int64?
    @State private var flashTask: Task<Void, Never>?
    @State private var loadedPreviewImage: (path: String, image: NSImage?)?

    var body: some View {
        Group {
            if let result = vm.selectedResult {
                switch result {
                case .collection(let c):
                    collectionPreview(c)
                case .snippet(let s):
                    snippetPreview(s)
                case .clip(let item):
                    clipPreview(item)
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PopupPalette.preview)
        .foregroundStyle(PopupPalette.primaryText)
    }

    @ViewBuilder
    private func clipPreview(_ item: ClipItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch item.kind {
            case .text:
                if !ClipboardSettings.shared.plainTextPreview,
                   let rtfPath = item.richTextPath,
                   hasRTF(for: item, path: rtfPath) {
                    RichTextView(rtfPath: rtfPath)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        textBody(for: item, text: textForClip(item))
                            .font(.system(size: 13, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding()
                    }
                    .id(item.id)
                }
            case .image:
                imagePreview(for: item)
            case .file:
                fileList(item)
            }
            Divider()
            metadata(for: item)
        }
        // Star a text clip into snippets (pick a collection each time).
        .overlay(alignment: .topTrailing) {
            if item.kind == .text {
                addToSnippetsButton(item)
                    .padding(10)
            }
        }
    }

    private func hasRTF(for item: ClipItem, path: String) -> Bool {
        if let preview = vm.selectedPreview, preview.item.id == item.id {
            return preview.hasRTFFile
        }
        return FileManager.default.fileExists(atPath: path)
    }

    @ViewBuilder
    private func imagePreview(for item: ClipItem) -> some View {
        if let path = item.imagePath {
            Group {
                if let loaded = loadedPreviewImage, loaded.path == path {
                    if let image = loaded.image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding()
                    } else {
                        emptyState("Image not available")
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: path) {
                if let cached = ClipThumbnailCache.shared.cachedFullImage(forPath: path) {
                    loadedPreviewImage = (path, cached)
                    return
                }
                let decoded = await Task.detached(priority: .userInitiated) {
                    ClipThumbnailCache.decodePreview(path: path)
                }.value
                guard !Task.isCancelled else { return }
                if let decoded {
                    ClipThumbnailCache.shared.storeFullImage(decoded, forPath: path)
                }
                loadedPreviewImage = (path, decoded)
            }
        } else {
            emptyState("Image not available")
        }
    }

    @ViewBuilder
    private func addToSnippetsButton(_ item: ClipItem) -> some View {
        let isFlashing = item.id != nil && justAddedClipId == item.id
        Menu {
            ForEach(SnippetCache.shared.collections) { col in
                if col.id != nil {
                    Button(col.name) { addClip(item, to: col) }
                }
            }
            Divider()
            Button("New Collection…") { addClipToNewCollection(item) }
        } label: {
            Image(systemName: isFlashing ? "star.fill" : "star")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PopupPalette.star)
                .padding(6)
                .background(.thinMaterial, in: Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add to snippets")
        .accessibilityLabel("Add to snippets")
    }

    /// Asks for the snippet's name, then adds the clip to `collection`. Cancel
    /// adds nothing; the star only flashes once the write has succeeded.
    private func addClip(_ item: ClipItem, to collection: SnippetCollection) {
        guard let cid = collection.id,
              let name = SnippetNamePrompt.askSnippetName(
                collectionName: collection.name,
                suggested: vm.suggestedSnippetName(for: item)) else { return }
        do {
            try vm.addClip(item, toCollectionId: cid, name: name)
            flashAdded(for: item.id)
        } catch {
            SnippetNamePrompt.showError(error)
        }
    }

    /// Asks for a new collection's name and the snippet's, then creates both.
    private func addClipToNewCollection(_ item: ClipItem) {
        guard let names = SnippetNamePrompt.askNewCollection(
            suggestedSnippetName: vm.suggestedSnippetName(for: item)) else { return }
        do {
            try vm.addClip(item, toNewCollection: names.collection, snippetName: names.snippet)
            flashAdded(for: item.id)
        } catch {
            SnippetNamePrompt.showError(error)
        }
    }

    private func flashAdded(for clipId: Int64?) {
        flashTask?.cancel()
        justAddedClipId = clipId
        flashTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            justAddedClipId = nil
        }
    }

    private func fileList(_ item: ClipItem) -> some View {
        let paths = vm.selectedFilePaths.isEmpty
            ? (item.textContent ?? "").split(separator: "\n").map(String.init)
            : vm.selectedFilePaths
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(paths.enumerated()), id: \.offset) { _, path in
                    HStack(spacing: 8) {
                        Image(nsImage: Self.cachedFileIcon(for: path))
                            .resizable()
                            .frame(width: 18, height: 18)
                        Text((path as NSString).lastPathComponent)
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .id(item.id)
    }

    private static let fileIconCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 256
        return c
    }()

    private static func cachedFileIcon(for path: String) -> NSImage {
        let key = path as NSString
        if let cached = fileIconCache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        fileIconCache.setObject(icon, forKey: key)
        return icon
    }

    /// Full text of a text clip: resolved once per selection by the view model
    /// (`selectedPreview`); the fallbacks only cover a render that races it.
    private func textForClip(_ item: ClipItem) -> String {
        if let preview = vm.selectedPreview, preview.item.id == item.id { return preview.text }
        return item.textContent ?? item.previewText ?? ""
    }

    /// Renders preview text, optionally highlighting the active search query
    /// (gated by the `highlightSearchMatches` setting, off by default).
    @ViewBuilder
    private func textBody(for item: ClipItem, text: String) -> some View {
        if ClipboardSettings.shared.highlightSearchMatches, !vm.query.isEmpty {
            Text(vm.highlightedText(for: item, text: text))
        } else {
            Text(text)
        }
    }

    /// Non-overlapping, case-insensitive matches of `query` in `text`, in order.
    static func matchRanges(of query: String, in text: String, maxMatches: Int = .max) -> [Range<String.Index>] {
        guard !query.isEmpty, maxMatches > 0 else { return [] }
        var ranges: [Range<String.Index>] = []
        var searchRange = text.startIndex..<text.endIndex
        while ranges.count < maxMatches,
              let r = text.range(of: query, options: .caseInsensitive, range: searchRange),
              !r.isEmpty {
            ranges.append(r)
            searchRange = r.upperBound..<text.endIndex
        }
        return ranges
    }

    /// `text` with matches of `query` highlighted (optionally capped at
    /// `maxMatches` so 1-char queries on large clips stay responsive). A single
    /// forward pass: each match's position is reached by stepping on from the
    /// previous one, in both the string and the attributed string.
    static func highlighted(_ text: String, query: String, maxMatches: Int = .max) -> AttributedString {
        var attr = AttributedString(text)
        var textCursor = text.startIndex
        var attrCursor = attr.startIndex
        for r in matchRanges(of: query, in: text, maxMatches: maxMatches) {
            let aLower = attr.index(attrCursor,
                                    offsetByCharacters: text.distance(from: textCursor, to: r.lowerBound))
            let aUpper = attr.index(aLower,
                                    offsetByCharacters: text.distance(from: r.lowerBound, to: r.upperBound))
            attr[aLower..<aUpper].backgroundColor = .yellow.opacity(0.45)
            attr[aLower..<aUpper].foregroundColor = .black
            textCursor = r.upperBound
            attrCursor = aUpper
        }
        return attr
    }

    private func snippetPreview(_ snip: Snippet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Text(snip.content)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding()
            }
            .id(snip.id)
            Divider()
            HStack {
                Text(snip.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let kw = snip.keyword, !kw.isEmpty {
                    Text(kw)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(PopupPalette.accent)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private func collectionPreview(_ col: SnippetCollection) -> some View {
        let snippets = SnippetCache.shared.snippets(in: col.id)
        return VStack(spacing: 14) {
            Image(systemName: "star.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
                .foregroundStyle(PopupPalette.star)
                .accessibilityHidden(true)
            Text(col.name)
                .font(.title2)
                .fontWeight(.semibold)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            Text("\(snippets.count) snippet\(snippets.count == 1 ? "" : "s")")
                .foregroundStyle(PopupPalette.secondaryText)
            Text("Press Enter or → to open")
                .font(.caption)
                .foregroundStyle(PopupPalette.secondaryText)
            Spacer()
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity)
    }

    private func metadata(for item: ClipItem) -> some View {
        VStack(spacing: 2) {
            Text(countsLine(for: item))
            Text("Copied \(dateLine(item.createdAt))")
        }
        .font(.system(size: 11))
        .foregroundStyle(PopupPalette.secondaryText)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func countsLine(for item: ClipItem) -> String {
        switch item.kind {
        case .text:
            if let preview = vm.selectedPreview, preview.item.id == item.id { return preview.countsLine }
            return ClipTextPreview(item: item, text: textForClip(item)).countsLine
        case .image:
            if let w = item.imageWidth, let h = item.imageHeight {
                return "\(w) × \(h) px"
            }
            return "Image"
        case .file:
            let count = vm.selectedFilePaths.isEmpty
                ? (item.textContent ?? "").split(separator: "\n").count
                : vm.selectedFilePaths.count
            return "\(count) file\(count == 1 ? "" : "s")"
        }
    }

    private func dateLine(_ date: Date) -> String {
        let cal = Calendar.current
        let time = Self.timeFormatter.formatter().string(from: date)
        if cal.isDateInToday(date) { return "Today \(time)" }
        if cal.isDateInYesterday(date) { return "Yesterday \(time)" }
        return "\(Self.dateFormatter.formatter().string(from: date)) \(time)"
    }

    private static let timeFormatter = CachedDateFormatter { f in
        // Locale-aware (AM/PM or 24-hour), unlike a hardcoded "h:mm".
        f.dateStyle = .none
        f.timeStyle = .short
    }

    private static let dateFormatter = CachedDateFormatter { f in
        f.dateStyle = .medium
        f.timeStyle = .none
    }

    private func emptyState(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text).foregroundStyle(PopupPalette.secondaryText)
            Spacer()
        }
    }
}
