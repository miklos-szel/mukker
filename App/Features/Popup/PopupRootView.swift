import AppKit
import SwiftUI

struct PopupRootView: View {
    @EnvironmentObject var vm: PopupViewModel
    @ObservedObject private var settings = ClipboardSettings.shared

    var body: some View {
        let bezelInset = settings.popupBezelEnabled ? max(0, settings.popupBezelWidth) : 0
        GeometryReader { geo in
            VStack(spacing: 0) {
                PopupHeader()
                if let col = vm.currentCollection {
                    PopupBreadcrumb(collection: col)
                }
                Rectangle()
                    .fill(PopupTheme.divider)
                    .frame(height: 1)
                HStack(spacing: 0) {
                    PopupResultList()
                        .frame(width: geo.size.width * PopupWindowController.listWidthFraction)
                    Rectangle()
                        .fill(PopupTheme.divider)
                        .frame(width: 1)
                    PreviewPane()
                        .frame(maxWidth: .infinity)
                }
                Rectangle()
                    .fill(PopupTheme.divider)
                    .frame(height: 1)
                PopupShortcutFooter(autoPaste: settings.autoPasteEnabled)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(bezelInset)
        .background(PopupPalette.panel)
        .clipShape(.rect(cornerRadius: 10))
        .overlay {
            if settings.popupBezelEnabled, settings.popupBezelWidth > 0 {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(settings.popupBezelColor, lineWidth: settings.popupBezelWidth)
            }
        }
    }
}

struct PopupHeader: View {
    @EnvironmentObject var vm: PopupViewModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16))
                .foregroundStyle(PopupPalette.secondaryText)
                .accessibilityHidden(true)
            PopupSearchField(
                text: $vm.query,
                placeholder: "Search",
                onMoveUp: { vm.moveSelection(by: -1) },
                onMoveDown: { vm.moveSelection(by: 1) },
                onSubmit: vm.submit,
                onCancel: vm.cancel,
                onBackspaceAtStart: vm.drillOutIfEmpty,
                onMoveLeft: vm.drillOutIfEmpty,
                onMoveRight: vm.drillInIfCollection
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(height: 48)
        .background(PopupPalette.search)
    }
}

struct PopupBreadcrumb: View {
    @EnvironmentObject var vm: PopupViewModel
    let collection: SnippetCollection

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { _ = vm.exitCollection() }) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("All")
                }
                .foregroundStyle(PopupPalette.accent)
            }
            .buttonStyle(.plain)

            Text("›")
                .foregroundStyle(PopupPalette.secondaryText)
            Text(collection.name)
                .fontWeight(.semibold)
                .foregroundStyle(PopupPalette.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(PopupTheme.breadcrumbBackground)
    }
}

private struct PopupShortcutFooter: View {
    @EnvironmentObject var vm: PopupViewModel
    let autoPaste: Bool

    private var returnAction: String {
        if case .collection = vm.selectedResult { return "Open" }
        return autoPaste ? "Paste" : "Copy"
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                hint("↑↓", "Select", spokenKey: "Up and Down Arrow")
                hint("↩", returnAction, spokenKey: "Return")
                hint("⌘C", "Copy", spokenKey: "Command C")
                hint("⌘⇧V", "Plain text", spokenKey: "Command Shift V")
                hint("Esc", "Close", spokenKey: "Escape")
            }
            .fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 8) {
                hint("↩", returnAction, spokenKey: "Return")
                hint("⌘C", "Copy", spokenKey: "Command C")
                hint("Esc", "Close", spokenKey: "Escape")
            }
        }
        .font(.caption)
        .foregroundStyle(PopupPalette.secondaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }

    private func hint(_ key: String, _ action: String, spokenKey: String) -> some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
            Text(action)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(spokenKey), \(action)")
    }
}
