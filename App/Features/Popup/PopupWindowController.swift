import AppKit
import SwiftUI

/// Coalesces duplicate show/toggle requests that arrive within a short window.
///
/// ⌘E reaches us twice when the app is active: once from the Carbon global
/// hotkey and once from the menu-bar item's key equivalent. Without this, the
/// two deliveries can cancel each other out (show, then toggle-closed) and the
/// press looks like it did nothing.
struct RequestDebounce {
    private var last: Date = .distantPast

    /// True if the request should be acted on; false if it duplicates one we
    /// just handled.
    mutating func accept(_ now: Date = Date(), window: TimeInterval = 0.2) -> Bool {
        guard now.timeIntervalSince(last) >= window else { return false }
        last = now
        return true
    }
}

@MainActor
final class PopupWindowController {
    static let shared = PopupWindowController()

    private var panel: PopupPanel?
    private let viewModel = PopupViewModel()
    private var keyObserver: NSObjectProtocol?
    private var resignActiveObserver: NSObjectProtocol?
    private var didPromptForAX = false
    /// Our own record of intent, so a hide can never be undone by the
    /// re-assert in `show()` and so every close path runs through `hide()`.
    private var isShown = false
    private var debounce = RequestDebounce()

    /// Set by the App layer (AppDelegate) so the popup can open Settings on ⌘,.
    var onRequestSettings: (() -> Void)?

