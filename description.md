Release lowkey 0.1.6

Prepare the lowkey 0.1.6 release. The Deploy of lowkey publishes it later; this Ticket does not.

1. Write docs/releases/v0.1.6.md in English in the same form as docs/releases/v0.1.5.md. It starts with the title `# lowkey 0.1.6`, then the sections New, Fixes (only if there is a fix), Compatibility and Distribution.
   - New: `lowkeyctl <alias> js "<code>" [--timeout <ms>] [--frame <n>] [--json]` and `list-frames [--json]`. Both work only for a saved site whose switch "Allow scripts from lowkeyctl" is on in Settings › Sites. The switch is the `ctlJsExecutionEnabled` setting and is off by default. When it is on, any local process of the user session can run JavaScript with that site's sign-in. Point to the README for the details. Thank Alexander Ruliov ([@Rulexec](https://github.com/Rulexec)) for pull request #3.
   - Say that the test of the result size limit (`result too large`) is now stable.
   - Add anything else that users would notice in `git log v0.1.5..main`. Do not mention the spruce setup commits (.spruce/, .gitignore, .gitattributes). Do not write the word spruce.
   - Compatibility: BobukKit 0.17.3, the same as in 0.1.5. Settings, saved sites, profiles and input history are compatible with 0.1.5: the new field ctlJsExecutionEnabled is optional and is false by default.
   - Distribution: the same text as in 0.1.5 (universal ZIP, Developer ID, notarization, SHA-256, no automatic updater and no Homebrew).
2. Run `Scripts/release/prepare.sh 0.1.6`. Afterwards version.env reads MARKETING_VERSION=0.1.6 and BUILD_NUMBER=8. release.env has no VERSION_SWIFT_FILE, so there is no Swift version file: do not make one.
3. Commit with the message "Release lowkey 0.1.6".

Criteria:
- version.env has MARKETING_VERSION=0.1.6 and BUILD_NUMBER=8.
- docs/releases/v0.1.6.md exists and starts with `# lowkey 0.1.6`. It names the `js` command as a word, `list-frames`, "Allow scripts from lowkeyctl", Rulexec and #3, and it does not contain "spruce".
- The branch changes only version.env and docs/releases/v0.1.6.md. CONTRIBUTORS.md already credits Alexander Ruliov (#3): leave it as it is.
- The full `swift test` passes and `Scripts/release/doctor.sh` passes.
- Bounds: do not touch Vendor/BobukKit, Scripts/release or the app code. Do not run release_next.sh, release.sh, publish.sh, install.sh or Scripts/run.sh. Do not touch /Applications/lowkey.app. No tag and no publishing. Write the product name in lowercase: lowkey.

## Files

- `docs/releases/v0.1.6.md`
- `version.env`