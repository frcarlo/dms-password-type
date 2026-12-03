# Password Type (DMS plugin)

A DankMaterialShell bar widget that types logins from Bitwarden and/or
1Password as keystrokes into the focused window. Made for remote desktop
sessions where the clipboard is blocked.

- Click the key icon (or bind `dms ipc call widget toggle bitwardenType` to a key),
  search, click a login. The popout closes and the password is typed into the
  window you came from.
- Logins from both managers appear in one list, tagged BW / 1P when both are unlocked.
- Per login: type password, username, username + Tab + password, or the 2FA code.
- Enter in the search field types the password of the first match.
- Favorites (the managers' own favorite flag) are listed first; the star toggles it.
- Right-click the icon to lock. Auto-lock after inactivity is configurable.

## Requirements

- Bitwarden: `bw`, logged in once with `bw login`. Unlock with the master password in the popout.
- 1Password: `op` and the 1Password app with *Settings > Developer > Integrate with
  1Password CLI* turned on. Unlocking happens in the app's own prompt; "lock" in the
  widget only hides the list, the app keeps its own lock state.
- `wtype` (default) or `ydotool` with a running `ydotoold`
- `jq`

## Security

The widget never sees passwords. `scripts/vault-helper` lists only id, name,
username and URL; when typing, it pipes the secret from `bw` / `op` straight
into the typing tool via stdin, so it is never a command-line argument.
Bitwarden's session key is kept in `$XDG_RUNTIME_DIR/bw-type.session`
(mode 600, removed at logout) and shared with the `bw-type` command-line script.
