Тест лимита размера результата падает под нагрузкой

Follow-up of pr3js#01 after its review in main (commit 85be3fadf3b816023c05ca1db9f2457699647c46).

Criteria:
1. Fixed: [medium] Tests/LowkeyCoreTests/ScriptOutputTests.swift:451 — aResultFarAboveTheCapStopsTheWriter asserts elapsed < .seconds(1) twice on 8 MiB debug-build serialization (lines 451 and 456). Even in isolation the two calls take ~1.35 s total (~0.68 s each), and during the filtered parallel swift test run they took 1.049 s and 1.398 s, failing the test. Raising the threshold (e.g. to a few seconds) still proves the writer stopped well before the 10 GB input without flaking under debug parallel load.
2. Fixed: [medium] Tests/LowkeyAppTests/PageJSTests.swift:544 — aCallThatWaitedRunsWithTheTimeThatRemains sleeps for 100 ms after launching a 600 ms script and then asserts control.elapsed >= .milliseconds(750) for a queued 300 ms script (line 544). Whenever Task.sleep plus detached task scheduling exceeds 150 ms under parallel swift test load, (600 - delay) + 300 drops below 750 ms (observed 732 ms). Line 546 (control.at >= controlFirst.at) already verifies queuing; the lower bound on control.elapsed needs more margin for scheduler jitter.
3. Fixed: criterion 2 not met: `swift build` passes. The PR tests and the full `swift test` pass.