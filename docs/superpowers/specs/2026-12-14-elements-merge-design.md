# Elements: Make Magic + G102 Lights in one app (design)

## Intent
One lightweight native macOS app replacing two menu-bar apps (`make-magic`, `logi-rgb`), with a real settings window and editable key remapping. The owner wants a single install, one set of permissions, and the ability to change keys without editing code.

## Goals
- All existing features: PC->Mac keyboard layout, Apple-keyboard extras (Eject lock, F5/F6), G102/G203 RGB (Solid, Breathe, Cycle, Wave, Zones, Off, presets, reapply on replug/wake), G102 button remap.
- GUI: menu-bar icon (on/off, launch at login, open window) + settings window with sidebar: Keyboard, Mouse, Lighting, General.
- Keyboard page: editable key -> action table, pre-filled with the Make Magic map; add/edit/reset rows; "press a key" capture. (My call: full editing, since the owner asked for a GUI with key remap.)
- Lightweight: pure Swift/SwiftUI+AppKit, no third-party deps, no polling, near-0% idle CPU, universal binary.

## Non-goals
- Per-app profiles, macros, support for other mouse models.
- Notarization / App Store.

## Anti-goals
- Regressing either app's behavior. Never touching a MacBook's built-in keyboard.

## Constraints
- Min macOS 14 (G102 Lights requirement). Needs Accessibility + Input Monitoring.
- Command Line Tools only: no XCTest, tests stay as an executable runner (`swift run`).
- Local signing cert so permissions persist across rebuilds.

## Approaches
1. **New SwiftPM project reusing both codebases (chosen, my call).** Keep `G102Kit` as-is; extract Make Magic's logic from its single file into a `KeyRemapKit` library with a data-driven rule model; new SwiftUI app target. Trade-off: one-time refactor of Make Magic, but the result is testable and editable.
2. Grow Make Magic's single file and embed G102Kit. Faster, but hard-coded map stays and one giant file.
3. Keep two apps and add a launcher. Does not meet "one software".

## Structure
- `G102Kit` (moved unchanged), `g102ctl` CLI, `KeyRemapKit` (rules, hidutil applier, event tap, Apple/non-Apple device filter), `Elements` app (SwiftUI window + menu-bar), tests runner.
- Settings stored as JSON in Application Support; defaults = current Make Magic map.
- Old folders left untouched until the new app is verified.

## Left to the builder
Exact action vocabulary, UI layout details, icon, version numbering.
