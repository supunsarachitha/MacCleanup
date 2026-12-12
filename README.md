<div align="center">

<img src="docs/assets/mac-cleanup-icon-128.png" alt="Mac Cleanup Assistant icon" width="112" height="112">

# Mac Cleanup Assistant

**Find what's taking up space. Review every item. Nothing is removed until you confirm.**

A native SwiftUI utility for macOS that scans well-known cleanup locations, shows exactly what it found, and cleans only what you approve.

[![Build](https://github.com/supunsarachitha/MacCleanup/actions/workflows/swift.yml/badge.svg)](https://github.com/supunsarachitha/MacCleanup/actions/workflows/swift.yml)
[![Release](https://img.shields.io/github/v/release/supunsarachitha/MacCleanup?label=release)](https://github.com/supunsarachitha/MacCleanup/releases/latest)
![Platform](https://img.shields.io/badge/macOS-14%2B-lightgrey?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=white)
![Dependencies](https://img.shields.io/badge/dependencies-none-brightgreen)

[**Download**](https://github.com/supunsarachitha/MacCleanup/releases/latest) ·
[Project site](https://supunsarachitha.github.io/MacCleanup/) ·
[Report an issue](https://github.com/supunsarachitha/MacCleanup/issues)

</div>

<br>

<img src="docs/assets/screenshots/overview-results.png" alt="Mac Cleanup Assistant showing the potential cleanup per category with a total recoverable size" width="860">

---

## Highlights

- **Read-only scan.** Scanning lists folders and reads file attributes. It has no code path that changes anything.
- **Review before you delete.** Every category shows its location, size, file count and a short preview.
- **Explicit confirmation.** A dialog shows the exact size, category count and file count. Nothing happens until you press **Delete**.
- **Safety policy, checked twice.** Protected folders and system locations are refused at scan time and again immediately before each removal.
- **Your own files go to the Trash.** Downloads and Xcode Archives are moved to the Trash, so a mistake can be undone.
- **App uninstaller.** Removes an app together with the settings, caches, containers, saved state, logs and temporary files it left around your Mac. Everything goes to the Trash.
- **Update check.** Shows which apps have a newer version, from the App Store, the app's own update feed or Homebrew.
- **Native and private.** Pure SwiftUI, no third-party dependencies. Online only when you press **Check for Updates**.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/overview-idle.png" alt="Start screen with the Scan System button and the Downloads age setting"></td>
    <td width="50%"><img src="docs/assets/screenshots/review-details.png" alt="Review Details listing every category with its size and a checkbox"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Scan</b>: read-only, nothing changes</sub></td>
    <td align="center"><sub><b>Review</b>: expand any category, choose what to clean</sub></td>
  </tr>
</table>

<sub>Screenshots show a scan of a developer Mac; your sizes and categories will differ.</sub>

## Install

### Download the app

1. Download **Mac-Cleanup-Assistant.dmg** from the [latest release](https://github.com/supunsarachitha/MacCleanup/releases/latest).
2. Open the DMG and drag **Mac Cleanup Assistant** to **Applications**.
3. On first launch, right-click the app and choose **Open**.

> [!NOTE]
> The released build is ad-hoc signed and not notarized, so macOS Gatekeeper asks you to confirm the first launch. If the app is blocked, open **System Settings → Privacy & Security** and choose **Open Anyway**. If you'd rather not run an unnotarized binary, build it from source below.

### Build from source

Requirements: macOS 14 Sonoma or newer and Xcode 16 or newer.

**In Xcode**

1. Open `MacCleanup.xcodeproj`.
2. Select the **MacCleanup** scheme and **My Mac**.
3. Press **⌘R**.

**From the terminal**

```sh
# Build
xcodebuild -project MacCleanup.xcodeproj -scheme MacCleanup -configuration Release build

# Test
xcodebuild -project MacCleanup.xcodeproj -scheme MacCleanup -destination 'platform=macOS' test

# Build a drag-to-Applications installer (writes build/installer/Mac-Cleanup-Assistant.dmg)
./scripts/build-installer.sh
```

The project is ad-hoc signed (`CODE_SIGN_IDENTITY = -`), which is enough to run it on the Mac that built it. To distribute your own build, set your team and signing identity in **Signing & Capabilities** and notarize the app.

## How it works

```
Scan  →  Review  →  Select  →  Confirm  →  Clean  →  Results
```

| Step | What happens |
|---|---|
| **Scan** | **Scan System** (⌘R) reads the cleanup locations and measures them. Nothing is changed. |
| **Review** | The summary lists each category with its size and file count, plus the total you'd recover. **Review Details** expands every category into its location and a short preview (never thousands of rows). |
| **Select** | Every category has a checkbox. Items that are your own files (Downloads, Xcode Archives) start unchecked. |
| **Confirm** | **Clean Selected** opens a dialog with the size, category count and file count. Nothing is removed until **Delete** is pressed. |
| **Clean** | Cleanup runs with live progress and a **Stop** button. |
| **Results** | The results screen reports space recovered, files removed and time taken. |

## Cleanup categories

| Category | Location | How it's cleaned |
|---|---|---|
| User Cache | `~/Library/Caches` (minus the browser and Homebrew folders below) | Deleted |
| Logs | `~/Library/Logs` | Deleted |
| Temporary Files | `/private/tmp`, `/private/var/tmp` and your private temporary folder (`$TMPDIR`): your own items untouched for 3+ days | Deleted |
| Safari Cache | `~/Library/Caches/com.apple.Safari` | Deleted |
| Chrome Cache | `~/Library/Caches/Google/Chrome` | Deleted |
| Firefox Cache | `~/Library/Caches/Firefox/Profiles` | Deleted |
| Trash | `~/.Trash` | Deleted |
| Xcode Derived Data | `~/Library/Developer/Xcode/DerivedData` | Deleted |
| Xcode Archives | `~/Library/Developer/Xcode/Archives` | **Moved to Trash** |
| Homebrew Downloads | `~/Library/Caches/Homebrew/downloads` and `/Cask` | Deleted |
| Docker | Stopped containers, dangling images, unused build cache | `docker … prune` |
| Downloads older than N days | `~/Downloads` (N is 30 by default; change it in Settings) | **Moved to Trash** |

Only the *direct children* of those folders are removed; the folders themselves stay. Sizes are allocated disk space, which is what you actually get back. Docker figures are estimates reported by the Docker CLI.

## App uninstaller

Open **Uninstaller** in the sidebar to remove an app and what it left behind.

1. The list shows every app in `/Applications` and `~/Applications` with its version and size. Search by name or bundle identifier.
2. Pick an app to see the related files found for it. Use the magnifier on any row to show it in Finder.
3. Press **Uninstall…** and confirm. The app and the selected files are **moved to the Trash**, so you can put them back until you empty it.

Related files are looked for directly inside these folders:

| Where | What |
|---|---|
| `~/Library/Application Support`, `Caches`, `Logs` | App data, caches and logs |
| `~/Library/Preferences`, `Preferences/ByHost` | Settings (`.plist`) |
| `~/Library/Containers`, `Group Containers` | Sandboxed app data |
| `~/Library/Saved Application State` | Window state |
| `~/Library/HTTPStorages`, `WebKit` | Web data and cookies |
| `~/Library/LaunchAgents`, `Application Scripts` | Login items and scripts |
| `/var/folders/…/T` and `/var/folders/…/C` | The app's temporary and cache folders |

How an item is linked to the app decides whether it starts selected:

- **Named after the bundle identifier** (`com.example.App`, `com.example.App.plist`, `com.example.App.helper`): selected.
- **Named exactly like the app** (in Application Support, Caches and Logs): shown but not selected, because another app could use the same name. Generic names such as "Google" or "Adobe" are never matched.
- **Group containers** (`TEAMID.com.example.App`): shown but not selected, because a developer can share them between apps.

Apple apps, Mac Cleanup Assistant itself, apps that belong to the system or another user, and apps without a bundle identifier are listed but can't be uninstalled here. An app that is open has to be quit first.

## Software updates

Open **Updates** in the sidebar and press **Check for Updates** (⇧⌘U). The app lists every app in `/Applications` and `~/Applications` and checks each one with the best source it has:

| Source | Used for | How |
|---|---|---|
| **App Store** | Apps installed from the Mac App Store (they carry a `_MASReceipt`) | Apple's public lookup, `itunes.apple.com/lookup?bundleId=…`, for your region |
| **Developer** | Apps with a Sparkle update feed (`SUFeedURL`, https only) | Reads the feed; beta channels and releases that need a newer macOS are skipped |
| **Homebrew** | Apps installed as Homebrew casks, if Homebrew is installed | `brew outdated --cask`, matched to the app; ignored when the app already updated itself. Uses the version data Homebrew already has and never updates Homebrew itself. On Apple silicon, an Intel-only Homebrew (`/usr/local`) is skipped with a note, because it needs Rosetta |

Results are grouped as **Updates Available**, **Up to date** and **Couldn't check** (with the reason, for example Apple apps that update with macOS). For each update you can open the App Store page, open the app so it updates itself, or copy the `brew upgrade --cask …` command. MacCleanup never downloads or installs anything.

**Privacy:** nothing goes online until you press the button, and nothing is checked in the background. Only bundle identifiers are sent to Apple, and an app's own feed is fetched from the address the app itself lists.

## Safety

| Guarantee | How |
|---|---|
| **Scan is read-only** | `ScanManager` only lists folders and reads file attributes. |
| **Two-step removal** | `CleanupManager` starts only from the confirmation dialog's **Delete** button. |
| **Policy checked twice** | `SafetyPolicy` runs at scan time and again right before each item is removed. It refuses anything that isn't a direct child of the category's folder, anything inside Desktop, Documents, Pictures, Movies, Music, iCloud Drive, Mail, Messages, Keychains or Application Support, any Photos/Music/TV/Final Cut library, and system locations. |
| **Symlinks are never followed** | A link inside a cache can't lead the cleanup into your documents. |
| **Stale items are skipped** | Downloads and temp files are re-checked right before removal; anything modified since the scan is left alone. |
| **Reversible for your files** | Downloads and Xcode Archives are moved to the Trash. |
| **Docker volumes are never pruned** | Only containers, dangling images and build cache are considered. |
| **Failures don't abort the run** | Problems are reported per item. |
| **Uninstaller has its own, narrower rules** | `UninstallSafety` only accepts an app bundle directly inside an Applications folder whose bundle identifier still matches, and leftovers directly inside the folders above whose names still match the app. Personal folders, media libraries and system locations are refused. The app is moved first; if that fails, its files are left alone. |

### Permissions and sandboxing

A disk cleaner has to read and delete files across the user's Library, so the App Sandbox is intentionally **off** (a sandboxed app can only touch its own container). Release builds enable the Hardened Runtime. The app requests no permissions up front.

Two macOS-protected locations (the Trash and Safari's cache) can only be read with **Full Disk Access**. That's optional: without it those rows show "Needs Full Disk Access" and everything else works. The first scan of Downloads triggers macOS's standard "Downloads folder" prompt.

## Project structure

```
MacCleanup/
├── App/MacCleanupApp.swift          Entry point, window, Cleanup menu, Settings scene
├── Models/
│   ├── FileCategory.swift           What a category is (data, not behaviour)
│   ├── ItemFilter.swift             Which children of a folder qualify
│   ├── ScanResult.swift             ScannedItem, SampleEntry, CategoryScanResult
│   ├── AppUninstall.swift           InstalledApp, AppLeftover, UninstallResult
│   ├── AppUpdate.swift              AppUpdateStatus, UpdateSource, UpdateAction
│   └── CleanupResult.swift          CleanupProgress, CleanupFailure, CleanupResult
├── Services/
│   ├── CategoryCatalog.swift        The list of categories (add new ones here)
│   ├── ScanManager.swift            Read-only concurrent scan
│   ├── CleanupManager.swift         Confirmed removal with progress
│   ├── StorageAnalyzer.swift        Disk-usage measurement
│   ├── SafetyPolicy.swift           What may never be removed
│   ├── DockerService.swift          Docker CLI estimate and prune
│   ├── AppInventory.swift           Installed apps and their leftovers (read-only)
│   ├── LeftoverLocations.swift      Where leftovers live and how they are matched
│   ├── AppUninstaller.swift         UninstallSafety and the move to the Trash
│   ├── UpdateSources.swift          App Store, Sparkle and Homebrew parsing, version comparison
│   └── UpdateChecker.swift          Runs the update check (only when asked)
├── ViewModels/
│   ├── CleanupViewModel.swift       Cleanup workflow state machine (MVVM)
│   ├── UninstallerViewModel.swift   Uninstaller workflow
│   └── UpdatesViewModel.swift       Update check workflow
├── Views/                           SwiftUI screens and components
└── Support/                         Byte/duration formatting, CommandRunner
MacCleanupTests/
├── CleanupEngineTests.swift
├── AppUninstallerTests.swift
└── UpdateCheckerTests.swift
```

## Contributing

Issues and pull requests are welcome. Before opening a pull request, run the test suite (see [Build from source](#build-from-source)); CI runs the same build and tests on every push and pull request.

### Adding a category

1. Add a case to `FileCategory.ID`.
2. Add one `FileCategory(...)` entry to `CategoryCatalog.categories(configuration:)` with its folder(s), a filter, and a disposal (`deletePermanently` or `moveToTrash`).

The scan, cleanup, safety checks, summary and review screens pick it up with no further changes. `CleanupEngineTests` asserts that no catalog entry points at a protected location.

## Known limitations

- Homebrew uses `~/Library/Caches/Homebrew`; a custom `HOMEBREW_CACHE` isn't detected.
- Only the current user's Trash is emptied, not per-volume trashes.
- Docker Desktop may not shrink its disk image immediately after a prune.
- The uninstaller looks at the current user's folders only. Files an installer put in `/Library` (system-wide launch daemons, kernel or system extensions) are not removed; use the developer's own uninstaller for those.
- Apps inside subfolders of Applications (for example `/Applications/Utilities`) are not listed.
- Update checks can't see apps that use their own private updater (for example Google's or Microsoft's) unless they were installed with Homebrew.
- Homebrew results are only as fresh as its last `brew update`.
