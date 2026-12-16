import Combine
import SwiftUI

/// The History sections of the Clipboard pane: what is kept and for how long,
/// the item limit, ordering and search highlighting, and clearing.
struct HistorySubpane: View {
    @ObservedObject private var settings = ClipboardSettings.shared
    @State private var showClearConfirm = false
    @State private var clearError: String?
    @State private var clearing = false
    @State private var usage: String?
    @State private var unpinnedCount = 0
    @State private var usageRequest = UUID()

    static let maxItemsRange = 50...10_000

    var body: some View {
        Section {
            RetentionRow(title: "Keep plain text",
                         isOn: $settings.keepText,
                         period: $settings.textRetention)
            RetentionRow(title: "Keep images",
                         isOn: $settings.keepImages,
                         period: $settings.imageRetention)
            RetentionRow(title: "Keep file lists",
                         isOn: $settings.keepFiles,
                         period: $settings.fileRetention)
            LabeledContent("Keep up to") {
                HStack(spacing: 6) {
                    TextField("", value: maxItems, format: .number)
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Maximum history items")
                    Text("items").foregroundStyle(.secondary)
                    Stepper("", value: maxItems, in: Self.maxItemsRange, step: 50)
                        .labelsHidden()
                        .accessibilityLabel("Maximum history items")
                }
            }
        } header: {
            Text("History")
        } footer: {
            SettingsFootnote("Each kind is kept for the period shown; with all three off, "
                             + "nothing new is recorded and the popup still shows your snippets. "
                             + "Older unpinned items beyond the item limit are removed.")
        }

        Section {
            Toggle(isOn: $settings.moveToTopOnUse) {
                Text("Move items to top of clipboard history when used")
                Text("Pasting an item from the popup, or copying the same thing again, "
                     + "moves it to the top instead of leaving it where it was.")
            }
            Toggle(isOn: $settings.highlightSearchMatches) {
                Text("Highlight search matches in preview")
                Text("Highlights the text you're searching for inside the history preview.")
            }
            LabeledContent("History size", value: usage ?? "Calculating…")
                .help("Text, file lists, images and formatting. Excludes archived files and database overhead.")
                .onAppear(perform: refreshUsage)
                .onReceive(ClipboardCache.shared.objectWillChange.debounce(for: .seconds(1), scheduler: RunLoop.main)) {
                    refreshUsage()
                }
            if unpinnedCount > settings.maxHistoryItems {
                Text("History exceeds the item limit. If cleanup does not finish, check the archive folder and available space.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(clearing ? "Clearing…" : "Clear History…", role: .destructive) {
                showClearConfirm = true
            }
            .disabled(clearing)
            .confirmationDialog("Clear clipboard history?",
                                isPresented: $showClearConfirm) {
                if settings.foreverHistoryEnabled {
                    Button("Archive Text and Clear", role: .destructive) { clearHistory(archive: true) }
                }
                Button(settings.foreverHistoryEnabled ? "Clear Without Archiving" : "Clear Unpinned Items",
                       role: .destructive) { clearHistory(archive: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(settings.foreverHistoryEnabled
                     ? "Remove all unpinned items? Archiving saves plain text files in \(settings.foreverHistoryDirectory). Pinned items and existing archives stay."
                     : "Remove all unpinned items? Pinned items and existing archives stay.")
            }
            .alert("Couldn't clear the history",
                   isPresented: Binding(get: { clearError != nil },
                                        set: { if !$0 { clearError = nil } }),
                   actions: { Button("OK") { clearError = nil } },
                   message: { Text(clearError ?? "") })
        }
    }

    /// The item limit, clamped to the stepper's range whichever control set it.
    private var maxItems: Binding<Int> {
        Binding(
            get: { settings.maxHistoryItems },
            set: { newValue in
                let clamped = min(max(newValue, Self.maxItemsRange.lowerBound),
                                  Self.maxItemsRange.upperBound)
                if clamped != settings.maxHistoryItems { settings.maxHistoryItems = clamped }
            })
    }

    private func refreshUsage() {
        let request = UUID()
        usageRequest = request
        DispatchQueue.global(qos: .utility).async {
            let info = try? ClipboardRepository().usage()
            ClipboardWriter.publish {
                guard usageRequest == request else { return }
                unpinnedCount = info?.unpinned ?? 0
                if let info {
                    let size = ByteCountFormatter.string(fromByteCount: info.bytes, countStyle: .file)
                    usage = "\(info.count.formatted()) \(info.count == 1 ? "item" : "items") · \(size)"
                } else {
                    usage = "Unavailable"
                }
            }
        }
    }

    private func clearHistory(archive: Bool) {
        clearing = true
        // A pending eligible copy belongs to this clear. Queue its write first
        // so an archive failure leaves it in history along with the other rows.
        ClipboardMonitor.shared.pollNow()
        let directory = archive ? settings.foreverHistoryDirectory : nil
        ClipboardWriter.queue.async {
            do {
                try ClipboardRepository().clearHistory { item in
                    if let directory { try ForeverHistoryArchive.write(item, directory: directory) }
                }
                ClipboardWriter.publish {
                    ClipboardCache.shared.loadAll()
                    refreshUsage()
                    clearing = false
                }
            } catch {
                ClipboardWriter.publish {
                    clearError = error.localizedDescription
                    clearing = false
                }
            }
        }
    }
}
