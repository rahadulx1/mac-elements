# Network speed, free storage, and Junk Cleaner: design

Date: 2026-12-19

## Intent

Elements is the owner's personal macOS menu bar utility (Swift, SwiftUI, no dependencies, macOS 14+). This change adds two features:

1. **Two new menu bar stats:** live internet speed and the free space left on the main disk.
2. **A Junk Cleaner page** in the main window. The owner wants it to be "world class": it should reclaim as much disk space as possible by deleting every unnecessary file, and it must never delete system files.

A Rust rewrite was considered and rejected. Idle CPU is already about 0%, the hot paths are system calls that Rust would make too, and a rewrite would lose SwiftUI. Elements stays in Swift.

## Goals

- The menu bar can show download and upload speed, and the free disk space, using the existing checkbox and icon pattern.
- The Junk Cleaner finds everything that can be regenerated or is no longer used, in the user account and in the shared admin locations, shows the size of each category, and removes what the user selects.
- One admin password prompt per clean covers every admin-level item.

## Non-goals

- Speed tests that download or upload data. The speed stat is the live throughput of the traffic already happening.
- A privileged background helper (approach C). The local signing identity makes it unreliable.
- Large or duplicate file finders, app uninstaller, malware scanning, and memory "cleaning".
- Scheduled or automatic cleaning. Cleaning only happens when the user clicks.

## Anti-goals (a failure even if it works)

- Deleting or modifying anything under `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`, `/Library/Apple`, any `.app` bundle's contents, or anything SIP-protected.
- Language-file stripping or universal-binary thinning. Both break code signatures.
- Deleting user documents, iOS/iPadOS device backups, Photos libraries, Mail messages (only the attachment caches), Keychains, preferences (`*.plist` in `~/Library/Preferences`), or app data in `Application Support` other than the explicit, opt-in "leftovers" category.
- Crashing a running app or logging the user out of a service as a side effect.
- Silently following a symlink out of an allowed location.

## Approaches considered

- **A. User account only, no password.** Safe, but it can't reach shared caches, shared logs, installers/updates, or Time Machine local snapshots.
- **B. A plus admin-level items, with one standard macOS password prompt per clean.** **Chosen.** It reaches about everything safe to reach, and it needs no extra installed component.
- **C. A privileged background helper (SMAppService daemon).** It never prompts, but it is unreliable with a local signing certificate and adds a lot of moving parts. Rejected.

## Part 1: menu bar stats

These are added to `Metric` in `SystemStatsKit` as two new cases: `network` and `storage`. They are listed after `power`.

### Internet speed (`network`)

- Source: the `getifaddrs` `AF_LINK` entries with `if_data.ifi_ibytes` / `ifi_obytes`, summed over interfaces that are up and not loopback (`lo*`). Tunnel and bridge interfaces (`utun*`, `bridge*`, `awdl*`, `llw*`, `gif*`, `stf*`, `ap*`) are excluded so VPN traffic is not counted twice.
- Rate = byte delta ÷ elapsed time between samples, measured with a monotonic clock, not the 2 s nominal interval. A counter that goes backwards (interface reset or 32-bit wrap) gives a delta of 0 for that interface.
- These are pure functions, with tests: `networkRate(from:to:seconds:)` and the interface filter.
- Snapshot fields: `downloadBytesPerSec`, `uploadBytesPerSec` (Double?).
- Panel row: "Internet speed" with a value like `↓ 2.4 MB/s  ↑ 120 KB/s`.
- Menu bar: the icon `arrow.up.arrow.down`, and the value is the two rates stacked (↑ on top, ↓ below) in a small font so the bar doesn't jump in width. Fallback if stacking looks bad: `↓2.4M ↑120K` on one line. Units are decimal (KB = 1000) and auto-scale B/s, KB/s, MB/s, GB/s. Under 10 the value has one decimal place, otherwise none.

### Free storage (`storage`)

