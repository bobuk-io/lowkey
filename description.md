Починить выкладку lowkey

The deploy of lowkey failed on commit 57735e298aa9b49b7ab3319f8604c3610a5abd8d.

Failed check: `deploy: Scripts/release_next.sh` exited with 1
Rollback: rolled back to 16d6e5f8495837e71d0b4d3766725fb9c3dc6e67
Failing line: [cm] no retry: lasting failure («tests failed»)

The main work of the deploy may have passed: look for the cause where this line failed (when that is another Repository of the Project, see the `Needs: repository` rule below).

Find the cause in the Repository and fix it, so the next deploy passes. Do not deploy yourself: the next deploy goes after this Ticket lands.

When the cause is in another Repository of the Project, change nothing here. Write in `## Gaps` a line `Needs: repository <name>` and a line with a short why, for example `Needs: repository kit` and `the deploy reads kit's old config`. CM then makes a Ticket in that Repository, and this Ticket waits for it.

When the failing line comes from the deploy command itself (a shell syntax error in the command, or a command or file in it that does not exist), the cause is CM's deploy setting, not the Repository. Change nothing in the Repository and write in `## Gaps` a line `Cause in: deploy command` with a short why. Never add a script or file to make the command pass.

When the cause is outside every Repository of the Project (a server, an account, a service), change nothing here and write in `## Gaps` a line `Cause in: <place>` with a short why. A Run that ends with no change and no `Needs: repository` line does not count as a fix: the Ticket goes to Parking and the next deploy still waits.

Criteria:
1. The next deploy of lowkey passes the step where it failed: `deploy: Scripts/release_next.sh` exited with 1.
2. The cause is fixed in the Repository, or `## Gaps` names it with a `Needs: repository` or `Cause in:` line.

End of the deploy log:

