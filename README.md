# mac-tools

Small, free menu bar tools for macOS. Each one is a single source file plus an installer script. There's nothing to download and nothing to trust but the code you can read here.

| Tool | What it does | Written in |
| --- | --- | --- |
| [ClipStack](clipstack/) | Clipboard history and saved snippets in the menu bar, encrypted on disk | AppleScript |
| [Pomodoro](pomodoro/) | Focus timer with the countdown in the menu bar | AppleScript |
| [SysStats](sysstats/) | Live CPU, memory, GPU, swap, network, disk and battery, plus a desktop widget | AppleScript |
| [Mac Usage Guard](mac-usage-guard/) | Background check that warns you when your Mac is overloaded and helps you force quit the culprit | AppleScript |
| [BudsBar](budsbar/) | Battery and noise control for Samsung Galaxy Buds (Buds2 and newer) | Swift |

## Requirements

- macOS 13 Ventura or later
- BudsBar only: the Xcode Command Line Tools (`xcode-select --install`), which it needs to compile Swift

## Install

Clone the repo, then run the installer of each tool you want:

```bash
git clone https://github.com/Sayem98/mac-tools.git
cd mac-tools

bash clipstack/install.sh
bash pomodoro/install.sh
bash sysstats/install.sh
bash mac-usage-guard/install.sh
bash budsbar/build.sh
```

Each installer:

1. builds the app on your Mac (into `~/Applications`, or `~/Library/Application Support` for Mac Usage Guard)
2. starts it right away
3. adds a launch agent in `~/Library/LaunchAgents` so it starts again at every login

Since the apps are built on your own Mac, Gatekeeper doesn't block them. After installing, you can delete the cloned folder. Keep it if you want to update later.

## Update

Pull the latest code, then run the same installer again. It replaces the old version in place:

```bash
git pull
bash clipstack/install.sh
```

## Uninstall

Run the installer with `uninstall`:

```bash
bash clipstack/install.sh uninstall
```

This stops the tool and removes its launch agent. Each tool's README lists the files it leaves behind, in case you want to delete those too.

## License

[MIT](LICENSE)
