# Network Speed, Free Storage and Junk Cleaner Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add live internet speed and free-disk metrics to the menu bar, and a Cleaner page that scans and removes regenerable junk (user and admin level) without touching system files.

**Architecture:** The metrics extend `SystemStatsKit` (pure math and formatting, plus the sampler). A new `CleanerKit` library holds everything about the cleaner apart from the UI: path rules, the category catalog, ownership and running checks, leftover matching, tool commands, sizing, and deletion (including the admin manifest and `clean-admin.sh`). All filesystem roots come from an injected `CleanerEnvironment`, so tests run against a fake home folder in a temp directory. CleanerKit is **synchronous**. The app runs it off the main thread with `Task.detached`. The app target adds `CleanerController` + `CleanerPage`.

**Tech Stack:** Swift 6 toolchain, `swiftLanguageModes: [.v5]`, SwiftUI + AppKit, Darwin (`sysctl`, `lstat`, `proc_listallpids`), `/usr/bin/osascript` for admin. Command Line Tools only.

**Spec:** `docs/superpowers/specs/2026-12-19-network-storage-junk-cleaner-design.md`

## Global Constraints

- macOS 14+, universal binary, no third-party dependencies.
- Command Line Tools only: there's no XCTest and no `@State` macro. Tests are executable runners using the copied `Harness.swift` (`test`, `expect`, `expectEqual`). Views keep local state in `Local<T>` (`Sources/Elements/Local.swift`).
- Every delete target must pass `PathRules.check` (allowlist + denylist + no symlink escape) in the scanner **and** again in the deleter. `clean-admin.sh` re-checks prefixes on its own side.
- Never delete or modify anything under `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`, `/private/var/vm`, `/Library/Apple`, `*.app/Contents`, `~/Library/Keychains`, `~/Library/Preferences` (except the leftovers category, which only trashes), `~/Library/Mobile Documents`, `~/Library/Application Support/MobileSync`, `~/Pictures`, `~/Documents`, `~/Desktop`, the Elements bundle, or `~/Library/Application Support/Elements`.
- Sizes are allocated sizes (`totalFileAllocatedSizeKey`, falling back to `fileAllocatedSizeKey`). Units are decimal (1 KB = 1000), matching Finder.
- Network: one decimal place under 10, otherwise none. Storage: `GB`, one decimal place under 10.
- Temp dirs on macOS live under `/var/…`, which is a symlink to `/private/var/…`. Every path comparison is done on `realpath`-resolved **parent** paths. The leaf itself is never resolved, so that a symlink leaf is deleted as a link.
- Dry run: when the environment variable `ELEMENTS_CLEANER_DRY_RUN=1` is set, the deleter logs targets (`print`) and deletes nothing.
- Commit trailer: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- A symlink inside a cache folder that points at `~/Documents` (or `/System`) must be removed as a link, and its target left intact (Task 4 test `symlinkLeafIsDeletedNotFollowed`, Task 8 test `deleteSymlinkKeepsTarget`).
- A path containing a newline, or one that isn't absolute, must never reach the admin manifest, because the manifest is newline-separated (Task 8 test `manifestRejectsNewlineAndRelative`).
- If the user cancels the admin password prompt, user-level deletions still finish, and the report says the admin items were skipped as "cancelled" (Task 8 test `adminCancelledStillCleansUserItems`).
- An app launched between scan and clean must not have its cache deleted: running status is re-checked at clean time (Task 8 test `itemThatStartedRunningIsSkipped`).
- An unreadable folder (EPERM) or a missing category root must yield no item, or a 0-size item, and must not throw (Task 5 test `unreadableRootIsSkipped`).

---

## File Structure

```
Package.swift                                  + CleanerKit, CleanerKitTests targets; CleanerKit resource-free
scripts/test.sh                                + swift run CleanerKitTests
scripts/build-app.sh                           + copy Resources/clean-admin.sh into Contents/Resources (chmod 755)
Resources/clean-admin.sh                       NEW admin-side remover (reads manifest)
Sources/SystemStatsKit/
  Metrics.swift                                + network, storage cases; snapshot fields; formatting
  Math.swift                                   + NetCounters, includeInterface, networkRate
  Network.swift                                NEW readInterfaceCounters() via sysctl NET_RT_IFLIST2
  SystemSampler.swift                          + network + storage sampling (30 s cadence)
Sources/CleanerKit/
  Model.swift                                  CategoryID, CleanItem, CleanAction, Owner, ItemState
  Environment.swift                            CleanerEnvironment (roots, uid), ToolLocator
  PathRules.swift                              allowlist/denylist/symlink checks
  Size.swift                                   allocatedSize(of:)
  Ownership.swift                              ownerMap, owner(forPath:), RunningSet
  Leftovers.swift                              normalize, LeftoverMatcher, InstalledApps
  CommandRunner.swift                          CommandRunner protocol + ProcessRunner
  Catalog.swift                                per-category item discovery (paths)
  ToolItems.swift                              brew/docker/simctl/tmutil/softwareupdate items
  Scanner.swift                                Scanner: catalog + size + running/owner state
  Deleter.swift                                Cleaner.clean, AdminManifest, AdminRunner
Sources/Elements/
  MainWindow.swift                             + Page.cleaner
  MenuPanel.swift                              + render network (stacked) / storage
  StatsController.swift                        + refreshStorage()
  CleanerController.swift                      NEW ObservableObject
  CleanerPage.swift                            NEW SwiftUI page
Tests/SystemStatsKitTests/NetworkTests.swift   NEW
Tests/SystemStatsKitTests/FormatTests.swift    + new metric cases
Tests/CleanerKitTests/{Harness,main,FakeHome,PathRulesTests,CatalogTests,OwnershipTests,LeftoverTests,ToolItemsTests,DeleterTests}.swift
README.md                                      + stats + Cleaner docs
```

