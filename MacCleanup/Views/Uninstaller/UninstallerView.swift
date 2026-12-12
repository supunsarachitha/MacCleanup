import SwiftUI
import AppKit

/// Lists installed apps and removes one together with the files it left around the Mac.
struct UninstallerView: View {
    @Environment(UninstallerViewModel.self) private var model

    var body: some View {
        @Bindable var model = model

        HStack(spacing: 0) {
            AppListPane()
                .frame(width: 300)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { model.loadAppsIfNeeded() }
        .alert(model.confirmationTitle, isPresented: $model.isConfirming) {
            Button("Cancel", role: .cancel) { model.cancelConfirmation() }
            Button("Move to Trash", role: .destructive) { model.confirmUninstall() }
        } message: {
            Text(model.confirmationMessage)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let app = model.selectedApp {
            AppDetailPane(app: app)
        } else if let result = model.lastResult {
            UninstallResultView(result: result)
        } else {
            ContentUnavailableView(
                "Choose an app",
                systemImage: "xmark.app",
                description: Text("Pick an app to see its size and the settings, caches and temporary files it keeps elsewhere on your Mac.")
            )
        }
    }
}

// MARK: - App list

private struct AppListPane: View {
    @Environment(UninstallerViewModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Uninstaller")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                    Spacer()
                    Button {
                        model.reloadApps()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Reload the list of apps")
                    .disabled(model.isLoading || model.isUninstalling)
                }
                TextField("Search apps", text: $model.searchText)
                    .textFieldStyle(.roundedBorder)
            }
            .padding(16)

            Divider()

            switch model.listState {
            case .notLoaded, .loading:
                VStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                    Text("Reading installed apps…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)

            case .loaded:
                if model.filteredApps.isEmpty {
                    ContentUnavailableView.search(text: model.searchText)
                } else {
                    List(selection: Binding(
                        get: { model.selectedAppID },
                        set: { model.select($0) }
                    )) {
                        ForEach(model.filteredApps) { app in
                            AppRow(app: app).tag(app.id)
                        }
                    }
                    .listStyle(.inset)
                    .disabled(model.isUninstalling)
                }

                Text("\(model.apps.count) apps in Applications")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
    }
}

private struct AppRow: View {
    let app: InstalledApp

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(url: app.url, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .lineLimit(1)
                if let version = app.version {
                    Text(version)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if !app.canUninstall {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(app.blockedReason ?? "")
            }
            Text(app.size.map(ByteFormat.string) ?? "…")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
        .opacity(app.canUninstall ? 1 : 0.6)
        .accessibilityElement(children: .combine)
    }
}

struct AppIcon: View {
    let url: URL
    var size: CGFloat = 32

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Details

private struct AppDetailPane: View {
    @Environment(UninstallerViewModel.self) private var model
    let app: InstalledApp

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header

                    if let reason = app.blockedReason {
                        notice(reason, symbol: "lock.fill")
                    }
                    if let warning = model.runningWarning {
                        notice(warning, symbol: "exclamationmark.triangle.fill")
                    }

                    if app.canUninstall {
                        filesSection
                    }
                }
                .padding(24)
            }

            if app.canUninstall {
                actionBar
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            AppIcon(url: app.url, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                Text([app.version.map { "Version \($0)" }, app.bundleIdentifier].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text((app.url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
        }
    }

    private func notice(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
    }

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Moved to the Trash")
                    .font(.headline)
                Spacer()
                if !model.leftovers.isEmpty {
                    Button("Select All") { model.chooseAllLeftovers() }
                        .buttonStyle(.link)
                    Button("Select None") { model.chooseNoLeftovers() }
                        .buttonStyle(.link)
                }
            }

            VStack(spacing: 0) {
                // The app itself is always part of an uninstall.
                FileRow(
                    isOn: .constant(true),
                    isToggleEnabled: false,
                    symbolName: "app",
                    iconURL: app.url,
                    title: app.url.lastPathComponent,
                    badge: "App",
                    path: (app.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,
                    note: nil,
                    size: app.size,
                    reveal: { model.revealInFinder(app.url) }
                )

                if model.isFindingLeftovers {
                    Divider()
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Looking for related files…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 12)
                } else if model.leftovers.isEmpty {
                    Divider()
                    Text("No related files found.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                }

                ForEach(model.leftovers) { leftover in
                    Divider()
                    FileRow(
                        isOn: Binding(
                            get: { model.isChosen(leftover.id) },
                            set: { model.setChosen($0, for: leftover.id) }
                        ),
                        isToggleEnabled: true,
                        symbolName: symbol(for: leftover),
                        iconURL: nil,
                        title: leftover.url.lastPathComponent,
                        badge: leftover.location.label,
                        path: (leftover.location.root.path as NSString).abbreviatingWithTildeInPath,
                        note: leftover.match.note,
                        size: leftover.size,
                        reveal: { model.revealInFinder(leftover.url) }
                    )
                }
            }
            .padding(.horizontal, 16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08))
            }

            Text("Items found by name only, and containers shared with other apps, start unselected. Everything goes to the Trash, so you can put it back.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func symbol(for leftover: AppLeftover) -> String {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: leftover.url.path, isDirectory: &isDirectory)
        return isDirectory.boolValue ? "folder" : "doc"
    }

    private var actionBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("To the Trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(ByteFormat.string(model.bytesToTrash))
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            Spacer()
            if model.isUninstalling {
                ProgressView().controlSize(.small)
            }
            Button("Uninstall…") { model.requestUninstall() }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(!model.canUninstall)
                .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct FileRow: View {
    @Binding var isOn: Bool
    let isToggleEnabled: Bool
    let symbolName: String
    /// Shows this file's Finder icon instead of the symbol (used for the app itself).
    let iconURL: URL?
    let title: String
    let badge: String
    let path: String
    let note: String?
    /// Nil while the size is still being measured.
    let size: Int64?
    let reveal: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!isToggleEnabled)

            if let iconURL {
                AppIcon(url: iconURL, size: 20)
            } else {
                Image(systemName: symbolName)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Spacer(minLength: 8)

            Text(size.map(ByteFormat.string) ?? "Measuring…")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button(action: reveal) {
                Image(systemName: "magnifyingglass.circle")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show \(title) in Finder")
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Result

private struct UninstallResultView: View {
    @Environment(UninstallerViewModel.self) private var model
    let result: UninstallResult

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: result.appRemoved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(result.appRemoved ? Color.green : Color.orange)
                    .accessibilityHidden(true)
                    .padding(.top, 40)

                Text(result.appRemoved ? "\(result.appName) was moved to the Trash" : "\(result.appName) wasn't removed")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)

                if result.appRemoved {
                    HStack(spacing: 14) {
                        StatTile(title: "Moved to Trash", value: ByteFormat.string(result.bytesMoved), symbolName: "trash")
                        StatTile(title: "Items", value: result.itemsMoved.formatted(), symbolName: "doc.on.doc")
                    }
                    .frame(maxWidth: 480)

                    Text("Empty the Trash to free the space. Until then you can put everything back from the Trash.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                }

                if !result.failures.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(
                            "\(result.failures.count) \(result.failures.count == 1 ? "item was" : "items were") left in place",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.orange)
                        ForEach(result.failures.prefix(25)) { failure in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(failure.itemName).font(.callout.weight(.medium))
                                Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: 480, alignment: .leading)
                    .cardStyle()
                }

                Button("Done") { model.dismissResult() }
                    .controlSize(.large)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }
}
