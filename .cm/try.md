# How to try lowkey

## 1. Start and stop

Without a window on the screen (`ran`): the tests draw the real windows with made-up sites into PNG files.

```sh
BOBUKKIT_PREVIEW_DIR="$TMPDIR/shots" swift test --force-resolved-versions --filter LowkeyWindowTests
```

- `AddressPanelTests` with the same variable draws the address prompt (`ran` as a part of `Scripts/check.sh`).
- The tests use temporary configuration files and nonpersistent website data. To clean up, remove the folder.

The app itself (`not run`: it takes the screen of the person at the Mac):

```sh
LOWKEY_CONFIG="$TMPDIR/try/config.json" LOWKEY_DEBUG_OPEN=settings swift run --force-resolved-versions Lowkey &
app=$!    # stop it with: kill "$app"; then remove "$TMPDIR/try"
```

- `LOWKEY_DEBUG_OPEN=settings` works only in a debug build and opens Settings.
- `LOWKEY_CONFIG` moves the configuration and the input history (`config.json.history.json`), **not** the website
  data of WebKit. Open no real site or account; give each made-up site a random `id`.
- Never use `Scripts/run.sh` or `/Applications/lowkey.app`: that is the installed app of the person.

A made-up configuration:

```json
{"version":2,"sites":[{"alias":"DEMO","title":"Field Notes","startURL":"https://demo.example"}]}
```

## 2. What to see

- `lowkey-settings-light.png`, `lowkey-settings-dark.png`: the Settings window (⌘, in the app) with the tabs Sites,
  Appearance and History. Its close sign is a Q.
- `lowkey-window-light.png`, `lowkey-window-tint.png`: the strip of a site window, plain and in the color of a page.
- `lowkey-address*.png`, `lowkey-alias-*.png`, `lowkey-profile-*.png`, `lowkey-error-*.png`: the address prompt (⌘L).

## 3. What to expect

- A Settings picture is 680 × 563: the window starts at 712 × 586 and takes the size of its content.
- In the dark Settings picture the row of tabs is a white box. Offscreen drawing does that; it is not the app.
- `lowkeyctl` works only inside a packaged `lowkey.app`, so it cannot be tried from `swift run`.
- Pages need a network or a local server. Sign-in pages need real accounts: do not use them.
