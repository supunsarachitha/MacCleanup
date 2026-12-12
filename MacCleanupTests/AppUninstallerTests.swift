import XCTest
@testable import MacCleanup

final class AppUninstallerTests: XCTestCase {
    private var home: URL!
    private var applications: URL!
    private var safety: UninstallSafety!

    private let bundleID = "com.example.Widget"

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("UninstallerTests-\(UUID().uuidString)", isDirectory: true)
        applications = home.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        safety = UninstallSafety(
            homeDirectory: home,
            applicationFolders: [applications],
            ownBundleIdentifier: "com.supun.MacCleanupAssistant"
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    // MARK: Helpers

    @discardableResult
    private func makeApp(_ name: String, bundleID: String, in folder: URL? = nil) throws -> URL {
        let app = (folder ?? applications).appendingPathComponent("\(name).app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": "1.2",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        try Data(count: 4_000).write(to: contents.appendingPathComponent("MacOS/\(name)"))
        return app
    }

    @discardableResult
    private func makeLeftover(_ relativePath: String, bytes: Int = 1_000) throws -> URL {
        let url = home.appendingPathComponent("Library").appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    private func location(_ label: String) throws -> LeftoverLocation {
        try XCTUnwrap(safety.locations.first { $0.root.lastPathComponent == label })
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// Stands in for the Trash so tests never touch the real one.
    private let deleteInstead: AppUninstaller.Disposer = { url in
        try FileManager.default.removeItem(at: url)
    }

    // MARK: Matching rules

    func testMatchesBundleIdentifierAndItsVariants() throws {
        let prefs = try location("Preferences")
        func match(_ name: String) -> AppLeftover.Match? {
            LeftoverCatalog.match(entryName: name, in: prefs, bundleIdentifier: bundleID, appNames: ["Widget"], otherBundleIdentifiers: [])
        }

        XCTAssertEqual(match("com.example.Widget.plist"), .bundleIdentifier)
        XCTAssertEqual(match("COM.EXAMPLE.WIDGET.plist"), .bundleIdentifier)
        XCTAssertEqual(match("com.example.Widget.helper.plist"), .bundleIdentifier)
        XCTAssertNil(match("com.example.WidgetPro.plist"), "A longer name is a different app")
        XCTAssertNil(match("com.example.plist"))
        XCTAssertNil(match("Widget"), "Settings are only matched by bundle identifier")
    }

    func testNameMatchesAreOnlyForSomeLocationsAndNeverGeneric() throws {
        let support = try location("Application Support")
        XCTAssertEqual(
            LeftoverCatalog.match(entryName: "Widget", in: support, bundleIdentifier: bundleID, appNames: ["Widget"], otherBundleIdentifiers: []),
            .appName
        )
        XCTAssertNil(
            LeftoverCatalog.match(entryName: "Google", in: support, bundleIdentifier: "com.google.Chrome", appNames: ["Google"], otherBundleIdentifiers: []),
            "Vendor folders are shared and never matched by name"
        )
        XCTAssertFalse(AppLeftover.Match.appName.isSelectedByDefault, "Name matches start unselected")
    }

    func testEntriesOfAMoreSpecificInstalledAppAreLeftAlone() throws {
        let caches = try location("Caches")
        let match = LeftoverCatalog.match(
            entryName: "com.example.Widget.Pro",
            in: caches,
            bundleIdentifier: bundleID,
            appNames: ["Widget"],
            otherBundleIdentifiers: ["com.example.Widget.Pro"]
        )
        XCTAssertNil(match)
    }

    func testShortIdentifiersDoNotClaimEverythingWithTheirPrefix() throws {
        let caches = try location("Caches")
        XCTAssertNil(LeftoverCatalog.match(entryName: "com.vendor.other", in: caches, bundleIdentifier: "com.vendor", appNames: [], otherBundleIdentifiers: []))
        XCTAssertEqual(LeftoverCatalog.match(entryName: "com.vendor", in: caches, bundleIdentifier: "com.vendor", appNames: [], otherBundleIdentifiers: []), .bundleIdentifier)
    }

    func testGroupContainersAreMarkedAsShared() throws {
        let groups = try location("Group Containers")
        XCTAssertEqual(
            LeftoverCatalog.match(entryName: "ABCDE12345.com.example.Widget", in: groups, bundleIdentifier: bundleID, appNames: [], otherBundleIdentifiers: []),
            .sharedGroup
        )
        XCTAssertNil(LeftoverCatalog.match(entryName: "ABCDE12345.com.example", in: groups, bundleIdentifier: bundleID, appNames: [], otherBundleIdentifiers: []))
    }

    func testAppleIdentifiersNeverMatch() throws {
        let caches = try location("Caches")
        XCTAssertNil(LeftoverCatalog.match(entryName: "com.apple.Safari", in: caches, bundleIdentifier: "com.apple.Safari", appNames: ["Safari"], otherBundleIdentifiers: []))
    }

    // MARK: Inventory

    func testInventoryListsAppsAndBlocksAppleAndItself() async throws {
        try makeApp("Widget", bundleID: bundleID)
        try makeApp("Pages", bundleID: "com.apple.iWork.Pages")
        try makeApp("Mac Cleanup Assistant", bundleID: "com.supun.MacCleanupAssistant")
        try FileManager.default.createDirectory(at: applications.appendingPathComponent("NotAnApp"), withIntermediateDirectories: true)

        let apps = AppInventory.installedApps(in: [applications], ownBundleIdentifier: "com.supun.MacCleanupAssistant")

        XCTAssertEqual(apps.map(\.name), ["Mac Cleanup Assistant", "Pages", "Widget"])
        let widget = try XCTUnwrap(apps.first { $0.bundleIdentifier == bundleID })
        XCTAssertTrue(widget.canUninstall)
        XCTAssertEqual(widget.version, "1.2")
        XCTAssertNil(widget.size, "Listing is fast: sizes come later")
        XCTAssertFalse(try XCTUnwrap(apps.first { $0.name == "Pages" }).canUninstall)
        XCTAssertFalse(try XCTUnwrap(apps.first { $0.name == "Mac Cleanup Assistant" }).canUninstall)
    }

    func testSizesAreMeasuredAfterListing() async throws {
        try makeApp("Widget", bundleID: bundleID)
        let apps = AppInventory.installedApps(in: [applications])
        let recorder = SizeRecorder()

        await AppInventory.measureSizes(of: apps) { id, size in recorder.record(id, size) }

        let app = try XCTUnwrap(apps.first)
        let size = try XCTUnwrap(recorder.sizes[app.id])
        XCTAssertGreaterThanOrEqual(size, 4_000)
    }

    func testFindsLeftoversWithoutTouchingUnrelatedFiles() async throws {
        try makeApp("Widget", bundleID: bundleID)
        let support = try makeLeftover("Application Support/com.example.Widget/state.db", bytes: 8_000)
        let named = try makeLeftover("Application Support/Widget/notes.txt")
        let cache = try makeLeftover("Caches/com.example.Widget/blob")
        let prefs = try makeLeftover("Preferences/com.example.Widget.plist")
        let saved = try makeLeftover("Saved Application State/com.example.Widget.savedState/window.data")
        let unrelated = try makeLeftover("Application Support/com.example.Other/keep.db")
        let documents = home.appendingPathComponent("Documents/com.example.Widget.plist")
        try FileManager.default.createDirectory(at: documents.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 100).write(to: documents)

        let installed = AppInventory.installedApps(in: [applications])
        let app = try XCTUnwrap(installed.first)
        let leftovers = AppInventory.leftovers(for: app, otherBundleIdentifiers: [], safety: safety)
        let paths = Set(leftovers.map { $0.url.resolvingSymlinksInPath().path })

        func has(_ url: URL) -> Bool { paths.contains(url.deletingLastPathComponent().resolvingSymlinksInPath().path) || paths.contains(url.resolvingSymlinksInPath().path) }
        XCTAssertTrue(has(support))
        XCTAssertTrue(has(named))
        XCTAssertTrue(has(cache))
        XCTAssertTrue(has(prefs))
        XCTAssertTrue(has(saved))
        XCTAssertFalse(has(unrelated))
        XCTAssertFalse(has(documents))
        XCTAssertEqual(leftovers.first { $0.url.lastPathComponent == "Widget" }?.match, .appName)
        XCTAssertEqual(leftovers.first?.url.lastPathComponent, "com.example.Widget", "Largest first")
        XCTAssertTrue(exists(support), "Finding leftovers must never remove anything")
    }

    // MARK: Uninstall

    func testUninstallRemovesAppAndChosenLeftoversOnly() async throws {
        let appURL = try makeApp("Widget", bundleID: bundleID)
        let cache = try makeLeftover("Caches/com.example.Widget/blob")
        let prefs = try makeLeftover("Preferences/com.example.Widget.plist")

        let installed = AppInventory.installedApps(in: [applications])
        let app = try XCTUnwrap(installed.first)
        let leftovers = AppInventory.leftovers(for: app, otherBundleIdentifiers: [], safety: safety)
        let chosen = leftovers.filter { $0.location.root.lastPathComponent == "Caches" }

        let result = AppUninstaller.uninstall(app, leftovers: chosen, otherBundleIdentifiers: [], safety: safety, dispose: deleteInstead)

        XCTAssertTrue(result.appRemoved)
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.itemsMoved, 2)
        XCTAssertFalse(exists(appURL))
        XCTAssertFalse(exists(cache))
        XCTAssertTrue(exists(prefs), "Unchosen leftovers stay")
    }

    func testUninstallRefusesForgedLeftovers() async throws {
        try makeApp("Widget", bundleID: bundleID)
        let documents = home.appendingPathComponent("Documents/com.example.Widget.plist")
        try FileManager.default.createDirectory(at: documents.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 100).write(to: documents)
        let unrelated = try makeLeftover("Caches/com.example.Other")

        let installed = AppInventory.installedApps(in: [applications])
        let app = try XCTUnwrap(installed.first)
        let caches = try location("Caches")
        let forged = [
            AppLeftover(url: documents, location: caches, match: .bundleIdentifier, size: 100, fileCount: 1),
            AppLeftover(url: unrelated, location: caches, match: .bundleIdentifier, size: 100, fileCount: 1),
        ]

        let result = AppUninstaller.uninstall(app, leftovers: forged, otherBundleIdentifiers: [], safety: safety, dispose: deleteInstead)

        XCTAssertTrue(exists(documents))
        XCTAssertTrue(exists(unrelated))
        XCTAssertEqual(result.failures.count, 2)
    }

    func testBlockedOrReplacedAppIsNotRemovedAndLeftoversStay() async throws {
        let appURL = try makeApp("Widget", bundleID: bundleID)
        let cache = try makeLeftover("Caches/com.example.Widget/blob")
        let installed = AppInventory.installedApps(in: [applications])
        let app = try XCTUnwrap(installed.first)
        let leftovers = AppInventory.leftovers(for: app, otherBundleIdentifiers: [], safety: safety)

        // Replaced by a different app after it was listed.
        try FileManager.default.removeItem(at: appURL)
        try makeApp("Widget", bundleID: "com.example.Different")

        let result = AppUninstaller.uninstall(app, leftovers: leftovers, otherBundleIdentifiers: [], safety: safety, dispose: deleteInstead)

        XCTAssertFalse(result.appRemoved)
        XCTAssertTrue(exists(appURL))
        XCTAssertTrue(exists(cache), "Leftovers stay when the app itself wasn't removed")
    }

    func testAppOutsideApplicationsFoldersIsRefused() throws {
        let elsewhere = home.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let url = try makeApp("Widget", bundleID: bundleID, in: elsewhere)
        let app = AppInventory.describe(url)

        XCTAssertThrowsError(try safety.validateApp(app))
    }

    // MARK: Cleanup engine is unchanged by the uninstaller

    func testCleanupPolicyStillProtectsAppData() {
        let policy = SafetyPolicy(homeDirectory: home)
        XCTAssertTrue(policy.isProtected(home.appendingPathComponent("Library/Application Support/com.example.Widget")))
        XCTAssertTrue(policy.isProtected(home.appendingPathComponent("Library/Preferences/com.example.Widget.plist")))
        XCTAssertTrue(policy.isProtected(URL(fileURLWithPath: "/Applications/Widget.app")))
    }
}

private final class SizeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL: Int64] = [:]

    var sizes: [URL: Int64] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    func record(_ id: URL, _ size: Int64) {
        lock.lock(); defer { lock.unlock() }
        storage[id] = size
    }
}
