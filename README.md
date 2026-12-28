# Elements

One small macOS menu bar app that combines:

- **Key remapping.** Makes any non-Apple keyboard behave like a Magic Keyboard (Win to Option, Alt to Command, F-keys to media keys, lock screen, Mission Control, Launchpad, screenshot). The rules are editable.
- **Logitech G102 / G203 mouse.** RGB lighting without G HUB, plus button remaps. Middle, back and forward remaps work with any non-Apple mouse.
- **Menu bar stats.** CPU, memory, temperature, power, internet speed and free storage, each shown with its own icon (internet speed uses its ↑ ↓ arrows instead).
- **Bluetooth.** A collapsible Bluetooth list in the menu bar panel: click a device to connect or disconnect it, with its battery level. You pick which devices it shows.
- **Junk cleaner.** Finds caches, logs and other files that apps rebuild on their own, and removes the ones you pick. It never asks for a password and never touches system files. It can also run weekly or monthly on its own.
- **Storage tools.** Large and old files, duplicate files, and an app uninstaller that removes an app with its settings and caches. Everything goes to the Trash.
- **Caffeine.** One switch in the menu bar panel that stops your Mac from going to sleep.
- **OG Cursor.** One switch that brings back the macOS Sequoia arrow, text cursor, hands and other pointers on macOS 26 and later.
- **Claude usage.** Your Claude 5-hour and weekly limits, with the time until each resets, in the panel and the menu bar.
- **Utilities.** Hide desktop icons, clipboard history, top apps by CPU or memory with Quit, CPU and download graphs, MacBook battery health.
- **Alerts.** Low Bluetooth battery, a Mac that stays busy or hot, low disk space, and new Elements versions.

<p align="center">
  <img src="docs/images/keyboard.png" alt="Keyboard page with the editable key remap table" width="640">
</p>

It's native Swift with no dependencies. The universal app is about 4 MB, needs macOS 14 or later, and uses about 0% CPU when idle.

## Install

