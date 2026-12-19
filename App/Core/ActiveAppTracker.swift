import AppKit
import ApplicationServices

/// Tracks the destination captured before the popup takes focus.
@MainActor
final class ActiveAppTracker {
    static let shared = ActiveAppTracker()

    struct TextFocus {
        private let responder: NSText
        private let fieldEditorDelegate: (any NSTextDelegate)?

        @MainActor
        init?(_ responder: NSText) {
            let delegate = responder.isFieldEditor ? responder.delegate : nil
            guard !responder.isFieldEditor || delegate != nil else { return nil }
            self.responder = responder
            self.fieldEditorDelegate = delegate
        }

        @MainActor
        func matches(_ current: NSResponder?) -> Bool {
            guard current === responder else { return false }
            if responder.isFieldEditor {
                guard let fieldEditorDelegate else { return false }
                return responder.delegate === fieldEditorDelegate
            }
            return fieldEditorDelegate == nil
        }
    }

    struct PasteTarget {
        fileprivate let app: NSRunningApplication
        /// The focused element at capture time, if it is to be checked again.
        /// Nil means any focus within `app` will do: the popup only needs the
        /// app, and Chromium/Electron apps report no focused element at all
        /// until something asks them to build their Accessibility tree.
        fileprivate let element: AXUIElement?
        fileprivate let window: NSWindow?
        fileprivate let textFocus: TextFocus?

        @MainActor
        func reactivateIfSafe() {
            let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard !app.isTerminated, foreground == ProcessInfo.processInfo.processIdentifier else { return }
            app.activate()
        }

        var bundleIdentifier: String? { app.bundleIdentifier }

        /// Whether a paste sent now would land where it was meant to.
        @MainActor
        var isFocused: Bool {
            guard !app.isTerminated else { return false }
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                guard frontmost == app.processIdentifier, let window, let textFocus,
                      NSApp.keyWindow === window, NSApp.isActive else { return false }
                return textFocus.matches(window.firstResponder)
            }
            return ActiveAppTracker.focusMatches(targetPID: app.processIdentifier, element: element,
                                                 frontmostPID: frontmost,
                                                 focusedElement: ActiveAppTracker.focusedElement())
        }
    }

    /// The destination rule for other apps: the target app must be in front
    /// and, when an element was captured, that element must still have focus.
    nonisolated static func focusMatches(targetPID: pid_t, element: AXUIElement?, frontmostPID: pid_t?,
                                         focusedElement: @autoclosure () -> AXUIElement?) -> Bool {
        guard frontmostPID == targetPID else { return false }
        guard let element else { return true }
        guard let focused = focusedElement() else { return false }
        return CFEqual(element, focused)
    }

    private(set) var pasteTarget: PasteTarget?

    /// Capture before the popup makes itself key. Reset the target on every open.
    /// Only the app is recorded: the popup closes when it loses focus, so the
    /// user can't move the focus inside the app while it is open.
    func captureFrontmost() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            pasteTarget = nil
            return
        }
        pasteTarget = PasteTarget(app: app, element: nil, window: nil, textFocus: nil)
    }

    /// Dictation has its own immutable target and can also deliver to a text field in Mukker.
    /// The user keeps working while speaking, so the focused element is recorded
    /// too whenever the app exposes one.
    static func captureDictationTarget() -> PasteTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return capture(app)
    }

    private static func capture(_ app: NSRunningApplication) -> PasteTarget? {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            guard NSApp.isActive, let window = NSApp.keyWindow,
                  let responder = window.firstResponder as? NSText,
                  let textFocus = TextFocus(responder) else { return nil }
            return PasteTarget(app: app, element: nil, window: window, textFocus: textFocus)
        }
        var element = focusedElement()
        if let found = element {
            var pid: pid_t = 0
            // Some apps host their content in a helper process; an element that
            // isn't the app's own can't identify the destination.
            if AXUIElementGetPid(found, &pid) != .success || pid != app.processIdentifier { element = nil }
        }
        return PasteTarget(app: app, element: element, window: nil, textFocus: nil)
    }

    private static func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.075)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

}
