import SwiftUI

@main
struct MacCleanupApp: App {
    @State private var viewModel = CleanupViewModel()
    @State private var uninstaller = UninstallerViewModel()
    @State private var updates = UpdatesViewModel()

    var body: some Scene {
        Window("Mac Cleanup Assistant", id: "main") {
            ContentView()
                .environment(viewModel)
                .environment(uninstaller)
                .environment(updates)
                .onAppear(perform: applyLaunchOptions)
        }
        .defaultSize(width: 1000, height: 660)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Cleanup") {
                Button("Scan System") { viewModel.startScan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(viewModel.phase.isBusy)
            }
        }

        Settings {
            SettingsView()
        }
    }

    /// Optional launch arguments for opening a given screen, used to take screenshots:
    /// `-MacCleanupStartSection uninstaller -MacCleanupSelectApp com.example.App`,
    /// `-MacCleanupStartSection updates -MacCleanupCheckUpdates YES`
    private func applyLaunchOptions() {
        let defaults = UserDefaults.standard
        if let section = defaults.string(forKey: "MacCleanupStartSection").flatMap(SidebarItem.init(rawValue:)) {
            viewModel.selection = section
        }
        if let bundleID = defaults.string(forKey: "MacCleanupSelectApp") {
            uninstaller.pendingSelectionBundleID = bundleID
            uninstaller.loadAppsIfNeeded()
        }
        if defaults.bool(forKey: "MacCleanupCheckUpdates") {
            updates.check()
        }
    }
}