1. Download `Elements-1.4.0.zip` from the [latest release](https://github.com/rahadulx1/mac-elements/releases/latest).
2. Unzip it and move **Elements.app** to your **Applications** folder.
3. Open it. The app is signed with a local certificate and is **not notarized**, so macOS may refuse the first launch. Either right-click the app and choose **Open**, or run this once in Terminal:
   ```sh
   xattr -dr com.apple.quarantine /Applications/Elements.app
   ```
4. Open **System Settings, Privacy & Security** and turn on **Elements** under:
   - **Accessibility**: needed for key shortcuts, Eject, screen lock and mouse-button remaps.
   - **Input Monitoring**: needed to talk to the G102 / G203 for lighting. After turning it on, click **Relaunch** in the app.
   - **Bluetooth**: asked the first time the Bluetooth list opens; needed to list and connect your devices.
   - **Full Disk Access** (optional): lets the Cleaner reach Mail, Safari and app container caches, and list the Trash.
5. Click the keyboard icon in the menu bar. Turn on **Launch at login** if you want it to start with your Mac.

If a permission switch is on but nothing happens, quit Elements, remove it from that list with the minus button, and open the app again.

To check the download, compare `shasum -a 256 Elements-1.4.0.zip` with the `.sha256` file on the release page.

## Using it

Click the menu bar icon for a small panel: key remapping on/off, mouse lights on/off, Launch at login, and the live **System** stats. Tick a stat to show it in the menu bar. **Clean** is one click: it scans every category and straight away deletes what the Cleaner page ticks by default (never system files), with progress in the panel. **Cancel** stops it while it is still looking.

<p align="center">
  <img src="docs/images/menu-panel.png" alt="Menu bar panel with system stats" width="290">
  &nbsp;&nbsp;
  <img src="docs/images/menu-bar.png" alt="Menu bar showing CPU, memory, temperature and power with icons" width="300">
</p>

Stats are only sampled while something is ticked or the panel is open, every 2 seconds by default (1, 2 or 5 seconds on the Menu Bar page), and only the stats on show are read. Sampling pauses while the displays sleep or you switch to another user. The Menu Bar page also sets their left-to-right order. The menu bar item is redrawn only when a number in it changes. Temperature is the average of the CPU sensors, and power is the whole-system draw from the SMC. A value shows `—` when your Mac doesn't expose it.

Internet speed is the traffic your Mac is using right now (download and upload), not a speed test. It sends nothing. Free storage is the space left on the main disk, as Finder shows it, and is refreshed every 30 seconds.

**Bluetooth** in the panel is collapsed until you click it. It lists the devices you switched on in the Bluetooth page, connected ones first, each with its battery when the device reports one (Magic Mouse, Keyboard and Trackpad instantly; AirPods and other headphones within a minute). Click a device to connect or disconnect it. **Low battery alerts** (on by default, set on the Bluetooth page) send a notification when a connected device reaches 10, 15, 20 or 30%, checked every 5 minutes, once per device until it is charged again. On macOS 26 and later the panel uses the Liquid Glass material.

The **Menu Bar** page sets up the panel: switch each section (Caffeine, OG Cursor, Claude usage, Bluetooth, System stats, Junk cleaner, toggles, Launch at login, in that order by default) on or off, move it up or down, and choose whether System and Bluetooth start expanded or folded. **Panel look** picks the background (Glass, Clear glass, Tinted glass, or Frosted), the accent colour of switches and connected devices, and Compact, Standard or Roomy spacing. Changes apply to the panel straight away.

**Open Elements…** opens the window with seven pages:

- **Keyboard**: a table of rules (key to action). Click a key to change it by pressing the new one, pick an action (lock screen, Mission Control, Launchpad, media keys, a shortcut, another key, or nothing), and choose whether the rule applies to PC keyboards, Apple keyboards or both. **Reset to defaults** restores the layout below.
- **Mouse**: remap the middle, back and forward buttons (any non-Apple mouse) and the DPI button (G102 / G203 only). **Back and forward work in every app** (on by default): browsers and code editors get the buttons themselves, every other app (Finder, Safari, Music, Xcode…) gets ⌘[ and ⌘].
- **Lighting**: Solid, Breathe, Cycle, Wave, Zones, Off, speed, brightness and presets, for the G102 / G203. **Reactions** show on the mouse without changing your saved lighting: off while the screen is locked, breathing red while a battery is low, or a colour for CPU load.
- **Bluetooth**: every paired device with Connect/Disconnect, its battery, and a switch for showing it in the menu bar panel. The ⋯ menu per device turns on **Auto-connect** (at startup and after sleep) and **Battery in the menu bar**. Connecting headphones also makes them the sound output (can be turned off). Low battery alerts.
- **Cleaner**: scan for junk, tick what to remove, and clean. **Auto-clean** runs the default clean weekly or monthly in the background and notifies you how much it freed. See below.
- **Storage**: **Large & old files** (larger than the size you type, 500 MB by default, or over 10 MB and unused for a year), **Duplicates** (identical files over 1 MB; the oldest copy is kept and one copy of each is always kept), and **Uninstall apps** (drop an app or pick one; it and its settings, caches, containers and launch agents go to the Trash). Searches cover Downloads, Desktop, Documents, Movies, Music and Pictures, skipping app bundles, Photos libraries and other packages. Apple apps and apps installed for all users can't be removed here.
- **Menu Bar**: which stats the menu bar shows and in what order, how often they update, and the panel's sections, order and look.
- **General**: launch at login, Show in Dock (while the window is open, or always), global shortcuts (⌃⌥⌘E opens the panel, ⌃⌥⌘K turns keyboard remapping on or off; both can be changed or removed), alerts (CPU above 90% for 3 minutes, off by default; above 95 °C for 2 minutes; free disk space below 5–50 GB), a daily update check against this repository's releases, and permission status.

The panel's **System** section also shows CPU and download graphs, the MacBook battery (charge, time left, health and cycles) and the top apps by CPU or memory, with **Quit** on hover. **Utilities** in the panel has Hide desktop icons (Finder's own setting) and an optional Clipboard history of the last 20 copied texts. The clipboard history is kept in memory only, items that password managers mark as concealed are skipped, and items are forgotten after 2 hours (30 minutes to 1 day, or never, on the General page). **⌥V** pastes from the history: hold ⌥ and press V again to go to older items (⇧ goes back, Esc cancels), then release ⌥ to paste the highlighted one. Every part of the panel (stats list, graphs, Mac battery, top apps, desktop icons, clipboard) can be switched off on the Menu Bar page; a part that is off does no work.

