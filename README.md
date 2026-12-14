# Elements

One small macOS menu bar app that combines three things:

- **Key remapping.** Makes any non-Apple keyboard behave like a Magic Keyboard (Win to Option, Alt to Command, F-keys to media keys, lock screen, Mission Control, Launchpad, screenshot). The rules are editable.
- **Logitech G102 / G203 mouse.** RGB lighting without G HUB, plus button remaps. Middle, back and forward remaps work with any non-Apple mouse.
- **Menu bar stats.** CPU, memory, temperature and power, each shown with its own icon.

<p align="center">
  <img src="docs/images/keyboard.png" alt="Keyboard page with the editable key remap table" width="640">
</p>

It's native Swift with no dependencies. The universal app is about 4 MB, needs macOS 14 or later, and uses about 0% CPU when idle.

## Install

1. Download `Elements-1.0.0.zip` from the [latest release](https://github.com/rahadulx1/mac-elements/releases/latest).
2. Unzip it and move **Elements.app** to your **Applications** folder.
3. Open it. The app is signed with a local certificate and is **not notarized**, so macOS may refuse the first launch. Either right-click the app and choose **Open**, or run this once in Terminal:
   ```sh
   xattr -dr com.apple.quarantine /Applications/Elements.app
   ```
4. Open **System Settings, Privacy & Security** and turn on **Elements** under:
   - **Accessibility**: needed for key shortcuts, Eject, screen lock and mouse-button remaps.
   - **Input Monitoring**: needed to talk to the G102 / G203 for lighting. After turning it on, click **Relaunch** in the app.
5. Click the keyboard icon in the menu bar. Turn on **Launch at login** if you want it to start with your Mac.

If a permission switch is on but nothing happens, quit Elements, remove it from that list with the minus button, and open the app again.

To check the download, compare `shasum -a 256 Elements-1.0.0.zip` with the `.sha256` file on the release page.

## Using it

Click the menu bar icon for a small panel: key remapping on/off, mouse lights on/off, Launch at login, and the live **System** stats. Tick a stat to show it in the menu bar.

<p align="center">
  <img src="docs/images/menu-panel.png" alt="Menu bar panel with system stats" width="290">
  &nbsp;&nbsp;
  <img src="docs/images/menu-bar.png" alt="Menu bar showing CPU, memory, temperature and power with icons" width="300">
</p>

Stats are only sampled while something is ticked or the panel is open (about every 2 seconds). Temperature is the average of the CPU sensors, and power is the whole-system draw from the SMC. A value shows `—` when your Mac doesn't expose it.

**Open Elements…** opens the window with four pages:

- **Keyboard**: a table of rules (key to action). Click a key to change it by pressing the new one, pick an action (lock screen, Mission Control, Launchpad, media keys, a shortcut, another key, or nothing), and choose whether the rule applies to PC keyboards, Apple keyboards or both. **Reset to defaults** restores the layout below.
- **Mouse**: remap the middle, back and forward buttons (any non-Apple mouse) and the DPI button (G102 / G203 only).
- **Lighting**: Solid, Breathe, Cycle, Wave, Zones, Off, speed, brightness and presets, for the G102 / G203.
- **General**: launch at login and permission status.

<p align="center">
  <img src="docs/images/lighting.png" alt="Lighting page for the G102 mouse" width="640">
</p>

Key remaps apply to every non-Apple keyboard (any brand, USB or Bluetooth). Apple keyboards only get the Eject, F5 and F6 rules, and the MacBook's built-in keyboard is never changed.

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

External Apple keyboards: Eject locks the screen, F5 is Cmd+R, F6 is the area screenshot.
Up to 8 different shortcut or system actions can be used at once (they run through hidden F13-F20 keys), so F13-F20 can't be used as targets.
Rules are saved in `~/Library/Application Support/Elements/keyboard-rules.json`.

## Build from source

Needs macOS 14+ and the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/rahadulx1/mac-elements.git
cd mac-elements
scripts/setup-signing.sh            # once: creates a local signing certificate
scripts/build-app.sh --install      # builds a universal app and copies it to ~/Applications
scripts/test.sh                     # unit tests (executable runners; the Command Line Tools have no XCTest)
```

Run `scripts/setup-signing.sh` before building. It creates a self-signed certificate called "Elements Local Signing" in your login keychain, so every build has the same signature and macOS keeps the Accessibility and Input Monitoring permissions across rebuilds. Without it the app is signed ad hoc, macOS treats each build as a new app, and old permission entries stop working.

To regenerate the README images: `build/Elements.app/Contents/MacOS/Elements --screenshots docs/images`.

## Mouse command-line tool

```sh
swift run g102ctl info
swift run g102ctl solid FF0000
swift run g102ctl zones FF0000 00FF00 0000FF
swift run g102ctl breathe 00FF00 | cycle | wave | off
```

## Uninstall

Quit Elements from the menu bar, delete `Elements.app`, and remove it from the Accessibility and Input Monitoring lists. Key remaps are removed when the app quits.

## Credits

The HID++ byte layout for the mouse follows OpenRGB's `LogitechG203LController` and was checked against a real G102.
MIT license, see [LICENSE](LICENSE). Not affiliated with Logitech or Apple.
