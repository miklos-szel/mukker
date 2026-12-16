import Foundation

/// Writes text clipboard items to a "forever history" directory just before they
/// are deleted (retention expiry or the max-items trim), so they're never lost.
/// No-op unless enabled.
enum ForeverHistoryArchive {
    /// Background expiry and trimming are best effort. A manual archive
    /// uses write directly so an I/O failure can cancel the deletion.
    static func archive(_ items: [ClipItem], enabled: Bool, directory: String) {
        guard enabled else { return }
        for item in items {
            do { try write(item, directory: directory) }
            catch { Log.clipboard.error("Archive failed: \(error.localizedDescription)") }
        }
    }

    static func write(_ item: ClipItem, directory: String) throws {
        guard item.kind == .text, let text = item.textContent, !text.isEmpty else { return }
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: AppPaths.privateDirectoryPermissions])
        let filename = "\(formatStamp(item.createdAt))_\(item.contentHash.prefix(8)).txt"
        let url = dir.appendingPathComponent(filename)
        if fm.fileExists(atPath: url.path) {
            guard try Data(contentsOf: url) == Data(text.utf8) else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        // Never expose a readable temporary copy in a shared archive directory.
        let temp = dir.appendingPathComponent(".\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: nil,
                            attributes: [.posixPermissions: AppPaths.privateFilePermissions])
        else { throw CocoaError(.fileWriteUnknown) }
        defer { try? fm.removeItem(at: temp) }
        try Data(text.utf8).write(to: temp)
        try fm.moveItem(at: temp, to: url)
    }

    private static let formatterLock = NSLock()
    private static let filenameFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        return f
    }()

    private static func formatStamp(_ date: Date) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return filenameFormatter.string(from: date)
    }
}
