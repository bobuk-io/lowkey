# lowkey

A minimal macOS browser built with AppKit and the system WebKit. No tabs, no
permanent address bar. Saved sites open by alias, each with its own persistent profile.

**macOS 14 or later · Apple Silicon and Intel · 0BSD.** Official release ZIPs are
Developer ID signed, notarized and stapled. The public product name is always
**lowkey**, in lowercase; historical Swift identifiers and storage paths are unchanged.

## Install

With Homebrew (also links `lowkeyctl`; update with `brew upgrade --cask bobuk-io/tap/lowkey`):

```sh
brew install --cask bobuk-io/tap/lowkey
```

If Homebrew asks you to trust the cask, run `brew trust --cask bobuk-io/tap/lowkey`,
then repeat the install command.

Or download the universal ZIP from [GitHub Releases](https://github.com/bobuk-io/lowkey/releases/latest),
unzip it and move **lowkey.app** to `/Applications`. Open the app and press ⌘L
to enter an address, or press ⌘, to add saved sites in Settings. Releases include a
SHA-256 checksum. Do not disable Gatekeeper to install an unknown binary.

There is no automatic updater or Sparkle integration. To update a downloaded copy,
quit lowkey, download the new release and replace only the app. Settings, history,
profiles and sign-ins are retained. Launching does not open any windows. Click the
Dock icon again to open the address prompt, even when a site window is visible.

## Windows and keyboard

One live window per saved site. Reopening an alias brings back its current page,
including a hidden window. Each site remembers its normal window position and size,
keyed by its stable UUID; renaming an alias keeps its profile and geometry.

| Shortcut | Action |
| --- | --- |
| ⌘L | Address or alias prompt |
| ⌘⇧L | Open a URL or alias in this window's exact current profile |
| ⌘N | Prompt for a new ordinary window |
| ⌘← / ⌘→ | Back / forward, except while editing text |
| ⌘[ / ⌘] | Back / forward menu commands |
| ⇧⌘H | Configured start page; initial URL for an ordinary window |
| ⌘R | Reload; retry a failed address |
| ⌘W | Hide a saved-site window; close an ordinary window |
| ⇧⌘W | Close the window, retaining its profile |
| ⌘, | Settings |
| ⌘Q | Quit lowkey and stop all pages |

The window strip is 20 pt high with a 2 pt accent line and back/start/forward controls.
Settings › Appearance › Save as PDF button (off by default) adds a ⤓ button between start
and forward that saves the page as PDF, like ⌘⇧S.
Drag it to move the window; resize normally. View or ⌃⌘F enters system fullscreen.
⌘-clicking a site's left control closes it; a normal click hides it. Closing a window
never clears its cookies. The site's cross turns into a Q while ⌘ is held;
ordinary windows show Q by default.

The footer of the prompt says what Return will do and which profile the page will
use, before you press it. It follows the text, the selected suggestion and the windows:

| Prompt | Entry | Return | ⌘Return | Profile |
| --- | --- | --- | --- | --- |
| ⌘L | Alias | Shows the site's open window, or opens it | The same | The site's |
| ⌘L in an ordinary window | URL | Replaces this page | Opens a new ordinary window | Shared ordinary |
| ⌘L in a saved-site window or with no window | URL | Opens a new ordinary window | The same | Shared ordinary |
| ⌘⇧L | URL or alias | Loads the address in this window | The same | This window's |

A saved profile has the title of its site, or its alias when there is no title. Sites with
the same title also show their alias: `profile “Mail (work)”`. The address never names the
profile, because two profiles can share one domain. Windows opened by address use one
`shared ordinary profile`. When nothing can open, the footer says why. When Return and
⌘Return do the same, they share one line. VoiceOver speaks the result as you type or
select a suggestion.

**⌘⇧L — Open Location in This Profile…** instead loads a URL or the resolved
address of an alias into the exact current web view, preserving its profile,
cookies and sign-in state. It also works in sign-in/popup windows. It never switches
to the alias's profile or creates an ordinary window, even with ⌘Return. The explicit
navigation bypasses external-link/sign-in routing once; later links use the normal
site policy. This is useful for authentication that needs a URL in an existing profile,
but does not guarantee that an identity provider supports embedded browsers.

## Addresses and suggestions

The prompt accepts HTTP(S) URLs and bare hosts. Bare hosts use HTTPS; loopback uses
HTTP. There is no search-engine fallback. An empty prompt lists only configured sites.
Once you type, suggestions come from aliases and the last
**1,000 unique submitted entries**, not every visited page. Russian/Ukrainian ↔ US
keyboard-layout variants also match: `рф` can find `HA`. Original-spelling matches
come first; valid typed URLs and the field text are never silently rewritten.

Use arrows and Return to choose; text that is neither an alias nor an address uses the first
suggestion. Hover a history entry and click × to forget it;
entering it again restores it as newest. Remove aliases in Settings, not history.
The picker uses shared BobukKit rows, equal-width centered badges, a rounded frame
and wrapping shortcut hints. Its colors follow the current window's theme.

## Settings, profiles and privacy

Settings contains saved sites, appearance and history controls. A site has an alias,
optional title, start URL, external-link policy, extra origins and the switch "Allow scripts
from lowkeyctl" for `lowkeyctl js` and `list-frames` (off by default). Valid changes save
automatically. Alias matching ignores case; a stable UUID identifies the profile.

- Every saved site has its own persistent `WKWebsiteDataStore` identified by UUID.
- Ordinary windows share the default persistent store. Popups share their opener's store.
- Removing a saved site confirms and deletes its profile; closing it does not.
- Configuration: `~/.config/lowkey/config.json`.
- Submitted-input history: `~/Library/Application Support/Lowkey/history.json`.
  This historical directory spelling is retained for compatibility.
- No analytics, application account or backend. Websites receive ordinary WebKit traffic.
- Camera/microphone access is requested for website requests; uploads/downloads use
  native dialogs. No Accessibility or Input Monitoring permission is needed.

```json
{
  "sites": [{
    "id": "B943B7D1-190E-43CB-AFAE-4058D93274E3",
    "alias": "HA", "title": "Home Assistant",
    "startURL": "https://homeassistant.local",
    "externalLinks": "defaultBrowser",
    "extraOrigins": ["https://ha.example.com", "*.nabu.casa"]
  }],
  "appearance": { "mode": "tint" }
}
```

The start origin (scheme, host, port) and extra origins count as internal. Subdomains
are external unless allowed; `*.example.com` excludes the bare host.
`"ctlJsExecutionEnabled": true` on a site turns on "Allow scripts from lowkeyctl"; without the
key it is off. `"pdfButton": true` in `appearance` turns on the strip's Save as PDF button.
Clicked external links stay in lowkey or open in the default browser, according to the site's
setting. Redirects and script navigation are not automatically sent outside, to avoid breaking
sign-in. Ordinary `target="_blank"` links do not create tabs.

Appearance modes: Tint (default), Page, System, Light and Dark. In Tint mode the window
strip takes the page color: the site's `theme-color` first, then the page background
(colors with alpha below 0.9 do not count). When the page gives no usable color, for
example while a new page loads, the window keeps its last color; before the first one the
strip uses the palette panel. No line shows under the strip, its icons are derived from
the tint, and a color change animates briefly. The accent line, the address prompt and
popup origin bars keep the palette, light or dark by the tint. Page mode reads each page's
WebKit background, with `theme-color` as a fallback, and chooses the light/dark palette
per window. System is used without a usable color. A debounce/dead band reduces
flicker. A config saved before Tint existed with mode `page` moves to Tint once. Image/video/canvas-heavy pages may look different from their detected background;
this is not screenshot analysis. lowkey never recolors site content or forces its CSS.

Light/dark palettes are independent, with editable panel/accent colors. Presets include
Amber, Sage, Ocean, Terracotta, Dracula, Nord, Catppuccin, Gruvbox, Solarized, Tokyo Night,
One Light/Dark and Rosé Pine. Settings uses System in Tint and Page modes.

## Command line

To use `lowkeyctl` by name in Terminal, follow the [PATH setup and command reference](https://bobuk.io/apps/lowkey/lowkeyctl/). The setup links the helper from `/Applications/lowkey.app` into a user bin directory; it does not require sudo or modify shell startup files.

Alternatively, run the helper directly (not via `open`) to address a saved site without opening a URL:

```sh
/Applications/lowkey.app/Contents/Helpers/lowkeyctl HA toggle
```

To click a button or link in an already-open site window, pass its exact label as one argument:

```sh
/Applications/lowkey.app/Contents/Helpers/lowkeyctl HA click 'Refresh list'
```

`click` does not open or raise the window. It matches rendered text or `aria-label`
(case-sensitive, whitespace normalized) in the main document, including open shadow roots,
not iframes. It requires the saved start URL's origin. No match, multiple matches or a
disabled control return an error without clicking. Exit status 0 means the click was
dispatched, not that the website completed the action. This is a local CLI command,
not a `lowkey://` link.

Starting with lowkey 0.1.2, use **Save as PDF…** in the page context menu,
**View → Save as PDF…** (⌘⇧S), and:

```sh
/Applications/lowkey.app/Contents/Helpers/lowkeyctl HA save-pdf ~/Desktop/page.pdf
```

This prints the entire current document to an A4 PDF, including content below the viewport,
using the site's print styles. It does not scroll to load lazy content or expand virtualized lists.
The menu opens a save dialog. The helper accepts a `.pdf` path (relative paths work), requires
an open page on the saved origin, and refuses to overwrite an existing file. No print dialog appears.

To attach one file to an already-open page:

```sh
/Applications/lowkey.app/Contents/Helpers/lowkeyctl HA upload 'file name.pdf'
```

The helper reads one regular file (up to 8 MiB) and passes its basename and bytes,
not its local path. The page must be on the saved origin. By default it must have exactly one file
input in the main document or its open shadow roots. Add `--field 'Document'`
to select one input by its exact HTML or ARIA label instead. A hidden input is supported;
ambiguous matches, a disabled input, directories and incompatible file types are rejected.
This replaces the current file selection and fires `input` and `change`. It doesn't
submit the form, but the site can read or send the file immediately. No `lowkey://`
upload commands are supported.

Other local commands (prefix each with `lowkeyctl HA`):

| Command | Result |
|---|---|
| `inspect [--json]` | List controls with their types and labels, not current field values. |
| `status [--json]` | Report window visibility, focus, minimization and loading without raising the window. |
| `wait [label] [--timeout seconds]` | Wait for DOM readiness, optionally for one visible, enabled control with an exact label. Defaults to 10 seconds (1–300). Does not wait for network idle or click. |
| `fill 'Comment' 'Hello'` | Set a labelled text input or textarea; no password fields. |
| `select 'Period' 'This month'` | Select an option by display text in a labelled native single-select. |
| `navigate 'https://homeassistant.local/history'` | Load a URL on the saved origin in the open window without showing, raising or focusing it. |
| `read [--json] [--timeout seconds]` | Print the open page's visible text, or JSON with its links. Waits until the page has loaded. |
| `js "<code>" [--timeout <ms>] [--frame <n>] [--json]` | Run JavaScript in the page world of the open site window and print the result. Only for a site with "Allow scripts from lowkeyctl" on in Settings. |
| `list-frames [--json]` | List the frames of the open site window with their numbers. Same switch. |

Page commands only work in the saved origin, main document and open shadow roots. `fill` and
`select` fire input/change events, not a submit; the site's own handlers may save changes.
`js` and `list-frames` are different: see "Run a script" below.

### Run a script

```sh
lowkeyctl HA js 'return document.title'
lowkeyctl HA js 'return await fetch("/api/state").then(r => r.json())' --json
lowkeyctl HA list-frames
lowkeyctl HA js 'return location.href' --frame 1
```

- `js` needs the switch "Allow scripts from lowkeyctl" in Settings › Sites. The switch is off
  by default. It lets each local process of your login session run JavaScript with the sign-in
  of that site. `list-frames` needs the same switch.
- The code runs in the page world of the frame. Use `return` for the result. Without `return`,
  the result is `undefined`: an empty line, or `{"result":null}` with `--json`. `await` works.
- `--timeout` is in milliseconds, 4000 by default, and counts from the send of the command. `0`
  waits without a limit. `timed out` does not stop a script that started: it continues in the
  page. `timed out` can also mean that the script never started: its call arrived when its time
  was over. Ctrl-C stops the helper only: the script continues in the page too.
- A script that is busy, for example `while (true) {}`, freezes the page of its frame. lowkey
  cannot stop it. Close the site with ⇧⌘W and open it again.
- The code is at most 16,384 bytes. The result is at most 8,388,608 bytes. A valid result is a
  finite number, a string, a boolean, `null`, an array or a plain object, at each depth. Another
  value gives `unsupported result type`. WebKit converts some values before lowkey sees them: a
  nested `Map`, `Set` or `ArrayBuffer` prints as `{}`, and a function inside an object is not
  printed.
- `0` is the main frame. `list-frames` gives the numbers of the other frames. After a navigation
  of a frame, the frame gets a new number: call `list-frames` again. `js` runs only when the
  origin of the frame's document is part of the site (its start origin or an extra origin).
- After you turn the switch on, reload the site with ⌘R so that its frames register.
- `js` uses its own control port. `status`, `inspect` and `toggle` answer during a long script.
  The port has a single queue for all the sites and takes the calls in order: a call waits
  behind a script of any site, as long as that script holds the port. After `timed out` the
  script continues and does not hold the port: then a call for another site runs, and a call for
  the same site gets `busy`. A call that waited runs with the time that remains. When its time
  is over, its script never starts; the caller gets `no reply from lowkey` when the port was
  held for its full time. A script that never ends blocks `js` for its site until the page is
  reloaded (⌘R) or the window is closed.
- `list-frames` goes through the main control port, like the other page commands. It has no
  `--timeout`: lowkey answers `result unknown` when it has no list after 30 seconds.
- With `--json`, `js` prints `{"result":…}` and `list-frames` prints an array. A failure then
  prints `{"error":"…"}` on stdout instead of the line on stderr, and the exit status is 1.

`list-frames` prints one line per frame: the number, the host and the title, separated by
tabs, then ` [not allowed]` when a script cannot run in that frame. With `--json`, each frame
has `id`, `domain`, `origin`, `url`, `title` and `allowed`. A frame `data:` has the origin
`null`, shown as an empty `origin`.

A failure prints `lowkeyctl: <reply>` on stderr and exits with status 1; `unknown site` prints
`unknown site: <alias>`. lowkey checks in this order and answers with the first reply that
applies:

| Reply | Condition |
|---|---|
| `timed out` | `js` only. The time of the call is over. `--timeout` counts from the send: a call that waited behind another script has less time for its script, and a call whose time is already over gets `timed out` at once, before the checks below and without a script. A call that has time left gets `timed out` when the time ends during the checks below or during the script. |
| `unknown site` | The alias is not saved. |
| `busy` | `js` only. A script of the same site still runs after its own `timed out`. `js` calls run one at a time for one site. The script of the `busy` call did not run: wait and send the command again. |
| `js disabled` | The switch of the site is off. |
| `window not open` | The site window is closed. |
| `sign-in required`, `navigation failed`, `redirected off site` | A `navigate` of this site failed, and no page loaded after it. `js` and `list-frames` do not act on the page it left behind, like the other page commands. |
| `page loading` | The main document is loading. |
| `page unavailable` | The main frame does not answer before the script, WebKit cannot run the script, or the frame navigated or the window closed while the script ran. For `list-frames`: the main frame is not in the list. |
| `frame not found` | `js` only. The number of `--frame` is not the number of a live frame of the window. |
| `wrong site origin` | `js` only. The origin of the main frame's document (`--frame` 0) is not part of the site, or `location.href` of the frame changed between the check and the script. |
| `frame not allowed` | `js` only. The origin of the document of a subframe (`--frame` 1 or more) is not part of the site. |
| `js error: <message>` | `js` only. The script throws or its promise rejects. The message is the text of WebKit; there is no line number. |
| `unsupported result type` | `js` only. The result is not a valid result (see the list above). |
| `result too large` | The result, or the list of `list-frames`, is above 8,388,608 bytes. |
| `result unknown` | `list-frames` only. lowkey has no list after 30 seconds. |

The replies without "`js` only" are the replies of `list-frames` too. When lowkey does not run,
the helper answers `window not open: <alias>` for the two commands and does not start lowkey.
When lowkey does not answer, the reply is `no reply from lowkey`. A `js` call gets this reply
also when it waited behind a script for its full time; its script did not start then. When
lowkey has no script port, `js` gets `lowkey did not open its control port` after 4 seconds.
This happens with a lowkey of an older version that still runs, for example after an update
before a restart; `list-frames` gets `command rejected by lowkey` then. A wrong option prints
the usage on stderr and exits with status 64, also with `--json`. `console` output is not
captured: nothing of it reaches the helper.

To read pages from a script, for example a collector that runs in the background:

```sh
ctl=/Applications/lowkey.app/Contents/Helpers/lowkeyctl
"$ctl" HA navigate 'https://homeassistant.local/history'
"$ctl" HA read --json --timeout 20
```

Like `click`, `navigate` needs an open window, hidden or not. It accepts an absolute HTTP(S) URL
on the saved origin without credentials; exit status 0 means the load started. The load stays on
the saved origin: a redirect elsewhere fails with `redirected off site`, a sign-in redirect or HTTP
password request with `sign-in required`, and a download with `navigation failed`, without opening
a window or saving a file. `read` and the other page commands then reply with that instead of
acting on the previous page, until the next `navigate` or a later page. Once the page is shown,
it behaves as in any lowkey window: a later sign-in redirect opens the sign-in window. The
window keeps whatever `navigate` loaded, so give scripts their own saved site, with its own
profile and sign-in, rather than one you browse.

`read` prints the visible text of the main document, then of each open shadow root. With
`--json` it prints one object; more fields may be added later:

```json
{"links":[{"href":"https://homeassistant.local/logbook","text":"Logbook"}],"status":200,"text":"…","title":"History","truncated":false,"url":"https://homeassistant.local/history"}
```

`links` holds up to 10,000 absolute HTTP(S) links in document order, labelled by rendered text
or `aria-label` (up to 1,000 characters); `status` is the page's HTTP status, left out when
unknown. Form field values and iframes are not included, and `read` does not scroll, click or
change the page. Output is limited to 1 MiB: `--json` shortens `text` first, then drops links
from the end, and sets `truncated`; plain text is cut with a note on stderr.

`read` waits for the page's load event. Content a script loads after it may need
`wait 'Label'` first. A hidden window's page is hidden to the page itself, like a background
tab: some web apps pause or render less there. Pages the server sends complete read the same
in a hidden window.

Window commands: `toggle`, `open`, `hide`, `rewind`, each preceded by one saved alias.
`lowkeyctl HA rewind` shows HA and navigates back to its configured start URL, not the previous history entry. `open` and
`toggle` start the containing app if necessary; `hide` does nothing if it isn't
running. The helper uses local IPC, not a network service. For a toggle, lowkey
selects the target window before the helper requests focus. Existing URL bindings
still work. macOS delivers `open 'lowkey://…'` as a URL; it does not call `lowkeyctl`.
Ting builds with helper support translate single-site open, toggle, hide and rewind bindings
into helper arguments. For page actions, use a [Ting `lowkey` step](https://github.com/bobuk-io/ting/blob/main/docs/micro-apps/FORMAT.md#lowkey-steps), not a URL binding.

For example, to find a control before automating it:

```sh
ctl=/Applications/lowkey.app/Contents/Helpers/lowkeyctl
"$ctl" HA status --json
"$ctl" HA inspect --json
```

`status` reports `alias`, `open`, `visible`, `minimized`, `focused` and `loading`.
`inspect` needs an open window; each result has `type`, `labels`, `disabled` and `visible`.
Use a label from that output with `wait`, `fill`, `select` or `click`. Match failures
return a nonzero exit status; do not retry a click or upload automatically.

## Deep links

```sh
open 'lowkey://HA/open'       # create or bring back a saved-site window
open 'lowkey://HA/toggle'     # frontmost → hide; background/hidden/minimized → show; unopened → create
open 'lowkey://*/toggle'      # frontmost saved site → hide all; otherwise raise existing saved-site windows
open 'lowkey://HA/reload'
open 'lowkey://HA/back'
open 'lowkey://HA/forward'
open 'lowkey://HA/start'
open 'lowkey://HA/hide'
open 'lowkey://HA/close'      # release live page, retain profile
```

Toggling a single alias brings only that site's window forward. The wildcard hides
existing saved-site windows if one has focus, or shows them otherwise. It does not
open unused sites or touch ordinary windows.
`lowkey://` opens the prompt; unknown aliases appear there. Names are case-insensitive.
Deep links intentionally expose no JavaScript, clicks, shell or page automation.

## Sign-in and limits

Sign-in windows share the parent profile and show the provider host. WebKit-created
popups retain opener/window-close behavior. Recognized provider navigation may open
separately and return a callback to the site window.

**Google and other identity providers may reject embedded user agents.** Real-provider
sign-in and complex callbacks have not been fully validated. lowkey does not impersonate
Safari, bypass certificate validation or transfer another browser's cookies.
Basic downloads, uploads, JavaScript dialogs and HTTP authentication are implemented.
There are no extensions or password-manager integration. See [SECURITY.md](SECURITY.md).

## Build and develop

Swift 6.2 / Xcode 26 or later, on macOS:

```sh
git clone https://github.com/bobuk-io/lowkey.git
cd lowkey
swift test
Scripts/run.sh                     # build and run the debug app
Scripts/package_app.sh release      # release build, ad-hoc signed by default
```

Below 0.5.0, `Scripts/run.sh` builds the app, stops running lowkey copies,
replaces `/Applications/lowkey.app`, and starts the new build. From 0.5.0,
it uses `build/lowkey.app` instead; quit that copy before rebuilding its bundle.
For isolated manual checks without replacing the installed app or stopping other copies:

```sh
LOWKEY_CONFIG=/tmp/lowkey-test.json Scripts/run.sh
```

This isolates configuration/history, **not the default WebKit store**. Use random
site UUIDs, nonpersistent stores or a local mock page; never use real accounts for tests/screenshots.

`Sources/LowkeyCore` is pure logic; `Sources/Lowkey` holds AppKit/WebKit/SwiftUI.
Windows are `LowkeyWindow`, a BobukUI `ChromeWindow` that takes its `ChromeStyle` from
lowkey's theme; the ⌘L prompt is a BobukUI `BobukPanel(kind: .prompt)`. Layout variants and the history list come from
BobukCore (`KeyboardLayoutSwap`, `RecentList`), and `lowkeyctl` talks to the app through
BobukCore's `MessagePortServer`/`MessagePortClient`.

### BobukKit

The shared [BobukKit](https://github.com/bobuk-io/BobukKit) is a public SwiftPM dependency on
its `main` branch. The tracked `Package.resolved` pins one exact revision for both the Swift
package and the release scripts (`Scripts/release/` and the kit's entry points in `Scripts/`).
No GitHub account or sibling checkout is needed.

```sh
Scripts/check.sh --locked           # swift build, swift test and the kit's tests at the pinned revision
Scripts/check.sh                    # new cycle: pin the kit's current main, sync the scripts, then the same checks
Scripts/update_bobukkit.sh --check  # read-only: lock, source, checkout and managed scripts
Scripts/release/test_spm_consumer.sh   # offline contract test, under a minute
Scripts/release/verify_spm_build.sh    # clean builds, all tests and a universal bundle; several minutes
```

Use `--locked` to repeat checks: reviews, packaging and releases build only the committed
revision. A new cycle that moves the pin needs a new commit with `Package.resolved` and
`Scripts/` together, after the checks pass.

The component catalog and the recipes of the pinned revision are in
`.build/checkouts/BobukKit/` (`README.md`, `AGENTS.md`, `COOKBOOK.md`) after
`Scripts/check.sh --locked` or `swift package resolve`. Read them before adding windows, panels
or controls. Never edit that checkout or the managed scripts: change shared code in the
BobukKit repository, then start a new cycle here. For errors, see "Recovery" in
[Scripts/release/README.md](Scripts/release/README.md).

### Releases

Releases use the shared kit in `Scripts/release/`, configured by `release.env` and
`version.env`. A Release Ticket writes English notes in `docs/releases/v<version>.md`,
runs `Scripts/release/prepare.sh` (raises the version; no git, no network) and, when needed,
the landing copy in all three locales. It lands through the Merge train; then the Deploy
runs `Scripts/release_next.sh` with `APP_IDENTITY` and `NOTARY_PROFILE` (check with
`Scripts/release/doctor.sh`): a real signed, notarized universal release, GitHub
assets/checksums, `/Applications/lowkey.app` installed and restarted, and the Homebrew cask
from `Scripts/homebrew_cask.rb` (retry with `Scripts/release/homebrew.sh --publish`). It neither raises the
version nor commits; the site is published afterwards with `cm deploy landing`. Test the kit
only with the offline `Scripts/release/test_kit.sh`; never run publication commands as a check.

## Support and removal

Report problems through [GitHub Issues](https://github.com/bobuk-io/lowkey/issues).
Include versions and a minimal local reproduction, not cookies, credentials, private
URLs or configuration.

To uninstall, remove saved sites in Settings first if you want their website data
deleted, quit lowkey and delete lowkey.app. Configuration and input history remain
at the paths above. Removing the app does not erase WebKit data, including the ordinary
profile. Never delete unrelated WebKit data or another browser's profiles.

## License

Original code is [0BSD](LICENSE). Adapted release scripts retain MIT attribution;
see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
