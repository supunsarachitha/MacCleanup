import Foundation

/// Where news of an update came from.
enum UpdateSource: String, Hashable, Sendable {
    case appStore = "App Store"
    case sparkle = "Developer"
    case homebrew = "Homebrew"
}

/// What the user can do about an available update. MacCleanup never installs anything itself.
enum UpdateAction: Hashable, Sendable {
    /// Open the app's App Store page.
    case openURL(URL)
    /// Open the app, which updates itself.
    case openApp
    /// A Terminal command the user can copy and run.
    case command(String)
}

/// The result of checking one app.
struct AppUpdateStatus: Identifiable, Hashable, Sendable {
    enum State: Hashable, Sendable {
        case updateAvailable(latestVersion: String, source: UpdateSource, action: UpdateAction)
        case upToDate(source: UpdateSource)
        /// No way to check this app (for example, it updates through macOS or has no update feed).
        case notCheckable(String)
        /// A check was possible but didn't work right now.
        case failed(String)
    }

    let app: InstalledApp
    let installedVersion: String?
    let state: State

    var id: URL { app.id }

    var hasUpdate: Bool {
        if case .updateAvailable = state { return true }
        return false
    }

    var isUpToDate: Bool {
        if case .upToDate = state { return true }
        return false
    }
}
