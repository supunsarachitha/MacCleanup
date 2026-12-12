import Foundation

/// Checks installed apps for newer versions. Runs only when the user asks:
/// nothing here is scheduled or started in the background.
///
/// Network access and Homebrew are injected so tests never go online.
struct UpdateChecker: Sendable {
    typealias Fetch = @Sendable (URL) async throws -> Data
    typealias OutdatedCasks = @Sendable () -> [String: HomebrewCasks.OutdatedCask]

    enum FetchError: Error {
        case badResponse(Int)
    }

    var fetch: Fetch
    var outdatedCasks: OutdatedCasks
    var country: String
    var osVersion: OperatingSystemVersion
    /// True when Homebrew is left out because only its Intel build is installed on an Apple silicon Mac.
    var skipsIntelHomebrew = false
    /// How many servers are asked at the same time.
    var maximumConcurrentChecks = 6

    /// The real thing: URLSession, the installed Homebrew, the user's App Store region.
    static func live() -> UpdateChecker {
        UpdateChecker(
            fetch: { url in
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.setValue("MacCleanupAssistant", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else { throw FetchError.badResponse(status) }
                return data
            },
            outdatedCasks: { HomebrewCasks.outdatedByAppName() },
            country: Locale.current.region?.identifier ?? "US",
            osVersion: ProcessInfo.processInfo.operatingSystemVersion,
            skipsIntelHomebrew: HomebrewCasks.installation() == .intelOnly
        )
    }

    /// Checks every app and returns one status per app, in the order given.
    /// `progress` receives the number of apps checked so far.
    func check(
        _ apps: [InstalledApp],
        progress: @escaping @Sendable (Int) -> Void = { _ in }
    ) async -> [AppUpdateStatus] {
        // Homebrew is asked once for everything, alongside the per-app checks.
        let outdatedCasks = self.outdatedCasks
        let homebrewTask = Task.detached(priority: .userInitiated) { outdatedCasks() }

        var byID: [InstalledApp.ID: AppUpdateStatus] = [:]
        await withTaskGroup(of: AppUpdateStatus.self) { group in
            var pending = apps[...]
            var done = 0

            // A few at a time, so no server gets dozens of requests at once.
            for _ in 0..<maximumConcurrentChecks {
                guard let app = pending.popFirst() else { break }
                group.addTask { await self.status(for: app) }
            }

            for await status in group {
                byID[status.id] = status
                done += 1
                progress(done)
                if Task.isCancelled { group.cancelAll(); break }
                if let app = pending.popFirst() {
                    group.addTask { await self.status(for: app) }
                }
            }
        }

        let casks = await homebrewTask.value
        return apps.compactMap { app in
            guard let status = byID[app.id] else { return nil }
            return Self.merge(status, homebrew: casks[app.url.lastPathComponent.lowercased()])
        }
    }

    /// Checks one app against the best source it has.
    func status(for app: InstalledApp) async -> AppUpdateStatus {
        let info = AppInventory.infoDictionary(of: app.url)
        let shortVersion = info["CFBundleShortVersionString"] as? String
        let buildVersion = info["CFBundleVersion"] as? String
        func result(_ state: AppUpdateStatus.State) -> AppUpdateStatus {
            AppUpdateStatus(app: app, installedVersion: shortVersion ?? buildVersion, state: state)
        }

        if Task.isCancelled { return result(.failed("Check stopped.")) }

        if AppStoreLookup.hasReceipt(app.url) {
            guard let url = AppStoreLookup.lookupURL(bundleIdentifier: app.bundleIdentifier, country: country) else {
                return result(.failed("The App Store couldn't be asked about this app."))
            }
            do {
                guard let listing = AppStoreLookup.parse(try await fetch(url)) else {
                    return result(.failed("Not found in the App Store for your region."))
                }
                guard let installed = shortVersion, VersionComparison.isNewer(listing.version, than: installed) else {
                    return result(.upToDate(source: .appStore))
                }
                let page = listing.storeURL ?? URL(string: "macappstore://showUpdatesPage")!
                return result(.updateAvailable(latestVersion: listing.version, source: .appStore, action: .openURL(page)))
            } catch {
                return result(.failed("Couldn't reach the App Store."))
            }
        }

        if let feed = SparkleFeed.feedURL(info: info) {
            do {
                let items = SparkleFeed.parse(try await fetch(feed))
                guard let latest = SparkleFeed.latest(in: items, osVersion: osVersion) else {
                    return result(.failed("The app's update feed listed no versions for this Mac."))
                }
                guard SparkleFeed.isUpdate(latest, buildVersion: buildVersion, shortVersion: shortVersion) else {
                    return result(.upToDate(source: .sparkle))
                }
                return result(.updateAvailable(
                    latestVersion: latest.displayVersion ?? "newer version",
                    source: .sparkle,
                    action: .openApp
                ))
            } catch {
                return result(.failed("Couldn't reach the app's update server."))
            }
        }

        if app.bundleIdentifier.lowercased().hasPrefix("com.apple.") {
            return result(.notCheckable("Updated with macOS in System Settings ▸ Software Update."))
        }
        return result(.notCheckable("The app doesn't publish an update feed this tool can read. It may update itself."))
    }

    /// Homebrew fills in apps the other sources couldn't answer for.
    static func merge(_ status: AppUpdateStatus, homebrew cask: HomebrewCasks.OutdatedCask?) -> AppUpdateStatus {
        guard let cask, !status.hasUpdate else { return status }
        // Casks can lag behind an app that updated itself, so trust the app's real version.
        if let installed = status.installedVersion,
           !VersionComparison.isNewer(cask.currentVersion, than: installed) {
            return status
        }
        let version = cask.currentVersion.split(separator: ",").first.map(String.init) ?? cask.currentVersion
        return AppUpdateStatus(
            app: status.app,
            installedVersion: status.installedVersion,
            state: .updateAvailable(
                latestVersion: version,
                source: .homebrew,
                action: .command("brew upgrade --cask \(cask.token)")
            )
        )
    }
}