---

### Task 1: Network and storage metrics in SystemStatsKit

**Files:**
- Modify: `Sources/SystemStatsKit/Metrics.swift`, `Sources/SystemStatsKit/Math.swift`, `Sources/SystemStatsKit/SystemSampler.swift`
- Create: `Sources/SystemStatsKit/Network.swift`, `Tests/SystemStatsKitTests/NetworkTests.swift`
- Modify: `Tests/SystemStatsKitTests/FormatTests.swift`, `Tests/SystemStatsKitTests/main.swift`

**Interfaces:**
- Produces:
  - `Metric.network` (symbol `arrow.up.arrow.down`, title `Internet speed`), `Metric.storage` (symbol `internaldrive`, title `Free storage`). Case order: `cpu, memory, temperature, power, network, storage`.
  - `SystemSnapshot` + `downloadBytesPerSec: Double?`, `uploadBytesPerSec: Double?`, `diskFreeBytes: UInt64?`, `diskTotalBytes: UInt64?`.
  - `public struct NetCounters: Equatable, Sendable { var rx: UInt64; var tx: UInt64 }`
  - `public func includeInterface(_ name: String, isUp: Bool, isLoopback: Bool) -> Bool`
  - `public func networkRate(from: [String: NetCounters], to: [String: NetCounters], seconds: Double) -> (down: Double, up: Double)?`
  - `public func readInterfaceCounters() -> [String: NetCounters]?` (Network.swift)
  - `StatsFormat.rate(_ bytesPerSec: Double) -> String` (long), `StatsFormat.compactRate(_:) -> String` (menu bar)
  - `StatsFormat.menuBarNetworkLines(_ s: SystemSnapshot) -> (up: String, down: String)`
  - `SystemSampler.forceStorageRefresh()`

- [ ] **Step 1: Write the failing tests** (`NetworkTests.swift`, exported as `networkTests()`, called from `main.swift`)

```swift
test("interfaceFilter") {
    expect(includeInterface("en0", isUp: true, isLoopback: false))
    expect(!includeInterface("en0", isUp: false, isLoopback: false))
    expect(!includeInterface("lo0", isUp: true, isLoopback: true))
    for n in ["utun3", "bridge0", "awdl0", "llw0", "gif0", "stf0", "ap1"] {
        expect(!includeInterface(n, isUp: true, isLoopback: false), n)
    }
}
test("rateSumsInterfacesOverElapsedTime") {
    let a = ["en0": NetCounters(rx: 1_000, tx: 500), "en1": NetCounters(rx: 0, tx: 0)]
    let b = ["en0": NetCounters(rx: 5_000, tx: 1_500), "en1": NetCounters(rx: 2_000, tx: 0)]
    let r = networkRate(from: a, to: b, seconds: 2)!
    expectEqual(r.down, 3_000); expectEqual(r.up, 500)
}
test("counterGoingBackwardsCountsAsZero") {
    let r = networkRate(from: ["en0": NetCounters(rx: 9_000, tx: 9_000)],
                        to: ["en0": NetCounters(rx: 100, tx: 9_100)], seconds: 1)!
    expectEqual(r.down, 0); expectEqual(r.up, 100)
}
test("newInterfaceIgnoredUntilSecondSample") {
    let r = networkRate(from: [:], to: ["en5": NetCounters(rx: 10_000, tx: 0)], seconds: 1)!
    expectEqual(r.down, 0)
}
test("zeroElapsedIsNil") { expect(networkRate(from: [:], to: [:], seconds: 0) == nil) }
test("readCountersLive") { expect(readInterfaceCounters() != nil) }
```

Extend `FormatTests.swift`. Set `s.downloadBytesPerSec = 2_400_000; s.uploadBytesPerSec = 120_000; s.diskFreeBytes = 212_000_000_000; s.diskTotalBytes = 494_000_000_000`, then:

```swift
expectEqual(StatsFormat.value(.network, s), "↓ 2.4 MB/s  ↑ 120 KB/s")
expectEqual(StatsFormat.value(.storage, s), "212 GB free of 494 GB")
expectEqual(StatsFormat.menuBarValue(.network, s), "↓2.4M ↑120K")
expectEqual(StatsFormat.menuBarValue(.storage, s), "212G")
expectEqual(StatsFormat.rate(0), "0 B/s"); expectEqual(StatsFormat.rate(950), "950 B/s")
expectEqual(StatsFormat.rate(12_345_678), "12 MB/s"); expectEqual(StatsFormat.rate(1_500_000_000), "1.5 GB/s")
expectEqual(StatsFormat.compactRate(999), "999B"); expectEqual(StatsFormat.compactRate(8_000), "8.0K")
let lines = StatsFormat.menuBarNetworkLines(s); expectEqual(lines.up, "↑120K"); expectEqual(lines.down, "↓2.4M")
s.diskFreeBytes = 8_540_000_000; expectEqual(StatsFormat.menuBarValue(.storage, s), "8.5G")
```

