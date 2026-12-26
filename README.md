# WAKEY

A tiny macOS menu bar app that keeps the MacBook awake for running agents, even with the lid closed and the screen off.

Extracted from Orchestrator's Stay Awake mechanism: caffeinate alone allows lid sleep, and `pmset disablesleep` leaves the panel on. WAKEY combines process-owned power assertions with the IOPMrootDomain clamshell sleep control, then darkens the built-in display once when the lid closes undocked.

## Build and run

```sh
./build.sh
open build/WAKEY.app
```

Copy `build/WAKEY.app` to `/Applications` to keep it. No administrator privileges or launchd job are needed.

## Use

Click the coffee cup in the menu bar and choose **Stay Awake** to keep the Mac awake until you turn it off. Choose **Stay Awake For** to run it for 30 minutes, 1 hour, 2 hours, or a custom number of minutes (up to 7 days). The menu shows the remaining time; at expiry WAKEY turns off and restores sleep settings. Click again, or **Quit WAKEY**, to turn it off early.

## Behavior

- Lid open: holds idle sleep and display sleep assertions and arms the clamshell control.
- Lid closed, no external display: keeps the system awake with the clamshell control, releases the display assertion and runs `pmset displaysleepnow` once so the panel goes dark.
- Safety stops: turns off when critically hot, on battery below 10%, or when battery state is unknown. The menu shows why.
- Recovery: ownership of the global clamshell control is journaled under `~/Library/Application Support/WAKEY/` before it is changed and cleared on quit or next launch.
- Capability gate: Apple Silicon, macOS 13 through 27, and a Mac with a built-in battery and clamshell.

## Notes

- Do not run it alongside Orchestrator's Stay Awake or another lid-awake utility; they share the same global clamshell control.
- An ungraceful crash leaves the clamshell control armed until WAKEY is launched again or the Mac restarts.
