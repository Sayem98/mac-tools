# Mac Usage Guard

A background check that runs every minute. It warns you when your Mac is under heavy load and helps you force quit whatever is causing it. It has no icon: you only see it when something is wrong.

## When it warns you

- The whole Mac's **CPU, memory or GPU** reaches **90%**. At **95%** the warning says *CRITICAL*.
- **One process** uses over **80% CPU**.

CPU and GPU have to stay over the limit for 2 checks in a row, so short spikes (opening an app, exporting a file) don't set it off. Memory warns right away.

It stays quiet:

- for 5 minutes after the Mac wakes or starts
- for 10 minutes after each warning
- for an hour after you press **Snooze**

Busy macOS background jobs never trigger a warning on their own. These include photo analysis, Spotlight indexing and Time Machine.

## What happens when it warns you

1. You get a notification and a dialog explaining what's wrong, with three buttons: **Snooze 60 min**, **Not now** and **Review...**.
2. **Review...** lists the processes using the most CPU and memory. Pick one or more to force quit.
3. You confirm before anything is force quit. Processes owned by another user need your admin password. Critical system processes (`kernel_task`, `WindowServer`, `loginwindow` and others) are never offered.

## Install

```bash
bash mac-usage-guard/install.sh
```

The installer:

- copies and compiles the script into `~/Library/Application Support/MacUsageGuard/`
- installs a launch agent that runs it every minute and at login

To see the warning right now, even when nothing is wrong:

```bash
osascript ~/Library/Application\ Support/MacUsageGuard/MacUsageGuard.scpt test
```

## Settings

The limits, timings and ignore list are at the top of [MacUsageGuard.applescript](MacUsageGuard.applescript). Edit them, then run the installer again.

## Permissions

- **Notifications:** macOS may ask once for Script Editor / osascript notifications. Allow them to see the alerts.

## Uninstall

```bash
bash mac-usage-guard/install.sh uninstall
```

Then delete `~/Library/Application Support/MacUsageGuard/` to remove its files and error log.
