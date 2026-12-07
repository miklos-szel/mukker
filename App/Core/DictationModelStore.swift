import CryptoKit
import Foundation

/// Downloads, verifies and deletes the Dictation model files under
/// `AppPaths.modelsDirectory`. A file only lands under its final name after
/// its SHA-256 matched, so "the file exists" means "the file is good".
@MainActor
final class DictationModelStore: ObservableObject {
    static let shared = DictationModelStore()

    enum Phase: Equatable {
        case idle
        /// 0…1 over every file the model still needs.
        case downloading(Double)
        case verifying
        case failed(String)
    }

    /// Per model id; absent means idle.
    @Published private(set) var phases: [String: Phase] = [:]
    /// Bumped whenever a file appears or disappears, so views re-read
    /// `isInstalled` without the store caching the filesystem.
    @Published private(set) var revision = 0

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var observations: [String: NSKeyValueObservation] = [:]
    /// Per-model monotonic generation token so a cancel/delete during
    /// background SHA-256 verification can never resurrect a deleted model or
    /// collide with a restarted download.
    private var generations: [String: Int] = [:]
    private let session = URLSession(configuration: .default)

    nonisolated static func url(for file: DictationModelFile) -> URL {
        AppPaths.modelsDirectory.appendingPathComponent(file.fileName)
    }

    nonisolated static func isPresent(_ file: DictationModelFile) -> Bool {
        FileManager.default.fileExists(atPath: url(for: file).path)
    }

    func isInstalled(_ model: DictationModel) -> Bool {
        _ = revision
        return DictationCatalog.files(for: model).allSatisfy(Self.isPresent)
    }

    func phase(for model: DictationModel) -> Phase { phases[model.id] ?? .idle }

    var isBusy: Bool { phases.values.contains { if case .downloading = $0 { return true }; return $0 == .verifying } }

    /// Bytes still to fetch for `model` (the detector is shared, so it only
    /// counts while missing).
    func remainingBytes(for model: DictationModel) -> Int64 {
        DictationCatalog.files(for: model).filter { !Self.isPresent($0) }.reduce(0) { $0 + $1.byteSize }
    }

    // MARK: - Download

    func download(_ model: DictationModel) {
        guard tasks[model.id] == nil else { return }
        let missing = DictationCatalog.files(for: model).filter { !Self.isPresent($0) }
        guard !missing.isEmpty else { return }
        let total = missing.reduce(0) { $0 + $1.byteSize }
        let gen = (generations[model.id] ?? 0) + 1
        generations[model.id] = gen
        Log.dictation.info("downloading \(model.id, privacy: .public): \(missing.count) file(s), \(total) bytes")
        phases[model.id] = .downloading(0)
        fetch(missing, for: model, generation: gen, done: 0, total: total)
    }

    func cancel(_ model: DictationModel) {
        generations[model.id] = (generations[model.id] ?? 0) + 1
        tasks[model.id]?.cancel()
        tasks[model.id] = nil
        observations[model.id] = nil
        phases[model.id] = nil
    }

    /// Removes the model's own file. The language detector is shared, so it
    /// goes only when no other installed model needs it.
    func delete(_ model: DictationModel) {
        cancel(model)
        var doomed = [model.file]
        let othersNeedDetector = DictationCatalog.models.contains {
            $0.id != model.id && $0.needsLanguageDetector && Self.isPresent($0.file)
        }
        if model.needsLanguageDetector && !othersNeedDetector { doomed.append(DictationCatalog.languageDetector) }
        for file in doomed { try? FileManager.default.removeItem(at: Self.url(for: file)) }
        TranscriptionEngine.shared.unload()
        revision += 1
        Log.dictation.info("deleted \(model.id, privacy: .public)")
    }

