lowkey: merge PR #3 (lowkeyctl js and list-frames) with a small follow-up

Land PR #3 by @Rulexec in lowkey: `lowkeyctl ALIAS js` and `lowkeyctl ALIAS list-frames`, a per-site switch "Allow scripts from lowkeyctl" (off by default), a separate script port, and a timeout counted from the send. The author's commit stays in history. Then make a small follow-up of our own.

Steps:
1. In your branch, run `git merge --no-ff gh/pr-3`. The local branch `gh/pr-3` holds the author's commit 54ce3e3 and, on top of it, the CM commit 25d5896 "Add @Rulexec to CONTRIBUTORS.md". Resolve any conflicts so that both sides are kept.
2. In `Sources/Lowkey/AppController.swift`, the PR put the two-line `///` doc comment "Unlike a URL open, the CLI request hasn't activated lowkey… raising a stale key window." above the new `scriptRunningSites` property. Move it back so it sits directly above `func handle(_ request: ControlRequest)`. `scriptRunningSites` keeps only its own three-line comment. Change no code.
3. Proofread the new parts of README.md: the Settings line, the `ctlJsExecutionEnabled` line, the two rows in the command table, and the "Run a script" section with its reply table. Check every reply and every condition against the code (`AppController.handle`, `ControlPort.reply`, `ControlRequest.appDeadline`/`clientTimeoutSeconds`, `PageJS`, the `lowkeyctl` CLI). Fix every mismatch. Known gap: `list-frames` goes through the main port and replies `result unknown` after 30 s, but README does not mention that reply. Wrap long lines to the file's width. List the replies in the table in the same order as the checks in the code. Where SECURITY.md states the same fact, fix it the same way. Keep the meaning and structure of the section.
4. Make sure `CONTRIBUTORS.md` has a row for @Rulexec that names PR #3, in the same format as the other rows. It comes from the `gh/pr-3` merge.

Out of scope: an e2e test of `lowkeyctl` (already in TODO.md), any change to how `js`/`list-frames` behave, edits to `Vendor/BobukKit` or `Scripts/release`, a release (version.env, release notes), the landing site, and replying in the PR. Publish nothing.

Criteria:
- Commit 54ce3e3378b894d523586800c7f3cd4808aafab7 is an ancestor of HEAD.
- `swift build` passes. The PR tests and the full `swift test` pass.
- The two lines right above `func handle(_ request: ControlRequest)` are the "Unlike a URL open…" comment, and neither line is about `scriptRunningSites`.
- Every reply in the README and SECURITY.md for `js`/`list-frames` exists in the code and happens under the stated condition. Every `js`/`list-frames` reply in the code is described in the README, `result unknown` included. The Reviewer checks this against the diff.
- `CONTRIBUTORS.md` has a Rulexec row with #3.
- «you check» [open: app] [check: agent] With `LOWKEY_CONFIG` pointing to a temporary folder, the "Allow scripts from lowkeyctl" switch in Settings › Sites looks like the other switches (judge from a screenshot of the window).

## Files

- `Sources/Lowkey/AppController.swift`
- `README.md`
- `SECURITY.md`
- `CONTRIBUTORS.md`