import AppKit
import SwiftUI

/// A light/grey transparency checkerboard rendered once into a tiny tile and
/// repeated via `ImagePaint`, avoiding thousands of `Path` rects on resize.
private struct Checkerboard: View {
    private static let tile: Image = {
        let s: CGFloat = 8
        let size = NSSize(width: s * 2, height: s * 2)
        let ns = NSImage(size: size, flipped: false) { _ in
            NSColor.white.setFill()
            NSRect(origin: .zero, size: size).fill()
            NSColor(white: 0.85, alpha: 1).setFill()
            NSRect(x: s, y: 0, width: s, height: s).fill()
            NSRect(x: 0, y: s, width: s, height: s).fill()
            return true
        }
        return Image(nsImage: ns)
    }()

    var body: some View {
        Rectangle()
            .fill(ImagePaint(image: Self.tile, scale: 1))
    }
}

/// Root editor UI: a toolbar across the top and a zoomable canvas below.
struct EditorView: View {
    @ObservedObject var viewModel: EditorViewModel
    @FocusState private var canvasFocused: Bool
    @State private var panStart: CGSize?
    /// True while a hand-tool drag is in flight, so the cursor can close its hand.
    @State private var isPanning = false

    var body: some View {
        VStack(spacing: 0) {
            EditorToolbar(viewModel: viewModel)
            Divider()
            canvas
        }
        .background(WheelZoomCatcher { deltaY in
            let factor: CGFloat = deltaY > 0 ? 1.1 : 1 / 1.1
            viewModel.zoom = min(8, max(0.1, viewModel.zoom * factor))
            viewModel.hasUserZoomed = true
        })
        .overlay(alignment: .bottom) { statusHUD }
        .animation(.easeInOut(duration: 0.2), value: viewModel.statusMessage)
        // Min width keeps the whole toolbar visible even when resized down (the
        // window also enforces it via `contentMinSize`).
        .frame(minWidth: EditorMetrics.minWindowWidth, minHeight: EditorMetrics.minWindowHeight)
        .background(Color(nsColor: .windowBackgroundColor))
        // Key handling lives at the root so it catches shortcuts regardless of which
        // child holds focus (a focused TextField still consumes its own typing, so
        // editing text isn't hijacked). Initial focus goes here, not a toolbar
        // button, so there's no stray focus ring. Active tool = filled highlight.
        .focusable()
        .focused($canvasFocused)
        .focusEffectDisabled()
        .defaultFocus($canvasFocused, true)
        .onAppear { canvasFocused = true }
        .onChange(of: viewModel.editingTextID) { _, newValue in
            // Hand focus to the inline text field while editing; take it back after.
            canvasFocused = (newValue == nil)
        }
        .onDeleteCommand { viewModel.deleteSelected() }
        .onKeyPress(action: handleKey)
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let zoom = viewModel.zoom
            // `layout` (committed annotations only) drives the matte/gesture/scroll
            // geometry so it's stable during a drag; `draw` (draft-inclusive) drives
            // FlatCanvas so the in-progress shape renders unclipped.
            let layout = viewModel.layoutBounds
            let draw = viewModel.contentBounds
            let work = workspace(around: layout, viewport: proxy.size, zoom: zoom)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    // The single, unscaled checkerboard backdrop (below) shows
                    // through the transparent surround; the white content region
                    // (FlatCanvas) shows exactly what will export.
                    FlatCanvas(baseImage: viewModel.baseImage,
                               baseNSImage: viewModel.baseNSImage,
                               imageSize: viewModel.logicalSize,
                               contentBounds: draw,
                               imageOrigin: viewModel.imageOrigin,
                               annotations: viewModel.displayAnnotations)
                        .offset(x: draw.minX - work.minX, y: draw.minY - work.minY)
                    // The hand tool's pan is handled inside ToolGestureHandler (which
                    // reliably receives canvas drags); it reports translation here and
                    // we apply it as a visual-only offset.
                    ToolGestureHandler(viewModel: viewModel, bounds: work,
                                       isPanning: isPanning,
                                       onPan: { translation in
                                           let base = panStart ?? viewModel.viewPan
                                           if panStart == nil { panStart = base; isPanning = true }
                                           viewModel.viewPan = CGSize(width: base.width + translation.width,
                                                                      height: base.height + translation.height)
                                       },
                                       onPanEnded: { panStart = nil; isPanning = false })
                }
                .frame(width: work.width, height: work.height, alignment: .topLeading)
                // Scale from the center: `scaleEffect` keeps the pre-scale layout size
                // (`work`), so the following fixed-size frame must center the scaled
                // content to avoid a top-left bias of `work·(1−zoom)/2`. A top-leading
                // anchor here would shift the capture off-center by that amount.
                .scaleEffect(zoom, anchor: .center)
                .frame(width: work.width * zoom, height: work.height * zoom)
                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height,
                       alignment: .center)
                .offset(viewModel.viewPan)
            }
            .scrollIndicators(.visible)
            // The pointer tells you what the next drag will do: crosshair to draw
            // or crop, open/closed hand to pan, I-beam for text, arrow to select.
            .editorCursor(tool: viewModel.activeTool, panning: isPanning)
            .background(Checkerboard())
            .onAppear { fitToWindow(proxy.size) }
            .onChange(of: proxy.size) { _, newSize in fitToWindow(newSize) }
        }
    }

    /// The interactive workspace rect (in image points), centred on `content` and
    /// expanded toward a small draw-margin but capped to the viewport so the
    /// surrounding white space never forces a scrollbar — keeping the image
    /// centred with symmetric matte around it.
    private func workspace(around content: CGRect, viewport: CGSize, zoom: CGFloat) -> CGRect {
        let margin: CGFloat = 120
        let vpW = viewport.width / max(zoom, 0.0001)
        let vpH = viewport.height / max(zoom, 0.0001)
        let w = max(content.width, min(content.width + margin * 2, vpW))
        let h = max(content.height, min(content.height + margin * 2, vpH))
        return CGRect(x: content.midX - w / 2, y: content.midY - h / 2, width: w, height: h)
    }

    /// Keeps the capture fitted to the viewport (with margin) on open and on resize,
    /// until the user takes manual zoom control. This avoids the stale one-shot fit
    /// that left the capture tiny and off-center when the window grew after the first
    /// (too-small) layout pass. Also syncs the viewport size for the fit/center action.
    private func fitToWindow(_ viewport: CGSize) {
        guard viewport.width > 0, viewport.height > 0 else { return }
        viewModel.viewportSize = viewport
        guard !viewModel.hasUserZoomed else { return }
        viewModel.zoom = viewModel.fitZoom(in: viewport)
    }

    /// Handles editor keyboard shortcuts. Returns `.ignored` while a text
    /// annotation is being edited so every keystroke goes to the inline field —
    /// typing a tool letter inserts the character instead of switching tools.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard viewModel.editingTextID == nil else { return .ignored }
        let key = press.characters.lowercased()
        // ⌘, opens Settings even while an editor window is key.
        if press.modifiers == .command, key == "," {
            (NSApp.delegate as? AppDelegate)?.openSettings()
            return .handled
        }
        // Standard window shortcuts — as an LSUIElement app there may be no main
        // menu supplying these key equivalents, so handle them here.
        if press.modifiers == .command, key == "c" {
            viewModel.copyToClipboard()
            return .handled
        }
        if press.modifiers == .command, key == "w" {
            viewModel.requestClose?()
            return .handled
        }
        // Undo/redo live here rather than as toolbar key equivalents: a button's
        // key equivalent fires even while an inline text field has focus, so ⌘Z
        // mid-typing used to undo the whole editor state instead of the edit.
        // The `editingTextID` guard at the top of this method now covers them.
        if press.modifiers == .command, key == "z" {
            viewModel.undo()
            return .handled
        }
        if press.modifiers == [.command, .shift], key == "z" {
            viewModel.redo()
            return .handled
        }
        if press.modifiers.isEmpty {
            if press.key == .return {
                // While a crop is pending, Return applies it (matches the toolbar's
                // ↩-bound Apply button) instead of copying.
                if viewModel.cropRect != nil {
                    viewModel.applyCrop()
                } else {
                    viewModel.copyToClipboard()
                }
                return .handled
            }
            if press.key == .escape {
                switch viewModel.escapeAction(escCopiesAndCloses: CaptureSettings.shared.escCopiesAndCloses) {
                case .cancelCrop:
                    viewModel.cancelCrop()
                case .deselect:
                    viewModel.deselect()
                case .selectTool:
                    viewModel.activeTool = .select
                    viewModel.flash(Tool.select.help)
                case .copyAndClose:
                    // Esc as "done": copy and close regardless of `closeAfterCopy`.
                    viewModel.copyToClipboard()
                    viewModel.requestClose?()
                }
                return .handled
            }
            if let char = key.first,
               let tool = EditorShortcuts.tool(forKey: char, CaptureSettings.shared) {
                viewModel.activeTool = tool
                // A keyboard tool switch had no feedback at all beyond the
                // toolbar highlight, which is easy to miss while looking at the
                // canvas. Name the tool in the HUD instead.
                viewModel.flash(tool.help)
                return .handled
            }
        }
        return .ignored
    }

    /// Installs a window-scoped scroll-wheel monitor that turns plain mouse-wheel
    /// scrolls into zoom. Precise (trackpad) scrolls pass through so two-finger
    /// panning still works; scrolls over the toolbar are left alone.
    private struct WheelZoomCatcher: NSViewRepresentable {
        let onZoom: (CGFloat) -> Void

        func makeNSView(context: Context) -> WindowTrackingView {
            let view = WindowTrackingView()
            view.onWindowChange = { [weak coordinator = context.coordinator] window in
                coordinator?.window = window
                coordinator?.installIfNeeded()
            }
            return view
        }
        func updateNSView(_ nsView: WindowTrackingView, context: Context) {
            context.coordinator.window = nsView.window
            context.coordinator.onZoom = onZoom
            context.coordinator.installIfNeeded()
        }
        func makeCoordinator() -> Coordinator { Coordinator() }
        static func dismantleNSView(_ nsView: WindowTrackingView, coordinator: Coordinator) { coordinator.remove() }

        final class WindowTrackingView: NSView {
            var onWindowChange: ((NSWindow?) -> Void)?
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                onWindowChange?(window)
            }
        }

        final class Coordinator {
            weak var window: NSWindow?
            var onZoom: ((CGFloat) -> Void)?
            private var token: Any?

            func installIfNeeded() {
                guard token == nil else { return }
                token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, let win = self.window, event.window === win,
                          !event.hasPreciseScrollingDeltas, event.scrollingDeltaY != 0
                    else { return event }
                    if let content = win.contentView {
                        let p = content.convert(event.locationInWindow, from: nil)
                        let yFromTop = content.isFlipped ? p.y : content.bounds.height - p.y
                        if yFromTop < EditorMetrics.toolbarHeight { return event }   // over the toolbar
                    }
                    self.onZoom?(event.scrollingDeltaY)
                    return nil
                }
            }

            func remove() {
                if let token { NSEvent.removeMonitor(token) }
                token = nil
            }
            deinit { remove() }
        }
    }

    /// Transient confirmation HUD (e.g. after Copy / Save).
    @ViewBuilder
    private var statusHUD: some View {
        if let message = viewModel.statusMessage {
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.75), in: Capsule())
                .padding(.bottom, 24)
                .transition(.opacity)
        }
    }
}
