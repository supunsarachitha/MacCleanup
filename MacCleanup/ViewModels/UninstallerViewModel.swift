import AppKit
import Observation

/// Drives the Uninstaller: list apps → pick one → review its files → confirm → move to Trash.
@MainActor
@Observable
final class UninstallerViewModel {
    enum ListState: Equatable {
        case notLoaded
        case loading
        case loaded
    }

    // MARK: State

    private(set) var listState: ListState = .notLoaded
    private(set) var apps: [InstalledApp] = []
    private(set) var selectedAppID: InstalledApp.ID?
    private(set) var leftovers: [AppLeftover] = []
    private(set) var isFindingLeftovers = false
    private(set) var chosenLeftoverIDs: Set<AppLeftover.ID> = []
    private(set) var isUninstalling = false
    private(set) var lastResult: UninstallResult?
    /// Shown when the chosen app is open and has to be quit first.
    private(set) var runningWarning: String?

    var searchText = ""
    var isConfirming = false

    /// Bundle identifier to pick once the list has loaded (used for screenshots).
    @ObservationIgnored var pendingSelectionBundleID: String?
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var leftoverTask: Task<Void, Never>?

    // MARK: Derived values

    var filteredApps: [InstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    var selectedApp: InstalledApp? {
        apps.first { $0.id == selectedAppID }
    }

    var chosenLeftovers: [AppLeftover] {
        leftovers.filter { chosenLeftoverIDs.contains($0.id) }
    }

    /// The app plus the chosen leftovers.
    var bytesToTrash: Int64 {
        (selectedApp?.size ?? 0) + chosenLeftovers.reduce(0) { $0 + $1.size }
    }

    var canUninstall: Bool {
        guard let app = selectedApp else { return false }
        return app.canUninstall && !isUninstalling && !isFindingLeftovers
    }

    var isLoading: Bool {
        listState == .loading
    }

    func isChosen(_ id: AppLeftover.ID) -> Bool {
        chosenLeftoverIDs.contains(id)
    }

    private func otherBundleIdentifiers(than app: InstalledApp) -> Set<String> {
        Set(apps.map(\.bundleIdentifier).filter { !$0.isEmpty && $0 != app.bundleIdentifier })
    }

    // MARK: Listing apps

    func loadAppsIfNeeded() {
        if listState == .notLoaded { reloadApps() }
    }

    func reloadApps() {
        guard !isLoading, !isUninstalling else { return }
        listTask?.cancel()
        listState = .loading
        listTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                AppInventory.installedApps()
            }.value
            guard !Task.isCancelled else { return }
            self?.finishLoading(found)

            // Sizes follow, so the list is usable straight away even with huge apps installed.
            await AppInventory.measureSizes(of: found) { [weak self] id, size in
                Task { @MainActor in self?.receive(size: size, for: id) }
            }
        }
    }

    private func receive(size: Int64, for id: InstalledApp.ID) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].size = size
    }

    private func finishLoading(_ found: [InstalledApp]) {
        apps = found
        listState = .loaded
        if let id = selectedAppID, !found.contains(where: { $0.id == id }) {
            select(nil)
        }
        if let bundleID = pendingSelectionBundleID {
            pendingSelectionBundleID = nil
            select(found.first { $0.bundleIdentifier == bundleID }?.id)
        }
    }

    // MARK: Choosing an app

    func select(_ id: InstalledApp.ID?) {
        guard id != selectedAppID, !isUninstalling else { return }
        leftoverTask?.cancel()
        selectedAppID = id
        leftovers = []
        chosenLeftoverIDs = []
        runningWarning = nil
        if id != nil { lastResult = nil }

        guard let app = selectedApp, app.canUninstall else {
            isFindingLeftovers = false
            return
        }

        isFindingLeftovers = true
        let others = otherBundleIdentifiers(than: app)
        leftoverTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                AppInventory.leftovers(for: app, otherBundleIdentifiers: others)
            }.value
            guard let self, !Task.isCancelled, self.selectedAppID == app.id else { return }
            self.leftovers = found
            self.chosenLeftoverIDs = Set(found.filter(\.match.isSelectedByDefault).map(\.id))
            self.isFindingLeftovers = false
        }
    }

    func setChosen(_ isChosen: Bool, for id: AppLeftover.ID) {
        guard leftovers.contains(where: { $0.id == id }) else { return }
        if isChosen { chosenLeftoverIDs.insert(id) } else { chosenLeftoverIDs.remove(id) }
    }

    func chooseAllLeftovers() {
        chosenLeftoverIDs = Set(leftovers.map(\.id))
    }

    func chooseNoLeftovers() {
        chosenLeftoverIDs = []
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Uninstalling

    /// Step one of two: shows the confirmation dialog. Nothing is moved yet.
    func requestUninstall() {
        guard canUninstall, let app = selectedApp else { return }
        if Self.isRunning(app) {
            runningWarning = "\(app.name) is open. Quit it first, then try again."
            return
        }
        runningWarning = nil
        isConfirming = true
    }

    /// Step two: runs only from the dialog's Move to Trash button.
    func confirmUninstall() {
        isConfirming = false
        guard canUninstall, let app = selectedApp else { return }
        if Self.isRunning(app) {
            runningWarning = "\(app.name) is open. Quit it first, then try again."
            return
        }

        let chosen = chosenLeftovers
        let others = otherBundleIdentifiers(than: app)
        isUninstalling = true

        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                AppUninstaller.uninstall(app, leftovers: chosen, otherBundleIdentifiers: others)
            }.value
            self?.finishUninstall(app: app, result: result)
        }
    }

    func cancelConfirmation() {
        isConfirming = false
    }

    private func finishUninstall(app: InstalledApp, result: UninstallResult) {
        isUninstalling = false
        lastResult = result
        if result.appRemoved {
            apps.removeAll { $0.id == app.id }
            selectedAppID = nil
            leftovers = []
            chosenLeftoverIDs = []
        }
    }

    func dismissResult() {
        lastResult = nil
    }

    private static func isRunning(_ app: InstalledApp) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).isEmpty
    }

    // MARK: Text

    var confirmationTitle: String {
        "Move \(selectedApp?.name ?? "this app") to the Trash?"
    }

    var confirmationMessage: String {
        let count = chosenLeftovers.count
        var message = ByteFormat.string(bytesToTrash)
        message += "\nThe app"
        if count > 0 {
            message += " and \(count) related \(count == 1 ? "item" : "items")"
        }
        message += " will be moved to the Trash. You can put them back until you empty it."
        return message
    }
}
