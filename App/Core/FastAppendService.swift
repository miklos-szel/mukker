import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

/// Detects a double-tap of ⌘C and appends the freshly-copied text onto the
/// previously-captured text item (the "Fast append selected text" feature).
@MainActor
final class FastAppendService {
    static let shared = FastAppendService()

    private let repository: ClipboardRepository
    private var monitor: Any?
    private var cancellable: AnyCancellable?
    private var lastCmdCAt: TimeInterval = 0
    private let doubleTapWindow: TimeInterval = 0.5

    init(repository: ClipboardRepository = ClipboardRepository()) {
        self.repository = repository
    }

    func start() {
        syncMonitor()
        guard cancellable == nil else { return }
        // Only hold the global keyDown monitor while fast-append is enabled so
        // Mukker doesn't wake on every system-wide keystroke when it's off.
        cancellable = ClipboardSettings.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncMonitor() }
    }

    /// Re-evaluates whether the global ⌘C monitor should be installed (also
    /// useful after Accessibility is granted post-launch).
    func syncMonitor() {
        if ClipboardSettings.shared.fastAppendEnabled {
            installMonitorIfNeeded()
        } else {
            removeMonitor()
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        // Global key-down monitor — observes ⌘C in other apps. Requires the
        // Accessibility permission we already need for pasting.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handle(event)
            }
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        lastCmdCAt = 0
    }

    private func handle(_ event: NSEvent) {
        guard ClipboardSettings.shared.fastAppendEnabled else { return }
        guard !event.isARepeat else { return }
        // Require plain ⌘C (not ⌘⇧C, ⌘⌥C, ⌘⌃C).
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods == .command else { return }
        guard event.keyCode == UInt16(kVK_ANSI_C) else { return }

        let now = ProcessInfo.processInfo.systemUptime
        if now - lastCmdCAt < doubleTapWindow {
            lastCmdCAt = 0
            // Let the OS finish the second copy before we read the pasteboard.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.performAppend()
            }
        } else {
            lastCmdCAt = now
        }
    }

    private func performAppend() {
        let settings = ClipboardSettings.shared
        // Same rules as ordinary capture: text history on, not from an ignored
        // app, not a concealed/password-manager copy.
        guard settings.keepText else { return }
        // Poll immediately so we never race against the 200–300 ms poll timer.
        let count = NSPasteboard.general.changeCount
        ClipboardMonitor.shared.pollNow()
        // The worker publishes the second copy before this callback. A new
        // clipboard generation in the meantime invalidates the append.
        ClipboardWriter.queue.async { [weak self] in
            ClipboardWriter.publish { [weak self] in self?.finishAppend(changeCount: count) }
        }
    }

    private func finishAppend(changeCount: Int) {
        let settings = ClipboardSettings.shared
        let pb = NSPasteboard.general
        guard settings.fastAppendEnabled, settings.keepText, pb.changeCount == changeCount else { return }
        let sourceApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard ClipboardMonitor.shared.shouldRecord(pb, sourceApp: sourceApp, settings: settings) else { return }
        guard let current = pb.string(forType: .string), !current.isEmpty else { return }

        // The most-recent text item should be the just-copied `current`; we append
        // it onto the one before it (the "previously copied" text). Ordered by
        // recency alone — the cache sorts pinned items first, which would make an
        // old pinned item look like "the latest copy".
        let textItems = ClipboardCache.shared.items
            .filter { $0.kind == .text }
            .sorted { $0.effectiveTimestamp > $1.effectiveTimestamp }
        guard textItems.count >= 2 else { return }
        // If the monitor hasn't recorded this copy (over the size limit, …)
        // the items are not what we think they are — merging would glue
        // the copy onto an unrelated entry.
        let fragment = textItems[0]
        guard fragment.contentHash == ContentHash.sha256Hex(current) else {
            Log.clipboard.debug("Fast append skipped: latest history item is not the copied text")
            return
        }
        let target = textItems[1]
        guard let targetId = target.id else { return }

        guard let previousText = ClipboardCache.shared.fullText(for: target) else { return }
        let merged = Self.merge(previous: previousText, current: current, separator: settings.appendSeparator)

        if let limit = settings.maxClipSize.characterLimit, merged.count > limit { return }
        guard Self.applyMerge(target: target,
                              fragment: fragment,
                              merged: merged,
                              repository: repository,
                              cache: ClipboardCache.shared) else { return }

        if settings.fastAppendBackToPasteboard {
            pb.clearContents()
            pb.setString(merged, forType: .string)
            // Don't let the monitor capture our own write as a new item.
            ClipboardMonitor.shared.suppressNextChange()
        }

        if settings.playAppendSound {
            NSSound(named: NSSound.Name("Purr"))?.play()
        }
        Log.clipboard.info("Fast-appended onto item id=\(targetId)")
    }

    /// Commits a fast-append merge into `repository` and `cache`, preserving the
    /// one-row-per-contentHash invariant and removing the transient unpinned
    /// second-copy `fragment`. Extracted for testability.
    @discardableResult
    static func applyMerge(target: ClipItem,
                           fragment: ClipItem,
                           merged: String,
                           repository: ClipboardRepository,
                           cache: ClipboardCache) -> Bool {
        guard let targetId = target.id else { return false }
        let newHash = ContentHash.sha256Hex(merged)
        do {
            if let existing = try repository.fetchOne(contentHash: newHash),
               let existingId = existing.id, existingId != targetId {
                try repository.bumpLastUsed(id: existingId)
                if let refreshed = try repository.fetchOne(id: existingId) {
                    cache.upsert(refreshed)
                }
            } else {
                try repository.updateTextContent(id: targetId, newContent: merged, newHash: newHash)
                if let refreshed = try repository.fetchOne(id: targetId) {
                    cache.update(refreshed)
                }
            }
            // Drop the unmerged transient fragment so only the merged item stays.
            if let fragmentId = fragment.id, fragmentId != targetId, !fragment.pinned {
                try repository.delete(id: fragmentId)
                cache.remove(id: fragmentId)
            }
            return true
        } catch {
            Log.clipboard.error("Fast append failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Pure merge of previously-copied text + just-copied text with a separator.
    /// Extracted for testability.
    nonisolated static func merge(previous: String, current: String, separator: AppendSeparator) -> String {
        previous + separator.literal + current
    }
}
