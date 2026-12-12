import Foundation

/// Lists installed apps and finds what each one left elsewhere on disk. Read-only.
enum AppInventory {
    /// The folders apps are listed from. Only their direct children are considered.
    static func applicationFolders(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            homeDirectory.appendingPathComponent("Applications", isDirectory: true),
        ]
    }

    /// This app's own identifier. It never offers to uninstall itself.
    static var ownBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.supun.MacCleanupAssistant"
    }

    // MARK: Listing apps

    /// Every `.app` directly inside `folders`, measured concurrently, sorted by name.
    static func installedApps(
        in folders: [URL] = applicationFolders(),
        ownBundleIdentifier: String = AppInventory.ownBundleIdentifier,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async -> [InstalledApp] {
        var bundles: [URL] = []
        var seen = Set<String>()
        for folder in folders {
            guard let children = try? StorageAnalyzer.children(of: folder) else { continue }
            for child in children where child.pathExtension.lowercased() == "app" {
                // Symlinked apps point somewhere this tool shouldn't move things from.
                let values = try? child.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard values?.isSymbolicLink != true, values?.isDirectory == true else { continue }
                let key = child.resolvingSymlinksInPath().path
                if seen.insert(key).inserted { bundles.append(child) }
            }
        }

        let total = max(bundles.count, 1)
        var apps: [InstalledApp] = []
        await withTaskGroup(of: InstalledApp?.self) { group in
            for bundle in bundles {
                group.addTask { describe(bundle, ownBundleIdentifier: ownBundleIdentifier) }
            }
            var done = 0
            for await app in group {
                done += 1
                if let app { apps.append(app) }
                progress(Double(done) / Double(total))
            }
        }

        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Reads one bundle's identity and size. Returns nil when it isn't a readable app.
    static func describe(_ bundle: URL, ownBundleIdentifier: String = AppInventory.ownBundleIdentifier) -> InstalledApp? {
        guard !Task.isCancelled else { return nil }
        let info = infoDictionary(of: bundle)
        let identifier = (info["CFBundleIdentifier"] as? String) ?? ""
        let fileName = bundle.deletingPathExtension().lastPathComponent
        let displayName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
        let name = displayName.flatMap { $0.isEmpty ? nil : $0 } ?? fileName
        let version = info["CFBundleShortVersionString"] as? String

        let size = StorageAnalyzer.measure(bundle).size

        return InstalledApp(
            url: bundle,
            bundleIdentifier: identifier,
            name: name,
            version: version,
            size: size,
            blockedReason: blockedReason(bundle: bundle, identifier: identifier, ownBundleIdentifier: ownBundleIdentifier)
        )
    }

    /// The bundle's Info.plist, read fresh from disk (`Bundle` caches it).
    static func infoDictionary(of bundle: URL) -> [String: Any] {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = object as? [String: Any]
        else { return [:] }
        return dictionary
    }

    static func blockedReason(bundle: URL, identifier: String, ownBundleIdentifier: String) -> String? {
        if identifier.isEmpty {
            return "It has no bundle identifier, so its files can't be matched safely."
        }
        if identifier.lowercased().hasPrefix("com.apple.") {
            return "Apple apps are managed by macOS and the App Store."
        }
        if identifier.caseInsensitiveCompare(ownBundleIdentifier) == .orderedSame {
            return "This is Mac Cleanup Assistant itself."
        }
        let fileManager = FileManager.default
        // Moving a folder needs write access to it as well as to its parent.
        if !fileManager.isDeletableFile(atPath: bundle.path) || !fileManager.isWritableFile(atPath: bundle.path) {
            return "It belongs to the system or another user. Drag it to the Trash in Finder, which asks for an administrator password."
        }
        return nil
    }

    // MARK: Finding leftovers

    /// What `app` left in the known leftover locations, largest first. Nothing is changed.
    static func leftovers(
        for app: InstalledApp,
        otherBundleIdentifiers: Set<String>,
        safety: UninstallSafety = UninstallSafety()
    ) -> [AppLeftover] {
        let names = Array(Set([app.name, app.url.deletingPathExtension().lastPathComponent]))
        var found: [AppLeftover] = []
        var seen = Set<String>()

        for location in safety.locations {
            if Task.isCancelled { break }
            guard let children = try? StorageAnalyzer.children(of: location.root) else { continue }

            for child in children {
                guard let match = LeftoverCatalog.match(
                    entryName: child.lastPathComponent,
                    in: location,
                    bundleIdentifier: app.bundleIdentifier,
                    appNames: names,
                    otherBundleIdentifiers: otherBundleIdentifiers
                ) else { continue }

                guard (try? safety.validateLeftover(
                    child, location: location, app: app, otherBundleIdentifiers: otherBundleIdentifiers
                )) != nil else { continue }

                let key = child.resolvingSymlinksInPath().path
                guard seen.insert(key).inserted else { continue }

                let measurement = StorageAnalyzer.measure(child)
                found.append(AppLeftover(
                    url: child,
                    location: location,
                    match: match,
                    size: measurement.size,
                    fileCount: measurement.fileCount
                ))
            }
        }
        return found.sorted { $0.size > $1.size }
    }
}
