# ClipStack

A clipboard manager in the menu bar. It keeps your recent text copies, lets you search them, and lets you save snippets you use often (commands, replies, addresses) into folders. Everything it stores is encrypted.

## Features

- **Recent clips:** your last 50 text copies. Click one to copy it again. **Cmd-1** to **Cmd-9** pick the top nine while the menu is open. Older clips go under **More**.
- **Row buttons:** each clip has icons to copy it, save it to a folder, or delete it.
- **Saved folders:** keep snippets in named folders. Add or delete snippets, and delete whole folders, from each folder's submenu.
- **Search** (**Cmd-F**): search recent clips and saved snippets at once.
- **Paste automatically** (optional): picking a clip also pastes it into the app you were using.
- **Pause:** stop recording copies for a while, for example while you copy passwords.
- **Settings** (**Cmd-,**): how many clips to keep, how many show in the main menu, and how long each title is.
- **Encrypted storage:** history and snippets are encrypted with AES-256. The key is kept in your login Keychain, not on disk.

Tip: opening ClipStack again while it's running pops its menu open. You can bind that to a keyboard shortcut with the Shortcuts app ("Open App" → ClipStack).

## Install

```bash
bash clipstack/install.sh
```

The installer:

- builds `~/Applications/ClipStack.app`
- starts it (look for the clipboard icon in the menu bar)
- sets it to start at every login

Run the installer again at any time to update.

## Permissions

- **Keychain:** on first launch, ClipStack creates a Keychain item named *ClipStack encryption key*.
- **Automation and Accessibility:** only needed if you turn on **Paste automatically**. macOS asks once, and you can review the setting in System Settings → Privacy & Security.

## Uninstall

```bash
bash clipstack/install.sh uninstall
```

To remove everything after that, delete:

- the app: `~/Applications/ClipStack.app`
- your encrypted data: `~/Library/Application Support/ClipStack/`
- the log: `~/Library/Logs/ClipStack.log`. It records actions and errors, never what you copied.
- the *ClipStack encryption key* item, using Keychain Access
