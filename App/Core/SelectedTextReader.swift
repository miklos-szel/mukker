import AppKit
import ApplicationServices
import Foundation

/// Reads the text selected in whatever app has keyboard focus, through the
/// Accessibility API — **never** through the pasteboard, so the selection is
/// not copied anywhere and never reaches the clipboard history. Used by the
/// translate hotkeys to translate a selection instead of the newest history
/// entry.
///
/// Binds Accessibility results to the source process captured before the
/// translation panel takes focus. Each AX request has a 0.5 s timeout.
@MainActor
final class SelectedTextReader {
    static let shared = SelectedTextReader(permissions: .shared)

    private let permissions: PermissionsService

    init(permissions: PermissionsService) {
        self.permissions = permissions
    }

    /// A selection and the app it came from.
    struct Selection: Equatable {
        let text: String
        let bundleIdentifier: String?
    }

    enum Outcome: Equatable {
        case selection(Selection)
        case nothingSelected
        case notExposed
        case unavailable(String)
        case waking(pid: pid_t)
    }

    private nonisolated static let messagingTimeout: Float = 0.5

    /// How far up from the focused element to look for a web area that
    /// carries the text-marker selection (Safari/WebKit page text).
    private static let maxWebAreaDepth = 8

    /// Reads the source process before looking up its focused element. A
    /// foreground change or a mismatched AX owner invalidates the probe.
    func read() -> Outcome {
        guard permissions.hasAccessibilityPermission else {
            return .unavailable("Accessibility permission is required to read the selection.")
        }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, Self.messagingTimeout)
        guard let pid = focusedProcess(systemWide), pid != ProcessInfo.processInfo.processIdentifier else {
            return .unavailable("The focused app could not be identified.")
        }
        guard !isIgnored(pid) else {
            return .unavailable("The focused app is excluded from clipboard capture.")
        }

