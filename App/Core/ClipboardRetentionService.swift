import AppKit
import Combine
import Foundation

/// Periodically purges clipboard items older than the per-kind retention window.
@MainActor
final class ClipboardRetentionService {
    static let shared = ClipboardRetentionService()

    private let repository: ClipboardRepository
    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    init(repository: ClipboardRepository = ClipboardRepository()) {
        self.repository = repository
    }

    func start() {
        timer?.invalidate()
        cancellables.removeAll()
        sweepNow()
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweepNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // Run-loop timers pause during sleep, so sweep immediately on wake.
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sweepNow() }
            .store(in: &cancellables)

        // Re-sweep when a retention-relevant setting changes — not on every
        // settings write (dragging the popup-size slider used to sweep too).
        // `objectWillChange` fires before the write, so the snapshot is taken
        // after delivery on the run loop, when the new value is readable.
        let settings = ClipboardSettings.shared
        var last = RetentionSnapshot(settings)
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .compactMap { _ -> Void? in
                // Delivered on the main run loop.
                let current = MainActor.assumeIsolated { RetentionSnapshot(settings) }
                guard current != last else { return nil }
                last = current
                return ()
            }
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sweepNow() }
            .store(in: &cancellables)
    }

    /// The settings a sweep depends on (plus the per-kind keep toggles).
    struct RetentionSnapshot: Equatable {
        let textRetention: RetentionPeriod
        let imageRetention: RetentionPeriod
        let fileRetention: RetentionPeriod
        let maxHistoryItems: Int
        let keepText: Bool
        let keepImages: Bool
        let keepFiles: Bool

        @MainActor
        init(_ settings: ClipboardSettings) {
            textRetention = settings.textRetention
            imageRetention = settings.imageRetention
            fileRetention = settings.fileRetention
            maxHistoryItems = settings.maxHistoryItems
            keepText = settings.keepText
            keepImages = settings.keepImages
            keepFiles = settings.keepFiles
        }
    }

    func sweepNow() {
        let settings = ClipboardSettings.shared
        let now = Date()
        let policy = ClipboardWriter.Policy(settings)
        let cutoffs = ClipKind.allCases.compactMap { kind -> (ClipKind, Date)? in
            settings.retention(for: kind).seconds.map { (kind, now.addingTimeInterval(-$0)) }
        }
        ClipboardWriter.queue.async { [repository] in
            var didDelete = false
            for (kind, cutoff) in cutoffs {
                do {
                    let removed = try repository.purgeOlderThan(kind: kind, cutoff: cutoff, archive: policy.archive)
                    if !removed.isEmpty { didDelete = true }
                } catch {
                    Log.clipboard.error("Retention failed for \(kind.rawValue): \(error.localizedDescription)")
                }
            }
            do {
                if try !policy.trim(repository).isEmpty { didDelete = true }
            } catch {
                Log.clipboard.error("History trim failed: \(error.localizedDescription)")
            }
            if didDelete {
                ClipboardWriter.publish { ClipboardCache.shared.loadAll() }
            }
        }
    }
}
