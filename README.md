<p align="center">
  <img src="docs/icon.png" width="112" alt="wakey app icon">
</p>

<h1 align="center">wakey</h1>

<p align="center">
  Keep your MacBook awake with the lid closed and the screen off, so agents keep running.
</p>

<p align="center">
  <img src="docs/screenshots/menu.png" width="340" alt="wakey menu with timer choices">
  <img src="docs/screenshots/timer.png" width="340" alt="wakey counting down an active timer">
</p>

<p align="center">
  <img src="docs/screenshots/custom.png" width="250" alt="wakey custom timer dialog">
</p>

## Why wakey

`caffeinate` allows sleep when you close the lid. `pmset disablesleep` leaves the panel lit. wakey takes the Stay Awake mechanism from Orchestrator: the Mac stays awake with the lid shut, while the built-in display goes dark.

- One click, or a timer for 30 minutes, 1 hour, 2 hours, or any custom duration up to 7 days.
- Lid closed with no external display: the panel goes dark and the Mac keeps running.
- Safety stops on critical heat, battery below 10%, or unknown battery state.
- No admin password, sudoers rule, or launchd job.
- Crash recovery via a journal in `~/Library/Application Support/wakey/`.

## Install

Requirements: Apple Silicon Mac, macOS 13 through 27, built-in battery and lid.

### Download the DMG

[Download wakey.dmg](https://github.com/vedantlavale/wakey/releases/latest/download/wakey.dmg)

1. Open `wakey.dmg`.
2. Drag `wakey` into the Applications folder.
3. Eject the disk image and open `wakey` from Applications.

wakey is ad-hoc signed, not notarized. If macOS blocks it, open System Settings > Privacy & Security and click "Open Anyway" for wakey. Or, for a copy you trust, remove the quarantine flag:

```sh
xattr -dr com.apple.quarantine /Applications/wakey.app
```

Terminal install from the DMG:

```sh
curl -L -o /tmp/wakey.dmg https://github.com/vedantlavale/wakey/releases/latest/download/wakey.dmg
hdiutil attach -nobrowse /tmp/wakey.dmg
ditto /Volumes/wakey/wakey.app /Applications/wakey.app
hdiutil detach /Volumes/wakey
xattr -dr com.apple.quarantine /Applications/wakey.app
open /Applications/wakey.app
```

### Command line install from source

```sh
git clone https://github.com/vedantlavale/wakey.git && cd wakey && ./build.sh && ditto build/wakey.app /Applications/wakey.app && open /Applications/wakey.app
```

A locally built copy is not quarantined, so Gatekeeper does not block it. To build your own DMG instead, run `./build-dmg.sh` and open `build/wakey.dmg`.

## Use

Click the coffee cup in the menu bar. Choose "Stay Awake" for indefinite, or "Stay Awake For" to pick a preset or "Custom...". The menu shows the time remaining; at expiry wakey turns off and restores sleep settings. "Quit wakey" turns it off too.

## Notes

- Do not run wakey alongside Orchestrator's Stay Awake or another lid-awake utility; they share the same global clamshell control.
- After an ungraceful crash, the clamshell control stays armed until wakey is launched again or the Mac restarts.

## How it works

wakey combines process-owned IOPM assertions (idle and display sleep) with the IOPMrootDomain clamshell sleep control (`kPMSetClamshellSleepState`). When the lid closes with no external display, it releases the display assertion and runs `pmset displaysleepnow` once so the panel goes dark.
