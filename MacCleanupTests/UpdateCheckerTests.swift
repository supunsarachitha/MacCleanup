import XCTest
@testable import MacCleanup

final class UpdateCheckerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdateCheckerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Helpers

    private func makeApp(
        _ name: String,
        bundleID: String,
        version: String,
        build: String? = nil,
        feed: String? = nil,
        appStore: Bool = false
    ) throws -> InstalledApp {
        let app = folder.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": version,
        ]
        if let build { info["CFBundleVersion"] = build }
        if let feed { info["SUFeedURL"] = feed }
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        if appStore {
            let receipt = contents.appendingPathComponent("_MASReceipt", isDirectory: true)
            try FileManager.default.createDirectory(at: receipt, withIntermediateDirectories: true)
            try Data("receipt".utf8).write(to: receipt.appendingPathComponent("receipt"))
        }
        return AppInventory.describe(app, ownBundleIdentifier: "com.supun.MacCleanupAssistant")
    }

    private func checker(
        responses: [String: String],
        casks: [String: HomebrewCasks.OutdatedCask] = [:]
    ) -> UpdateChecker {
        UpdateChecker(
            fetch: { url in
                guard let body = responses.first(where: { url.absoluteString.contains($0.key) })?.value else {
                    throw URLError(.cannotFindHost)
                }
                return Data(body.utf8)
            },
            outdatedCasks: { casks },
            country: "US",
            osVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 5, patchVersion: 0)
        )
    }

    private let appcast = """
    <?xml version="1.0" encoding="utf-8"?>
    <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
      <channel>
        <item>
          <title>2.1</title>
          <sparkle:version>210</sparkle:version>
          <sparkle:shortVersionString>2.1</sparkle:shortVersionString>
          <enclosure url="https://example.com/2.1.zip" length="1" type="application/octet-stream"/>
        </item>
        <item>
          <title>3.0 beta</title>
          <sparkle:channel>beta</sparkle:channel>
          <enclosure url="https://example.com/3.0.zip" sparkle:version="300" sparkle:shortVersionString="3.0" length="1"/>
        </item>
        <item>
          <title>2.5</title>
          <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
          <enclosure url="https://example.com/2.5.zip" sparkle:version="250" sparkle:shortVersionString="2.5" length="1"/>
        </item>
        <item>
          <title>2.0</title>
          <enclosure url="https://example.com/2.0.zip" sparkle:version="200" sparkle:shortVersionString="2.0" length="1"/>
        </item>
      </channel>
    </rss>
    """

    // MARK: Versions

    func testVersionComparison() {
        XCTAssertTrue(VersionComparison.isNewer("1.10", than: "1.9"))
        XCTAssertTrue(VersionComparison.isNewer("2.0.1", than: "2.0"))
        XCTAssertTrue(VersionComparison.isNewer("120.0.6099.130", than: "120.0.6099.129"))
        XCTAssertFalse(VersionComparison.isNewer("2.0", than: "2.0.0"))
        XCTAssertFalse(VersionComparison.isNewer("1.9", than: "1.10"))
        XCTAssertTrue(VersionComparison.isNewer("4.2,1500", than: "4.1"), "Cask build suffix is ignored")
        XCTAssertFalse(VersionComparison.isNewer("latest", than: "1.0"), "Unreadable versions are never newer")
        XCTAssertFalse(VersionComparison.isNewer("2.0", than: ""))
    }

    // MARK: Parsers

    func testAppStoreLookupParsing() throws {
        let json = #"{"resultCount":1,"results":[{"version":"16.2","trackViewUrl":"https://apps.apple.com/us/app/xcode/id497799835?mt=12"}]}"#
        let listing = try XCTUnwrap(AppStoreLookup.parse(Data(json.utf8)))
        XCTAssertEqual(listing.version, "16.2")
        XCTAssertEqual(listing.storeURL?.scheme, "macappstore")
        XCTAssertNil(AppStoreLookup.parse(Data(#"{"resultCount":0,"results":[]}"#.utf8)))
    }

    func testAppcastPicksNewestStableReleaseForThisMac() throws {
        let items = SparkleFeed.parse(Data(appcast.utf8))
        XCTAssertEqual(items.count, 4)

        let latest = try XCTUnwrap(SparkleFeed.latest(
            in: items,
            osVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 5, patchVersion: 0)
        ))
        XCTAssertEqual(latest.shortVersion, "2.1", "Beta channel and releases needing macOS 15 are skipped")
        XCTAssertEqual(latest.version, "210")
    }

    func testSparkleFeedMustBeHTTPS() {
        XCTAssertNotNil(SparkleFeed.feedURL(info: ["SUFeedURL": "https://example.com/appcast.xml"]))
        XCTAssertNil(SparkleFeed.feedURL(info: ["SUFeedURL": "http://example.com/appcast.xml"]))
        XCTAssertNil(SparkleFeed.feedURL(info: [:]))
    }

    func testHomebrewParsing() {
        let outdated = #"{"formulae":[],"casks":[{"name":"visual-studio-code","installed_versions":["1.95.0"],"current_version":"1.96.2"}]}"#
        XCTAssertEqual(
            HomebrewCasks.parseOutdated(Data(outdated.utf8)),
            [HomebrewCasks.OutdatedCask(token: "visual-studio-code", installedVersion: "1.95.0", currentVersion: "1.96.2")]
        )

        let info = #"{"formulae":[],"casks":[{"token":"visual-studio-code","artifacts":[{"app":["Visual Studio Code.app"]},{"binary":["code"]}]},{"token":"renamed","artifacts":[{"app":["Original.app",{"target":"Renamed.app"}]}]}]}"#
        let apps = HomebrewCasks.parseAppArtifacts(Data(info.utf8))
        XCTAssertEqual(apps["visual-studio-code"], ["Visual Studio Code.app"])
        XCTAssertEqual(apps["renamed"], ["Renamed.app"])
    }

    // MARK: Homebrew installation

    func testIntelHomebrewIsSkippedOnAppleSilicon() {
        let native = "/opt/homebrew/bin/brew"
        let intel = "/usr/local/bin/brew"
        func find(_ installed: Set<String>, appleSilicon: Bool) -> HomebrewCasks.Installation {
            HomebrewCasks.installation(isAppleSilicon: appleSilicon, isExecutable: installed.contains)
        }

        XCTAssertEqual(find([intel], appleSilicon: true), .intelOnly)
        XCTAssertEqual(find([intel], appleSilicon: false), .usable(URL(fileURLWithPath: intel)))
        XCTAssertEqual(find([native, intel], appleSilicon: true), .usable(URL(fileURLWithPath: native)))
        XCTAssertEqual(find([], appleSilicon: true), .notInstalled)
    }

    func testHomebrewRunsWithoutUpdatingItself() throws {
        let output = try CommandRunner.run(
            URL(fileURLWithPath: "/usr/bin/env"), arguments: [], environment: HomebrewCasks.environment
        )
        let lines = output.standardOutput.split(separator: "\n")

        XCTAssertTrue(lines.contains("HOMEBREW_NO_AUTO_UPDATE=1"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("HOME=") }, "The app's own environment is kept")
    }

    @MainActor
    func testSkippedIntelHomebrewIsReportedToTheScreen() {
        var checker = checker(responses: [:])
        checker.skipsIntelHomebrew = true
        let model = UpdatesViewModel(makeChecker: { [checker] in checker })
        XCTAssertFalse(model.skippedIntelHomebrew)

        model.check()
        model.cancel()

        XCTAssertTrue(model.skippedIntelHomebrew)
    }

    // MARK: Checking

    func testAppStoreAppWithNewerVersion() async throws {
        let app = try makeApp("Notes Pro", bundleID: "com.example.notes", version: "1.0", appStore: true)
        let json = #"{"results":[{"version":"1.1","trackViewUrl":"https://apps.apple.com/us/app/notes/id1?mt=12"}]}"#

        let status = await checker(responses: ["itunes.apple.com": json]).status(for: app)

        guard case .updateAvailable(let version, let source, .openURL(let url)) = status.state else {
            return XCTFail("Expected an App Store update, got \(status.state)")
        }
        XCTAssertEqual(version, "1.1")
        XCTAssertEqual(source, .appStore)
        XCTAssertEqual(url.scheme, "macappstore")
    }

    func testSparkleAppComparesBuildNumbers() async throws {
        let old = try makeApp("Old", bundleID: "com.example.old", version: "2.0", build: "200", feed: "https://example.com/appcast.xml")
        let current = try makeApp("Current", bundleID: "com.example.current", version: "2.1", build: "210", feed: "https://example.com/appcast.xml")
        let checker = checker(responses: ["example.com/appcast.xml": appcast])

        let oldStatus = await checker.status(for: old)
        let currentStatus = await checker.status(for: current)

        XCTAssertEqual(oldStatus.state, .updateAvailable(latestVersion: "2.1", source: .sparkle, action: .openApp))
        XCTAssertEqual(currentStatus.state, .upToDate(source: .sparkle))
    }

    func testUnreachableServerIsReportedNotHidden() async throws {
        let app = try makeApp("Offline", bundleID: "com.example.offline", version: "1.0", feed: "https://unreachable.example/appcast.xml")

        let status = await checker(responses: [:]).status(for: app)

        guard case .failed = status.state else { return XCTFail("Expected a failure, got \(status.state)") }
    }

    func testHomebrewFillsInAppsWithoutAFeed() async throws {
        let app = try makeApp("Visual Studio Code", bundleID: "com.microsoft.VSCode", version: "1.95.0")
        let cask = HomebrewCasks.OutdatedCask(token: "visual-studio-code", installedVersion: "1.95.0", currentVersion: "1.96.2")

        let results = await checker(responses: [:], casks: ["visual studio code.app": cask]).check([app])

        XCTAssertEqual(
            results.first?.state,
            .updateAvailable(latestVersion: "1.96.2", source: .homebrew, action: .command("brew upgrade --cask visual-studio-code"))
        )
    }

    func testHomebrewIsIgnoredWhenTheAppAlreadyUpdatedItself() async throws {
        let app = try makeApp("Visual Studio Code", bundleID: "com.microsoft.VSCode", version: "1.97.0")
        let cask = HomebrewCasks.OutdatedCask(token: "visual-studio-code", installedVersion: "1.95.0", currentVersion: "1.96.2")

        let results = await checker(responses: [:], casks: ["visual studio code.app": cask]).check([app])

        XCTAssertEqual(results.first?.hasUpdate, false)
    }

    func testAppleAppsWithoutReceiptAreLeftToMacOS() async throws {
        let app = try makeApp("Safari", bundleID: "com.apple.Safari", version: "18.0")

        let status = await checker(responses: [:]).status(for: app)

        guard case .notCheckable = status.state else { return XCTFail("Expected not checkable, got \(status.state)") }
    }

    func testCheckReturnsOneResultPerAppInOrder() async throws {
        var apps: [InstalledApp] = []
        for index in 0..<10 {
            apps.append(try makeApp("App\(index)", bundleID: "com.example.app\(index)", version: "1.0"))
        }
        let counter = CountRecorder()

        let results = await checker(responses: [:]).check(apps) { counter.record($0) }

        XCTAssertEqual(results.map(\.id), apps.map(\.id))
        XCTAssertEqual(counter.maximum, 10)
    }
}

private final class CountRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var maximum: Int {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func record(_ count: Int) {
        lock.lock(); defer { lock.unlock() }
        value = max(value, count)
    }
}
