import AppKit
import Carbon.HIToolbox
import Foundation

/// Writes an item to the system pasteboard and simulates Cmd+V into the previously active app.
final class Paster {
    static let shared = Paster()

    enum Result: Equatable {
        case sent
        case copied
        case focusChanged
        case clipboardChanged
        case pasteFailed
        case copyFailed

        var notice: String? {
            switch self {
            case .sent: return nil
            case .copied: return "Copied to clipboard."
            case .focusChanged: return "Focus changed. Copied to clipboard."
            case .clipboardChanged: return "Clipboard changed. Paste skipped."
            case .pasteFailed: return "Paste unavailable. Copied to clipboard."
            case .copyFailed: return "Couldn’t copy to the clipboard."
            }
        }

        nonisolated static func validate(expectedChangeCount: Int, actualChangeCount: Int,
                                         focusMatches: Bool) -> Result? {
            if actualChangeCount != expectedChangeCount { return .clipboardChanged }
            if !focusMatches { return .focusChanged }
            return nil
        }
    }

    struct ClipboardWrite {
        private static let markerType = NSPasteboard.PasteboardType("com.mukker.paste-operation")

        let changeCount: Int
        enum Identity {
            case marker(String)
            case files([URL])
        }
        let identity: Identity

        static func write(_ objects: [NSPasteboardWriting], to pasteboard: NSPasteboard) -> ClipboardWrite? {
            guard !objects.isEmpty else { return nil }
            let identity: Identity
            if let item = objects.first as? NSPasteboardItem {
                let marker = UUID().uuidString
                guard !item.types.isEmpty, item.setString(marker, forType: markerType) else { return nil }
                identity = .marker(marker)
            } else {
                // AppKit supplies file access metadata only for native URL writers.
                guard let urls = objects as? [URL] else { return nil }
                identity = .files(urls)
            }
            pasteboard.clearContents()
            guard pasteboard.writeObjects(objects) else { return nil }
            return ClipboardWrite(changeCount: pasteboard.changeCount, identity: identity)
        }

        func isCurrent(on pasteboard: NSPasteboard) -> Bool {
            guard pasteboard.changeCount == changeCount else { return false }
            switch identity {
            case .marker(let marker):
                guard pasteboard.string(forType: Self.markerType) == marker else { return false }
            case .files(let urls):
                let actual = pasteboard.readObjects(forClasses: [NSURL.self],
                                                    options: [.urlReadingFileURLsOnly: true]) as? [URL]
                guard actual == urls else { return false }
            }
            return pasteboard.changeCount == changeCount
        }
    }

    @MainActor private var noticePanel: NSPanel?

    /// Copy an existing history item or paste it into the target captured at popup open.
    @MainActor
    func paste(_ item: ClipItem, autoPaste: Bool = true, plainText: Bool = false) {
        let target = ActiveAppTracker.shared.pasteTarget
        guard let write = writeToPasteboard(item, plainText: plainText) else {
            showNotice(.copyFailed)
            return
        }
        // The item already exists in history. Suppress this specific write.
        guard write.isCurrent(on: .general) else {
            showNotice(.clipboardChanged)
            return
        }
        ClipboardMonitor.shared.suppressNextChange(changeCount: write.changeCount)
        moveToTopIfNeeded(item)
        deliver(write, target: target, autoPaste: autoPaste, reactivate: true) {
            self.showNotice($0)
        }
    }

    /// Bumps the item to the top of history when the corresponding setting is on.
    @MainActor
    private func moveToTopIfNeeded(_ item: ClipItem) {
        guard ClipboardSettings.shared.moveToTopOnUse, let id = item.id else { return }
        let usedAt = Date()
        ClipboardWriter.queue.async {
            do {
                let repository = ClipboardRepository()
                try repository.bumpLastUsed(id: id, at: usedAt)
                if let updated = try repository.fetchOne(id: id) {
                    ClipboardWriter.publish { ClipboardCache.shared.upsert(updated) }
                }
            } catch {
                Log.paste.error("Failed to bump lastUsedAt for id=\(id): \(error.localizedDescription)")
            }
        }
    }

    /// Snippets deliberately land in history.
    @MainActor
    func pasteText(_ text: String, autoPaste: Bool = true) {
        pasteText(text, target: ActiveAppTracker.shared.pasteTarget, autoPaste: autoPaste, reactivate: true) {
            self.showNotice($0)
        }
    }

    /// Dictation uses the destination recorded at the start of the utterance.
    @MainActor
    func pasteDictation(_ text: String, target: ActiveAppTracker.PasteTarget?, completion: @escaping (Result) -> Void) {
        pasteText(text, target: target, autoPaste: true, reactivate: false, completion: completion)
    }

