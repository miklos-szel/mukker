import SwiftUI

/// Live status of every macOS privacy permission the app relies on, plus the
/// login item. `PermissionsService` reads status on demand (not `@Published`)
/// and the user changes it outside the app in System Settings, so status is
/// mirrored into local state and refreshed on a timer while this pane is visible.
struct PermissionsPane: View {
    @State private var accessibility = false
    @State private var screenRecording = false
    @State private var calendars = false
    @State private var microphone = false
    @State private var launchAtLogin = false

    var body: some View {
        Form {
            Section {
                PermissionRow(
                    granted: accessibility,
                    open: { PermissionsService.shared.openAccessibilitySettings(); refresh() },
                    request: { PermissionsService.shared.requestAccessibilityPermission(); refresh() })
            } header: {
                Text("Accessibility")
            } footer: {
                Text("Needed to paste into the active app (⌘V), to merge with double-⌘C, "
                     + "to auto-scroll the target during scrolling capture, to move "
                     + "windows with the tiling shortcuts, to translate the selected text, and for "
                     + "dictation to notice its key and paste what you said. Without it, translation "
                     + "uses the newest clipboard text instead.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                PermissionRow(
                    granted: screenRecording,
                    open: { PermissionsService.shared.openScreenRecordingSettings(); refresh() },
                    request: { PermissionsService.shared.requestScreenRecordingPermission(); refresh() })
            } header: {
                Text("Screen Recording")
            } footer: {
                Text("Required to capture your screen. Without it, captures fail.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                PermissionRow(
                    granted: calendars,
                    open: { PermissionsService.shared.openCalendarSettings(); refresh() },
                    request: {
                        Task {
                            await PermissionsService.shared.requestCalendarAccess()
                            refresh()
                        }
                    })
            } header: {
                Text("Calendars")
            } footer: {
                Text("Lets the menu bar calendar list the events on the day you pick. "
                     + "Read-only — \(Branding.name) never changes or stores them. "
                     + "Without it the calendar still works, just without events.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                PermissionRow(
                    granted: microphone,
                    open: { PermissionsService.shared.openMicrophoneSettings(); refresh() },
                    request: {
                        Task {
                            await PermissionsService.shared.requestMicrophonePermission()
                            refresh()
                        }
                    })
            } header: {
                Text("Microphone")
            } footer: {
                Text("Lets Dictation hear you while its key is held. The audio stays in memory "
                     + "and is transcribed on this Mac — nothing is sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Launch \(Branding.name) at login", isOn: launchAtLoginBinding)
            } header: {
                Text("Start at Login")
            } footer: {
                Text("The system is the source of truth — this can also be changed in "
                     + "System Settings → General → Login Items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func refresh() {
        let wasAccessible = accessibility
        accessibility = PermissionsService.shared.hasAccessibilityPermission
        if accessibility && !wasAccessible {
            FastAppendService.shared.syncMonitor()
        }
        screenRecording = PermissionsService.shared.hasScreenRecordingPermission
        calendars = PermissionsService.shared.hasCalendarAccess
        microphone = PermissionsService.shared.hasMicrophonePermission
        launchAtLogin = LoginItemService.shared.isEnabled
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { newValue in
                LoginItemService.shared.setEnabled(newValue)
                // Re-read so a failed registration reverts the toggle visually.
                launchAtLogin = LoginItemService.shared.isEnabled
            }
        )
    }
}

/// A single permission's status dot + label and grant buttons.
private struct PermissionRow: View {
    let granted: Bool
    let open: () -> Void
    let request: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Button("Open System Settings", action: open)
                if !granted {
                    Button("Request Access", action: request)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(granted ? Color.green : Color.red)
                    .frame(width: 10, height: 10)
                Text(granted ? "Granted" : "Not granted")
            }
        }
    }
}
