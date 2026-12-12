import Foundation

/// Compares version strings such as `1.2.10`, `120.0.6099.129` or `2.4,1234`.
enum VersionComparison {
    /// The numeric parts of a version, ignoring anything after a comma, space or bracket.
    static func components(_ version: String) -> [Int] {
        let core = version.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "(" }).first.map(String.init) ?? ""
        return core
            .split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0.prefix(9)) }
    }

    /// True when `candidate` is a higher version than `installed`. Unreadable versions are never "newer".
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let new = components(candidate)
        let old = components(installed)
        guard !new.isEmpty, !old.isEmpty else { return false }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}

// MARK: - Mac App Store

/// Apple's public App Store lookup, for apps installed from the Mac App Store.
enum AppStoreLookup {
    struct Listing: Equatable, Sendable {
        let version: String
        let storeURL: URL?
    }

    /// The App Store leaves a receipt inside every app it installs.
    static func hasReceipt(_ app: URL) -> Bool {
        FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/_MASReceipt/receipt").path)
    }

    static func lookupURL(bundleIdentifier: String, country: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIdentifier),
            URLQueryItem(name: "country", value: country.lowercased()),
        ]
        return components?.url
    }

    static func parse(_ data: Data) -> Listing? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["results"] as? [[String: Any]],
              let first = results.first,
              let version = first["version"] as? String
        else { return nil }

        // Opening the macappstore:// form goes straight to the App Store app.
        var storeURL: URL?
        if let page = first["trackViewUrl"] as? String, var components = URLComponents(string: page) {
            components.scheme = "macappstore"
            storeURL = components.url
        }
        return Listing(version: version, storeURL: storeURL)
    }
}

// MARK: - Sparkle

/// Reads Sparkle appcasts, the update feeds many apps from outside the App Store publish.
enum SparkleFeed {
    struct Item: Equatable, Sendable {
        var version: String?
        var shortVersion: String?
        var minimumSystemVersion: String?
        var channel: String?

        var displayVersion: String? { shortVersion ?? version }
    }

    /// The app's feed address, only when it uses https.
    static func feedURL(info: [String: Any]) -> URL? {
        guard let string = info["SUFeedURL"] as? String,
              let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https"
        else { return nil }
        return url
    }

    static func parse(_ data: Data) -> [Item] {
        let delegate = AppcastParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    /// The newest release for everyone (no beta channel) that runs on this macOS.
    static func latest(in items: [Item], osVersion: OperatingSystemVersion) -> Item? {
        let os = "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
        return items
            .filter { $0.channel == nil || $0.channel?.isEmpty == true }
            .filter { item in
                guard let minimum = item.minimumSystemVersion else { return true }
                return !VersionComparison.isNewer(minimum, than: os)
            }
            .filter { $0.version != nil || $0.shortVersion != nil }
            .max { lhs, rhs in
                VersionComparison.isNewer(rhs.version ?? rhs.shortVersion ?? "", than: lhs.version ?? lhs.shortVersion ?? "")
            }
    }

    /// Sparkle's own rule: compare the feed's build version with CFBundleVersion,
    /// falling back to the marketing versions when either is missing.
    static func isUpdate(_ item: Item, buildVersion: String?, shortVersion: String?) -> Bool {
        if let feed = item.version, let installed = buildVersion,
           !VersionComparison.components(feed).isEmpty, !VersionComparison.components(installed).isEmpty {
            return VersionComparison.isNewer(feed, than: installed)
        }
        if let feed = item.shortVersion ?? item.version, let installed = shortVersion ?? buildVersion {
            return VersionComparison.isNewer(feed, than: installed)
        }
        return false
    }

    private final class AppcastParser: NSObject, XMLParserDelegate {
        var items: [Item] = []
        private var current: Item?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            switch name {
            case "item":
                current = Item()
            case "enclosure":
                guard var item = current else { return }
                if item.version == nil { item.version = attributes["sparkle:version"] }
                if item.shortVersion == nil { item.shortVersion = attributes["sparkle:shortVersionString"] }
                current = item
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { text = "" }
            guard current != nil else { return }
            switch name {
            case "sparkle:version": if !value.isEmpty { current?.version = value }
            case "sparkle:shortVersionString": if !value.isEmpty { current?.shortVersion = value }
            case "sparkle:minimumSystemVersion": if !value.isEmpty { current?.minimumSystemVersion = value }
            case "sparkle:channel": current?.channel = value
            case "item":
                if let item = current { items.append(item) }
                current = nil
            default: break
            }
        }
    }
}

// MARK: - Homebrew

/// Outdated Homebrew casks, matched to the apps they installed.
enum HomebrewCasks {
    struct OutdatedCask: Equatable, Sendable {
        let token: String
        let installedVersion: String?
        let currentVersion: String
    }

