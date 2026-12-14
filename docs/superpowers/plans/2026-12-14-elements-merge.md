# Elements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One lightweight native macOS app (`Elements`) that merges Make Magic (PC->Mac key layout) and G102 Lights (RGB + mouse buttons), with a settings window and an editable key-remap table.

**Architecture:** New SwiftPM package at `/Users/rahadul/Documents/mac-elements/elements`. `G102Kit` is copied unchanged from `logi-rgb`. A new `KeyRemapKit` library holds all testable key-remap logic (rule model, compiler to `hidutil` pairs + trigger-key table, hidutil runner/parser, key catalog, action runner). The `Elements` app target holds the engine (hidutil + event tap + device watching), the ported G102 controller/button remapper, and SwiftUI pages. The window is an AppKit `NSWindow` created on demand (not a SwiftUI `Window` scene, which auto-opens at launch on macOS 14); the menu bar item is a SwiftUI `MenuBarExtra`.

**Tech Stack:** Swift 6.4 toolchain with `swiftLanguageModes: [.v5]`, SwiftUI + AppKit, IOKit HID, `hidutil`, CGEventTap, SMAppService. No third-party dependencies. Command Line Tools only (no XCTest).

**Spec:** `docs/superpowers/specs/2026-12-14-elements-merge-design.md`

**Source projects (read-only, leave untouched):** `/Users/rahadul/Documents/mac-elements/make-magic` (`Sources/main.swift`), `/Users/rahadul/Documents/mac-elements/logi-rgb`.

## Global Constraints

- Minimum macOS 14 (`platforms: [.macOS(.v14)]`); universal binary (arm64 + x86_64).
- No third-party dependencies; no polling timers while idle (the only allowed timer is the 2 s retry until Accessibility is granted, then invalidated). Idle CPU ~0%.
- Never touch a MacBook's built-in keyboard (devices with Built-In = 1 are excluded).
- Tests are executable runners (`swift run G102KitTests`, `swift run KeyRemapKitTests`); no XCTest / swift-testing.
- Bundle id `com.local.elements`, app name `Elements`, `LSUIElement` true, signing identity `Elements Local Signing`.
- Settings: key rules in `~/Library/Application Support/Elements/keyboard-rules.json`; lighting presets/button map stay in `PresetStore` (UserDefaults); keyboard on/off in UserDefaults key `keyboardEnabled` (default true).
- Behavior parity: the default rule set must compile to exactly Make Magic's mapping (Task 4 pins this).
- All `git commit` messages end with the trailer line `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.

## Review Focus

- Corrupt or unreadable `keyboard-rules.json` must not crash or leave the keyboard unmapped: fall back to defaults and keep the bad file as `.bak` (Task 2 test).
- Two rules with the same source key and overlapping scope must be rejected, not silently "last one wins" (Task 4 test).
- More distinct tap-handled actions than the 8 trigger keys (F13-F20) must produce a clear error, not a wrong mapping (Task 4 test).
- The built-in MacBook keyboard must never appear in discovery (Task 5 test with a Built-In = 1 fixture line).
- Capturing a key in the editor while remaps are active would record the *remapped* key (Win would read as Option): the engine must suspend mappings during capture (Task 9, manual check).

---

## File Structure

```
elements/
  Package.swift
  .gitignore
  Sources/
    G102Kit/ ...                      (copied unchanged)
    g102ctl/main.swift                (copied unchanged)
    KeyRemapKit/
      HID.swift                       HIDUsage helpers
      KeyAction.swift                 KeyAction, Modifiers
      Rule.swift                      KeySource, DeviceScope, Rule
      RuleSet.swift                   RuleSet + defaults
      RuleStore.swift                 JSON load/save with corrupt fallback
      KeyCatalog.swift                mac keyCode <-> HID usage + names
      RuleCompiler.swift              compile(rules) -> CompiledRules
      HIDUtil.swift                   Keyboard, parse, JSON, run/apply/clear
      ActionRunner.swift              perform(KeyAction), decodeSystemDefinedKey
    Elements/
      ElementsApp.swift               @main, menu bar, app delegate
      WindowController.swift          on-demand NSWindow with SwiftUI content
      KeyEngine.swift                 hidutil + event tap + device watch
      LaunchAtLogin.swift
      MainWindow.swift                sidebar + page switch
      KeyboardPage.swift, RuleRow.swift, KeyCapture.swift
      MousePage.swift, LightingPage.swift, GeneralPage.swift
      ButtonRemapper.swift, LightingController.swift, ColorPalette.swift  (ported)
  Tests/
    G102KitTests/ ...                 (copied unchanged)
    KeyRemapKitTests/ main.swift, Harness.swift, <Area>Tests.swift
  Resources/ Info.plist, AppIcon.icns
  scripts/ build-app.sh, setup-signing.sh, test.sh
  README.md
