import AppKit
import Observation

/// Drives the Updates screen. Nothing goes online until `check()` is called from the button.
@MainActor
@Observable
final class UpdatesViewModel {
    enum Phase: Equatable {
        case idle
        case listingApps
        case checking(done: Int, total: Int)
        case finished(Date)
    }

    private(set) var phase: Phase = .idle
    private(set) var statuses: [AppUpdateStatus] = []
    /// The last check left Homebrew out because it's the Intel build on an Apple silicon Mac.
    private(set) var skippedIntelHomebrew = false
    /// The command most recently copied, so its button can say "Copied".
    private(set) var copiedCommand: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let makeChecker: @Sendable () -> UpdateChecker

    init(makeChecker: @escaping @Sendable () -> UpdateChecker = { UpdateChecker.live() }) {
        self.makeChecker = makeChecker
    }

    // MARK: Derived values

    var isChecking: Bool {
        switch phase {
        case .listingApps, .checking: return true
        case .idle, .finished: return false
        }
    }

    var available: [AppUpdateStatus] {
        statuses.filter(\.hasUpdate)
    }

    var upToDate: [AppUpdateStatus] {
        statuses.filter(\.isUpToDate)
    }

    var unchecked: [AppUpdateStatus] {
        statuses.filter { !$0.hasUpdate && !$0.isUpToDate }
    }

    // MARK: Checking

    func check() {
        guard !isChecking else { return }
        phase = .listingApps
        copiedCommand = nil
        let checker = makeChecker()
        skippedIntelHomebrew = checker.skipsIntelHomebrew

        task = Task { [weak self] in
            let apps = await Task.detached(priority: .userInitiated) {
                AppInventory.installedApps()
            }.value
            guard !Task.isCancelled else { self?.finishCancelled(); return }
            self?.phase = .checking(done: 0, total: apps.count)

            let results = await checker.check(apps) { done in
                Task { @MainActor in self?.receive(done: done, total: apps.count) }
            }
            guard !Task.isCancelled else { self?.finishCancelled(); return }
            self?.finish(with: results)
        }
    }

    func cancel() {
        task?.cancel()
    }

    private func receive(done: Int, total: Int) {
        guard case .checking(let current, _) = phase, done >= current else { return }
        phase = .checking(done: done, total: total)
    }

    private func finish(with results: [AppUpdateStatus]) {
        // Updates first, then by name.
        statuses = results.sorted {
            if $0.hasUpdate != $1.hasUpdate { return $0.hasUpdate }
            return $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending
        }
        phase = .finished(Date())
        task = nil
    }

    private func finishCancelled() {
        phase = statuses.isEmpty ? .idle : .finished(Date())
        task = nil
    }

    // MARK: Acting on an update

    func perform(_ action: UpdateAction, for app: InstalledApp) {
        switch action {
        case .openURL(let url):
            NSWorkspace.shared.open(url)
        case .openApp:
            NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        case .command(let command):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            copiedCommand = command
        }
    }
}
