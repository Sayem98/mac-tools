# SysStats

Live system usage in the menu bar, plus a small floating widget on your desktop.

## Features

- **Menu bar:** CPU and memory usage, with a colored dot for the overall health.
- **Menu:** every reading, each with a rating:
  - CPU
  - memory (GB used of total)
  - GPU
  - swap
  - free disk space
  - network up/down speed
  - battery
  - the 5 busiest apps by CPU
- **Ratings:** each reading is rated *Excellent, Good, Fair, Poor* or *Critical*, and *Overall* shows the worst of them. **What Do the Ratings Mean?** in the menu lists the exact limits.
- **Desktop widget:** bars for CPU, memory and GPU, and lines for swap and disk.
  - Drag it anywhere.
  - Show or hide it with **Cmd-W**.
  - **Keep Widget on Top of Windows** chooses whether it floats above your windows or sits on the desktop behind them.
- **Open Activity Monitor** (**Cmd-A**): jump to the full details.
- Refreshes every 2 seconds. CPU is measured in the background, so the menu bar never freezes.

## Install

```bash
bash sysstats/install.sh
```

The installer:

- builds `~/Applications/SysStats.app`, including its two small helper shell scripts
- starts it
- sets it to start at every login

Run the installer again at any time to update. No special permissions are needed.

## Uninstall

```bash
bash sysstats/install.sh uninstall
```

Then delete `~/Applications/SysStats.app` to remove it completely.
