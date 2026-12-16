import AppKit
import Foundation

/// Polls NSPasteboard for changes and persists new text/image items.
@MainActor
final class ClipboardMonitor {
    static let shared = ClipboardMonitor()

    private let repository: ClipboardRepository
    private let pollInterval: TimeInterval = 0.2
    private var timer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var isProcessingTick = false
    private var activationObserver: NSObjectProtocol?
    private var lastForegroundApp: String?
    private var excludedChangeCount: Int?
    private var activationChangeCount = 0

    init(repository: ClipboardRepository = ClipboardRepository()) {
        self.repository = repository
    }

    func start() {
        stop()
        lastForegroundApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        activationChangeCount = NSPasteboard.general.changeCount
        // A copy in an ignored app may still be pending at the next poll.
        // Remember that change when the user switches away from the app.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
        ) { [weak self] note in
            // Snapshot at notification delivery. A later main-queue read can
            // already contain a copy made in the newly activated application.
            let count = NSPasteboard.general.changeCount
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundle = app?.bundleIdentifier
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.activated(bundle, at: count) }
            } else {
                DispatchQueue.main.async { [weak self] in self?.activated(bundle, at: count) }
            }
        }
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        // Lets the system coalesce this wake-up with others; a copy landing in
        // history up to 100 ms later is invisible.
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Log.clipboard.info("Clipboard monitor started")
    }

    private func activated(_ bundle: String?, at count: Int) {
        guard activationObserver != nil else { return }
        if count != activationChangeCount, count != lastChangeCount, let previous = lastForegroundApp,
           ClipboardSettings.shared.ignoredBundleIDs.contains(previous) {
            excludedChangeCount = count
        }
        activationChangeCount = count
        lastForegroundApp = bundle
    }

    func stop() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        timer?.invalidate()
        timer = nil
    }

    /// Lets the fast-append service suppress one capture cycle after it
    /// writes a merged result back to the pasteboard.
    func suppressNextChange(changeCount: Int? = nil) {
        lastChangeCount = changeCount ?? NSPasteboard.general.changeCount
    }

    /// Immediately checks the pasteboard (used by FastAppendService so a
    /// double-⌘C merge never races against the 200 ms poll interval).
    func pollNow() {
        tickOnMain()
    }

    nonisolated private func tick() {
        // The timer fires on RunLoop.main, so we're on the main thread.
        MainActor.assumeIsolated {
            tickOnMain()
        }
    }

    private func tickOnMain() {
        // A pasteboard provider may spin the run loop while supplying data.
        guard !isProcessingTick else { return }
        isProcessingTick = true
        defer { isProcessingTick = false }

        let pb = NSPasteboard.general
        let count = pb.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count

        let sourceApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let settings = ClipboardSettings.shared
        guard shouldRecord(pb, sourceApp: sourceApp, settings: settings) else { return }

        let types = pb.types ?? []

        // File lists first, then images, then strings. A file copy (Finder) also
        // carries the file's icon and its name as a string, so with file lists
        // switched off it must stop here rather than land as an image or text.
        if types.contains(.fileURL) {
            if settings.keepFiles { captureFiles(pb: pb, sourceApp: sourceApp) }
            return
        }
        if (types.contains(.png) || types.contains(.tiff)), settings.keepImages {
            captureImage(pb: pb, sourceApp: sourceApp)
            return
        }
        if types.contains(.string), settings.keepText,
           let str = pb.string(forType: .string),
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            captureText(str, pb: pb, sourceApp: sourceApp)
        }
    }

    // MARK: - Capture policy

    /// The single "may this copy be recorded at all" decision, shared by the
    /// poller and fast-append: not from an ignored app and, when
    /// `ignoreConcealedItems` is on, not marked sensitive.
    func shouldRecord(_ pb: NSPasteboard, sourceApp: String?, settings: ClipboardSettings) -> Bool {
        // An explicit source marker can add an exclusion, never override one.
        let declared = pb.string(forType: .init("org.nspasteboard.source"))
        if pb.changeCount == excludedChangeCount ||
            Self.excludedSource(foreground: sourceApp, declared: declared, ignored: settings.ignoredBundleIDs) {
            Log.clipboard.debug("Skipping clipboard from ignored app")
            return false
        }
        if settings.ignoreConcealedItems, isSensitiveCopy(pb, settings: settings) {
            Log.clipboard.debug("Skipping sensitive clipboard item")
            return false
        }
        return true
    }

    nonisolated static func excludedSource(foreground: String?, declared: String?, ignored: Set<String>) -> Bool {
        [foreground, declared].compactMap { $0 }.contains { ignored.contains($0) }
    }

    /// Pasteboard types whose mere presence marks a copy as not-for-history: the
    /// nspasteboard.org conventions (concealed / transient / auto-generated) and
    /// the 1Password app's own marker.
    nonisolated static let sensitiveTypeIdentifiers: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword"
    ]

    /// Pure half of the sensitivity check: does this set of pasteboard type
    /// identifiers carry one of the opt-out markers?
    nonisolated static func isSensitive(typeIdentifiers: [String]) -> Bool {
        typeIdentifiers.contains { sensitiveTypeIdentifiers.contains($0) }
    }

    /// Whether the current pasteboard should be treated as sensitive and skipped.
    ///
    /// Two signals, neither of which fires for ordinary copies:
    ///  - the marker types in `sensitiveTypeIdentifiers`: the de-facto convention
    ///    desktop password managers (the 1Password app, etc.) use to opt out of history.
    ///  - A Chromium `org.chromium.source-url` pointing at a known password-manager
    ///    browser-extension popup. Those extensions copy through the browser's normal
    ///    clipboard (no concealed marker) and the frontmost app is the browser, so the
    ///    source URL is the only reliable signal that the copy came from the manager.
    private func isSensitiveCopy(_ pb: NSPasteboard, settings: ClipboardSettings) -> Bool {
        let types = (pb.types ?? []).map(\.rawValue)
        if Self.isSensitive(typeIdentifiers: types) { return true }

        let sourceURLType = NSPasteboard.PasteboardType("org.chromium.source-url")
        if let data = pb.data(forType: sourceURLType),
           let url = String(data: data, encoding: .utf8),
           let id = Self.chromeExtensionID(from: url),
           settings.passwordManagerExtensionIDs.contains(id) {
            return true
        }
        return false
    }

    /// Extension ID from a `chrome-extension://<id>/…` URL, else nil.
    private static func chromeExtensionID(from url: String) -> String? {
        let prefix = "chrome-extension://"
        guard url.hasPrefix(prefix) else { return nil }
        let id = url.dropFirst(prefix.count).prefix { $0 != "/" }
        return id.isEmpty ? nil : String(id)
    }

    // MARK: - Capture

    private func captureText(_ text: String, pb: NSPasteboard, sourceApp: String?) {
        let settings = ClipboardSettings.shared
        if let limit = settings.maxClipSize.characterLimit, text.count > limit { return }
        let rtf = pb.data(forType: .rtf)
        let html = rtf == nil ? pb.data(forType: .html) : nil
        guard pb.changeCount == lastChangeCount else { return }
        let policy = ClipboardWriter.Policy(settings)
        let now = Date()
        ClipboardWriter.queue.async { [repository] in
            let hash = ContentHash.sha256Hex(text)
            let path = rtf.map { _ in AppPaths.richTextDirectory.appendingPathComponent("\(hash).rtf").path }
            let item = ClipItem(id: nil, kind: .text, textContent: text, imagePath: nil,
                                imageWidth: nil, imageHeight: nil, previewText: String(text.prefix(200)),
                                sourceApp: sourceApp, createdAt: now, pinned: false, contentHash: hash,
                                lastUsedAt: nil, richTextPath: path)
            ClipboardWriter.persist(item, payload: rtf, html: html, policy: policy, repository: repository)
        }
    }

    private func captureImage(pb: NSPasteboard, sourceApp: String?) {
        guard let data = pb.data(forType: .png) ?? pb.data(forType: .tiff),
              pb.changeCount == lastChangeCount else { return }
        let policy = ClipboardWriter.Policy(.shared)
        let now = Date()
        ClipboardWriter.queue.async { [repository] in
            guard let image = Self.canonicalImage(from: data) else { return }
            let url = AppPaths.imagesDirectory.appendingPathComponent("\(image.hash).png")
            let item = ClipItem(id: nil, kind: .image, textContent: nil, imagePath: url.path,
                                imageWidth: image.width, imageHeight: image.height,
                                previewText: "Image \(image.width)×\(image.height)", sourceApp: sourceApp,
                                createdAt: now, pinned: false, contentHash: image.hash, lastUsedAt: nil)
            ClipboardWriter.persist(item, payload: image.png, policy: policy, repository: repository)
        }
    }

    /// A pasteboard image re-encoded to the canonical PNG that is stored and hashed.
    struct CanonicalImage: Equatable {
        let png: Data
        let width: Int
        let height: Int
        /// `ContentHash` of `png` — the dedupe key and the sidecar's file name.
        let hash: String
    }

    /// Re-encodes pasteboard PNG/TIFF bytes to the canonical stored PNG. Pure and
    /// thread-safe (it only touches objects it creates), so it runs off main.
    ///
    /// Deliberately the same NSImage → TIFF → `NSBitmapImageRep` → PNG pipeline
    /// as earlier builds, not ImageIO: the hash of these exact bytes is the dedupe
    /// key already stored for every image in users' histories, and ImageIO's
    /// encoder produces different bytes for common inputs (it drops the 144-dpi
    /// `pHYs` chunk of a retina screenshot; multi-representation images differ
    /// too), so a re-copy of an existing image would stop deduplicating.
    nonisolated static func canonicalImage(from data: Data) -> CanonicalImage? {
        guard let image = NSImage(data: data),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        // Pixel dimensions from the bitmap rep — image.size is in points and
        // under-reports retina screenshots by the backing scale factor.
        return CanonicalImage(png: png, width: rep.pixelsWide, height: rep.pixelsHigh,
                              hash: ContentHash.sha256Hex(png))
    }

    private func captureFiles(pb: NSPasteboard, sourceApp: String?) {
        guard let urls = pb.readObjects(forClasses: [NSURL.self],
                                        options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return }
        let paths = urls.map(\.path)
        let joined = paths.joined(separator: "\n")
        let hash = ContentHash.sha256Hex(joined)
        let firstName = urls.first?.lastPathComponent ?? ""
        let preview = urls.count == 1
            ? firstName
            : "\(urls.count) files: \(firstName), …"
        let item = ClipItem(
            id: nil,
            kind: .file,
            textContent: joined,
            imagePath: nil,
            imageWidth: nil,
            imageHeight: nil,
            previewText: preview,
            sourceApp: sourceApp,
            createdAt: Date(),
            pinned: false,
            contentHash: hash,
            lastUsedAt: nil
        )
        guard pb.changeCount == lastChangeCount else { return }
        let policy = ClipboardWriter.Policy(.shared)
        ClipboardWriter.queue.async { [repository] in
            ClipboardWriter.persist(item, policy: policy, repository: repository)
        }
    }
}
