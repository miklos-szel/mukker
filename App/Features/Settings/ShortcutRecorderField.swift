import AppKit
import HotKey
import SwiftUI

/// A click-to-record key-combo field. Clicking it listens for the next key
/// press (with modifiers) and writes the resulting `KeyCombo` to the binding.
struct ShortcutRecorderField: NSViewRepresentable {
    @Binding var combo: KeyCombo

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.onRecord = { context.coordinator.parent.combo = $0 }
        return button
    }

    func updateNSView(_ button: RecorderButton, context: Context) {
        context.coordinator.parent = self
        button.combo = combo
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Whether `combo` may become a global hotkey. A global hotkey swallows its
    /// key in every app, so it needs at least one of ⌘, ⌃ or ⌥ — a plain letter
    /// (or ⇧ + letter) would stop the user typing it anywhere. F1–F20 are the
    /// exception: they type nothing, so they are allowed bare.
    nonisolated static func isAcceptable(_ combo: KeyCombo) -> Bool {
        guard let key = combo.key else { return false }
        if !combo.modifiers.isDisjoint(with: [.command, .control, .option]) { return true }
        switch key {
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12,
             .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20:
            return true
        default:
            return false
        }
    }

    /// Display label for `combo`. Note: Carbon `kVK_ANSI_A` is keyCode `0`, so
    /// only a nil key or an all-zero combo (`keyCode == 0 && modifiers == 0`)
    /// counts as unset.
    nonisolated static func displayTitle(for combo: KeyCombo) -> String {
        let isEmpty = combo.key == nil || (combo.carbonKeyCode == 0 && combo.carbonModifiers == 0)
        return isEmpty ? "Record Shortcut" : combo.description
    }

    final class Coordinator {
        var parent: ShortcutRecorderField
        init(_ parent: ShortcutRecorderField) { self.parent = parent }
    }

    /// An `NSButton` that, while armed, captures the next key-down as a combo.
    ///
    /// While recording it holds an app-wide local key monitor that swallows every
    /// key-down, so recording must end whenever the field stops being where the
    /// user is typing: the view leaving its window, clicking outside the button,
    /// another recorder arming, the window resigning key, or the button going away.
    final class RecorderButton: NSButton {
        private static weak var activeRecorder: RecorderButton?

        var onRecord: ((KeyCombo) -> Void)?
        var combo: KeyCombo = KeyCombo(carbonKeyCode: 0, carbonModifiers: 0) {
            didSet { if !recording { refreshTitle() } }
        }

        private var recording = false
        private var keyMonitor: Any?
        private var clickMonitor: Any?
        private var resignKeyObserver: NSObjectProtocol?

        init() {
            super.init(frame: .zero)
            bezelStyle = .rounded
            setButtonType(.momentaryPushIn)
            target = self
            action = #selector(beginRecording)
            setAccessibilityRole(.button)
            refreshTitle()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
            if recording {
                MainActor.assumeIsolated { HotKeyManager.shared.resume() }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stopRecording() }
        }

        @objc private func beginRecording() {
            guard !recording else {
                stopRecording()
                return
            }
            // Only one recorder may listen at a time.
            if let previous = Self.activeRecorder, previous !== self {
                previous.stopRecording()
            }
            Self.activeRecorder = self
            recording = true
            // Suspend live Carbon hotkeys so pressing an already-bound combo
            // records it instead of firing that action.
            HotKeyManager.shared.suspend()
            title = "Type shortcut…"
            setAccessibilityLabel("Type shortcut")

            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self else { return event }
                self.capture(event)
                return nil   // swallow the event while recording
            }
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                if event.window !== self.window || !self.bounds.contains(point) {
                    self.stopRecording()
                }
                return event
            }
            if let window {
                resignKeyObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResignKeyNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.stopRecording() }
                }
            }
        }

        private func capture(_ event: NSEvent) {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Escape with no modifiers cancels without changing the combo.
            if event.keyCode == 53 && modifiers.isEmpty {
                stopRecording()
                return
            }
            let recorded = KeyCombo(carbonKeyCode: UInt32(event.keyCode),
                                    carbonModifiers: modifiers.carbonFlags)
            // A combo that would hijack ordinary typing is not saved; keep
            // listening so the user can add a modifier (or press Esc).
            guard ShortcutRecorderField.isAcceptable(recorded) else {
                NSSound.beep()
                title = "Add ⌘, ⌃ or ⌥…"
                return
            }
            combo = recorded
            onRecord?(recorded)
            stopRecording()
        }

        private func stopRecording() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
            if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
            resignKeyObserver = nil
            guard recording else { return }
            recording = false
            if Self.activeRecorder === self { Self.activeRecorder = nil }
            HotKeyManager.shared.resume()
            refreshTitle()
        }

        private func refreshTitle() {
            let label = ShortcutRecorderField.displayTitle(for: combo)
            title = label
            setAccessibilityLabel("Shortcut: \(label)")
        }
    }
}
