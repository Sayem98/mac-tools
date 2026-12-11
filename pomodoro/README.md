# Pomodoro

A focus timer in the menu bar. It runs 25 minutes of focus, then a 5-minute break, and every 4th break is 15 minutes long. The countdown shows right in the menu bar.

## Features

- Start a focus session (**Cmd-F**), a short break or a long break from the menu.
- **Pause / Resume** (**Cmd-P**), **Skip to Next**, and **Stop** (**Cmd-.**). A skipped focus session isn't counted.
- A notification and a sound when each session ends. Turn the sound off with **Play Sound**.
- A count of today's focus sessions. It survives restarts and starts again from 0 each day. **Reset Today's Count** clears it.
- **Change Times** (**Cmd-,**): set the focus, short break and long break lengths, and how often the long break comes.

## Install

```bash
bash pomodoro/install.sh
```

The installer:

- builds `~/Applications/Pomodoro.app`
- starts it (look for the timer icon in the menu bar)
- sets it to start at every login

Run the installer again at any time to update.

## Permissions

- **Notifications:** macOS may ask whether Pomodoro can show notifications. Allow it to get the "session done" alerts.

## Uninstall

```bash
bash pomodoro/install.sh uninstall
```

Then delete `~/Applications/Pomodoro.app` to remove it completely.
