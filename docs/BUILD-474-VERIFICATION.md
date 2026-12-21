# FITR MAX 1.0.1 (474) verification

Base build 473, commit `fbe97dbd`. The shipping changes are limited to the guided player on iPhone and the website. The room voice switch is a DEBUG fixture. The release website built successfully. The archive passed deep strict signature verification, and the iPhone, Watch and widget each report 1.0.1 (474). No scoring, server, translation or exercise-asset changes.

## Runs

| Suite | First pass | Final verification |
|---|---:|---:|
| Website, full `FITR_SLOW_UPLOAD=1 npm test` | 1,396/1,396 | 1,396/1,396 |
| iPhone XCTest | 1,585/1,585 | 1,585/1,585 |
| iPhone Swift Testing | 10/10 | 10/10 |
| Targeted iPhone UI tests, distinct methods | 6/9 | 9/9 |
| Targeted iPhone UI executions, including ten briefings | 13/18 | 18/18 |

The counts above are local. The first pass counts each initial 474 run, including failures during development. The final column uses the same unit and web suite runs and fresh on-screen runs. UI counts cover the selected player and briefing tests on three iOS 26.5 simulators. The deliberately failing 473 reproductions, the separate score probe and the standalone browser trials below are outside these counts.

The first Pages workflow passed 1,394/1,396. The five-second assertion and its parent failed. That check assumed the set started on the first browser tick. The revised test waits for the first step, reads the actual running set clock and verifies Bird-Dog at 4,900 ms and Wall Slide at 5,000 ms. The hosted test file passed 29/29 with the additional assertions. No shipping code changed in this follow-up.

## 1. Active set on iPhone

`TrainingProgramView.swift:2103,2501–2509,2773–2805` places the name between the set counter and Skip for accessibility text. Smaller gaps during active sets leave room for the first title line at AX5. The default layout still puts Skip on the counter row. The table covers a push-up, circuit, reverse lunge and Flying Lunge in English and German. Default also covers plank and both Cat-Cow fixtures in those languages, plus all seven in Portuguese.

| 402 pt screen | Build 473 | Build 474 |
|---|---|---|
| Default | Audit measured 21/21 at y249–269 | 21/21 at y249–269.33 |
| AX1 | Audit reports 8/8 immediate | 8/8 immediate |
| AX3 | Audit reports 8/8 immediate | 6/8 immediate. Both circuits need one scroll |
| AX5 | 8/8 clipped, 0/8 with the title visible | 0/8 clipped, 8/8 show the counter and full first line. Skip starts offscreen in 8/8 and is readable and tappable after one scroll in 8/8 |

At AX5 the scroll area ends at y609.33 and Done begins at y617.33. On 473 a 50 pt fragment of Skip was visible even though the accessibility API reported both buttons tappable. At 474 the name begins at y515.33, leaving 94 pt for a 90 pt line. Screenshots showed “Zirkel für” above “Fertig” and the whole two-line Skip label after one drag. Done stayed tappable before and after. The first 474 AX3 run caught 2.67 pt of clipping on four lunges. The final pass moved those labels up 20 pt.

