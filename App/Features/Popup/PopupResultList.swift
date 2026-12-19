import AppKit
import SwiftUI

/// Single-column unified list with the popup's theming.
/// Renders two sections (Snippets, Clipboard History) with headers when both populated.
/// Auto-scrolls the selected row into view when selection changes via arrows.
struct PopupResultList: View {
    @EnvironmentObject var vm: PopupViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !vm.snippetResults.isEmpty {
                        PopupSectionHeader(title: vm.snippetSectionHeader)
                        ForEach(vm.snippetResults) { result in
                            row(for: result)
                        }
                    }
                    if !vm.clipResults.isEmpty {
                        PopupSectionHeader(title: "Clipboard History")
                        ForEach(vm.clipResults) { result in
                            row(for: result)
                                .onAppear { vm.onClipRowAppear(result) }
                        }
                    }
                    if !vm.results.isEmpty, vm.clipLoadFailed {
                        historyError
                    }
                }
                .padding(.bottom, 6)
            }
            .background(PopupPalette.list)
            .overlay {
                if vm.results.isEmpty {
                    if vm.clipLoadFailed {
                        historyError
                    } else if vm.isLoadingClips {
                        ProgressView(vm.query.isEmpty ? "Loading history…" : "Searching…")
                            .controlSize(.small)
                    } else {
                        emptyState
                    }
                }
            }
            .onChange(of: vm.scrollTick) { _, _ in
                guard let id = vm.selectedId else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.08)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
        // New identity per popup open → the ScrollView is recreated at offset 0,
        // so it appears already scrolled to the top (first row) with no animation.
        .id(vm.showGeneration)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            if vm.query.isEmpty {
                Text("Clipboard history is empty").fontWeight(.semibold)
                Text("Copy text, an image, or a file to see it here.")
                    .foregroundStyle(PopupPalette.secondaryText)
            } else {
                Text("No matches").fontWeight(.semibold)
                Text("Try different search terms.")
                    .foregroundStyle(PopupPalette.secondaryText)
            }
        }
        .font(.callout)
        .foregroundStyle(PopupPalette.primaryText)
        .multilineTextAlignment(.center)
        .padding(12)
        .accessibilityElement(children: .combine)
    }

    private var historyError: some View {
        VStack(spacing: 6) {
            Text("Couldn’t load clipboard history.")
            Button("Try Again", action: vm.retryClipPage)
                .buttonStyle(.borderless)
                .foregroundStyle(PopupPalette.accent)
        }
        .font(.callout)
        .foregroundStyle(PopupPalette.primaryText)
        .padding(12)
    }

    private func row(for result: PopupResult) -> some View {
        PopupRow(
            result: result,
            isSelected: vm.selectedId == result.id,
            onTap: { vm.select(result) },
            onActivate: { vm.activate(result) }
        )
        .id(result.id)
    }
}

struct PopupSectionHeader: View {
    let title: String

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PopupPalette.secondaryText)
                .accessibilityAddTraits(.isHeader)
                .tracking(0.8)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 7)
        .padding(.bottom, 3)
    }
}

struct PopupRow: View {
    let result: PopupResult
    let isSelected: Bool
    let onTap: () -> Void
    let onActivate: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 9) {
            leadingIcon
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 13, weight: titleWeight))
                    .foregroundStyle(isSelected ? Color.white : PopupPalette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let secondary = secondaryText {
                    Text(secondary)
                        .font(.system(size: 10, design: secondaryMonospaced ? .monospaced : .default))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : PopupPalette.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                if isSelected {
                    LinearGradient(
                        colors: [PopupTheme.rowSelected, PopupTheme.rowSelectedBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else if isHovered {
                    PopupTheme.rowHover
                }
            }
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        // A count-1 tap gesture after a count-2 one makes SwiftUI wait out the
        // double-click interval before selecting. Selecting simultaneously
        // instead makes a single click instant; a double click selects (again,
        // a no-op) and activates exactly once via the count-2 gesture.
        .onTapGesture(count: 2) { onActivate() }
        .simultaneousGesture(TapGesture().onEnded { onTap() })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onActivate)
    }

    private var titleWeight: Font.Weight {
        switch result {
        case .collection: return .semibold
        case .snippet: return .semibold
        case .clip: return .medium
        }
    }

    private var title: String {
        switch result {
        case .collection(let c): return c.name
        case .snippet(let s):    return s.name
        case .clip(let k):       return k.displayPreview
        }
    }

    private var secondaryText: String? {
        switch result {
        case .collection: return nil
        case .snippet(let s): return s.keyword?.isEmpty == false ? s.keyword : nil
        case .clip(let k): return AppIconCache.shared.appName(forBundleID: k.sourceApp)
        }
    }

    private var secondaryMonospaced: Bool {
        if case .snippet = result { return true }
        return false
    }

    @ViewBuilder
    private var leadingIcon: some View {
        switch result {
        case .collection:
            Image(systemName: "star.fill")
                .resizable()
                .scaledToFit()
                .padding(2)
                .foregroundStyle(isSelected ? Color.white : PopupPalette.star)
        case .snippet:
            Image(systemName: "star.fill")
                .resizable()
                .scaledToFit()
                .padding(4)
                .foregroundStyle(isSelected ? Color.white : PopupPalette.star)
        case .clip(let item):
            switch item.kind {
            case .text:
                appIcon(for: item.sourceApp, fallback: "doc.text")
            case .image:
                if let path = item.imagePath,
                   let img = ClipThumbnailCache.shared.thumbnail(forPath: path) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 20, height: 20)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                } else {
                    appIcon(for: item.sourceApp, fallback: "photo")
                }
            case .file:
                Image(systemName: "doc.on.doc")
                    .resizable()
                    .scaledToFit()
                    .padding(4)
                    .foregroundStyle(isSelected ? Color.white : PopupPalette.secondaryText)
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch result {
        case .collection:
            Image(systemName: "arrow.turn.down.right")
                .foregroundStyle(isSelected ? Color.white : PopupPalette.secondaryText)
                .font(.system(size: 11))
                .accessibilityHidden(true)
        case .snippet:
            EmptyView()
        case .clip(let k):
            if k.pinned {
                Image(systemName: "pin.fill")
                    .foregroundStyle(isSelected ? Color.white : PopupPalette.accent)
                    .font(.system(size: 10))
                    .accessibilityLabel("Pinned")
            }
        }
    }

    @ViewBuilder
    private func appIcon(for bundleID: String?, fallback symbol: String) -> some View {
        if let bundleID, !bundleID.isEmpty {
            Image(nsImage: AppIconCache.shared.icon(forBundleID: bundleID))
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .padding(4)
                .foregroundStyle(isSelected ? Color.white : PopupPalette.secondaryText)
        }
    }
}
