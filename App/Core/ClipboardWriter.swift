import AppKit

/// Serialize captures, expiry and explicit clears, including their sidecar I/O.
/// Publish in the same order, even while the status menu is tracking.
enum ClipboardWriter {
    static let queue = DispatchQueue(label: "Clipboard.history", qos: .userInitiated, autoreleaseFrequency: .workItem)

    static func publish(_ action: @escaping @MainActor @Sendable () -> Void) {
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated { action() }
        }
    }

    private static let formatting = DispatchGroup()

    /// The queue barrier accounts for captures that have not scheduled their
    /// main-thread HTML import yet. Those imports may enqueue another write.
    static func drain(completion: @escaping @MainActor @Sendable () -> Void) {
        queue.async {
            formatting.notify(queue: queue) { publish(completion) }
        }
    }

    struct Policy: Sendable {
        let moveToTop: Bool
        private let retention: ClipboardSettings.RetentionPolicy

        @MainActor
        init(_ settings: ClipboardSettings) {
            moveToTop = settings.moveToTopOnUse
            retention = settings.retentionPolicy
        }

        private var archiveDirectory: String? {
            retention.archiveEnabled ? retention.directory : nil
        }

        private func archive(_ items: [ClipItem], to directory: String?) throws {
            guard let directory else { return }
            for item in items { try ForeverHistoryArchive.write(item, directory: directory) }
        }

        func purge(_ repository: ClipboardRepository, kind: ClipKind, now: Date) throws -> [ClipItem] {
            let period = retention.period(for: kind)
            guard let seconds = period.seconds else { return [] }
            let directory = archiveDirectory
            return try repository.purgeOlderThan(kind: kind, cutoff: now.addingTimeInterval(-seconds),
                archive: { try archive($0, to: directory) },
                stillCurrent: { retention.period(for: kind) == period && archiveDirectory == directory })
        }

        func trim(_ repository: ClipboardRepository) throws -> [ClipItem] {
            let limit = max(1, retention.limit)
            let directory = archiveDirectory
            return try repository.trim(to: limit, archive: { try archive($0, to: directory) },
                stillCurrent: { max(1, retention.limit) == limit && archiveDirectory == directory })
        }
    }

    /// Called only on queue. Insert the row before writing its file, so an
    /// orphan sweep can't delete a new sidecar. Retain plain text if RTF fails.
    static func persist(_ item: ClipItem, payload: Data? = nil, html: Data? = nil,
                        policy: Policy, repository: ClipboardRepository) {
        dispatchPrecondition(condition: .onQueue(queue))
        do {
            guard var inserted = try repository.insertIfNew(item), let id = inserted.id else {
                guard let existing = try repository.fetchOne(contentHash: item.contentHash),
                      let id = existing.id else { return }
                if policy.moveToTop { try repository.bumpLastUsed(id: id, at: item.createdAt) }
                if existing.kind == .text, item.kind == .text,
                   existing.richTextPath == nil, let payload {
                    do { try attach(payload, to: existing, repository: repository) }
                    catch { Log.clipboard.error("Optional formatting failed: \(error.localizedDescription)") }
                } else if !policy.moveToTop { return }
                guard let refreshed = try repository.fetchOne(id: id) else { return }
                publish {
                    ClipboardCache.shared.refreshDuplicate(refreshed, moveToTop: policy.moveToTop)
                }
                return
            }
            if let payload, let path = inserted.imagePath ?? inserted.richTextPath {
                do {
                    try AppPaths.writePrivateFile(payload, to: URL(fileURLWithPath: path))
                } catch {
                    if inserted.kind == .image {
                        try repository.delete(id: id)
                        throw error
                    }
                    try repository.clearFailedRichText(id: id, hash: inserted.contentHash, path: path)
                    inserted.richTextPath = nil
                }
            }
            let saved = inserted
            publish { ClipboardCache.shared.upsert(saved) }
            do {
                let trimmed = try policy.trim(repository)
                if !trimmed.isEmpty {
                    let ids = Set(trimmed.compactMap(\.id))
                    publish { ClipboardCache.shared.remove(ids: ids) }
                    if ids.contains(id) { return }
                }
            } catch {
                Log.clipboard.error("History trim failed: \(error.localizedDescription)")
            }
            if let html, saved.kind == .text, saved.richTextPath == nil {
                scheduleFormatting(html, item: saved, repository: repository)
            }
        } catch {
            Log.clipboard.error("Clipboard write failed: \(error.localizedDescription)")
        }
    }

    /// WebKit's importer requires the main thread. Sanitize on the worker
    /// and fall back to the already saved plain text for oversized markup.
    static let maximumHTMLBytes = 512 * 1024

    private static func scheduleFormatting(_ html: Data, item: ClipItem, repository: ClipboardRepository) {
        guard let id = item.id, html.count <= maximumHTMLBytes else { return }
        let clean = HTMLSanitizer.sanitize(html)
        formatting.enter()
        publish {
            guard let attr = try? NSAttributedString(
                data: clean, options: [.documentType: NSAttributedString.DocumentType.html,
                                      .characterEncoding: String.Encoding.utf8.rawValue, .timeout: 2.0],
                documentAttributes: nil),
                  let data = try? attr.data(from: NSRange(location: 0, length: attr.length),
                                           documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            else { formatting.leave(); return }
            queue.async {
                defer { formatting.leave() }
                do {
                    guard let path = try attach(data, to: item, repository: repository) else { return }
                    publish { ClipboardCache.shared.attachRichText(id: id, hash: item.contentHash, path: path) }
                } catch {
                    Log.clipboard.error("Formatting update failed: \(error.localizedDescription)")
                }
            }
        }
    }

    @discardableResult
    private static func attach(_ data: Data, to item: ClipItem, repository: ClipboardRepository) throws -> String? {
        guard let id = item.id else { return nil }
        let url = AppPaths.richTextDirectory.appendingPathComponent("\(item.contentHash).rtf")
        let attached = try repository.attachRichText(id: id, hash: item.contentHash, path: url.path) {
            try AppPaths.writePrivateFile(data, to: url)
        }
        return attached ? url.path : nil
    }
}