The [frame tables](#frame-tables) include all 45 final layouts and the eight AX5 reproductions on 473.

## 2. Circuit steps with Reduce Motion

`src/components/workout/GuidedMotion.tsx:124–133` shares the existing localized caption between the still and the video. The reduced-motion path mounts no video. Fifty 100 ms ticks add up to 4.999999999999998 seconds, which delayed the transition by one tick in the first trial. Rounding only the reduced-motion clock to milliseconds put the boundary at 5.000 s in the hosted test.

With Reduce Motion on, the final page showed **1/5 · Bird-Dog** at 0.1 s and **2/5 · Wall Slide** below the still at exactly 5 s. Neither the push-up nor the flying lunge gained a step caption. At 7.60 s in Chrome and 7.59 s in WebKit, 473 showed a still with no caption, while 474 showed the still with Wall Slide. Both runs had zero video elements.

## 3. Pausing a stalled video

`src/components/workout/GuidedMotion.tsx:45` keeps the poster until the clip is synchronized, including when paused. In the hosted test, after 1.1 s paused during a forced seek, 473 had no poster. On 474 the poster remained visible with the clip and caption hidden. Completing the seek exposed Wall Slide and its caption, still paused at 5.6 s.

| Browser at 50 KiB/s | Wrong picture on pause, 473 → 474 | Exposed video samples during paused seek, 473 → 474 | First correct 474 frame and caption |
|---|---:|---:|---|
| Chrome | 1.79 s → 0 s | 70/70 → 0/71 | 11.46 s frame, 11.50 s target, Band Pull-Apart |
| WebKit | 1.16 s → 0 s | 22/22 → 0/22 | 11.54 s frame, 11.55 s target, Band Pull-Apart |

The hosted Chrome player file went from 26/28 passing subtests on 473 to 27/28 on the first trial to 28/28 on the final code, or 29/29 counting the parent test. Existing controls “a sustained stall covers the decoded frame until playback catches up” and “a loop seek hides the caption without covering the decoded clip” passed throughout. In 28 s of normal playback crossing the 25 s loop, both browsers on both builds showed zero poster flashes and zero sampled wrong captions.

Local production builds used real decoded video, Chrome network throttling and throttled WebKit range responses. Pause samples were about 50 ms apart and normal playback samples about 100 ms apart. A DOM observer counted even briefer poster insertions. No page errors were reported. These runs cannot exclude unsampled frame changes. Physical Safari hardware and spoken audio were not checked.

## 4. Regression tests and score comparison

| Test | Observed result |
|---|---|
| `testSkipSetStaysClearOfTheFormerPauseTarget` | Seven English fixtures became 21 across English, German and Portuguese. No intersections with the old Pause or Done targets. |
| `testSkipAtLargestTextSizeKeepsTheExerciseAboveDone` | Failed on the original 473 UI in all eight layouts. All eight passed on 474. |
| `testSkipIsReachableAtFirstAndThirdAccessibilitySteps` | 12/16 initially met the full-label check, 16/16 after the gap adjustment, including the two one-scroll cases. |
| `testPlayerSoundGlyphsFitInsideAccessibilityCircles` | The first attempt tried to change the local host through a room with no server. The DEBUG fixture now supplies the voice-on state directly. All 12 margins met the new 3 pt minimum, up from 1 pt. Smallest measured was 4.07 pt. Voice-on margins measured 9.52 pt at AX3 and 8.78 pt at AX5. |
| `testForgottenTimerFiveDayScoresForSeparateRunAndRestartedLift` | Compared the entire dated snapshot, including core strength, for the 430-minute timer and the 65-minute close. Equal, with Health 51.7. The separate run retained 56.5 endurance and 51.6 overall. |
| `testSessionBriefingShowsMovementKnowledgeAndSessionContext` | Waiting for hittability and using the settled tap alone passed 8/10. Attempts 2 and 9 missed context. The test now clears the bottom area if needed and waits for the sheet content before scrolling. 10/10 consecutive passes, one invocation, 139.28 s. |
| `testPostureCircuitKeepsCaptionAndDoneVisibleAtLargestTextSize` | First OCR read “2/5 • Wall Slide” instead of the first step. The unchanged check read “1/5 • Bird-Dog” on the final run. |
| German host at AX5, Skip from the plan, and title and rep growth | All three passed on the first run. |

Both engines replayed the same 2,400 synthetic inputs. For each platform, the comparison used its own saved 473 results for overall, health, joint, flexibility, endurance, strength, upper strength and lower strength. The check required the same scenario identifiers, the same fields and exact numeric equality.

| Comparison | Changed pairs | Changed field values |
|---|---:|---:|
| iPhone 474 vs 473 | 0/2,400 | 0/19,200 |
| Website 474 vs 473 | 0/2,400 | 0/19,200 |
| iPhone vs website on 474 | 0/2,400 | 0/19,200 |

## Remaining observations

- Moving a drink off a day with website water can still leave 1.00 L instead of 1.25 L in the reported late-import case. The noon cutoff and website stepper were out of scope.
- The default counter remains left aligned by request.
- At AX3 the circuit needs a scroll in both languages. The full name precedes Skip.
- The briefing check passed ten consecutive times. The cause of the earlier intermittent misses was not isolated.
- The existing OCR test depends on pausing within the first five seconds.
- The signed build emitted existing Swift concurrency warnings. The website build warned about chunks over 500 kB.
- This run covered targeted simulator views and local browser playback. No physical-device UI run or live room was included.

## Frame tables

Screen coordinates in points, given as **x, y, width, height** and rounded to two decimals. Done remains pinned. An empty last column on 474 means no scroll was needed. Single Cat-Cow has no counter.

### 474

| Size | Language | Exercise | Counter | Name | Skip | Done | Skip after one scroll |
|---|---|---|---|---|---|---|---|
| Default | EN | Push-up | 40, 252, 94.33, 14.33 | 128.67, 286.33, 144.67, 38.33 | 301, 249, 61, 20.33 | 100.33, 745.67, 283.67, 34.33 | — |
| Default | EN | Circuit | 40, 252, 94.33, 14.33 | 106.83, 286.33, 188.33, 76.67 | 301, 249, 61, 20.33 | 100.33, 745.67, 283.67, 34.33 | — |
| Default | EN | Reverse lunge | 40, 252, 94.33, 14.33 | 90.83, 286.33, 220.33, 38.33 | 301, 249, 61, 20.33 | 100.33, 745.67, 283.67, 34.33 | — |
| Default | EN | Flying lunge | 40, 252, 94.33, 14.33 | 106.17, 286.33, 189.67, 38.33 | 301, 249, 61, 20.33 | 100.33, 745.67, 283.67, 34.33 | — |
| Default | EN | Plank | 40, 252, 103.67, 14.33 | 159.67, 286.33, 82.67, 38.33 | 291.67, 249, 70.33, 20.33 | 100.33, 745.67, 283.67, 34.33 | — |
| Default | EN | Cat-Cow timed | 40, 252, 141.33, 14.33 | 133.67, 286.33, 134.67, 38.33 | 262, 249, 100, 20.33 | 100.33, 745.67, 283.67, 34.33 | — |
| Default | EN | Cat-Cow single | — | 133.67, 286.33, 134.67, 38.33 | 262, 249, 100, 20.33 | 100.33, 745.67, 283.67, 34.33 | — |
| Default | DE | Push-up | 40, 252, 113.33, 14.33 | 128.67, 286.33, 144.67, 38.33 | 222.67, 249, 139.33, 20.33 | 128.67, 745.67, 255.33, 34.33 | — |
| Default | DE | Circuit | 40, 252, 113.33, 14.33 | 40, 286.33, 322, 76.67 | 222.67, 249, 139.33, 20.33 | 128.67, 745.67, 255.33, 34.33 | — |
| Default | DE | Reverse lunge | 40, 252, 113.33, 14.33 | 90.83, 286.33, 220.33, 38.33 | 222.67, 249, 139.33, 20.33 | 128.67, 745.67, 255.33, 34.33 | — |
| Default | DE | Flying lunge | 40, 252, 113.33, 14.33 | 106.17, 286.33, 189.67, 38.33 | 222.67, 249, 139.33, 20.33 | 128.67, 745.67, 255.33, 34.33 | — |
| Default | DE | Plank | 40, 252, 132, 14.33 | 92.67, 286.33, 216.67, 38.33 | 209.67, 249, 152.33, 20.33 | 128.67, 745.67, 255.33, 34.33 | — |
| Default | DE | Cat-Cow timed | 40, 252, 122.67, 14.33 | 121.5, 286.33, 159, 38.33 | 205.33, 249, 156.67, 20.33 | 128.67, 745.67, 255.33, 34.33 | — |
| Default | DE | Cat-Cow single | — | 121.5, 286.33, 159, 38.33 | 205.33, 249, 156.67, 20.33 | 128.67, 745.67, 255.33, 34.33 | — |
| Default | PT | Push-up | 40, 252, 113.33, 14.33 | 128.67, 286.33, 144.67, 38.33 | 276.67, 249, 85.33, 20.33 | 106, 745.67, 278, 34.33 | — |
| Default | PT | Circuit | 40, 252, 113.33, 14.33 | 41.17, 286.33, 319.67, 76.67 | 276.67, 249, 85.33, 20.33 | 106, 745.67, 278, 34.33 | — |
| Default | PT | Reverse lunge | 40, 252, 113.33, 14.33 | 85.33, 286.33, 231.33, 38.33 | 276.67, 249, 85.33, 20.33 | 106, 745.67, 278, 34.33 | — |
| Default | PT | Flying lunge | 40, 252, 113.33, 14.33 | 106.17, 286.33, 189.67, 38.33 | 276.67, 249, 85.33, 20.33 | 106, 745.67, 278, 34.33 | — |
| Default | PT | Plank | 40, 252, 122.67, 14.33 | 139.33, 286.33, 123.33, 38.33 | 259.67, 249, 102.33, 20.33 | 106, 745.67, 278, 34.33 | — |
| Default | PT | Cat-Cow timed | 40, 252, 151, 14.33 | 122.83, 286.33, 156.33, 38.33 | 246, 249, 116, 20.33 | 106, 745.67, 278, 34.33 | — |
| Default | PT | Cat-Cow single | — | 122.83, 286.33, 156.33, 38.33 | 246, 249, 116, 20.33 | 106, 745.67, 278, 34.33 | — |
| AX5 | EN | Circuit | 111, 461.33, 257, 46 | 34, 515.33, 334, 270 | 189.67, 793.33, 178.33, 63.33 | 18, 617.33, 366, 77.33 | 189.67, 273, 178.33, 63.33 |
| AX5 | EN | Push-up | 111, 461.33, 257, 46 | 34.33, 515.33, 333.33, 90 | 189.67, 613.33, 178.33, 63.33 | 18, 617.33, 366, 77.33 | 189.67, 93, 178.33, 63.33 |
| AX5 | EN | Reverse lunge | 111.33, 461.33, 257, 46 | 54.67, 515.33, 293, 180 | 190, 703.33, 178.33, 63.33 | 18, 617.33, 366.33, 77.33 | 190, 183, 178.33, 63.33 |
| AX5 | EN | Flying lunge | 111, 461.33, 257, 46 | 88.17, 515.33, 225.67, 180 | 189.67, 703.33, 178.33, 63.33 | 18, 617.33, 366, 77.33 | 189.67, 183, 178.33, 63.33 |
| AX5 | DE | Circuit | 59.33, 461.33, 308.67, 46 | 34.67, 515.33, 332.67, 449.67 | 70.33, 973, 297.67, 125.33 | 18, 617.33, 366, 77.33 | 70.33, 452.67, 297.67, 125.33 |
| AX5 | DE | Push-up | 59.33, 461.33, 308.67, 46 | 34.33, 515.33, 333.33, 90 | 70.33, 613.33, 297.67, 125.33 | 18, 617.33, 366, 77.33 | 70.33, 93, 297.67, 125.33 |
| AX5 | DE | Reverse lunge | 59.33, 461.33, 308.67, 46 | 54.5, 515.33, 293, 180 | 70.33, 703.33, 297.67, 125.33 | 18, 617.33, 366, 77.33 | 70.67, 183, 297.67, 125.33 |
| AX5 | DE | Flying lunge | 59.33, 461.33, 308.67, 46 | 88.17, 515.33, 225.67, 180 | 70.33, 703.33, 297.67, 125.33 | 18, 617.33, 366, 77.33 | 70.33, 183, 297.67, 125.33 |
| AX1 | EN | Circuit | 222, 335, 146, 24.33 | 64, 367.33, 274, 112.33 | 272, 487.67, 96, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX1 | EN | Push-up | 222, 335, 146, 24.33 | 95.67, 367.33, 210.67, 56.33 | 272, 431.67, 96, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX1 | EN | Reverse lunge | 222, 335, 146, 24.33 | 40.67, 367.33, 320.67, 56.33 | 272, 431.67, 96, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX1 | EN | Flying lunge | 222, 335, 146, 24.33 | 63, 367.33, 276, 56.33 | 272, 431.67, 96, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX1 | DE | Circuit | 193, 335, 175, 24.33 | 57.33, 367.33, 287.33, 168.33 | 148, 543.67, 220, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX1 | DE | Push-up | 193, 335, 175, 24.33 | 95.67, 367.33, 210.67, 56.33 | 148, 431.67, 220, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX1 | DE | Reverse lunge | 193, 335, 175, 24.33 | 40.67, 367.33, 320.67, 56.33 | 148, 431.67, 220, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX1 | DE | Flying lunge | 193, 335, 175, 24.33 | 63, 367.33, 276, 56.33 | 148, 431.67, 220, 33.67 | 18, 676.67, 366, 47.67 | — |
| AX3 | EN | Circuit | 166.67, 381.67, 201.33, 35.33 | 34, 425, 334, 212.67 | 232, 645.67, 136, 48 | 18, 648, 366, 62 | 232, 99, 136, 48 |
| AX3 | EN | Push-up | 166.67, 381.67, 201.33, 35.33 | 68.83, 425, 264.33, 71 | 232, 504, 136, 48 | 18, 648, 366, 62 | — |
| AX3 | EN | Reverse lunge | 166.67, 381.67, 201.33, 35.33 | 84.83, 425, 232.33, 141.67 | 232, 574.67, 136, 48 | 18, 648, 366, 62 | — |
| AX3 | EN | Flying lunge | 166.67, 381.67, 201.33, 35.33 | 111.5, 425, 179, 141.67 | 232, 574.67, 136, 48 | 18, 648, 366, 62 | — |
| AX3 | DE | Circuit | 126.33, 381.67, 241.67, 35.33 | 34, 425, 334, 283.33 | 57, 716.33, 311, 48 | 18, 648, 366, 62 | 57, 169.67, 311, 48 |
| AX3 | DE | Push-up | 126.33, 381.67, 241.67, 35.33 | 68.83, 425, 264.33, 71 | 57, 504, 311, 48 | 18, 648, 366, 62 | — |
| AX3 | DE | Reverse lunge | 126.33, 381.67, 241.67, 35.33 | 84.83, 425, 232.33, 141.67 | 57, 574.67, 311, 48 | 18, 648, 366, 62 | — |
| AX3 | DE | Flying lunge | 126.33, 381.67, 241.67, 35.33 | 111.5, 425, 179, 141.67 | 57, 574.67, 311, 48 | 18, 648, 366, 62 | — |

### 473 AX5 before scrolling

| Size | Language | Exercise | Counter | Name | Skip | Done | Skip after one scroll |
|---|---|---|---|---|---|---|---|
| AX5 | EN | Circuit | 111, 505.33, 257, 46 | 34, 632.67, 334, 270 | 189.67, 559.33, 178.33, 63.33 | 18, 617.33, 366, 77.33 | — |
| AX5 | EN | Push-up | 111, 505.33, 257, 46 | 34.33, 632.67, 333.33, 90 | 189.67, 559.33, 178.33, 63.33 | 18, 617.33, 366, 77.33 | — |
| AX5 | EN | Reverse lunge | 111.33, 505.33, 257, 46 | 54.67, 632.67, 293, 180 | 190, 559.33, 178.33, 63.33 | 18, 617.33, 366.33, 77.33 | — |
| AX5 | EN | Flying lunge | 111, 505.33, 257, 46 | 88.17, 632.67, 225.67, 180 | 189.67, 559.33, 178.33, 63.33 | 18, 617.33, 366, 77.33 | — |
| AX5 | DE | Circuit | 59.33, 505.33, 308.67, 46 | 34.67, 694.67, 332.67, 449.67 | 70.33, 559.33, 297.67, 125.33 | 18, 617.33, 366, 77.33 | — |
| AX5 | DE | Push-up | 59.33, 505.33, 308.67, 46 | 34.33, 694.67, 333.33, 90 | 70.33, 559.33, 297.67, 125.33 | 18, 617.33, 366, 77.33 | — |
| AX5 | DE | Reverse lunge | 59.33, 505.33, 308.67, 46 | 54.5, 694.67, 293, 180 | 70.33, 559.33, 297.67, 125.33 | 18, 617.33, 366, 77.33 | — |
| AX5 | DE | Flying lunge | 59.33, 505.33, 308.67, 46 | 88.17, 694.67, 225.67, 180 | 70.33, 559.33, 297.67, 125.33 | 18, 617.33, 366, 77.33 | — |
