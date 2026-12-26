# WAKEY

A tiny macOS menu bar app that keeps the MacBook awake for running agents, even with the lid closed and the screen off.

Extracted from Orchestrator's Stay Awake mechanism: caffeinate alone allows lid sleep, and `pmset disablesleep` leaves the panel on. WAKEY combines process-owned power assertions with the IOPMrootDomain clamshell sleep control, then darkens the built-in display once when the lid closes undocked.

## Requirements

- Apple Silicon Mac (arm64)
- macOS 13 through 27
- A Mac with a built-in battery and lid

## Install from source

```sh
git clone https://github.com/vedantlavale/wakey.git
cd wakey
./build.sh
ditto build/WAKEY.app /Applications/WAKEY.app
open /Applications/WAKEY.app
```

A locally built copy has no quarantine flag, so Gatekeeper does not block it. No administrator privileges or launchd job are needed.

## Install a downloaded copy

WAKEY is ad-hoc signed but not notarized by Apple. A downloaded copy is quarantined by macOS and may show "WAKEY.app is damaged" or "Apple cannot check it for malicious software".

1. Move `WAKEY.app` to `/Applications` and try to open it once.
2. Open System Settings > Privacy & Security.
3. Under Security, click "Open Anyway" for WAKEY, then authenticate and open it again.

Alternatively, if you trust the copy, remove the quarantine flag and open it:

```sh
xattr -dr com.apple.quarantine /Applications/WAKEY.app
open /Applications/WAKEY.app
```

To run without installing: `./build.sh && open build/WAKEY.app`.

## Use

Click the coffee cup in the menu bar and choose "Stay Awake" to keep the Mac awake until you turn it off. Choose "Stay Awake For" to run it for 30 minutes, 1 hour, 2 hours, or a custom number of minutes (up to 7 days). The menu shows the remaining time; at expiry WAKEY turns off and restores sleep settings. Click again, or "Quit WAKEY", to turn it off early.

## Behavior

- Lid open: holds idle sleep and display sleep assertions and arms the clamshell control.
- Lid closed, no external display: keeps the system awake with the clamshell control, releases the display assertion and runs `pmset displaysleepnow` once so the panel goes dark.
- Safety stops: turns off when critically hot, on battery below 10%, or when battery state is unknown. The menu shows why.
- Recovery: ownership of the global clamshell control is journaled under `~/Library/Application Support/WAKEY/` before it is changed and cleared on quit or next launch.
- Capability gate: Apple Silicon, macOS 13 through 27, and a Mac with a built-in battery and clamshell.

## Notes

- Do not run it alongside Orchestrator's Stay Awake or another lid-awake utility; they share the same global clamshell control.
- An ungraceful crash leaves the clamshell control armed until WAKEY is launched again or the Mac restarts.
