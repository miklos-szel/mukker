import SwiftUI

/// Drives the selected Settings pane so `AppDelegate.openSettings(tab:)` can
/// switch panes without replacing `SettingsView`'s root or losing state.
@MainActor
final class SettingsNavigationModel: ObservableObject {
    @Published var selection: SettingsTab

    init(selection: SettingsTab = .clipboard) {
        self.selection = selection
    }
}

/// Sidebar-navigated Settings window (macOS System Settings layout).
/// Feature panes sit in the top group; shared cross-feature panes sit under General.
struct SettingsView: View {
    @ObservedObject var navigation: SettingsNavigationModel

    init(navigation: SettingsNavigationModel) {
        self.navigation = navigation
    }

    @MainActor
    init(selection: SettingsTab = .clipboard) {
        self.navigation = SettingsNavigationModel(selection: selection)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: sidebarSelection) {
                Section("Features") {
                    ForEach(SettingsTab.featureTabs) { tab in
                        Label(tab.title, systemImage: tab.systemImage)
                            .tag(tab)
                    }
                }
                Section("General") {
                    ForEach(SettingsTab.generalTabs) { tab in
                        Label(tab.title, systemImage: tab.systemImage)
                            .tag(tab)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 220)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detailPane(for: navigation.selection)
                .id(navigation.selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .focusEffectDisabled()
        .frame(minWidth: 720, idealWidth: 780, minHeight: 540, idealHeight: 620)
    }

    private var sidebarSelection: Binding<SettingsTab?> {
        Binding(
            get: { navigation.selection },
            set: { if let tab = $0 { navigation.selection = tab } }
        )
    }

    @ViewBuilder
    private func detailPane(for tab: SettingsTab) -> some View {
        switch tab {
        case .clipboard:   ClipboardPane()
        case .capture:     CapturePane()
        case .keepAwake:   KeepAwakePane()
        case .windows:     WindowTilingPane()
        case .calendar:    CalendarPane()
        case .network:     NetworkPane()
        case .mouse:       MousePane()
        case .translate:   TranslatePane()
        case .dictation:   DictationPane()
        case .hotkeys:     HotkeysPane()
        case .permissions: PermissionsPane()
        case .about:       AboutPane()
        }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case clipboard, capture, keepAwake, windows, calendar, network, mouse, translate, dictation, hotkeys, permissions, about

    var id: String { rawValue }

    static let featureTabs: [SettingsTab] = [
        .clipboard, .capture, .keepAwake, .windows, .calendar, .network, .mouse, .translate, .dictation
    ]

    static let generalTabs: [SettingsTab] = [
        .hotkeys, .permissions, .about
    ]

    var title: String {
        switch self {
        case .clipboard:   return "Clipboard"
        case .capture:     return "Capture"
        case .keepAwake:   return "Keep Awake"
        case .windows:     return "Windows"
        case .calendar:    return "Calendar"
        case .network:     return "Network"
        case .mouse:       return "Mouse"
        case .translate:   return "Translate"
        case .dictation:   return "Dictation"
        case .hotkeys:     return "Hotkeys"
        case .permissions: return "Permissions"
        case .about:       return "About"
        }
    }

    var systemImage: String {
        switch self {
        case .clipboard:   return "doc.on.clipboard"
        case .capture:     return "camera.viewfinder"
        case .keepAwake:   return "moon.zzz"
        case .windows:     return "rectangle.split.2x1"
        case .calendar:    return "calendar"
        case .network:     return "network"
        case .mouse:       return "computermouse"
        case .translate:   return "character.bubble"
        case .dictation:   return "mic"
        case .hotkeys:     return "keyboard"
        case .permissions: return "lock.shield"
        case .about:       return "info.circle"
        }
    }
}
