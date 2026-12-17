Убрать 30-секундное ожидание в answersWrongSiteOrigin

Tests/LowkeyAppTests/PageJSTests.swift line 219, in answersWrongSiteOrigin(), waits until frameRegistry entries count is at least 3. The page (PageJSTests.html plus one data iframe) registers only 2 entries, because the main frame 0 is not stored in FrameRegistry.entries. The same page loads with entries 2 at lines 322 and 343. Since r232#01 raised the default wait(seconds:) to 30 s, every run of this test blocks for the full 30 s (30.4 s of the 50 s suite). Fix: change the wait at line 219 from 3 to 2 entries. Do not change the default timeout. Criteria: answersWrongSiteOrigin() passes and takes well under 5 s. Narrow test: swift test --filter PageJSTests/answersWrongSiteOrigin

A Finding of the review after main of r232#01.

Severity: low
Place: Tests/LowkeyAppTests/PageJSTests.swift:219

Raising the default timeout of PageJSTests.wait(seconds:) from 5 s to 30 s exposed an impossible wait in answersWrongSiteOrigin(): line 219 waits for frameRegistry.entries.count >= 3, but the loaded HTML only contains 2 subframes (main frame 0 is never stored in FrameRegistry.entries, as verified at lines 322 and 343). Every test run now blocks in answersWrongSiteOrigin() for the full 30 s instead of ~0.3 s (30.4 s out of the 50.0 s total suite runtime). Changing >= 3 to >= 2 avoids the unconditional timeout.