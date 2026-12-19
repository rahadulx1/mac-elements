# Elements

One small macOS menu bar app that combines four things:

- **Key remapping.** Makes any non-Apple keyboard behave like a Magic Keyboard (Win to Option, Alt to Command, F-keys to media keys, lock screen, Mission Control, Launchpad, screenshot). The rules are editable.
- **Logitech G102 / G203 mouse.** RGB lighting without G HUB, plus button remaps. Middle, back and forward remaps work with any non-Apple mouse.
- **Menu bar stats.** CPU, memory, temperature, power, internet speed and free storage, each shown with its own icon (internet speed uses its ↑ ↓ arrows instead).
- **Junk cleaner.** Finds caches, logs and other files that apps rebuild on their own, and removes the ones you pick. It never touches system files.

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
   - **Full Disk Access** (optional): lets the Cleaner reach Mail, Safari and app container caches, and list the Trash.
5. Click the keyboard icon in the menu bar. Turn on **Launch at login** if you want it to start with your Mac.

If a permission switch is on but nothing happens, quit Elements, remove it from that list with the minus button, and open the app again.

To check the download, compare `shasum -a 256 Elements-1.0.0.zip` with the `.sha256` file on the release page.

## Using it

Click the menu bar icon for a small panel: key remapping on/off, mouse lights on/off, Launch at login, and the live **System** stats. Tick a stat to show it in the menu bar. **Clean** under the stats scans every category and shows the total; click **Delete …** to clean what the Cleaner page ticks by default, with progress in the panel.

<p align="center">
  <img src="docs/images/menu-panel.png" alt="Menu bar panel with system stats" width="290">
  &nbsp;&nbsp;
  <img src="docs/images/menu-bar.png" alt="Menu bar showing CPU, memory, temperature and power with icons" width="300">
</p>

Stats are only sampled while something is ticked or the panel is open (about every 2 seconds). Temperature is the average of the CPU sensors, and power is the whole-system draw from the SMC. A value shows `—` when your Mac doesn't expose it.

Internet speed is the traffic your Mac is using right now (download and upload), not a speed test. It sends nothing. Free storage is the space left on the main disk, as Finder shows it, and is refreshed every 30 seconds.

**Open Elements…** opens the window with five pages:

- **Keyboard**: a table of rules (key to action). Click a key to change it by pressing the new one, pick an action (lock screen, Mission Control, Launchpad, media keys, a shortcut, another key, or nothing), and choose whether the rule applies to PC keyboards, Apple keyboards or both. **Reset to defaults** restores the layout below.
- **Mouse**: remap the middle, back and forward buttons (any non-Apple mouse) and the DPI button (G102 / G203 only).
- **Lighting**: Solid, Breathe, Cycle, Wave, Zones, Off, speed, brightness and presets, for the G102 / G203.
- **Cleaner**: scan for junk, tick what to remove, and clean. See below.
- **General**: launch at login and permission status.

<p align="center">
  <img src="docs/images/lighting.png" alt="Lighting page for the G102 mouse" width="640">
</p>

Key remaps apply to every non-Apple keyboard (any brand, USB or Bluetooth). Apple keyboards only get the Eject, F5 and F6 rules, and the MacBook's built-in keyboard is never changed.

### Cleaner

Click **Scan**. It walks every category in the background and shows the size of each (real disk space, so the numbers match what you get back). Expand a category to see its items, largest first, and untick anything you want to keep. **Clean** asks you to confirm, deletes what is ticked, then reports how much was freed and anything it skipped and why.

Categories: user caches (app caches, the temp folder, command-line tool caches in `~/.cache`, Adobe media cache), logs and crash reports, developer junk (Xcode build data, SwiftUI previews, documentation cache, simulators, package caches for npm, pnpm, Yarn, Bun, pip, Conda, Cargo, Go, Gradle, CocoaPods and more, the Android build cache, Homebrew, Docker dangling images and build cache), browser caches, Mail and Messages caches, system caches and logs, macOS installers and updates, Time Machine local snapshots, the Trash, and leftovers from removed apps.

- **Password once, then never again.** Items in shared system locations need admin rights. The first clean that includes any asks for your password once, and in the same step sets up passwordless cleaning: a root-owned copy of the cleanup script in `/Library/PrivilegedHelperTools` plus a rule in `/etc/sudoers.d/com.local.elements` that lets your account run only that script without a password. Later cleans don't ask. Time Machine local snapshots always ask, so nothing can delete your local backups silently. **General, Passwordless cleaning, Remove** undoes the setup. Note that any program running as you can also run that script without a password; it can still only delete the junk locations below. If you cancel, everything else is still cleaned and the admin items are reported as skipped. The admin step only deletes items directly inside `/Library/Caches`, `/Library/Logs`, `/private/var/log` (rotated logs only), `/private/var/log/asl`, `/Library/Updates` and `Install macOS *.app` in `/Applications`, plus Time Machine local snapshots through `tmutil`. Anything else is rejected.
- **Caches and logs are deleted permanently.** Leftovers from removed apps are only moved to the Trash, and the whole category is unchecked by default because matching them is a guess. Xcode archives, the Maven repository, older Gradle versions, NuGet packages, the Hugging Face model cache, simulator runtimes and installers are also unchecked by default. Things other cleaners offer that Elements deliberately leaves alone: app language files (removing them breaks app signatures), iPhone and iPad backups, and Android emulators.
- **Open apps are cleaned when they quit.** Deleting an open app's cache frees nothing until it quits and can corrupt the cache, so Clean deletes everything else right away (including that app's logs and finished crash reports) and puts the rest on a waiting list ("Waiting for Google Chrome to quit · 78 MB"). As soon as the app quits, Elements cleans it automatically. The list lasts while Elements is running.
- **Storage and memory in one click.** Every Clean also runs macOS's `purge`, which frees memory used to cache files, and reports how much was freed. It doesn't touch memory that apps are using, macOS refills the cache as you work, and right afterwards opening files can be briefly slower. It runs in the admin step, so it needs no password after the one-time setup.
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
- Apple's own folders in `/Library/Caches` and folders owned by system accounts. Folders owned by root or another system account in the admin locations are emptied, never removed.
- Live files in the temp folder: hidden and `com.apple` entries, sockets, folders of running processes, and anything with a file changed in the last three days.
- Leftovers changed in the last 30 days, and folders of command-line tools you still have (for example `com.vercel.cli` while `vercel` is installed).
- Downloaded macOS updates, unless `softwareupdate` reports that none are pending.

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