- Source: `URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])`. This matches the number Finder shows, including purgeable space.
- It is sampled every 30 s, not every 2 s (the call isn't free and the value changes slowly), and again right after a clean finishes.
- Snapshot fields: `diskFreeBytes`, `diskTotalBytes` (UInt64?).
- Panel row: "Free storage", `212 GB free of 494 GB`.
- Menu bar: icon `internaldrive`, value `212G`. Units are decimal GB to match Finder. Under 10 GB it shows one decimal place.

## Part 2: Junk Cleaner

### What the user sees

A new sidebar page, **Cleaner** (icon `sparkles`), placed after Lighting and before General.

```
 Junk Cleaner                                   [ Scan ]
 ─────────────────────────────────────────────────────────
 ☑ User caches                     8.4 GB   ›
 ☑ Logs & crash reports            1.1 GB   ›
 ☑ Developer junk                 23.7 GB   ›
 ☑ Browser caches                  2.3 GB   ›
 ☑ Mail & Messages caches          0.9 GB   ›
 ☑ System caches & logs   (admin)  3.2 GB   ›
 ☑ macOS installers & updates     12.0 GB   ›
 ☑ Time Machine local snapshots   (admin)  ~ unknown ›
 ☑ Trash                           4.0 GB   ›
 ☐ Leftovers from removed apps     1.6 GB   ›   (review)
 ─────────────────────────────────────────────────────────
 Selected: 57.6 GB                              [ Clean ]
 ⚠ Grant Full Disk Access to find more    [Open Settings]
```

- **Scan** walks every category concurrently in the background and shows sizes as they arrive. It reports allocated size (`totalFileAllocatedSizeKey`), not logical size, so the numbers match the space actually freed.
- Each category expands (›) to show its items (one row per top-level folder, such as one per app cache). Each item has its own checkbox and size. Items are sorted largest first.
- **Clean** shows one confirmation sheet ("Delete 57.6 GB? Caches and logs are deleted permanently.") and runs. If any admin items are selected, macOS shows one admin password prompt. Afterwards the page shows "Freed 57.1 GB", lists anything skipped and why, and rescans.
- Running apps *(builder-check call)*: each item has an owner, which is a bundle id taken from the path, or, for paths with no bundle id, an entry in a hand-kept `ownerMap` table in CleanerKit (for example `Google/Chrome` → `com.google.Chrome`, `Firefox` → `org.mozilla.firefox`, `Code` → `com.microsoft.VSCode`, `Slack` → `com.tinyspeck.slackmacgap`, `JetBrains/<Product>` → process name). The owner counts as running if it shows up in `NSWorkspace.runningApplications` (bundle id) **or** in the process list (`proc_listallpids` + `proc_name`, for CLI tools and daemons such as `brew`, `npm`, `cargo`, `gradle` java daemons). If it's running, the row shows "Open — quit to clean" and is skipped. An item with **no identifiable owner is cleaned**: everything in these categories is cache content designed to be rebuilt, and skipping would undercut "as much as possible". Elements' own cache is always skipped.
- Full Disk Access *(builder-check call)*: probe `~/Library/Mail` / `~/Library/Safari` for EPERM. **Without Full Disk Access, the scan does not enter other apps' `~/Library/Containers` or `~/Library/Group Containers` at all**, so it doesn't trigger macOS's "access data from other apps" prompt once per app. Those categories show "Needs Full Disk Access" with an **Open Settings** button. Everything else scans normally.

### Categories and exact rules

"Contents of X" means every child of X is deleted but X itself stays. Paths starting with `~` are in the user's home folder.

**1. User caches** (no admin)
- Contents of `~/Library/Caches/*`, third-party entries. *(Builder-check call)* `com.apple.*` entries and `CloudKit`, `FamilyCircle` are skipped, because the owner said no system files should be touched. The exceptions are a small allowlist of Apple app caches that are safe to rebuild: `com.apple.Safari` (in Browser caches), `com.apple.dt.*` (in Developer junk), `com.apple.Music`, `com.apple.podcasts`, `com.apple.TV`, `com.apple.appstore` (only the `.../Cache.db*` / `fsCachedData` content), `com.apple.helpd`, `com.apple.iWork.*`. Elements' own bundle id is always skipped.
- `~/Library/Containers/*/Data/Library/Caches/*` (sandboxed app caches).
- `~/Library/Group Containers/*/Library/Caches/*`.
- `$TMPDIR` items (from `NSTemporaryDirectory()`, the user's `/var/folders/…/T/`) older than 3 days. Never `…/0/` or `…/C/`. Never the folder itself.
- `~/Library/Saved Application State/*.savedState` for apps that are not running.

**2. Logs & crash reports** (no admin)
- Contents of `~/Library/Logs/*` (includes `DiagnosticReports`, `CoreSimulator` logs).
- `~/Library/Application Support/CrashReporter/*`.

**3. Developer junk** (no admin). Each tool appears as an item only if its folder exists.
- Xcode: `~/Library/Developer/Xcode/DerivedData/*`, `~/Library/Developer/Xcode/Archives/*` (**item unchecked by default**: archives hold dSYMs the user may need), `~/Library/Developer/Xcode/iOS DeviceSupport/*`, `watchOS DeviceSupport/*`, `tvOS DeviceSupport/*`, `visionOS DeviceSupport/*`, `~/Library/Developer/Xcode/Products/*`, `~/Library/Caches/com.apple.dt.Xcode/*`.
- Simulators: unavailable devices (removed by running `xcrun simctl delete unavailable`, size from `~/Library/Developer/CoreSimulator/Devices/<uuid>` for UDIDs that `simctl list -j devices` reports with `isAvailable: false`), and `~/Library/Developer/CoreSimulator/Caches/*`.
- Package caches: Homebrew (`~/Library/Caches/Homebrew/*`; if `brew` exists, also run `brew cleanup --prune=all -s` instead of deleting by hand), npm (`~/.npm/_cacache`), yarn (`~/Library/Caches/Yarn`), pnpm (`~/Library/pnpm/store` – cleaned with `pnpm store prune` if pnpm exists, otherwise skipped), pip (`~/Library/Caches/pip`), Cargo (`~/.cargo/registry/cache`, `~/.cargo/registry/src`, `~/.cargo/git/checkouts`), Go (`~/Library/Caches/go-build`; module cache `~/go/pkg/mod` via `go clean -modcache` if go exists), Gradle (`~/.gradle/caches`), Maven (`~/.m2/repository`, **unchecked by default**), CocoaPods (`~/Library/Caches/CocoaPods`), Carthage (`~/Library/Caches/org.carthage.CarthageKit`), Bun (`~/.bun/install/cache`), Deno (`~/Library/Caches/deno`), Composer (`~/.composer/cache`, `~/Library/Caches/composer`), JetBrains caches (`~/Library/Caches/JetBrains/*`), VS Code family caches (`~/Library/Application Support/{Code,Cursor,Windsurf}/{Cache,CachedData,CachedExtensionVSIXs,Code Cache,GPUCache,logs}`).
- Electron and Chromium-based apps *(builder-check call)*: for every `~/Library/Application Support/<App>/` (one level, plus one profile level such as `Default/`), the children named exactly `Cache`, `Code Cache`, `GPUCache`, `DawnCache`, `DawnGraphiteCache`, `DawnWebGPUCache`, `ShaderCache`, `GrShaderCache`, `Service Worker/CacheStorage`, `Service Worker/ScriptCache`, `CachedData`, `CachedExtensionVSIXs`, `Crashpad/completed`. This covers Slack, Discord, Teams, Spotify, VS Code, Cursor, Notion, Figma and others without a per-app list. These names are cache-only by Chromium convention. It's a separate item group, "App caches (Electron)", inside User caches.
- Simulator runtimes *(builder-check call)*: runtimes that no installed Xcode uses, from `xcrun simctl runtime list -j` (`deletable` and not matching the active Xcode's SDKs). Removed with `xcrun simctl runtime delete <id>`. **Unchecked by default** (each is 5–8 GB and takes a long time to re-download).
- Homebrew *(builder-check call)*: `brew cleanup --prune=all -s` removes old installed versions as well as the cache. That's intended (an old version is junk), and the row is labeled "Homebrew: downloads cache and old versions".
- Docker *(builder-check call)*: not touched by path. If the `docker` CLI exists and the daemon responds, show "Docker: dangling images and build cache", sized from `docker system df`, and cleaned with `docker image prune -f` + `docker builder prune -f`. It never removes containers, volumes, networks, or tagged images.
- CLI tools are found *(builder-check call)* by searching `/opt/homebrew/bin`, `/usr/local/bin`, `~/.cargo/bin`, `~/go/bin`, `/usr/local/go/bin`, `~/.bun/bin` and `/usr/bin`, because a Finder-launched app has a minimal `PATH`.

Some caches overlap (for example Homebrew and pip live under `~/Library/Caches`). Each path is counted once: the more specific category claims it, and **User caches** excludes those paths.

**4. Browser caches** (no admin; only the caches, never history, cookies, passwords, or profiles)
- Safari: `~/Library/Caches/com.apple.Safari/*`, `~/Library/Containers/com.apple.Safari/Data/Library/Caches/*`.
- Chromium family (Chrome, Edge, Brave, Arc, Vivaldi, Opera): `~/Library/Caches/<vendor path>/*` and, for each profile folder, `{Cache, Code Cache, GPUCache, Service Worker/CacheStorage}`.
- Firefox: `~/Library/Caches/Firefox/Profiles/*/cache2`.
- The browser must not be running (running-app rule).

**5. Mail & Messages caches** (no admin; needs Full Disk Access)
- `~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/*`.
- `~/Library/Mail/V*/MailData/` is **not** touched.
- Messages: `~/Library/Messages/Caches/*` only. Attachments are **not** included, because they are the user's media.

**6. System caches & logs** (admin)
- Contents of `/Library/Caches/*`, third-party entries only. Every `com.apple.*` entry is skipped, because those can be in use by system daemons.
- Contents of `/Library/Logs/*` (includes `DiagnosticReports`).
- `/private/var/log/*.gz`, `/private/var/log/*.bz2`, and rotated `*.N` logs (`*.0`, `*.1`, …) only. Live logs are left alone.
- `/private/var/log/asl/*.asl` older than 7 days.

**7. macOS installers & updates** (mixed)
- Any `Install macOS *.app` in `/Applications` (admin if owned by root). Shown as items, **unchecked by default**, because someone might keep one deliberately.
- `/Library/Updates/*` (admin). Only removed if `softwareupdate --list` shows nothing pending install. Otherwise the item is disabled and says "update pending".
- iOS/iPadOS firmware: `*.ipsw` files in `~/Library/iTunes/*Software Updates/` (no admin).
- Old `.dmg`/`.pkg` installers in `~/Downloads` older than 30 days. Shown as items, **unchecked by default**.

**8. Time Machine local snapshots** (admin)
- Listed with `tmutil listlocalsnapshots /`. Removed with `tmutil deletelocalsnapshots <date>` for each one.
- macOS doesn't expose sizes cheaply, so the row shows the count and "size unknown". Freed space is measured after the clean from the volume free-space change.

**9. Trash** (no admin)
- Contents of `~/.Trash`, plus `/Volumes/*/.Trashes/<uid>` for mounted, writable, non-network volumes.

**10. Leftovers from removed apps** (no admin; **whole category unchecked by default**; review)
- Candidates: entries in `~/Library/Application Support`, `~/Library/Containers`, `~/Library/Caches`, `~/Library/Preferences/*.plist`, `~/Library/Saved Application State`, `~/Library/HTTPStorages`, `~/Library/WebKit`, and `~/Library/LaunchAgents` (only if the agent's `Program`/`ProgramArguments[0]` path no longer exists).
- An entry counts as a leftover only if its name looks like a bundle id (reverse-DNS, at least 3 components) and **nothing installed is related to it**. *(Builder-check call: conservative matching.)* Names are normalized first: strip a leading `TEAMID.` (10 uppercase alphanumerics), a leading `group.`, and a trailing `.plist` / `.savedState` / `.binarycookies`. An entry is **kept** if any installed bundle id shares its first three components (`com.foo.app.helper` and `group.com.foo.app` both stay if `com.foo.app` is installed), or if its vendor prefix (first two components, such as `com.foo`) matches any installed app's vendor prefix. The vendor-prefix check guards against shared frameworks and tools.
- Installed bundle ids are collected from a Spotlight query for every app (`kMDItemContentType == com.apple.application-bundle`, all volumes), plus a direct scan of `/Applications`, `~/Applications`, `/System/Applications`, `/System/Library/CoreServices`, and `/Applications/Setapp`, plus nested `.app`/`.appex` bundles one level inside each. If Spotlight is unavailable or returns fewer than 20 apps, **the whole category is disabled** with "Can't list installed apps reliably". Guessing from an incomplete list would flag real data.
- Entries that are not reverse-DNS (such as `~/Library/Application Support/Slack`) are **never** leftover candidates.
- Never `com.apple.*`, and never an id that belongs to a running process or a login item.
- These items are **moved to the Trash** (`FileManager.trashItem`), not deleted, because the match is a guess. The user then empties the Trash.

### Safety rules (applies to everything)

- **Allowlist only.** Every delete target must resolve, after `realpath`, to a path under one of the category roots listed above. Anything else is refused. The check runs in the scanner and again in the deleter.
- **Hard denylist** checked last: `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`, `/private/var/vm`, `/Library/Apple`, `/Applications/*.app/Contents`, `~/Library/Keychains`, `~/Library/Preferences` (except opt-in leftovers), `~/Library/Mobile Documents`, `~/Library/Application Support/MobileSync`, `~/Pictures`, `~/Documents`, `~/Desktop`, the Elements app bundle, and Elements' own support folder.
- **Symlinks:** deletion is `lstat`-based. A symlink inside a target is removed as a link and never followed. A category root that is itself a symlink is skipped.
- **Admin deletes:** they don't go through string-built shell commands. The app writes a manifest (a newline-separated list of absolute paths, validated against the allowlist) to a private temp file owned by the user with mode 0600, then runs one `osascript -e 'do shell script "…" with administrator privileges'` call. That call runs a fixed script embedded in the app bundle (`Resources/clean-admin.sh`), which reads the manifest, re-checks every path against the same allowlist prefixes (duplicated in the script), and removes each with `rm -rf -- "$path"`. It also runs `tmutil deletelocalsnapshots` for the listed dates. Paths are passed by file, never interpolated into the command.
- **Failures don't stop the run.** EPERM/EBUSY on one item is recorded and skipped, and the run continues.
- **Dry run:** a hidden `ELEMENTS_CLEANER_DRY_RUN=1` environment flag logs what would be deleted, for testing.

### Code layout

- New library target `CleanerKit` (no UI). It holds the category definitions, the path rules (allowlist, denylist, exclusions), the scanner (concurrent, cancellable, using `FileManager.enumerator` with allocated size), the leftover matcher, and the deleter (user-level and the admin manifest builder). The rules and matching are pure functions so they can be tested.
- New test runner `CleanerKitTests`, in the same style as the existing ones, added to `scripts/test.sh`. Tests build a fake home folder in a temp directory and check the scan results, the allowlist and denylist rejection, symlink handling, running-app exclusion, and the leftover matching.
- `Elements` app: `CleanerController` (an ObservableObject that holds scan state) and `CleanerPage` (SwiftUI), plus a `.cleaner` case added to `Page`.
- `Resources/clean-admin.sh` copied into the bundle by `scripts/build-app.sh`.
- README: document the two new stats and the Cleaner page, including what it never touches.

## Left to the builder

- Exact visual polish of the cleaner rows and the expanded item lists.
- Whether the stacked two-line network value in the menu bar looks good, or whether to use the one-line fallback.
- Concurrency details of the scanner (a task group per category is expected).
