import Foundation

/// The rules for what an uninstall may move to the Trash.
///
/// Uninstalling has to reach folders the cleanup engine never touches (Applications,
/// Application Support, Preferences, Containers), so it has its own, narrower rules:
/// only an app bundle directly inside an Applications folder, and only entries directly
/// inside a known leftover folder whose name links them to that app. Personal data,
/// media libraries and the system stay off limits, exactly as for cleanup.
struct UninstallSafety: Sendable {
    enum Violation: Error, LocalizedError, Equatable {
        case notAnApp(String)
        case blocked(String)
        case changed(String)
        case protectedLocation(String)
        case outsideLocation(String)
        case notRelated(String)

        var errorDescription: String? {
            switch self {
            case .notAnApp(let path): return "\(path) is not an app in an Applications folder."
            case .blocked(let reason): return reason
            case .changed(let name): return "\(name) changed since it was listed, so it was left alone."
            case .protectedLocation(let path): return "\(path) is in a protected location and was left alone."
            case .outsideLocation(let path): return "\(path) is not in a folder the uninstaller may touch."
            case .notRelated(let path): return "\(path) no longer matches the app, so it was left alone."
            }
        }
    }

    let applicationFolders: [URL]
    let locations: [LeftoverLocation]
    let ownBundleIdentifier: String
    private let protectedTrees: [String]

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        applicationFolders: [URL]? = nil,
        locations: [LeftoverLocation]? = nil,
        ownBundleIdentifier: String = AppInventory.ownBundleIdentifier
    ) {
        self.applicationFolders = applicationFolders ?? AppInventory.applicationFolders(homeDirectory: homeDirectory)
        self.locations = locations ?? LeftoverCatalog.locations(homeDirectory: homeDirectory)
        self.ownBundleIdentifier = ownBundleIdentifier
        self.protectedTrees = SafetyPolicy.personalDataTrees(homeDirectory: homeDirectory) + SafetyPolicy.systemTrees
    }

    /// Throws unless `app` is still the same, removable app bundle that was listed.
    func validateApp(_ app: InstalledApp) throws {
        let url = app.url.standardizedFileURL
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard url.pathExtension.lowercased() == "app",
              values?.isSymbolicLink != true,
              values?.isDirectory == true,
              isDirectChild(url, ofAnyOf: applicationFolders)
        else { throw Violation.notAnApp(url.path) }

        let identifier = (AppInventory.infoDictionary(of: url)["CFBundleIdentifier"] as? String) ?? ""
        guard identifier == app.bundleIdentifier else { throw Violation.changed(app.name) }

        if let reason = AppInventory.blockedReason(bundle: url, identifier: identifier, ownBundleIdentifier: ownBundleIdentifier) {
            throw Violation.blocked(reason)
        }
    }

    /// Throws unless `item` is directly inside `location`, still linked to `app`, and not protected.
    func validateLeftover(
        _ item: URL,
        location: LeftoverLocation,
        app: InstalledApp,
        otherBundleIdentifiers: Set<String>
    ) throws {
        let path = item.standardizedFileURL.path
        guard (path as NSString).pathComponents.count >= 5 else { throw Violation.protectedLocation(path) }
        guard locations.contains(location) else { throw Violation.outsideLocation(path) }
        guard isDirectChild(item, ofAnyOf: [location.root]) else { throw Violation.outsideLocation(path) }

        let resolved = item.standardizedFileURL.resolvingSymlinksInPath().path
        for candidate in Set([path, resolved]) {
            if protectedTrees.contains(where: { candidate == $0 || candidate.hasPrefix($0 + "/") })
                || SafetyPolicy.isInsideMediaLibrary(candidate) {
                throw Violation.protectedLocation(path)
            }
        }

        let names = [app.name, app.url.deletingPathExtension().lastPathComponent]
        guard LeftoverCatalog.match(
            entryName: item.lastPathComponent,
            in: location,
            bundleIdentifier: app.bundleIdentifier,
            appNames: names,
            otherBundleIdentifiers: otherBundleIdentifiers
        ) != nil else { throw Violation.notRelated(path) }
    }

    private func isDirectChild(_ item: URL, ofAnyOf roots: [URL]) -> Bool {
        let parent = item.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        return roots.contains { $0.standardizedFileURL.resolvingSymlinksInPath().path == parent }
    }
}

/// Moves an app and the leftovers the user chose to the Trash. Only called after confirmation.
enum AppUninstaller {
    /// How an item leaves its place. The default moves it to the Trash; tests swap it out.
    typealias Disposer = @Sendable (URL) throws -> Void

    static let moveToTrash: Disposer = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Removes the app first. If that fails, its leftovers are left alone so the
    /// app keeps working; otherwise each leftover is re-checked and moved.
    static func uninstall(
        _ app: InstalledApp,
        leftovers: [AppLeftover],
        otherBundleIdentifiers: Set<String>,
        safety: UninstallSafety = UninstallSafety(),
        dispose: Disposer = moveToTrash
    ) -> UninstallResult {
        var failures: [UninstallFailure] = []
        var moved = 0
        var bytes: Int64 = 0

        do {
            try safety.validateApp(app)
            let appSize = app.size ?? StorageAnalyzer.measure(app.url).size
            try dispose(app.url)
            moved += 1
            bytes += appSize
        } catch {
            failures.append(UninstallFailure(itemName: app.url.lastPathComponent, reason: friendlyReason(for: error)))
            return UninstallResult(appName: app.name, appRemoved: false, itemsMoved: 0, bytesMoved: 0, failures: failures)
        }

        for leftover in leftovers {
            do {
                try safety.validateLeftover(
                    leftover.url,
                    location: leftover.location,
                    app: app,
                    otherBundleIdentifiers: otherBundleIdentifiers
                )
                try dispose(leftover.url)
                moved += 1
                bytes += leftover.size
            } catch {
                // Already gone counts as done.
                if (try? FileManager.default.attributesOfItem(atPath: leftover.url.path)) == nil {
                    moved += 1
                    bytes += leftover.size
                    continue
                }
                failures.append(UninstallFailure(itemName: leftover.url.lastPathComponent, reason: friendlyReason(for: error)))
            }
        }

        return UninstallResult(appName: app.name, appRemoved: true, itemsMoved: moved, bytesMoved: bytes, failures: failures)
    }

    private static func friendlyReason(for error: Error) -> String {
        if error is UninstallSafety.Violation { return error.localizedDescription }
        if StorageAnalyzer.isPermissionError(error) {
            return "macOS didn't allow this. It may be in use, or the app may need Full Disk Access."
        }
        return error.localizedDescription
    }
}
