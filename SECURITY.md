# Security

## Reporting a vulnerability

Do not post cookies, credentials, private URLs, website data or local configuration
in a public issue. Contact the maintainer through the GitHub profile linked from
https://github.com/bobuk-io/lowkey, or use GitHub private vulnerability reporting
if it is enabled. Include the version, macOS version and a minimal local reproduction.

## Security model

- lowkey uses the macOS system WebKit. Keep macOS up to date for WebKit security fixes.
- Each saved site uses a persistent `WKWebsiteDataStore` identified by a UUID.
  Ordinary windows share the default persistent store. Popups share their opener's
  store. Profiles separate website state; they are not a separate OS user or an
  application sandbox. The application itself is not sandboxed.
- Websites receive ordinary browser traffic, including cookies belonging to their
  profile. lowkey has no analytics, account service or application backend. It does
  not transfer cookies from Safari or other browsers.
- Saved sites and appearance are in `~/.config/lowkey/config.json`. Submitted
  addresses/aliases are stored in `~/Library/Application Support/Lowkey/history.json`
  (up to 1,000 unique entries). These may contain private addresses or URL query
  parameters; do not publish them. The history is not a record of every page visited.
- `LOWKEY_CONFIG=/tmp/test.json` isolates configuration and input history, not the
  default WebKit store. Automated/manual tests use random site IDs or nonpersistent
  stores and local test pages; never use real sign-in data for screenshots.
- An external-link policy is navigation convenience, not an origin security boundary.
  Redirects and script navigation can stay in the profile to support authentication.
  Command-Shift-L explicitly loads an address in the current profile once, without
  permanently allowing that origin. Recognized sign-in pages and real WebKit popups
  share the profile. Embedded-browser OAuth restrictions may still block login.
- TLS uses WebKit's normal validation. lowkey does not accept invalid certificates,
  impersonate Safari or bypass identity-provider restrictions.
- Camera and microphone usage strings and entitlements are present for website
  requests. macOS and WebKit mediate access. Uploads use file pickers; downloads
  use a save dialog. lowkey does not need Accessibility or Input Monitoring.
- `lowkey://alias/command` controls a saved site's window/navigation. It cannot run
  JavaScript or shell commands. Another local application may invoke these links;
  do not treat possession of an alias as authentication.
- Local processes in your login session can use `lowkeyctl ALIAS click` to act with an
  open site's existing sign-in. The alias is not a secret. Clicks are not exposed
  to URL handlers or a network listener. The helper accepts a literal label, not
  page scripts or selectors, and requires the saved site's origin in the main frame
  (the one exception is `lowkeyctl ALIAS js`, next bullet).
  `lowkeyctl ALIAS upload FILE` uses the same origin restriction. The helper reads
  the named file with the caller's permissions and sends its basename and contents;
  lowkey never opens a path from IPC. Selecting a file gives its contents to the
  page, which may upload them even if the form has not been submitted.
- `lowkeyctl ALIAS js` is the one exception: it runs a script that the caller gives, in
  the page world, with the sign-in of the site. It works only for a site where the user
  turned on "Allow scripts from lowkeyctl" in Settings. The switch is off by default. The
  script runs only when the origin of the target frame's document is part of the site (its
  start origin or an extra origin). `lowkeyctl ALIAS list-frames` needs the same switch.
  The alias is not a secret: each local process can use the switch that the user turned on.
- The script of `lowkeyctl ALIAS js` is not limited by lowkey, and its result is not
  captured for review: `console` output is lost, and `timed out` does not stop the
  script. A script never starts when the time of its call is over: `js` answers `timed out`
  then, or the helper reports `no reply from lowkey` when the call waited behind another
  script for its full time. A script that is busy (`while (true) {}`) freezes the page of
  its frame until the site is closed with ⇧⌘W and opened again. The code is at most 16,384
  bytes and the result at most 8,388,608 bytes. Deep links (`lowkey://`) run no
  JavaScript.
- Local processes can also use `lowkeyctl ALIAS navigate URL` to load any page of the saved
  origin in an open site window, hidden or not, and `lowkeyctl ALIAS read` to get the page's
  text, title and links with the site's existing sign-in, without showing the window. A loaded
  URL can act on the site like a clicked link, for example sign out. Neither command accepts
  page scripts or selectors; `read` omits form field values. A redirect off the saved origin, a
  sign-in redirect, a password request or a download during `navigate`'s load ends it without
  opening a window or saving a file. After that load, the page behaves as in any lowkey window:
  a sign-in redirect made later by the page's own scripts opens the sign-in window in front.
- Closing a window retains cookies. Removing a saved site in Settings requests
  deletion of its website-data profile. Uninstalling the application alone does
  not erase configuration, history or WebKit data.

## Release safety

Public binaries are Developer ID signed, notarized, stapled and checked with
`Scripts/release/check_privacy.swift` before publication. Local source builds are
ad-hoc signed unless a Developer ID identity is specified. There is no automatic
updater; update with `brew upgrade --cask bobuk-io/tap/lowkey`, or download the new
release from GitHub Releases and replace only the app. The product name is always
lowercase: lowkey. The shared release kit in `Scripts/release/` runs local tests,
prepares the universal ZIP and checksums, installs the verified app, then publishes
it. Never publish signing keys, notary credentials, local profiles or the ignored
`design/` directory.
