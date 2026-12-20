# FITR MAX 1.0.1 (472) verification

The comparison starts at build 471 (`2c57f192`). The earlier scoring reference is 470 (`bbc434e4`). All accounts, speech responses, room sessions and workout comparisons in these runs were test fixtures. No production workouts or server schema were edited.

## Release checks

| Full local run | Passed | Failed |
|---|---:|---:|
| Website, `FITR_SLOW_UPLOAD=1 npm test` | 1,374 of 1,374 | 0 |
| iPhone unit tests, XCTest and Swift Testing | 1,578 of 1,578 and 10 of 10 | 0 |
| On-screen tests, iPhone 17 simulator | 73 of 73 | 0 |

The production website build passed. The iPhone, Watch and widget in the signed archive all report 1.0.1 (472). The [website deployment target](https://evoryder8-collab.github.io/APXAppiC/) serves the web app.

One owner implemented both platforms for 5 and 11. Before staging, the three helpers' lists contained 7, 8 and 8 paths. All 23 paths were distinct. The two web helpers used one Chrome launcher, written by the sync helper. The iPhone UI helper and I both touched `ios/APEXNative/APEX/App/AppSession.swift`. I verified the DEBUG player fixture at line 936, the offline test controls at 433 and the two hydration paths at 4452 and 4888 in the combined file.

## 1. Refused user changes

[`OfflineStore.swift` line 878](../ios/APEXNative/APEX/Core/Persistence/OfflineStore.swift#L878) now saves the caller's alert flag. The queue schema is unchanged. The DEBUG test setup sent real actions through AppSession and a local queue. Three simulated offline service calls exercised the fallback paths. The replay returned a database check refusal (23514).

| Test in [SyncRepairTests.swift](../ios/APEXNative/APEXTests/SyncRepairTests.swift) | 471 | 472 |
|---|---|---|
| `testRefusedSupplementTickAlerts` | Failed | Passed |
| `testRefusedSupplementUntickAlerts` | Failed | Passed |
| `testRefusedOfflinePresetSaveAlerts` | Failed | Passed |
| `testRefusedOfflinePresetDeleteAlerts` | Failed | Passed |
| `testRefusedSetRemovalAlerts` | Failed | Passed |
| `testRefusedCustomWorkoutArchiveAlerts` | Failed | Passed |
| `testRefusedOfflineEvidenceAlerts` | Failed | Passed |

471 quarantined the refused operations but displayed 0 of 7 alerts. 472 displayed 7 of 7. The existing `testRefusedUserWatchAttachRaisesAlertWhileBackgroundHealthWritesStaySilent` passed for attach, separate and background writes on both versions. See 8 for the water request checks.

## 2. Website Health imports and water saves

[`sync.ts` lines 172–194 and 380–392](../src/lib/sync.ts#L172) and [`AppStore.tsx` lines 639–733](../src/store/AppStore.tsx#L639) share the schema-cache check. Only codes starting in 22, 23 or 42 outside that exception park the batch. A parked batch releases its dates. Before a newer edit can pass, the queued import relinquishes the fields the edit replaces. Requests in flight keep their dates across token refresh.

The [six browser tests](../tests/health-store.test.ts) mounted the store with its actual client and local storage. A controlled clock and local HTTP responses supplied the failures.

| Test | 471 | 472 |
|---|---|---|
| retries a 30 s PGRST002 outage and flushes today’s drink in order | Failed. One attempt by 120 s | Passed. Attempts at 0, 5, 20, 50 s. A 1.50 L import preceded the 1.75 L edit |
| retries PGRST301 and uses the refreshed session | Failed. One attempt | Passed. Second attempt used the refreshed token at 5 s |
| parks a 23514 import without blocking a water edit or replaying over it after reload | Failed. Stuck at 0.25 L | Passed. 0.50 L survived reload while 1,250 kcal and the other day were retained |
| releases a drink already waiting when a permanent refusal arrives | Failed. Stuck at 0.25 L | Passed. 0 L at 3 s and after reconnect |
| keeps one in-flight import across a session refresh so a late write cannot undo a reset | Failed. Old request restored 1.50 L | Passed. One import and the final 0 L persisted |
| uses the main save loop’s schema-cache exception even on 42P01 | Failed. 0.25 L | Passed. 1.50 L by 5 s |

## 3. Room header and large text

[`TrainingProgramView.swift` lines 2490–2584](../ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift#L2490) and [`TrainTogetherViews.swift` line 583](../ios/APEXNative/APEX/Features/Training/TrainTogetherViews.swift#L583) give Exit a separate row at accessibility sizes and let the controls wrap.

- `testGermanRoomHostAtAX5KeepsPlayerAndSoundButtonsOnScreen` failed on 471 and passed on 472. The 402 pt screen had 488.67 pt of content on 471. The full snapshot counted 24 overflowing nodes including nested frames, containers and scroll bars. 472 had zero. Beenden fit on one line. The sound buttons changed from 12 pt of overlap to 12 pt of clearance.
- All 72 additional layouts passed on 472. The matrix covered German, Swiss German, Romanian and English, each as host, guest and solo at default size and AX1 through AX5. There were zero overflows and zero overlapping voice and sound controls. The full matrix was run on 472 only.
- `testWorkoutPlayerTitleAndRepCountGrowFromXXXLThroughAX5` passed on both versions. It checks rendered title and count sizes. The additional 472 screenshot checks for the active card are under 9.

## 4. Skip set

[`TrainingProgramView.swift` lines 2869–2885](../ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift#L2869) moves Skip to the trailing edge. `testSkipSetStaysClearOfTheFormerPauseTarget` failed on 471 and passed on 472. On a 402 pt screen the 61 pt target moved from x 40–101 to 301–362. Intersections with the old Pause rectangle fell from 2/3 to 0/3 across the circuit, push-up and reverse lunge. On 471 the push-up already missed the rectangle vertically but failed the trailing-edge check.

## 5. Workout credit on both platforms

| Platform | Forgotten timer | Shared allowance |
|---|---|---|
| iPhone | [HealthImport.swift 701–711](../ios/APEXNative/APEX/Core/Engine/HealthImport.swift#L701) | [712–735](../ios/APEXNative/APEX/Core/Engine/HealthImport.swift#L712) |
| Website | [wearableWorkoutLinking.ts 283–304](../src/lib/wearableWorkoutLinking.ts#L283) | [305–325](../src/lib/wearableWorkoutLinking.ts#L305) |

For a clock open over six hours, at most one overlapping recording replaces it. I chose the closest start within ten minutes, including the boundary. Ties use the earlier start and then the ID. A normal workout shares one allowance across same-sport recording intervals that overlap it. Overlapping minutes count once and gaps add nothing. This rule also applies to past scores.

| Measurement | 471 | iPhone 472 | Web 472 |
|---|---:|---:|---:|
| 08:00–20:00 open timer without sets, 15:00–16:00 walk, Endurance | 50 | 56.5 | 56.5 |
| 08:00–09:00 lift, 07:45–09:15 Watch, credited minutes | 20 | 20 | 20 |
| Same Watch recording split at 08:30 with a one-minute gap | 10 | 20 | 20 |
| 07:30–08:10 and 08:50–09:30, credited minutes | 40 | 50 | 50 |
| Run with 19 / 20 minutes shared, Endurance | 55.2 / 55.1 | 55.2 / 55.1 | 55.2 / 55.1 |
| Run with 1,199 / 1,200 seconds shared, Endurance | 55.1 / 55.1 | 55.1 / 55.1 | 55.1 / 55.1 |
| 232-minute run with 31 minutes shared, Endurance | 56.5 | 56.5 | 56.5 |
| Largest adjacent change across 3,601 one-second overlap samples, minutes | 0.0333 | 0.0333 | 0.0333 |

| Test | 471 | 472 |
|---|---|---|
| `testRestartedWatchSharesOneAllowanceAndStaleTimerTakesOnlyNearestStart` | Failed | Passed |
| restarted Watch shares one allowance and a stale timer takes only the nearest start | Failed | Passed |
| `testLinkedRecordingsHaveNoOneThirdOverlapCliffAndTreatUnloggedStaleTimersAsOneWorkout` with the afternoon walk | Failed | Passed |
| linked recordings credit unshared minutes without a one-third cliff and treat unlogged stale timers as one workout, with the afternoon walk | Failed | Passed |
| `testNormalWorkoutCreditChangesSmoothlyAtEverySecondOfOverlap` and normal workout credit changes smoothly at every second of overlap | Passed | Passed |

The existing abandoned-clock boundary checks now exercise ±600 and ±601 seconds alongside the former ±60 boundary. The Swift checks are in [WorkoutInsightsTests.swift](../ios/APEXNative/APEXTests/WorkoutInsightsTests.swift#L1013) and the web checks are in [wearable-workout-linking.test.ts](../tests/wearable-workout-linking.test.ts#L203).

### Historical impact

I matched the 2,400 synthetic pairs by name and scenario, replayed the archived 470 and 471 web engines against their respective recorded iPhone scores, and ran the same inputs on the 472 simulator and website. All 2,400 matched on each version. Each pair compared eight values at one decimal place for 8 November 2026 with the rules starting 1 November. The eight were Overall, Health, Joint, Flexibility, Endurance, Strength, Upper Strength and Lower Strength.

| Comparison | Pairs changed | Pairs identical | Largest absolute change in any score | Largest absolute Overall change |
|---|---:|---:|---:|---:|
| 472 vs 471 | 98 | 2,302 | 6.5 | 1.4 |
| 472 vs 470 | 289 | 2,111 | 6.5 | 1.4 |
| 472 iPhone vs 472 website | 0 | 2,400 | 0 | 0 |

Individual scores moved in both directions, from −6.5 to +6.5. Overall changed for 94 pairs against 471 and 283 pairs against 470, ranging from −1.3 to +1.4. These counts describe the test set. They do not estimate how many users will see a difference.

## 6. Spoken introductions in the website player

[`audio.ts` line 61](../src/lib/audio.ts#L61) gives each introduction a unique identity and a bounded timer. [`Player.tsx` lines 348–400](../src/pages/Player.tsx#L348) check the current set and cancel stale introductions on replacement, mute or unmount.

The original harness source was unavailable. The [21 documented scenarios](../tests/player-browser.test.ts#L97) were rebuilt using the real React app, local seed data, a controlled browser clock and simulated speech events. All 21 ran inside `npm test` without a new dependency. Totals were 15/21 on 470, 13/21 on 471 and 21/21 on 472. The four layout and video cases in section 10 ran in the same fixture. The parent test also checks browser errors.

| Real player case | 470 | 471 | 472 |
|---|---|---|---|
| late first end cannot freeze a silent second set | Pass | Fail | Pass |
| a new visit to set 1 ignores the original end | Fail | Fail | Pass |
| late first error cannot freeze a silent second set | Pass | Fail | Pass |
| a new visit to set 1 ignores the original error | Fail | Fail | Pass |
| the clip holds its first frame until a current error releases it once | Fail | Pass | Pass |
| synchronous cancellation during navigation starts only the new set | Pass | Pass | Pass |
| an obsolete timer forced after three jumps cannot release a new visit | Fail | Fail | Pass |
| an end after the fallback cannot restart counting | Pass | Pass | Pass |
| set 2 starts by its own deadline even if its end arrives later | Pass | Fail | Pass |
| no hold after synchronous speech completion | Pass | Pass | Pass |
| no hold after speech startup failure | Pass | Pass | Pass |
| no hold after an unavailable speech API | Pass | Pass | Pass |
| muting releases the clock and a delayed error cannot reset it | Fail | Fail | Pass |
| pausing through the deadline waits for resume | Pass | Pass | Pass |
| unmount during an intro leaves no running draft | Pass | Pass | Pass |
| a timed hold uses only time after the intro | Pass | Pass | Pass |
| alternating lunges count both sides after a stale error | Pass | Fail | Pass |
| manual completion during the intro starts rest immediately | Pass | Pass | Pass |
| switching leg order at the same index preserves the deadline | Fail | Pass | Pass |
| long announcements retain the nine-second cap | Pass | Pass | Pass |
| a late callback while hidden waits for an explicit resume | Pass | Pass | Pass |

With the first jump at 100 ms and a stale callback at 150 ms, 471 recorded no reps by 9.9 s. On 472 the clock was still held at 2.8 s, then both reps of set 2 were recorded and rest was running by 9.9 s. Removing the mute cancellation and index check in a temporary copy made the mute and manual completion checks fail.

In the production page with speech callbacks controlled on the prototype, Chrome and WebKit stayed at zero for 15 seconds on 471. Both showed movement at 4.6 seconds on 472 and exceeded 0.3 work seconds at the 5.1 second sample. Before release, the clock and clip remained at zero. The leg toggle released at 2.5 s in Chrome and 2.6 s in WebKit on both versions.

The four [gate tests](../tests/player-runtime.test.ts#L88) passed on 472. They cannot run on 471 because the gate function did not exist. The real player runs above provide the before-and-after evidence.

- a cancelled intro cannot remove the fallback for a silent next set
- jumping A to B to A holds for the new A even if the first A finishes
- cancellation invalidates callbacks and current errors release exactly once
- synchronous completion and failed speech startup never leave a hold

## 7. Slow photo uploads

[`boundedRead.ts` lines 51–86](../src/lib/boundedRead.ts#L51) resets the 40-second idle timer during upload. When the browser reports the last byte, I used a single 120-second response deadline. Response bytes cannot extend it. Both [browser tests](../tests/photo-upload.test.ts#L81) failed on 471 and passed on 472.

| Test | 471 | 472 |
|---|---|---|
| keeps a buffered photo alive while a slow receiver is still reading | Aborted at 40.110 s with 475,084 of 512,000 bytes read | HTTP 200 at 50.023 s with 512,000 bytes |
| aborts a request with no upload progress and bounds the final answer | No-byte guard fired at 404 ms. Continuous trickle still pending at 3,003 ms | No-byte guard fired at 404 ms. Trickle ended at 1,287 ms |

The first case used a local receiver at 10 KiB/s and the production timeout. The second used a scaled 200 ms timeout. A separate multipart upload through the real client included 512,281 bytes with form fields. Chrome and WebKit stopped near 40 seconds on 471. Both returned HTTP 200 and all bytes on 472 in 50.092 and 50.056 seconds respectively.

## 8. Old Watch hydration dates

[`AppSession.swift` lines 4388–4468](../ios/APEXNative/APEX/App/AppSession.swift#L4388) and [4888–4898](../ios/APEXNative/APEX/App/AppSession.swift#L4888) recalculate both dates after a move. [`testRefiledWatchDrinkClearsPreviousDayAndAcceptsNextDrink`](../ios/APEXNative/APEXTests/HydrationDayTests.swift#L462) failed on 471 and passed on 472. It tested both Health imports and Watch Connectivity, with original dates in Los Angeles and Bangkok and a Zurich account.

| Check in all four cases | 471 | 472 |
|---|---:|---:|
| Old day after applying the move twice | 350 mL | 0 mL |
| Zurich day after the move | 350 mL | 350 mL |
| Original day after a new 250 mL drink | 350 mL | 250 mL |

On 472 the two event IDs survived and the queue delivered both date totals for the original account with alerts disabled. Those checks replace the two assertions about the spelling of the mirror call.

## 9. Artwork outside the active set

Only [the active set](../ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift#L2817) requests the 108 pt limit from [GuidedArtworkView.swift](../ios/APEXNative/APEX/Features/Training/GuidedArtworkView.swift#L281). `testGuidedPreviewAndBreakPhotosKeepTheirFramesAtAccessibilitySizes` failed on 471 and passed on 472. Comparing hosted renderings at AX1–AX5 with the archived 470 renderer gave 0/20 matches on 471 and 20/20 on 472.

| Visible image bounds at 1× | 471 | 472 |
|---|---:|---:|
| Room lobby | 154 × 96 | 286 × 178 |
| Circuit day sheet | 154 × 96 | 222 × 138 |
| Push-up, bundled motion frame zero | 170 × 94 | 318 × 176 |
| Water break | 34 × 92 | 40 × 106 |

The push-up used a different image from the example in the brief. `testActiveSetStillsStayCappedAtAX5`, `testPostureCircuitStep5CaptionRendersWithoutTruncationAcrossLanguagesAtAX5` and `testPostureCircuitKeepsCaptionAndDoneVisibleAtLargestTextSize` passed before and after. The caption test used a 334 pt card across nine languages. The on-screen test read “1/5 • Bird-Dog” from the screenshot and measured 156 pt for artwork plus caption. Done was tappable before and after scrolling.

## 10. Playback, controls, accessibility and sync grouping

| Test | 471 | 472 |
|---|---|---|
| the log card offers the same session recovery dialog | Failed, 0 buttons | Passed, 1 button opened the dialog |
| a loop seek hides the caption without covering the decoded clip | Failed | Passed |
| side plank keeps both controls in view at 320×568 in en | Failed, 30% visible | Passed, 100% visible |
| side plank keeps both controls in view at 320×568 in ro | Failed, 30% visible | Passed, 100% visible |
| `testCircuitBreakOnlyAnnouncesTheFinishedSet` | Failed | Passed |
| `testCircuitThumbnailDoesNotAnnounceAnInvisibleStep` | Failed | Passed |
| `testRoomLeadInHoldsVideoPlaybackAndAdvancesOnceLeadInEnds`, revised Reduce Motion check | Failed | Passed |
| `testOrbitRefusalSelectsOnlyNamedParent` | Both named constraints failed | Both passed |

- [GuidedMotion.tsx line 71](../src/components/workout/GuidedMotion.tsx#L71) keeps the poster off after the first decoded frame. During 28 s of posture playback, Chrome and WebKit went from 1 and 2 flashes to 0 and 0. During 14 s of lunges, they went from 4 and 6 to 0 and 0.
- At 50 KiB/s, the sampled wrong-caption time was 0 seconds on both builds in both engines, with ±0.3 s tolerance at chapter boundaries. Captions can disappear during buffering and seeking. Across 85 s in Chrome, hidden time was 37.0 s on 471 and 46.5 s on 472. Across 55 s in WebKit, it was 27.2 s and 27.8 s.
- [Player.tsx lines 1192](../src/pages/Player.tsx#L1192) and [1695](../src/pages/Player.tsx#L1695) keep the controls together and restore the log-card action. Chrome went from 88/90 to 90/90 layouts, with zero overlap on 472. WebKit also passed the two 320 × 568 checks.
- [GuidedArtworkView.swift line 289](../ios/APEXNative/APEX/Features/Training/GuidedArtworkView.swift#L289) removed the extra “1/5 · Bird-Dog” accessibility value when only the thumbnail showed. Visible lead-in and paused frames retained the step.
- [OfflineStore.swift line 634](../ios/APEXNative/APEX/Core/Persistence/OfflineStore.swift#L634) matches Orbit constraints to parent columns. The tests exercised `orbit_session_completion_run_fk` and `orbit_run_session_owner_fk`. The two unrelated-parent cases in `testForeignKeyGroupingLinksOnlyTheNamedMissingParentWithoutJoiningUnrelatedWork` still passed. Other mapped Orbit constraints were checked against the schema but were not individually replayed.
- I retained the legacy alert default. An unflagged Health operation carried over from 470 can still raise one alert if refused. No new test was added for this unchanged behavior.

## 11. Load recommendations

The same owner changed [ProgressionEngine.swift lines 227–249 and 260](../ios/APEXNative/APEX/Core/Engine/ProgressionEngine.swift#L227) and [progression.ts lines 167–176 and 187](../src/lib/progression.ts#L167). The planned set count comes from the owned exercise linked to the log. If that row is gone, the lookup tries the session’s day, Light/Full variant and movement. The final fallback is the exercise being evaluated. A receipt does not carry an immutable copy of every historical prescription. A deleted or changed plan can therefore limit reconstruction.

The check counts distinct set numbers from 1 through the prescription for each session and exercise. A duplicate number and an extra set beyond the plan cannot fill a missing slot. The rep and RIR conditions remain in effect. Existing positive tests now complete their declared prescriptions.

All five cases used a 20 kg load, three planned sets, an 8–12 range, RIR 2 and a 2.5 kg increment.

### iPhone results

| Sets | 471 | 472 | Recommendation on 472 |
|---|---:|---:|---|
| 12, 12, 12 | 22.5 kg | 22.5 kg | Heavier |
| 12, 12, skipped | 22.5 kg | 20 kg | Repeat |
| 12, 12, unstarted | 22.5 kg | 20 kg | Repeat |
| 12, unstarted, unstarted | 22.5 kg | 20 kg | Repeat |
| 12, 12, 9 | 20 kg | 20 kg | Repeat |

### Website results

| Sets | 471 | 472 | Recommendation on 472 |
|---|---:|---:|---|
| 12, 12, 12 | 22.5 kg | 22.5 kg | Heavier |
| 12, 12, skipped | 22.5 kg | 20 kg | Repeat |
| 12, 12, unstarted | 22.5 kg | 20 kg | Repeat |
| 12, unstarted, unstarted | 22.5 kg | 20 kg | Repeat |
| 12, 12, 9 | 20 kg | 20 kg | Repeat |

| Test | 471 | 472 |
|---|---|---|
| [`testIncrementRequiresEveryPrescribedSetInItsOwnSession`](../ios/APEXNative/APEXTests/ProgressionEngineTests.swift#L88) | Failed skipped, missing one, missing two, duplicate and extra. Passed complete and short | All 7 passed |
| [progression requires every prescribed set in its session](../tests/strength-progress.test.ts#L52), seven named scenarios | Same 5 failures and 2 passes | All 7 passed |
| `testLightSessionUsesItsOwnShorterPrescription` and a Light session uses its own shorter prescription | 1 of 2 sets incorrectly earned 22.5 kg. 2 of 2 correctly earned 22.5 kg | Both platforms recommended 20 kg for 1 of 2 and 22.5 kg for 2 of 2 |

## Test conditions and limits

The iPhone tests used simulators, local room fixtures and accessibility values. They did not exercise live room participants, spoken VoiceOver output or physical Safari with a real voice. Website saves used local servers, including the multipart upload. The web store runs did not cover multi-tab races or exhausted storage.

The first full web run reported two failures outside the scenario assertions. The fixture connected to a Vite client WebSocket without a listener. It now uses Vite’s own local server and still asserts zero page errors. Separately, one access test also failed in 2 of 5 isolated runs on 471. Its wall clock stayed frozen while real elapsed time advanced. Two affected fixtures now sample both clocks at the same instant. All 28 access tests passed in each of 5 repeats. Production access rules are unchanged.
