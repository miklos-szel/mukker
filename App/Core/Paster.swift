import AppKit
import Carbon.HIToolbox
import Foundation

/// Writes an item to the system pasteboard and simulates Cmd+V into the previously active app.
final class Paster {
    static let shared = Paster()

    /// Paste a clip item. Falls back to copy-only if Accessibility is not trusted.
    /// Pass `plainText: true` (⌘⇧V) to strip formatting while still suppressing
    /// re-capture and honouring `moveToTopOnUse`.
    @MainActor
    func paste(_ item: ClipItem, autoPaste: Bool = true, plainText: Bool = false) {
        guard writeToPasteboard(item, plainText: plainText) else {
            Log.paste.notice("Skipping paste; item payload is unavailable")
            return
        }
        // The item is already in history; don't let the monitor's next poll record
        // our own write as a fresh copy. Must come *after* the write: it snapshots the
        // pasteboard's current change count, and on the main thread no poll can run
        // in between. `moveToTopIfNeeded` does the bump the monitor would have done.
        // Snippet pastes (`pasteText`) deliberately still land in history.
        ClipboardMonitor.shared.suppressNextChange()
        moveToTopIfNeeded(item)
        guard autoPaste else { return }
        guard PermissionsService.shared.hasAccessibilityPermission else {
            Log.paste.notice("Skipping auto-paste; accessibility not trusted")
            return
        }
        reactivateAndSendCommandV()
    }

    /// Bumps the item to the top of history when the corresponding setting is on.
    @MainActor
    private func moveToTopIfNeeded(_ item: ClipItem) {
        guard ClipboardSettings.shared.moveToTopOnUse, let id = item.id else { return }
        do {
            try ClipboardRepository().bumpLastUsed(id: id)
            ClipboardCache.shared.bumpLastUsed(id: id)
        } catch {
            Log.paste.error("Failed to bump lastUsedAt for id=\(id): \(error.localizedDescription)")
        }
    }

    /// Paste a snippet or dictated text. Set `reactivate: false` when the user
    /// is already focused in the target app (e.g. dictation overlay never took focus).
    @MainActor
    func pasteText(_ text: String, autoPaste: Bool = true, reactivate: Bool = true) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard autoPaste else { return }
        guard PermissionsService.shared.hasAccessibilityPermission else { return }
        if reactivate {
            reactivateAndSendCommandV()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                self.sendCommandV()
            }
        }
    }

    /// Brings the previously active app back and sends it ⌘V.
    @MainActor
    private func reactivateAndSendCommandV() {
        ActiveAppTracker.shared.reactivate()
        // Give the app a moment to come forward before sending keystrokes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            self.sendCommandV()
        }
    }

    @discardableResult
    private func writeToPasteboard(_ item: ClipItem, plainText: Bool) -> Bool {
        let pb = NSPasteboard.general
        switch item.kind {
        case .text:
            let rtfData: Data? = plainText ? nil : item.richTextPath.flatMap {
                try? Data(contentsOf: URL(fileURLWithPath: $0))
            }
            guard rtfData != nil || item.textContent != nil else { return false }
            pb.clearContents()
            // Rich items write RTF (for formatting-aware apps) plus a plain fallback.
            if let rtf = rtfData {
                pb.setData(rtf, forType: .rtf)
            }
            if let txt = item.textContent {
                pb.setString(txt, forType: .string)
            }
            return true
        case .image:
            guard let path = item.imagePath,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return false }
            pb.clearContents()
            pb.setData(data, forType: .png)
            if let image = NSImage(data: data),
               let tiff = image.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
            return true
        case .file:
            guard let joined = item.textContent else { return false }
            let urls = joined
                .split(separator: "\n")
                .map { URL(fileURLWithPath: String($0)) as NSURL }
            guard !urls.isEmpty else { return false }
            pb.clearContents()
            pb.writeObjects(urls)
            return true
        }
    }

    private func sendCommandV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let vKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_V)

        guard let cmdDown = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Command), keyDown: true),
              let vDown = CGEvent(keyboardEventSource: src, virtualKey: vKeyCode, keyDown: true),
              let vUp = CGEvent(keyboardEventSource: src, virtualKey: vKeyCode, keyDown: false),
              let cmdUp = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Command), keyDown: false)
        else {
            Log.paste.error("Failed to create CGEvents for paste")
            return
        }
        cmdDown.flags = .maskCommand
        vDown.flags = .maskCommand
        vUp.flags = .maskCommand

        let tap: CGEventTapLocation = .cghidEventTap
        cmdDown.post(tap: tap)
        vDown.post(tap: tap)
        vUp.post(tap: tap)
        cmdUp.post(tap: tap)
    }
}