        var lookup = Lookup()
        guard let element = lookup.element(systemWide, kAXFocusedUIElementAttribute) else {
            if focusedProcess(systemWide) == pid, wake(pid) { return .waking(pid: pid) }
            return lookup.timedOut
                ? .unavailable("Reading the selection timed out.")
                : .unavailable("The focused app did not expose a selection.")
        }
        let result = outcome(reading: element, pid: pid, systemWide: systemWide, lookup: &lookup)
        if result == .notExposed, focusedProcess(systemWide) == pid, wake(pid) { return .waking(pid: pid) }
        return result
    }

    /// The panel stays inactive while Chromium builds its accessibility tree.
    /// Keep polling only while the original process is still focused.
    func readFocused(inApp pid: pid_t) -> Outcome {
        guard permissions.hasAccessibilityPermission else {
            return .unavailable("Accessibility permission is required to read the selection.")
        }
        guard !isIgnored(pid) else {
            return .unavailable("The focused app is excluded from clipboard capture.")
        }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, Self.messagingTimeout)
        guard focusedProcess(systemWide) == pid else { return Self.focusChanged }
        var lookup = Lookup()
        guard let element = lookup.element(systemWide, kAXFocusedUIElementAttribute) else {
            return .waking(pid: pid)
        }
        let result = outcome(reading: element, pid: pid, systemWide: systemWide, lookup: &lookup)
        return result == .notExposed ? .waking(pid: pid) : result
    }

    private static let focusChanged = Outcome.unavailable("Focus changed while reading the selection.")

    private func focusedProcess(_ systemWide: AXUIElement) -> pid_t? {
        var lookup = Lookup()
        guard let application = lookup.element(systemWide, kAXFocusedApplicationAttribute) else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(application, &pid) == .success, pid > 0 else { return nil }
        return pid
    }

    private func isIgnored(_ pid: pid_t) -> Bool {
        guard let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return false }
        return ClipboardSettings.shared.ignoredBundleIDs.contains(bundleID)
    }

    private func outcome(reading element: AXUIElement, pid: pid_t, systemWide: AXUIElement,
                         lookup: inout Lookup) -> Outcome {
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return Self.focusChanged }
        if lookup.string(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole {
            return .unavailable("The focused field protects its selection.")
        }
        let answer = selectedText(of: element, pid: pid, lookup: &lookup)
        guard focusedProcess(systemWide) == pid else { return Self.focusChanged }
        if lookup.timedOut { return .unavailable("Reading the selection timed out.") }
        if lookup.accessFailed { return .unavailable("Accessibility could not read the selection.") }
        guard let answer else { return .notExposed }
        guard !Self.isBlank(answer) else { return .nothingSelected }
        return .selection(Selection(text: answer, bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier))
    }

    private func wake(_ pid: pid_t) -> Bool {
        guard let bundleURL = NSRunningApplication(processIdentifier: pid)?.bundleURL,
              isChromiumBased(bundleURL) else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if manual == .cannotComplete { return false }
        if manual != .success {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        return true
    }

    /// Only Chromium and Electron apps are woken: a native app with nothing
    /// focused (Finder's desktop) has no tree to build, and waking it would
    /// only make the user wait out the poll before the history fallback.
    /// Recognised by the bundle — Electron's or CEF's framework, or a
    /// `<Name> Framework.framework` carrying Chromium's `Helpers` directory
    /// (Chrome, Brave, Edge, Arc, …). Cached per bundle path.
    private func isChromiumBased(_ bundleURL: URL) -> Bool {
        if let known = chromiumBundles[bundleURL.path] { return known }
        let frameworks = bundleURL.appendingPathComponent("Contents/Frameworks")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: frameworks.path)) ?? []
        let result = names.contains { name in
            name == "Electron Framework.framework"
                || name == "Chromium Embedded Framework.framework"
                || (name.hasSuffix(" Framework.framework")
                    && FileManager.default.fileExists(
                        atPath: frameworks.appendingPathComponent(name).appendingPathComponent("Helpers").path))
        }
        chromiumBundles[bundleURL.path] = result
        return result
    }

    private var chromiumBundles: [String: Bool] = [:]

    /// The cheap attributes, in order: the plain selected-text attribute
    /// (native Cocoa text, most apps), then range + string-for-range (views
    /// that report a range but not the string), then WebKit's text-marker
    /// range on the element or the web area above it (page text in Safari).
    private func selectedText(of element: AXUIElement, pid: pid_t, lookup: inout Lookup) -> String? {
        let direct = lookup.string(element, kAXSelectedTextAttribute)
        if let direct, !Self.isBlank(direct) { return direct }
        if lookup.timedOut { return nil }
        var blank = direct

        if let range = lookup.value(element, kAXSelectedTextRangeAttribute),
           CFGetTypeID(range) == AXValueGetTypeID() {
            var cfRange = CFRange()
            if AXValueGetValue(range as! AXValue, .cfRange, &cfRange) {
                if cfRange.length == 0 { return "" }
                if cfRange.length > 0 {
                    let text = lookup.parameterizedString(element, kAXStringForRangeParameterizedAttribute, range)
                    if let text, !Self.isBlank(text) { return text }
                    blank = text
                }
            }
        }
        if lookup.timedOut { return nil }

        var current: AXUIElement? = element
        for _ in 0..<Self.maxWebAreaDepth {
            guard let node = current, !lookup.timedOut else { break }
            var owner: pid_t = 0
            guard AXUIElementGetPid(node, &owner) == .success, owner == pid else { return nil }
            if let markers = lookup.value(node, "AXSelectedTextMarkerRange"),
               let text = lookup.parameterizedString(node, "AXStringForTextMarkerRange", markers) {
                if !Self.isBlank(text) { return text }
                blank = text
            }
            if lookup.string(node, kAXRoleAttribute) == "AXWebArea" { break }
            current = lookup.element(node, kAXParentAttribute)
        }
        return blank
    }

    nonisolated static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The AX calls, remembering whether any of them timed out so the caller
    /// stops asking a hung app.
    private struct Lookup {
        var timedOut = false
        var accessFailed = false

        mutating func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
            guard !timedOut else { return nil }
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            record(error)
            return error == .success ? value : nil
        }

        mutating func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
            guard let value = value(element, attribute),
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            let result = (value as! AXUIElement)
            // Per-element AX timeouts aren't inherited by parent/child lookups.
            AXUIElementSetMessagingTimeout(result, SelectedTextReader.messagingTimeout)
            return result
        }

        mutating func string(_ element: AXUIElement, _ attribute: String) -> String? {
            value(element, attribute) as? String
        }

        mutating func parameterizedString(_ element: AXUIElement, _ attribute: String,
                                          _ parameter: CFTypeRef) -> String? {
            var value: CFTypeRef?
            let error = AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString,
                                                                   parameter, &value)
            record(error)
            guard error == .success else { return nil }
            if let string = value as? String { return string }
            if let attributed = value as? NSAttributedString { return attributed.string }
            return nil
        }

        private mutating func record(_ error: AXError) {
            if error == .cannotComplete { timedOut = true }
            if error == .apiDisabled || error == .invalidUIElement || error == .failure { accessFailed = true }
        }
    }
}
