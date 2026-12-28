# Elements

A native macOS menu bar app in Swift: key remapping, Logitech G102/G203 lighting and buttons, menu bar stats,
Bluetooth, a junk cleaner, storage tools, utilities and alerts. One app that stays tiny and idle.

## Priorities, in order

1. **Never harm the user's Mac.** No system files, no data loss, no password prompts.
2. **Performance.** Idle cost must stay near zero (about 1% CPU with stats shown, about 25 MB memory). A feature that
   costs CPU, memory or energy while nobody is looking at it is a bug.
3. **Native and small.** Swift and Apple frameworks only. No third-party dependencies, no Electron, no rewrite
   in another language.

## Build, test, install

- Toolchain: **Command Line Tools only** (no Xcode). Swift Package, macOS 14+, Swift 5 language mode.
- Test: `scripts/test.sh`. XCTest and swift-testing don't work here, so tests are executable runners in
  `Tests/*Tests/` with a small `test()` / `expect()` harness. Add new test functions to that target's `main.swift`.
- Build the app: `scripts/build-app.sh` (universal, signed with the local "Make Magic Local Signing" certificate
  so macOS permissions survive rebuilds). `--install` copies it to `~/Applications`. The user also runs a copy
  in `/Applications`, so update both and relaunch with `open -g /Applications/Elements.app`.
- Don't use `swift build -c release` for the whole package (test targets fail); use the scripts.
- The screen can't be captured from here. Check layouts with `Elements.app/Contents/MacOS/Elements --screenshots <dir>`,
  which renders every page and the panel to PNGs, then read them.
- Measure idle CPU by comparing `ps -o time= -p <pid>` over 60 to 90 seconds; `sample <pid>` shows hot spots.

## Performance rules

These come from measuring the app. Follow them for every change.

**Do no work nobody can see**
- Poll only while something is watching, using a watcher count: views call `watch(true)` in `onAppear` and
  `watch(false)` in `onDisappear` (see `BluetoothController`, `TopApps`). The timer stops at zero.
- The menu bar panel's SwiftUI content is created when it opens and freed when it closes (`contentView = nil`).
  The settings window is created on demand and freed on close. Never keep hidden views alive.
- Stats read **only the metrics that are needed**: the menu bar's, the alerts', and the open panel's visible parts
  (`StatsController.needed`, `SystemSampler.sample(_:)`). A part switched off on the Menu Bar page does no work.
- Sampling pauses while the displays sleep or the user switches out of the session.
- Prefer events to polling: workspace and distributed notifications, IOKit matching callbacks, Carbon hot keys,
  `NSWorkspace.didWakeNotification`. If you must poll, use the slowest rate that still feels right (battery every
  5 minutes, alerts every 30 seconds, update check daily) and set a generous `Timer.tolerance` (about 25%).

**Re-render and redraw only on real change**
- Every `@Published` assignment re-renders every observer even when the value is equal. Assign only on change:
  `if new != old { old = new }`.
- Publish formatted values (strings that change less often), not raw readings. `snapshot` is deliberately not published.
- Keep each view observing only the controller it shows, so one change re-renders one section.
- The menu bar item is AppKit (`StatusItemController`): one custom-drawn template image, repainted only when its
  text changes. Its length changes in 6 pt steps. Never set `NSStatusBarButton.image` or use a SwiftUI
  `MenuBarExtra` label for live values: each forces a layout pass, and on macOS 26+ every item change is
  snapshotted and sent to the system menu bar process.

**Keep the main thread light**
- Scans, hashing, `system_profiler`, process lists and file walks run in `Task.detached` or on a background queue,
  and results come back to the main actor. Make long jobs cancellable.
- Cache what never changes (SMC key info, SF Symbol images, the CPU timebase).

**Before adding a feature**, decide what it costs while idle. If it has an ongoing cost (a timer, a tap, a
watcher), make it off by default or give the user a switch to turn it off. Clipboard history and the high-CPU
alert are off by default for this reason. Then measure idle CPU before and after.

## Safety rules (Cleaner, Storage, uninstaller)

- **Never delete system files.** Nothing under `/System`, and nothing Apple-owned (`com.apple.*`) in caches,
  leftovers or the uninstaller. Respect `PathRules` and the protected-path checks; never weaken them.
- **No admin or password prompts, ever.** Clean only what the user's own account owns; skip anything that needs root.
- Leftovers, large/old files, duplicates and uninstalled apps go to the **Trash** (recoverable). Only rebuildable
  caches and logs are deleted outright.
- Don't clean the cache of a running app: defer it until the app quits (the waiting list).
- Duplicates: at least one copy of each group is always kept, whatever is ticked.
- New cleaning logic goes in `CleanerKit` with tests in `Tests/CleanerKitTests` (use `FakeHome`) before it reaches the UI.
- Never run a real clean, trash or uninstall on the user's Mac to test. Use tests, the dry run, or the screenshot renderer.

## Code conventions

- No `@State` (its macro plugin is missing with Command Line Tools). Use `@StateObject private var x = Local(value)`
  and `x.value`.
- Shared state lives in `@MainActor final class X: ObservableObject { static let shared = X() }`. Settings are
  stored in `UserDefaults` (domain `com.local.elements`) with dotted keys such as `panel.order` or `stats.interval`.
- Timer and notification callbacks hop back with `MainActor.assumeIsolated { ... }`.
- Pure logic goes in the kits (`SystemStatsKit`, `CleanerKit`, `KeyRemapKit`, `G102Kit`, `CursorKit`) so it can be tested.
  The `Elements` target is UI and system glue.
- Notifications go through `Notifier.shared.post(...)`, which does nothing in screenshot mode. Global shortcuts go
  through `HotKeys` (Carbon, no permission needed).
- Comments say why, not what. Keep them short.
- When `defaultOrder` or a stored layout changes shape, migrate saved settings once (see `PanelSettings.orderVersion`).

## UI and copy

- Plain words a non-developer understands. Say what happens ("Moves to the Trash"), not how it works internally.
- The panel is a borderless Liquid Glass panel on macOS 26+ (frosted material before). Every section and every part
  inside a section can be switched off on the Menu Bar page. New sections must be optional too.
- Settings for a feature live on the page they belong to (Bluetooth, Mouse, Lighting, Storage, Cleaner, Menu Bar,
  General). Update `README.md` when behaviour changes.

## Git and releases

- The repository is this folder (`elements/`). The parent folder is not a repository.
- Commit only when asked; push and release only when asked.
- Release: bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`, update the zip name in
  the README, run the tests, run `scripts/build-app.sh`, then
  `ditto -c -k --sequesterRsrc --keepParent Elements.app Elements-X.Y.Z.zip` plus a `.sha256` file in `build/`.
  Push, then `gh release create vX.Y.Z ... --latest` with notes. Download the release back and check the checksum.
  The in-app update check reads the latest GitHub release.
