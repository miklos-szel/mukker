import Foundation
import ZIPFoundation

/// Parses a `.alfredsnippets` snippet-bundle zip into our import model.
struct SnippetBundleImporter {
    struct ParsedSnippet {
        let name: String
        let keyword: String?
        let content: String
        let uid: String?
    }

    struct ParsedCollection {
        let name: String
        let keywordPrefix: String
        let keywordSuffix: String
        let snippets: [ParsedSnippet]
    }

    enum ImportError: LocalizedError {
        case cannotOpenArchive
        case noSnippetsFound
        case archiveTooLarge(maxUncompressedBytes: UInt64, maxEntries: Int)

        var errorDescription: String? {
            switch self {
            case .cannotOpenArchive:
                return "The file is not a readable snippet bundle."
            case .noSnippetsFound:
                return "The bundle contains no snippets."
            case let .archiveTooLarge(bytes, entries):
                let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                return "The snippet bundle is too large to import (more than \(size) uncompressed "
                    + "or more than \(entries) files)."
            }
        }
    }

    /// Limits checked against the archive's directory before anything is extracted.
    /// A snippet bundle is a handful of small JSON files; anything far beyond that
    /// is not one, and unpacking it could fill the disk.
    var maxUncompressedBytes: UInt64 = 10 * 1024 * 1024
    var maxEntries: Int = 5_000

    /// Parses the file at `url`; the collection is named after the file's basename.
    func parse(url: URL) throws -> ParsedCollection {
        try checkLimits(of: url)

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("mukker-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        try fm.unzipItem(at: url, to: tempDir)

        var snippets: [ParsedSnippet] = []
        var prefix = ""
        var suffix = ""

        var files: [URL] = []
        if let enumerator = fm.enumerator(at: tempDir,
                                          includingPropertiesForKeys: [.isRegularFileKey],
                                          options: [.skipsHiddenFiles]) {
            for case let file as URL in enumerator {
                if file.pathComponents.contains("__MACOSX") || file.lastPathComponent.hasPrefix("._") {
                    continue
                }
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    files.append(file)
                }
            }
        }

        for file in files {
            let lower = file.lastPathComponent.lowercased()
            if lower == "info.plist" {
                if let data = try? Data(contentsOf: file),
                   let plist = try? PropertyListSerialization.propertyList(from: data,
                                                                           options: [],
                                                                           format: nil) as? [String: Any] {
                    prefix = (plist["snippetkeywordprefix"] as? String) ?? ""
                    suffix = (plist["snippetkeywordsuffix"] as? String) ?? ""
                }
                continue
            }
            guard lower.hasSuffix(".json") else { continue }

            if let data = try? Data(contentsOf: file),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let snip = json["alfredsnippet"] as? [String: Any] {
                let rawName = (snip["name"] as? String) ?? ""
                let content = (snip["snippet"] as? String) ?? ""
                let fallback = SnippetNaming.validated(file.deletingPathExtension().lastPathComponent)
                    ?? SnippetNaming.defaultName(from: content)
                let name = SnippetNaming.normalized(rawName, fallback: fallback)
                let kw = (snip["keyword"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let keyword = (kw?.isEmpty == false) ? kw : nil
                let rawUID = (snip["uid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let uid = (rawUID?.isEmpty == false) ? rawUID : nil
                snippets.append(ParsedSnippet(name: name, keyword: keyword, content: content, uid: uid))
            }
        }

        if snippets.isEmpty {
            throw ImportError.noSnippetsFound
        }

        let collectionName = SnippetNaming.normalized(
            url.deletingPathExtension().lastPathComponent,
            fallback: "Imported"
        )
        return ParsedCollection(
            name: collectionName,
            keywordPrefix: prefix,
            keywordSuffix: suffix,
            snippets: snippets
        )
    }

    /// Sums the entries' declared uncompressed sizes and counts them, throwing
    /// `archiveTooLarge` above either limit.
    private func checkLimits(of url: URL) throws {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw ImportError.cannotOpenArchive
        }
        var total: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            let (sum, overflow) = total.addingReportingOverflow(entry.uncompressedSize)
            total = sum
            if overflow || count > maxEntries || total > maxUncompressedBytes {
                throw ImportError.archiveTooLarge(maxUncompressedBytes: maxUncompressedBytes,
                                                  maxEntries: maxEntries)
            }
        }
    }
}
