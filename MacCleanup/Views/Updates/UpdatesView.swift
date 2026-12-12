import SwiftUI

/// Lists installed apps that have a newer version. Goes online only when the user presses the button.
struct UpdatesView: View {
    @Environment(UpdatesViewModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                switch model.phase {
                case .idle:
                    privacyNote
                case .listingApps, .checking:
                    progress
                case .finished:
                    results
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Software Updates")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isChecking {
                Button("Stop") { model.cancel() }
                    .controlSize(.large)
            } else {
                Button {
                    model.check()
                } label: {
                    Label("Check for Updates", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("u", modifiers: [.command, .shift])
            }
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .idle:
            return "See which of your apps have a newer version."
        case .listingApps, .checking:
            return "Checking…"
        case .finished(let date):
            let count = model.available.count
            let summary: String
            if count > 0 {
                summary = "\(count) \(count == 1 ? "update" : "updates") available"
            } else if model.upToDate.isEmpty {
                summary = "None of your apps could be checked"
            } else {
                summary = "All checked apps are up to date"
            }
            return "\(summary) · checked \(date.formatted(date: .omitted, time: .shortened))"
        }
    }

    private var privacyNote: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Online only when you ask", systemImage: "network")
                .font(.headline)
            Text("Pressing Check for Updates asks Apple's App Store about apps installed from it, reads the update feed an app publishes itself (Sparkle), and asks Homebrew if it's installed. Only app identifiers and versions are involved. Nothing is checked in the background, and nothing is downloaded or installed.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    @ViewBuilder
    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .checking(let done, let total) = model.phase, total > 0 {
                ProgressView(value: Double(done), total: Double(total))
                Text("Checked \(done) of \(total) apps")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                ProgressView()
                Text("Reading installed apps…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
        .cardStyle()
    }

    // MARK: Results

    private var intelHomebrewNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Homebrew wasn't checked", systemImage: "info.circle")
                .font(.headline)
            Text("This Mac has the Intel version of Homebrew, which needs Rosetta and won't work in macOS 28. To include Homebrew apps here, install Homebrew for Apple silicon from brew.sh and reinstall your apps with it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    @ViewBuilder
    private var results: some View {
        if model.available.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: model.upToDate.isEmpty ? "questionmark.circle.fill" : "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(model.upToDate.isEmpty ? Color.secondary : Color.green)
                    .accessibilityHidden(true)
                Text(model.upToDate.isEmpty
                     ? "No app here has an update source this tool can read. Open \"couldn't be checked\" below to see why."
                     : "No updates found for the apps that could be checked.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Updates Available")
                    .font(.headline)
                VStack(spacing: 0) {
                    ForEach(Array(model.available.enumerated()), id: \.element.id) { index, status in
                        if index > 0 { Divider() }
                        UpdateRow(status: status)
                    }
                }
                .padding(.horizontal, 16)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08))
                }
            }
        }

        if model.skippedIntelHomebrew {
            intelHomebrewNote
        }

        if !model.upToDate.isEmpty {
            StatusGroup(title: "\(model.upToDate.count) up to date", statuses: model.upToDate)
        }
        if !model.unchecked.isEmpty {
            StatusGroup(title: "\(model.unchecked.count) couldn't be checked", statuses: model.unchecked)
        }
    }
}

private struct UpdateRow: View {
    @Environment(UpdatesViewModel.self) private var model
    let status: AppUpdateStatus

    var body: some View {
        if case .updateAvailable(let latest, let source, let action) = status.state {
            HStack(spacing: 12) {
                AppIcon(url: status.app.url, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(status.app.name)
                            .font(.headline)
                        Text(source.rawValue)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                    Text("\(status.installedVersion ?? "?")  →  \(latest)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if case .command(let command) = action {
                        Text(command)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
                actionButton(action)
            }
            .padding(.vertical, 10)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private func actionButton(_ action: UpdateAction) -> some View {
        switch action {
        case .openURL:
            Button("Open App Store") { model.perform(action, for: status.app) }
        case .openApp:
            Button("Open App") { model.perform(action, for: status.app) }
                .help("This app updates itself. Look for Check for Updates in its app menu.")
        case .command(let command):
            Button(model.copiedCommand == command ? "Copied" : "Copy Command") {
                model.perform(action, for: status.app)
            }
            .help("Copies the Homebrew command. Paste it into Terminal to update.")
        }
    }
}

/// A collapsed list of apps with the same outcome.
private struct StatusGroup: View {
    let title: String
    let statuses: [AppUpdateStatus]

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(statuses) { status in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        AppIcon(url: status.app.url, size: 18)
                        Text(status.app.name)
                            .font(.callout)
                        if let version = status.installedVersion {
                            Text(version)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(detail(for: status))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Text(title)
                .font(.callout.weight(.medium))
        }
        .cardStyle()
    }

    private func detail(for status: AppUpdateStatus) -> String {
        switch status.state {
        case .upToDate(let source): return "Latest · \(source.rawValue)"
        case .notCheckable(let reason), .failed(let reason): return reason
        case .updateAvailable: return ""
        }
    }
}