    init() {
        // Hidden until the first show: cache changes needn't rebuild results
        // nobody can see (`reset()` rebuilds them on every show).
        viewModel.isPanelVisible = false
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                self?.handleWindowDidBecomeKey(note)
            }
        }
        observeAppResignedActive()
    }

    deinit {
        for observer in [keyObserver, resignActiveObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Backstop for the dismiss-on-focus-loss rule: the panel only resigns key
    /// once, so if something else (an auxiliary panel such as the accent picker)
    /// holds key when the user switches away, no `resignKey` reaches us.
    private func observeAppResignedActive() {
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel?.isVisible == true, NSApp.modalWindow == nil else { return }
                self.hide(reason: "app resigned active")
            }
        }
    }

    /// The popup only counts as open when it is actually the focused window.
    /// A panel that is `isVisible` but not key is one the user cannot see or
    /// type into, and pressing the hotkey then must re-show it — not close it.
    private var isPopupFocused: Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.isKeyWindow
    }

    func toggle() {
        guard debounce.accept() else {
            Log.hotkey.debug("popup toggle ignored (duplicate request)")
            return
        }
        if isPopupFocused { hide(reason: "hotkey toggle") } else { present() }
    }

    func show() {
        guard debounce.accept() else {
            Log.hotkey.debug("popup show ignored (duplicate request)")
            return
        }
        present()
    }

    /// Builds the panel if needed, then puts it on screen. Callers debounce.
    private func present() {
        ActiveAppTracker.shared.captureFrontmost()
        // Each open starts fresh: top-level, empty query, first row selected.
        viewModel.reset()            // clears any refresh deferred while hidden
        viewModel.isPanelVisible = true

        // Prompt for Accessibility once per launch if it's missing — without it
        // we can only copy, not auto-paste.
        if !didPromptForAX, !PermissionsService.shared.hasAccessibilityPermission {
            didPromptForAX = true
            _ = PermissionsService.shared.requestAccessibilityPermission()
        }

        if panel == nil {
            viewModel.onRequestClose = { [weak self] in
                self?.hide(reason: "selection")
            }
            let rect = NSRect(origin: .zero, size: currentSize)
            let panel = PopupPanel(contentRect: rect)
            panel.onDismiss = { [weak self] in
                self?.hide(reason: "esc")
            }
            panel.onResignKey = { [weak self] in
                self?.handlePanelResignedKey()
            }
            panel.onCommandComma = { [weak self] in
                self?.hide(reason: "opening settings")
                self?.onRequestSettings?()
            }
            panel.onCommandC = { [weak self] in
                self?.viewModel.copySelection()
            }
            panel.onCommandShiftV = { [weak self] in
                self?.viewModel.pastePlainSelection()
            }
            let root = PopupRootView()
                .environmentObject(viewModel)
            panel.contentView = NSHostingView(rootView: root)
            self.panel = panel
        }
        guard let panel else { return }
        // The panel is reused across shows; re-apply the size so a changed
        // popup-size setting takes effect on the next open without a restart.
        let size = currentSize
        if panel.frame.size != size {
            panel.setContentSize(size)
        }
        applyAppearance(to: panel)
        centerOnScreen(panel)
        panel.level = .floating
        isShown = true
        // Order in first, then ask to activate: the panel is non-activating, so
        // it can take key focus on its own. Activation on macOS 14+ is
        // cooperative and may be deferred or denied, and nothing here may
        // depend on it having happened.
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        Log.hotkey.info("popup show: visible=\(panel.isVisible) key=\(panel.isKeyWindow) active=\(NSApp.isActive)")
        // Guarantee the search field has focus and the selection is back at the top
        // on every show (the panel + view model are reused). Done after the window is
        // visible so we win any cache refresh that was queued before the show.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.isShown else { return }
            // Re-assert once: if activation raced us and the panel did not end
            // up front and key, put it there. Guarded by `isShown` so an
            // intentional close in the meantime wins.
            if !panel.isVisible || !panel.isKeyWindow {
                Log.hotkey.info("popup show: re-asserting front (visible=\(panel.isVisible) key=\(panel.isKeyWindow))")
                panel.makeKeyAndOrderFront(nil)
            }
            if let field = Self.firstTextField(in: panel.contentView) {
                panel.makeFirstResponder(field)
            }
            if self.viewModel.selectedId == nil {
                self.viewModel.selectFirstRow()
            }
        }
    }

    /// The single close path — every dismissal routes through here so `isShown`
    /// stays in step with the window.
    private func hide(reason: String) {
        guard isShown || panel?.isVisible == true else { return }
        Log.hotkey.info("popup hide: \(reason, privacy: .public)")
        isShown = false
        viewModel.isPanelVisible = false
        panel?.orderOut(nil)
    }

    /// Reference geometry — defines the popup's **aspect ratio** and the
    /// list/preview split, not absolute pixels. The actual size is a percentage
    /// of the screen (see `popupSize(for:)`), fitted to this aspect ratio.
    nonisolated static let baseSize = NSSize(width: 820, height: 480)
    /// Width of the results list at the reference geometry; the preview pane
    /// takes the rest.
    static let baseListWidth: CGFloat = 380
    /// Results-list share of the popup width (preview pane takes the rest).
    static let listWidthFraction = baseListWidth / baseSize.width   // ≈0.463

    /// Popup size for the primary screen, falling back to `baseSize` when no
    /// screen is available (e.g. headless test contexts).
    private var currentSize: NSSize {
        guard let screen = NSScreen.screens.first else { return Self.baseSize }
        return popupSize(for: screen)
    }

    /// Fit the base aspect ratio inside `popupSizePercent` of the screen's
    /// `visibleFrame` (respecting menu bar / dock / notch).
    private func popupSize(for screen: NSScreen) -> NSSize {
        Self.popupSize(percent: ClipboardSettings.shared.popupSizePercent,
                       visibleSize: screen.visibleFrame.size)
    }

    /// The popup size for `percent` of a screen whose visible area is
    /// `visibleSize`. Also drives the Settings readout, so the number shown
    /// there is the size the popup actually opens at.
    nonisolated static func popupSize(percent pct: Double, visibleSize vf: NSSize) -> NSSize {
        let aspect = baseSize.width / baseSize.height
        var w = vf.width * pct
        var h = w / aspect
        let maxH = vf.height * pct
        if h > maxH { h = maxH; w = h * aspect }
        return NSSize(width: w.rounded(), height: h.rounded())
    }

    private static func firstTextField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField { return field }
        for sub in view.subviews {
            if let found = firstTextField(in: sub) { return found }
        }
        return nil
    }

    /// When the user picks a custom popup background, force the panel's
    /// appearance to match the background's luminance so the dynamic
    /// `PopupTheme` text/divider colors resolve with proper contrast (e.g. a
    /// white background gets dark text even while the system is in dark mode).
    /// With no custom background, follow the system appearance (`nil`).
    private func applyAppearance(to panel: NSPanel) {
        let settings = ClipboardSettings.shared
        guard settings.popupCustomBackgroundEnabled else {
            panel.appearance = nil
            return
        }
        let light = settings.popupBackgroundColor.isLight
        panel.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    }

    private func centerOnScreen(_ panel: NSPanel) {
        // Always the physical primary display (origin 0,0 / menu-bar screen),
        // not NSScreen.main which follows keyboard focus across displays.
        guard let screen = NSScreen.screens.first else {
            panel.center()
            return
        }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - size.height / 2
        )
        panel.setFrameOrigin(origin)
    }

    /// Another window of ours taking focus means the popup is unusable — close
    /// it rather than leaving it behind the new window, where it would still
    /// count as visible and swallow the next hotkey press.
    private func handleWindowDidBecomeKey(_ note: Notification) {
        guard let panel, panel.isVisible else { return }
        guard let window = note.object as? NSWindow else { return }
        if window === panel {
            panel.level = .floating
            return
        }
        // A modal alert (e.g. "New Collection" from the preview pane, or a
        // permissions alert) is layered over the popup on purpose and the flow
        // returns to it afterwards.
        guard NSApp.modalWindow == nil else { return }
        // Only a real window displaces the popup. Auxiliary panels that belong
        // to the popup's own UI take key status too — the press-and-hold accent
        // picker in the search field is one — and closing the popup under them
        // would be absurd. Those cannot become main; Settings, the Snippets
        // manager and the capture editor all can.
        guard window.canBecomeMain else { return }
        hide(reason: "\(String(describing: type(of: window))) became key")
    }

    /// Clicking outside the app dismisses the popup. This used to be AppKit's
    /// `hidesOnDeactivate`, which also refused to show the panel while the app
    /// was inactive — the reason a press could vanish entirely.
    private func handlePanelResignedKey() {
        // Let the new key window settle before deciding.
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            guard NSApp.modalWindow == nil else { return }
            // Another of our windows took focus — `handleWindowDidBecomeKey`
            // owns that case.
            if let key = NSApp.keyWindow, key !== panel { return }
            self.hide(reason: "resigned key")
        }
    }
}