```

---

### Task 1: Scaffold package and carry over G102Kit

**Files:**
- Create: `Package.swift`, `.gitignore`, `scripts/test.sh`, `Sources/KeyRemapKit/HID.swift`, `Tests/KeyRemapKitTests/{main,Harness}.swift`, `Sources/Elements/ElementsApp.swift` (placeholder)
- Copy: `logi-rgb/Sources/G102Kit`, `logi-rgb/Sources/g102ctl`, `logi-rgb/Tests/G102KitTests`, `logi-rgb/LICENSE`

**Interfaces:**
- Produces: `public typealias HIDUsage = UInt64`; `public enum HID { static func keyboard(_ usage: UInt64) -> HIDUsage; static func consumer(_ usage: UInt64) -> HIDUsage }` (keyboard page `0x7_0000_0000 | usage`, consumer page `0xC_0000_0000 | usage`). Test harness functions `test(_:_:)`, `expect(_:_:)`, `expectEqual(_:_:)` (same as `Tests/G102KitTests/Harness.swift`).

- [ ] **Step 1:** In `/Users/rahadul/Documents/mac-elements/elements`, run `git init`; copy the G102Kit sources, g102ctl, G102KitTests and LICENSE with `cp -R`; `.gitignore` = `.build/`, `build/`, `.DS_Store`, `.remember/`, `.superpowers/`.
- [ ] **Step 2:** Write `Package.swift` (tools 6.0, macOS 14, `swiftLanguageModes: [.v5]`) with targets: library `G102Kit`, library `KeyRemapKit`, executable `g102ctl` (G102Kit), executable `Elements` (G102Kit, KeyRemapKit), executable `G102KitTests` (path `Tests/G102KitTests`), executable `KeyRemapKitTests` (path `Tests/KeyRemapKitTests`, deps KeyRemapKit). Include the comment about Command Line Tools lacking XCTest.
- [ ] **Step 3:** Add `HID.swift`; copy `Harness.swift` into `Tests/KeyRemapKitTests`; `main.swift` there calls `hidTests()` and prints `All tests passed` / exits 1 on failures (same shape as the G102 runner). Add `hidTests()` in `HIDTests.swift` with test `hidUsageHelpers`: `expectEqual(HID.keyboard(0xE3), 0x7_0000_00E3)`, `expectEqual(HID.consumer(0xCD), 0xC_0000_00CD)`.
- [ ] **Step 4:** Placeholder `ElementsApp.swift`: `@main struct ElementsApp: App` with a `MenuBarExtra("Elements", systemImage: "keyboard") { Button("Quit") { NSApp.terminate(nil) } }`.
- [ ] **Step 5:** `scripts/test.sh` runs `swift run G102KitTests && swift run KeyRemapKitTests`. Run `swift build && scripts/test.sh`. Expected: build succeeds; output contains `All tests passed` twice.
- [ ] **Step 6:** `git add -A && git commit -m "Scaffold Elements package with G102Kit and test runners"`.

---

### Task 2: KeyAction, Rule, RuleSet model and RuleStore

**Files:**
- Create: `Sources/KeyRemapKit/{KeyAction,Rule,RuleSet,RuleStore}.swift`, `Tests/KeyRemapKitTests/RuleStoreTests.swift`
- Modify: `Tests/KeyRemapKitTests/main.swift` (call `ruleStoreTests()`)

**Interfaces:**
- Consumes: `HID`, `HIDUsage` (Task 1).
- Produces:
  - `public struct Modifiers: OptionSet, Codable, Hashable, Sendable` with `rawValue: UInt64`, statics `.command (1<<20)`, `.shift (1<<17)`, `.control (1<<18)`, `.option (1<<19)` (equal to `CGEventFlags` raw values).
  - `public enum KeyAction: Codable, Hashable, Sendable`: `.key(HIDUsage)`, `.media(HIDUsage)`, `.lockScreen`, `.missionControl`, `.launchpad`, `.combo(keyCode: UInt16, modifiers: Modifiers)`, `.disabled`; `public var title: String`; `public var needsTrigger: Bool` (true for lockScreen, missionControl, launchpad, combo, disabled; false for key, media); `public static let choices: [KeyAction]` (lock, Mission Control, Launchpad, previous/play-pause/next, mute, volume down/up, area screenshot Cmd+Shift+4, Cmd+R, disabled) for the UI picker.
  - `public enum KeySource: Codable, Hashable, Sendable`: `.key(HIDUsage)`, `.eject`.
  - `public enum DeviceScope: String, Codable, CaseIterable, Sendable`: `.nonApple`, `.apple`, `.all`.
  - `public struct Rule: Codable, Identifiable, Hashable, Sendable { var id: UUID; var source: KeySource; var action: KeyAction; var scope: DeviceScope; init(id: UUID = UUID(), source:, action:, scope:) }`.
  - `public struct RuleSet: Codable, Equatable, Sendable { var version: Int; var rules: [Rule]; static var defaults: RuleSet }`. `defaults` rules in this exact order, scope `.nonApple` unless noted: LWin(`0xE3`)->`.key(0xE2)`; LAlt(`0xE2`)->`.key(0xE3)`; RWin(`0xE7`)->`.key(0xE6)`; RAlt(`0xE6`)->`.key(0xE7)`; F1(`0x3A`)->lockScreen; F2(`0x3B`)->`.key(0x45)`; F3(`0x3C`)->missionControl; F4(`0x3D`)->launchpad; F5(`0x3E`)->combo(0x0F,[.command]); F6(`0x3F`)->combo(0x15,[.command,.shift]); F7..F12 (`0x40`..`0x45`)->`.media` consumer `0xB6, 0xCD, 0xB5, 0xE2, 0xEA, 0xE9`; then scope `.apple`: F5->combo(0x0F,[.command]), F6->combo(0x15,[.command,.shift]); then scope `.all`: `.eject`->lockScreen. All keyboard usages go through `HID.keyboard`.
  - `public struct RuleStore { init(url: URL); static var standardURL: URL; func load() -> RuleSet; func save(_ set: RuleSet) throws }`.

- [ ] **Step 1: Write failing tests** in `RuleStoreTests.swift` using a temp directory URL: `loadMissingFileReturnsDefaults` (`expectEqual(store.load().rules.count, RuleSet.defaults.rules.count)`); `saveThenLoadRoundTrips` (edit one rule's action, save, load, `expectEqual` the rules); `corruptFileFallsBackAndKeepsBackup` (write `"not json"` to the file; `load()` equals defaults count; file `<name>.json.bak` exists with the original bytes; next `load()` still works); `defaultsHaveEjectAndAppleRules` (one `.eject` rule with action `.lockScreen`; exactly two `.apple` rules).
- [ ] **Step 2:** Run `swift run KeyRemapKitTests`. Expected: compile error (types missing).
- [ ] **Step 3:** Implement the types above. `save` creates the parent directory and writes pretty-printed, sorted-keys JSON atomically. `load` on decode failure moves the file to `<url>.bak` (replacing an existing `.bak`) and returns `.defaults`.
- [ ] **Step 4:** Run `swift run KeyRemapKitTests`. Expected: `All tests passed`.
- [ ] **Step 5:** Commit `"Add key rule model and JSON store"`.

---

### Task 3: KeyCatalog (mac key code <-> HID usage, names)

**Files:**
- Create: `Sources/KeyRemapKit/KeyCatalog.swift`, `Tests/KeyRemapKitTests/KeyCatalogTests.swift`
- Modify: `main.swift` (call `keyCatalogTests()`)

**Interfaces:**
- Consumes: `HID`.
- Produces: `public struct CatalogKey: Hashable, Sendable { let usage: HIDUsage; let name: String; let macKeyCode: UInt16 }`; `public enum KeyCatalog { static let keys: [CatalogKey]; static func key(forMacKeyCode: UInt16) -> CatalogKey?; static func key(forUsage: HIDUsage) -> CatalogKey?; static func name(for usage: HIDUsage) -> String }` (`name` falls back to `"Key 0x%X"` of the low 16 bits for unknown usages; media usages get names Previous/Play-Pause/Next/Mute/Volume Down/Volume Up).

- [ ] **Step 1: Write failing tests:** `macKeyCodesMapToHID`: key code 55 -> `HID.keyboard(0xE3)`, 58 -> `0xE2`, 54 -> `0xE7`, 61 -> `0xE6`, 122 (F1) -> `0x3A`, 96 (F5) -> `0x3E`, 105 (F13) -> `0x68`, 0 (A) -> `0x04`; `unknownKeyCodeIsNil`: `key(forMacKeyCode: 999) == nil`; `usagesAndKeyCodesAreUnique` (no duplicate usage or keyCode across `keys`); `namesAreReadable`: `name(for: HID.keyboard(0xE3))` contains `"Win"`, `name(for: HID.keyboard(0xE2))` contains `"Alt"`, unknown usage starts with `"Key "`.
- [ ] **Step 2:** Run tests; expected compile failure.
- [ ] **Step 3:** Implement the table: modifiers (L/R Ctrl, Shift, Alt/Option, Win/Command, Caps Lock), F1-F20, letters, digits, Esc, Tab, Return, Space, Delete, Forward Delete, arrows, Home/End/PageUp/PageDown, punctuation. Use standard macOS virtual key codes (Carbon `kVK_*`) and USB HID keyboard usages. Names for modifier keys read e.g. `"Left Win"`, `"Left Alt"` (PC labels, since the UI is for PC keyboards).
- [ ] **Step 4:** Run tests; expected `All tests passed`.
- [ ] **Step 5:** Commit `"Add key catalog"`.

---

### Task 4: RuleCompiler with parity test

**Files:**
- Create: `Sources/KeyRemapKit/RuleCompiler.swift`, `Tests/KeyRemapKitTests/RuleCompilerTests.swift`
- Modify: `main.swift`

**Interfaces:**
- Consumes: `RuleSet`, `Rule`, `KeyAction`, `HID` (Tasks 1-2).
- Produces:
  - `public struct KeyPair: Equatable, Sendable { let src: HIDUsage; let dst: HIDUsage }`
  - `public struct CompiledRules: Equatable, Sendable { var nonApple: [KeyPair]; var apple: [KeyPair]; var triggers: [Int64: KeyAction]; var eject: KeyAction? }` (`triggers` keyed by macOS virtual key code of the trigger key)
  - `public enum CompileError: Error, Equatable { case duplicateSource(KeySource); case tooManyTriggeredActions(max: Int); case invalidEjectAction; case duplicateEject }`
  - `public func compile(_ rules: [Rule]) throws -> CompiledRules`
  - `public enum TriggerKeys { static let all: [(usage: HIDUsage, keyCode: Int64)] }` = F13..F20: usages `0x68...0x6F`, key codes `105, 107, 113, 106, 64, 79, 80, 90`.
- Behavior: rules are processed in order. Actions with `needsTrigger` get a trigger key allocated per *distinct action* in order of first appearance (so the same action from several source keys shares one trigger); the pair is `(source, trigger usage)` and `triggers[keyCode] = action`. `.key`/`.media` actions map directly (`media` usage already carries the consumer page). `.nonApple` rules go to `nonApple`, `.apple` to `apple`, `.all` to both. A `.eject` source never consumes a trigger: its action goes to `eject`; it must be `needsTrigger` (else `invalidEjectAction`); two eject rules -> `duplicateEject`. Same source key twice in one list -> `duplicateSource`. A rule whose source equals its direct destination is skipped.

- [ ] **Step 1: Write failing tests:**
  - `defaultsMatchMakeMagic`: compile `RuleSet.defaults.rules`; `nonApple` equals exactly this list of `(src,dst)` using `HID.keyboard`/`HID.consumer`: `(E3,E2) (E2,E3) (E7,E6) (E6,E7) (3A,68) (3B,45) (3C,69) (3D,6A) (3E,6B) (3F,6C) (40,consumer B6) (41,consumer CD) (42,consumer B5) (43,consumer E2) (44,consumer EA) (45,consumer E9)`; `apple` equals `[(3E,6B),(3F,6C)]`; `triggers == [105: .lockScreen, 107: .missionControl, 113: .launchpad, 106: .combo(keyCode: 0x0F, modifiers: [.command]), 64: .combo(keyCode: 0x15, modifiers: [.command, .shift])]`; `eject == .lockScreen`.
  - `duplicateSourceRejected`: two nonApple rules for F1 -> `throws CompileError.duplicateSource(.key(HID.keyboard(0x3A)))`; but one `.nonApple` and one `.apple` rule for F1 compile fine; `.all` plus `.nonApple` for the same key is a duplicate.
  - `triggerPoolExhausted`: 9 rules each with a distinct `.combo` action -> `tooManyTriggeredActions(max: 8)`; 8 distinct plus a repeat of one of them compiles.
  - `ejectRules`: eject with `.key(...)` -> `invalidEjectAction`; two eject rules -> `duplicateEject`.
- [ ] **Step 2:** Run tests; expected compile failure.
- [ ] **Step 3:** Implement `compile` as described (a small helper `try` pattern; no global state).
- [ ] **Step 4:** Run tests; expected `All tests passed`.
- [ ] **Step 5:** Commit `"Compile rules to hidutil pairs and trigger table"`.

---

### Task 5: HIDUtil (keyboard discovery, JSON, runner)

**Files:**
- Create: `Sources/KeyRemapKit/HIDUtil.swift`, `Tests/KeyRemapKitTests/HIDUtilTests.swift`
- Modify: `main.swift`

**Interfaces:**
- Consumes: `KeyPair` (Task 4).
- Produces: `public struct Keyboard: Hashable, Sendable { vendor: Int; product: Int; name: String; isApple: Bool; var matching: String }` (`matching` = `{"VendorID":<v>,"ProductID":<p>}`); `public enum HIDUtil { static func parseKeyboards(_ output: String) -> [Keyboard]; static func mappingJSON(_ pairs: [KeyPair]) -> String; static let clearJSON: String; @discardableResult static func run(_ args: [String]) -> String; static func externalKeyboards() -> [Keyboard]; static func apply(_ pairs: [KeyPair], to: Keyboard); static func clear(_ keyboard: Keyboard) }`.
- Port `hidutil(_:)`, `externalKeyboards()` parsing and the Apple vendor set `[0x05AC, 0x004C]` verbatim in behavior from `make-magic/Sources/main.swift` lines 63-115. `mappingJSON([])` returns the same string as `clearJSON` (`{"UserKeyMapping":[]}`); non-empty uses the `HIDKeyboardModifierMappingSrc`/`Dst` format of main.swift lines 37-42.

- [ ] **Step 1: Write failing tests** with this fixture (columns are space-separated as printed by `hidutil list --matching keyboard`):
  ```
  Services:
  VendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class Product UserClass Built-In
  0x258a   0x2a      0x1100000  1         6     0x100026075 USB       AppleUserHIDEventService Gaming KB AppleUserHIDEventDriver 0
  0x5ac    0x24f     0x1400000  1         6     0x100000111 USB       AppleUserHIDEventService Magic Keyboard AppleUserHIDEventDriver 0
  0x5ac    0x341     0x0        1         6     0x100000222 SPI       AppleUserHIDEventService Apple Internal Keyboard / Trackpad AppleUserHIDEventDriver 1

  Devices:
  VendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class Product UserClass Built-In
  0x1234   0x1       0x1        1         6     0x1         USB       AppleUserHIDDevice Ghost AppleUserHIDDevice 0
  ```
  `parsesExternalKeyboardsOnly`: result has 2 keyboards: `Gaming KB` (vendor `0x258a`, product `0x2a`, `isApple == false`) and `Magic Keyboard` (`isApple == true`); `builtInKeyboardExcluded` (no name contains "Internal"); `devicesSectionIgnored` (no "Ghost"); `duplicateServicesCollapsed` (repeat a line -> still one entry); `mappingJSONFormat`: `mappingJSON([KeyPair(src: HID.keyboard(0xE3), dst: HID.keyboard(0xE2))])` == `{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":30064771299,"HIDKeyboardModifierMappingDst":30064771298}]}`; `emptyMappingIsClear`.
- [ ] **Step 2:** Run tests; expected compile failure.
- [ ] **Step 3:** Implement by moving the logic from main.swift into these functions (parser takes the string; `externalKeyboards()` = `parseKeyboards(run(["list","--matching","keyboard"]))`; `apply` runs `property --matching <k.matching> --set <json>`).
- [ ] **Step 4:** Run tests; expected `All tests passed`. Also run `hidutil list --matching keyboard` once and confirm the column layout still matches the fixture.
- [ ] **Step 5:** Commit `"Add hidutil runner and keyboard discovery"`.

---

### Task 6: ActionRunner and Eject decoding

**Files:**
- Create: `Sources/KeyRemapKit/ActionRunner.swift`, `Tests/KeyRemapKitTests/ActionRunnerTests.swift`
- Modify: `main.swift`

**Interfaces:**
- Consumes: `KeyAction`, `Modifiers`.
- Produces: `public enum ActionRunner { static func perform(_ action: KeyAction) }` and `public func decodeSystemDefinedKey(data1: Int) -> (keyCode: Int, isDown: Bool, isRepeat: Bool)`.
- `perform` ports `lockScreen`, `openApp`, `postCombo` from `make-magic/Sources/main.swift` lines 119-154 (lock via private `SACLockScreenImmediate`, falling back to Ctrl+Cmd+Q; Mission Control app; Apps.app then Launchpad.app). `.combo` posts key down+up with `modifiers.rawValue` as `CGEventFlags`. `.key`, `.media`, `.disabled` do nothing here. `decodeSystemDefinedKey` is the arithmetic of lines 173-175.

- [ ] **Step 1: Write failing tests:** `ejectDown`: `decodeSystemDefinedKey(data1: (14 << 16) | (0xA << 8))` == `(14, true, false)`; `ejectUp` with `0xB << 8` -> `isDown == false`; `repeatFlag`: `| 1` -> `isRepeat == true`; `modifiersMatchCGEventFlags`: `Modifiers.command.rawValue == CGEventFlags.maskCommand.rawValue` and same for shift, control, option (`.maskAlternate`).
- [ ] **Step 2:** Run tests; expected compile failure.
- [ ] **Step 3:** Implement as described.
- [ ] **Step 4:** Run tests; expected `All tests passed`.
- [ ] **Step 5:** Commit `"Add action runner and Eject decoding"`.

---

### Task 7: KeyEngine (app target)

**Files:**
- Create: `Sources/Elements/KeyEngine.swift`

**Interfaces:**
- Consumes: `RuleStore`, `RuleSet`, `compile`, `CompiledRules`, `CompileError`, `HIDUtil`, `Keyboard`, `ActionRunner`, `decodeSystemDefinedKey`.
- Produces: `@MainActor final class KeyEngine: ObservableObject` with `static let shared`; `@Published var rules: RuleSet` (didSet: save via `RuleStore(url: RuleStore.standardURL)`, recompile, reapply if enabled); `@Published private(set) var enabled: Bool` plus `func setEnabled(_ on: Bool)` (persists UserDefaults `keyboardEnabled`, default true); `@Published private(set) var mappedKeyboards: [Keyboard]`; `@Published private(set) var needsAccessibility: Bool`; `@Published private(set) var ruleError: String?` (set from `CompileError`, in which case the previous compiled rules stay active); `func start()` (call once at launch); `func suspendForCapture()` / `func resumeAfterCapture()` (clear hidutil mappings and disable the tap while the editor records a key, then restore if enabled); `func resetToDefaults()`; `func refreshAccessibility()`.
- Behavior to port from `make-magic/Sources/main.swift`: serial `hidQueue` for hidutil work; map every external keyboard (`isApple ? compiled.apple : compiled.nonApple`), skip applying when the pair list is empty; clear mappings for all `mapped` keyboards on disable and on `applicationWillTerminate`; re-apply (debounced 1 s) on `IOHIDEventService` first-match notifications and `NSWorkspace.didWakeNotification`; event tap on `.cghidEventTap` for keyDown/keyUp/NX_SYSDEFINED(14) that swallows trigger key codes in `compiled.triggers` (perform once on non-repeat keyDown via `ActionRunner.perform`), turns Eject (key 14) into `compiled.eject` and swallows it only when `eject != nil`, and re-enables itself on timeout/user-input disable. The tap callback reads the current `CompiledRules` through the main actor (`MainActor.assumeIsolated`, as in `ButtonRemapper`). If the tap cannot be created, retry on a 2 s timer until `AXIsProcessTrusted()`, then invalidate the timer. `AXIsProcessTrustedWithOptions` prompt once at `start()`.

- [ ] **Step 1:** Implement `KeyEngine` as specified. No unit tests (system integration); verification is Step 2.
- [ ] **Step 2:** Run `swift build`. Expected: builds without errors. (Behavior is verified in Task 12.)
- [ ] **Step 3:** Commit `"Add KeyEngine (hidutil + event tap)"`.

---

### Task 8: App shell, menu bar, on-demand window, General page

**Files:**
- Create: `Sources/Elements/{WindowController,LaunchAtLogin,MainWindow,GeneralPage}.swift`
- Modify: `Sources/Elements/ElementsApp.swift`

**Interfaces:**
- Consumes: `KeyEngine.shared` (Task 7); `LightingController.shared` is wired in Task 10.
- Produces: `@MainActor final class WindowController { static let shared; func show() }` (creates the `NSWindow` titled "Elements", 760x520, `isReleasedWhenClosed = false`, content `NSHostingView(rootView: MainWindow())`; on close sets `contentView = nil` to free the SwiftUI tree; `show()` recreates if needed and calls `NSApp.activate`); `@MainActor final class LaunchAtLogin: ObservableObject { static let shared; @Published var isEnabled: Bool (set registers/unregisters SMAppService.mainApp; on error sets lastError and reverts) ; @Published var lastError: String? }`; `enum Page: String, CaseIterable { case keyboard, mouse, lighting, general }`; `MainWindow` = `NavigationSplitView` with a sidebar list of pages (SF Symbols `keyboard`, `computermouse`, `light.max`, `gearshape`) and a detail switch; Keyboard/Mouse/Lighting detail show placeholder `Text` until Tasks 9-10.
- `ElementsApp`: `@NSApplicationDelegateAdaptor` delegate sets `.accessory` policy, calls `KeyEngine.shared.start()`, opens the window on first launch only (UserDefaults `didShowWindow`) and on `applicationShouldHandleReopen`. Menu bar content (`MenuBarExtra` menu style): toggle "Keyboard remap" bound to `KeyEngine.enabled`; toggle "Lights" (wired in Task 10); "Open Elements…" (⌘,); `Toggle("Launch at Login")`; "Quit Elements" (⌘Q). Menu bar icon: `keyboard.fill` when enabled, `keyboard` when off.
- `GeneralPage`: Launch at login toggle; permissions section with rows "Accessibility" (granted/not granted + "Open Settings" button to `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`) and "Input Monitoring" (wired in Task 10); permission status re-read on `NSApplication.didBecomeActiveNotification` (no timer); app version text.

- [ ] **Step 1:** Implement the files above.
- [ ] **Step 2:** Run `swift build`; expected success. Then `swift run Elements &` : menu bar icon appears, window opens on first launch, sidebar switches pages, closing the window keeps the app running, menu "Open Elements…" reopens it. Quit via the menu. Report what you observed.
- [ ] **Step 3:** Commit `"Add app shell, menu bar and on-demand window"`.

---

### Task 9: Keyboard page with editable rules and key capture

**Files:**
- Create: `Sources/Elements/{KeyboardPage,RuleRow,KeyCapture}.swift`
- Modify: `MainWindow.swift` (route `.keyboard`)

**Interfaces:**
- Consumes: `KeyEngine` (rules, enabled, mappedKeyboards, ruleError, suspendForCapture/resumeAfterCapture, resetToDefaults), `KeyCatalog`, `KeyAction.choices`, `DeviceScope`, `Rule`.
- Produces: `KeyboardPage` showing: header with the on/off switch and the list of remapped keyboards (names; Apple ones tagged); a table of rules, each row = source key button (click to capture), arrow, action `Picker` (`KeyAction.choices` plus "Another key…" which opens a `KeyCatalog` key picker, and "Shortcut…" which captures a combo), scope picker (`PC keyboards` / `Apple keyboards` / `All`), delete button; "Add rule" and "Reset to defaults" (confirmation alert) buttons; an inline red `ruleError` message. `KeyCapture` is an `NSViewRepresentable`/local `NSEvent` monitor helper: `func captureKey(completion: (CatalogKey?) -> Void)` listening for `.keyDown` and `.flagsChanged` (modifier key codes resolved with `KeyCatalog.key(forMacKeyCode:)`; unknown codes ignored with a "Key not supported" hint; Esc cancels). It calls `KeyEngine.suspendForCapture()` before listening and `resumeAfterCapture()` on every exit path (capture, cancel, window close).
- Edits write back through `engine.rules.rules` so the engine saves and re-applies.

- [ ] **Step 1:** Implement the page and capture helper.
- [ ] **Step 2:** Run `swift build`; expected success.
- [ ] **Step 3:** Manual check with a PC keyboard (state plainly if no PC keyboard is available): rule list shows the 17 default rows; capturing the Win key shows "Left Win", not "Left Alt"/Option (proves remaps were suspended); change F8 -> Mission Control and confirm the key behaves as such; add a duplicate F1 rule and confirm the red error appears and the previous mapping stays active; Reset to defaults restores 17 rows.
- [ ] **Step 4:** Commit `"Add editable keyboard remap page"`.

---

### Task 10: Mouse and Lighting pages (port G102 Lights)

**Files:**
- Copy then modify: `logi-rgb/Sources/G102Lights/{LightingController,ButtonRemapper,ColorPalette}.swift` -> `Sources/Elements/`
- Create: `Sources/Elements/{MousePage,LightingPage}.swift`
- Modify: `MainWindow.swift`, `GeneralPage.swift`, menu in `ElementsApp.swift`

**Interfaces:**
- Consumes: ported `LightingController.shared` (properties as in the source: `state`, `presets`, `presetName`, `buttonMap`, `connected`, `permissionNeeded`, `accessibilityNeeded`, `gHubRunning`, `lastError`, `selectedZone`, `isOff`, methods `setColor`, `openColorPanel`, `setOff`, `reapply`, `savePreset`, `applyPreset`, `deletePreset`, `setAction`, `openAccessibilitySettings`, `openInputMonitoringSettings`, `relaunch`), `MouseButton`, `ButtonAction`.
- Modifications to the ported controller (my calls, state them in the commit message): remove its `launchAtLogin` property and `ServiceManagement` import (now `LaunchAtLogin.shared`); replace the 10 s G HUB `Timer` with a public `func checkGHub()` called from `LightingPage.onAppear` and on `NSApplication.didBecomeActiveNotification`; keep everything else (HID monitor, wake reapply, button spy, restore on terminate) unchanged.
- `LightingPage`: port of `PopoverView` sections header/permission box/G HUB warning/mode picker/colors/speed/brightness/presets, laid out for the window (no fixed 300 pt width; content max width ~460). `MousePage`: the "Buttons" section (Accessibility box + a `Picker` row per `MouseButton`), with the connection status line. Menu "Lights" toggle -> `LightingController.shared.setOff(!on)`. General page "Input Monitoring" row shows `permissionNeeded` with the Open Settings / Relaunch buttons.
- `LightingController.shared` must still be created at launch (call it in the app delegate) so replug/wake reapply works with the window closed.

- [ ] **Step 1:** Copy the three files, apply the modifications, build the pages.
- [ ] **Step 2:** Run `swift build && scripts/test.sh`; expected success and `All tests passed` twice.
- [ ] **Step 3:** Manual check (state plainly if the G102 is not connected): mode/color/brightness changes reach the mouse live; a preset can be saved, applied and deleted; remapping Back to Play/Pause works after granting Accessibility; unplug/replug re-applies the look; closing the window leaves lighting working.
- [ ] **Step 4:** Commit `"Port G102 lighting and button remap pages"`.

---

### Task 11: Packaging: Info.plist, icon, signing, build script, README

**Files:**
- Create: `Resources/Info.plist`, `Resources/AppIcon.icns` (copy from `make-magic/Resources/AppIcon.icns`), `scripts/build-app.sh`, `scripts/setup-signing.sh`, `README.md`

**Interfaces:**
- Produces: `scripts/build-app.sh [--install]` -> `build/Elements.app`; `scripts/setup-signing.sh` creates identity `Elements Local Signing`.

- [ ] **Step 1:** `Info.plist`: `CFBundleIdentifier com.local.elements`, name/display name `Elements`, executable `Elements`, `CFBundleIconFile AppIcon`, version `1.0`, `LSMinimumSystemVersion 14.0`, `LSUIElement true`, `NSHighResolutionCapable true`.
- [ ] **Step 2:** `setup-signing.sh` = `logi-rgb/scripts/setup-signing.sh` with `NAME="Elements Local Signing"`. `build-app.sh`: for each of `arm64-apple-macosx14.0` and `x86_64-apple-macosx14.0` run `swift build -c release --triple <t> --product Elements`, `lipo -create` the two binaries into `build/Elements.app/Contents/MacOS/Elements`, copy plist and icon, sign with the local identity (fall back to ad hoc with the same warning as the source script, using `--options runtime` only for the local identity), `--install` copies to `~/Applications` after `pkill -x Elements`.
- [ ] **Step 3:** Run `scripts/setup-signing.sh && scripts/build-app.sh`. Expected: `Built build/Elements.app`; `lipo -archs build/Elements.app/Contents/MacOS/Elements` prints `x86_64 arm64` (either order); `codesign -v build/Elements.app` exits 0; `du -sh build/Elements.app` reported (expect a few MB).
- [ ] **Step 4:** `README.md`: what it does (both feature lists, the default key table), install/permissions (Accessibility for key remap and button remap, Input Monitoring for lighting), build, tests, `g102ctl` usage, credits (OpenRGB note from the G102 README), license MIT.
- [ ] **Step 5:** Commit `"Add packaging, signing script and README"`.

---

### Task 12: End-to-end verification

**Files:** none (report only).

- [ ] **Step 1:** Quit any running Make Magic / G102 Lights. Run `scripts/build-app.sh --install` and `open ~/Applications/Elements.app`; grant Accessibility and Input Monitoring; click Relaunch if prompted.
- [ ] **Step 2:** Walk the parity table and report pass/fail per item, saying so when hardware is unavailable: PC keyboard Win->Option, Alt->Command, F1 lock, F3 Mission Control, F4 Launchpad, F5 Cmd+R, F6 area screenshot, F7-F12 media/volume, F2->F12; Apple keyboard Eject lock, F5, F6; MacBook built-in keyboard unchanged; turn the switch off and confirm `hidutil property --get "UserKeyMapping"` shows no mapping on the external keyboard; quit and confirm the same.
- [ ] **Step 3:** Weight check: with the window closed, run `ps -o %cpu,rss,command -p $(pgrep -x Elements)` three times, 10 s apart. Expected: ~0.0 %CPU; report RSS in MB.
- [ ] **Step 4:** Report results, including anything not verified. Leave `make-magic/` and `logi-rgb/` untouched.
