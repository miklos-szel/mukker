import Foundation

struct MukkerImporter {
    let repository: SnippetRepository

    init(repository: SnippetRepository = SnippetRepository()) {
        self.repository = repository
    }

    enum ImportError: LocalizedError {
        case unsupportedFormat(String)
        case fileTooLarge(maxBytes: Int)
        case emptyImport

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let format):
                return "Unsupported snippet file format “\(format)”."
            case .fileTooLarge(let maxBytes):
                let size = ByteCountFormatter.string(fromByteCount: Int64(maxBytes), countStyle: .file)
                return "The snippet file is too large to import (more than \(size))."
            case .emptyImport:
                return "The snippet file contains no collections."
            }
        }
    }

    /// Exported snippet files are small JSON; refuse to read anything far bigger.
    var maxFileBytes: Int = 20 * 1024 * 1024

    /// What an import wrote: the collections (created or merged into) and the
    /// number of snippets the file carried into them.
    struct Summary {
        let collections: [SnippetCollection]
        let snippetCount: Int
    }

    @discardableResult
    func importFile(at url: URL) throws -> [SnippetCollection] {
        try importFileWithSummary(at: url).collections
    }

    @discardableResult
    func importFileWithSummary(at url: URL) throws -> Summary {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxFileBytes else { throw ImportError.fileTooLarge(maxBytes: maxFileBytes) }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(MukkerExport.self, from: data)

        guard MukkerExport.acceptedFormats.contains(payload.format) else {
            throw ImportError.unsupportedFormat(payload.format)
        }
        guard !payload.collections.isEmpty else {
            throw ImportError.emptyImport
        }

        var imported: [SnippetCollection] = []
        var count = 0
        for col in payload.collections {
            let colName = SnippetNaming.normalized(col.name, fallback: "Imported")
            let snippets = col.snippets.map { snip -> (name: String, keyword: String?, content: String, uid: String?) in
                let name = SnippetNaming.normalized(snip.name, fallback: SnippetNaming.defaultName(from: snip.content))
                let kw = snip.keyword?.trimmingCharacters(in: .whitespacesAndNewlines)
                let uid = snip.uid?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (name: name,
                        keyword: (kw?.isEmpty == false) ? kw : nil,
                        content: snip.content,
                        uid: (uid?.isEmpty == false) ? uid : nil)
            }
            let c = try repository.importCollection(
                name: colName,
                keywordPrefix: col.keywordPrefix,
                keywordSuffix: col.keywordSuffix,
                snippets: snippets
            )
            imported.append(c)
            count += snippets.count
        }
        return Summary(collections: imported, snippetCount: count)
    }
}
