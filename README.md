# Elements

One small macOS menu bar app that combines:

- **Make Magic**: makes a PC keyboard behave like an Apple Magic Keyboard, with an editable key table.
- **G102 Lights**: RGB lighting and button remapping for a Logitech G102 / G203 LIGHTSYNC mouse, without G HUB.

It's native Swift with no dependencies. The universal app is about 3.5 MB.

## Using it

The menu bar icon turns key remapping on or off, toggles the mouse lights, opens the window, and sets Launch at Login.
The window has four pages:

- **Keyboard**: a table of rules (key -> action). Click a key to change it by pressing the new one, pick an action
  (lock screen, Mission Control, Launchpad, media keys, a shortcut, another key, or nothing), and choose whether the rule
  applies to PC keyboards, Apple keyboards or both. "Reset to defaults" restores the layout below.
- **Mouse**: remap the middle, back, forward and DPI buttons.
- **Lighting**: Solid, Breathe, Cycle, Wave, Zones, Off, speed, brightness and presets.
- **General**: launch at login and permission status.

### Default key map

| PC keyboard | Becomes |
|---|---|
| Win / Alt | Option / Command |
| F1 | Lock screen |
| F2 | F12 |
| F3 / F4 | Mission Control / Launchpad |
| F5 | Cmd+R |
| F6 | Area screenshot (Cmd+Shift+4) |
| F7-F9 | Previous / Play-Pause / Next |
| F10-F12 | Mute / Volume down / Volume up |

External Apple keyboards: Eject locks the screen, F5 is Cmd+R, F6 is the area screenshot. The built-in MacBook keyboard is never changed.
Up to 8 different shortcut or system actions can be used at once (they run through hidden F13-F20 keys).
Rules are saved in `~/Library/Application Support/Elements/keyboard-rules.json`.

## Permissions

- **Accessibility**: shortcuts, Eject, screen lock and mouse-button remaps.
- **Input Monitoring**: talking to the mouse for lighting. After granting it, use Relaunch.

Run `scripts/setup-signing.sh` once before building. It creates a local certificate ("Elements Local Signing") so macOS keeps
the permissions across rebuilds. Without it the app is signed ad hoc and you have to grant them again after every build.

## Build

Needs macOS 14+ and the Xcode Command Line Tools.

```bash
scripts/setup-signing.sh            # once
scripts/build-app.sh --install      # builds a universal app and copies it to ~/Applications
scripts/test.sh                     # unit tests (executable runners; CLT has no XCTest)
```

## Mouse command-line tool

```bash
swift run g102ctl info
swift run g102ctl solid FF0000
swift run g102ctl zones FF0000 00FF00 0000FF
```

## Credits

The HID++ byte layout for the mouse follows OpenRGB's `LogitechG203LController`. MIT license, see LICENSE.
Not affiliated with Logitech.
