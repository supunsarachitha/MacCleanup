import Foundation

/// An app bundle found in one of the Applications folders.
struct InstalledApp: Identifiable, Hashable, Sendable {
    let url: URL
    let bundleIdentifier: String
    let name: String
    let version: String?
    /// Space the bundle takes on disk, or nil until it has been measured.
    var size: Int64?
    /// Why this app can't be uninstalled here, or nil when it can.
    let blockedReason: String?

    var id: URL { url }
    var canUninstall: Bool { blockedReason == nil }
}

/// A file or folder an app left outside its bundle: settings, caches, saved state, temporary data.
struct AppLeftover: Identifiable, Hashable, Sendable {
    /// How the leftover was linked to the app.
    enum Match: Hashable, Sendable {
        /// Named after the app's bundle identifier. Reliable, so selected by default.
        case bundleIdentifier
        /// Named like the app. Another app could use the same name, so it starts unselected.
        case appName
        /// A group container the developer may share between several of their apps. Starts unselected.
        case sharedGroup

        var isSelectedByDefault: Bool { self == .bundleIdentifier }

        var note: String? {
            switch self {
            case .bundleIdentifier: return nil
            case .appName: return "Matched by name only. Check it belongs to this app."
            case .sharedGroup: return "May be shared with other apps from the same developer."
            }
        }
    }

    let url: URL
    let location: LeftoverLocation
    let match: Match
    let size: Int64
    let fileCount: Int

    var id: URL { url }
}

/// An item that couldn't be moved to the Trash, and why.
struct UninstallFailure: Identifiable, Hashable, Sendable {
    let id = UUID()
    let itemName: String
    let reason: String
}

/// What an uninstall did.
struct UninstallResult: Sendable {
    let appName: String
    /// True when the app bundle itself went to the Trash.
    let appRemoved: Bool
    let itemsMoved: Int
    let bytesMoved: Int64
    let failures: [UninstallFailure]
}