```text
$ checkout 57735e298aa9
$ prepare: swift package resolve
$ deploy: Scripts/release_next.sh
==> [00:00] Check the state of lowkey
APP_IDENTITY: Developer ID Application: GRIGORY BAKUNOV (S32B9D7R7D) (from Keychain)
NOTARY_PROFILE: ting (default)
release_next: mode build, lowkey 0.1.6 (build 8).
==> [00:03] Preflight: lowkey 0.1.6 (8)
APP_IDENTITY: Developer ID Application: GRIGORY BAKUNOV (S32B9D7R7D) (set)
NOTARY_PROFILE: ting (set)
==> [00:04] Tests started in the background (log: dist/tests.log)
==> [00:04] Build universal app (arm64 x86_64)
ICON_READY: /Users/bobuk/Library/Application Support/CM/machine/deploy/r7/.build/Icon.icns
[0/1] Planning build
Building for production...
[0/8] Write sources
[3/8] Write swift-version--58304C5D6DBC2206.txt
[5/9] Compiling LowkeyCore AddressResolver.swift
[6/11] Compiling lowkeyctl CLI.swift
[6/11] Write Objects.LinkFileList
[7/11] Linking lowkeyctl
[9/11] Compiling Lowkey AddressPanel.swift
[9/11] Write Objects.LinkFileList
[10/11] Linking Lowkey
Build complete! (164.41s)
[0/1] Planning build
Building for production...
[0/8] Write sources
[3/8] Write swift-version--58304C5D6DBC2206.txt
[5/9] Compiling LowkeyCore AddressResolver.swift
[6/11] Compiling lowkeyctl CLI.swift
[6/11] Write Objects.LinkFileList
[7/11] Linking lowkeyctl
[9/11] Compiling Lowkey AddressPanel.swift
[9/11] Write Objects.LinkFileList
[10/11] Linking Lowkey
Build complete! (94.46s)
/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app/Contents/Helpers/lowkeyctl: replacing existing signature
/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app: replacing existing signature
Created /Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app
==> [04:37] Check the signed bundle
--prepared:/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app/Contents/Helpers/lowkeyctl
--validated:/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app/Contents/Helpers/lowkeyctl
/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app: valid on disk
/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app: satisfies its Designated Requirement
BUNDLE_CHECK_PASSED: lowkey
PRIVACY_CHECK_PASSED: 7 app files
==> [04:39] Notarize (Apple)
==> [05:08] Staple and check Gatekeeper
Processing: /Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app
Processing: /Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app
The staple and validate action worked!
Processing: /Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app
The validate action worked!
--prepared:/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app/Contents/Helpers/lowkeyctl
--validated:/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app/Contents/Helpers/lowkeyctl
/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app: valid on disk
/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app: satisfies its Designated Requirement
/Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/lowkey.app: accepted
source=Notarized Developer ID
PRIVACY_CHECK_PASSED: 8 app files
==> [05:13] Archive
==> [05:15] Wait for the tests
✔ Test listsTheFrames() passed after 2.253 seconds.
◇ Test refusesARequestOnTheWrongPort() started.
✔ Test anAboutBlankIframeHasTheOriginOfItsParent() passed after 0.809 seconds.
◇ Test theRegistryStopsAt128() started.
✔ Test refusesARequestOnTheWrongPort() passed after 1.127 seconds.
◇ Test timesOutOnTheScriptPort() started.
✔ Test theRegistryStopsAt128() passed after 1.827 seconds.
◇ Test anOrdinaryWindowHasNoRegistry() started.
✔ Test anOrdinaryWindowHasNoRegistry() passed after 0.181 seconds.
◇ Test aSiteWithoutTheOptInHasNoRegistry() started.
✔ Test aSiteWithoutTheOptInHasNoRegistry() passed after 0.059 seconds.
◇ Test theSwitchAddsAndRemovesTheScript() started.
✔ Test theSwitchAddsAndRemovesTheScript() passed after 0.413 seconds.
◇ Test aChangeOfSettingsReachesAnOpenWindow() started.
✘ Test timesOutOnTheScriptPort() recorded an issue at PageJSTests.swift:395:9: Expectation failed: (second.reply → "output:after") == "busy"
✘ Test timesOutOnTheScriptPort() failed after 2.120 seconds with 1 issue.
◇ Test answersBusyAfterATimeOut() started.
✔ Test aChangeOfSettingsReachesAnOpenWindow() passed after 0.506 seconds.
◇ Test closingClearsTheRegistry() started.
✔ Test closingClearsTheRegistry() passed after 0.219 seconds.
✘ Suite PageFramesTests failed after 140.064 seconds with 4 issues.
↳ /// No window is shown, the store is not persistent, the configuration is temporary and the pages are below `.invalid`.
✔ Test answersBusyAfterATimeOut() passed after 1.385 seconds.
◇ Test answersBusyForTheSiteOfTheScriptOnly() started.
✔ Test answersBusyForTheSiteOfTheScriptOnly() passed after 3.055 seconds.
◇ Test aCallWhoseTimeIsOverTimesOutWithoutAScript() started.
✔ Test aCallWhoseTimeIsOverTimesOutWithoutAScript() passed after 2.337 seconds.
◇ Test aCallThatWaitedRunsWithTheTimeThatRemains() started.
✔ Test aCallThatWaitedRunsWithTheTimeThatRemains() passed after 3.727 seconds.
◇ Test answersBusyDuringAScript() started.
✔ Test answersBusyDuringAScript() passed after 2.470 seconds.
◇ Test theMainPortAnswersDuringAScript() started.
✔ Test theMainPortAnswersDuringAScript() passed after 1.623 seconds.
◇ Test oneETwelveSecondsOnTheClient() started.
✔ Test oneETwelveSecondsOnTheClient() passed after 0.399 seconds.
✘ Suite PageJSTests failed after 154.690 seconds with 3 issues.
↳ /// No window is shown, the store is not persistent, the configuration is temporary and the pages are below `.invalid`.
↳ /// The requests go through `app.handle(_:)`, so the checks of `AppController` are in the tests; the tests of the
↳ /// time of `js` go through the ports, where the deadline is.
✘ Test run with 192 tests in 29 suites failed after 154.692 seconds with 19 issues.
release: Tests failed; see /Users/bobuk/Library/Application Support/CM/machine/deploy/r7/dist/tests.log. Nothing was installed or published.
Stage times:
     3s  Check the state of lowkey
     1s  Preflight: lowkey 0.1.6 (8)
     0s  Tests started in the background (log: dist/tests.log)
   273s  Build universal app (arm64 x86_64)
     2s  Check the signed bundle
    29s  Notarize (Apple)
     5s  Staple and check Gatekeeper
     2s  Archive
     1s  Wait for the tests
   316s  total
[cm] exit code 1
[cm] no retry: lasting failure («tests failed»)
```