    enum Installation: Equatable, Sendable {
        case usable(URL)
        /// Only the Intel build is installed on an Apple silicon Mac. Running it needs Rosetta,
        /// and macOS then warns that *this* app contains a component that won't open in macOS 28.
        case intelOnly
        case notInstalled
    }

    /// Stops `brew` from updating itself as a side effect of being asked a question.
    static let environment = ["HOMEBREW_NO_AUTO_UPDATE": "1"]

    /// Finds the Homebrew that runs natively on this Mac. Homebrew's location tells the builds
    /// apart: `/opt/homebrew` is Apple silicon, `/usr/local` is Intel.
    static func installation(
        isAppleSilicon: Bool = isAppleSiliconMac,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Installation {
        let native = "/opt/homebrew/bin/brew"
        let intel = "/usr/local/bin/brew"
        if isExecutable(native) { return .usable(URL(fileURLWithPath: native)) }
        guard isExecutable(intel) else { return .notInstalled }
        return isAppleSilicon ? .intelOnly : .usable(URL(fileURLWithPath: intel))
    }

    /// The Mac's own chip, even when this app is running under Rosetta.
    static var isAppleSiliconMac: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    /// Parses `brew outdated --cask --json=v2`.
    static func parseOutdated(_ data: Data) -> [OutdatedCask] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = object["casks"] as? [[String: Any]]
        else { return [] }
        return casks.compactMap { cask in
            guard let token = (cask["name"] as? String) ?? (cask["token"] as? String),
                  let current = cask["current_version"] as? String
            else { return nil }
            let installed = (cask["installed_versions"] as? [String])?.last
            return OutdatedCask(token: token, installedVersion: installed, currentVersion: current)
        }
    }

    /// Parses `brew info --cask --json=v2` into cask token → app bundle names (`Example.app`).
    static func parseAppArtifacts(_ data: Data) -> [String: [String]] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = object["casks"] as? [[String: Any]]
        else { return [:] }

        var result: [String: [String]] = [:]
        for cask in casks {
            guard let token = cask["token"] as? String,
                  let artifacts = cask["artifacts"] as? [[String: Any]]
            else { continue }
            var apps: [String] = []
            for artifact in artifacts {
                guard let entries = artifact["app"] as? [Any] else { continue }
                for entry in entries {
                    // Either "Example.app" or ["Example.app", {"target": "Renamed.app"}].
                    if let name = entry as? String {
                        apps.append(name)
                    } else if let options = entry as? [String: Any], let target = options["target"] as? String {
                        if apps.isEmpty { apps.append(target) } else { apps[apps.count - 1] = target }
                    }
                }
            }
            result[token] = apps.map { ($0 as NSString).lastPathComponent }
        }
        return result
    }

    /// Outdated casks keyed by the lowercased name of the app they installed.
    /// Empty when Homebrew isn't installed, is the Intel build on Apple silicon, or doesn't answer.
    static func outdatedByAppName() -> [String: OutdatedCask] {
        guard case .usable(let brew) = installation(),
              let outdatedOutput = try? CommandRunner.run(
                  brew, arguments: ["outdated", "--cask", "--json=v2"], environment: environment, timeout: 180
              ),
              outdatedOutput.status == 0
        else { return [:] }

        let outdated = parseOutdated(Data(outdatedOutput.standardOutput.utf8))
        guard !outdated.isEmpty,
              let infoOutput = try? CommandRunner.run(
                  brew, arguments: ["info", "--cask", "--json=v2"] + outdated.map(\.token),
                  environment: environment, timeout: 60
              ),
              infoOutput.status == 0
        else { return [:] }

        let artifacts = parseAppArtifacts(Data(infoOutput.standardOutput.utf8))
        var result: [String: OutdatedCask] = [:]
        for cask in outdated {
            for app in artifacts[cask.token] ?? [] {
                result[app.lowercased()] = cask
            }
        }
        return result
    }
}