The existing `missingValuesShowDash` / `everyMetricHasItsOwnIcon` tests already loop over `allCases`, so they cover the new cases.

- [ ] **Step 2: Run `swift run SystemStatsKitTests`.** Expected: compile failure (the symbols don't exist yet).

- [ ] **Step 3: Implement.**
  - `readInterfaceCounters`: `sysctl([CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0])`. Walk the `if_msghdr` records by `ifm_msglen`. For `RTM_IFINFO2`, cast to `if_msghdr2` and read `ifm_data.ifi_ibytes/ifi_obytes` (64-bit). Get the name with `if_indextoname(ifm_index)`, and the up/loopback flags from `ifm_flags` (`IFF_UP`, `IFF_LOOPBACK`). Keep only what passes `includeInterface`.
  - `SystemSampler`: store the previous counters plus the `DispatchTime` of the previous sample, and compute the rate over the measured elapsed seconds. Storage: `URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])`, refreshed only when 30 s have passed since the last read or after `forceStorageRefresh()` was called. Between reads, the last value is carried forward.

- [ ] **Step 4: Run `swift run SystemStatsKitTests`.** Expected: `All tests passed`.

- [ ] **Step 5: Commit** with the message `Add internet speed and free storage metrics`.

---

### Task 2: Show the new metrics in the panel and menu bar

**Files:** Modify `Sources/Elements/MenuPanel.swift`, `Sources/Elements/StatsController.swift`

**Interfaces:**
- Consumes: Task 1's `Metric.network/.storage`, `StatsFormat.menuBarNetworkLines`, `SystemSampler.forceStorageRefresh()`.
- Produces: `StatsController.refreshStorage()`, which calls `sampler.forceStorageRefresh()` then `tick()`. Task 9 calls it after a clean.

- [ ] **Step 1:** The panel rows already iterate `Metric.allCases`. Confirm the new rows appear, and that the panel width (290) fits `↓ 2.4 MB/s  ↑ 120 KB/s`. If it doesn't fit, widen to 310.
- [ ] **Step 2:** In `MenuBarLabel.renderedImage`, render `.network` as the icon plus a `VStack(alignment: .trailing, spacing: -2)` of `lines.up` / `lines.down` at `.system(size: 9, weight: .medium).monospacedDigit()`, with a fixed width so the menu bar doesn't jump (measure `"↑999K"` once). Every other metric is unchanged.
- [ ] **Step 3:** Run `swift build` (expected: success), then `scripts/build-app.sh --install`. Open the app, tick both stats, and check: the speed changes while a download runs, the storage value matches Finder's "Available", and the bar doesn't change width every tick. If the stacked text is illegible at 9 pt, switch to the one-line `menuBarValue(.network)` (the spec allows this fallback).
- [ ] **Step 4: Commit** with the message `Show internet speed and free storage in the menu bar`.

---

### Task 3: CleanerKit scaffold, model, environment and test runner

**Files:**
- Modify: `Package.swift` (add `.target(name: "CleanerKit")`, `.executableTarget(name: "CleanerKitTests", dependencies: ["CleanerKit"], path: "Tests/CleanerKitTests")`, and add `"CleanerKit"` to `Elements` deps), `scripts/test.sh` (append `&& swift run CleanerKitTests`).
- Create: `Sources/CleanerKit/Model.swift`, `Sources/CleanerKit/Environment.swift`, `Sources/CleanerKit/CommandRunner.swift`, `Tests/CleanerKitTests/Harness.swift` (copy from SystemStatsKitTests), `Tests/CleanerKitTests/main.swift`, `Tests/CleanerKitTests/FakeHome.swift`.

**Interfaces:**
- Produces:

```swift
public enum CategoryID: String, CaseIterable, Sendable {
    case userCaches, logs, developer, browsers, mail, systemCaches, installers, snapshots, trash, leftovers
    public var title: String   // "User caches", "Logs & crash reports", "Developer junk", "Browser caches",
                               // "Mail & Messages caches", "System caches & logs", "macOS installers & updates",
                               // "Time Machine local snapshots", "Trash", "Leftovers from removed apps"
    public var needsFullDiskAccess: Bool  // true for .mail; Containers-based items check per-item
}
public enum Owner: Hashable, Sendable { case bundleID(String), process(String) }
public enum CleanAction: Hashable, Sendable {
    case deleteContents          // delete each URL in `paths` (each is a child entry, never the root)
    case trash                   // FileManager.trashItem each path (leftovers only)
    case command(tool: String, args: [String])          // run as user (brew/docker/simctl/pnpm/go)
    case deleteSnapshot(date: String)                   // admin, via clean-admin.sh
}
public struct CleanItem: Identifiable, Hashable, Sendable {
    public var id: String                 // stable: category + first path or command
    public var category: CategoryID
    public var title: String
    public var paths: [URL]
    public var action: CleanAction
    public var size: UInt64?              // nil = unknown
    public var owner: Owner?
    public var needsAdmin: Bool
    public var defaultSelected: Bool
    public var disabledReason: String?    // "Open — quit to clean", "update pending", "Needs Full Disk Access", …
}
public struct CleanerEnvironment: Sendable {
    public var home: URL          // real: FileManager.homeDirectoryForCurrentUser
    public var root: URL          // real: "/" — admin paths are root.appending(path: "Library/Caches") etc.
    public var tmp: URL           // real: URL(fileURLWithPath: NSTemporaryDirectory())
    public var volumes: URL       // real: /Volumes
    public var uid: uid_t
    public var ownBundleID: String          // "com.local.elements"
    public var toolSearchPaths: [String]    // spec list, home-relative entries expanded
    public static func live() -> CleanerEnvironment
}
public protocol CommandRunner: Sendable {
    func run(_ executable: String, _ args: [String]) -> (status: Int32, stdout: String)
}
public struct ProcessRunner: CommandRunner   // Process + pipe, 120 s timeout
public func locateTool(_ name: String, in env: CleanerEnvironment) -> String?   // first executable match
```

- `FakeHome` (tests): `FakeHome()` makes a temp dir with `home/`, `root/`, `tmp/`, `volumes/` subfolders. It provides `env`, `file(_ rel: String, bytes: Int, in: URL? = nil)`, `dir(_ rel:)`, `symlink(_ rel:, to: URL)`, `cleanup()`, and a `FakeRunner: CommandRunner` that returns canned responses keyed by `"<tool> <args joined>"` and records its calls.

- [ ] **Step 1:** Write `modelTests()`: `CategoryID.allCases.count == 10`, every `title` is non-empty and unique, and `locateTool("sh", in: env)` with `toolSearchPaths = ["/nope", "/bin"]` returns `"/bin/sh"`. Run `swift run CleanerKitTests`; expected: FAIL (doesn't compile).
- [ ] **Step 2:** Implement the files above. Run again; expected: `All tests passed`. `scripts/test.sh` passes.
- [ ] **Step 3: Commit** with the message `Add CleanerKit scaffold`.

---

### Task 4: Path rules

**Files:** Create `Sources/CleanerKit/PathRules.swift`, `Sources/CleanerKit/Size.swift`, `Tests/CleanerKitTests/PathRulesTests.swift`

**Interfaces:**
- Produces:

```swift
public struct PathRules: Sendable {
    public init(env: CleanerEnvironment)
    public var allowedRoots: [String]     // resolved; every category root from the spec, home- or root-relative
    public var deniedPrefixes: [String]   // resolved; Global Constraints denylist
    public func check(_ url: URL) -> Bool // parent realpath + leaf; under an allowed root, strictly below it; not denied
}
public func allocatedSize(of url: URL) -> UInt64   // lstat-based; never follows symlinks; unreadable = 0
```

`check`: resolve `url.deletingLastPathComponent()` with `realpath`, then append the leaf name unresolved. It returns true only if the result has an allowed root as a strict prefix (path-component boundary, so `Caches2` doesn't match `Caches`) and no denied prefix matches. Denied wins.

- [ ] **Step 1: Failing tests**

```swift
test("allowsChildOfCaches")        { expect(rules.check(home/"Library/Caches/com.foo")) }
test("refusesTheRootItself")       { expect(!rules.check(home/"Library/Caches")) }
test("refusesPrefixLookalike")     { expect(!rules.check(home/"Library/Caches2/x")) }
test("refusesDocuments")           { expect(!rules.check(home/"Documents/a")) }
test("refusesSystem")              { expect(!rules.check(root/"System/Library/Caches/x")) }
test("refusesDotDotEscape")        { expect(!rules.check(URL(fileURLWithPath: home.path + "/Library/Caches/../../Documents/a"))) }
test("refusesParentSymlinkEscape") { /* Library/Caches/link -> home/Documents ; check(link/"a") == false */ }
test("symlinkLeafIsDeletedNotFollowed") { /* Library/Caches/link -> Documents ; check(link) == true; allocatedSize(link) < 1024 */ }
test("privateVarAliasMatches")     { /* env built from /var/... temp, url given as /private/var/... ; check == true */ }
test("sizeCountsNestedFiles")      { /* 3 files of 10_000 bytes ; allocatedSize >= 30_000 */ }
```

- [ ] **Step 2:** Run `swift run CleanerKitTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. Run the tests. Expected: PASS.
- [ ] **Step 4: Commit** with the message `CleanerKit: path rules and sizing`.

---

### Task 5: Catalog and scanner (path-based categories)

**Files:** Create `Sources/CleanerKit/Catalog.swift`, `Sources/CleanerKit/Scanner.swift`, `Tests/CleanerKitTests/CatalogTests.swift`

**Interfaces:**
- Consumes: Task 3 model/env, Task 4 `PathRules`, `allocatedSize`.
- Produces:

```swift
public struct ScanContext: Sendable {
    public var env: CleanerEnvironment
    public var hasFullDiskAccess: Bool
    public var running: RunningSet          // Task 6
    public var installedBundleIDs: Set<String>?   // Task 6; nil → leftovers disabled
    public var runner: CommandRunner        // Task 7
    public var now: Date
}
public enum Catalog {
    public static func items(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem]   // sizes nil, rules-checked
}
public enum Scanner {
    public static func scan(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem]    // sized, owner/running applied, sorted by size desc
    public static func fullDiskAccessGranted(home: URL) -> Bool                    // contentsOfDirectory(~/Library/Safari) succeeds
}
```

Catalog rules follow the spec's "Categories and exact rules" section exactly. Item granularity is **one item per top-level child** of each root (for example one per `~/Library/Caches/<x>`), and that item's `paths` is that child. Tool-based entries (brew, docker, simctl, pnpm, go modcache, runtimes, tmutil, softwareupdate) come from Task 7 and are merged in by `Scanner.scan`. Overlap: an ordered claim list per path. The more specific category (developer, browsers) claims first, and userCaches skips claimed children. `defaultSelected` is false for: Xcode Archives, Maven, `Install macOS *.app`, old Downloads installers, simulator runtimes, and all leftovers. Items in Containers / Group Containers are emitted only when `hasFullDiskAccess`. Otherwise the category gets one placeholder item with `disabledReason = "Needs Full Disk Access"` and `paths = []`.

- [ ] **Step 1: Failing tests** (each one builds a FakeHome with the named files):

```swift
test("userCachesOnePerChild")       // Caches/com.foo, Caches/org.bar → 2 items, paths are the children
test("appleCachesSkippedExceptAllowlist") // Caches/com.apple.bird, Caches/com.apple.Music → only Music in userCaches
test("ownCacheSkipped")             // Caches/com.local.elements → absent
test("developerClaimsHomebrewCache")// Caches/Homebrew → in developer, not userCaches
test("electronCachesFound")         // Application Support/Slack/Cache + .../Code/Default/GPUCache → two items; Slack/storage untouched
test("tmpOnlyOlderThanThreeDays")   // tmp/old (mtime -4d) included, tmp/new excluded
test("logsIncludeDiagnosticReports")
test("browserCachesNotProfiles")    // Chrome/Default/Cache included, Chrome/Default/History absent
test("mailOnlyMailDownloads")       // with FDA: Mail Downloads item; ~/Library/Mail/V10 never
test("containersNeedFullDiskAccess")// FDA false → placeholder item with disabledReason, no Container paths
test("systemCachesThirdPartyOnly")  // root/Library/Caches/com.apple.x skipped, com.vendor.y included, needsAdmin
test("varLogOnlyRotated")           // system.log kept; system.log.0.gz, wifi.log.1 included
test("trashContentsAndVolumes")     // home/.Trash/a, volumes/Ext/.Trashes/<uid>/b
test("defaultsUncheckedWhereSpecSays") // Xcode/Archives/x, .m2/repository → defaultSelected == false
test("unreadableRootIsSkipped")     // chmod 000 on Caches/com.foo → item size 0, no crash
test("everyEmittedPathPassesRules") // across all categories on a richly populated FakeHome
```

- [ ] **Step 2:** Run `swift run CleanerKitTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. Run the tests. Expected: PASS.
- [ ] **Step 4: Commit** with the message `CleanerKit: category catalog and scanner`.

---

### Task 6: Ownership, running apps, leftovers

**Files:** Create `Sources/CleanerKit/Ownership.swift`, `Sources/CleanerKit/Leftovers.swift`, `Tests/CleanerKitTests/OwnershipTests.swift`, `Tests/CleanerKitTests/LeftoverTests.swift`

**Interfaces:**
- Produces:

```swift
public struct RunningSet: Sendable {
    public var bundleIDs: Set<String>; public var processNames: Set<String>
    public static func live() -> RunningSet   // NSWorkspace.runningApplications + proc_listallpids/proc_name
    public func isRunning(_ owner: Owner?) -> Bool   // nil → false
}
public enum Ownership {
    public static let ownerMap: [String: Owner]      // spec examples + Homebrew→process("brew"), .npm→process("npm"),
                                                     // .cargo→process("cargo"), .gradle→process("java"), Arc, Brave,
                                                     // Edge, Vivaldi, Opera, Discord, Spotify, Teams, Notion, Figma, Cursor, Windsurf
    public static func owner(forPath url: URL, env: CleanerEnvironment) -> Owner?
        // reverse-DNS component in the path (Caches/<id>, Containers/<id>, Group Containers/<team.id>) → .bundleID,
        // else longest ownerMap key that is a path-component suffix match under the category root → that owner
}
public func normalizeBundleName(_ name: String) -> String?   // strip TEAMID., group., .plist/.savedState/.binarycookies; nil if < 3 reverse-DNS comps
public struct LeftoverMatcher: Sendable {
    public init(installed: Set<String>)
    public func isLeftover(_ entryName: String) -> Bool
}
public enum InstalledApps {
    public static func collect(env: CleanerEnvironment, runner: CommandRunner) -> Set<String>?   // nil if < 20
}
```

`isLeftover`: normalize; never for `com.apple.*`; kept if any installed id shares the first 3 components, or shares the first 2 (vendor prefix). `InstalledApps.collect`: `mdfind "kMDItemContentType == 'com.apple.application-bundle'"`, plus a direct scan of the spec's folders and the nested `.app`/`.appex` one level inside each `Contents/{Applications,PlugIns,Library/LoginItems}`. Ids come from `Bundle(url:)?.bundleIdentifier`. The Task 5 catalog for `.leftovers` uses the matcher. It emits nothing (just one placeholder item with `disabledReason = "Can't list installed apps reliably"`) when `installedBundleIDs == nil`, and also skips ids that are running or that belong to a LaunchAgent whose program path still exists.

- [ ] **Step 1: Failing tests**

```swift
test("ownerFromBundleIDInPath")   // Caches/com.foo.app → .bundleID("com.foo.app")
test("ownerFromMap")              // Caches/Google/Chrome/Default → .bundleID("com.google.Chrome")
test("unknownOwnerIsNil")         // Caches/randomthing → nil
test("runningByProcessName")      // RunningSet(processNames: ["brew"]).isRunning(.process("brew"))
test("normalizeStripsPrefixes")   // "ABCDE12345.com.foo.app" / "group.com.foo.app" / "com.foo.app.plist" → "com.foo.app"; "Slack" → nil
test("helperOfInstalledAppKept")  // installed {com.foo.app}: "com.foo.app.helper" not leftover
test("sameVendorKept")            // installed {com.foo.app}: "com.foo.other" not leftover
test("unrelatedIsLeftover")       // installed {com.foo.app}: "net.gone.tool" leftover
test("appleNeverLeftover")        // "com.apple.whatever" never
test("leftoversDisabledWithoutInstalledList")  // ScanContext.installedBundleIDs = nil → placeholder only
test("leftoverActionIsTrash")     // emitted leftover items have action .trash, defaultSelected false
```

- [ ] **Step 2:** Run the tests; expected: FAIL. **Step 3:** Implement and run; expected: PASS.
- [ ] **Step 4:** Wire `Scanner.scan` to set `owner` for every item and, when `running.isRunning(owner)`, `disabledReason = "Open — quit to clean"` and `defaultSelected = false`. Add a test `runningAppItemDisabled`. Run; expected: PASS.
- [ ] **Step 5: Commit** with the message `CleanerKit: ownership, running check, leftovers`.

---

### Task 7: Tool-based items

**Files:** Create `Sources/CleanerKit/ToolItems.swift`, `Tests/CleanerKitTests/ToolItemsTests.swift`

**Interfaces:**
- Consumes: `CommandRunner`, `locateTool`, model.
- Produces: `public enum ToolItems { public static func items(_ c: CategoryID, _ ctx: ScanContext) -> [CleanItem] }`, merged by `Scanner.scan`.

| Item | Category | Detect | Size | Action |
|---|---|---|---|---|
| Homebrew: downloads cache and old versions | developer | `brew` found | `brew cleanup --prune=all -s -n` lists paths; size = sum `allocatedSize` of listed paths that exist | `.command("brew", ["cleanup","--prune=all","-s"])` (this replaces the path item for `Caches/Homebrew`) |
| Docker: dangling images and build cache | developer | `docker info` status 0 | parse `docker system df --format '{{.Type}}\t{{.Reclaimable}}'` rows Images + Build Cache (e.g. `1.2GB (40%)`) | two commands: `image prune -f`, `builder prune -f`; model as two items |
| Unavailable simulators | developer | `xcrun` found | sum `allocatedSize` of `CoreSimulator/Devices/<udid>` for `isAvailable == false` in `simctl list -j devices` | `.command("xcrun", ["simctl","delete","unavailable"])` |
| Unused simulator runtimes | developer | `xcrun simctl runtime list -j` | `sizeBytes` field per runtime that is `deletable == true` and has no matching SDK in the active Xcode (`xcrun --show-sdk-version --sdk iphonesimulator` etc. major.minor) | one item each, `.command("xcrun", ["simctl","runtime","delete",id])`, defaultSelected false |
| pnpm store | developer | `pnpm` found | `allocatedSize(~/Library/pnpm/store)` | `.command("pnpm", ["store","prune"])` |
| Go module cache | developer | `go` found and `~/go/pkg/mod` exists | allocatedSize | `.command("go", ["clean","-modcache"])` |
| Time Machine local snapshot <date> | snapshots | `tmutil listlocalsnapshots /` lines `com.apple.TimeMachine.<date>.local` | nil | `.deleteSnapshot(date:)`, needsAdmin |
| macOS updates | installers | `/Library/Updates` has children | allocatedSize | `.deleteContents`, needsAdmin. `disabledReason = "update pending"` if `softwareupdate --list` stdout contains `* Label:` |

- [ ] **Step 1: Failing tests** use `FakeRunner` canned output for each row: `brewItemSizedFromDryRun`, `dockerParsesReclaimable` (`"Images\t1.2GB (40%)\nBuild Cache\t300MB\n"` → 1_200_000_000 and 300_000_000), `dockerAbsentWhenDaemonDown` (status 1 → no items), `unavailableSimulatorsSized`, `runtimeMatchingActiveSDKNotOffered`, `snapshotsParsed` (2 lines → 2 items, needsAdmin, size nil), `updatesDisabledWhenPending`, `missingToolsYieldNothing`.
- [ ] **Step 2:** Run; expected: FAIL. **Step 3:** Implement and run; expected: PASS.
- [ ] **Step 4: Commit** with the message `CleanerKit: tool-based items`.

---

### Task 8: Deleter and admin script

**Files:** Create `Sources/CleanerKit/Deleter.swift`, `Resources/clean-admin.sh`, `Tests/CleanerKitTests/DeleterTests.swift`. Modify `scripts/build-app.sh`.

**Interfaces:**
- Consumes: everything above.
- Produces:

```swift
public struct CleanReport: Sendable {
    public var freedBytes: UInt64                     // sum of sizes of items that succeeded (+ volume delta for snapshots, filled by app)
    public var skipped: [(item: String, reason: String)]
    public var adminCancelled: Bool
}
public protocol AdminRunner: Sendable {
    /// Runs clean-admin.sh with the manifest path as root. Returns .ok, .cancelled (osascript error -128), or .failed(message).
    func run(scriptPath: String, manifestPath: String) -> AdminResult
}
public enum AdminResult: Equatable, Sendable { case ok, cancelled, failed(String) }
public struct OsascriptAdminRunner: AdminRunner   // /usr/bin/osascript -e 'do shell script "/bin/bash " & quoted form of "<script>" & " " & quoted form of "<manifest>" with administrator privileges'
                                                   // both paths passed via `on run argv` + osascript args, never string-interpolated
public enum AdminManifest {
    public static func build(_ items: [CleanItem], rules: PathRules) -> (text: String, rejected: [String])
        // lines: "rm\t<abs path>" or "snapshot\t<date>"; rejects relative, newline/tab-containing, rules-failing paths
}
public enum Cleaner {
    public static func clean(_ items: [CleanItem], ctx: ScanContext, rules: PathRules,
                             admin: AdminRunner, adminScript: URL, dryRun: Bool) -> CleanReport
}
```

`Cleaner.clean` works in this order:

1. Re-check `ctx.running` for every item and skip running ones (reason `"open"`).
2. Run user-level `.deleteContents` items with `FileManager.removeItem` per path after `rules.check`, and `.trash` items with `trashItem`.
3. Run user `.command` items via `ctx.runner` with the located tool path.
4. Build one admin manifest from all `needsAdmin` items, write it to `env.tmp/elements-clean-<uuid>.txt` with mode 0600, call `admin.run`, and delete the manifest afterwards.

Failures are recorded per item, and the run continues. Under `dryRun`, it prints `DRY RUN would remove <path>` / `would run <cmd>` and touches nothing.

`clean-admin.sh` (bash, `set -u`) is a fixed script. It reads the manifest line by line. For `rm`, it requires that the path starts with one of `/Library/Caches/`, `/Library/Logs/`, `/private/var/log/`, `/Library/Updates/`, or `/Applications/Install macOS ` (a hard-coded `case`), that it has no `/../`, that it isn't a denylisted prefix (`/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`), and that it doesn't exactly equal a root. Then it runs `rm -rf -- "$p"`. For `snapshot`, it requires `^[0-9-]+$` and runs `/usr/bin/tmutil deletelocalsnapshots "$d"`. Rejected lines are echoed to stderr. Exit status is 0. `build-app.sh` copies it to `Contents/Resources/clean-admin.sh` with `chmod 755` **before** codesign.

- [ ] **Step 1: Failing tests**

```swift
test("deletesSelectedUserItems")          // file gone, sibling kept, root folder kept, freedBytes == item size
test("deleteSymlinkKeepsTarget")          // Caches/link -> home/Documents/keep.txt ; after clean keep.txt exists
test("rulesRecheckedAtDelete")            // item with path home/Documents/x injected → not deleted, in skipped
test("itemThatStartedRunningIsSkipped")   // ctx.running contains owner → file still there, skipped reason "open"
test("leftoversGoToTrash")                // action .trash → injected trash closure called with the path, nothing hard-deleted
test("manifestRejectsNewlineAndRelative") // "a\nb", "rel/path" → rejected, absent from text
test("manifestFormat")                    // "rm\t/…/Library/Caches/com.v.x\nsnapshot\t2026-12-01-101010\n"
test("adminCancelledStillCleansUserItems")// FakeAdmin returns .cancelled → user file gone, report.adminCancelled
test("dryRunDeletesNothing")
test("adminScriptRefusesForbiddenLines")  // run Resources/clean-admin.sh via /bin/bash with a manifest of
                                          // "rm\t/System/x", "rm\t/Library/Caches/../../etc", "rm\t/Library/Caches",
                                          // "snapshot\t;rm -rf /" → all echoed as rejected on stderr, exit 0.
                                          // Use a PATH where `rm` and `tmutil` are replaced by recording stubs: the
                                          // script calls `rm` and `tmutil` through $RM / $TMUTIL vars defaulting to
                                          // /bin/rm and /usr/bin/tmutil, which the test overrides.
test("adminScriptAcceptsAllowedLine")     // "rm\t/Library/Caches/com.vendor.y" → stub rm called with that path
```

Note for `leftoversGoToTrash`: inject the trashing through a `trash: (URL) throws -> Void` parameter that defaults to `FileManager.default.trashItem`, so the test can record calls instead of filling the real Trash.

- [ ] **Step 2:** Run `swift run CleanerKitTests`; expected: FAIL. **Step 3:** Implement and run; expected: PASS. `scripts/test.sh` passes.
- [ ] **Step 4: Commit** with the message `CleanerKit: deleter and admin script`.

---

### Task 9: Cleaner page in the app

**Files:** Create `Sources/Elements/CleanerController.swift`, `Sources/Elements/CleanerPage.swift`. Modify `Sources/Elements/MainWindow.swift`.

**Interfaces:**
- Consumes: CleanerKit (`Scanner`, `Cleaner`, `OsascriptAdminRunner`, `RunningSet.live()`, `InstalledApps.collect`, `CleanerEnvironment.live()`, `ProcessRunner`), `StatsController.refreshStorage()` (Task 2).
- Produces: `Page.cleaner` (title `Cleaner`, symbol `sparkles`, placed between `.lighting` and `.general`).

```swift
@MainActor final class CleanerController: ObservableObject {
    static let shared: CleanerController
    enum Phase { case idle, scanning, cleaning, done(CleanReport) }
    @Published private(set) var phase: Phase
    @Published private(set) var results: [CategoryID: [CleanItem]]   // filled per category as each finishes
    @Published var selected: Set<String>                              // item ids; seeded from defaultSelected && disabledReason == nil
    @Published private(set) var hasFullDiskAccess: Bool
    func scan()            // Task.detached: build ScanContext once (RunningSet.live, InstalledApps.collect), then a TaskGroup over CategoryID.allCases
    func clean()           // after confirmation; Task.detached Cleaner.clean; measures volume free before/after for snapshots; then refreshStorage(); then scan()
    func cancelScan()
    var selectedBytes: UInt64
    func openFullDiskAccessSettings()  // x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles
}
```

- [ ] **Step 1:** Build the page to match the spec's sketch:
  - **Scan** button (it becomes **Stop** while scanning).
  - One row per category: a tri-state checkbox, the title, an "(admin)" tag if any of its items needs admin, the size or "size unknown", and a spinner while that category is pending. A `DisclosureGroup` lists the items. Each item has its own checkbox, its title, its size, and its `disabledReason` in secondary text; a disabled item's checkbox is disabled.
  - A footer with **Selected: X** and **Clean**. Clean opens a confirmation alert: "Delete X? Caches and logs are deleted permanently." When admin items are selected, add "macOS will ask for your password."
  - A Full Disk Access banner with **Open Settings**, shown when it isn't granted.
  - After a clean: "Freed X", plus a list of skipped items with their reasons (and "Admin items skipped — password prompt was cancelled" when applicable).
  - Use `Local` for view-local state, not `@State`. Sizes use `ByteCountFormatter` with `.file` style.
  - The admin script URL is `Bundle.main.url(forResource: "clean-admin", withExtension: "sh")`. When it's missing (running from `swift run`), admin items get `disabledReason = "Run the built app for admin items"`.
  - Dry run comes from `ProcessInfo.processInfo.environment["ELEMENTS_CLEANER_DRY_RUN"] == "1"`.
- [ ] **Step 2:** Run `swift build` (expected: success), then `scripts/build-app.sh --install`.
- [ ] **Step 3:** Manual check, run with `ELEMENTS_CLEANER_DRY_RUN=1 ~/Applications/Elements.app/Contents/MacOS/Elements`. Open the Cleaner page and Scan. Check that every category fills in, that sizes look plausible against `du -sh ~/Library/Caches`, and that a running browser's cache shows "Open — quit to clean". Click Clean: the password prompt appears for admin items, and the console lists `DRY RUN would remove …` lines with no path outside the allowed roots. Then, without dry run, clean only **User caches → one small item** and **Trash**, and confirm the free storage stat goes up.
- [ ] **Step 4: Commit** with the message `Add Cleaner page`.

---

### Task 10: README

**Files:** Modify `README.md`

- [ ] **Step 1:**
  - Update the intro bullet list: menu bar stats now include internet speed and free storage, and there is a fourth bullet for **Junk cleaner**.
  - Under "Using it", add the Cleaner page as a fifth page: what Scan and Clean do, the one password prompt, and Full Disk Access (add **Full Disk Access** to install step 4 as optional, "lets the Cleaner reach Mail, Safari and app container caches").
  - Add a short **What the cleaner never touches** list, copied from the spec's anti-goals.
  - Note that the speed stat shows traffic in use, not a speed test.
- [ ] **Step 2:** Run `scripts/test.sh`. Expected: every runner prints `All tests passed`.
- [ ] **Step 3: Commit** with the message `README: network/storage stats and Cleaner`.
