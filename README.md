# Password Type for DankMaterialShell

A DankMaterialShell bar widget that types logins from Bitwarden and/or
1Password as keystrokes into the focused window. Made for remote desktop
sessions where the clipboard is blocked: the remote side just sees typing.

## Features

- One list for Bitwarden and 1Password, tagged BW / 1P when both are unlocked
- Search and pick with the keyboard: arrow keys select, Enter types
- Per login: type password, username, username + Tab + password, or the 2FA code
- Favorites first; the star toggles the manager's own favorite flag, so it syncs to its other apps
- Open it from the bar or with a keyboard shortcut, also while a remote desktop grabs the keyboard
- Right-click the icon to lock; auto-lock after inactivity
- Secrets never reach the shell UI and never show up in the process list

## Requirements

- `jq` and `notify-send` (libnotify)
- A typing tool: `wtype` (default, for local windows) or, for remote desktops and VMs, `ydotool` with a running `ydotoold` and `python3`
- Bitwarden: the Bitwarden CLI `bw`
- 1Password: the 1Password app and its CLI `op`

On Arch Linux:

```bash
sudo pacman -S jq libnotify wtype bitwarden-cli
yay -S 1password 1password-cli   # only for 1Password
```

You only need the CLI of the password manager you use; the other one can be
turned off in the settings.

## Installation

1. Clone the plugin into the DMS plugin folder. The folder name must be the plugin id `passwordType`:

   ```bash
   git clone https://github.com/frcarlo/dms-password-type ~/.config/DankMaterialShell/plugins/passwordType
   ```

2. Set up the password manager(s):

   - **Bitwarden:** log the CLI in once. If you use a self-hosted server, point the CLI to it first.

     ```bash
     bw config server https://vault.example.com   # self-hosted only
     bw login
     ```

     Unlocking happens later in the widget with your master password.

   - **1Password:** in the 1Password app, open Settings → Developer and turn on
     **Integrate with 1Password CLI**. The app then handles unlocking (password,
     fingerprint or system authentication); no `op signin` is needed.

3. Enable the plugin in DMS settings → Plugins and add the widget to your bar.

4. Optional: a keyboard shortcut that opens the popout.

   niri (`~/.config/niri/config.kdl`, inside the existing `binds` block):

   ```kdl
   Mod+Alt+P allow-inhibiting=false hotkey-overlay-title="Password Type" { spawn "dms" "ipc" "call" "widget" "toggle" "passwordType"; }
   ```

   `allow-inhibiting=false` is needed so the shortcut still works while a remote
   desktop client has grabbed the keyboard.

   Hyprland:

   ```ini
   bind = SUPER ALT, P, exec, dms ipc call widget toggle passwordType
   ```

Check that the CLIs are reachable:

```bash
~/.config/DankMaterialShell/plugins/passwordType/scripts/vault-helper bw status
~/.config/DankMaterialShell/plugins/passwordType/scripts/vault-helper op status
```

`bw` prints `locked` or `unlocked` once you are logged in, `unauthenticated` before
`bw login`. `op` prints `locked` when the app integration is on and
`unauthenticated` when it is off. Either prints `missing` if its CLI is not installed.

## Usage

1. Click into the field on the remote desktop (or any window) that should receive the text.
2. Open the widget (click or shortcut), unlock if needed, search, click a login.
3. The popout closes and the password is typed after a short wait.

Keyboard: type to search, ↑/↓ (or Page Up/Down) to select, then

| Key | Types |
| --- | --- |
| Enter | Password |
| Shift+Enter | Username, Tab, password |
| Ctrl+Enter | Username |
| Alt+Enter | 2FA code |

The buttons on each row do the same with the mouse. 1Password does not say in
its item list which logins have a 2FA code, so the 2FA button is shown for all
1Password logins.

If characters go missing, raise *Delay between keys*. If a remote desktop or VM
receives garbage like `1234567890-=qwer`, it is typing with `wtype`. *Automatic*
(the default) switches to `ydotool` when the focused window is a known remote
desktop or VM client (niri and Hyprland); otherwise pick `ydotool` by hand.
`wtype` invents its own keycodes, which only local apps can read, while RDP and
VM clients forward raw keycodes. With `ydotool` the plugin presses the real keys
for the *Keyboard layout of the target* (German or US), see `scripts/keytype`.

## Settings

| Setting | Default | Description |
| --- | --- | --- |
| Bitwarden | on | Show logins from Bitwarden |
| 1Password | on | Show logins from 1Password |
| Typing tool | Automatic | Automatic: `ydotool` in remote desktop / VM windows, `wtype` elsewhere |
| Keyboard layout of the target | German | Only for `ydotool`: layout of the remote session (German or US) |
| Delay between keys | 15 ms | Raise it if characters go missing in the remote session |
| Wait before typing | 0.8 s | Time for the focus to return to the target window |
| Press Enter after typing | off | Sends the login form right away |
| Auto-lock | 60 min | Locks after this long without use; 0 turns it off |

## How it works

All password manager access goes through `scripts/vault-helper`. The widget only
receives id, name, username and URL of each login. When typing, the helper pipes
the secret from `bw get` / `op item get` straight into `wtype` / `scripts/keytype` via
stdin, so it is never a command-line argument.

Bitwarden's session key is kept in `$XDG_RUNTIME_DIR/bw-type.session` (mode 600,
removed at logout); locking deletes it. 1Password keeps its own lock state in the
app: locking in the widget only hides the list. Because every `op` command opens
the app's unlock prompt when the app is locked, 1Password is only queried when
you open the popout, never at login.

## License

MIT
