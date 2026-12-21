# FITR MAX 1.0.1 (473) verification

Built on 472 (`2afe3803`) on `codex/main-critical-repair`. The earlier score reference is 471 (`2c57f192`). These checks use test fixtures. No production workout history was edited.

| Full local run | Passed | Failed |
|---|---:|---:|
| Website with slow upload enabled | 1,394 / 1,394 | 0 |
| iPhone XCTest | 1,585 / 1,585 | 0 |
| iPhone Swift Testing | 10 / 10 | 0 |
| On-screen, three iPhone 17 simulators, iOS 26.5 | 74 / 75 first pass | 1 intermittent |

The three on-screen groups ran 23/23, 26/26 and 25/26. All 75 unique cases passed at least once. `testSessionBriefingShowsMovementKnowledgeAndSessionContext` missed the context section on the third simulator and failed again in isolation there. A screenshot showed the underlying Main Phase screen during the retry. With the same 473 bundle, the test passed independently in 16.946 s and 12.792 s on two other simulators. On the original simulator I ran the baseline (14.950 s, pass) then 473 again (15.155 s, pass). The intermittent cause remains open. I left this unrelated test and screen unchanged.

Both localization policies passed (7/7 tests across the two test files). The production site built. The signed archive passed deep strict signature verification. Its iPhone app, Watch app and widget each report 1.0.1 (473). [FITR MAX on GitHub Pages](https://evoryder8-collab.github.io/APXAppiC/) is the website release URL.

## 1. Forgotten timers and Watch restarts

In `ios/APEXNative/APEX/Core/Engine/HealthImport.swift:702` and `src/lib/wearableWorkoutLinking.ts:259,295`, both implementations filter overlapping starts within 600 seconds by the logged sport. Unknown sports or empty sets still qualify. A different sport may start the match only when the starts differ by less than 60 seconds. The closest eligible start anchors the group. A walk through time-sorted pieces includes qualifying neighbours on both sides with gaps up to 600 seconds.

| Five-day fixture | 472 | 473 iPhone | 473 website |
|---|---:|---:|---:|
| Run after squats, endurance | 50.0 | 56.5 | 56.5 |
| Run after squats, overall | 50.3 | 51.6 | 51.6 |
| Restarted lift, Health | 52.2 | 51.7 | 51.7 |

`testForgottenTimerSelectsSportAndJoinsRestartedPieces` and `testForgottenTimerFiveDayScoresForSeparateRunAndRestartedLift` failed on 472 for the wrong matches and scores. In `tests/build-473-reference.test.ts:51–96` all nine “forgotten timer” cases failed on 472. The three controls passed. The seven direct cases cover the separate run, two choices of sport, restarted and touching recordings, the warm-up and a restart with an earlier piece. The two score cases match the table. Restoring “an abandoned clock cannot turn a simultaneous recording into a second sport” exposed the ±60 s failure on 472. The revised tests pass. At ±60 s the other sport gets separate credit, while −59, −1, 0, 1 and 59 match a closed workout. The afternoon walk still earns 56.5. Normal split controls return 20 and 50 minutes. The largest adjacent jump across 3,601 overlap samples is 0.03333 minutes.

The same 2,400 synthetic pairs were scored across eight fields to one decimal. All 19,200 comparisons agree between 473 iPhone and web. A drop means any lower field. A mixed result counts once in the changed column.

| 473 compared with | Changed pairs | Any drop | Any rise | Overall down | Overall up |
|---|---:|---:|---:|---:|---:|
| 472 | 21 | 9 | 13 | 8 | 11 |
| 471 | 79 | 3 | 77 | 1 | 76 |

No live athlete data was replayed. A same-sport recording over ten minutes from the start and every matched piece remains separate (roughly 0.5 Health over five days per the brief). Two genuine lifts within ten minutes can merge. A chain can extend past the timer. The shared normal-workout allowance is unchanged.

## 2. Skip on the guided player

`ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift:2770–2792,2885–2889` puts Skip beside the counter or alone at the trailing edge. At accessibility sizes it has its own line. The two DEBUG fixtures in `ios/APEXNative/APEX/App/AppSession.swift:1074,1080` select Flying Lunge and Cat-Cow.

Both checks in `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift` failed on the original 472 player and passed on 473. The extended `testSkipSetStaysClearOfTheFormerPauseTarget` at 2296 hit old Done in all four original examples. Plank also required scrolling. `testSkipFromPlanStartsTheBreakWithoutLoggingASet` at 2331 entered through plan, day, Start and warm-up. Skip ended at y721 below the picture's top at y374 on 472. On 473 it sits above the image, opens the break and leaves the logged-set card absent. The single-set Cat-Cow case shows “Skip exercise” without a 1 OF 1 counter. Its top changed from y645.33 to y249.

| 402 pt, default text, 5 exercises × English, German, Portuguese | 472 | 473 |
|---|---:|---:|
| Intersects old Done | 15/15 | 0/15 |
| Intersects old Pause | 0/15 | 0/15 |
| Above artwork | 0/15 | 15/15 |
| Tappable without scrolling | 9/15 | 15/15 |

The full matrix used the same two fixture options on 472, with its original layout. It covered push-up, circuit, Flying Lunge, plank and timed Cat-Cow. Actual Flying Lunge started with 13.67 pt of clearance to bottom Done. The old Reverse Lunge fixture produced 3.67 pt. On 473 Skip spans y249–269.33, with 476.33 pt clearance in all 15 layouts.

On the final views, 135 solo layouts (five exercises in nine languages at AX1, AX3 and AX5) and 20 German room layouts (host and guest at AX3 and AX5) showed zero horizontal overflows and no audio overlap. Skip stayed above the picture. At AX5 all 45 solo and five German host Skip frames extended into the fixed control area before scrolling. In German screenshots only “Satz” was visible on push-up and circuit. Plank hid the whole label and Cat-Cow clipped its second line. One 209 pt scroll exposed all four labels while keeping Done reachable. The automated hit test alone missed this. The no-scroll result applies to default text. No physical-device, live room or mixed-version session was tested.

## 3. Lighter weeks

The plan and progression rule share one reduction per platform. See `ios/APEXNative/APEX/Core/Engine/TrainingPlanEngine.swift:260,563` and `ProgressionEngine.swift:233` in that directory, plus `src/lib/plan.ts:169,407` and `src/lib/progression.ts:173`. With only the deload flag saved, progression uses the smaller prescription. Check rows retain the original count.

| 16 kg, 12 reps, RIR 3 | 472 | 473 iPhone | 473 website |
|---|---:|---:|---:|
| Normal 3 of 3 | 18 | 18 | 18 |
| Normal 2 of 3 | 16 | 16 | 16 |
| Deload, 3-set row, 2 done | 16 | 18 | 18 |
| Deload, 4-set row, 2 done | 16 | 18 | 18 |
| Deload, 4-set row, 1 done | 16 | 16 | 16 |

`testDeloadUsesReducedSetCountOnlyForEligibleRows` failed on 472 on the 3-, 4- and 2-set reductions. Both “lighter week” tests in `tests/build-473-reference.test.ts` failed there on 16 instead of 18 kg. Both normal controls passed. The 16 web reference cases across points 1 and 3 went from 5 passes and 11 failures to 16 passes.

A marked deload on a four-set row can earn the step at two of three prescribed sets. The session does not record an event taper. Historical row edits and duplicated Quick Logs remain outside these checks.

## 4. Watch drinks that move between dates

`ios/APEXNative/APEX/App/AppSession.swift:4127–4143,4430–4487,4913` subtracts the moved amounts from the previous day's stored total and uses the greater of that remainder and the remaining drink ledger. The website stepper in `src/components/DaySheet.tsx:78–86` already writes the requested total. The destructive update came from the phone, so the website code is unchanged.

`testRefiledWatchDrinkPreservesWebsiteWaterOnPreviousDay` failed all four cases on 472. Moving 350 mL from a 1.35 L day left 0 L. On 473 the previous day retained 1.0 L in memory and on the outgoing write, while the new day read 0.35 L. Both directions across midnight and both Health and Watch paths passed after repeated ingestion. `testRefiledWatchDrinkClearsPreviousDayAndAcceptsNextDrink` still passed all four cases without the website addition.

The pre-move discrepancy remains by design for this round. The iPhone read 350 mL from drink events while the website row held 1.35 L. The tests used a captured write and local fixtures, without a production account or a live Watch transfer.

## 5. Reduce Motion in the posture circuit

`ios/APEXNative/APEX/Features/Training/GuidedArtworkView.swift:290,304–335` keeps the step label on the set clock while displaying the original still. The room countdown holds step one. A solo spoken introduction and a break have no step value.

`testReducedMotionStillShowsAndAnnouncesTheCurrentCircuitStep` found no caption or value at 0, 4.99, 5 and 14 seconds on 472. The same test on 473 read the correct names in all four rendered images and verified all four numbered accessibility values. Bird-Dog changed to Wall Slide at 5 seconds. The voice gate kept both silent before the set began. Updated checks in `testRoomLeadInHoldsVideoPlaybackAndAdvancesOnceLeadInEnds` and `testCircuitThumbnailDoesNotAnnounceAnInvisibleStep` failed on 472 for the room countdown and paused set and passed on 473.

For the baseline only, I exposed the original SwiftUI body as a function accepting Reduce Motion because that environment value is read-only. The 472 caption and playback conditions were unchanged. The test renders the same view with that input on both builds. It exercises the speech gate and accessibility value, without listening to physical VoiceOver or toggling the system setting.

## 6. Playback, access, sync and sound controls

### Website player and grant cache

`src/components/workout/GuidedMotion.tsx:35–52,88,104` gives playing clips 1,250 ms to regain synchronization before showing the existing poster. Normal loop seeks cancel the timer. After a stall the caption and video return together when a fresh frame reaches the screen on browsers supporting video frame callbacks. The synchronization check alone allowed a single 0.1 s stale caption sample during a Chrome recovery, so the final version waits for that frame.

`src/lib/coachAccess.ts:284–286,475–487,532–548` uses one elapsed-clock reading for both cache rehydration and validation. Saving samples elapsed time before wall time. Paired reads alone still lost 7 of 4,000 WebKit saves. I observed elapsed time advancing 1 ms while wall time remained at 0 ms. The shared check now allows a 1 ms difference in whole-millisecond readings and uses the later elapsed time to check expiry. A wall time before the previous observation still fails.

I ran all four new behavioral tests on isolated `2afe3803` first. All failed there, then passed in the 62/62 targeted run with the guided preview, hosted browser player and grant suite. The local production build and TypeScript check passed.

- `tests/player-browser.test.ts:96`, “a sustained stall covers the decoded frame until playback catches up”. Chrome hid the Bird-Dog caption but had no poster after 1.4 s on 472. On 473 the poster was absent at 1.2 s, visible at 1.4 and 5.6 s, then gave way to the clip with the visible Wall Slide caption. The existing loop-seek control passed on both builds.
- `tests/entitlement-escape.test.ts:267`, “loading a grant survives a two-millisecond tick during cache validation”. The stored grant returned undefined status on 472 and resolved on 473.
- `tests/entitlement-escape.test.ts:277`, “saving a grant survives a two-millisecond tick during cache validation”. Saving a fresh grant returned false on 472 and true with one stored record on 473.
- `tests/entitlement-escape.test.ts:291`, “a one-millisecond difference between clock ticks cannot extend a saved grant”. A valid save failed at a 1 ms clock discrepancy on 472 and passed on 473. The 473 controls rejected expiry at that same millisecond, a 1 ms rollback behind the last observation and an elapsed clock 2 ms ahead.
- `tests/entitlement-escape.test.ts:309`, “the access cache is owner-scoped and independent from the app-data cache”. Matched the fixed wall time with a fixed elapsed clock after isolated runs failed intermittently. The existing assertions stayed intact. This test passed 28/30 on 472 and 30/30 on 473.

| Real-clock localStorage cycles | Refused saves | Load evictions |
|---|---:|---:|
| Chrome 472 | 0/4,000 | 0/4,000 |
| Chrome 473 | 0/4,000 | 0/4,000 |
| WebKit 472 | 12/4,000 | 7/3,988 |
| WebKit 473 | 0/4,000 | 0/4,000 |

The original version of the owner-scoped test passed 24/30 against the final code under heavy system load. Every failure was its first save, when the elapsed clock advanced while the test’s wall time remained frozen. The matched-clock test isolates owner scope. The three new tests exercise advancing clocks separately.

| Local production builds | Samples | Longest visible wrong step | Wrong caption | Caption hidden | Poster returns |
|---|---:|---:|---:|---:|---:|
| Chrome 472, 50 KiB/s, posture 85 s | 806 | 16.43 s | 0 s | 42.2 s | 0 |
| Chrome 473, 50 KiB/s, posture 85 s | 639 | 0 s | 0 s | 41.4 s | 3 |
| WebKit 472, 50 KiB/s, posture 55 s | 529 | 14.97 s | 0.1 s | 27.6 s | 0 |
| WebKit 473, 50 KiB/s, posture 55 s | 458 | 0 s | 0 s | 38 s | 2 |
| Chrome 473, 20 KiB/s, posture 58 s | 401 | 1.38 s | 0 s | 53.7 s | 1 |
| WebKit 473, 20 KiB/s, posture 58 s | 418 | 0 s | 0 s | 52 s | 1 |

The audit used real MP4 playback with Google Chrome network throttling and Playwright WebKit with throttled range responses. A mutation observer counted even brief poster insertions. There were **zero loop flashes** in each browser on both builds in 28 s of posture playback and 14 s of flying lunges at normal speed. In slow playback, the poster returned only for stalls. At 50 KiB/s the three Chrome returns lasted 25.37, 3.62 and 4.40 s. WebKit’s first return lasted 23.77 s and the second lasted from 44.12 s to the end of the 55 s observation. All five captions appeared in Chrome, four in that WebKit run. WebKit logged a cancelled module import on the forced page reload.

The sampler polled roughly every 100 ms, less often under load, comparing the latest presented frame to the set clock and visible caption with ±0.3 s tolerance near step boundaries. “Longest visible wrong step” is the continuous sampled interval of exposed pictures outside the current step, including consecutive late frames. The single 472 WebKit mismatch occurred at 25.33 s with a 22.88 s frame under Bird-Dog text. At 20 KiB/s on 473, Chrome’s first decoded picture arrived at 5.21 s and the poster returned at 6.49 s. The sample interval included up to one preceding sample. The checks cannot rule out a caption mismatch between samples. Voice was off. No physical Safari device, production backend or real account was used. The Sync issues sheet was found on iOS only.

An additional 85 s WebKit run at 50 KiB/s omitted the forced reload. WebKit presented a stalled frame at 1.14 s and restored the poster at 2.36 s. It resumed video and caption after buffering at about 72.26 s and crossed the 75 s loop without a flash. This separate run had 735 samples, 0 s wrong picture, 0 s wrong caption and no page errors. The change hides stale frames during buffering. It cannot make the media arrive faster. In an extra flying-lunge run at 20 KiB/s only six Chrome frames and one WebKit frame were reported before rest. Each browser restored the poster once during that stall, so this stress test cannot verify lunge loop transitions. WebKit again reported a cancelled module import at forced reload. The normal-speed runs verified lunge loops.

### Rejected background changes and Orbit

`ios/APEXNative/APEX/Core/Persistence/OfflineStore.swift:966–996` compares existing replay keys and the shadow observation outbox key per account. Another refusal of a known background row and operation kind leaves the newest rejected operation. Stored duplicates consolidate on the next refusal for that row. Foreground edits and ambiguous batches remain separate. I kept the queue format and existing 471 `surfacePermanentFailure: false` flags unchanged. An action already marked silent can still appear in Sync issues without an alert.

The following checks are in `ios/APEXNative/APEXTests/SyncRepairTests.swift`.

| Test | 472 | 473 |
|---|---|---|
| `testRepeatedRefusedHealthAndWatchPassesKeepOneIssuePerRow` at 104 | Failed with 14, 27, 40 issues | 7, 9, 11 issues. Six distinct drinks and the latest versions of five recurring rows survive |
| `testRejectedBackgroundRowsPreserveUserEditsDistinctDaysAndAccounts` at 155 | Failed with 5 and 1 across two accounts | 4 and 1, including both explicit edits and handling an older retry |
| `testOrbitRefusalSelectsOnlyNamedParent` at 180 | All 9 passed | All 9 passed. The test previously exercised only 2 names |

These tests inject PostgreSQL 23514 refusals into the real queue drainer and check the files on disk. The Orbit checks use the constraints in `supabase/migrations/006_apex_orbit.sql:151,198–205`. I did not change the mapping, contact a production server or test a paired Watch transfer.

### Sound controls

`ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift:2525,2535` and `TrainTogetherViews.swift:584` add 12 pt of padding at accessibility sizes only. `testPlayerSoundGlyphsFitInsideAccessibilityCircles` measured the outermost dark pixels relative to the round background in solo, host and guest screenshots at AX3 and AX5. All ten baseline controls crossed the boundary by 2.20–5.57 pt. All ten revised controls cleared it by 4.07–9.52 pt. The German AX5 host test passed. This check used English light-background screenshots on a simulator, without physical-device or alternate-contrast inspection.

## Scope and integration

The three helpers owned 3, 2 and 4 files respectively. Their file lists had no common paths. I also edited three files with the Skip helper. I checked the combined files before staging.

| Shared file | Skip changes | Other changes |
|---|---|---|
| `AppSession.swift` | DEBUG examples at 1074 and 1080 | Water handling at 4127, 4468, 4487 and 4913 |
| `TrainingProgramView.swift` | Skip at 2775–2792 | Audio padding at 2525 and 2535 |
| `APEXSmokeUITests.swift` | Old targets at 2296 and plan entry at 2331 | Glyph measurements at 2235 |

I handled both platforms for scoring and progression. Beyond the six findings, I updated the build number in the Xcode project and project.yml and recorded verification and repair notes. No server changes, queue migration, new translated copy, exercise assets, generated project rewrite or unrelated working tree changes were included. The test-only exercise fixtures allow the UI suite to exercise the exact movements. The existing clock test now uses consistent clock inputs to isolate account ownership. Compatibility with an installed build 402 was not directly exercised.
