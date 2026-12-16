import AppKit
import ApplicationServices

/// Tracks the destination captured before the popup takes focus.
@MainActor
final class ActiveAppTracker {
    static let shared = ActiveAppTracker()

    struct PasteTarget {
        fileprivate let app: NSRunningApplication
        fileprivate let element: AXUIElement?
        fileprivate let window: NSWindow?
        fileprivate let responder: NSResponder?

        @MainActor
        func reactivateIfSafe() {
            let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard !app.isTerminated, foreground == ProcessInfo.processInfo.processIdentifier else { return }
            app.activate()
        }

        @MainActor
        var focusedPID: pid_t? {
            guard !app.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return nil }
            if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                guard let window, let responder, NSApp.keyWindow === window,
                      window.firstResponder === responder, NSApp.isActive else { return nil }
            } else {
                guard let element, let focused = ActiveAppTracker.focusedElement(),
                      CFEqual(element, focused) else { return nil }
            }
            return app.processIdentifier
        }
    }

    private(set) var pasteTarget: PasteTarget?

    /// Capture before the popup makes itself key. Reset the target on every open.
    func captureFrontmost() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            pasteTarget = nil
            return
        }
        pasteTarget = Self.capture(app)
    }

    /// Dictation has its own immutable target and can also deliver to a text field in Mukker.
    static func captureDictationTarget() -> PasteTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return capture(app)
    }

    private static func capture(_ app: NSRunningApplication) -> PasteTarget? {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            guard NSApp.isActive, let window = NSApp.keyWindow,
                  let responder = window.firstResponder as? NSText else { return nil }
            return PasteTarget(app: app, element: nil, window: window, responder: responder)
        }
        guard PermissionsService.shared.hasAccessibilityPermission, let element = focusedElement() else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == app.processIdentifier else { return nil }
        return PasteTarget(app: app, element: element, window: nil, responder: nil)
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
