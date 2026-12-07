import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import EventKit

/// The single owner of every macOS privacy permission the app touches.
///
/// - **Screen Recording** (TCC): required by ScreenCaptureKit — without it
///   `SCShareableContent.current` fails and captures produce nothing.
/// - **Accessibility** (AX trust): required by five independent subsystems —
///   pasting (synthetic ⌘V), the fast-append global ⌘C monitor, scrolling
///   capture (synthetic scroll events), window tiling and reading the selected
///   text for translation (`SelectedTextReader`). One grant covers all.
/// - **Calendars** (TCC): read-only, so the menu bar calendar can list the
///   selected day's events. Nothing else in the app touches EventKit.
/// - **Microphone** (TCC): Dictation records while its key is held. The audio
///   stays in memory and is transcribed on the Mac.
///
/// Status is read live (`AXIsProcessTrusted` / `CGPreflightScreenCaptureAccess`)
/// rather than cached: the user can revoke either one in System Settings at any
/// time, behind the app's back.
@MainActor
final class PermissionsService {
    static let shared = PermissionsService()

    // MARK: - Screen Recording

    /// Non-prompting check of the current Screen Recording authorization.
    var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Triggers the system prompt the first time; afterwards the user must grant
    /// it manually in System Settings. Returns the (possibly still-false) status.
    @discardableResult
    func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Opens System Settings → Privacy & Security → Screen Recording.
    func openScreenRecordingSettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    private var didPromptScreenRecording = false
    private var didPromptAccessibility = false

    /// Ensures Screen Recording access, prompting/guiding as needed. Returns the
    /// (possibly still-false) status so callers can bail out.
    @discardableResult
    func ensureScreenRecording() -> Bool {
        if hasScreenRecordingPermission { return true }
        // First call triggers the async macOS TCC sheet — don't immediately
        // stack our own modal alert on top of it.
        if !didPromptScreenRecording {
            didPromptScreenRecording = true
            return requestScreenRecordingPermission()
        }
        presentScreenRecordingDeniedAlert()
        return false
    }

    // MARK: - Accessibility

    /// Non-prompting check of Accessibility (AX) trust.
    var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    /// Prompts for Accessibility if not yet trusted. The system shows its own
    /// prompt; the user must grant it in System Settings and may need to relaunch.
    @discardableResult
    func requestAccessibilityPermission() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func openAccessibilitySettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Ensures Accessibility access, prompting/guiding as needed. Returns the
    /// (possibly still-false) status so callers can bail out.
    @discardableResult
    func ensureAccessibility(reason: String = "") -> Bool {
        if hasAccessibilityPermission { return true }
        // First call shows macOS's own async TCC dialog; avoid stacking our
        // modal alert on top of it.
        if !didPromptAccessibility {
            didPromptAccessibility = true
            return requestAccessibilityPermission()
        }
        presentAccessibilityDeniedAlert(reason: reason)
        return false
    }

    // MARK: - Calendars

    /// Non-prompting check. `.fullAccess` is the only status that lets us read
    /// events; write-only access (which macOS also offers) is no use here.
    var hasCalendarAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// Triggers the system prompt the first time. Creating the store is itself
    /// part of the prompt, so this is deliberately the only place one is made
    /// before access exists.
    @discardableResult
    func requestCalendarAccess() async -> Bool {
        guard !hasCalendarAccess else { return true }
        do {
            let granted = try await EKEventStore().requestFullAccessToEvents()
            CalendarEventsService.shared.reset()
            return granted
        } catch {
            Log.calendar.error("calendar access request failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func openCalendarSettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Microphone

    var hasMicrophonePermission: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Whether asking would show the system prompt (never asked yet).
    var canPromptForMicrophone: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
    }

    @discardableResult
    func requestMicrophonePermission() async -> Bool {
        guard !hasMicrophonePermission else { return true }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }

    func openMicrophoneSettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Prompts the first time; after a denial, explains and offers System
    /// Settings. Returns whether recording may start now.
    func ensureMicrophone() async -> Bool {
        if hasMicrophonePermission { return true }
        if canPromptForMicrophone { return await requestMicrophonePermission() }
        presentAlert(title: "Microphone permission needed",
                     body: "\(Branding.name) needs microphone access for dictation. Enable it under "
                         + "Privacy & Security → Microphone, then try again.",
                     openSettings: openMicrophoneSettings)
        return false
    }

    // MARK: - Alerts

    private func presentAccessibilityDeniedAlert(reason: String) {
        let why = reason.isEmpty
            ? "\(Branding.name) needs Accessibility access for this."
            : reason
        presentAlert(title: "Accessibility permission needed",
                     body: "\(why) Enable \(Branding.name) under Privacy & Security → "
                         + "Accessibility, then try again.",
                     openSettings: openAccessibilitySettings)
    }

    /// Shows an alert explaining the missing permission with a shortcut to Settings.
    func presentScreenRecordingDeniedAlert() {
        presentAlert(title: "Screen Recording permission needed",
                     body: "\(Branding.name) needs Screen Recording access to capture your "
                         + "screen. Enable it in System Settings, then try again.",
                     openSettings: openScreenRecordingSettings)
    }

    private func presentAlert(title: String, body: String, openSettings: () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            openSettings()
        }
    }
}