    @MainActor
    private func pasteText(_ text: String, target: ActiveAppTracker.PasteTarget?, autoPaste: Bool,
                           reactivate: Bool, completion: @escaping (Result) -> Void) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        guard let write = ClipboardWrite.write([item], to: .general) else {
            completion(.copyFailed)
            return
        }
        guard write.isCurrent(on: .general) else {
            completion(.clipboardChanged)
            return
        }
        deliver(write, target: target, autoPaste: autoPaste, reactivate: reactivate, completion: completion)
    }

    @MainActor
    private func deliver(_ write: ClipboardWrite, target: ActiveAppTracker.PasteTarget?, autoPaste: Bool,
                         reactivate: Bool, completion: @escaping (Result) -> Void) {
        guard autoPaste else { completion(.copied); return }
        let finish: (Result) -> Void = { result in
            // Never the content, only where it went and how it ended.
            let app = target?.bundleIdentifier ?? "none"
            Log.paste.info("paste to \(app, privacy: .public): \(String(describing: result), privacy: .public)")
            completion(result)
        }
        guard PermissionsService.shared.hasAccessibilityPermission else { finish(.pasteFailed); return }
        guard let target else { finish(.focusChanged); return }
        if reactivate { target.reactivateIfSafe() }
        // Let the popup relinquish keyboard focus before checking the destination.
        DispatchQueue.main.asyncAfter(deadline: .now() + (reactivate ? 0.08 : 0.04)) {
            self.sendWhenFocused(to: target, write: write,
                                 retryUntil: reactivate ? Date().addingTimeInterval(Self.activationTimeout) : nil,
                                 completion: finish)
        }
    }

    /// How long an app may take to come back to the front after the popup closes.
    private static let activationTimeout: TimeInterval = 0.42

    /// Activation is asynchronous and may take longer than the first delay, so
    /// a popup paste keeps checking for the target until `retryUntil`.
    @MainActor
    private func sendWhenFocused(to target: ActiveAppTracker.PasteTarget, write: ClipboardWrite,
                                 retryUntil: Date?, completion: @escaping (Result) -> Void) {
        if let retryUntil, Date() < retryUntil, !target.isFocused {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                self.sendWhenFocused(to: target, write: write, retryUntil: retryUntil, completion: completion)
            }
            return
        }
        sendCommandV(to: target, write: write, completion: completion)
    }

    private func writeToPasteboard(_ item: ClipItem, plainText: Bool) -> ClipboardWrite? {
        let object = NSPasteboardItem()
        switch item.kind {
        case .text:
            let rtf = plainText ? nil : item.richTextPath.flatMap {
                try? Data(contentsOf: URL(fileURLWithPath: $0))
            }
            let wroteRTF = rtf.map { object.setData($0, forType: .rtf) } ?? false
            let wroteText = item.textContent.map { object.setString($0, forType: .string) } ?? false
            guard wroteRTF || wroteText else { return nil }
        case .image:
            guard let path = item.imagePath, let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  object.setData(data, forType: .png) else { return nil }
            if let tiff = NSImage(data: data)?.tiffRepresentation {
                object.setData(tiff, forType: .tiff)
            }
        case .file:
            let urls = (item.textContent ?? "").split(separator: "\n").map {
                URL(fileURLWithPath: String($0)) as NSURL
            }
            return ClipboardWrite.write(urls, to: .general)
        }
        return ClipboardWrite.write([object], to: .general)
    }

    @MainActor
    private func sendCommandV(to target: ActiveAppTracker.PasteTarget, write: ClipboardWrite,
                              completion: (Result) -> Void) {
        let src = CGEventSource(stateID: .combinedSessionState)
        let vKeyCode = CGKeyCode(kVK_ANSI_V)
        guard let cmdDown = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Command), keyDown: true),
              let vDown = CGEvent(keyboardEventSource: src, virtualKey: vKeyCode, keyDown: true),
              let vUp = CGEvent(keyboardEventSource: src, virtualKey: vKeyCode, keyDown: false),
              let cmdUp = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Command), keyDown: false),
              CGPreflightPostEventAccess() else {
            completion(.pasteFailed)
            return
        }
        cmdDown.flags = .maskCommand
        vDown.flags = .maskCommand
        vUp.flags = .maskCommand

        // Focus first: it may query another process, and the clipboard must be
        // checked last, right before the keys go out.
        let focusMatches = target.isFocused
        guard write.isCurrent(on: .general) else {
            completion(.clipboardChanged)
            return
        }
        if let result = Result.validate(expectedChangeCount: write.changeCount,
                                        actualChangeCount: NSPasteboard.general.changeCount,
                                        focusMatches: focusMatches) {
            completion(result)
            return
        }
        // Through the HID tap, like a real key press, not `postToPid`: the
        // target has just been verified to be in front.
        for event in [cmdDown, vDown, vUp, cmdUp] { event.post(tap: .cghidEventTap) }
        completion(.sent)
    }

    @MainActor
    private func showNotice(_ result: Result) {
        guard let message = result.notice, let screen = NSScreen.main else { return }
        noticePanel?.orderOut(nil)
        let label = NSTextField(labelWithString: message)
        label.alignment = .center
        let size = NSSize(width: label.intrinsicContentSize.width + 32, height: 34)
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2,
                           y: screen.visibleFrame.minY + 40, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        label.frame = NSRect(x: 0, y: 8, width: size.width, height: 18)
        panel.contentView?.addSubview(label)
        noticePanel = panel
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak panel] in
            guard let self, self.noticePanel === panel else { return }
            panel?.orderOut(nil)
            self.noticePanel = nil
        }
    }
}