    private func fetch(_ files: [DictationModelFile], for model: DictationModel,
                       generation: Int, done: Int64, total: Int64) {
        guard generations[model.id] == generation else { return }
        var remaining = files
        var currentDone = done
        // Skip any file (such as the shared language detector) that another
        // concurrent download already installed.
        while let head = remaining.first, Self.isPresent(head) {
            currentDone += head.byteSize
            remaining.removeFirst()
        }
        guard let file = remaining.first else {
            tasks[model.id] = nil
            observations[model.id] = nil
            phases[model.id] = nil
            revision += 1
            Log.dictation.info("\(model.id, privacy: .public) ready")
            return
        }
        let attemptID = UUID().uuidString
        let nextRemaining = Array(remaining.dropFirst())
        let doneAfter = currentDone + file.byteSize
        let task = session.downloadTask(with: file.downloadURL) { [weak self] temp, response, error in
            // The temporary file is deleted when this handler returns, so move
            // it aside synchronously to a unique per-attempt path before hopping.
            var staged: URL?
            if let temp, error == nil {
                let target = AppPaths.modelsDirectory.appendingPathComponent("\(file.fileName).\(attemptID).partial")
                try? FileManager.default.removeItem(at: target)
                if (try? FileManager.default.moveItem(at: temp, to: target)) != nil { staged = target }
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let failure: String? = {
                if let error = error as? URLError, error.code == .cancelled { return "" }
                if let error { return error.localizedDescription }
                if !(200..<300).contains(status) { return "The server answered \(status)." }
                if staged == nil { return "The download couldn't be saved." }
                return nil
            }()
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    self?.finished(file, staged: staged, failure: failure, remaining: nextRemaining,
                                   for: model, generation: generation, done: doneAfter, total: total)
                }
            }
        }
        // Throttle progress updates (≥0.5% or ≥100 ms) so KVO doesn't flood SwiftUI.
        var lastFraction = -1.0
        var lastUpdate = 0.0
        observations[model.id] = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = min((Double(currentDone) + progress.fractionCompleted * Double(file.byteSize)) / Double(max(total, 1)), 1)
            let now = ProcessInfo.processInfo.systemUptime
            guard fraction == 1 || abs(fraction - lastFraction) >= 0.005 || (now - lastUpdate) >= 0.1 else { return }
            lastFraction = fraction
            lastUpdate = now
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    guard let self, self.generations[model.id] == generation,
                          case .downloading = self.phases[model.id] else { return }
                    self.phases[model.id] = .downloading(fraction)
                }
            }
        }
        tasks[model.id] = task
        task.resume()
    }

    private func finished(_ file: DictationModelFile, staged: URL?, failure: String?,
                          remaining: [DictationModelFile], for model: DictationModel,
                          generation: Int, done: Int64, total: Int64) {
        guard generations[model.id] == generation, tasks[model.id] != nil else {
            // Cancelled or restarted meanwhile.
            if let staged { try? FileManager.default.removeItem(at: staged) }
            return
        }
        if let failure {
            if let staged { try? FileManager.default.removeItem(at: staged) }
            tasks[model.id] = nil
            observations[model.id] = nil
            phases[model.id] = failure.isEmpty ? nil : .failed(failure)
            Log.dictation.error("download of \(file.fileName, privacy: .public) failed: \(failure, privacy: .public)")
            return
        }
        guard let staged else { return }
        phases[model.id] = .verifying
        let expected = file.sha256
        DispatchQueue.global(qos: .utility).async {
            let actual = Self.sha256(of: staged)
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    guard self.generations[model.id] == generation, self.tasks[model.id] != nil else {
                        try? FileManager.default.removeItem(at: staged)
                        return
                    }
                    guard actual == expected else {
                        try? FileManager.default.removeItem(at: staged)
                        self.tasks[model.id] = nil
                        self.observations[model.id] = nil
                        self.phases[model.id] = .failed("The downloaded file didn't match its checksum.")
                        Log.dictation.error("\(file.fileName, privacy: .public) failed verification")
                        return
                    }
                    // Same-volume rename on main after verifying generation so a
                    // concurrent cancel/delete can never race with installation.
                    let final = Self.url(for: file)
                    var moveError: String?
                    if !FileManager.default.fileExists(atPath: final.path) {
                        do {
                            try FileManager.default.moveItem(at: staged, to: final)
                            try? FileManager.default.setAttributes([.posixPermissions: AppPaths.privateFilePermissions],
                                                                   ofItemAtPath: final.path)
                        } catch {
                            moveError = error.localizedDescription
                            try? FileManager.default.removeItem(at: staged)
                        }
                    } else {
                        try? FileManager.default.removeItem(at: staged)
                    }
                    if let moveError {
                        self.tasks[model.id] = nil
                        self.observations[model.id] = nil
                        self.phases[model.id] = .failed(moveError)
                        Log.dictation.error("\(file.fileName, privacy: .public) install failed: \(moveError, privacy: .public)")
                        return
                    }
                    self.phases[model.id] = .downloading(Double(done) / Double(max(total, 1)))
                    self.fetch(remaining, for: model, generation: generation, done: done, total: total)
                }
            }
        }
    }

    /// Streams the file through SHA-256 in 4 MB chunks (the files are up to ~900 MB).
    nonisolated static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = autoreleasepool { try? handle.read(upToCount: 4 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
