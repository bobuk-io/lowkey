# lowkey project rules

- Always write the public product name **lowkey**, in lowercase, including menus,
  titles, documentation, landing copy and release names. Preserve existing Swift
  module/type names, bundle ID and stored data paths for compatibility.

- Native macOS browser: AppKit, WebKit, SwiftUI settings. Bundle identifier
  `io.bobuk.lowkey`; use `io.bobuk` for new identifiers.
- Repository: `bobuk-io/lowkey`. Never publish browser profiles or website data.
- Shared UI and infrastructure come from BobukKit, a SwiftPM package pinned in `Package.resolved`;
  read `README.md` and `COOKBOOK.md` in `.build/checkouts/BobukKit/` (read-only; there after
  `Scripts/check.sh --locked`) before adding windows, panels, controls, hotkeys, file stores,
  processes or update code here, and follow the Project rules in
  your Handoff (the root `AGENTS.md` of the bobuk-io workspace). The release kit in
  `Scripts/release/` is a managed copy of BobukKit's `ReleaseKit` at the same revision; never edit
  it here. A new kit comes in with `Scripts/check.sh`; repeat checks with `Scripts/check.sh --locked`.
- lowkey windows are `LowkeyWindow` subclasses of BobukKit's `ChromeWindow`; their ⌘W goes
  through lowkey's menu (hide vs close for saved sites), so they keep `closesOnCommandW` off.
- Never run `Scripts/run.sh` and never touch `/Applications/lowkey.app`: it replaces the
  installed app. The Deploy or the person installs it. For manual checks use
  `LOWKEY_CONFIG=/tmp/...`.
- Tests and screenshots use temporary configuration and random site UUIDs or
  nonpersistent WebKit stores. `LOWKEY_CONFIG` isolates config and input history,
  NOT the default WebKit store. Never use real accounts or pages for screenshots.
- Keep pure logic in LowkeyCore. Releases use the shared kit (`Scripts/release/README.md`).
  The app's Deploy makes a release: Developer ID signing, notarization, stapling, local
  tests, a universal ZIP, checksums, GitHub publication and installation at
  /Applications/lowkey.app and restart, then the Homebrew cask `bobuk-io/tap/lowkey`
  (`Scripts/homebrew_cask.rb`); it does not raise the version, commit or deploy
  the landing site (that is `cm deploy landing` afterwards). No Sparkle or in-app
  updater is shipped; do not claim it exists.
- A release is a work Ticket «Release lowkey <version>»: it writes
  `docs/releases/v<version>.md`, runs `Scripts/release/prepare.sh` (raises `version.env` and
  the Swift version file) and, when the release needs it, the landing copy (a Ticket in
  landing). It lands through the Merge train; then the app's Deploy publishes it, and
  afterwards `cm deploy landing` publishes the site. Never run `Scripts/release_next.sh`, `Scripts/release.sh`, `Scripts/publish.sh`
  or `Scripts/install.sh` in a Ticket; `Scripts/release/doctor.sh` and the offline
  `Scripts/release/test_kit.sh` are safe checks.
- A release Ticket includes the landing copy in all three locales (a Ticket in landing, see
  its `docs/updating.md`) when the release needs it. Never announce an unpublished
  binary as available for download.
