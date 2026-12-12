import Foundation

/// A folder where apps keep data outside their bundle, and how its entries are named.
struct LeftoverLocation: Hashable, Sendable {
    enum Naming: Hashable, Sendable {
        /// Entries are named after the bundle identifier (`com.example.App`, `com.example.App.plist`).
        case bundleIdentifier
        /// As above, and folders named exactly like the app also count (`~/Library/Application Support/Example`).
        case bundleIdentifierOrAppName
        /// Group containers: `TEAMID.com.example.App` or `group.com.example.App`.
        case groupContainer
    }

    let root: URL
    let label: String
    let naming: Naming
}

/// Where app leftovers live, and the rules that decide whether an entry belongs to an app.
enum LeftoverCatalog {
    static func locations(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [LeftoverLocation] {
        let library = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        func lib(_ path: String) -> URL { library.appendingPathComponent(path, isDirectory: true) }

        var locations = [
            LeftoverLocation(root: lib("Application Support"), label: "App Data", naming: .bundleIdentifierOrAppName),
            LeftoverLocation(root: lib("Caches"), label: "Cache", naming: .bundleIdentifierOrAppName),
            LeftoverLocation(root: lib("Preferences"), label: "Settings", naming: .bundleIdentifier),
            LeftoverLocation(root: lib("Preferences/ByHost"), label: "Settings", naming: .bundleIdentifier),
            LeftoverLocation(root: lib("Containers"), label: "Container", naming: .bundleIdentifier),
            LeftoverLocation(root: lib("Group Containers"), label: "Shared Container", naming: .groupContainer),
            LeftoverLocation(root: lib("Saved Application State"), label: "Saved Window State", naming: .bundleIdentifier),
            LeftoverLocation(root: lib("Logs"), label: "Logs", naming: .bundleIdentifierOrAppName),
            LeftoverLocation(root: lib("HTTPStorages"), label: "Web Data", naming: .bundleIdentifier),
            LeftoverLocation(root: lib("WebKit"), label: "Web Data", naming: .bundleIdentifier),
            LeftoverLocation(root: lib("LaunchAgents"), label: "Login Item", naming: .bundleIdentifier),
            LeftoverLocation(root: lib("Application Scripts"), label: "Scripts", naming: .bundleIdentifier),
        ]

        // The per-user temporary and cache folders macOS keeps under /var/folders.
        if homeDirectory.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL {
            for root in UserTemporaryDirectories.all {
                locations.append(LeftoverLocation(root: root, label: "Temporary Files", naming: .bundleIdentifier))
            }
        }
        return locations
    }

    /// Names that are too generic to link a folder to one app.
    private static let genericNames: Set<String> = [
        "apple", "google", "microsoft", "adobe", "mozilla", "jetbrains", "app", "apps", "data",
        "cache", "caches", "logs", "temp", "tmp", "helper", "update", "updater", "crashpad", "default",
    ]

    /// How `entryName` in `location` is linked to `app`, or nil when it isn't.
    ///
    /// `otherBundleIdentifiers` are the other installed apps: an entry that belongs to
    /// one of them more specifically (for example `com.example.App.Pro` while removing
    /// `com.example.App`) is never matched.
    static func match(
        entryName: String,
        in location: LeftoverLocation,
        bundleIdentifier: String,
        appNames: [String],
        otherBundleIdentifiers: Set<String>
    ) -> AppLeftover.Match? {
        let id = bundleIdentifier.lowercased()
        let name = entryName.lowercased()
        guard !id.isEmpty, !id.hasPrefix("com.apple.") else { return nil }

        let others = otherBundleIdentifiers
            .map { $0.lowercased() }
            .filter { $0 != id && $0.hasPrefix(id + ".") }
        let ownedByAnother = others.contains { belongs(name, to: $0) }

        switch location.naming {
        case .groupContainer:
            guard !ownedByAnother else { return nil }
            if name == id || name.hasSuffix("." + id) { return .sharedGroup }
            return nil

        case .bundleIdentifier, .bundleIdentifierOrAppName:
            if !ownedByAnother && belongs(name, to: id) { return .bundleIdentifier }
            guard location.naming == .bundleIdentifierOrAppName else { return nil }
            let names = appNames
                .map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
                .filter { $0.count >= 3 && !genericNames.contains($0) }
            return names.contains(name) ? .appName : nil
        }
    }

    /// True when `name` is `id`, `id` plus a known file suffix, or (for specific
    /// identifiers) a dotted extension of it such as a helper's identifier.
    private static func belongs(_ name: String, to id: String) -> Bool {
        if name == id { return true }
        let suffixes = [".plist", ".savedstate", ".binarycookies", ".sfl2", ".sfl3"]
        if suffixes.contains(where: { name == id + $0 }) { return true }
        // `com.example` alone is too broad to claim everything that starts with it.
        guard id.split(separator: ".").count >= 3 else { return false }
        return name.hasPrefix(id + ".")
    }
}

/// The per-user temporary (`$TMPDIR`) and cache folders under `/var/folders`.
enum UserTemporaryDirectories {
    static var all: [URL] {
        [temporary, cache].compactMap { $0 }
    }

    static var temporary: URL? {
        directory(named: _CS_DARWIN_USER_TEMP_DIR)
    }

    static var cache: URL? {
        directory(named: _CS_DARWIN_USER_CACHE_DIR)
    }

    private static func directory(named name: Int32) -> URL? {
        let length = confstr(name, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(name, &buffer, length) > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        // Only ever the private per-user folders, never something shallow like /tmp.
        guard path.hasPrefix("/var/folders/") || path.hasPrefix("/private/var/folders/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }
}