**Caffeine** is one switch: while it is on, your Mac doesn't go to sleep and the screen stays on. The switch is remembered: if it was on, it comes back on when Elements starts again (turn on **Launch at login** so that happens after a restart). Closing a MacBook's lid still puts it to sleep (changing that needs an admin password).

**OG Cursor** replaces the system pointers with the ones from macOS Sequoia, and is also remembered. Nothing on disk is changed: macOS forgets replaced pointers when you log out, and Elements puts them back when it starts. Quitting Elements leaves them in place until you log out; switch OG Cursor off first to get the new ones back. A custom pointer colour (System Settings, Accessibility, Display) hides the OG arrow until you click **Reset Color**; the panel tells you when that is the case. Apps that draw their own pointers aren't affected. It uses functions Apple doesn't document, so a macOS update could stop it working. The switch isn't shown before macOS 26, which already has these pointers.

**Claude usage** shows how much of your 5-hour and weekly Claude limits is used and when each resets. It is off by default: switch the panel section on in the Menu Bar page, then tick **Claude usage** in the panel to show the numbers (`30% · 44%`) in the menu bar, like the stats. The panel shows the last result at once; ↻ checks again. It needs [Claude Code](https://code.claude.com) installed and signed in with a Claude plan: Elements asks it for `/usage` every 10 minutes (and just after a limit resets), which uses no tokens, and never reads your login. If Claude can't be reached, Claude Code may answer with numbers from the past hour. Checks pause while the displays sleep, and stop completely when both switches are off.

Everything else costs nothing while idle: top apps and graphs are only read while the panel shows them, the alerts reuse the stats readings (or read only what they need every 30 seconds), battery reads happen every 5 minutes, OG Cursor checks once a minute that its pointers are still in place, and shortcuts and auto-connect wait for events.

<p align="center">
  <img src="docs/images/lighting.png" alt="Lighting page for the G102 mouse" width="640">
</p>

Key remaps apply to every non-Apple keyboard (any brand, USB or Bluetooth). Apple keyboards only get the Eject, F5 and F6 rules, and the MacBook's built-in keyboard is never changed.

### Cleaner

Click **Scan**. It walks every category in the background and shows the size of each (real disk space, so the numbers match what you get back). Expand a category to see its items, largest first, and untick anything you want to keep. **Clean** asks you to confirm, deletes what is ticked, then reports how much was freed and anything it skipped and why.

Categories, each cache one named row:

- **User caches**: app caches, the temp folder, other command-line tool caches in `~/.cache`, Adobe media cache.
- **Logs & crash reports**.
- **Homebrew**: the Homebrew cache and old installed versions (`brew cleanup`).
- **Node.js**: npm cache, npx cache, npm logs, the pnpm store (`pnpm store prune` when pnpm is installed; the whole store when it isn't), Yarn, Bun and node-gyp caches.
- **Python**: pip, uv and Poetry caches, the Conda package cache.
- **Xcode & simulators**: derived data, device support, archives, built products, SwiftUI previews, documentation cache, simulator caches, Playground and test devices, unavailable simulators and old simulator runtimes.
- **Other developer caches**: Cargo, Go, Gradle, Maven, NuGet, CocoaPods, Carthage, Deno, Composer, JetBrains, the Android build cache, VS Code, Cursor and Windsurf caches, Docker dangling images and build cache.
- **Browser caches**: Safari, Chrome, Brave, Edge, Arc, Vivaldi, Opera, Thorium, Chromium and Firefox, including Chromium's downloaded components and models.
- **Mail & Messages caches**, **Old installers** (disk images and packages in Downloads, iPhone and iPad firmware, and `Install macOS` apps you own), and the **Trash**.
- **Leftovers from removed apps**: settings, data and support folders of apps you deleted, one row per app ("Zed · 118 MB"). Apps Homebrew knows (about 8,000) are matched using Homebrew's own list of the files each app leaves behind, which Homebrew keeps on your Mac (nothing is downloaded). This covers `~/Library`, `~/.config`, `~/.local/share` and the app's own home folder, such as `~/.vscode-oss`. An app you dragged to the Trash that Homebrew still lists also gets a row that runs `brew uninstall --cask --force` to clear the stale record. Other folders are found by their bundle id (`com.vendor.app`) or, marked "not sure, check first", by an app-style name in Application Support that matches nothing installed.

- **No password, ever.** The Cleaner only cleans files that belong to your own account: your caches, logs, developer files, Trash and so on. Homebrew, Docker, simulators, pnpm, Go and Conda are cleaned through their own commands, run as you. Anything that would need admin rights is left alone.
- **Caches and logs are deleted permanently.** Leftovers from removed apps are only moved to the Trash. Apps confirmed through Homebrew's list are ticked; bundle-id and "not sure" matches are unticked. Xcode archives, the Maven repository, older Gradle versions, NuGet packages, the Hugging Face model cache, simulator runtimes and installers are also unchecked by default. Things other cleaners offer that Elements deliberately leaves alone: app language files (removing them breaks app signatures), iPhone and iPad backups, and Android emulators.
- **Open apps are cleaned when they quit.** Deleting an open app's cache frees nothing until it quits and can corrupt the cache, so Clean deletes everything else right away (including that app's logs and finished crash reports) and puts the rest on a waiting list ("Waiting for Google Chrome to quit · 78 MB"). As soon as the app quits, Elements cleans it automatically. The list lasts while Elements is running.
- **Full Disk Access is optional.** Without it the Cleaner doesn't open other apps' containers, so Mail, Safari, app container caches and the Trash listing show as unavailable. The page has an **Open Settings** button.
- **Preview.** Click **Preview** to list everything Clean would remove, with the total size, without deleting anything. While a clean runs, the page shows its progress and how much has been freed so far.

What the cleaner never touches:

- `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`, `/Library/Apple`, anything inside an `.app` bundle, or anything protected by SIP.
- Your documents, desktop, pictures, iCloud Drive, iPhone and iPad backups, Photos libraries, Mail messages (only attachment caches) and Keychains.
- Preferences, containers and `Application Support` data of apps you still have. Only the opt-in leftovers category may move orphaned preferences, containers, saved state, launch agents and `Application Support` folders of removed apps to the Trash. Nothing else in those locations is touched.
- Language files and app binaries. It never strips or thins apps, because that breaks their signatures.
- Docker containers, volumes, networks and tagged images.
- Elements itself and its own settings.
- Symlinks are never followed out of an allowed folder. A link is removed as a link and its target is left alone.
- Other disks mounted inside a cleaned folder. Removal stays on one filesystem.
- Files that belong to other users or to the system. Nothing the Cleaner does needs your password.
- Live files in the temp folder: hidden and `com.apple` entries, sockets, folders of running processes, and anything with a file changed in the last three days.
- Leftovers with a file changed in the last 7 days (3 days for home folders such as `~/.config/zed`), and folders of command-line tools you still have (for example `com.vercel.cli` while `vercel` is installed).
- Leftover files shared with an app you still have: a folder another installed app's Homebrew list also names, such as `~/Library/Application Support/Google` while Chrome is installed, is never offered. Neither are credentials and shared tool folders such as `~/.ssh`, `~/.aws`, `~/.gradle` and `~/.android`.
- System-wide leftovers in `/Library` (old launch daemons, audio drivers). Removing them needs an admin password, so Elements leaves them alone.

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
The OG Cursor pictures in `Resources/SequoiaCursors.plist` are Apple's, from the macOS 15 dump in [zFlxw/capes](https://github.com/zFlxw/capes), and are not covered by the MIT license.
MIT license, see [LICENSE](LICENSE). Not affiliated with Logitech or Apple.
