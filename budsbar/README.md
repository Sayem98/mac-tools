# BudsBar

A menu bar app for Samsung Galaxy Buds (Buds2 and newer; made for the Buds3 Pro). It shows the battery level of each earbud and the case, and switches noise control without opening a phone app.

## Features

- **Battery:** left, right and case, with a charging indicator.
- **Earbud status:** whether each earbud is in your ear, out, or in the case.
- **Noise control:** Off, Ambient sound, Adaptive, Active noise canceling.
- **Noise Control with One Earbud:** allow ANC or ambient sound with only one earbud in.
- **Connects automatically:** it takes control only while your Mac is playing sound through the Buds. If they're connected to your phone, BudsBar leaves them alone.
- **Reconnect** (**Cmd-R**) and **Show Log** (**Cmd-L**) for troubleshooting.

## Requirements

- macOS 13 Ventura or later
- Xcode Command Line Tools, for the Swift compiler: `xcode-select --install`
- Your Buds paired with the Mac in System Settings → Bluetooth

## Install

```bash
bash budsbar/build.sh
```

The script:

- compiles `~/Applications/BudsBar.app` (takes about a minute the first time)
- starts it (look for the earbuds icon in the menu bar)
- sets it to start at every login

Run it again at any time to update.

## Permissions

- **Bluetooth:** macOS asks once. Click **Allow**. If you missed it, the menu has a shortcut to System Settings → Privacy & Security → Bluetooth.

## How it works

BudsBar talks to the Buds over Samsung's Bluetooth serial (RFCOMM) control channel, the same one the Galaxy Wearable app uses. The message format is based on the reverse-engineering notes of the open-source [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient) project.

BudsBar is not affiliated with or endorsed by Samsung.

## Uninstall

```bash
bash budsbar/build.sh uninstall
```

To remove everything after that, delete:

- the app: `~/Applications/BudsBar.app`
- the log: `~/Library/Logs/BudsBar.log`
