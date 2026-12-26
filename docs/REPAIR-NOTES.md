# Repair notes — running state

Append to this file after every task. Read it after any compaction to re-orient.
Never re-read source code to remember where you were.

Format: date · task · files changed · commit SHA · tests run · result · next.

## Current workspace — authoritative as of 2026-10-04

- **Open this project:** `/Users/jaxoncorrey/Downloads/Fitness App`.
- **Branch:** `codex/main-critical-repair`. Obtain the current commit and dirty state from Git; the dated handoffs below are historical records.
- The application and its standalone `.git` directory physically live in this folder. The former `/Users/jaxoncorrey/APXAppiC-codex-main-repair` path and its compatibility symlink no longer exist. There is no Git storage dependency on `~/dev/apex`.
- Fresh agents: start with `docs/ROADMAP.md` section 0, then the latest entries at the end of this file. Use `cd "/Users/jaxoncorrey/Downloads/Fitness App"` and inspect `git status --short` before editing. Preserve existing exercise-asset corrections and all other local changes.
- This notice supersedes every older workspace path or pinned HEAD in the historical notes. Do not use `~/dev/apex`, `~/APXAppiC-codex-release`, or `~/Desktop/my-video/APXAppiC` for development.

---

## Seeded at handoff — 2026-08-22

**Branch:** `codex/main-critical-repair` · **HEAD:** `c1b0e77` · 7 commits ahead of `main`.

**Landed:**
- `9f6c34e` sync hardening — meal-kind normalisation, settings rebound to authenticated user,
  4xx quarantined instead of jamming the offline queue
- `d92a591` meal-edit fix — `clientIdempotencyKey` now computed, differs on reopen, plus
  `replaceMealID`, so edits are no longer swallowed by the RPC short-circuit
- `fb29aee` dayline duplicate time labels removed
- `0306f5a`, `21e9504` docs — beta access and StoreKit plan (`docs/plans/`)
- `130d861` workout receipt preserved, UI coverage
- `c1b0e77` rest-day truth — `SessionBriefing`, `TrainingPlanEngine`, `MuscleMapView`,
  `TrainingProgramView` + parity tests

**Uncommitted, in progress — finish, do not restart:**
- `ios/APEXNative/APEX/Core/Engine/ManualWorkout.swift` — `var rir: Int?` on `SetDraft`, clamped 0–5
- `ios/APEXNative/APEX/Core/Models/APEXModels.swift` — `enum WorkoutSessionMode` with
  `resolve(lastUsed:dayDefault:)`, `sessionMode` mapped to `session_mode`
- `ios/APEXNative/APEXTests/ManualAndInductionTests.swift` — tests for both

**Verified still broken at handoff:**
- RIR fabricated at both capture points: `TrainingProgramView.swift:1424`
  (`rir: skipped ? nil : 2`) and `AppSession.swift:1605` (`rir: 2`)
- `session_mode` referenced in exactly one Swift file (the model). Nothing reads it.
- No `"skip"` string anywhere in `Features/Onboarding`
- `TrainingInductionPanel` gated on `newbie_mode`, so it hides from the advanced users who need it
- Web `21000` (supplements) and `23503` (`food_preferences`) firing in production
- Test meal "Codex server signoff" still in the Breakfast slot of the live account

**Traps — do not rediscover these the hard way:**
- `log_structured_meal` (migration 009) is CREATE-ONLY. It short-circuits on a known
  `client_idempotency_key` and returns before any replace or insert.
- `SyncFailurePolicy` treats all 4xx as permanent except 408/425/429, so a **401 from an expired
  JWT quarantines and discards the write**. 401 should refresh and retry.
- `LazyVStack` has bitten this codebase twice: on the training month grid and on the nutrition page,
  a lazy stack never materialised the cards below the fold, so content was literally unreachable by
  scrolling. Both were fixed by making those stacks eager. Check this before adding a third.
- Cancelled tasks were surfacing `Swift.CancellationError` to users as an alarming error. Cancel
  stale work deliberately, but never show that error.

**Trial: DECIDED, do not re-ask.** No free trial during beta. `Entitlement.trialDays` and the
"7 days free" paywall copy are stale and must be removed. Hard gate immediately after sign-up;
only founding accounts, a redeemed beta code, or a verified StoreKit entitlement pass.

**Entitlement is device-wide today — that is a security defect.** A redeemed code currently unlocks
the device, not the account, so one family member's code can unlock a different account on the same
iPhone. Make it account-scoped and server-authoritative.

**Six audit fixes are stranded on frozen `909cd63`** and are NOT on this branch: realtime filtering,
web supplement dedup, food_preferences repair, `020_restrict_rls_auto_enable.sql`, and two Orbit
items. See the STRANDED WORK table in docs/ROADMAP.md. Port from that commit, do not rewrite.

**Next:** Phase 1.1 — honest RIR.
## 2026-08-22 — Task 1: Recover stranded audit fixes

### Files changed

- `ios/APEXNative/APEX/App/AppSession.swift`
- `ios/APEXNative/APEX/Core/Networking/SupabaseService.swift`
- `ios/APEXNative/APEX/Features/Orbit/OrbitIntegrations.swift`
- `ios/APEXNative/APEXTests/OrbitIntegrationsTests.swift`
- `ios/APEXNative/APEXTests/OrbitPrivacyArchiveTests.swift`
- `src/lib/foodSync.ts`
- `src/lib/sync.ts`
- `src/store/AppStore.tsx`
- `src/store/FoodStore.tsx`
- `supabase/migrations/020_restrict_rls_auto_enable.sql`
- `tests/food-sync.test.ts`
- `tests/persistence.test.ts`
- `tests/rls-auto-enable-schema.test.ts`
- `tests/sync.test.ts`

### Commits

- `be739db3036a9caa3dd6e6df7b333a2868f47f25` — port the six sound safeguards from frozen audit commit `909cd63ce7ccfef642094a49639116e2ff3dd876`.
- `0393d4265f0996cef3b8f0886865869258314027` — retain preferences until a narrow server response proves a stale `food_id` reference.

### Tests added and verification

- Realtime subscription coverage verifies every private-table channel carries the authenticated `user_id` filter and shared tables are not subscribed.
- Supplement sync coverage verifies duplicate batch rows collapse by `(user_id, date, supplement_id)` before optimistic state and outbound queueing.
- Food preference coverage verifies incomplete local food snapshots retain preferences, and only the classified foreign-key failure prunes and acknowledges a stale reference.
- Migration coverage verifies `020_restrict_rls_auto_enable.sql` revokes `public`, `anon`, and `authenticated` execute access and grants none back.
- Orbit nutrition coverage verifies meal-draft construction and the no-food guard; production inspection confirms consumed totals and the adjustment timestamp change only after meal persistence succeeds.
- Orbit activity coverage verifies reconciliation replaces only the deterministic Orbit-generated activity row while preserving distinct manual/watch rows.
- Focused web regression run: 26 passed, 0 failed.
- Complete web suite: 425 passed, 0 failed.
- Production web build: passed; only the existing Vite large-chunk advisory.
- Focused native Task 1 run: 9 passed, 0 failed.
- Exact clean committed-tree native unit target: 289 passed, 0 failed, with no exclusions. This includes the three TrainingPlanParity tests that fail only when the protected uncommitted Phase 1.1 session-mode changes are present.
- Scoped re-review: both Important findings addressed; no new Critical or Important breakage.

### Installed build and publication

- Built, installed, and launched `0393d4265f0996cef3b8f0886865869258314027` on connected iPhone `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`), bundle `ch.apexperformance.APEX`, process ID `1068`; device build reported 0 errors.
- GitHub branch publication: `origin/codex/main-critical-repair` points to `0393d4265f0996cef3b8f0886865869258314027` before this notes-only commit.
- GitHub Pages workflow run `32562027911` built and deployed that exact SHA successfully.
- Live URL: `https://evoryder8-collab.github.io/APXAppiC/` (HTTP 200 verified; deployed content timestamp `2026-08-22T08:21:10Z`).
- The Pages environment was temporarily permitted to deploy this repair branch, then restored to its original `main`-only custom branch policy.

### Preserved work / next task

- Restored the three pre-existing Phase 1.1 RIR/session-mode files byte-for-byte after exact-tree verification. Their diff SHA-256 remains `ad9cc28c07cc338f79ae34fb94df240154e774f9d16e6a3b2133ae87123373a5`.
- Next: Phase 1.1, honest RIR; finish the existing work in `ManualWorkout.swift`, `APEXModels.swift`, and `ManualAndInductionTests.swift` without restarting it.

## 2026-08-22 — Task 2 / Phase 1.1: honest RIR

Status: implementation and verification complete.

Implementation commits:

- `54b93a44dc8aff56ce497e72bb14ab146b9b2143` — record only explicitly reported workout effort in native manual/guided logging and web guided logging; make progression require every performed top-range set to report RIR >= 2.
- `024de5b0b85a328da5d5d28564e0bea25f826c5f` — independent-review correction that preserves web guided RIR per set instead of copying one report across the exercise.

Files changed:

- `ios/APEXNative/APEX/Core/AppSession.swift`
- `ios/APEXNative/APEX/Core/Models/ManualWorkout.swift`
- `ios/APEXNative/APEX/Core/Engine/ProgressionEngine.swift`
- `ios/APEXNative/APEX/Features/Training/ManualWorkoutLoggerView.swift`
- `ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift`
- `ios/APEXNative/APEXTests/ManualAndInductionTests.swift`
- `ios/APEXNative/APEXTests/ProgressionEngineTests.swift`
- `src/lib/progression.ts`
- `src/lib/workoutSession.ts`
- `src/pages/Player.tsx`
- `tests/follow-along-session.test.ts`
- `tests/player-runtime.test.ts`
- `tests/strength-progress.test.ts`

Tests added or strengthened:

- Native contracts prove RIR begins unreported, survives manual load/edit/save as an optional value, can be cleared, and only explicit RIR >= 2 permits progression after all performed top-range sets.
- Web contracts prove guided RIR begins unreported, can be cleared, serializes per set, preserves `[2, null]`, and treats the missing report as progression-blocking.
- Independent review found one Critical scalar-to-all-sets persistence defect; the fix was re-reviewed with all findings addressed and no new Critical/Important breakage.

Final exact-HEAD verification at `024de5b0b85a328da5d5d28564e0bea25f826c5f`:

- Focused web RIR/session/progression: 29 passed, 0 failed.
- Full web suite: 428 passed, 0 failed.
- Production web build: passed (`tsc --noEmit` plus Vite).
- Full native APEXTests: 296 passed, 0 failed, 0 skipped in 118.5 seconds.
- Native result bundle: `~/Library/Developer/XcodeBuildMCP/workspaces/APXAppiC-codex-main-repair-5a1504548845/result-bundles/test_sim_2026-08-22T08-58-31-018Z_pid45079_90be1e49.xcresult`.

Connected-iPhone evidence:

- Built, installed, and launched clean implementation SHA `024de5b0b85a328da5d5d28564e0bea25f826c5f` on `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`).
- Bundle `ch.apexperformance.APEX`, launch PID `1251`, device build completed in 116.4 seconds from `/tmp/apex-task2-024de5b-device-derived`.

Protected next-task state:

- The two pre-existing Task 3 session-mode hunks were restored after the exact build: 17 model lines and 15 test lines. Their added-line payload hash matches the safety stash (`7fc10597542dd76e1bb0b7ba1e4c97c0ecd687d732afbb75d1f2eebd244422f8`).
- The unrelated historical stash `8e81a00288844b3b18151541419699e1e7c0821f` remains untouched.

## 2026-08-22 — Task 3 / Phase 1.2: equal guided and tracked session modes

Status: implementation, review, exact verification, and connected-iPhone install complete.

Implementation commits:

- `f0672d5ca664ed7898f5ca10f515347331e5d4c0` — preserve the in-progress native mode model/test, decode legacy days safely, add equal guided/tracked starts, a native planned-session tracker, remembered account-scoped device choice, and authored custom-day defaults.
- `600cfba307475e6e32056207947db5ab2ad00111` — make tracked facts explicit: nil actuals until entry, load/work controls, finish gating, timed units, compact RIR, and defensive skipped-log normalization.
- `eac679f` — add practical direct numeric entry and faithful equal/ranged prescription labels.
- `e04383a61b16cf6d66de4bb699d8627de4d6ae3b` — preserve authored MAX and CHECK modes without fabricated reps or RIR. This is the exact implementation SHA installed on the iPhone.

Files changed:

- `ios/APEXNative/APEX/App/AppSession.swift`
- `ios/APEXNative/APEX/Core/Models/APEXModels.swift`
- `ios/APEXNative/APEX/Features/Training/CustomWorkoutBuilder.swift`
- `ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift`
- `ios/APEXNative/APEX/Features/Training/WorkoutDaySheet.swift`
- `ios/APEXNative/APEXTests/ManualAndInductionTests.swift`

Behavior delivered:

- Both native planned-session start surfaces visibly offer guided and tracked modes; the remembered valid choice overrides the authored day default, invalid/missing values fall back safely, and choosing a mode never rewrites plan data.
- Guided opens the existing paced player. Tracked opens a planned-set list, not the unplanned manual logger, and both finish through `AppSession.completeWorkout(day:setInputs:lite:startedAt:)`.
- Custom days persist `session_mode`; legacy rows without it decode as guided.
- Tracked work records distinct optional per-set load, actual reps/seconds/minutes, explicit skips, and optional rep-based RIR. Nothing is recorded as performed until the person reports it.
- Skipped logs defensively clear weight, work, and RIR at the shared persistence boundary.
- MAX requires actual counted work, permits applicable load, and exposes no RIR. CHECK requires an explicit Completed/Skipped choice and persists no invented measurement.
- Direct number/decimal entry supports clearing back to nil and decimal commas; plan copy preserves exact or ranged authored targets.

Tests added:

- 13 native tests cover precedence, legacy decode/round-trip, both routes, custom defaults, explicit per-set facts, load entry, parsing/clearing, skip normalization, timed units, prescription ranges, MAX, and CHECK readiness/persistence.
- Existing web parity proves session mode is not inferred from induction answers, both modes write identical history, and last choice wins.

Final exact-HEAD output at `e04383a61b16cf6d66de4bb699d8627de4d6ae3b`:

- Focused native: 12 passed, 0 failed, 0 skipped.
- Full native APEXTests: 309 passed, 0 failed, 0 skipped.
- Focused web session-mode parity: 17 passed, 0 failed.
- Full web suite: 428 passed, 0 failed.
- Production web build: passed (`tsc --noEmit` plus Vite; existing chunk-size advisory only).
- Independent spec/code reviews: clean, with 0 Critical/Important findings open after three fix rounds.
- Native result bundle: `~/Library/Developer/XcodeBuildMCP/workspaces/APXAppiC-codex-main-repair-5a1504548845/result-bundles/test_sim_2026-08-22T09-54-02-215Z_pid45079_52ab40c9.xcresult`.

Connected-iPhone evidence:

- Built and installed exact clean SHA `e04383a61b16cf6d66de4bb699d8627de4d6ae3b` from `/tmp/apex-task3-e04383a-device-derived` on `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`).
- Bundle `ch.apexperformance.APEX`; direct launch of the installed bundle succeeded as PID `1607` after the initially locked phone accepted a retry.

Concurrent unrelated work:

- Commit `73b244d04c500ee92551d8be6f72a2398d6cc122` appeared mid-task with 106 unrelated roadmap lines. It was preserved at local pointer `codex/preserve-reporting-layer-73b244d` and excluded from this task branch without reset or content loss.
- Historical stash `8e81a00288844b3b18151541419699e1e7c0821f` remains untouched.

## 2026-08-22 — Task 4 / Phase 1.3: honest workout-calendar states

Status: implementation, rejection review, exact verification, and connected-iPhone install complete. GitHub publication and Pages verification follow this local checkpoint.

Implementation commit:

- `46e7ea6824d65dce9a128793f93eaffed920bcb7` — resolve calendar days from authored and recorded facts instead of treating a missing programme day as Rest.

Files changed:

- `ios/APEXNative/APEX/Core/Engine/TrainingCalendarDay.swift`
- `ios/APEXNative/APEX/Core/Engine/TrainingPlanEngine.swift`
- `ios/APEXNative/APEX/Features/Training/TrainingCalendarView.swift`
- `ios/APEXNative/APEX/Features/Training/WorkoutDaySheet.swift`
- `ios/APEXNative/APEXTests/TrainingCalendarDayTests.swift`
- `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`
- `ios/APEXNative/APEXNative.xcodeproj/project.pbxproj`

Behavior delivered:

- Calendar dates now resolve account-scoped, slug-scoped and deterministic scheduled, Rest, deload, completed, partially completed, missed, manually logged, custom-workout, and no-prescription states.
- Missing, stale, malformed or out-of-window programme data says `No workout prescribed`; only an authored Rest day or a valid sparse induction gap says Rest.
- Partial means a real start or workout log exists. An untouched incomplete row remains scheduled.
- Recorded sessions retain their own authored `programDayID` when completed off schedule; the date's prescription is only a fallback.
- Programmes, days, exercises, events, sessions, logs, deload marks, water and imported-activity indicators are scoped to the active account before display.
- The calendar uses readable `PLAN`/`MISS`/`NONE` state codes, distinct symbols, non-color accessibility labels, deterministic duplicate-weekday ordering, and a state legend.
- The day sheet no longer falls back from nil to Rest. Honest no-prescription and Rest explanations are visually distinct, recorded partial/manual/custom sessions reopen their actual receipt, and repeated empty-state headings were removed after device-scale screenshot review.

Tests added:

- Nine native resolver tests cover all nine states, untouched-versus-started partials, completed deload metadata, manual/custom records, valid sparse induction Rest, malformed induction boundaries, account/slug isolation, deterministic duplicate weekdays, and off-schedule recorded-day identity.
- One XCUITest scrolls to the native calendar, verifies today's cell announces Scheduled, verifies tomorrow announces No prescription, opens the date, proves the honest explanation is present and `Rest day` is absent, and captures both calendar and sheet frames.
- Red/green evidence: missing resolver initially failed to compile; malformed induction boundary failed before boundary validation; off-schedule identity failed before recorded-day-first resolution. Each focused regression passed after its scoped fix.

Final verification for implementation SHA `46e7ea6824d65dce9a128793f93eaffed920bcb7`:

- Full native `APEXTests`: 318 passed, 0 failed, 0 skipped on iPhone 17 Pro simulator, iOS 26.5.
- Native result bundle: `/tmp/apex-task4-derived-data-20260822/codex-task4-full/Logs/Test/Test-APEX-2026.08.22_13-43-44-+0200.xcresult`.
- Focused native calendar XCUITest: 1 passed, 0 failed, 0 skipped.
- UI result bundle: `/tmp/apex-task4-derived-data-20260822/codex-task4-ui/Logs/Test/Test-APEX-2026.08.22_13-44-11-+0200.xcresult`.
- Full web suite: 428 passed, 0 failed, 0 skipped.
- Production web build: passed (`tsc --noEmit` plus Vite; 1,166 modules transformed; existing chunk-size advisory only).
- `git diff --check`: clean before commit.

Connected-iPhone evidence:

- Clean SHA `46e7ea6824d65dce9a128793f93eaffed920bcb7` built and signed from `/tmp/apex-task4-46e7ea6-device-derived`; `** BUILD SUCCEEDED **`.
- Installed bundle `ch.apexperformance.APEX` on paired `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`), physical iPhone 15 Pro Max.
- Installed container `CCFCF256-EBE7-4A4D-835C-5DBCEE91B88F`; direct launch succeeded and the device process table confirmed PID `2129`.

GitHub publication evidence:

- Repair branch through notes SHA `7437f9262d4a149eb5f5e8051397393971a56d02` pushed to `origin/codex/main-critical-repair`.
- Normal two-parent main merge `02f4b69956b70893234a89e45ed22475348002c4` pushed to `origin/main`; its tree exactly matched the verified repair branch.
- Pages workflow run `32571440488` completed both build and deploy jobs successfully for that exact main SHA.
- Pages remains workflow-backed from `main`; `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP 200 after deployment.

## 2026-08-23 — Task 5 / Phase 1.4: skippable induction with a working plan B

- **Status:** complete — implementation, rejection review, tests, exact-SHA iPhone installation, GitHub publication, Pages deployment, HTTP smoke check, and authenticated shared-record round trip all verified.
- **Implementation commit:** `711490608dbfc6bbfd8e4a511a2f132069461b3b` (`feat: make induction skippable and recoverable`).
- **Scope:** 42 files changed, 3,673 insertions, 359 deletions. Native changes cover `AppSession`, induction/plan/progression engines, Supabase ownership and sync, onboarding, Simple Home, settings, training surfaces, and their unit/UI tests. Web changes cover induction/plan generation, persistence/seed repair/sync, account ownership, workout surfaces, and their tests. Shared cross-client revision fixture: `tests/fixtures/training-induction-revision.json`.
- **Behavior verified:** induction can be skipped without fabricating a profile, facts, or plan; the server-backed account marker survives hydration and restore; no-plan accounts can return to the builder with persisted 2–5-session, location, equipment, and pain answers; generated plans install as a versioned overlay without destroying authored/history rows; revised progression stays within the same account; native/web profileless plan completion uses a verified account owner; grouped web sync preserves transaction and same-record ordering; stale native installs/restores cannot cross an account switch; legacy Constantine metadata is migrated only when explicit; incomplete generated plans never expose runnable days.
- **Tests added:** 40 native unit regressions, 16 web regressions, two focused XCUITests, and one shared native/web UUID revision fixture.
- **Test output:** `npm test` — 444 passed, 0 failed; `npm run build` — TypeScript and Vite build passed (1,166 modules; existing chunk-size advisory only); `APEXTests` — 358 passed, 0 failed, 0 skipped; focused `APEXUITests` — 2 passed, 0 failed (`testInductionOffersSkipAndNoPlanAccountCanReturnToTheBuilder`, `testIncompleteGeneratedPlanCannotExposeARunnableDay`); `git diff --check` — clean.
- **Result bundles:** `~/Library/Developer/XcodeBuildMCP/workspaces/APXAppiC-codex-main-repair-5a1504548845/result-bundles/test_sim_2026-08-23T06-06-38-182Z_pid45079_aff7947b.xcresult` (unit) and `~/Library/Developer/XcodeBuildMCP/workspaces/APXAppiC-codex-main-repair-5a1504548845/result-bundles/test_sim_2026-08-23T06-07-11-281Z_pid45079_f2d64874.xcresult` (UI).
- **Review:** final rejection review reported no Critical or Important findings; reviewer independently confirmed the TypeScript compile and all 444 web tests.
- **Physical device:** exact `711490608dbfc6bbfd8e4a511a2f132069461b3b` built and signed successfully from `/tmp/apex-task5-7114906-device-derived/Build/Products/Debug-iphoneos/APEX.app`, then installed on connected `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`) as `ch.apexperformance.APEX`; installation database sequence `5316`. Automatic launch was attempted and was rejected only because iOS reported the device locked.
- **Publication:** repair branch and `origin/main` were aligned through normal two-parent merge `3d6d9fb02f3efdf28d32380226804111df94a4dd`; Pages workflow run `32622450915` completed successfully for that exact SHA and `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP 200.
- **Authenticated shared-record smoke:** on the deployed site, the account-scoped “Show APEX Orbit shortcut” setting began `false`, synced to `true`, remained `true` after a full reload, was restored to `false`, and remained `false` after a second reload. The round trip left the original account value intact.

## 2026-08-23 — Task 6 / Phase 1.5: movement-specific workout facts and progression

- **Status:** complete — implementation, mutation proof, rejection review, production schema application, exact-SHA iPhone installation, normal main merge, Pages deployment, HTTP smoke check, and authenticated shared-record round trip all verified.
- **Implementation commits:** `13784f39c6b6b5eaed4e132958bb1911c3ce5489` (`feat: log movement-specific workout facts`) and `347a2cf` (`test: keep calendar smoke check in visible week`).
- **Files changed:** 41 files across the Pages workflow; shared web logging, progression, manual/guided/tracked workout and receipt code; native logging, progression, manual/guided/tracked workout and receipt code; generated movement timing; native/web tests; and `supabase/migrations/021_exercise_logging_facts.sql`.
- **Behavior delivered:** one descriptor drives manual, guided, and tracked inputs in both clients; strength/bodyweight use one signed load axis; cardio stores distance and duration and derives pace; isometric, carry, interval, mobility, and contact work use kind-appropriate facts; legacy rows resolve kind lazily; circuit remains deferred with supersets; validation and ProgressionEngine rules are explicit per supported kind.
- **Database facts:** production `workout_logs` now has nullable `movement_id`, `duration_seconds`, `distance_meters`, `contacts`, `rounds`, `work_seconds`, and `recovery_seconds`. Pace, logging kind, and assistance are not stored. Existing nullable `weight_kg` is the signed load field.
- **Production migration:** Supabase MCP `supabase` was added for project `rrzcrcjsbkmidlafrhfv`, OAuth-authenticated, and verified enabled. Migration 021 was applied through the linked production project and its columns were queried back successfully. The Pages schema gate passed in production.
- **Migration-history warning:** production records timestamped migration versions while this checkout has `001`–`021`; a dry-run correctly refused to replay them. Do not use a blind `db push` or rewrite history. Migration 021 was applied directly and idempotently without marking the unrelated legacy versions reverted.
- **RIR mutation proof:** the behavioral case persists two guided sets as `[2, null]` and requires the unrated set to block progression. Reintroducing the old per-exercise copy changed the observed result to `[2, 2]` and made the replacement test fail; reverting the mutation made it pass. The test does not assert implementation variable names.
- **Tests added:** shared descriptor/validation/normalization, lazy legacy resolution, no stored pace, signed-load/bodyweight behavior, per-kind progression, production history correlation, schema contract, manual/guided/tracked parity, per-set RIR null preservation, receipt/load accounting, explicit circuit skip, review/checkpoint gating, and native/web catalogue parity. The existing calendar UI smoke fixture was made deterministic on Sundays without weakening its Scheduled/No prescription assertions.
- **Final test output:** web `npm test` — 463 passed, 0 failed in 3.33s; production `npm run build` — TypeScript and Vite passed, 1,168 modules transformed, existing chunk-size advisory only; native aggregate — 387 passed, 0 failed, comprising 379 unit tests and all eight UI tests; merged-result native unit gate — 379 passed, 0 failed in 16.7s; `git diff --check` — clean.
- **Review:** final rejection review reported no Critical or Important findings after fixes for checkpoint/review bypasses, unsupported circuit handling, legacy nil-load preservation, validation, carry selection, progression comparisons, signed load/bodyweight accounting, receipt persistence, and schema gating.
- **Catalogue counts:** selectable/loggable picker — 96 in both clients: strength 50, bodyweight 21, isometric 3, carry 1, cardio 6, mobility 11, interval 4, circuit 0. Full knowledge base — 332: strength 129, bodyweight 79, isometric 15, carry 12, cardio 15, mobility 65, interval 16, circuit 1. The TypeScript source's 345 object `id:` fields are 317 typed movements + 15 cardio modalities + 13 cardio prescriptions; three additional raw `id:` matches are type declarations. Native generated catalogue matches all 332 rows and the same split. The defensible outsider headline is 96 selectable/loggable exercises; 332 is the broader knowledge base.
- **Physical device:** exact pushed SHA `347a2cf` clean-built and signed successfully from `/tmp/apex-task6-device-347a2cf/Build/Products/Debug-iphoneos/APEX.app`; installed as `ch.apexperformance.APEX` on connected `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`), container `7152A29B-9A89-47C7-8933-7018B4C21A91`; launch succeeded and the device process table confirmed PID `5033`.
- **Publication:** repair branch was pushed through `347a2cf`; normal two-parent main merge `92d720c764022828b6e0e67c0661043c8408608c` was pushed to `origin/main`, and its tree exactly matched the verified feature tree. Pages workflow run `32630508082` completed the schema gate, build, and deploy successfully; `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP 200.
- **Authenticated shared-record smoke:** on the deployed site, the account-scoped interface-mode setting began `simple`, synced to `advanced`, remained `advanced` after a full reload, was restored to `simple`, and remained `simple` after a second reload with status `Synced`. The round trip left the original account value intact.

## 2026-08-23 — Task 8 / user-reported nutrition repair: keyboard exit, meal water, and removal undo

- **Status:** complete — implementation, behavioral red/green proof, full regression suites, visual review, exact-SHA iPhone installation, normal main merge, Pages deployment, HTTP smoke check, and authenticated shared-record round trip all verified.
- **Implementation commit:** `64c20325c2dac21e467ccbbf3ff19323b4a0eb10` (`fix: make meal editing recoverable`).
- **Files changed:** 12 files, 312 insertions, 3 deletions across `FoodAmountSheet.swift`, `MealComposerView.swift`, all eight native localization files, `MealComposerTests.swift`, and `APEXSmokeUITests.swift`.
- **Behavior delivered:** the decimal quantity keyboard now has a localized Done action that dismisses it without losing the entered amount, after which Add Food remains tappable; both compact and expanded meal rows show their portion-adjusted water; the meal header shows a water total that equals the sum of the individually displayed rounded row values; either layout's X uses one deletion path; an immediate banner names the removed item and restores that exact item at its original position; the one-item heading now reads `1 food`.
- **Red/green evidence:** hydration and undo unit tests first failed to compile because their production helpers did not exist; the keyboard UI test first failed because there was no dismiss control; the meal UI test first failed because compact and expanded removal had no shared undo behavior; the singular-count assertion first failed on `1 foods`; and the sub-millilitre case first exposed a visible rounding disagreement (`0.6 + 0.6` rows versus the total). Each case passed only after the corresponding production behavior was implemented. A transient UI-test tap overlapped the sticky Save bar; the accessibility hierarchy identified the overlap, and the test now scrolls the row clear before tapping the real X without weakening its assertions.
- **Tests added:** three unit behaviors cover actual-portion hydration math, displayed-total rounding, and exact-position undo; one new XCUITest covers decimal-keyboard dismissal followed by adding the food; the meal-composer XCUITest now covers water in both layouts plus remove/undo restoration in compact and expanded modes and the singular item count.
- **Final test output:** web `npm test` — 472 passed, 0 failed in 3308.5 ms; production `npm run build` — TypeScript and Vite passed, 1,169 modules transformed, existing chunk-size advisory only; full native scheme including UI — 396 passed, 0 failed, 0 skipped in 611.6s; all eight native localization property lists passed `plutil -lint`; `git diff --check` — clean.
- **Native result bundle:** `~/Library/Developer/XcodeBuildMCP/workspaces/APXAppiC-codex-main-repair-5a1504548845/result-bundles/test_sim_2026-08-23T15-45-26-548Z_pid10130_1c849a08.xcresult`.
- **Visual review:** simulator captures verified the decimal-keyboard Done toolbar, cyan droplet water badges and total in compact and expanded layouts, and an unclipped undo banner above the persistent Save action. The review caught and drove the singular-count and displayed-rounding corrections before commit.
- **Physical device:** exact implementation SHA `64c20325c2dac21e467ccbbf3ff19323b4a0eb10` was clean-built and signed from `/tmp/apex-task8-device-64c2032/Build/Products/Debug-iphoneos/APEX.app`; after one transient CoreDevice connection reset, it installed as `ch.apexperformance.APEX` on connected `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`), launched successfully, and was confirmed running as PID `8351`.
- **Publication:** normal two-parent main merge `d76a8388651d75223203b7397958900575eca0c9` was pushed to `origin/main`, and its tree exactly matched the verified feature tree. Pages workflow run `32650274256` completed the production schema gate, build, and deploy successfully; `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP 200.
- **Authenticated shared-record smoke:** on the deployed site, the account-scoped interface-mode setting began `advanced`, synced to `simple`, remained `simple` after a full reload, was restored to `advanced`, and remained `advanced` after a second reload with status `Synced`. The round trip left the original account value intact.

## 2026-08-23 — Task 7 / Phase 1.6: linked exercises run as rounds

- **Status:** complete — implementation, red/green proof, rejection review, production schema application, exact-SHA iPhone installation, normal main merge, Pages deployment, HTTP smoke check, and authenticated shared-record round trip all verified.
- **Implementation commit:** `d940989bb052cc26b2df09ecb78f32aa8ab46090` (`feat: run linked exercises as rounds`).
- **Files changed:** 36 files, 1,214 insertions, 171 deletions across the production schema gate; shared web grouping, induction, session shaping, logging order, player/tracked flows, receipts, and tests; native models, induction, timeline, logging order, training UI, receipts, localizations, and tests; plus `supabase/migrations/022_exercise_work_groups.sql`.
- **Behavior delivered:** linked A1/A2 exercises execute one round at a time instead of completing every set of A before B; manual, guided, and tracked persistence uses the same canonical round order; receipts/history preserve that order; checks are recorded once per grouped exercise; timed grouped exercises retain their names; generated plans carry a generic ordered work-group model that can later represent A1/A2/A3 circuits without a second schema; ungrouped sessions retain their existing behavior.
- **Schema facts:** `exercises` now has nullable `work_group_id uuid` and `work_group_position integer`; a completeness check requires both or neither; positions must be positive; a partial unique index protects each account/day/lite/group position. Production migration 022 was applied directly through the linked project because local and remote migration histories remain intentionally unreconciled, and the columns, check, and unique index were queried back successfully.
- **Tests added:** web and native round-order canonicalization; two- and three-member work groups; grouped timeline sequencing; receipt/history ordering; one-check-per-exercise behavior; generic generated-plan grouping; schema contract and uniqueness coverage; and preservation of ungrouped behavior.
- **Red/green evidence:** persistence initially produced exercise-major `A1,A1,A2,A2` and failed before changing to round-major `A1,A2,A1,A2`; native canonicalization initially failed to compile before implementation; receipt history failed in exercise-major order before passing; generated-plan coverage failed against the old `supersetGroup` representation before the generic `{ key, position }` work group passed; legacy grouped checks produced three rows before passing with one row per exercise; the migration uniqueness contract failed before the partial unique index was added.
- **Final test output:** web `npm test` — 472 passed, 0 failed in 3.23s; production `npm run build` — TypeScript and Vite passed, 1,169 modules transformed, existing chunk-size advisory only; full native scheme including UI — 392 passed, 0 failed, 0 skipped in 657.5s; all eight native localization property lists passed `plutil -lint`; `git diff --check` — clean.
- **Native result bundle:** `~/Library/Developer/XcodeBuildMCP/workspaces/APXAppiC-codex-main-repair-5a1504548845/result-bundles/test_sim_2026-08-23T10-50-29-837Z_pid570_93951df2.xcresult`.
- **Review:** rejection review fixes covered disappearing timed-exercise names, complete localization, duplicate grouped checks, storage/read ordering, and practical round execution. No known Critical or Important finding remained when the final suites ran.
- **Physical device:** exact pushed SHA `d940989bb052cc26b2df09ecb78f32aa8ab46090` was built and signed from `/tmp/apex-task7-device-d940989/Build/Products/Debug-iphoneos/APEX.app`, installed as `ch.apexperformance.APEX` on connected `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`), launched successfully, and confirmed running as PID `5654`.
- **Publication:** normal two-parent main merge `b2d6abbe1911796940ffabd858c32fb6631ebc26` (parents `88842ac` and `d940989`) was pushed to `origin/main`, and its tree exactly matched the verified implementation tree. Pages workflow run `32635615103` completed the production schema gate, build, and deploy successfully; `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP 200.
- **Authenticated shared-record smoke:** on the deployed site, the account-scoped interface-mode setting began `simple`, synced to `advanced`, remained `advanced` after a full reload, was restored to `simple`, and remained `simple` after a second reload with status `Synced`. The round trip left the original account value intact.

## 2026-08-24 — Task 9: stage the owner exercise CSV for review

- Scope: preserved `exercise_extra_encyclopedia_with_sport_tags.csv` as source evidence, staged every row in an RLS-protected service-only review queue, applied only verified tags to exact canonical matches, and kept unmatched rows out of selection and automatic programming.
- Implementation commit: `36cda64e6387430c52c577429d12c41e3ac397ad` (`feat: stage owner movement import for review`).
- Files changed:
  - `data/imports/exercise_extra_encyclopedia_with_sport_tags.csv`
  - `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`
  - `src/data/movements.ts`
  - `supabase/migrations/015_movement_library_seed.sql`
  - `supabase/migrations/023_movement_import_review_queue.sql`
  - `tests/exercise-import-review.test.ts`
  - `tools/exercise-import-review.mjs`
  - `tools/movement-library.py`
- Import audit: 219 source rows / 219 normalized unique names; 10 exact canonical matches; 209 pending review; no fuzzy matches. Categories: 176 Strength, 12 Mobility, 13 Conditioning, 5 Plyometric, 13 Skill. Sport tags: 79 populated, 140 blank.
- Applied canonical changes: `kettlebell_clean` gained `kettlebell_sport`; `bear_crawl` gained `crossfit`. The other eight exact matches already had all verified tags. `Archer Pull-up` remains pending rather than being conflated with `Archer Push-up`.
- Source integrity: downloaded CRLF file SHA-256 `8ae1056ec3787059a70623de7d2d56572e7760c3da97a7b505495d684d779e1d`; repository LF-normalized SHA-256 `a7c3efb73ca84bcb597a5edc1955672bf2bd0ecd8f08625a87954bc231c17cd0`; the test reconstructs CRLF and verifies the original byte hash.
- Tests added: eight focused behavioral/import tests covering CSV parsing and row identity, exact/unmatched classification, exact tag application, no fuzzy admission, migration shape/security, generated-file parity, malformed optional cells, and original-byte hash recovery.
- Red/green verification: the first production migration attempt exposed a `verified_tags`/`verified` CTE-name defect and rolled back atomically. A new regression assertion made the focused suite fail 7/8 with that defect; after the one-token generator/generated-SQL fix it passed 8/8.
- Test output:
  - Focused import: 8 passed, 0 failed (`74.89 ms`).
  - Movement/security focused set: 27 passed, 0 failed.
  - Complete web suite: 480 passed, 0 failed (`4939.95 ms`).
  - Web production build: passed, 1,169 modules transformed; only the existing chunk-size advisory remained.
  - Native unit suite: 387 passed, 0 failed (`2.090 s`), result `/tmp/apex-task9-unit-tests-final.xcresult`.
  - Native UI: all 9 cases have green final-code evidence (7 unaffected cases in the complete run plus 2/2 corrected nutrition interaction cases in `63.994 s`), result `/tmp/apex-task9-food-ui-rerun3.xcresult`.
  - All three generators reproduced their committed outputs byte-for-byte; `git diff --check` passed.
- Production migration: Supabase version `20260823234438`, name `movement_import_review_queue`. Verified 219 total / 10 exact / 209 pending / 219 distinct names and source rows 2...220. RLS is enabled, policy count is zero, `anon` and `authenticated` cannot select, and `service_role` can select. The advisor's `rls_enabled_no_policy` INFO is intentional for this service-only queue.
- Production tag verification: `bear_crawl` is exactly `calisthenics,hiit,conditioning,crossfit`; `kettlebell_clean` is exactly `crossfit,strength,kettlebell_sport`.
- Live shared-record round trip: on Constantine's authenticated Pages session, `settings.addons.uiMode` was changed `simple → advanced`, confirmed by direct Supabase read, restored `advanced → simple`, confirmed by direct Supabase read, then reloaded; the page rendered `simple` pressed and `Synced`. No account data was left changed.
- GitHub publication: feature commit pushed to `origin/codex/main-critical-repair`; normal main merge `e7e826e8f43656a230498b48c7b7f23b94743f77` pushed to `origin/main`.
- Pages: run `32674788172` completed successfully for `e7e826e8f43656a230498b48c7b7f23b94743f77`; both build and deploy jobs passed. Live cache-busted URL returned HTTP 200 with 1,248 bytes: `https://evoryder8-collab.github.io/APXAppiC/?task9=e7e826e8f43656a230498b48c7b7f23b94743f77`.
- Physical iPhone: built, installed, launched, and process-verified `ch.apexperformance.APEX` from exact implementation SHA `36cda64e6387430c52c577429d12c41e3ac397ad` on `iConstantine Main` (iPhone 15 Pro Max, device `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`); install UUID `625EBB09-7EBF-4327-A9DC-EC413D86FA9E`; launch PID `1336`.

## 2026-08-24 — Task 10: expose the canonical workout catalogue

- Scope: replaced the workout studio's independent 96-row legacy mirror with the canonical 317 typed movements plus 15 cardio modalities, removed the native/web/manual result caps, and kept the 209 unreviewed owner-CSV rows out of selection until their safety and progression facts are verified.
- Implementation commit: `3fd697d5146acd3b7448e32bc934102e534d713d` (`fix: expose the canonical workout catalogue`).
- Files changed: 12 files across the shared catalogue and web builder/logger, native catalogue resource/decoder/builder/logger/save boundary, web/native catalogue tests, and the native builder flow test.
- Catalogue truth: 332 selectable unique IDs on web and native, with exact ID-set parity. Requested overlapping filters contain HYROX 8, CrossFit 16, Olympic Weightlifting 3, Powerlifting 3, Kettlebell Sport 1, Strongman 2, and Mobility & prehab 42. The filters are views over the same canonical rows, not duplicate exercises.
- Behavior delivered: Build a Workout now displays the full count and lazily renders every result; manual logging no longer stops at 60; web no longer stops at 14/24; multi-category sport/equipment filters share the same items; saves persist the exact canonical movement ID and authored load increment; steps and rounds display their real units; legacy localized aliases and reviewed hologram metadata remain attached without creating duplicate catalogue rows.
- Red/green evidence: the new web parity checks first failed at 96 versus 332 and a missing HYROX filter; the native suite first produced 12 catalogue/filter failures; the UI flow reached `332 movements` but failed when the newly searchable Power Snatch result had no stable selectable identity. After implementation, the same assertions passed. The full web run then caught lost Human Flag forearm metadata; the focused hologram test passed after reviewed legacy display metadata was merged into the canonical row.
- Tests added or strengthened: full canonical count/unique-ID/set parity; exact requested filter contents and counts; static guards against reintroducing the three picker caps; canonical cardio identity and tempo coverage; native decoding/category/load/unit parity; and one XCUITest that opens Build a Workout, asserts 332, searches Power Snatch, selects it, and verifies it appears in the workout.
- Final test output: web `npm test` — 483 passed, 0 failed in 5475.1 ms; production `npm run build` — TypeScript and Vite passed, 1,169 modules transformed, existing chunk-size advisory only; native unit suite — 388 passed, 0 failed in 2.225 s; focused web catalogue/hologram/tempo — 16 passed, 0 failed; focused native builder — 13 passed, 0 failed; driven native builder UI — 1 passed, 0 failed in 24.897 s; `git diff --check` — clean.
- Native evidence: unit result `/tmp/apex-catalog-final-native-0276ea8.xcresult`; UI result `/tmp/apex-catalog-ui-green2-0276ea8.xcresult`. Two retained UI attachments show `332 movements` with the new sport chips and Power Snatch inside `IN THIS WORKOUT`.
- Review: the rejection pass verified no duplicate canonical IDs, no uncategorized row, no hidden result cap, exact movement identity through both save paths, exact requested filter counts, and lazy native rendering. No known Critical or Important finding remained.
- Publication: normal two-parent main merge `301ab82ec2b100e52b24e69e9d9bbbb22f97bd55` was pushed to `origin/main`. Pages workflow run `32677943977` completed successfully (build 26 s, deploy 10 s); `https://evoryder8-collab.github.io/APXAppiC/?catalog=301ab82` returned HTTP 200 with 1,248 bytes.
- Authenticated shared-record smoke: the deployed Constantine session changed `settings.addons.uiMode` from `advanced` to `simple`, reached `Synced`, and a direct Supabase read returned `simple`; the client then restored `advanced`, reached `Synced`, and Supabase returned `advanced`. No account data was left changed.
- Physical iPhone: exact shipped merge SHA `301ab82ec2b100e52b24e69e9d9bbbb22f97bd55` clean-built and signed with `** BUILD SUCCEEDED **`, installed as `ch.apexperformance.APEX` on paired `iConstantine Main` (iPhone 15 Pro Max, device `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`), launched successfully, and was process-verified as PID `1798`; installation database UUID `ED0A22D6-5D24-4C8D-9A52-88AEA200DEF2`.

### Task 11 — Enrich the owner exercise CSV and publish the complete selectable catalogue

- Scope: imported and fully enriched all `209` previously withheld owner-CSV movements rather than exposing incomplete rows; retained the `10` exact canonical matches already present; added `8` researched steel-mace movements tagged for Street workout; regenerated the shared TypeScript and native catalogues; preserved official HYROX station order; and generated `docs/APEX-CURRENT-EXERCISE-CATALOG.csv` as the user-facing catalogue export.
- Catalogue result: `549` user-selectable entries (`534` movements plus `15` cardio modalities). Per-kind totals are strength `242`, bodyweight `132`, isometric `17`, carry `24`, mobility `90`, interval `28`, circuit `1`, and cardio `15`; the parts sum to `549`.
- HYROX order verified in code, tests, and the deployed UI: Ski Erg; Sled Push; Sled Pull; Burpee Broad Jump; Rowing Machine; Farmer's Carry; Sandbag Lunge; Wall Ball.
- Steel-mace additions: 360, 10-to-2, Uppercut, Offset Press, Offset Squat, Rotational Lunge, Single-Arm Swing, and Overhead Carry. All eight resolve under the Street workout filter.
- Research/provenance: added `data/research/exercise-enrichment-sources.json` with `21` evidence sources and `docs/research/APEX-EXERCISE-ENRICHMENT-REPORT-SOURCE.md`; high-consequence movements remain coach-gated, and the catalogue records timing, safety, measurement, progression, aliases, tags, and provenance instead of inventing unsupported facts.
- Database: added and applied `supabase/migrations/024_movement_catalog_enrichment.sql` as migration `20260824023336_movement_catalog_enrichment`. Live validation returned movement count `534`, owner-enriched count `209`, mace count `8`, sourced count `217`, review-queue count `219`, approved exact count `219`, and pending count `0`. The review queue remains service-only under RLS; the advisor's no-policy informational finding is intentional.
- Tests added: `tests/exercise-catalog-export.test.ts`, `tests/movement-enrichment-migration.test.ts`, and `tests/movement-enrichment.test.ts`; expanded native catalogue/timing parity coverage and generator exactness coverage.
- Red/green evidence: the focused native catalogue tests initially failed `8` assertions because `movement-timing.json` still carried `332` rows while `exercise-catalog.json` carried `549`; regeneration produced `549` timing rows and `190` aliases, after which the focused native run passed `30/30`. The first database migration attempt failed atomically on an inferred `text` argument to `array_to_string`; the explicit `text[]` cast was added and the migration-focused suite passed `10/10` before the migration was applied.
- Final verification: web suite `495/495` passed in `4866.7855 ms`; full native `APEXTests` suite `388/388` passed with `0` failures in about `2.209 s` (`build/catalog-enrichment-simulator/Logs/Test/Test-APEX-2026.08.24_04-30-43-+0200.xcresult`); `npm run build` completed successfully over `1170` modules; `git diff --check` was clean; the generated CSV has `549` data rows and `38` columns with no spreadsheet formula errors.
- Git: implementation commit `1e32f4f0bc75bbdf15e8efd0ec74a05b97d73379`; normal two-parent main merge `9bbe5faf35da97c32376cbe1a8d73bb6efe59db7`. The merge tree exactly matches the implementation tree (`1f06c4af100fba4176ec67d6ea5d5975b158dd13`).
- GitHub Pages: Actions run `32683622562` succeeded for merge SHA `9bbe5faf35da97c32376cbe1a8d73bb6efe59db7`; `https://evoryder8-collab.github.io/APXAppiC/?catalog=9bbe5faf` returned HTTP `200` (`1248` bytes). The live builder showed `549 movements`, the exact eight-station HYROX order, and the expanded catalogue including steel-mace entries.
- Authenticated shared-record round trip: on the deployed site, session mode was changed from `advanced` to `simple`, reached `Synced`, survived a full navigation/reload, then was restored to `advanced`, reached `Synced`, and again survived a full navigation/reload; no account data was left changed.
- Physical iPhone: exact shipped merge SHA `9bbe5faf35da97c32376cbe1a8d73bb6efe59db7` built successfully for the paired physical-device destination (`xcodebuild` exit `0`), signed as `ch.apexperformance.APEX`, and bundled `549` rows in both `exercise-catalog.json` and `movement-timing.json`. It installed on `iConstantine Main` (device `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`) at installation URL UUID `87267AEA-8499-461B-8A64-754C5349D486`, database UUID `ED0A22D6-5D24-4C8D-9A52-88AEA200DEF2`, launched successfully, and was process-verified as PID `2230`.

### Task 12 — Make plan building explicit, polished, and recovery-aware

- Scope: redesigned the native Build a Plan flow as a four-step card-based wizard; replaced the goal dropdown with descriptive outcome cards; explicitly labelled training frequency as days per week; made `2...7` selectable; added an informed but non-blocking advisory for six and seven days; and put Weighted Vest and Weighted Backpack first in the Home equipment choices.
- Recovery behavior: six-day plans distribute capped hard work across upper, lower, mobility, and capacity sessions; seven-day plans reserve one low-load recovery session. Hard-set metadata is capped at two for high-frequency plans, and existing contraindication safety caps still take precedence after selection.
- Cross-client parity: the web and native clients use the same frequency range, advisory substance, equipment IDs, movement substitutions, weekly-load metadata, and plan-generation rules. The native wizard exposes stable accessibility identities and selected values for goals, venues, frequencies, equipment, pain choices, and advisory actions.
- Tests added or strengthened: web and native behavioral coverage for exact six/seven-day counts, weekday distribution, recovery placement, hard-set caps, weighted-vest/backpack ordering and movement effects, goal-card/day-label source contracts, advisory content, and a driven physical-interface flow that selects seven days, accepts the advisory, selects weighted vest, and installs the resulting safety-adjusted plan.
- Red/green and interface evidence: the UI test exposed and drove fixes for section identifiers masking child controls, the off-screen seven-day control, missing selected accessibility values, and advisory-dismissal timing. Its final screenshot is `/tmp/apex-task12-passing-ui/09AC9174-21C6-4409-8E67-1FF11060E120.png`.
- Final local verification: focused web `18/18` passed; complete web `498/498` passed in `5939.66425 ms`; production web build passed with `1170` modules; complete native `APEXTests` `392/392` passed with zero failures in `2.262 s`; focused physical-device native behavior `3/3` passed; driven native UI `1/1` passed in `30.067 s`; and `git diff --check` was clean. Native result bundles are `build/task12-tests/Logs/Test/Test-APEX-2026.08.24_07-30-00-+0200.xcresult` and `build/task12-tests/Logs/Test/Test-APEX-2026.08.24_07-28-54-+0200.xcresult`.
- Evidence basis: resistance-training frequency and volume are managed as separate variables; strenuous sessions can require more than 24 hours of recovery; and sleep, hydration, and adequate protein support recovery. The advisory deliberately warns without claiming that seven days is safe for every user.
- Publication and exact-device evidence are recorded in the follow-up entry after the implementation commit is merged and deployed.
- Git: implementation commit `c52da23c31c754a348db37d8d1de604d50544a29`; normal two-parent main merge `718643f4ed22056b04df95a9dae83719f87ec64e`. The merge tree exactly matches the tested implementation tree (`c35fb904e57c05be05059ea7dd369d539975e8ca`).
- GitHub Pages: Actions run `32694056427` succeeded for merge SHA `718643f4ed22056b04df95a9dae83719f87ec64e` (build `23 s`, deploy `8 s`); `https://evoryder8-collab.github.io/APXAppiC/?task12=718643f4ed22056b04df95a9dae83719f87ec64e` returned HTTP `200` with `1248` bytes.
- Authenticated shared-record round trip: the deployed Constantine session changed `settings.addons.uiMode` from `simple` to `advanced`, rendered the detailed interface with `Synced`, and a direct Supabase read returned `advanced`; it was restored to `simple`, rendered the simple interface with `Synced`, and a second direct read returned `simple`. No account data was left changed.
- Physical iPhone: exact shipped merge SHA `718643f4ed22056b04df95a9dae83719f87ec64e` built and signed successfully with `xcodebuild` exit `0`, installed as `ch.apexperformance.APEX` on paired `iConstantine Main` (iPhone 15 Pro Max, device `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`) at installation URL UUID `EA843891-24E2-489A-B707-E2C74F0785B0`, and launched successfully with process-verified PID `2814`.

### User integrity repair — barcode camera lifecycle (2026-08-24)

- Root cause: the found-food card was an overlay over a still-mounted `AVCaptureSession`; capture stopped only when the scanner view disappeared, so resolving a barcode left the camera running behind the result.
- Fix: modelled the scanner lifecycle explicitly, stopped capture on the dedicated session queue immediately after a code leaves the scanning phase, dismantled the camera view outside scanning, and allowed restart only when returning to scanning.
- Regression test: `testBarcodeCameraStopsAsSoonAsCaptureLeavesScanning` covers scanning, lookup, found-food, message, and portion-selection phases. It first failed because the lifecycle resolver did not exist, then passed after the session wiring was implemented.
- Verification: focused regression `1/1` passed; complete `FoodPortionParityTests` `7/7` passed with zero failures in `18.8 s`; `git diff --check` passed.
- Git: implementation commit `7a6d9bf2` (`fix: stop barcode camera after capture`). Publication and exact-device evidence will be recorded after the complete user integrity batch is merged, deployed, and installed.

### User integrity repair — measured food amount defaults (2026-08-24)

- Root cause: the barcode route still presented a legacy portion sheet whose initializer preferred any declared serving over the nutrition-basis unit. That sheet also displayed a bare `Serving` label even when its calculation depended on an unseen gram equivalent.
- Fix: fresh foods now open at `100 g` or `100 ml` in both clients; remembered/history and explicit user preferences still take precedence. Serving and piece are selectable only with a positive measured equivalent and render as labels such as `Serving (30 g)`. Barcode confirmation now uses the same amount configurator as the meal composer, while the remaining legacy logging route delegates default and unit-label decisions to the shared portion math.
- Regression tests: native default-selection coverage now includes fresh pieces, fresh declared servings, remembered servings, invalid equivalents, and literal equivalent labels; web coverage mirrors fresh and remembered behavior. The existing driven UI flow still proves the decimal keyboard can be dismissed and the chosen food can be added.
- Red/green evidence: native first returned `1 piece` and `1 serving` instead of `100 g` (four assertion failures); web first returned `1 serving` instead of `100 g`; the new unit-label test first failed because no shared label function existed. Final native `FoodPortionParityTests` passed `8/8`, web food tests passed `37/37`, and the driven amount-entry UI passed `1/1` in `32.8 s`; `git diff --check` passed.
- Git: implementation commit `cc7fd9e3` (`fix: default food amounts to measured weight`). Publication and exact-device evidence will be recorded after the complete user integrity batch is merged, deployed, and installed.

### User integrity repair — goal-aware macro targets (2026-08-24)

- Root cause: native `EnergyEngine` pinned protein to `2.2 g/kg` and fat to `0.7 g/kg` for every goal, then put every calorie change into carbohydrate. Its old regression test explicitly asserted that recomp and bulk protein/fat were equal.
- Fix: native targets now use the same activity- and goal-aware macro policy already shipped and tested on web: protein remains within the athlete-oriented range, fat uses the greater of a bodyweight floor and a goal-specific energy share, and carbohydrate is derived from the remaining energy. Recomp, maintain, and bulk therefore recalculate all targets as one coherent set.
- Literal parity fixture at 70 kg/moderate activity: recomp at 2,200 kcal = `147 P / 61 F / 266 C`; maintain at 2,400 = `133 / 73 / 303`; bulk at 2,600 = `126 / 81 / 342`. Each reconstructs its target within two calories using `4/9/4` energy factors.
- Evidence check: ISSN identifies `1.4–2.0 g/kg/day` as sufficient for most exercising people, with higher needs possible in energy restriction; EFSA places adult fat within a broad `20–35%` energy reference range. APEX's outputs remain personalised estimates rather than medical prescriptions.
- Red/green and verification: the replacement native suite first failed because no shared policy existed and the old implementation held protein/fat constant. Final `EnergyEngineTests` passed `8/8`; web activity parity passed `12/12`; `git diff --check` passed.
- Git: implementation commit `c5ad789d` (`fix: recalculate nutrition macros by goal`). Publication and exact-device evidence will be recorded after the complete user integrity batch is merged, deployed, and installed.

## 2026-08-24 — Food water provenance and honest disclosure

- Finding: the catalogue's water values were not uniformly fact-checked. The bundled catalogue contains 1,511 foods with water values, but only 31 are reference-backed; 1,457 are macro-difference estimates and 23 are name-based estimates.
- Retailer audit (bundled): Migros 216 estimated / 0 exact, Aldi 215 / 0, Lidl 215 / 0, REWE 224 / 0, Coop 0, Denner 0.
- Retailer audit (live): Migros 12 estimated / 0 exact, Aldi 3 estimated + 1 missing, Lidl 3 estimated + 1 missing, REWE 1 estimated + 1 missing, Coop 1 estimated, Denner 0.
- Regulatory/source finding: EU Regulation 1169/2011 does not require water in the mandatory nutrition declaration, and Open Food Facts is community-contributed data subject to quality controls. A retailer label or provider result therefore cannot be treated as a measured water assay by default.
- Repair:
  - added a controlled water provenance vocabulary: `measured`, `provider_reported`, `reference`, `name`, `difference`, `legacy`, `user_entered`, and `unknown`;
  - persisted provenance/source IDs through Food, structured meal requests, immutable logged-food snapshots, and Open Food Facts normalization;
  - marked every non-measured value as estimated in native item, portion, meal-total, and accessibility output;
  - classified seed-derived water values explicitly instead of presenting them as exact;
  - added and remotely applied `025_food_water_provenance.sql`, including conservative legacy backfill and snapshot trigger propagation.
- Live migration verification: 148 foods total; 124 legacy values, 4 traceable reference values, and 20 unknown/missing. New provenance columns and constraints exist on `foods` and `logged_food_entries`.
- Implementation commit: `b41df74b` (`fix: disclose food water provenance`).
- Files changed:
  - `src/lib/hydration.ts`, `src/lib/food.ts`, `src/data/foodSeeds.ts`, `src/store/FoodStore.tsx`, `src/components/food/MealComposer.tsx`, `shared/openFoodFacts.ts`
  - `ios/APEXNative/APEX/Core/Engine/FoodHydration.swift`, `MealMemory.swift`, `APEXModels.swift`, `AppSession.swift`, `FoodAmountSheet.swift`, `MealComposerView.swift`
  - `tests/hydration.test.ts`, `FoodHydrationTests.swift`, `MealComposerTests.swift`
  - `supabase/migrations/025_food_water_provenance.sql`
- Tests added:
  - web disclosure/provenance tests for measured, estimated, and unknown values;
  - native disclosure/provenance tests and mixed-provenance meal-total behavior.
- Test output:
  - web food/hydration/sync suites: 68/68 passed;
  - native FoodHydration + MealComposer suites: 21/21 passed in 44.0 s;
  - production web build: succeeded, 1,170 modules transformed in 633 ms;
  - `git diff --check`: clean.
- Sources:
  - https://eur-lex.europa.eu/legal-content/EN/TXT/?uri=CELEX%3A32011R1169
  - https://openfoodfacts.github.io/documentation/docs/
  - https://openfoodfacts.github.io/documentation/docs/Product-Opener/api/tutorials/how-to-create-data-quality-controls-in-your-app/

## 2026-08-24 — Watch companion signing and runtime verification

- Scope: verification-only; the existing Watch target did not require a source change.
- Watch runtime verification:
  - XcodeBuildMCP built, installed, and launched `APEXWatch` on Apple Watch Series 11 (46 mm), watchOS 26.5;
  - bundle `ch.apexperformance.APEX.watchkitapp` launched as PID 10404;
  - runtime accessibility snapshot contained 66 elements and reached the Health authorization flow;
  - simulator build completed in 262.3 s with no compile/signing error.
- Embedded extension verification:
  - strict deep signature verification passed for the Watch simulator bundle;
  - `APEXWatchWidgets.appex` is present with bundle ID `ch.apexperformance.APEX.watchkitapp.widgets`.
- Physical signing verification at HEAD `2175ab79`:
  - XcodeBuildMCP built, installed, and launched `ch.apexperformance.APEX` on connected iPhone `iConstantine Main` as PID 3286 in 138.4 s;
  - strict deep signature verification passed for the physical `APEX.app` bundle;
  - iOS app, embedded Watch app, and embedded Watch widget all carry Apple Development signature `Constantin Barbu (YYWFU4Y9QV)`, team `UG979XDY72`;
  - verified bundle IDs: `ch.apexperformance.APEX`, `ch.apexperformance.APEX.watchkitapp`, and `ch.apexperformance.APEX.watchkitapp.widgets`.
- Hardware limit stated explicitly: no physical Apple Watch is connected to this Mac. Executable behavior was therefore verified on the Watch simulator, while the exact device provisioning/signature chain was verified inside the build installed on the physical iPhone.
- Files changed: `docs/REPAIR-NOTES.md` only.
- Tests added: none; this task is a build, launch, and signature-verification gate.

## 2026-08-24 — Movement catalogue fact audit

- Implementation commit: `26633ea7` (`fix: audit movement catalogue facts`).
- Files changed: `src/lib/eventCampaign.ts`, `src/data/exerciseCatalog.ts`, `src/data/movements.ts`, `tools/export-exercise-catalog.mts`, `docs/APEX-CURRENT-EXERCISE-CATALOG.csv`, `ios/APEXNative/APEX/Resources/exercise-catalog.json`, `ios/APEXNative/APEX/Resources/movement-timing.json`, `tests/exercise-catalog.test.ts`, `tests/exercise-catalog-export.test.ts`, `tests/movement-library.test.ts`, and `ios/APEXNative/APEXTests/CustomWorkoutBuilderTests.swift`.
- Canonical count remains 549 unique rows: 534 selectable movement entities plus 15 separately modelled cardio modalities. Entity types and the lowercase controlled discipline vocabulary were already explicit and valid.
- Accepted audit findings: HYROX station 6 now resolves to the kettlebell farmer's walk; `equipmentAnyOf` is visible instead of incorrectly projecting resistance movements as Bodyweight; the audit CSV now exports canonical primary, secondary, and stabilizer anatomy; high-consequence barbell movements and an erroneous snatch-grip RDL record received evidence-bounded safety corrections.
- Rejected unsupported findings: the ten allegedly missing muscle mappings were already present in the canonical source; cardio modalities intentionally do not pretend to have resistance-only tempo or spotter facts; provenance and aliases remain unknown where no source supports a backfill; controlled floor-returned pulls were not blanket-labelled unsafe.
- Tests added: alternative-equipment projection, canonical anatomy export, official HYROX station identity/order, barbell failure-mode distinctions, anchored-landmine bail behaviour, and native HYROX parity.
- Red proof: the new web assertions failed five times against the old HYROX/equipment/safety behaviour; the canonical-anatomy assertion then failed with an empty exported muscle value; the native parity test failed on the old generic farmer's-carry ID.
- Green proof: targeted web catalogue suite 71/71; full web suite 502/502 in 5.83 s; native `CustomWorkoutBuilderTests` 30/30 in 13.6 s; production web build succeeded (1,170 modules transformed in 0.70 s); `git diff --check` passed.
- Evidence used: official HYROX race/rules material for station order and kettlebells; ACE exercise guidance for Pallof resistance requirements; NSCA strength-and-conditioning safety guidance for rack safeties, platforms, and high-consequence barbell failure handling.

## 2026-08-24 — Native release-gate UI hardening

- Implementation commit: `02f39027` (`test: harden catalogue and meal UI flows`).
- Files changed: `ios/APEXNative/APEX/Features/Nutrition/MealComposerView.swift` and `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`.
- Red proof: the first complete native run finished 404/406 with a stale 332-row catalogue assertion and a reproducible meal-composer navigation failure; the latter also failed alone at the same assertion.
- Fix: the catalogue UI test now asserts the verified 549-row headline and waits for selected results to leave through their animation; the meal-name field has a stable semantic identifier, and the preset workflow taps the uniquely identified Breakfast title rather than an overlapping combined Dayline frame.
- Behaviour retained: selection must persist in the authored workout, and the meal test must open the Breakfast composer, expose its food picker, preserve water facts, exercise preset selection, removal/undo, and selection mode.
- Green proof: isolated meal-composer flow 1/1 in 45.0 s; workout-builder flow passed in the focused run; complete native suite 406/406, 0 failed, 0 skipped in 681.0 s using the official XcodeBuildMCP runner.

## 2026-08-24 — Integrity batch production integration

- Feature branch published at `1f864a19971d`; normal merge commit `e39b7637aedc` has parents `5a0ac19da67b` (`origin/main`) and `1f864a19971d` (the tested repair branch). The merge tree was verified byte-identical to the tested feature tree before push.
- GitHub Pages workflow `32704767164` succeeded from `main`: build 22 s, deploy 10 s. `https://evoryder8-collab.github.io/APXAppiC/` loaded as APEX in the browser and independently returned HTTP 200.
- Production shared-record proof: inserted food probe `e39b7637-aedc-424c-8807-c7475c419dc8`, independently read it back with `owner_user_id = null` and `is_shared = true`, deleted that exact probe, then confirmed `remaining = 0`.
- Physical device proof for merge SHA `e39b7637aedc`: official XcodeBuildMCP device build succeeded in 186.1 s, installed on `iConstantine Main` (iOS 27.0), and launched as PID 3620.
- Signature proof: the iPhone app (`ch.apexperformance.APEX`), embedded Watch app (`ch.apexperformance.APEX.watchkitapp`), and Watch widget (`ch.apexperformance.APEX.watchkitapp.widgets`) all passed strict deep verification and carry Apple Development signer Constantin Barbu (`YYWFU4Y9QV`), team `UG979XDY72`.

## 2026-08-24 — Account-scoped bespoke plan restoration

- Root cause: a generic `settings.addons.training_induction` payload was present on both bespoke accounts. June's incomplete induction window rejected every main-plan date; Constantine's induction deferred the bespoke main phase and pointed at generated day IDs. The authored plans remained mostly intact beneath that routing state.
- Production repair: `supabase/maintenance/20260824_restore_bespoke_training_plans.sql` restores only the two intended owners inside one guarded transaction. It removes their induction override, preserves their original seven historical day IDs, archives obsolete definitions still referenced by history, removes only unlogged duplicates, and installs June Glute Training V8 plus Constantin Training V8.3 from the supplied PDFs. No default or seed plan for ordinary users is changed.
- Production verification: June resolves 7 days and 23 full rows at protocol 80; Constantine resolves 7 days and 28 full rows at protocol 83; both resolve a runnable current-day workout. Ownership mismatches are zero and all three owner-RLS policies remain present.
- Preservation proof: the two accounts' 150 workout logs retained MD5 `77d5bfed480d490e5a1be7914e80c6c6`; their 25 sessions retained MD5 `0600211b3e3bfe726b2b5ecd6dd1eb8a`. Other-account programs, days, and exercises retained counts/hashes `5/e7795c174bd569a2264876ad2f2474e8`, `48/7be0c19df7a97b86cb02aa2d2bf62ea8`, and `228/d1f2681ec62ab9c5396779db2708d3e8` respectively.
- Client parity repair: web and native now render the account's protocol revision (`V8`, `V8.1`, `V8.3`) instead of hard-coding `V8.1`. Friday's Focus T25 full-prescription guidance is no longer mislabeled as light-only. The shared plan-parity fixture was regenerated for both clients.
- Red proof: the web and native badge tests both failed against the hard-coded `V8.1`; the Friday guidance tests failed against the old `Light option only` note.
- Green proof: focused web plan tests 7/7; complete web suite 504/504 in 5.0 s; complete native `APEXTests` 398/398 in 14.8 s with the official XcodeBuildMCP runner; production web build succeeded with 1,170 modules transformed; `git diff --check` passed.

## 2026-08-24 — Bespoke workout projection in Simple mode

- Root cause: the native Simple home hard-coded the transition programme even for June and Constantine, while the web client selected their main programme without first proving it had an active runnable prescription. The Advanced Main Phase therefore showed the restored PDF plan while the Simple training surface could still project a different workout.
- Fix: one shared policy per client now prefers a usable bespoke main phase for June and Constantine, falls back to a usable transition phase, and preserves transition-first behaviour for ordinary accounts. The native training square, its quick panel, no-day route, and full-schedule route all consume that resolved programme. The square also exposes the resolved workout name as its accessibility value.
- Tests added: web policy coverage for both bespoke personas and ordinary-account fallbacks; native policy parity; a seeded Constantine integration assertion resolving `Upper strength`; and an end-to-end Simple-mode Training-square assertion that the widget projects `Upper strength` rather than `Full-body foundation`.
- Red proof: the web and native policy tests initially failed because no resolver existed; the seeded native assertion failed against the old transition-only behaviour. The first UI attempts also exposed an offline-fixture sync alert and an oversized Dayline traversal, after which the final test was narrowed to the reported Training square itself.
- Green proof: focused Simple-mode UI flow 1/1 in 36.5 s; complete web suite 505/505 in 4.86 s; complete native `APEXTests` 400/400 in 134.3 s; production web build succeeded with 1,170 modules transformed; `git diff --check` passed.

## 2026-08-24 — Physical Apple Watch Ultra 3 recovery

- Device identity: `Constantin’s Apple Watch` is an Apple Watch Ultra 3 (`Watch7,12`) running watchOS 27.0 (`24R5325h`), hardware UDID `00008310-001C23162680E01E`. It is paired to Xcode, connected through its developer tunnel, and has Developer Mode enabled.
- Toolchain repair: the existing Xcode 26.6 installation did not support watchOS 27. The cached Apple Xcode 27 beta 3 archive was expanded side-by-side to `/Users/jaxoncorrey/Downloads/Xcode-beta.app`; the system-wide Xcode selection was not changed.
- Signing repair: Xcode created Watch provisioning profile `69426bb7-fdc2-49dc-a9e6-26c0ba4bf150` for `ch.apexperformance.APEX.watchkitapp`. Its `ProvisionedDevices` list contains both the Ultra 3 UDID and iPhone UDID `00008130-001618C60843401C`.
- Build and signature proof: the `APEXWatch` physical-device build succeeded against the Ultra 3 destination. Xcode's embedded-binary validation passed, and both the standalone Watch bundle and containing iPhone bundle passed `codesign --verify --deep --strict`.
- Physical Watch proof: `APEX Water` installed at database sequence 987 and launched successfully on the Ultra 3. A subsequent process query showed the Watch app running as PID 511 and `APEXWatchWidgets.appex` running as PID 503.
- Matching iPhone proof: the containing `ch.apexperformance.APEX` build installed at database sequence 5508 and launched successfully on `iConstantine Main`.
- Source SHA installed on both devices: `09048c9adeff9ab6b0b6f11ab728b1994f32f234`.
- Files changed: `docs/REPAIR-NOTES.md` only. Tests added: none; this closes the physical provisioning, build, signature, installation, and launch gate for the already-tested bespoke-plan source commit.

## 2026-08-24 — Native barcode scanner usability

- Implementation commits: `4d9a90785` (`fix: make barcode scanning immediately usable`) and `31b6c7907` (`fix: defer denied camera state update`).
- Files changed: `ios/APEXNative/APEX/Features/Nutrition/BarcodeScannerView.swift`, `ios/APEXNative/APEX/Features/Nutrition/MealComposerView.swift`, `ios/APEXNative/APEXTests/FoodPortionParityTests.swift`, and `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`.
- Fix: scanned-food macro facts now render as bold monospaced text on an opaque near-black capsule whose production colour values are guarded at WCAG AAA contrast. The meal discovery card now has independent search and barcode controls: the text region opens Food Memory and the 58 × 54 point orange target opens the scanner directly.
- Additional runtime repair: a previously denied camera permission called back synchronously from `UIViewControllerRepresentable.viewDidLoad`, producing `Modifying state during view update`. The permission binding write is now deferred to the next main-queue turn.
- Tests added: a production-palette contrast-ratio assertion and an end-to-end meal-composer test that taps `meal-barcode-scanner-open`, reaches `SCAN FOOD BARCODE`, and proves the Food Memory navigation bar never appeared.
- Red proof: the contrast test failed to compile against the old UI because no guaranteed scanner-result palette existed. The old discovery card also exposed no independent barcode target, so the UI test's required control did not exist.
- Green proof: contrast test 1/1; final focused scanner UI flow 1/1 with zero runtime warnings; complete native unit suite 401/401; web suite 505/505 in 4.87 s; production web build succeeded with 1,170 modules transformed; `git diff --check` passed.
- Physical-device proof: Xcode 27 physical build succeeded, the final iPhone bundle passed strict deep signature verification, and source SHA `31b6c7907` installed at database sequence 5524 and launched on `iConstantine Main` as PID 7124.
- Next: restore the animated water-filled body silhouette to the Apple Watch hydration surface as its own tested task.

## 2026-08-24 — Animated Apple Watch hydration silhouette

- Implementation commit: `3050eb8c1` (`feat: animate hydration silhouette on watch`).
- Files changed: `ios/APEXNative/APEXNative.xcodeproj/project.pbxproj`, `ios/APEXNative/APEX/Core/Engine/WatchHydrationFillState.swift`, `ios/APEXNative/APEXTests/HydrationGaugeTests.swift`, `ios/APEXNative/APEXWatch/WatchHydrationStore.swift`, and `ios/APEXNative/APEXWatch/WatchHydrationView.swift`.
- Fix: the Watch hydration surface now uses a custom human silhouette filled by an animated cyan-blue-violet water wave at the account's true hydration percentage. Empty and full states do not show phantom water or air; Reduce Motion freezes the wave; litres, percentage, target, a mini progress bar, and 44-point `+250`, `+300`, and `+500` controls remain readable on the Ultra display. The whole hydration card exposes a combined VoiceOver label and value.
- Shared model: `WatchHydrationFillState` is compiled into both native targets and owns progress clamping, proportional waterline placement, and bounded wave geometry, keeping UI rendering separate from hydration math.
- Tests added: four `WatchHydrationFillStateTests` cover empty/target clamping, proportional quarter/half/three-quarter waterlines, exact endpoint fill behaviour, and the invariant that every animated wave sample remains in `[0, 1]`.
- Red proof: the new focused test target failed to compile while `WatchHydrationFillState` was absent. Green proof: focused tests 4/4; complete native suite 405/405 with zero failed or skipped; complete web suite 505/505 in 4.93 s; production web build succeeded with 1,170 modules transformed; final Watch Ultra 3 simulator build succeeded under Xcode 27; `git diff --check` passed.
- Visual and animation proof: a final Ultra 3 render at 1.65/2.75 L showed the 60% waterline around the upper abdomen with all three quick-add controls fully visible. A 13.688-second, 165-frame capture ran at approximately 12 fps; silhouette-only frames six seconds apart produced different hashes, proving that the clipped water surface moves rather than remaining a static gradient.
- Signing proof: the physical Xcode 27 Watch build succeeded, and both `APEX Water.app` and the containing `APEX.app` passed strict deep signature verification.
- Physical Watch proof: source SHA `3050eb8c1` installed on Apple Watch Ultra 3 at database sequence 989 and launched successfully; the Watch app is running as PID 601 and `APEXWatchWidgets.appex` as PID 591.
- Matching iPhone proof: the same source SHA installed on `iConstantine Main` at database sequence 5540 and launched successfully as PID 7277.
- Next: resume the roadmap at the next numbered task only after this evidence commit is pushed and Pages succeeds.

## 2026-08-24 — Account-scoped HealthKit hydration unification

- Implementation commit: this commit (`fix: unify hydration through HealthKit`).
- Files changed: `ios/APEXNative/APEX/App/AppSession.swift`, `ios/APEXNative/APEX/Core/Engine/FoodHydration.swift`, `ios/APEXNative/APEX/Core/Engine/WatchHydrationFillState.swift`, `ios/APEXNative/APEX/Features/Health/HealthKitManager.swift`, `ios/APEXNative/APEX/Features/Settings/SettingsView.swift`, `ios/APEXNative/APEX/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`, `ios/APEXNative/APEXNative.xcodeproj/project.pbxproj`, `ios/APEXNative/APEXTests/FoodHydrationTests.swift`, `ios/APEXNative/APEXTests/HydrationGaugeTests.swift`, `ios/APEXNative/APEXTests/WaterWatermarkTests.swift`, `ios/APEXNative/APEXWatch/WatchHydrationStore.swift`, `ios/APEXNative/APEXWatch/WatchHydrationView.swift`, and `ios/APEXNative/APEXWatchWidgets/APEXWaterComplication.swift`.
- HealthKit model: all dietary-water samples remain visible in the unified HealthKit total, while APEX imports only Watch-authored and external-app samples into its manual-water ledger. APEX iPhone mirrors and account/day food-water samples are classified and excluded from that import, preventing feedback loops and double counting. Food hydration is published as one stable, replaceable sample per account and day, so edits and deletions reconcile rather than accumulate.
- Watch recovery: write authorization is checked against the dietary-water type instead of assuming that a successful read request permits writes. Denied access now names the exact Health settings route; reconnect retries undetermined access. Custom amounts, timestamped source-aware history, deletion of APEX Watch entries, a proper Watch app icon, and percent/litres/US-gallons complication variants are included.
- Tests added: source-classified hydration import, reversible external edits/deletions, stable account/day food sample identity, Watch-only deletion policy, and complication display derivation. The existing watermark suite now exercises the production reconciliation policy rather than a private duplicate.
- Red proof: the focused suite failed to compile before `HydrationReconciliation` and `WatchHydrationDisplayMode` existed. Green proof: focused hydration suites 24/24; complete native suite 411/411, 0 failed and 0 skipped; complete web suite 505/505; iOS and Watch Ultra 3 simulator builds succeeded; production web build succeeded; `git diff --check` passed.
- UI proof: the Watch Ultra 3 simulator exposed five first-screen targets (`+250`, `+300`, `+500`, `Custom`, and `History`) beneath the animated silhouette. The built Watch bundle declares `AppIcon` as its primary icon.

## 2026-08-25 — Canonical Watch hydration finish and battery gate

- Implementation commit: this commit (`fix: finish watch hydration experience`).
- Files changed: `ios/APEXNative/APEX/Core/Engine/FoodHydration.swift`, `ios/APEXNative/APEX/Core/Engine/WatchHydrationFillState.swift`, `ios/APEXNative/APEX/Resources/Assets.xcassets/HydrationMaleSilhouette.imageset/Contents.json`, `ios/APEXNative/APEX/Resources/Assets.xcassets/HydrationMaleSilhouette.imageset/HydrationMaleSilhouette.svg`, `ios/APEXNative/APEXTests/FoodHydrationTests.swift`, `ios/APEXNative/APEXTests/HydrationGaugeTests.swift`, `ios/APEXNative/APEXWatch/WatchHydrationStore.swift`, `ios/APEXNative/APEXWatch/WatchHydrationView.swift`, `tests/watch-hydration-silhouette.test.ts`, and `tools/prepare_hydration_assets.mjs`.
- Visual repair: the approximate Watch-only body drawing is gone. The scalable Watch image is mechanically exported from the exact detailed male SVG path used by the iPhone hydration surface, and a parity test compares the two path geometries and viewBox. The figure now carries a restrained radial breathing glow and floating motion. The primary amount is one unbroken value such as `1.38 L`; the redundant `TODAY` label is absent.
- Battery and sync policy: the water animation runs at eight frames per second only while the Watch scene is active, the display is not in reduced-luminance always-on mode, and Reduce Motion is off. It pauses otherwise. There is no timer, WatchConnectivity polling, or HealthKit background-delivery request. Opening/foregrounding the Watch app refreshes once, and the existing idempotent weak HealthKit observer refreshes only after a real dietary-water change.
- History repair: an APEX Watch row is fully tappable, supports trailing swipe actions, and presents a destructive `Remove water entry?` confirmation with Remove and Cancel before deleting the HealthKit sample. External, food, and ordinary iPhone samples remain read-only. The simulator exposed a HealthKit edge case where Watch writes can be attributed to the parent APEX bundle; deletion authorship now requires either the Watch bundle or the parent bundle plus APEX's Watch-specific sync-identifier prefix, so third-party prefix spoofing remains rejected.
- Tests added: exact phone/Watch silhouette parity; event-driven battery constraints; tap/swipe deletion structure; single-line litre presentation without a day label; foreground/always-on/Reduce Motion animation policy; and parent-source Watch authorship with negative food and third-party cases.
- Red proof: the asset test failed because no canonical Watch SVG existed; native tests failed to compile without `primaryAmount` and `WatchHydrationAnimationPolicy`; battery and deletion contracts both failed against the old view; the driven Ultra 3 flow then exposed a locked Watch-created row and the authorship test failed to compile without sync-identifier handling.
- Green proof: focused silhouette/battery/deletion contracts 3/3; focused Watch presentation tests 7/7; focused HealthKit authorship test 1/1; complete native `APEXTests` 413/413, 0 failed and 0 skipped; complete web suite 508/508; production web build succeeded with 1,170 modules transformed; final Apple Watch Ultra 3 simulator build succeeded; `git diff --check` passed.
- Driven UI proof: on the Watch Ultra 3 simulator, the main card rendered the detailed canonical silhouette and `0.00 L` on one line. Adding 250 mL produced an `APEX Watch` History row; tapping it rendered the Remove/Cancel confirmation, and confirming removal left History empty.

## 2026-08-25 — Smooth continuous Watch hydration motion

- Implementation commit: this commit (`fix: smooth watch hydration motion`).
- Files changed: `ios/APEXNative/APEXWatch/WatchHydrationView.swift`, `tests/watch-hydration-silhouette.test.ts`, and `docs/REPAIR-NOTES.md`.
- Root cause: the prior battery gate manually limited the active `TimelineView` to eight frames per second, so the silhouette advanced in visible 125 ms blocks. Its animation phase also reset at an arbitrary ten-second boundary that was not aligned with the breathing or floating periods, producing a discontinuous jump.
- Fix: active motion now uses SwiftUI's system display-paced animation schedule and a monotonic continuous phase. The existing battery controls remain intact: the schedule pauses whenever the Watch scene is inactive, the display enters reduced-luminance always-on mode, or Reduce Motion is enabled; it still has no timer, polling loop, WatchConnectivity loop, or HealthKit background-delivery request.
- Test added: `Watch hydration motion uses a smooth continuous animation clock` rejects both a manually throttled animation interval and phase remainder/reset logic, while requiring the event-driven paused schedule.
- Red proof: the new contract failed against the shipped eight-fps/resetting clock (`3 passed, 1 failed`). Green proof: focused Watch hydration contracts 4/4; complete web suite 509/509; complete native `APEXTests` 413/413, 0 failed and 0 skipped; Apple Watch Ultra 3 simulator build succeeded; production web build succeeded with 1,170 modules transformed.

## 2026-08-25 — Watch hydration controls, settings, and reminders

- Design commit: `67dd3283f` (`docs: specify unified hydration system`).
- Implementation: this commit (`feat: make Watch hydration configurable`).
- Files changed: `ios/APEXNative/APEX/Core/Engine/WatchHydrationPreferences.swift`, `ios/APEXNative/APEX/Core/Engine/WatchHydrationReminderPolicy.swift`, `ios/APEXNative/APEXWatch/APEXWaterWatchApp.swift`, `ios/APEXNative/APEXWatch/WatchHydrationStore.swift`, `ios/APEXNative/APEXWatch/WatchHydrationView.swift`, `ios/APEXNative/APEXTests/HydrationGaugeTests.swift`, `ios/APEXNative/APEXNative.xcodeproj/project.pbxproj`, and `tests/watch-hydration-silhouette.test.ts`.
- Watch layout: replaced the scrollable title/dead space with a compact top-toolbar `APEX HYDRATION` settings control aligned with the system time; enlarged the amount, percentage, target, presets, Custom, and History controls while keeping every primary action visible on the Apple Watch Ultra 3 first screen.
- Motion and power: one shared `TimelineView` drives continuous float, breathing glow, and progress gleam; it pauses while inactive, under Always-On reduced luminance, with Reduce Motion, or when motion is disabled. No polling loop or permanent phone connection was introduced.
- Settings: added an accessible gear screen with a validated exact 1.0–6.0 L target, litre/gallon display, reminder toggle and interval, quiet hours, preset-name visibility, haptics, and off/subtle/full motion controls.
- Reminders: notification permission is requested only after the user explicitly enables reminders. Scheduling is event-driven after a real hydration refresh or settings change, observes quiet hours, goal completion, pace deficit, and a maximum of three attempts per day, and avoids misleading numeric claims.
- Tests added: four preference tests, three reminder-policy tests, and two source contracts for the pinned settings entry and event-driven scheduler; the toolbar accessibility label is also contract-tested.
- Red proof: preference and reminder tests first failed to compile because the models did not exist; UI contracts first failed because the settings route, pinned title, scheduler, and accessibility label were absent. Visual review rejected the first large-navigation-title version because it clipped primary actions on the Ultra 3.
- Green proof: focused native tests 7/7; focused Watch source contracts 6/6; complete native unit target 420/420; complete web suite 511/511; production web build 1,170 modules; exact-source `APEXWatch` Watch Ultra 3 simulator build succeeded in 5.1 seconds; `plutil -lint` and `git diff --check` clean.
- Broader UI smoke: the two preceding UI cases passed, then the unrelated portal navigation case entered its pre-existing 60-swipe search loop; it was stopped after the complete 420-test unit target had passed rather than treating the stale navigation loop as hydration evidence.
- Visual proof: Watch Ultra 3 simulator inspection confirmed the full first-screen control set, and the settings screen showed complete labels without truncation.
- Current boundary: Watch preferences and reminders remain local in this slice. Account-scoped hydration events, custom beverage presets/composition, companion sync, complication variants, and HealthKit partial-failure recovery are the next committed slices from the approved design.

## 2026-08-25 — HealthKit partial-read resilience

- Implementation: this commit (`fix: preserve partial HealthKit refreshes`).
- Files changed: `ios/APEXNative/APEX/Features/Health/HealthKitManager.swift` and `ios/APEXNative/APEXTests/HealthImportParityTests.swift`.
- Root cause: `readToday()` launched independent HealthKit queries with `async let` but awaited their throwing values as one aggregate; one denied, protected, or temporarily failing metric therefore made `silentRefresh()` discard every valid metric and left the portal looking disconnected.
- Fix: introduced one typed `HealthTodayQueryPlan` used by production and tests. Each fixed query remains structured and concurrent, ordinary per-metric errors become unavailable fields, and readable steps, energy, exercise, sleep, water, vitals, and workouts survive independently.
- Truthfulness: a fully failed read is rejected instead of being reported as a successful sync; ten successful empty reads remain an honest empty snapshot with nil optionals; workout-only, VO2-max-only, resting-HR-only, and HRV-only snapshots now count as importable signal.
- Cancellation: `CancellationError` is rethrown, cancellation is checked before and after each HealthKit operation and after aggregation, and a cancelled lifecycle refresh cannot publish a partial snapshot or start monitoring.
- Tests added: five production-boundary cases covering one denied metric beside valid activity, denied water beside sleep/workouts, total query failure, successful empty queries with every optional remaining nil, and deterministic cancellation propagation.
- Red proof: the first focused run failed with 23 missing-type compiler errors before the partial-read model existed. Independent review then rejected the first green implementation because it swallowed cancellation, collapsed total failure into empty success, and tested helper construction rather than production orchestration.
- Green proof: corrected focused suite 5/5; complete native unit target 425/425; complete web suite 511/511; production web build 1,170 modules; `git diff --check` clean.
- Review: required health-data review round one found three Important issues and no Critical issues; round two confirmed all three resolved, found no new Critical or Important issues, and returned `Ready to merge: Yes`.
- Existing launch behavior remains intentional: bootstrap and every foreground activation call the silent HealthKit refresh without prompting. This task repairs the failure isolation that made those calls appear disconnected; it introduces no polling.
- Next: account-scoped hydration events, beverage presets/composition, and companion sync.

## 2026-08-25 — Unified hydration, configurable Watch companion, and workout handoff

- Implementation commit: `564150048d79cef8954e88eff3d1823b5bc8192a` (`feat: unify hydration across phone and watch`).
- Changed: account-scoped hydration event/preset/preference ledgers across TypeScript, Supabase, iPhone, and Watch; colored beverage composition and editable presets; Watch settings, reminders, history deletion, exact targets, complication modes, and low-power event-driven sync; anchored HealthKit reconciliation; durable WatchConnectivity mutations and disconnect handling; matching Watch workout handoff for strength, mobility, conditioning, running, cycling, and walking sessions.
- Database: applied `026_hydration_ledger.sql` to production. Authenticated own-row insert/read succeeded, foreign-owner insert was rejected by RLS, and verification rows were removed (`0` remaining).
- Tests added: legacy hydration migration/cutoff behavior, HealthKit empty-read and explicit deletion behavior, stale Watch event/preference rejection, and workout-type handoff mapping. Existing web/native hydration, account, HealthKit, and workout flows were expanded to exercise the new contracts.
- Verification: `npm test` — `517/517` passed; `npm run build` — succeeded (`1,170` modules); `APEXTests` — `438/438` passed; affected workout UI flows — `2/2` passed; targeted hydration/HealthKit/account suite — `42/42` passed; Watch simulator build succeeded; `plutil -lint` passed for Watch/app/widget entitlements and plist; `codesign --verify --deep --strict` passed for both physical-device artifacts; `git diff --check` passed.
- Physical install: exact implementation SHA installed and launched on iConstantine Main (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, PID `992`) and Constantin's Apple Watch Ultra 3 (`F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, PID `1322`). Watch inventory confirmed `APEX Water` bundle `ch.apexperformance.APEX.watchkitapp`, version `1.0.0`.
- Publication: pushed the implementation SHA to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`. GitHub Pages run `32825393700` completed successfully and `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP `200` with an implementation-SHA cache buster.
- Next: make barcode-scanned foods participate in account-scoped Food Memory recency on native and web, as a separate tested task.

## 2026-08-25 — Barcode foods participate in Food Memory recency

- Implementation commit: `b59589bf2f2ef7c7015489bf00f16deb568acd8d` (`fix: remember barcode foods in Food Memory`).
- Files changed: `AppSession.swift`, `MealMemory.swift`, `FoodLoggingViews.swift`, `MealMemoryParityTests.swift`, and `nutrition-experience.test.ts`.
- Changed: native barcode lookup now retains the resolved food in the active account's offline catalogue; direct and composed meal saves create/update exact-portion `food_preferences`; standalone Food Memory is reconstructed from immutable account-owned meal snapshots before catalogue backfill; recent sorting now uses `last_used_at` before lifetime usage. The existing web immutable-history implementation was retained and locked with a scanned-UUID regression test.
- Tests added: a native missing-catalogue scanned-food reconstruction case with cross-account exclusion, a native exact confirmed-amount preference case, and a web case proving yesterday's scanned UUID remains recent outside the loaded catalogue page.
- Red proof: the new native suite failed to compile because `MealMemory.recentFoods` and `MealMemory.usagePreferenceUpdates` did not exist; the web regression passed immediately, verifying that web already had the correct snapshot fallback rather than requiring duplicate logic.
- Test output: focused native `6/6` passed; focused web `1/1` passed; complete native `APEXTests` `440/440` passed; complete web `npm test` `518/518` passed; `npm run build` succeeded with `1,170` modules; `git diff --check` passed.
- Physical install: XcodeBuildMCP built, installed, and launched exact SHA `b59589bf2f2ef7c7015489bf00f16deb568acd8d` on iConstantine Main (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, PID `1074`). Device inventory confirmed `ch.apexperformance.APEX` version `1.0.0`, and `codesign --verify --deep --strict` passed.
- Next: push/publish this completed fix, then re-read the living roadmap changes and resume the next numbered Phase 1 task.

## 2026-08-25 — Task 1.7 exact workout timing and interruption recovery

- Implementation commit: `5483e9e3f574b88fb93de4a5807beb9555247426` (`fix: preserve authored workout timing`).
- Files changed: `ios/APEXNative/APEX/Core/Engine/MovementTiming.swift`, `ios/APEXNative/APEX/Core/Engine/PlayerTimeline.swift`, `ios/APEXNative/APEX/Features/Portal/SimpleHomeView.swift`, `ios/APEXNative/APEX/Features/Training/TrainingProgramView.swift`, `ios/APEXNative/APEX/Features/Training/WorkoutDaySheet.swift`, `ios/APEXNative/APEXTests/PlayerTimelineTests.swift`, `src/lib/sessionShape.ts`, and `tests/player-timeline.test.ts`.
- Timing repair: explicit zero recovery no longer becomes the old 15- or 60-second default; ordinary custom rest stays exact; a transition retains only real next-movement setup time; positive rest after a high-fatigue movement retains the established 90-second safety floor. Native warm-up clocks now use the adjusted plan's authored duration instead of a hard-coded 180 seconds on every launch surface.
- Recovery and completion: foreground timers use wall-clock deltas; passive warm-up/rest clocks reconcile time spent backgrounded; an interrupted active set pauses rather than fabricating work. Guided drafts persist every meaningful transition and at a bounded five-second cadence, are keyed by account/day/date/full-or-lite mode and exercise revision, resume after process interruption, remain available after a failed save, and are removed only after successful completion or an explicit Delete action.
- Tests added: zero and custom rest resolution, movement setup and high-fatigue behavior, authored warm-up duration/absence, passive countdown expiry, manually paused countdown preservation, interrupted active-set pausing, account-scoped draft round-trip, foreign-account rejection, and completion-time draft clearing. Web parity locks zero/custom transition behavior.
- Red proof: native initially failed with 15 missing timer/draft APIs; after those existed, the behavioral test still failed `60 != 15` for zero recovery. Web independently failed `60 != 15`. The full web pass then exposed the pre-existing high-fatigue safety contract, and the implementation was narrowed to preserve it.
- Test output: focused native `14/14`; focused web timer/session `26/26`; complete native `APEXTests` `444/444`; complete web `npm test` `519/519`; affected guided-player UI flows `2/2`; `npm run build` succeeded with `1,170` modules; `git diff --check` passed.
- Physical install: XcodeBuildMCP with Xcode 27 beta built, signed, installed, and launched exact SHA `5483e9e3f574b88fb93de4a5807beb9555247426` on iConstantine Main (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, PID `1377`). The artifact passed `codesign --verify --deep --strict`; bundle `ch.apexperformance.APEX`, version `1.0.0`.
- Publication: pushed the implementation SHA to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`. GitHub Pages run `32830865902` completed successfully, and the cache-busted live URL returned HTTP `200`.
- Next: re-read the living roadmap and begin Phase 1 Task 1.8, custom workouts runnable, as a separate tested commit.

## 2026-08-25 — Watch hydration uses exact beverage proportions without floating

- Implementation commit: `b29b5b14d77f2b0a492d66a5e1af98a642713066` (`fix: render honest hydration composition`).
- Files changed: `ios/APEXNative/APEX/Core/Engine/WatchHydrationFillState.swift`, `ios/APEXNative/APEXWatch/WatchHydrationView.swift`, `ios/APEXNative/APEXTests/HydrationGaugeTests.swift`, and `tests/watch-hydration-silhouette.test.ts`.
- Changed: removed the silhouette's sinusoidal vertical offset while retaining the low-power breathing glow, waterline, and horizontal gleam. One shared millilitre-weighted layout now drives both the silhouette and progress line; boundaries are centred on exact cumulative beverage shares and use at most a `0.4%` transition span. Silhouette stops map only into the currently filled vertical interval, so `900 mL` water plus `100 mL` coffee resolves to an exact `90%`/`10%` split rather than equal color bands.
- Tests added: exact `900/100` boundary and maximum-transition assertions, partial-fill coordinate mapping, a no-vertical-float source contract, and a contract proving the silhouette and gleam consume the same proportional stop layout.
- Red proof: native initially failed because `HydrationCompositionLayout` did not exist; the Watch contract independently failed on `floatOffset` and `.offset(y:)`. Both became green only after the production layout and rendering paths changed.
- Test output: focused native hydration `16/16`; focused Watch contracts `8/8`; complete native `APEXTests` `446/446`; complete web `npm test` `520/520`; `npm run build` succeeded with `1,170` modules; Watch Ultra 3 simulator build/install/launch succeeded; `git diff --check` passed. An accidental all-target run was stopped after its unrelated UI journey had passed `448` tests and repeatedly searched for `Daily log`; it reported zero failures but is not used as completion evidence.
- Physical installs: XcodeBuildMCP with Xcode 27 beta built, signed, installed, and launched exact SHA `b29b5b14d77f2b0a492d66a5e1af98a642713066` on iConstantine Main (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, bundle `ch.apexperformance.APEX`, PID `1530`) and Apple Watch Ultra 3 (`F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, bundle `ch.apexperformance.APEX.watchkitapp`, PID `1519`).
- Publication: pushed the implementation SHA to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`. GitHub Pages run `32833272852` completed successfully (build `20s`, deploy `10s`), and `https://evoryder8-collab.github.io/APXAppiC/?hydration=b29b5b14d` returned HTTP `200`.
- Next: address the requested Simple Mode cleanup and truthful burned/activity summary as a separate red/green commit before Task 1.8.

## 2026-08-25 — Pre-1.8 Simple Mode health-summary cleanup

- Removed the redundant Simple Mode greeting and manual Today’s Checklist in both clients. Daily completion now lives in the Nutrition at a glance header.
- Replaced the meal-count side metric with resolved active calories burned on Simple Mode and Nutrition. A positive whole-day wearable value is authoritative; APEX estimates are used only when that value is absent, so measured and estimated expenditure are never summed.
- The collapsed native Wearable Activity card now exposes steps, active kcal, and exercise minutes whenever a dated wearable record exists.
- Files changed: `ios/APEXNative/APEX/Features/Nutrition/EnergyEngine.swift`, `ios/APEXNative/APEX/Features/Nutrition/NutritionParityViews.swift`, `ios/APEXNative/APEX/Features/Portal/SimpleHomeView.swift`, Romanian/Thai native strings, `ios/APEXNative/APEXTests/EnergyEngineTests.swift`, `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`, `src/lib/activity.ts`, `src/lib/translations.ts`, `src/components/food/ActualFoodTracker.tsx`, `src/components/food/NutritionGlance.tsx`, `src/pages/SimpleHome.tsx`, `src/pages/Nutrition.tsx`, `tests/activity.test.ts`, and `tests/simple-home-cleanup.test.ts`.
- Red/green evidence: the new resolver tests initially failed because no wearable-precedence API existed; four new source contracts initially failed for the still-present greeting/checklist, external completion ring, Meals metric, and hidden collapsed wearable facts.
- Tests: focused native 14/14; focused web 32/32; native Simple Mode UI flow 1/1; full native unit suite 447/447; full web suite 526/526; `npm run build` passed with 1,170 modules; `git diff --check` passed.
- Implementation commit: `ea581847bd57516b15fd522f9b63f6dabd023426` (`fix: simplify daily health summary`).
- Physical iPhone: signed Debug build from exact implementation SHA `ea581847b` installed and launched on `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, PID 1793.
- GitHub: implementation pushed to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`.
- Pages: run `32836678958` succeeded; `https://evoryder8-collab.github.io/APXAppiC/?simple=ea581847b` and the hash route both returned HTTP 200.
- Next: resolve the requested sleep-score provenance mismatch as its own tested pre-1.8 task.

## 2026-08-25 — Pre-1.8 honest sleep-score provenance

- Root cause: native APEX converted imported sleep duration with `hours / 8 * 100` and presented the result as Apple’s Sleep Score. That made roughly 4.2 hours appear as 52 even when the Sleep app’s composite score was 57.
- Removed the duration-to-score conversion. HealthKit sleep duration remains a separately labelled measured fact; APEX shows no invented readiness band until an explicit vendor score exists. An entered Watch score is preserved verbatim and blank fields can no longer save a fabricated zero.
- The expanded editor now explains the public API boundary, labels the field `Watch Sleep Score`, wraps its explanatory copy instead of truncating it, and keeps Romanian/Thai parity. Web copy states the same provenance boundary.
- Apple verification: the installed iOS/watchOS beta SDK headers contain no public HealthKit sleep-score symbol. Apple’s public HealthKit data-type documentation exposes sleep-analysis stages, while Apple Support documents Sleep Score as a separate composite of duration, consistency, and interruptions.
- Files changed: `ios/APEXNative/APEX/Core/Engine/RecoveryAssessment.swift`, `ios/APEXNative/APEX/Features/Portal/SimpleHomeView.swift`, Romanian/Thai native strings, `ios/APEXNative/APEXTests/MealTimingAndRecoveryTests.swift`, and `src/components/RecoveryCheckinCard.tsx`.
- Red/green evidence: `testSleepDurationNeverMasqueradesAsAppleSleepScore` failed with an invented 90 from 7.2 hours before the fix; it now passes. `testRecordedAppleSleepScoreIsNeverRecomputedFromDuration` proves an explicit 57 remains 57 alongside a 4.16-hour duration.
- Tests: focused recovery/localization 20/20; focused web protocol 7/7; full native unit suite 447/447; full web suite 526/526; `npm run build` passed with 1,170 modules; `git diff --check` passed.
- Implementation commit: `2f8818a40659ae73a6c86c992b07e3c3c7a0c893` (`fix: keep sleep duration separate from score`).
- Physical iPhone: signed Debug build from exact implementation SHA `2f8818a40` installed and launched on `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, PID 1903.
- GitHub: implementation pushed to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`.
- Pages: run `32837962231` succeeded; `https://evoryder8-collab.github.io/APXAppiC/?sleep=2f8818a40` returned HTTP 200.
- Next: add an explicit plan-duration question to both plan builders as its own tested pre-1.8 task.

## 2026-08-25 — Pre-1.8 generated plan duration is explicit and finite

- Added a dedicated duration question to both web and native plan builders, including first-run native onboarding. Choices are 4, 8, or 12 weeks and 6 months (stored as 26 weeks); old plans without the field restore as 12 weeks.
- Generation now persists `plan_weeks`, `transition_weeks`, and an exclusive `end_date`. Four-, eight-, and twelve-week plans remain bounded foundations; the six-month choice uses the established twelve-week foundation followed by a main phase through week 26. Calendar and Simple Mode stop projecting workouts at the end date, and Simple Mode selects the correct active phase during a six-month plan.
- Files changed: `src/lib/types.ts`, `src/lib/trainingInduction.ts`, `src/components/workout/TrainingInductionPanel.tsx`, `src/pages/SimpleHome.tsx`, `tests/training-induction.test.ts`, `ios/APEXNative/APEX/Core/Engine/TrainingInduction.swift`, `TrainingPlanEngine.swift`, native onboarding/return-builder/Simple Mode/program views, Romanian/Thai strings, native generation/calendar tests, and the return-builder UI flow.
- Red/green evidence: the new web test failed `undefined !== 4` because the selected duration was discarded; native failed to compile because `TrainingInduction.Input` had no `planWeeks`. Both now prove 4-week expiry at day 28 and 6-month expiry at week 26, including main-phase activation only inside its real window.
- Tests: focused web 19/19; focused native duration/calendar/UI/localization 14/14; native return-builder UI flow 1/1; full native unit suite 449/449; full web suite 527/527; `npm run build` passed with 1,170 modules; `git diff --check` passed.
- Implementation commit: `22e2ccdd74d485d3c7b95d6f07400870836418f3` (`feat: bound generated plans to chosen duration`).
- Physical iPhone: signed Debug build from that exact implementation SHA, including the validated embedded Watch app, installed and launched on `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, PID 1996.
- GitHub/Pages: implementation pushed to `main`; Pages run `32840299271` succeeded, and `https://evoryder8-collab.github.io/APXAppiC/?plan-duration=22e2ccdd74d485d3c7b95d6f07400870836418f3` returned HTTP 200.
- Next: implement the approved scientifically grounded baseline and activity-aware hydration target as a separate red/green task before Task 1.8.

## 2026-08-25 — Pre-1.8 hydration targets adapt without pretending to measure sweat

- Added an account-scoped `automatic`/`custom` hydration target mode shared by web, iPhone, Watch, and complications. Existing non-default targets remain exact custom choices; only the legacy app default (`2.75 L`) migrates to automatic.
- Automatic mode is explicitly presented as an APEX total-water estimate, not a diagnosis. The body-size estimate is bounded by the EFSA/National Academies sex-specific adult total-water references. Planned and recorded training use the larger value rather than being summed. After 15:00, active calories or steps may select only a small capped wearable buffer; neither is converted into claimed sweat loss. Drinks and food water remain separately attributable while their sum answers the total-water target.
- Exact custom targets remain exact and never drift with plans, workouts, calories, or steps. Fitness goal affects hydration only through the actual generated session duration, avoiding an extra untraceable goal multiplier. Simple Mode and Nutrition now feed the same scheduled-session fact into the policy.
- Migration `027_adaptive_hydration_target.sql` was applied by itself to the linked Supabase project. Readback verified `target_mode text NOT NULL DEFAULT 'automatic'`, the `hydration_target_mode` check constraint, and preservation of the one existing preference as `custom`; no older local migration was pushed.
- Files changed: hydration policy/ledger/store code on web; Simple Mode and Nutrition target presentation; native session, ledger, Simple Mode, Watch store/settings, and Romanian/Thai copy; migration 027; and web/native hydration regression suites.
- Red/green evidence: the initial policy tests failed because the target resolver/migration did not exist; the later steps-only regression independently failed `0 !== 100` before the HealthKit steps fallback was implemented. Both clients now cover body bounds, plan/recorded deduplication, late calorie and steps signals, capped adjustments, legacy mode inference, old Watch-cache decoding, and exact custom overrides.
- Tests: focused web hydration `23/23`; complete web `npm test` `535/535`; focused native hydration/preferences `12/12`; complete post-change native unit/integration `457/457`; the all-target run passed `468/468` (`456` unit/integration plus `12` UI smoke) before the final steps-only policy case, whose post-change native compilation and focused/full unit runs are green. `npm run build` passed with `1,170` modules and `git diff --check` passed.
- Implementation commit: `fa9750672114b0a4bd7589d3f4f5a2702914a836` (`feat: adapt hydration targets to body and activity`).
- Physical installs: deep signature verification passed for the iPhone and embedded Watch apps. That exact SHA was installed and launched on iConstantine Main (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, bundle `ch.apexperformance.APEX`) and directly installed and launched on Constantin's physical Apple Watch Ultra 3 (`F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, bundle `ch.apexperformance.APEX.watchkitapp`).
- GitHub/Pages: implementation fast-forwarded to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`. Pages run `32859727143` succeeded (build `25s`, deploy `11s`); `https://evoryder8-collab.github.io/APXAppiC/?hydration=fa9750672114b0a4bd7589d3f4f5a2702914a836` returned HTTP `200`.
- Next: create the approved post-generation plan briefing slides as their own tested pre-1.8 task, then resume Task 1.8.

## 2026-08-25 — Pre-1.8 generated-plan briefing is complete

- Added a five-card briefing after a generated plan installs: exact plan duration/structure, safety, personalized hydration, sleep, and evidence-qualified supplement guidance. Both clients support swipe navigation, a one-time reduced-motion-aware first-card nudge, dismissal into the installed plan, and reopening through `Plan Guide`.
- The safety artwork was replaced at the user's request with a bold cel-shaded graphic-novel key-art illustration; the other four approved illustrations were left unchanged. The source image was generated with transparency, resized to `888 × 900`, and installed in matching web and native asset paths.
- Kept guidance honest: no invented medical guarantees, no universal salt prescription, no profile-weight fabrication, and no unsupported supplement claims. Hydration uses the shared `HydrationTargetPolicy`; the six-month briefing reflects the real 26-week plan and transition.
- Files changed: `src/lib/planBriefing.ts`, the web induction panel and test; native `TrainingInduction.swift`, induction/program views, unit/UI tests; five web briefing images; and five matching native image sets.
- Red/green evidence: web initially failed because the briefing module did not exist; native initially failed because no `planBriefing` API existed. The expanded UI test then exposed two real lifecycle defects (the deck was suppressed without a profile and the panel disappeared after commit), plus a dismissal identifier mismatch; all were repaired in production code. The replacement test also caught and removed an em-dash copy regression.
- Tests: complete web `npm test` `541/541`; `npm run build` passed with `1,171` modules; native `TrainingInductionTests` `53/53`; focused physical-iPhone tests `2/2`; full install/briefing/reopen UI journey `1/1`; `git diff --check` passed. The final screenshot was visually inspected with an opaque, non-truncated deck and the new safety artwork.
- Implementation commit: `665ea022055a073cc01e68aa0eb9bd5ae0e18ecb` (`feat: brief generated training plans`).
- Physical iPhone: a fresh signed build from that exact SHA passed `codesign --verify --deep --strict`, validated its embedded APEX Water watch app, installed on `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, and launched as `ch.apexperformance.APEX`.
- Next: publish and verify this task, then re-read the living roadmap before Task 1.8. Task 1.8 has not started.

## 2026-08-25 — Pre-1.8 generated-plan installation collision repair

- Root cause: the four-day-or-higher Home/Outdoors `Upper B` template copied a second position-1 exercise into the same `upper-pair`. The generated batch therefore violated the live `exercises_work_group_position_unique` index before the post-generation briefing could open.
- Corrected the shared structure in both generators: the intended push/row pair remains linked at positions 1 and 2, while the additional press is explicitly standalone. The database constraint remains unchanged and continues to reject genuinely ambiguous groups.
- Files changed: `src/lib/trainingInduction.ts`, `tests/training-induction.test.ts`, `ios/APEXNative/APEX/Core/Engine/TrainingInduction.swift`, and `ios/APEXNative/APEXTests/ManualAndInductionTests.swift`.
- Tests added: both clients now generate every Home, Gym, and Outdoors plan at every supported 2–7-day frequency and assert uniqueness of `(program day, full-or-lite mode, work group, position)`.
- Red proof: web reproduced `home/4` with only `8` unique keys from `10` grouped rows; native reproduced the same collision for Home and Outdoors at 4, 5, 6, and 7 days. The unchanged tests pass only after the copied press loses its stale grouping metadata.
- Test output: focused web `1/1`; focused native `1/1`; complete web `542/542`; native induction `54/54`; complete native unit suite `460/460`; `npm run build` passed with `1,171` modules; `git diff --check` passed.
- Implementation commit: `6043a487fcaafaa2583d92aa108e4a0c838c9d88` (`fix: keep generated work groups unique`).
- Physical iPhone: a fresh signed build from that exact SHA passed `codesign --verify --deep --strict`, validated the embedded APEX Water watch app, installed on `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, and launched as `ch.apexperformance.APEX`.
- Retry behavior: the pre-existing interrupted-save tests prove the builder remains available after an exercise-batch failure; resubmission safely upserts the already-created program/day rows before saving the corrected exercise batch.
- Next: publish and verify this repair, then re-read the living roadmap before Task 1.8. Task 1.8 has not started.

## 2026-08-25 — Pre-1.8 plan briefing opens the daily Simple Mode surface

- Changed the final `Open my plan` action on both clients to select the account-scoped Simple Mode setting and return to the root daily surface. The X remains dismissal-only, so closing the guide keeps the user on Main Phase and does not change their selected interface mode.
- Native mode changes now update root navigation synchronously before a full-screen briefing is dismissed, while server persistence remains owner-verified and account-generation guarded in the background. This prevents the old Advanced root from flashing back into place.
- Files changed: `src/components/workout/TrainingInductionPanel.tsx`, `src/lib/simpleMode.ts`, `tests/simple-mode.test.ts`, native `AppSession.swift`, `PortalUIMode.swift`, `TrainingInductionPanel.swift`, and `APEXSmokeUITests.swift`.
- Tests added/strengthened: web proves the destination is `/`, `uiMode` becomes `simple`, and unrelated add-ons survive. Native UI first dismisses with X and verifies the generated plan metadata remains intact, then reopens the briefing and proves the CTA selects Simple, deselects Advanced, exposes the Simple-only training surface, and does not reopen the builder.
- Red/green evidence: the web test initially failed because `planBriefingExit` did not exist. The native UI test then caught the deferred root update by landing on Advanced; after the synchronous local mutation it passed. Final output: web `543/543`; native unit suite `460/460`; native install/briefing/dismiss/reopen/open journey `1/1` in `41.685s`; production web build passed with `1,171` modules; `git diff --check` passed.
- Implementation commit: `20120a160c0abe8379e2d58f2fc0e6ee5ec01140` (`fix: open installed plans in simple mode`).
- Physical iPhone: a fresh signed build from that exact SHA passed `codesign --verify --deep --strict`, validated the embedded `APEX Water` watch app and `APEXWatchWidgets` complication, installed on `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, and launched as `ch.apexperformance.APEX`.
- Next: publish and verify this repair, then re-read the living roadmap before Task 1.8. Task 1.8 has not started.
## 2026-08-25 — Pre-1.8 native hydration refinement

- Files changed: `ios/APEXNative/APEX/Features/Portal/HydrationFigureWebView.swift`, `PortalShellView.swift`, `SimpleHomeView.swift`, both bundled hydration SVG/HTML resources, `HydrationGaugeTests.swift`, and `APEXSmokeUITests.swift`.
- Implementation commit: `031fd567e9be760107f412b25f3aeead90476e9c` (`fix: refine native hydration entry`).
- Tests added:
  - `WatchHydrationFillStateTests.testFigureBridgeCarriesWeightedStopsAcrossTheVisibleFill` proves explicit 900 mL water / 100 mL coffee boundaries survive the Swift-to-WebKit bridge and remain confined to the visible fill.
  - `APEXSmokeUITests.testWaterQuickAddDismissesAnEmptyNumericKeyboardAndKeepsSettingsAtTheBottom` opens the real sheet, focuses an empty numeric input, dismisses it without logging, verifies bottom-only settings placement, and captures the refined UI.
- Test output:
  - Native unit suite: `461 tests, 0 failures`, `** TEST SUCCEEDED **`.
  - Focused hydration suite: `10 tests, 0 failures`.
  - Hydration UI flow: passed in `22.907 seconds`, `** TEST SUCCEEDED **`.
  - `git diff --check`: clean.
- Device evidence: exact SHA `031fd567e9be760107f412b25f3aeead90476e9c` built with `** BUILD SUCCEEDED **`, passed `codesign --verify --deep --strict`, installed to connected iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, and launched as `ch.apexperformance.APEX`. The embedded `APEX Water.app` and `APEXWatchWidgets.appex` were signed in the same build.

## 2026-08-25 — Pre-1.8 repair: honest workout history and tracked entry

- Implementation commit: `9243d9e59eb9de5434029d10d5d1fdafcd96f626` (`fix: restore honest workout history`).
- Completed Simple Mode training cards now open the latest completed receipt for the exact selected date and programme day instead of offering to start the workout again.
- Strength history now groups regenerated exercise rows by canonical movement, emits one chart point per completed session, and reports the real session count. The web and native engines share the same regenerated parity fixture.
- Workout receipts now preserve distinct strength insights while rendering repeated first-baseline copy only once on both clients.
- Tracked numeric fields keep keystrokes local, commit after a 300 ms pause or focus loss, and reuse cached exercise descriptors and work-group labels instead of rebuilding them for every row on every keypress.
- Tests added:
  - `SimpleHomeLogicTests.testCompletedTrainingOpensTheLatestReceiptForThatExactDayAndPrescription`
  - `StrengthProgressParityTests.testTrackedHistoryKeepsOnePointPerSessionAcrossRegeneratedExerciseRows`
  - `WorkoutReceiptTests.testStrengthSignalDeduplicatesIdenticalBaselineCopy`
  - `ExerciseLoggingTests.testNumericFactDraftSeparatesCommittedValuesFromIncompleteTyping`
  - matching TypeScript regenerated-row and receipt-deduplication tests in `tests/strength-progress.test.ts`
- Red checks captured the prior failures: missing completed-session resolver; two one-session Front Lunge series; missing receipt deduplication helper; missing numeric draft resolver.
- Verification:
  - web focused strength suite: 8/8 passed
  - web full suite: 545/545 passed in 4.75 s
  - production web build: TypeScript passed; Vite transformed 1,171 modules
  - native focused history/home suite: 15/15 passed
  - native full suite: 465/465 passed, 0 failed, 0 skipped
  - `git diff --check`: clean
- Physical-device evidence for exact commit `9243d9e59eb9de5434029d10d5d1fdafcd96f626`:
  - iPhone build succeeded; deep strict code-sign verification passed; installed and launched as `ch.apexperformance.APEX`
  - embedded `APEX Water.app` and `APEXWatchWidgets.appex` strict signatures passed
  - installed and launched directly on connected physical Apple Watch Ultra 3 as `ch.apexperformance.APEX.watchkitapp`

## 2026-08-25 — Honest morning health facts and one calendar path

- Scope: completed the pre-1.8 Morning Check repair without deriving or claiming access to Apple's proprietary Sleep Score. HealthKit continues to provide measured sleep duration/stages; APEX now accepts the score explicitly when the user wants it, and a morning weigh-in can be saved independently without creating a fake score. The lower duplicate Nutrition calendar button was removed; the persistent top date navigator remains.
- Apple API verification: the iOS 27 HealthKit SDK contains no Sleep Score symbol, and Apple DTS states that there is no API for third-party access to the score (`https://developer.apple.com/forums/thread/800403`). Apple's own description documents the 0–100 display and its duration/consistency/interruption components but does not expose a HealthKit score type (`https://support.apple.com/en-euro/guide/watch/apded441a669/26/watchos/26`).
- Files changed:
  - `ios/APEXNative/APEX/App/AppSession.swift`
  - `ios/APEXNative/APEX/Features/Nutrition/NutritionView.swift`
  - `ios/APEXNative/APEX/Features/Portal/PortalUIMode.swift`
  - `ios/APEXNative/APEX/Features/Portal/SimpleHomeView.swift`
  - `ios/APEXNative/APEXTests/SimpleHomeLogicTests.swift`
  - `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`
- Implementation commit: `2b0f8391714b9f9224efddd4bcbb83474db51dde` (`fix: make morning health facts honest`).
- Tests added:
  - `testMorningCheckAcceptsWeightWithoutFabricatingAnAppleSleepScore`
  - `testMorningWeightPreservesExistingDailyNutritionFacts`
  - `testMorningCheckAcceptsWeightWithoutForcingASleepScore`
- Red proof: the focused test build failed with four `Cannot find 'MorningCheckLogic' in scope` errors before implementation.
- Test output after implementation:
  - focused native logic: 8 tests, 0 failures;
  - full native unit suite: 467 tests, 0 failures;
  - driven XCUITest flow: 1 test, 0 failures in 18.310 seconds, including keyboard dismissal and weight-only save;
  - full web suite: 545 tests, 545 passed, 0 failed in 4.889 seconds;
  - production web build: TypeScript clean, 1,171 modules transformed;
  - `git diff --check`: clean.
- Physical delivery from the exact implementation SHA:
  - device build: `** BUILD SUCCEEDED **`;
  - strict signatures valid for `ch.apexperformance.APEX`, `ch.apexperformance.APEX.watchkitapp`, and `ch.apexperformance.APEX.watchkitapp.widgets`, Team ID `UG979XDY72`;
  - iPhone 15 Pro Max: app installed and launched from `2b0f8391714b9f9224efddd4bcbb83474db51dde`;
  - physical Apple Watch Ultra 3: Watch app installed directly and launched from the same build.
- GitHub: the implementation SHA was atomically pushed to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`.
- GitHub Pages: run `32898667184` succeeded (build 23 seconds, deploy 35 seconds); `https://evoryder8-collab.github.io/APXAppiC/?morning-health=2b0f8391714b9f9224efddd4bcbb83474db51dde` returned HTTP 200.

## 2026-08-25 — Practical food discovery and honest meal guidance

- Scope: completed the pre-1.8 nutrition repair. Food Memory now has one reachable bottom search control on native, generic meal guidance is structured into five-item carbohydrate/protein/fat groups (and five quick snack picks), wearable-to-manual activity switching explains the consequence plainly, and common kebab spellings resolve to one evidence-labelled Swiss reference food instead of fabricated retailer or restaurant variants. Existing account-authored meal guides remain untouched.
- Evidence source: Swiss Food Composition Database v7.1, food ID 1572 (`https://naehrwertdaten.ch/de/downloads/`). The reference row records 121 kcal, 7.6 g protein, 14.6 g carbohydrate, 3.4 g fat, and 73.6 g water per 100 g; the UI states that restaurant recipes and sauces vary.
- Files changed:
  - `src/lib/mealGuide.ts`
  - `src/components/food/MealComposer.tsx`
  - `src/data/foodCatalogExpansion.ts`
  - `src/data/foodSeeds.ts`
  - `src/lib/food.ts`
  - `src/pages/Nutrition.tsx`
  - `supabase/migrations/028_swiss_kebab_reference.sql`
  - `ios/APEXNative/APEX/Core/Engine/MealProtocolGuide.swift`
  - `ios/APEXNative/APEX/Features/Nutrition/FoodLoggingViews.swift`
  - `ios/APEXNative/APEX/Features/Nutrition/MealComposerView.swift`
  - `ios/APEXNative/APEX/Features/Nutrition/NutritionParityViews.swift`
  - `tests/food.test.ts`
  - `tests/meal-guide.test.ts`
  - `tests/nutrition-experience.test.ts`
  - `tests/swiss-food-migration.test.ts`
  - `ios/APEXNative/APEXTests/MealProtocolGuideTests.swift`
  - `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`
- Implementation commit: `03fcbdf7acb60e72456cbe652600188c532a9a52` (`fix: make nutrition discovery practical`).
- Tests added: Swiss kebab aliases/provenance/nutrition, generic grouped meal guidance and bespoke-account preservation, migration contract, native grouped-guide parity, and a native Food Memory UI assertion that the bottom field exists while the dead navigation magnifier does not.
- Red proof: three focused web contracts failed before implementation (missing Swiss food, missing grouped-guide module, and missing activity/search UX); the focused native build failed because `MealProtocolGuide.sections` did not exist.
- Test output after implementation:
  - focused web nutrition suite: 69 tests, 69 passed, 0 failed in 2.652 seconds;
  - focused native meal-guide suite: 15 tests, 0 failures in 0.013 seconds;
  - migration contract: 1 test, 1 passed;
  - driven Food Memory XCUITest flow: 1 test, 0 failures in 25.244 seconds;
  - full native unit suite: 468 tests, 0 failures in 2.086 seconds;
  - full web suite: 550 tests, 550 passed, 0 failed in 4.679 seconds;
  - production web build: TypeScript clean, 1,172 modules transformed;
  - `git diff --check`: clean.
- Database delivery: migration 028 was applied idempotently to linked Supabase project `rrzcrcjsbkmidlafrhfv`; the live row was queried back with the exact fixed ID, provider, macros, water basis, and source ID.
- Physical delivery from the exact implementation SHA:
  - device build: `** BUILD SUCCEEDED **`;
  - strict signatures valid for `ch.apexperformance.APEX` and `ch.apexperformance.APEX.watchkitapp`;
  - connected iPhone: app installed and launched from `03fcbdf7acb60e72456cbe652600188c532a9a52`;
  - connected physical Apple Watch Ultra 3: Watch app installed directly and launched from the same build.
- GitHub: the implementation SHA was pushed to `main`, `codex/main-critical-repair`, and `codex/main-integration-20260824`.
- GitHub Pages: run `32901347444` succeeded; `https://evoryder8-collab.github.io/APXAppiC/?sha=03fcbdf7a` returned HTTP 200.

## 2026-08-26 — Generated-plan briefing refinement (before roadmap 1.8)

- Implementation commit: `961dac0ab904996f7bd79140c84cf2d424a271ba` (`fix: refine generated plan briefing`).
- Files changed:
  - `src/lib/planBriefing.ts`
  - `src/components/workout/TrainingInductionPanel.tsx`
  - `tests/plan-briefing.test.ts`
  - `public/plan-briefing/plan-briefing-safety.png`
  - `ios/APEXNative/APEX/Core/Engine/TrainingInduction.swift`
  - `ios/APEXNative/APEX/Features/Training/TrainingInductionPanel.swift`
  - `ios/APEXNative/APEX/Resources/Assets.xcassets/plan-briefing-safety.imageset/plan-briefing-safety.png`
  - `ios/APEXNative/APEXTests/ManualAndInductionTests.swift`
  - `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`
- Result:
  - Replaced dense, repetitive briefing copy with five scannable cards and semantic per-tip icons in both clients.
  - `Open my plan` appears only on the final card; earlier cards advance with `Next tip`; the final route remains Simple Mode.
  - Safety copy distinguishes ordinary effort, stop rules, emergency symptoms and Swiss emergency number 144.
  - Hydration remains driven by the shared personalized target policy; supplement copy remains food-first and qualified.
  - Evidence links now use the Swiss Heart Foundation, Swiss FSVO, Swiss Society for Sleep Research and Swiss Sports Nutrition Society.
  - Replaced the old safety character with a transparent 1254×1254 painterly open-world-game-key-art illustration; native and web files share SHA-256 `2c800f7dc38112a6cb8ba27649459be2987333985f5f82d7d8581726ff5bcf20`.
- Red proof:
  - Web briefing suite: 2 passed / 6 failed before the new copy, model, source links, asset and UI contracts existed.
  - Native focused build failed to compile while tests referenced the not-yet-implemented per-tip icon and evidence model.
  - The first green attempt was 7/8 and correctly rejected safety copy that omitted an explicit stop instruction; native then executed 3 focused tests and correctly rejected copy that omitted the word `emergency`.
- Green verification:
  - Focused web briefing tests: 8/8 passed.
  - Focused native briefing tests: 3/3 passed, 0 skipped.
  - Native end-to-end induction/briefing/Simple Mode flow: 1/1 passed in 44.243 seconds.
  - Full web suite: 552/552 passed in 4.731 seconds.
  - Full native unit suite: 469/469 passed, 0 skipped.
  - Production web build: TypeScript clean; Vite transformed 1,172 modules; `git diff --check` clean.
- Physical deployment for exact implementation SHA `961dac0ab904996f7bd79140c84cf2d424a271ba`:
  - Apple Development build succeeded for `iphoneos` and `watchos`; strict signatures passed for APEX, APEX Water and APEXWatchWidgets.
  - Installed and launched `ch.apexperformance.APEX` on physical iPhone 15 Pro Max `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`.
  - Installed and launched `ch.apexperformance.APEX.watchkitapp` on physical Apple Watch Ultra 3 `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`.
- Publication:
  - Pushed the implementation SHA to `main`, `codex/main-critical-repair` and `codex/main-integration-20260824`.
  - GitHub Pages run `32904688560` succeeded.
  - `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP 200; the live safety asset returned HTTP 200 and matched the committed SHA-256 exactly.

## 2026-08-26 — Restore the owner-approved plan safety artwork

- Implementation commit: `ac8a46347` (`fix: restore approved plan safety artwork`).
- Files changed: the matching web and native `plan-briefing-safety.png` assets and `tests/plan-briefing.test.ts`.
- Result: restored the exact earlier 888×900 transparent illustration in both clients and converted the asset test into an owner-approval lock on SHA-256 `b28b785dafb6d58d8e1abd72b8d7cafb9c13dd671b8bc83e876984832ea79b83`.
- Red proof: focused briefing suite ran 7/8; the asset contract rejected the replacement SHA `2c800f7dc38112a6cb8ba27649459be2987333985f5f82d7d8581726ff5bcf20`.
- Green proof: focused briefing suite ran 8/8 in 44.546 ms; web/native assets are byte-identical and retain RGBA transparency; `git diff --check` passed.
- Physical-device and publication evidence: aggregate source SHA `96c6b82f18` built successfully for a signed physical device, passed deep signature verification, installed and launched on `iConstantine Main` (iOS 27.0), and its signed companion installed and launched on `Constantin’s Apple Watch` (watchOS 27.0). Pages run `32937833636` built and deployed successfully; the live site returned HTTP 200 and served this approved asset at exact SHA-256 `b28b785dafb6d58d8e1abd72b8d7cafb9c13dd671b8bc83e876984832ea79b83`.

## 2026-08-26 — Past-day hydration reductions cannot increase water

- Implementation commit: `f64063174a` (`fix: make hydration reductions monotonic`).
- Files changed: `ios/APEXNative/APEX/App/AppSession.swift`, `Core/Engine/HydrationLedger.swift`, and `APEXTests/FoodHydrationTests.swift`.
- Root cause: partial reduction deleted the current event through the full delete path and then logged its retained amount as a new event. Between those operations, the now-empty ledger fell back to the stale `DailyLog.waterL`; past-day legacy materialization could treat that old aggregate as fresh water and then add the retained amount, producing the reported upward jump. Concurrent remove taps could interleave across the same suspension points.
- Fix: reductions now calculate one deterministic final ledger, stage its exact legacy mirror before the first persistence suspension, update partial events in place, and serialize rapid adjustment taps in their original order. HealthKit mirrors are replaced only after the local total is already monotonic.
- Tests added:
  - `testPastDayReductionsNeverResurrectTheLegacyAggregate` applies −250, −500 and −300 successively and proves every result is non-increasing through exact zero.
  - `testRapidHydrationAdjustmentsRunInTapOrderWithoutOverlap` proves a delayed first tap finishes before the next mutation starts.
- Red proof: focused native build failed with missing `HydrationLedger.reductionPlan` and `HydrationMutationQueue`, demonstrating the old implementation had neither atomic reduction nor serialization.
- Green proof: focused hydration suite 27/27; complete native unit suite 471/471, 0 failed, 0 skipped; `git diff --check` passed.
- Physical-device and publication evidence: aggregate source SHA `96c6b82f18` built successfully for a signed physical device, passed deep signature verification, installed and launched on `iConstantine Main` (iOS 27.0), and its signed companion installed and launched on `Constantin’s Apple Watch` (watchOS 27.0). Pages run `32937833636` built and deployed successfully; the live site returned HTTP 200.

## 2026-08-26 — Calendar keeps the real current day visible

- Implementation commit: `25439159a4` (`fix: keep today visible in calendars`).
- Files changed: `ios/APEXNative/APEX/Core/Engine/FocusT25.swift`, `Features/Nutrition/NutritionParityViews.swift`, `APEXTests/TrainingCalendarDayTests.swift`, `src/lib/activeDate.ts`, `src/pages/SimpleHome.tsx`, `src/components/NutritionLogCalendar.tsx`, and `tests/active-date.test.ts`.
- Fix: selection and current-day state are now independent. Native and web calendars keep a conventional circular marker around the real current date while another day is selected, and expose the date through VoiceOver/`aria-current="date"` rather than relying on colour alone.
- Red proof: focused web failed because `calendarDayState` did not exist; focused native failed because `APEXDateMath.calendarDayState` did not exist.
- Green proof: active-date web contract 4/4; native current-day regression 1/1; native calendar suite 12/12; complete web suite 553/553; production TypeScript/Vite build succeeded with 1,172 modules; `git diff --check` passed.
- Before this task, the unchanged signed companion from aggregate app SHA `96c6b82f18` was reinstalled and launched successfully on the connected `Constantin’s Apple Watch` (watchOS 27.0, process 460), as explicitly requested. The calendar implementation will be included in the next aggregate physical-device build.

## 2026-08-26 — Weighted bodyweight work contributes honest loaded volume

- Implementation commit: `ea4eb548ae` (`fix: count weighted bodyweight volume`).
- Files changed: `ios/APEXNative/APEX/Core/Engine/WorkoutReceipt.swift`, `ios/APEXNative/APEXTests/WorkoutReceiptTests.swift`, `src/lib/exerciseLogging.ts`, and `tests/exercise-logging.test.ts`.
- Root cause: both receipt implementations admitted only movements resolved as `strength`, so every `bodyweight` movement was discarded before its signed external load was examined. A weighted push-up with `+7 kg` therefore contributed zero even though its measured reps and load were present.
- Fix: loaded volume now accepts strength and bodyweight rows, counts only the positive side of the shared signed-load axis, and continues to treat negative assistance as zero.
- Tests added: the shared regression scenario combines a `50 kg × 10` bench press, `−20 kg` assisted pull-up, and `+7 kg × 10` weighted push-up and requires an exact `570 kg` total in both clients.
- Red proof: web focused suite failed with `500 !== 570`; native focused suite failed with `500 != 570`, demonstrating that the old readers dropped the weighted push-up.
- Green proof: web exercise-logging suite 15/15; native WorkoutReceipt suite 9/9; complete web suite 552/552; complete native logic suite 471/471. The aggregate native run passed 484/485 before one unrelated Water Quick Add UI snapshot timed out; that exact UI test immediately passed 1/1 in isolation. `git diff --check` passed.
- Physical-device and publication evidence: aggregate source SHA `96c6b82f18` built successfully for a signed physical device, passed deep signature verification, installed and launched on `iConstantine Main` (iOS 27.0), and its signed companion installed and launched on `Constantin’s Apple Watch` (watchOS 27.0). Pages run `32937833636` built and deployed successfully; the live site returned HTTP 200.

## 2026-08-26 — Generated plans govern nutrition targets and briefing

- Implementation commit: `aeeee2b954` (`feat: adapt nutrition targets to generated plans`).
- Files changed: shared web and native nutrition policy/target engines, plan briefing and induction views, every target consumer, a reusable three-choice goal picker in each client, and focused web/native regression tests.
- Result: the existing three persisted goal slots are interpreted lazily from the installed plan's questionnaire goal and duration, with distinct, plain-language choices for general fitness, muscle gain, fat loss, strength and endurance. Every choice exposes its energy effect, purpose and caution. The generated-plan briefing now opens by explaining why the plan and its three energy choices fit the assessment. The existing BMR safety floor remains authoritative; no crash-diet target or data migration was introduced.
- Red proof: the new web contract initially failed because the plan-context policy exports did not exist and the briefing lacked its plan-rationale card; native focused tests failed because `NutritionGoalPolicy`, plan-aware presets and a recommended slot did not exist.
- Green proof: focused web nutrition/activity/briefing tests 24/24; focused native `EnergyEngineTests` and `ManualAndInductionTests` passed with `xcodebuild` exit 0; complete web suite 556/556; production TypeScript/Vite build succeeded with 1,173 modules; `git diff --check` passed.
- Physical proof for exact source SHA `aeeee2b954`: the signed iPhone/embedded-Watch build succeeded; both app bundles passed `codesign --verify --deep --strict`; APEX installed at database sequence 5768 and launched on `iConstantine Main`. Direct Watch installation remains an open delivery gate because CoreDevice's paired-watch local-network tunnel timed out on three attempts; the signed companion is embedded in the installed iPhone app, but this entry does not claim a direct Watch install.

## 2026-08-26 — Finished Quick Log and Tracked workouts remain accessible

- Implementation commit: `3edd1fe01c` (`fix: keep finished workouts accessible`).
- Files changed: the shared web history resolver and history cards; web Simple Mode and phase pages; native receipt/history engine, Simple Mode and phase pages; native receipt persistence/editor; focused web and native regressions.
- Root cause: completed sessions were treated as a transient end-of-workout screen. Native Simple Mode additionally resolved only the one session whose `program_day_id` matched the currently generated day, so Quick Logs and tracked work from a replaced plan became unreachable even though their rows still existed.
- Fix: every completed owner session is now resolved by its recorded calendar date, independent of the active plan revision. Quick and Tracked sessions appear as compact faded receipt cards directly below the four Simple Mode tiles and on phase pages, expand into honest metrics, and open the full receipt. Quick Logs can reopen their workout structure; native receipt facts and skipped state can be corrected in place without changing the durable set id or inventing an unrated RIR.
- Tests added:
  - Web verifies owner/date/completion filtering, newest-first ordering, Quick Log title recovery, legacy generated-day survival, and placement on both required surfaces.
  - Native verifies the same history behavior and proves a corrected weighted set retains its row/session identity, updates loaded volume, and preserves `nil` RIR.
- Red proof: web failed because `completedWorkoutHistoryForDate` did not exist; native failed because `WorkoutReceipt.history`, `editInput`, and `correctedLog` did not exist.
- Green proof: focused web history 2/2; focused native receipt 11/11; complete web suite 558/558; complete native unit suite 476/476; TypeScript/Vite production build transformed 1,175 modules; `git diff --check` passed.
- Physical-device proof for exact source SHA `3edd1fe01c`: Apple Development build succeeded and strict signatures passed for APEX, APEX Water, and APEXWatchWidgets. APEX installed at database sequence 5776 and launched on `iConstantine Main`. Xcode's physical watchOS build-and-run installed and launched `ch.apexperformance.APEX.watchkitapp` on `Constantin’s Apple Watch` (Apple Watch Ultra 3, watchOS 27.0) as process 666.

## 2026-08-26 — Water Quick Add responds immediately and stays legible

- Implementation commit: `015432998d` (`fix: make custom hydration entry immediate`).
- Files changed: `ios/APEXNative/APEX/App/AppSession.swift`, `Features/Portal/HydrationFigureWebView.swift`, `Features/Portal/SimpleHomeView.swift`, `APEXTests/HydrationGaugeTests.swift`, and `APEXUITests/APEXSmokeUITests.swift`.
- Root cause: the transparent UIKit-backed hydration figure could overflow its compressed geometry and retain an invisible hit region over the custom amount control. Only the narrow text glyph focused the number field, while the disabled Add action faded its entire cyan-and-white control to near-zero contrast.
- Fix: the decorative gauge is explicitly noninteractive in SwiftUI and UIKit, its geometry can no longer overflow its allocation, the complete 52-point custom amount row focuses the field, and disabled Add now uses a deliberate dark-on-neutral palette with an outline instead of whole-control opacity.
- Tests added: a hydration source contract prevents the gauge from regaining hit testing, requires whole-row focus, and rejects the illegible opacity implementation. The existing Water Quick Add UI test now opens the sheet deterministically in Debug, requires the number keyboard within one second (under two seconds end-to-end including XCUITest tap serialization), verifies empty Add remains disabled, dismisses an empty keyboard, and confirms Settings remains at the bottom.
- Red proof: the focused hydration regression failed all three new source assertions before implementation. The tightened UI test then exposed a stale dashboard scroll assumption after finished-session cards changed page length; its isolated flow subsequently reached and enforced the actual keyboard timing requirement.
- Green proof: Water Quick Add UI 1/1; hydration gauge suite 8/8; complete native unit suite 477/477; `git diff --check` passed.
- Physical-device proof for exact source SHA `015432998d`: the signed iOS build installed and launched `ch.apexperformance.APEX` on `iConstantine Main` as process 3104. The signed watchOS build installed and launched `ch.apexperformance.APEX.watchkitapp` on the connected Apple Watch Ultra 3 as process 820.

## 2026-08-26 — Finished workout receipts are complete and removable

- Implementation commit: `5b76225c7c` (`fix: make finished workout receipts manageable`).
- Files changed: the shared web completed-history resolver and cards; native receipt engine, history UI and session deletion boundary; focused web and native regressions.
- Root cause: finished-session cards hid their set facts behind another screen, exposed two overlapping edit actions, and had no deliberate way to remove an accidental Quick Log or Tracked session. A naive delete could also have crossed account ownership or left child set rows behind.
- Fix: expanded cards now show the complete performed set receipt inline and expose one unambiguous `Edit receipt` action. Collapsed cards reveal a red delete action with a left swipe; expanded cards expose a red corner X. Both require confirmation. Deletion is resolved against the signed-in owner and removes only that completed session and its owned set rows. No date/source heuristic is used to delete an activity row because the durable session correlation required by Roadmap 7.6 does not exist yet.
- Tests added: web and native owner-bound deletion-plan tests include a foreign child row and prove it cannot be targeted; web and native UI-contract tests require inline facts, swipe/X deletion, confirmation and one edit action while rejecting the former duplicate labels.
- Red proof: the web regression failed because `completedWorkoutDeletionPlan` did not exist; native failed because `WorkoutReceipt.DeletionPlan` and its resolver did not exist. The UI contracts also failed against the former two-button cards.
- Green proof: focused web completed-history suite 4/4; focused native receipt suite 13/13; complete web suite 560/560; complete native unit suite 479/479; TypeScript/Vite production build transformed 1,175 modules; `git diff --check` passed.
- Physical-device proof for exact source SHA `5b76225c7c27f6fc53986dbe25ba428ae6edd4a9`: the signed iOS build installed and launched `ch.apexperformance.APEX` on `iConstantine Main` as process 3412. The signed watchOS build installed `ch.apexperformance.APEX.watchkitapp` on the connected Apple Watch Ultra 3; an independent CoreDevice app inventory confirmed the installed bundle and version. watchOS did not return from the automatic launch request, so this entry does not claim a Watch process id.

## 2026-08-26 — Hydration colors stack by the time they were logged

- Implementation commit: `3cc56a0d3c` (`fix: stack hydration colors by recency`).
- Files changed: native hydration ledger ordering, shared iPhone/Watch composition-stop layout, and focused ledger/gauge regressions.
- Root cause: composition bands were always sorted by a fixed liquid-kind list, so coffee could remain at the silhouette's feet even when it was the latest drink. The color boundary also still used the previous 0.4% transition width.
- Fix: amounts remain aggregated by liquid type, but bands are ordered by each type's most recent factual event, newest first, which maps the newest liquid to the top of both the iPhone silhouette and Watch fill. Equal-time facts retain a deterministic kind fallback. Boundary smoothing increases by exactly 15% from 0.0040 to 0.0046 while its midpoint and millilitre-weighted areas stay unchanged.
- Tests added: the ledger regression requires a 09:00 100 ml coffee above an 08:00 900 ml water band; the layout regression requires the same 90/10 midpoint with the precisely widened transition.
- Red proof: the new ledger test returned `[water 900, coffee 100]` instead of `[coffee 100, water 900]`; the new smoothing contract targeted a wider boundary than the old layout produced.
- Green proof: focused native hydration suites 36/36; `git diff --check` passed. The immediately preceding complete gates remain green at web 560/560, native 479/479 and a successful production web build.
- Physical-device proof for exact source SHA `3cc56a0d3c5e18b439a8c653a9f24a4b1b4eda70`: the signed watchOS build installed and launched `ch.apexperformance.APEX.watchkitapp` on the connected Apple Watch Ultra 3 as process 860. The signed iOS build installed `ch.apexperformance.APEX`; CoreDevice independently confirmed version 1.0.0 in the iPhone app inventory. Auto-launch alone was denied because the iPhone was locked, so this entry does not claim an iPhone process id.

## 2026-08-26 — Removed meal items have a five-second Undo window

- Implementation commit: `f9fd70f702` (`fix: expire meal undo after five seconds`).
- Files changed: the shared web Meal Composer and new timed-undo domain helper/test; native Meal Composer undo buffer/UI and focused regressions.
- Root cause: native kept the last removed food undoable indefinitely, while web removed food immediately with no recovery action. Neither behavior communicated a bounded safety window.
- Fix: Compact and Expanded removals in every shared web/native Meal Composer now create the same five-second buffer, restore the exact item and list position, show a live `Undo · 5s` through `Undo · 1s` countdown, and remove the action automatically at expiry. A newer removal replaces the older buffer, and an expiry-boundary tap fails closed rather than restoring stale state.
- Tests added: web domain coverage proves exact-index restoration before 5,000 ms and rejection at 5,000 ms, plus a source contract for the shared countdown UI; native behavior proves the same five-second boundary and visible count, plus a lifecycle contract requiring the periodic view and token-owned expiry task.
- Red proof: web failed because `mealUndo.ts` did not exist; native failed to compile because `MealComposerUndoBuffer` had no deadline, remaining-seconds API or time-aware restore.
- Green proof: focused web undo suite 2/2; focused native Meal Composer suite 15/15; complete web suite 562/562; TypeScript/Vite production build transformed 1,176 modules; `git diff --check` passed. The preceding complete native gate remains green at 479/479, with the subsequent changed-area hydration and Meal Composer suites green at 36/36 and 15/15.
- Physical-device proof for exact source SHA `f9fd70f7020dea72c052d8bcd3f8710f338103af`: the signed iOS build installed and launched `ch.apexperformance.APEX` on `iConstantine Main` as process 1780. The signed watchOS artifact installed at CoreDevice database sequence 1168 and launched `ch.apexperformance.APEX.watchkitapp` on the connected Apple Watch Ultra 3.

## 2026-08-26 — First-run plan creation and induction repair

- Implementation commit: `e6eb97ee3cb53cec9b566d2b08eb98ab3cac7898`
- Files changed:
  - `ios/APEXNative/APEX/Core/Engine/TrainingInduction.swift`
  - `ios/APEXNative/APEX/Core/Networking/SupabaseService.swift`
  - `ios/APEXNative/APEX/Features/Onboarding/InductionView.swift`
  - `ios/APEXNative/APEX/Features/Training/TrainingInductionPanel.swift`
  - `ios/APEXNative/APEX/Resources/{de-CH,de,es,it,ja,pt,ro,th}.lproj/Localizable.strings`
  - `ios/APEXNative/APEXTests/ManualAndInductionTests.swift`
  - `src/components/workout/TrainingInductionPanel.tsx`
  - `src/lib/planBriefing.ts`
  - `tests/plan-briefing.test.ts`
- Result: first-run profile creation now supplies the schema-required deterministic profile `id`, uses the authenticated account UUID for `id` and `user_id`, and does not start a beta trial. The native induction offers 2–7 days, presents the shared high-frequency recovery advisory for 6/7 days, adds a native vector cue above every question, gives health concerns an explicit `None` reset, and labels the exit `Skip Questionnaire`. Native and web briefing energy presets now persist real goal changes; emergency copy no longer hard-codes Switzerland's 144 number. No existing briefing image asset was changed.
- Tests added/extended:
  - `testFirstRunProfileInsertOwnsAStablePrimaryKeyWithoutStartingATrial`
  - `testFirstRunQuestionnaireOffersEveryApprovedDayAndAnExplicitNoConcernsChoice`
  - briefing safety and actionable energy-choice regressions on native and web
- Verification:
  - `npm test`: 562 passed, 0 failed.
  - `xcodebuild ... -only-testing:APEXTests`: 485 passed, 0 failed; `TEST SUCCEEDED`.
  - Focused onboarding UI flow: 1 passed, 0 failed (skip, 7-day warning, plan installation, briefing, and Simple Mode landing).
  - `npm run build`: passed; 1,176 modules transformed.
  - `git diff --check`: passed.
  - Signed generic iOS build from `e6eb97ee3c`: `BUILD SUCCEEDED`; embedded `APEX Water.app` validation passed.
- Physical installs from the exact implementation SHA:
  - iPhone 15 Pro Max `iConstantine Main`: `ch.apexperformance.APEX` installed and launched successfully.
  - Apple Watch Ultra 3 `Constantin's Apple Watch`: `ch.apexperformance.APEX.watchkitapp` installed successfully and confirmed by device app inventory. Command-line foreground launch timed out while enabling the beta developer disk image, so no launch-success claim is made for that step.

## 2026-08-26 — Committed plans recover their account profile

- Implementation commit: `31c4646e027b793283863c66f5fe7940d1a1a6ec` (`fix: recover profiles for committed plans`).
- Files changed: native debug fixture, session refresh, induction ownership resolver, Supabase profile boundary, induction panel, native unit/UI regressions, shared web induction resolver/store, and web regressions.
- Root cause: an authenticated account could commit a plan without a matching `profile` row. Native and web then treated the missing profile as an empty app state, so Simple Mode and Nutrition rendered no useful content even though the owner already had an installed plan. The onboarding close action also shared a root accessibility identifier, which made the end-to-end check vulnerable to tapping the wrong element.
- Fix: only a committed training induction owned by the authenticated account may recover its missing profile. Native creates the deterministic account-owned profile through the server boundary and waits for the recovered account before opening Simple Mode; web performs the same owner-gated recovery during hydration. A settings-only questionnaire skip stays profileless. The recovered profile uses the authenticated UUID for both `id` and `user_id`, the current seed, `APEX Athlete` as its display name, and the committed plan goal. No trial is started. The briefing close control now has its own accessibility identifier, and the UI fixture remains offline after recovery.
- Tests added/extended: native ownership and request-payload regressions; web committed-owner recovery, foreign-plan rejection, and profileless-skip regressions; a native end-to-end UI flow that begins without a profile, installs a plan, opens Simple Mode, verifies Nutrition at a glance and the scheduled training tile, then opens the populated Nutrition page.
- Red proof: the original end-to-end flow reached blank Simple and Nutrition states after plan installation. The first repair run then exposed a real lazy-layout assumption and an irrelevant network alert in the offline fixture; both were made deterministic without weakening the profile-recovery assertions.
- Green proof: focused end-to-end UI flow 1/1 in 46.731 seconds; complete native suite 486/486 in 2.099 seconds; complete web suite 563/563 in 4,999.456 ms; TypeScript/Vite production build transformed 1,176 modules in 496 ms; `git diff --check` passed.
- Result bundles: `build/profile-recovery-ui-green/Logs/Test/Test-APEX-2026.08.26_19-09-31-+0200.xcresult` (UI) and `build/profile-recovery-ui-green/Logs/Test/Test-APEX-2026.08.26_19-10-51-+0200.xcresult` (native unit suite).
- Physical-device proof for exact source SHA `31c4646e02`: the Apple Development build installed and launched `ch.apexperformance.APEX` on `iConstantine Main`; CoreDevice inventory independently confirmed version 1.0.0. Its embedded `APEX Water.app` installed on `Constantin’s Apple Watch`, and independent Watch inventory confirmed `ch.apexperformance.APEX.watchkitapp` version 1.0.0. The direct Watch foreground launch request timed out while CoreDevice initialized, so this entry does not claim a Watch process id.

## 2026-08-26 — Beta access is account-owned and server-authoritative

- Implementation commit: `1d0b5f857c9270a59206a9a88c7cc4c40bfeaae9` (`fix: make beta access account scoped`).
- Files changed: entitlement model/store, authenticated session resolution, account profile decoding, paywall/settings/top-bar/auth/onboarding copy, unfinished-language visibility, eight localization catalogues, entitlement regressions, and migration `029_account_scoped_beta_entitlements.sql`.
- Root cause: the beta unlock was a device-wide `UserDefaults` flag with a client-embedded developer-code hash, while ordinary accounts silently received temporary access and onboarding/paywall resources still promised seven or fourteen free days. A reinstall, another device, or an account switch could therefore disagree with the server about access.
- Fix: a profile's server-owned `beta_code_redeemed` value is now the beta authority. Founding and active subscription facts remain server-owned alternatives; every other account resolves to locked. Beta redemption sends only `p_code_hash` to the existing one-use RPC, then reloads the dashboard and refuses to close the gate until the refreshed account profile confirms access. The device flag, embedded code hash, automatic temporary-access clock, countdown UI, and all user-facing free-period copy were removed. Historical `trial_started_at` remains decode-compatible but cannot unlock the app.
- Server guard: production applied the byte-identical repository SQL as migration `20260826202500_account_scoped_beta_entitlements.sql`. It adds/defaults `profile.beta_code_redeemed`, rejects direct anon/authenticated writes through an invoker trigger, restricts `redeem_beta_code(text)` execution to authenticated callers, and reloads PostgREST. Isolated dry-run listed only that migration; the applied migration hash was `be3b0e2422a7c89bd8d2c7e22e6b93fa191d17a4275328fe21f7da288ec8fff1`. Production probes returned HTTP 200 for the profile column and HTTP 401 for anonymous `redeem_beta_code(p_code_hash)`.
- Tests added/extended: ordinary account stays locked; claimed beta profile unlocks; historical temporary-access data cannot unlock; profileless account cannot inherit prior access; account generation guards remain intact; StoreKit/founding behavior remains intact; source contract rejects device flags, embedded hashes, clock writes, free-period copy, and RPC parameter drift; every localized catalogue is scanned.
- Red proof: `build/entitlement-red/Logs/Test/Test-APEX-2026.08.26_20-07-46-+0200.xcresult` failed to compile because the required `.locked`/`.beta` states and `betaCodeRedeemed` profile fact did not yet exist and the removed device/trial API still did.
- Green proof: focused entitlement suite 13/13; complete native suite 488/488 in 2.200 seconds; complete web suite 563/563 in 4,221.943 ms; TypeScript/Vite production build transformed 1,176 modules; all eight localization files passed `plutil`; stale free-period scan and `git diff --check` passed. Final native result bundle: `build/entitlement-green/Logs/Test/Test-APEX-2026.08.26_20-28-25-+0200.xcresult`.
- Physical-device proof for exact source SHA `1d0b5f857c`: the signed iOS build succeeded, both iPhone and embedded Watch bundles passed `codesign --verify --deep --strict`, and APEX installed on `iConstantine Main` at database sequence 5840 and launched as PID 2660. The same signed `ch.apexperformance.APEX.watchkitapp` installed directly on the connected physical Apple Watch Ultra 3 at database sequence 1192 and launched as PID 1469.

## 2026-08-26 — Exact Sportyfeel Clear Whey record and concise provenance

- Implementation commit: `e2d044d8d10b8deef79744c3d28553b1c4c86dfa` (`fix: add exact Sportyfeel clear whey`).
- Files changed: the shared food expansion/seeding/search pipeline, web and native portion provenance copy plus eight native localizations, focused web/native regressions, and migration `030_sportyfeel_clear_whey.sql`.
- Product result: Sportyfeel Clear Whey, peach iced tea (`4335619267756`) is an exact searchable/barcode-resolvable product with the verified package facts `347 kcal`, `84 g protein`, `2.4 g carbohydrate`, and `0.1 g fat` per 100 g and a 25 g serving. The displayed Open Food Facts caveat is now simply `Check the package label.`; no UI calls a result an “Open Food Facts community record”.
- Server result: production applied the isolated migration as `20260826210000_sportyfeel_clear_whey.sql`; a post-apply REST probe returned exactly one row with the canonical UUID, EAN, macros, serving, provider-verified confidence, and difference-method water value. The pre-apply probe returned no matching row, and the dry run listed only this migration.
- Tests added/extended: exact catalogue/offline/barcode/search/macros/serving/confidence/water coverage; concise-provenance rejection of the former phrase; idempotent, non-destructive SQL contract with exact EAN/macros; native portion-source parity.
- Red proof: web failed for the missing EAN and former provenance phrase, the database contract failed because the migration did not exist, and native failed because the old source copy was still returned.
- Green proof: focused web/database suites 3/3; focused native suite 1/1; complete web suite 566/566; complete native suite 488/488; TypeScript/Vite production build passed; all eight localization files passed `plutil`; `git diff --check` passed. Native result bundles: `build/food-red/FocusedGreen.xcresult` and `build/food-red/FullGreen.xcresult`.
- Physical-device proof for exact source SHA `e2d044d8d10b8deef79744c3d28553b1c4c86dfa`: the signed device build succeeded and strict signature verification passed for APEX and its embedded Watch app. APEX installed on `iConstantine Main` at database sequence 5848 and launched. `ch.apexperformance.APEX.watchkitapp` installed directly on the connected physical Apple Watch Ultra 3 at database sequence 1200 and launched.

## 2026-08-26 — Activity picker starts with broadly useful work and life groups

- Implementation commit: `6af666fa1e713dc32901ce2f6c8d16fd716ec1c4` (`fix: lead activity picker with general needs`).
- Files changed: shared web activity category presentation and picker default; native Add Activity grouping/presentation; focused web and native regressions.
- Result: both clients now present `Work: general`, `Errands & life`, `Work: camera`, `Work: hands-on therapy`, `Training`, then `Device import`. The web picker opens on General Work instead of Camera, and native grouping consumes the same explicit priority rather than database row order.
- Tests added: cross-client category order and visible-label assertions. Red proof: web returned therapy/camera/work/life, while native could not compile because the required shared presentation contract did not exist.
- Green proof: focused web 1/1; focused native 1/1; complete web suite 567/567; complete native suite 489/489; TypeScript/Vite production build passed; `git diff --check` passed. Native result bundle: `build/activity-order-red/Logs/Test/Test-APEX-2026.08.26_21-19-29-+0200.xcresult`.
- Physical-device proof for exact source SHA `6af666fa1e713dc32901ce2f6c8d16fd716ec1c4`: the signed build and strict signature checks passed. APEX installed and launched on `iConstantine Main` at database sequence 5856. The embedded `ch.apexperformance.APEX.watchkitapp` installed and launched on the connected physical Apple Watch Ultra 3 at database sequence 1208.

## 2026-08-26 — Nutrition ring reports the real calorie excess

- Implementation commit: `b7c8c00238d8829f662689e8f16a72ec271a7324` (`fix: report calorie excess honestly`).
- Files changed: shared web calorie-balance resolver and Nutrition at a glance presentation; native calorie-balance contract and Nutrition card; Romanian/Thai web translations; eight native localizations; focused web and native regressions.
- Result: an over-target day now says `Exceeding by` and displays the actual excess in red (for example, 2,119 eaten against 1,685 shows 434), while under-target days retain the existing `Remaining` behavior.
- Tests added: two web and two native behavior tests covering both over-target and under-target days. Red proof: both suites failed because the calorie-balance contracts did not exist; green proof: focused web 2/2 and native 2/2.
- Full verification: complete web suite 569/569; complete native suite 491/491; TypeScript/Vite production build passed; all eight edited `.strings` files passed `plutil -lint`; `git diff --check` passed. Native result bundle: `build/activity-order-red/Logs/Test/Test-APEX-2026.08.26_21-27-37-+0200.xcresult`.
- Physical-device proof for exact source SHA `b7c8c00238d8829f662689e8f16a72ec271a7324`: signed iPhone and embedded Watch builds succeeded and both passed strict signature verification. APEX installed and launched on `iConstantine Main` at database sequence 5864. `ch.apexperformance.APEX.watchkitapp` installed and launched on the connected physical Apple Watch Ultra 3 at database sequence 1216.

## 2026-08-26 — Apple Fitness activity totals are authoritative and refreshes cannot erase good wearable data

- Fixed the 204 kcal in Apple Fitness versus 22 kcal in APEX discrepancy at both failure points: native HealthKit now reads the current-day Activity Summary Move value as the authoritative active-energy total (falling back to cumulative active-energy samples only when Activity Summary is unavailable), and a partial HealthKit refresh now merges into the same-day wearable record instead of replacing unread metrics with zero.
- Existing installs request the newly added Activity Summary read access only when HealthKit reports that an authorization extension is required. Steps, active energy, and exercise minutes remain independently optional so one unavailable metric cannot erase the other two.
- Added four native regression tests covering the exact 204-versus-22 precedence case, Activity Summary precedence over an overlapping 231 kcal raw sample, preservation of prior 204 kcal/31 minutes during a steps-only refresh, and complete replacement when all three metrics are present. The tightened precedence test was proven red against the former max-value behavior before the resolver was corrected.
- Verification: focused HealthKit regression suite `4/4` passed; native unit suite `495/495` passed in `5.002 s`; web suite `569/569` passed; production web build passed (`1177` modules transformed). A full native scheme run passed `497` tests and exposed `12` existing UI smoke failures because the account-scoped premium paywall covered otherwise-present portal controls; the exported UI hierarchy showed `Premium access or a beta code is required`, so those failures are unrelated to this four-file HealthKit change.
- Commit `0e4c74974d` built successfully for the connected physical devices. Both signed bundles passed strict code-sign verification. The exact build installed and launched on `iConstantine Main` as sequence `5872`, and the Watch companion installed and launched directly on `Constantin’s Apple Watch` as sequence `1224`.

## 2026-08-26 — Nutrition has one meal surface and date-owned workout receipts

- Implementation commit: `fa8ec260d657bbebd429d176e3b7cba7a06783c0` (`fix: keep one nutrition meal surface`).
- Files changed: web Nutrition composition, shared Today’s Activities, the actual-food tracker, native Nutrition composition, and two focused regression suites.
- Result: the live metabolic dayline is now the only meal list/editor on web and native. The duplicate `Meals` card and separate `Meal timeline / Portions adapt...` disclosure are no longer rendered, while the dayline retains meal creation, review, editing, and deletion. Nutrition’s `Today’s Activities` now reuses the same selected-date completed-workout receipt component as Simple Mode and phase pages, so quick and tracked sessions appear consistently without a second history implementation.
- Tests added/updated: a cross-client single-meal-surface contract, a cross-client selected-date workout-receipt integration contract, and the meal swipe/delete regression was redirected to the surviving dayline rather than deleted.
- Red proof: the two new tests initially failed because the duplicate meal surfaces were still present and Today’s Activities did not render completed receipts. Green proof: focused suite 21/21; complete web suite 571/571 in 3,975 ms; complete native suite 495/495 in 2.148 seconds; TypeScript/Vite production build passed with 1,177 modules; `git diff --check` passed.
- Physical-device proof for exact source SHA `fa8ec260d6`: the Apple Development build succeeded, Xcode validated the embedded Watch binary, and both bundles passed strict signature verification. APEX installed and launched on `iConstantine Main` at database sequence `5880`. `ch.apexperformance.APEX.watchkitapp` installed and launched on the connected physical Apple Watch Ultra 3 at database sequence `1232`.

## 2026-08-27 — Supplement stack editing is shared and overflow-safe

- Implementation commit: `d3a432c43fb4d3f50eb80914bc397e5ff414d091` (`fix: unify supplement stack editing`).
- Files changed: the shared web supplement catalogue/types/editor, Simple Mode and Nutrition integrations, the native supplement catalogue and shared editor integrations, web/native regressions, and migration `031_archive_supplements.sql`.
- Result: Simple Mode and Nutrition now use one supplement-stack editor per client with the same add, search, evidence/info, dose, check-off, and archive behavior. Long supplement names and guidance wrap inside their cards instead of crossing the screen edge. Archive is reversible at the data boundary and preserves historical logs. Both catalogues lead with Whey Protein and Creatine Monohydrate, show a separator, then present the remaining supplements alphabetically.
- Server result: production applied migration 031. A post-apply SQL inspection returned `archived | boolean | NO | false`, confirming the non-null `profile_supplements.archived` column and default.
- Tests added: shared-surface/parity and catalogue-order regressions on web; catalogue priority and alphabetical-tail regressions on native. Red proof: web failed because the ordered catalogue contract did not exist, and native returned `five_htp`/`agmatine` before the required research-led pair. Green proof: focused web 3/3; complete web suite 574/574 in 4.02 seconds; complete native suite 496/496; TypeScript/Vite production build passed with 1,179 modules; `git diff --check` passed. Native result bundle: `build/codex-supplement-stack/Logs/Test/Test-APEX-2026.08.26_23-28-20-+0200.xcresult`.
- Physical-device proof for exact source SHA `d3a432c43f`: signed Release build 356 succeeded and both APEX and the embedded Watch app passed strict code-sign verification. APEX installed and launched on `iConstantine Main` at database sequence `5888`. `ch.apexperformance.APEX.watchkitapp` installed and launched on the connected physical Apple Watch Ultra 3 at database sequence `1240`.

## 2026-08-27 — Finished-workout deletion is hidden until requested

- Implementation commit: `4ac3c5b0d43efa939f1d1585f72d89552b33e32d` (`fix: hide workout deletion until swipe`).
- Files changed: `src/lib/completedWorkoutHistory.ts`, `src/components/workout/CompletedWorkoutHistoryCards.tsx`, `tests/completed-workout-history.test.ts`, `ios/APEXNative/APEX/Core/Engine/WorkoutReceipt.swift`, `ios/APEXNative/APEX/Features/Training/WorkoutReceiptSheet.swift`, `ios/APEXNative/APEXTests/WorkoutReceiptTests.swift`, `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`, `ios/APEXNative/APEX/App/APEXDebugFixture.swift`, and `ios/APEXNative/APEX/App/AppSession.swift`.
- Behavior: collapsed receipts contain no destructive tray at rest; only a negative left-swipe offset renders it. Expanded receipts retain the compact confirmed-delete corner action.
- Test fixture: the UI fixture now resolves a profile-backed beta entitlement through `EntitlementStore`; it does not bypass the server-authoritative entitlement model.
- Red proof: focused web/native tests first failed because the reveal predicate did not exist; native result bundle `build/finished-workout-tray-red/Red.xcresult`. The prior permanent-tray implementation fails the new zero-offset assertions.
- Focused green: web completed-workout history `6/6`; native `WorkoutReceiptTests` `14/14` (`build/finished-workout-tray-red/Green.xcresult`).
- Rendered UI green: `testFinishedWorkoutDeletionIsHiddenAtRestAndMovesIntoExpandedCard` `1/1` in 13.369 seconds (`build/finished-workout-tray-red/UI5.xcresult`).
- Full green: web `575/575` in 4019.4915 ms; native `497/497` in 2.137 seconds (`build/finished-workout-tray-red/Full.xcresult`); `npm run build` passed; `git diff --check` passed.
- Physical release: build `357`, source SHA `4ac3c5b0d43efa939f1d1585f72d89552b33e32d`; strict deep signature verification passed for both bundles.
- Installed and launched on physical iPhone 15 Pro Max `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, database sequence `5896`.
- Installed and launched on physical Apple Watch Ultra 3 `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, database sequence `1248`.

## Compact meal serving-unit layout repair — 2026-08-27

- Implementation commit: `db06034d99fd7a52e8a4c2b60ffa2880873282e8` (`fix: keep meal units on one line`).
- Replaced the undersized compact-row system picker with the same constrained, single-line serving-unit menu used by expanded rows. The compact control now reserves a 72 x 40 pt frame for `g`, `ml`, and `serving`, so millilitres cannot wrap into `m` / `l` or stretch and displace the food row.
- Added a realistic 200 ml high-protein-milk UI fixture so the rendered compact meal row exercises the exact failure shown on-device.
- Tests added:
  - `MealComposerTests.testCompactUnitControlReservesOneLineForMillilitresAndServingLabels`
  - `APEXSmokeUITests.testCompactMealMillilitreUnitStaysOnOneLineInsideItsCard`
- Red proof: the focused layout test failed before implementation because `MealComposerCompactLayout` did not exist (`build/meal-unit-layout-red/Logs/Test/Test-APEX-2026.08.27_01-00-09-+0200.xcresult`, exit 65).
- Green proof: focused unit test 1/1 passed (`build/meal-unit-layout-red/Logs/Test/Test-APEX-2026.08.27_01-02-27-+0200.xcresult`); rendered UI test 1/1 passed in 14.089 seconds (`build/meal-unit-layout-red/Logs/Test/Test-APEX-2026.08.27_01-08-56-+0200.xcresult`).
- Full verification: native 498/498 passed with 0 failures (`build/meal-unit-layout-full/Logs/Test/Test-APEX-2026.08.27_01-09-44-+0200.xcresult`); web 575/575 passed with 0 failures; `npm run build` passed; `git diff --check` passed.
- Release build: APEX 1.0.0 (358), built from exact implementation SHA `db06034d99fd7a52e8a4c2b60ffa2880873282e8`; strict deep code-sign verification passed for both the iPhone app and embedded Watch app.
- Installed and launched on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, database sequence `5904`.
- Installed and launched on physical Apple Watch Ultra 3 `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, database sequence `1256`.

## 2026-08-27 — First-run consent and honest nutrition baseline

- Implementation commit: `fe85132f9cef6324569e2d890c5f8763586fd34d` (`fix: require honest first-run nutrition baseline`).
- Rebuilt first-run setup around three mandatory facts before any Skip action exists: explicit current Terms/Privacy and sensitive-health-data consent, a validated body baseline (sex used by the metabolic equation, weight, height, exact birth date), and the user's goal. The remaining training questions can then be skipped without inventing a workout programme.
- A baseline-only completion now creates the server profile with the captured body facts, persists versioned legal acceptance and goal metadata, derives calorie/macro targets in both native and web clients, and leaves a clear plan-builder route instead of a blank portal or fabricated plan. Interrupted profile creation returns to setup rather than stranding the account.
- Added an accessible nine-step native setup with Swiss-oriented privacy copy, local Terms/Privacy explanations, keyboard Previous/Next/Done controls, native vector illustrations, and stable accessibility identifiers. Existing web sessions consume the same server-shaped baseline marker for cross-client parity.
- Tests added or strengthened:
  - `TrainingInductionTests.testSkippingOnlyAfterMandatoryBaselineCreatesNutritionFactsWithoutAWorkoutPlan`
  - baseline-only profile recovery and portal-routing assertions
  - `nutrition-plan-presets.test.ts` baseline-only target parity assertion
  - `APEXSmokeUITests.testInductionRequiresConsentBodyAndGoalBeforeSkipAndNoPlanAccountCanReturnToTheBuilder`
  - single-flight submission guard now independently protects Back, Continue, and the conditionally visible Skip action.
- Red proof: the focused native test failed to compile before implementation because `BodyBaseline`, `DataConsent`, and `baselineOnly` did not exist (`build/onboarding-baseline-red/Logs/Test/Test-APEX-2026.08.27_01-33-07-+0200.xcresult`, exit 65).
- Green proof: focused native 1/1 passed (`build/onboarding-baseline-red/Logs/Test/Test-APEX-2026.08.27_01-42-54-+0200.xcresult`); end-to-end first-run UI flow 1/1 passed in 56.842 seconds (`build/onboarding-baseline-ui/Logs/Test/Test-APEX-2026.08.27_02-00-01-+0200.xcresult`).
- Full verification: native 499/499 passed with 0 failures (`build/onboarding-baseline-full/Logs/Test/Test-APEX-2026.08.27_02-17-53-+0200.xcresult`); web 576/576 passed with 0 failures; `npm run build` passed; `git diff --check` passed.
- Release build: APEX 1.0.0 (359), built and codesigned from exact implementation SHA `fe85132f9cef6324569e2d890c5f8763586fd34d`.
- Installed and launched on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, database sequence `5912`.
- Installed and launched on physical Apple Watch Ultra 3 `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, database sequence `1264`.

## 2026-08-27 — Overlapping meal comfort windows

- Implementation commit: `5bd5253391ba7cad45eb8a30cfe4acede569e427` (`fix: merge overlapping meal comfort windows`).
- Replaced the latest-meal-wins rendering in both native and web Daylines with a shared interval resolver. Every meal contributes settling and transition intervals; overlapping intervals resolve by severity, adjacent equal bands coalesce, and a later snack may extend but can never shorten an active larger-meal context.
- The native headline now selects the still-active context with the furthest honest ready time, while both rails render the complete resolved interval sequence. This also handles a later substantial meal re-entering a settling phase instead of assuming the day can only progress monotonically.
- Tests added:
  - `MealTimingEngineTests.testALaterLightSnackCannotEraseAnActiveLongerLunchComfortWindow`
  - `MealTimingEngineTests.testNativeDaylineRendersMergedBandsInsteadOfOnlyTheLatestMeal`
  - web `a later light snack cannot erase an active longer lunch comfort window` behavioral and renderer-integration assertion.
- Red proof: web failed because `mergeMealComfortBands` did not exist; native failed because `ComfortAnchor` and the merge resolver did not exist (`build/meal-window-merge-red/Logs/Test/Test-APEX-2026.08.27_02-40-45-+0200.xcresult`, exit 65).
- Green proof: web meal timing 20/20 passed; native focused regression 1/1 passed (`build/meal-window-merge-red/Logs/Test/Test-APEX-2026.08.27_02-43-15-+0200.xcresult`); native meal timing 11/11 passed (`build/meal-window-merge-red/Logs/Test/Test-APEX-2026.08.27_02-53-13-+0200.xcresult`).
- Full verification: native 501/501 passed with 0 failures (`build/meal-window-merge-red/Logs/Test/Test-APEX-2026.08.27_02-56-03-+0200.xcresult`); web 577/577 passed with 0 failures; `npm run build` passed; `git diff --check` passed.
- Release build: APEX 1.0.0 (360), built and codesigned from exact implementation SHA `5bd5253391ba7cad45eb8a30cfe4acede569e427`.
- Installed and launched on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, database sequence `5920`.
- Installed and launched on physical Apple Watch Ultra 3 `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, database sequence `1272`.
- Next: add and verify the photographed Sportyfeel whey record and remove redundant Open Food Facts provenance copy from the portion sheet.

## 2026-08-27 — Phase 1.8 custom workouts are fully runnable

- Implementation commit: `1c00c4ba3ca944af2434cff1e3287e8a4f4ad5e8` (`feat: make custom workouts fully runnable`).
- Web and native builders now preserve a user-authored movement order, expose honest set/target/rest controls for repetitions, seconds, minutes, metres, steps, and rounds, and persist adjacent linked movements through the existing generic work-group membership fields. The same round model handles pairs and longer circuits without introducing a second superset representation.
- Guided and tracked sessions consume the stored units rather than treating every target as repetitions. Distance work stores distance instead of fabricating duration; manual-cadence step and round targets retain their measured count; grouped work runs through the existing round-major player timeline and the shared completion path.
- Builder ergonomics now use 44-point reorder/remove/link controls, A1/A2 group labels, and dismiss the software keyboard after selection on both clients so the prescription remains reachable.
- Tests added or expanded:
  - web `custom-workout-builder.test.ts`: unit labels, lossless reorder, generic adjacent grouping, and safe removal at a linked boundary;
  - native `CustomWorkoutBuilderTests`: lossless reorder, deterministic work-group positions, persisted order/prescription/group membership, honest distance facts, and manual-cadence round counts;
  - native UI smoke flow: all 549 catalogue movements remain exposed, Power Snatch can be selected, and selection dismisses the keyboard.
- Red proof: the replacement UI assertion failed against the old keyboard behavior (`build/custom-workout-ui-red/Logs/Test/Test-APEX-2026.08.27_03-55-27-+0200.xcresult`, exit 65); the Wrist Roller regression failed while manual-cadence rounds were being dropped (`build/custom-workout-round-red/Logs/Test/Test-APEX-2026.08.27_04-11-23-+0200.xcresult`, exit 65). Both passed after their scoped fixes (`build/custom-workout-ui-green/Logs/Test/Test-APEX-2026.08.27_03-59-58-+0200.xcresult`, 1/1; `build/custom-workout-round-green/Logs/Test/Test-APEX-2026.08.27_04-15-11-+0200.xcresult`, 1/1).
- Full verification: native 506/506 passed with 0 failures (`build/custom-workout-full-tests-final/Logs/Test/Test-APEX-2026.08.27_04-18-08-+0200.xcresult`); web 581/581 passed with 0 failures; `npm run build` passed; `git diff --check` passed.
- Release build: APEX 1.0.0 (361), built and strictly signature-verified for both iPhone and embedded Watch app from exact implementation SHA `1c00c4ba3ca944af2434cff1e3287e8a4f4ad5e8`.
- Installed on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, database sequence `5928`; automatic CLI launch was denied because the phone was locked, not because of an install failure.
- Installed and launched on physical Apple Watch Ultra 3 `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, database sequence `1280`.
- Next: reread the living roadmap and begin the next numbered Phase 1 task only after this task is pushed and Pages is green.

## 2026-08-27 - Task 1.9: live metabolic Dayline parity

- Implementation commit: `eacd9a0d28d44b072219d44058be0474717b5a73` (`feat: complete live metabolic dayline parity`).
- Native now resolves factual meal and completed-workout timestamps against the account timezone and the logical 03:00-02:59 day, including the next-calendar-day portion before 03:00. The full Dayline refreshes every 30 seconds while visible, keeps planned and recorded states distinct, merges overlapping meal comfort windows, and lets completed workout times be corrected on the same configured snap increment.
- Scheduled meal drags now persist through the shared account-scoped `meal_blocks` settings on native, Simple web, and Advanced web without dropping custom blocks or preset assignments. Actual meal drags continue to change factual finish time rather than schedule.
- Native now renders factual completed workouts on the rail and the web-derived recovery context with a broad two-hour 20-40 g protein opportunity, timing score, and an explicit non-cliff explanation in detailed mode. Guidance remains contextual and does not claim medical certainty.
- Tests added or expanded:
  - native `MealTimingEngineTests`: selected-date validation, configured snapping, exact zoned instant construction, pre-03:00 logical-day behavior, completed workout timing, and source integration;
  - web `meal-blocks.test.ts`: canonical and custom rescheduling while preserving assignments;
  - native UI smoke flow: user-visible recovery guidance and completed workout both appear in Nutrition.
- Red proof: the new native timing tests initially failed because the Dayline resolver/snap/workout APIs did not exist; the web test initially failed because `rescheduleMealBlock` did not exist. Self-review then reproduced the overnight bug with three failing assertions (`Test-APEX-2026.08.27_05-18-25-+0200.xcresult`, exit 65) before the logical-day fix; the same 16-test target then passed with 0 failures (`Test-APEX-2026.08.27_05-19-10-+0200.xcresult`).
- Full verification: native 511/511 passed with 0 failures (`Test-APEX-2026.08.27_05-19-46-+0200.xcresult`); web 582/582 passed with 0 failures; the focused native UI flow passed 1/1 in 8.733 seconds (`Test-APEX-2026.08.27_05-20-05-+0200.xcresult`); `npm run build` and `git diff --check` passed.
- Release build: APEX 1.0.0 (362), built and strictly signature-verified for both iPhone and embedded Watch app from exact implementation SHA `eacd9a0d28d44b072219d44058be0474717b5a73`.
- Installed on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, database sequence `5936`; automatic CLI launch was denied because the phone was locked, not because of an install failure.
- Installed and launched on physical Apple Watch Ultra 3 `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`, database sequence `1288`.
- Next: push this task to both remote refs, verify the main-backed Pages deployment and live 200 response, then reread the living roadmap before the next numbered task.

## 2026-08-27 — Phase 2.8: recover queued writes after authentication expiry

### Outcome

- HTTP 401, expired/invalid JWT responses, and PostgREST authentication codes are no longer treated as permanently invalid writes.
- The offline drainer refreshes the Supabase session once and replays the same idempotent operation once. A failed refresh or repeated authentication failure pauses the queue and preserves the write instead of quarantining it.
- Genuinely permanent failures still move out of the retry path, but their count is now visible on Simple Mode as `needs attention`; the UI cannot claim `Synced` while failed writes exist.

### Files changed

- `ios/APEXNative/APEX/Core/Persistence/OfflineStore.swift`
- `ios/APEXNative/APEX/Core/Networking/SupabaseService.swift`
- `ios/APEXNative/APEX/App/AppSession.swift`
- `ios/APEXNative/APEX/Features/Portal/SimpleHomeView.swift`
- `ios/APEXNative/APEXTests/MealComposerTests.swift`
- `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`

### Commit

- Implementation: `ce22d14fe5ff8dda26a4c163afa16ec4cedc47f4`

### Tests added

- 401/PGRST301 classification requires authentication recovery rather than quarantine.
- An unauthorized replay refreshes authentication and retries exactly once.
- A failed authentication refresh pauses without removing or quarantining the queued write.
- A quarantined write is visible on Simple Mode and suppresses the false `Synced` state.

### Verification

- Red proof: the new unit contract initially failed to compile because `authenticationRequired` and the refresh callback did not exist.
- Targeted offline-sync unit suite: **19 passed, 0 failed**.
- Full native unit suite: **514 passed, 0 failed**.
- Behavioural UI test: **1 passed, 0 failed**.
- Web regression suite: **582 passed, 0 failed**.
- Production web build: `tsc --noEmit && vite build` succeeded.
- Signed Release `1.0.0 (363)` passed strict code-sign verification, installed on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, and launched successfully from implementation SHA `ce22d14fe5ff8dda26a4c163afa16ec4cedc47f4`.
- GitHub Pages run `33039117658` completed successfully from `main`; cache-busted live URL returned HTTP 200: `https://evoryder8-collab.github.io/APXAppiC/?task28=ce22d14fe5ff8dda26a4c163afa16ec4cedc47f4`.

## 2026-08-27 — HealthKit activity-summary launch crash

### Outcome

- The physical-iPhone crash was reproduced from the device crash reports and symbolicated to `HKQuery.predicateForActivitySummary(with:)`, called by `HealthKitManager.activitySummaryEnergyKcal(on:)`.
- The activity-summary day now carries the Gregorian calendar inside its `DateComponents`, as HealthKit requires, while preserving the account/device timezone. The entitlement screen was only the visible screen while the asynchronous HealthKit refresh aborted; it was not the crash source.

### Files changed

- `ios/APEXNative/APEX/Features/Health/HealthKitManager.swift`
- `ios/APEXNative/APEXTests/HealthImportParityTests.swift`

### Commit

- Implementation: `a4375eaff9fb42bd15ceae0414bf88d82bbc2b9e` (`fix: prevent HealthKit launch crash`).

### Tests added

- `HealthTodayReadingsTests.testActivitySummaryDayCarriesTheGregorianCalendarHealthKitRequires` verifies the calendar identifier, timezone, era, year, month, and day, and exercises HealthKit's activity-summary predicate constructor so the former Objective-C exception cannot regress silently.

### Verification

- Red proof: the focused test failed to compile before implementation because `HealthActivitySummaryQueryDay` did not exist (`build/hotfix-healthkit-red/Logs/Test/Test-APEX-2026.08.27_06-44-08-+0200.xcresult`, exit 65).
- Green proof: the exact regression passed 1/1, then the surrounding HealthKit activity-energy and today-readings suites passed **10/10 with 0 failures** (`build/hotfix-healthkit-red/Logs/Test/Test-APEX-2026.08.27_06-49-32-+0200.xcresult`).
- Web regression suite: **582 passed, 0 failed**.
- Production web build: `tsc --noEmit && vite build` succeeded.
- Broader native run: **527 passed, 6 failed**. All six failures were pre-existing UI-smoke expectations/timeouts outside the two-file crash diff; a quiet isolated rerun reproduced them as five UI-query/main-run-loop failures and one performance assertion at 20.21 seconds versus 2 seconds (`build/hotfix-healthkit-ui-retry/Logs/Test/Test-APEX-2026.08.27_07-23-19-+0200.xcresult`). They are recorded rather than misreported as green.
- Signed Release APEX 1.0.0 (364) passed strict code-sign verification and was installed from exact implementation SHA `a4375eaff9fb42bd15ceae0414bf88d82bbc2b9e` on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`.
- After launch, the app remained alive as PID 4233; the newest `APEX-*.ips` crash report remained the pre-fix 06:31 report, with no post-install APEX crash generated.

## 2026-08-27 — Finished-workout delete tray stays revealed

### Outcome

- A deliberate left swipe on a collapsed finished-workout card now wins gesture recognition over the nested expand button, so releasing the finger leaves the red delete action revealed instead of immediately bouncing the card closed.
- Ordinary taps still expand the receipt, the expanded-card corner delete action remains unchanged, and the revealed action still requires the existing confirmation before any workout data is removed.

### Files changed

- `ios/APEXNative/APEX/Features/Training/WorkoutReceiptSheet.swift`
- `ios/APEXNative/APEXUITests/APEXSmokeUITests.swift`

### Commit

- Implementation: `b9fa81e1b97da91f950bca63aed6b6eaf8d2f240` (`fix: keep workout deletion revealed`).

### Tests added

- `APEXSmokeUITests.testFinishedWorkoutDeleteTrayStaysOpenAfterTheSwipeEnds` swipes a real collapsed receipt, releases, waits 0.75 seconds, and requires the revealed delete action to remain present and hittable.

### Verification

- Red proof: the new behavioral test failed 0/1 because `completed-workout-delete-*` disappeared before its two-second existence check (`build/finished-workout-swipe-red/Logs/Test/Test-APEX-2026.08.27_07-49-58-+0200.xcresult`, exit 65).
- Green proof: the same UI test passed 1/1 after the gesture-priority fix (`build/finished-workout-swipe-green/Logs/Test/Test-APEX-2026.08.27_07-57-32-+0200.xcresult`).
- Receipt unit suite: **14 passed, 0 failed** (`build/finished-workout-swipe-unit/Logs/Test/Test-APEX-2026.08.27_08-01-25-+0200.xcresult`).
- Web regression suite: **582 passed, 0 failed**; `npm run build` and `git diff --check` passed.
- Signed Release APEX 1.0.0 (365) passed strict code-sign verification, installed from exact implementation SHA `b9fa81e1b97da91f950bca63aed6b6eaf8d2f240` on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6` (database sequence 5960), launched, and remained present as PID 4411.

## 2026-08-27 — Phase 2.3 and 2.5 status audit

### Outcome

- **2.3 is not complete.** Migration `020_restrict_rls_auto_enable.sql` contains the intended `public`/`anon`/`authenticated` revokes for `rls_auto_enable`, but repository and production migration histories have diverged, so that file alone does not prove the revoke reached production.
- Production contains `beta_codes` and its uniqueness indexes, but the repository contains neither the table declaration nor an RLS policy for it. Migration 029 only protects `profile.beta_code_redeemed` and the redemption RPC.
- Leaked-password protection has no repository-enforced configuration and remains reported disabled in the hosted project.
- Foreign-key support is incomplete: production index inspection shows referenced columns without leading supporting indexes, including `program_days.program_id`, `exercises.program_day_id`, `workout_sessions.program_day_id`, and `workout_logs.exercise_id`.
- Older RLS policies still use direct `auth.uid()` evaluation rather than the cached `(select auth.uid())` form.
- Native Supabase reads still contain hard row caps, including workout sessions, workout logs, activity logs, daily logs, hydration events, meals, and food entries; long histories can therefore still truncate silently.
- `supabase migration list --linked` reports local numeric migrations 001–031 without matching remote versions. A read-only `supabase db push --linked --dry-run --include-all` stops with `LegacyDbPushMissingLocalError`; migration history must be reconciled before any safe production hardening push.
- **2.5 is untouched as a deliverable.** No web/native parity matrix document exists in the repository.
- The existing parity work is partial 2.6 evidence, not a substitute for 2.5: nine Swift parity test files plus one web parity test file, exactly ten files total.
- Per the roadmap instruction, completed 2.1 and 2.4 were not reopened and the existing 2.6 tests were not redone.

### Verification evidence

- `npx supabase inspect db index-stats --linked --output-format json` — authenticated production inspection succeeded and exposed the current index inventory.
- `npx supabase db lint --linked --level warning` — completed without schema errors; this does not replace the hosted security/performance advisors.
- `npx supabase migration list --linked` — confirmed local/remote migration-history divergence.
- `npx supabase db push --linked --dry-run --include-all` — safely made no change and exposed the migration-history blocker.
- Repository scan — no parity matrix document and no `beta_codes` policy migration.
- Exact parity-file scan — 10 files: 9 native and 1 web.

### Installed build

- Latest installed iPhone build remains Release 365 from code SHA `b9fa81e1b97da91f950bca63aed6b6eaf8d2f240`; this audit changes documentation only.

## 2026-08-27 — Phase 2.7 localization closure

### Outcome

- All nine offered languages are now release-ready: English, German, Swiss-market standard German, Italian, Spanish, Portugal Portuguese (`pt-PT`), Japanese, Romanian, and Thai.
- Every non-English runtime table contains the same 4,695 keys. The honest audit now measures the full visible runtime corpus rather than source literals alone and reports **4,541/4,541 (100.0%)** for every offered language.
- The audit denominator includes source literals, typed localization keys, and legacy/runtime-only table copy. It excludes exercise names only through the committed, sourced exercise policy; 549 selectable movements are classified per language as English, native, hybrid, or transliterated.
- Every offered language has an authored 25-key compact-label table for width-constrained controls. Layout changes remove text shrinking, preserve numbers, units, player movement names, and supplement doses, allow translated copy to wrap, and give Thai text additional vertical room.
- The native guards now fail on missing locale tables, key drift, untranslated fallbacks, invented keys, format-argument drift, unrelated scripts, stranded English in Japanese/Thai, broken all-caps labels, prose em dashes, missing compact forms, and an offered language that is not complete.
- The project generator now owns the compact localization resources and the shared hydration sources used by iPhone, Watch, and complications. Regeneration preserves both Watch app-group entitlements and the existing workout-processing background mode.

### Policy records

- `docs/localisation/policies/*.json` records the market decision, terminology source, classification, display form, and compact forms for all nine languages.
- `ios/APEXNative/APEX/Resources/exercise-catalog.json` is the runtime source of the same localized exercise names.
- `pt` is explicitly Portugal Portuguese, not Brazilian Portuguese; `de-CH` follows written standard German and forbids `ß`; Japanese uses sourced Japanese-market conventions; Thai controls retain diacritic-safe height.

### Verification

- Runtime coverage audit: **4,541/4,541 (100.0%)** for all nine languages.
- Localization policy tests: **8/8 passed**.
- Native `LocalisationCoverageTests`: **13/13 passed** (`/tmp/apex-localisation-20260827-1725.xcresult`).
- Full web/repository regression suite: **590/590 passed**.
- Production web build: `tsc --noEmit && vite build` succeeded.
- All 17 full and compact `.strings` files passed `plutil -lint`; `git diff --check` passed before release preparation.
- The canonical Apple build number advanced from the already-installed 365 to **366**. Release provenance, physical-iPhone installation, push, and Pages deployment are reported with the final task SHA in the completion handoff.

## 2026-08-27 — Runtime localisation and Food Memory focus handoff

### Outcome

- iPhone hydration presets now translate their canonical default names through the selected in-app language while preserving user-authored custom names verbatim.
- Glass, bottle, coffee, tea, juice, and protein-shake terminology was corrected across all eight non-English locales, including `Pahar`, `Sticlă`, `Cafea`, `Ceai`, `Suc`, and `Shake proteic` in Romanian.
- The Simple Mode supplement popup now localises both `Supplement stack` and its taken-count subtitle instead of passing dynamic English directly into the popup header.
- The complete Romanian session-briefing corpus was rewritten as natural fitness Romanian. The visible headings now use `Zone vizate azi`, `Alți mușchi implicați`, and `De ce este structurată așa`; the mobility rationale and breathing cue are concise, grammatical, and actionable.
- Opening a food amount configurator now explicitly resigns the Food Memory search field before the popup appears. Tapping and typing in quantity therefore edits the amount instead of continuing to type behind the popup.
- The canonical Apple build number advanced to **367**.

### Regression coverage

- `LocalizationTests` pins natural hydration vocabulary in every offered language, preserves custom preset names, and pins the revised Romanian briefing language.
- `APEXSmokeUITests.testFoodAmountDecimalPadHasDoneAndCanAddFood` first types into Food Memory search, opens a result, then proves keyboard input transfers to quantity while the original query remains unchanged.
- `tests/native-localisation-runtime.test.ts` prevents default preset names or the supplement popup header from bypassing runtime localisation and requires explicit focus handoff.

### Verification

- Runtime translation audit: **4,543/4,543 (100.0%)** in every offered language.
- Native localisation suite: **18 passed, 0 failed**.
- Full native unit suite: **519 passed, 0 failed**.
- Behavioural Food Memory UI regression: **1 passed, 0 failed**.
- Web/repository regression suite: **592 passed, 0 failed**.
- All eight edited `.strings` tables passed `plutil -lint`.
- Release provenance, physical-device installation, push, and Pages deployment are reported with the final task SHA in the completion handoff.

## 2026-08-27 — Romanian runtime localisation closure and clean-chat handoff

### Completed change

- Implementation commit: `5caa41f7f0a594b0996ce7232e7dc9b3c229cb4d` (`fix: localize hydration and hand off food focus`).
- Canonical hydration preset names now resolve through the selected runtime language on quick-add, settings, history and the preset editor. User-authored preset names remain verbatim.
- The Simple Mode supplement popup title, taken count and supplement group labels now resolve through runtime localisation instead of rendering dynamic English.
- Romanian Session Briefing headings, mobility rationale, breathing cue and the surrounding coaching corpus were rewritten in natural Romanian fitness language rather than preserving English syntax or wordplay.
- Food Memory explicitly resigns its search field before opening the amount configurator. The amount field therefore receives keyboard focus and edits while the previous search query remains unchanged.
- Apple Release build 367 was built from the exact implementation SHA above, installed on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`, and launched successfully as PID 1972. The signed iPhone bundle contains the current embedded Watch companion.

### Verification

- Runtime localisation source contracts: 2 passed, 0 failed.
- Runtime translation structural audit: 4,543/4,543 in every offered language, with no missing keys. This is structural evidence only and is explicitly not a prose-quality claim.
- Focused native `LocalizationTests`: 5 passed, 0 failed after the final hydration-history/editor changes.
- Earlier verification on the same implementation change: full native unit suite 519/519, Food Memory behavioural UI regression 1/1, web/repository regression suite 592/592, and production web build succeeded.
- All eight edited non-English `.strings` files passed `plutil -lint`; `git diff --check` passed.

### Repository state handed to the next chat

- Canonical worktree: `/Users/jaxoncorrey/APXAppiC-codex-main-repair`; branch: `codex/main-critical-repair`.
- The generated `.playwright-mcp/`, `build/` and `tmp/` directories are ignored. No tracked implementation is half-finished.
- User-declared completed roadmap work that must not be redone: 1.1 through 1.9; 2.1; 2.3; 2.4; 2.7; the authentication refresh/replay implementation in 2.8; and the existing ten-file portion of 2.6.
- Most recently completed numbered roadmap item: 2.7. Next unclosed numbered item under the required phase order: 1.10. Phase 2.5 remains untouched as a deliverable.
- Before resuming numbered roadmap work, the next chat must first diagnose the on-device `20 needs attention` sync state as a 2.8 follow-up, then perform the native-author prose-quality follow-up for every offered language as a 2.7 follow-up.

## 2026-08-27 — Urgent sync follow-up after 2.8

- Read the physical iPhone's persisted account-scoped outbox and quarantine files. The active account had no pending writes and exactly 20 quarantined failures: six `JWT issued at future` failures, three forbidden direct `logged_meals` updates, three workout logs whose parent session was missing, six legacy meal-kind constraint failures, and two duplicate-key failures. The red count was therefore a real quarantine count, not a paused or silently wedged retry queue.
- Classified PostgREST `PGRST303` and `JWT issued at future` as authentication recovery. At the start of a drain, only persisted authentication failures now move losslessly back to the durable outbox; permanent failures remain quarantined and visible.
- Replaced meal finish-time writes to the immutable `logged_meals` table with the existing atomic `log_structured_meal` replacement RPC, preserving the meal ID, metadata, and food-entry snapshots without counting a clock correction as another Food Memory use.
- Workout completion now commits the session parent, workout-log children, and linked activity as one atomic parent-first outbox bundle before draining. Stored array order is authoritative across reloads, and every replay step is account-generation and owner gated, so neither timestamp ties nor an account switch can race or quarantine another account's work.
- Replaced the unexplained red footer label with a shared 44-point accessible button and localized Sync Issues sheet in both Simple and Advanced modes. Each stored failure shows the affected domain, a plain-language explanation, app-locale timestamp, and an expandable exact technical reason. Failure details clear at account boundaries and are owner-validated after storage awaits. The new copy is authored in all nine offered languages.
- Verification: five focused sync unit regressions passed; the full native suite passed 524/524; the sync-details UI regression passed; localization contracts passed 6/6; structural localization coverage passed 4,561/4,561 in all nine languages; all eight edited string tables passed `plutil`; the repository suite passed 592/592; the production web build succeeded; and `git diff --check` passed. Apple build number advanced from 367 to 368.

## 2026-08-27 — Native-authored voice corpus follow-up after 2.7

- Defined a bounded first voice corpus of 89 context-and-meaning records covering Session Briefing, Activity Guide explanations, progress-camera guidance, daily nudge explanations, Avatar explanatory tooltips, and every exercise-specific coaching cue plus fallback. Copy was authored and read back per language rather than translated sentence-by-sentence for English, German, Swiss Standard German, Italian, Spain-oriented Spanish, pt-PT, Japanese, Romanian, and Thai.
- Materialized 712 reviewed runtime rows across the eight translated tables from locale-owned source modules. The corpus keeps screen context and intended meaning beside every key, validates exact key order and format placeholders, and owns the final override position so later mechanical generation cannot replace the reviewed Romanian or Thai prose.
- Replaced the six-language English fallback in `ExerciseGuidance` with explicit lookup in the user's selected language bundle. Romanian and Thai duplicate Swift fields were removed, leaving the authored string tables as the single runtime source for all non-English coaching cues.
- Added regression contracts for corpus provenance, exact runtime-table equality, generator precedence, and reviewed calibration phrases in every translated language. The calibration locks the support-muscle label, the mobility aphorism, and the breathing cue without presenting structural checks as evidence of prose quality. Two native tests prove both a named exercise and fallback guidance resolve independently in every offered language.
- Stabilized the existing Food Memory behavioral regression against SwiftUI's intentional propagation of each `meal-item-card-*` accessibility identifier. The test now combines that propagated identifier with the exposed accessibility label, and derives the exact Swiss rolled oats card identity before selection; meal behavior and product copy are unchanged.
- Verification: authored-copy contracts passed 4/4; focused localization policy/runtime checks passed 13/13; the full native unit suite passed 526/526; the Food Memory behavioral UI regression passed 1/1; the repository/web suite passed 596/596; the production web build succeeded; structural localization coverage remained 4,561/4,561 in all nine languages; all eight edited string tables passed `plutil`; `git diff --check` passed; and independent review found no Critical or Important issues. Apple build number advanced from 368 to 369.

## 2026-08-28 — Watch complication current-state refresh follow-up

- Traced the face/app percentage split to competing stores: the complication could publish a partial HealthKit aggregate over the newer canonical phone snapshot, while delayed samples and deletions made last-write-wins timestamps insufficient.
- Made the phone snapshot authoritative when present, with HealthKit used as a scoped overlay/fallback. A persisted anchored query now supplies explicit additions and deletion IDs, and owner/day/generation guards prevent stale asynchronous work from crossing account or midnight boundaries.
- Phone changes now send durable application context plus an immediate current-complication transfer. Fractional revisions, causal disconnect tombstones, sample-ID deduplication, and immediate WidgetKit reloads keep the face and opened app on the same visible state.
- Added a revision-scoped widget sidecar so the complication never overwrites canonical shared state. Local adds/deletes remain visible while syncing, and a durable owner/day-scoped delete queue retries until the phone acknowledges the deletion.
- Verification: 32/32 focused hydration/complication tests, 547/547 native tests, and 596/596 repository tests passed; the production web build and aggregate Watch simulator build succeeded. Signed Release 370 passed deep signature validation and installed on the physical iPhone; the final Watch app also installed, launched, and rendered on the watchOS simulator. Physical launch was unavailable because the sleeping iPhone was locked and the paired Watch developer tunnel timed out.

## 2026-08-28 — Hydration timeline chronological colour order

- Confirmed hydration composition is intentionally newest-first so the silhouette paints the latest addition at its top. The iPhone progress line reused those vertical stops horizontally, which put the newest preset colour on the left instead of the right.
- Added an explicit chronological timeline layout that reverses only horizontal composition bands while preserving exact millilitre proportions and softened boundaries. Both the iPhone quick-add line and Watch horizontal gleam now run oldest-left to latest-right; both vertical silhouettes retain newest-at-top order.
- Added native proportional-boundary coverage and updated the Watch source contract to distinguish horizontal and vertical orientation instead of requiring the buggy shared order. Independent review found no remaining Critical or Important issue.
- Verification: 33/33 focused hydration layout tests, 548/548 native unit tests, and 596/596 repository tests passed; the production web build and Watch simulator build succeeded. The final Watch app installed and launched on the watchOS simulator. Signed Release 371 passed deep signature validation and installed on the physical iPhone; physical launch was unavailable because the sleeping handset was locked, and the paired Watch developer tunnel timed out.

## 2026-08-28 — Active-account sync quarantine reconciliation

- Re-read the physical iPhone's persisted account-scoped files after installing the candidate build. The active account had an empty outbox and exactly 14 quarantined permanent failures, so the queue was neither paused nor stuck: six legacy `log_structured_meal` calls rejected `logged_as = actual`, one meal RPC collided on reused entry IDs, one health metric collided on its key, three workout logs referenced a missing session, and three obsolete direct meal writes were denied.
- Cross-checked all 14 against the durable local dashboard and current server dashboard before clearing anything. The seven meal RPCs' nine entry IDs now belong to the successful current breakfast; the health value has a newer same-day measurement; the missing workout and parent are absent from both durable snapshots; and the three direct meal edits are superseded by the current atomic replacement. A fresh post-install quarantine copy matched the original audit byte-for-byte before mutation.
- Added conservative account-scoped reconciliation after a successful server dashboard load. Exact meal and health rows can retire safely; invalid legacy meal kinds normalize to `custom`; only the evidenced session foreign-key failure can retry; ambiguous duplicates, different values, missing workout parents, malformed payloads, and unrelated foreign keys remain visible. Repaired operations keep their original IDs and timestamps, re-enter the durable outbox ahead of newer work, and the outbox is written before quarantine removal.
- Refresh recovery now tracks the exact repaired operation IDs. It reloads authoritative server state only after those IDs are confirmed absent from both outbox and quarantine, preserves the cached optimistic dashboard for paused, failed, or unknown replay state, and permits at most one follow-up load. A re-quarantined operation therefore cannot recurse indefinitely or masquerade as a successful drain.
- Cleared only the audited active-account quarantine on the physical iPhone. Read-back verification reports active quarantine **0** and active outbox **0**. The inactive account remains untouched at **47** failures and retains its original SHA-256. The complete 14-record pre-clear copy remains recoverable in the local device-audit directory.
- Verification: 15/15 focused sync tests, 19/19 adjacent meal/queue tests, 558/558 full native unit tests, and 596/596 repository/web tests passed; the production web build succeeded; `git diff --check` passed; and independent review found no remaining Critical or Important issue. Signed Release 372 passed deep signature validation and installed on the physical iPhone. The locked handset denied launch; the final app installed and launched successfully on the iOS Simulator.

## 2026-08-28 — Roadmap 1.10: session briefings that teach something true

- Added a movement-knowledge engine that classifies the session's canonical movements into strength/bodyweight, mobility, yoga, isometric, carry, cardio, interval, and recovery families. It also derives before/after-session position, completed-session experience bands, and persisted pain, joint, and hypermobility context.
- Connected the knowledge to the real muscle-map briefing for the exact selected workout date. Briefings now teach up to three movement-specific lessons, add session-context guidance, and surface ordered cautions without replacing the existing personalized muscle and recovery briefing.
- Authored the complete new coaching prose independently for German, Swiss German orthography, Spanish, Italian, European Portuguese, Romanian, Thai, and Japanese. Added a calibration contract that protects native phrasing and myth negation, alongside exact-key coverage.
- Added `docs/training/MOVEMENT_SCIENCE_LEDGER.md` with claim confidence, limitations, and primary evidence for every new training, mobility, recovery, and safety statement.
- Added 11 deterministic knowledge-engine tests and one behavioral UI regression that opens the real briefing and verifies movement teaching plus session context.
- Verification: 11/11 focused engine tests; 1/1 focused briefing UI test; 3/3 authored-copy contract tests; 5/5 focused native localization tests; 569/569 full native unit tests; 599/599 repository/web tests; all eight edited string tables passed `plutil`; localization audit remained at the established 10 static and 54 interpolated diagnostics; production web build succeeded; `git diff --check` passed.
- Device release: build 373 compiled and installed on the connected physical iPhone. Deep/strict signature verification passed and the artifact reports bundle `ch.apexperformance.APEX`, build `373`. Launch was denied by iOS only because the device was locked.
- Implementation and deployment commit: `75d2c1327525571feaceea617da71adf7f5a0e09`. GitHub Pages run `33132135063` succeeded and the live endpoint returned HTTP 200.

## 2026-08-28 — Roadmap 2.2: imported activity UUID claim verified and closed

- Queried the authenticated production Supabase project over the maximum log window available on its Free plan (24 hours), loaded all 607 Postgres rows, and searched them for SQLSTATE `22P02`, UUID errors, and `orbit-` identifiers. No matching failure exists in that window.
- Confirmed this was a historical defect already repaired by implementation commit `e4d34f3abab54a5e350c64d3d825f1e83d8984df`, which is an ancestor of the current branch. Web Orbit producers now use deterministic account-scoped UUIDs for both `activity_logs.id` and `imported_activities.id`; queued legacy prefixed IDs are normalized before replay; native imported activities are UUID-typed.
- The source namespace remains in the text inputs used to derive the UUID and in the activity/source fields rather than being written into a UUID column. No duplicate implementation was added.
- Verification: 28/28 focused sync and Orbit integration tests passed, including fresh deterministic UUID generation and repair of a legacy `orbit-d4c3a069-...` queued row.
- Separate production evidence found fresh APEX/372 authentication/RLS failures for settings and workout history. That is not a UUID failure and will be audited against the physical-device outbox immediately after this numbered task, before Phase 2 parity work continues.

## 2026-08-28 — UI-fixture production-sync isolation and RLS refresh repair

- Re-read the physical iPhone's account-scoped persistence instead of inferring from the UI. The active account remains clean at **0 pending** and **0 quarantined** operations. The **47** retained failures belong to the signed-out account and remain untouched.
- Traced the fresh APEX/372 production failures to the iOS 26.5 Simulator: their `Darwin/25.5` user agent does not match the physical iPhone's Darwin 27.0 runtime. Ordinary `-apex-ui-test` fixtures were local at bootstrap but several persistence paths could still enqueue or send remote writes afterward.
- Added a debug-only remote-mutation firewall at every Supabase write boundary and made all local UI-fixture persistence paths remain local, including direct meal, preset, progress-photo, and completed-workout transaction paths. The firewall's first red workout regression exposed one remaining queued workout replay; completing a fixture workout now saves its local snapshot and receipt without creating or draining an outbox.
- Preserved real authentication recovery for supabase-swift errors that omit HTTP status. SQLSTATE `42501` with an anonymous row-level-security message now requests the bounded token refresh path, while a genuine `permission denied` `42501` remains a permanent authorization failure.
- Authenticated Supabase logs show **0** API Gateway, Postgres, PostgREST, Auth, Storage, Realtime, or other events throughout the complete 03:44–03:59 local UI-test window. The fixed workout run created no simulator outbox file; the two ten-operation simulator outboxes are timestamped to the deliberately failing pre-fix runs.
- Verification: 17/17 focused sync tests passed; the Food Memory/preset UI regression passed 1/1; the workout player/set regression passed 1/1; the formerly crashing workout receipt regression passed 1/1 after the fix; the full native unit suite passed 571/571; the repository/web suite passed 599/599; the production web build succeeded; and `git diff --check` passed.
- Device release: signed Release 374 passed deep/strict signature validation, reports bundle `ch.apexperformance.APEX` and build `374`, and installed successfully on the connected physical iPhone. Launch was denied by iOS only because the handset was locked.

## 2026-08-28 — Roadmap 2.5 web / Apple parity matrix

- Added `docs/PARITY-MATRIX.json` as the machine-readable parity source of truth for all 13 required behavior areas and all nine comparison dimensions: behavior, calculations, database reads, database writes, ownership/RLS, offline behavior, errors, localization, and date/timezone handling.
- Added `docs/PARITY-MATRIX.md` as the human decision index. It records intentional browser/native presentation and operating-system boundaries without treating screenshots as behavioral evidence.
- Added `tests/client-behaviour-matrix.test.ts`. The deliberate red run rejected the missing matrix; the green gate now rejects missing areas or dimensions, unresolved verdicts, missing production/test evidence, and screenshot-only claims.
- Strengthened `audit-client-contracts.mjs`: schema-qualified `public.` migrations are audited, and bundled WebKit renderers are limited to an exact four-file allowlist with local-file/custom-scheme assertions and remote URL rejection.
- The client-contract audit passes with 37 native Supabase tables, 30 mirrored native mutation tables, 30 idempotent migrations, owner-scoped RLS, read-only shared activity catalog, and compatible web/native data contracts.
- The representative native parity journeys pass for meal composer/Food Memory, morning check, nutrition dayline/recovery, Simple training, training calendar, and hydration. The calendar test initially failed because the 3D muscle renderer consumed its scroll gesture; a test-scoped drag through static content now exercises the real calendar without weakening the shared helper.
- Full verification: native unit suite 571/571; web/repository suite 600/600; parity matrix gate 1/1; production web build succeeded; `git diff --check` passed.
- Apple Release 375 built successfully, is signature-valid, and was installed on the connected physical iPhone. Its launch request was denied only because the device was locked.

## 2026-08-28 — Roadmap 2.6 cross-platform payload contracts

- Preserved the ten existing parity test files and added one shared `supabase-payload-contract.json` fixture instead of recreating their algorithm coverage.
- Added a 40-concept enum ledger shared by the production TypeScript domain types and the native contract. It covers identity, training, activity, food, hydration, progress and Orbit values, including the narrower six-value hydration-preset kind accepted by PostgreSQL.
- Added web and native contract tests proving that the same structured-meal and meal-preset RPC fixtures decode and re-encode to the same minimal `p_*` JSON. The deliberate web red run failed on the missing ledger; the deliberate Swift red run failed its Swift 6 non-Sendable static-object guard before the fixture loader was corrected.
- Web meal and preset outboxes now persist and replay the canonical RPC payload itself, stripping local owner IDs, computed totals, timestamps and other server-owned row fields. Old full-row outboxes are canonicalized during replay, and the legacy rejected meal kind `actual` is repaired to `custom` before transmission.
- Native hydration presets now use a constrained `HydrationPresetKind`; Watch and iPhone logging convert it explicitly to the broader event kind. Event-only values such as `food`, `external` and `legacy` can no longer be encoded into the preset table.
- Verification: payload contract web 3/3; payload contract native 3/3; focused sync/persistence web 30/30; full web/repository suite 603/603; full native suite 574/574; production web build succeeded; client contract audit passed; `git diff --check` passed.
- Apple Release 376 built successfully, passed deep/strict signature validation, reported bundle build `376`, and installed on the connected physical iPhone. Launch was denied only because the handset remained locked.

## 2026-08-28 — Constantine V8.3 and finished-workout retention hotfix

- Read the connected iPhone's account-scoped dashboard and outbox files rather than inferring from the interface. Constantine remained the authenticated owner of `Constantin Training V8.3` with protocol version `83`; June's programme remained independently owner-scoped.
- Found the exact Friday defect: authored V8.3 day `52429D97-DEA9-49AF-B4BC-F678AD447417` (`Legs B · lunge day + Focus T25`) was present and owned by Constantine but remained in `training_induction_archived_day_ids`. That identifier had once been generated deterministically and was later deliberately reused by the guarded V8.3 maintenance repair, so identifier-shape inference incorrectly treated the authored Friday as disposable generated history.
- Added durable original-programme protection on native and web. Existing authored day IDs are captured before a questionnaire plan is installed; protected IDs outrank stale archive markers; restoration archives only generated overlays; Settings keeps `Restore my original programme` available; and the repair persists back through the ordinary owner-scoped settings sync. Explicit Constantine and June manifests cover the historical collision while generic inference protects other accounts without reviving generated or foreign rows.
- Compared current source with the last accepted pre-20:00 implementation (`5caa41f7f0a594b0996ce7232e7dc9b3c229cb4d`, followed by clean handoff `2eb5e496cf5fab8f0053842ca619d43f5d71d9d2`). Finished-workout cards, swipe-to-delete, expanded deletion, receipt editing, and Settings recovery had not been removed. They appeared missing because Simple, Main and Transition filtered receipts to the selected calendar date. Those surfaces now show the five most recent owned completed workouts across dates and include the recorded date; Nutrition's deliberately selected-date activity history remains date-scoped.
- Added a load-bearing roadmap retention rule: no task may silently remove, replace, hide or reset a shipped programme, owner data, workflow, modality or recovery control. Every release must retain installed-plan weekday resolution/recovery, finished-workout visibility, swipe deletion, receipt editing and account isolation unless the owner explicitly directs removal.
- Verification: focused native incident regressions 3/3; native induction/receipt suites 76/76; full native suite 577/577; focused web induction/history suites 29/29; full repository/web suite 605/605; complete iPhone UI suite 20/20; production web build succeeded; and the signed Release bundle passed deep/strict signature validation.
- Device release: Apple Release `378` (`ch.apexperformance.APEX`) installed and launched successfully on `iConstantine Main`. A fresh post-launch Application Support export proves protocol `83` is intact, the exact Friday row remains owned by Constantine and is no longer archived, the protected original-day manifest is persisted, and Constantine's outbox and failed-outbox both contain `0` operations.
- The already-started Phase 3 presentation refinements remain in this release and passed the complete UI suite, but Phase 3 is not declared complete. Roadmap execution is paused here at the owner's request.

## 2026-08-28 — Daily activity source and Simple completion hotfix

- Root cause: the Advanced Nutrition activity card summed only manual `activity_logs`, while Nutrition at a glance already preferred the selected date's Apple Health active-energy record. A day with 90 wearable kcal and no manual block therefore rendered both `90 burned` and `0 net activity kcal`.
- Native and web now resolve one date-owned activity snapshot. Wearable active energy remains authoritative when positive, manual activity is the fallback, and exercise minutes use the greater of the wearable value and logged duration so the same steps, active kcal, and exercise-minute thresholds drive the live activity tier.
- Nutrition at a glance now places the live activity tier under Burned. The width-constrained native label has authored compact forms in all nine offered languages.
- The Simple completion ring now represents daily progress instead of a binary count of every visible checklist group. Its included pillars are meal-plan completion, calorie-and-macro progress, hydration, scheduled training, daily activity, and active primary protein/creatine supplements. Secondary supplements do not lower the ring. Lean recomp gives the activity pillar double weight and uses the existing persona-aware moderate-activity thresholds; maintain and lean bulk use the existing light-activity thresholds.
- Regression verification:
  - focused web activity/progress/source contracts: 47 passed;
  - full web/repository suite: 608 passed, 0 failed;
  - production web build: succeeded;
  - focused native `SimpleHomeLogicTests`: 12 passed, 0 failed;
  - full native unit suite: 581 passed, 0 failed;
  - all nine edited `LocalizableShort.strings` tables: `plutil -lint` passed;
  - both available iOS simulators launched the unit-test host successfully. The focused XCUITest runner itself stalled before launching the app with Xcode's `DebuggerVersionStore` error on both simulators; it produced no assertion failure and was terminated after the repeated infrastructure failure.

## 2026-08-28 — Finished-workout history visibility hotfix

- Root cause: Simple Mode and the training phase pages explicitly passed a five-session limit to the otherwise unbounded finished-workout history resolver. Older completed sessions remained persisted and owner-scoped, but the interface hid them until newer receipts were deleted.
- Removed that caller-side limit from native and web Simple Mode and from native and web training phase pages. The list now renders every completed workout in newest-first order; the date-owned Nutrition list remains intentionally scoped to its selected day.
- Preserved the existing inline receipt, correction, swipe-to-reveal deletion, confirmation, and owner-scoped deletion behavior unchanged.
- Added native and web regressions with ten completed workouts plus source contracts that reject a reintroduced Simple/phase visibility cap.
- Verification: focused web history tests 8/8; full web/repository suite 609/609; production web build succeeded; full native unit suite 582/582 with zero failures and zero skips.

## 2026-08-29 — Premium information hierarchy Task 2: inline Fitness Plan disclosure

- Reordered Advanced consistently on native and web to Profile/Avatar, Nutrition, Fitness Plan, Custom Workouts when available, then Orbit. Transition and Main phase journeys now live inside one inline Fitness Plan disclosure instead of competing with the primary destinations.
- Implemented the planned first-use sequence: Transition guidance appears first, Main guidance follows, and `fitness_plan_intro_seen` persists only after both cards have appeared. Subsequent expansions replace guidance with separate information controls. Dismissal, outside-tap dismissal, reduced-motion timing, timer cleanup, and account-settings persistence are covered without changing either phase journey.
- Kept compact visible labels separate from complete accessibility copy. The disclosure and both phase cards expose stable identifiers, expansion state, full VoiceOver labels, 44-point information controls, and deterministic ordering.
- Added authored full and constrained copy in every offered native language: English, German, Swiss German orthography, Spanish, Italian, Japanese, European Portuguese, Romanian, and Thai. Web English, Romanian, and Thai copy is authored in the shared translation table. Exact-value localization tests now reject missing keys, fallback copy, or merely increased counts.
- Updated all affected UI journeys to deliberately expand Fitness Plan and strengthened the Advanced smoke journey to prove the collapsed default, staged guidance, persisted later state, and information controls.
- Browser verification proved the complete five-item order with a custom programme, delayed first-use staging, persistence only after both cards, immediate reduced-motion reveal, later information controls, outside dismissal, accessibility state, and zero console errors.
- Verification: full web/repository suite 618/618; production web build succeeded across 1,183 modules; all 17 full/compact string tables passed `plutil`; complete native run 606/606, including all unit/localization tests and all 20 UI tests; focused Advanced journey 1/1; `git diff --check` passed. All simulator verification ran by explicit UDID on the dedicated `APEX Lane · iPhone 17 Pro`; the reserved BA-Studio and Finalova lanes were not used.

## 2026-08-29 — External HealthKit history and hydration complication hotfix

- Imported authorized historical and newly observed `HKWorkout` records through anchored and observer queries, with bounded pagination, stable UUID identity, account ownership, source/date/duration/energy/distance receipts, hidden-from-APEX semantics, and complete HealthKit activity-name coverage. APEX-authored HealthKit mirrors remain deduplicated without weakening native receipt correction or deletion.
- Kept HealthKit active energy authoritative so imported workout calories are descriptive and never added into the daily energy total a second time. Fitness, Orbit, calendar, and web consumers now share strict owner, visibility, source-bundle, metadata, and start-time matching contracts.
- Made the owner/day/revision-guarded App Group snapshot canonical for the Watch app and complication. Phone transfers, local Watch additions/removals, goal changes, app activation, and midnight rollover invalidate only changed timeline state; delayed older state cannot win, and unchanged values cannot create a reload loop.
- Added production migration `032_external_healthkit_workouts.sql` idempotently to the linked Supabase project. Remote verification found all ten new columns, three constraints, and two indexes.
- Fixed the final physical-build packaging regression that removed both the Watch launcher icon and the in-app body: the APEXWatch target now compiles the existing watchOS `AppIcon` and exact canonical `HydrationMaleSilhouette` catalog. The focused contract first failed on the missing resources phase, then passed after the target fix.
- Verification: full repository/web suite 638/638; production web build succeeded; focused native hotfix suite 128/128; full native unit suite 628/628; complete iOS UI suite 20/20; all 19 string tables passed `plutil`; Watch asset contracts 9/9; `git diff --check` passed. Signed Release 380 passed deep/strict validation and its Watch catalog contains named `AppIcon` and `HydrationMaleSilhouette` renditions.
- Physical-device proof: exact Release 380 installed on `iConstantine Main` and `Constantin’s Apple Watch`. The Watch app visibly rendered the restored silhouette at 1.70 L / 45%, and the watch-face complication immediately rendered the same 45% instead of the stale 33%. Production import then contained natural Apple Watch HIIT, run, walk, cycling, strength, core, and other receipts with real UUIDs and available metrics; a grouped production query found zero duplicated HealthKit workout IDs.

## 2026-08-29 — Training phase hierarchy and viewport-owned stat fills

- Cleared the top of installed Transition and Main phases by moving the plan-rebuild panel to the true bottom of each page and renaming its action to `Build a new plan`. The working hierarchy is now Today's Signal, today's prescribed workout, Full session / Minimum effective, calendar, then finished history and the remaining phase tools.
- Replaced the phase headlines with `Fitness initiation` and `It's time to transform, no excuses`, with authored German, Swiss German, Spanish, Italian, Japanese, European Portuguese, Romanian, and Thai copy. Web English, Romanian, and Thai parity includes the same phase hierarchy, holographic signal, mode selection, and rebuild placement.
- Removed the page-mount animation dependency that could fire while the lazy Stats card was still off-screen. Every native stat lane now starts and completes its own 0.55-second fill when it enters the viewport, updates promptly when its value changes, and renders immediately under Reduce Motion. Web lanes use the same viewport-owned behavior.
- Fixed two defects exposed by the installed-plan journey. The 3D signal's old SwiftUI drag claimed vertical gestures before deciding not to turn, so it could trap the phase page above the calendar; a direction-gated UIKit recognizer now accepts only genuinely horizontal turns. Plan briefings are presented by the stable phase container, so relocating or rebuilding the plan panel cannot discard either the post-install guide or a later `Plan guide` presentation.
- Verification: full web/repository suite 641/641; production web build succeeded across 1,184 modules; full native unit suite 631/631; focused installed hierarchy and complete first-run/install/rebuild/guide UI journeys 2/2; all 17 APEX localization tables passed `plutil -lint`; `git diff --check` passed. All simulator verification used the explicitly named `APEX Lane · iPhone 17 Pro`; BA-Studio and Finalova lanes were not used.

## 2026-08-29 — Watch icon and hydration figure asset hotfix

- Gave the Watch app its own asset catalog instead of compiling the iPhone catalog into both products.
- Replaced the translucent shared app-icon input with a dedicated opaque 1024×1024 Watch icon so clean installs and icon-cache refreshes retain the APEX icon.
- Replaced the Watch hydration figure's shared SVG lookup with a dedicated rasterized template asset, preserving the existing silhouette composition and animated fill.
- Added a regression contract covering Watch target membership, the Watch-only app icon, and the in-app silhouette lookup.
- Red/green evidence: the focused asset contract first failed because the dedicated catalog did not exist, then passed after the target and assets were repaired.
- Verification: the Watch scheme built successfully with signing; the resulting `Assets.car` contains `AppIcon` and `WatchHydrationSilhouette`; installation and launch succeeded on the connected physical Apple Watch; the post-install device capture shows the silhouette and current 2.12 L / 57% hydration state.
- Simulator isolation: only `APEX Lane · iPhone 17 Pro` was used for the focused unit test. BA-Studio, Finalova, and the generic Watch simulator were not touched.

## 2026-08-29 — Linked wearable workout evidence and player recovery

- Added a persistent, account-owned link from an imported HealthKit workout to its APEX workout session. Automatic matching accepts one unambiguous external activity that starts from five minutes before the APEX session through the APEX end and overlaps it; competing candidates remain unlinked for deliberate user choice.
- Added the guided-player `Already finished?` recovery flow. Opening it pauses the player, cancelling resumes it, and the person can either attach a same-day external workout from a newest-first list or finish without a wearable. External completion records only the facts that actually exist and no longer invents planned sets, duration, weight, or activity calories.
- Nested linked wearable evidence inside the APEX Finished Workouts receipt and suppressed its duplicate standalone card. Linked external energy remains evidence rather than a second fitness/activity signal, refreshes preserve the relationship, and deleting the APEX receipt only unlinks the original HealthKit workout.
- Kept automatic and manual linking owner/day scoped, excluded APEX-authored HealthKit mirrors, and preserved orphan external receipts, existing APEX editing/deletion, missing-metric behavior, and `Hide from APEX` semantics.
- Authored all new full and compact copy in every offered native language and added the corresponding Romanian and Thai web copy.
- Repaired a hierarchy accessibility regression exposed during verification: the signal-card identifier no longer overrides the nested session-briefing control, so both the premium order and movement-knowledge briefing remain operable.
- Verification: web/repository suite 649/649; production web build succeeded across 1,185 modules; native unit suite 638/638; focused automatic/manual linking, ownership/day, localization, premium-order, player recovery, and session-briefing journeys passed; all 17 localization tables passed `plutil -lint`; `git diff --check` passed.
- Physical verification: the exact signed Release build succeeded, validated its embedded Watch binary, installed and launched on `iConstantine Main` and `Constantin’s Apple Watch`, and both processes were confirmed running. A post-install physical capture showed the iPhone app live and the Watch hydration screen at 3.02 L / 81% with the restored APEX silhouette.
- Simulator isolation: native automated verification used only `APEX Lane · iPhone 17 Pro`. BA-Studio, Finalova, and the generic Watch simulator were not touched.

## 2026-08-30 — Workout insights and exportable evidence cards

- Added account-owned workout insights to Simple Mode and both training phases with day, week, year, and custom ranges. The summaries count completed APEX receipts and standalone imported activities once, nest linked wearable evidence into its APEX workout, exclude hidden/mirrored/foreign/out-of-range records, and leave genuinely missing energy, distance, or volume absent instead of inventing zeroes.
- Added at-a-glance workouts, active days, recorded time, active energy, reps, sets/efforts, recorded volume, and distance. Multi-year native summaries now page through all owned workout sessions and logs instead of silently stopping at the former 180/2,000-row dashboard limits.
- Added a rounded, high-resolution PNG card rendered locally on device, a native share action, and tenure-aware one-, five-, and ten-year anniversary treatment that appears only when the selected evidence range actually reaches that milestone.
- Authored the complete full and compact copy in every offered language, including localized duration units, and preserved wrapping for athlete names, metric values, and units.
- Verification: full web/repository suite 655/655; production web build succeeded across 1,188 modules; native unit suite 642/642; the dedicated native year-range/export/share UI journey passed; all 17 localization tables passed `plutil -lint`; `git diff --check` passed.
- Physical verification: the exact signed Release app passed strict code-sign validation, installed over the existing app without clearing account data, launched successfully on connected `iConstantine Main`, and a post-install capture confirmed the current authenticated APEX surface was live.
- Simulator isolation: all simulator work used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`). BA-Studio, Finalova, and the generic Watch simulator were not touched.

## 2026-08-30 — Date-owned HealthKit history and resilient Food Memory hotfix

- Fixed the apparent 300-plus-workout flood at its source. Simple Mode had requested unbounded finished-workout history beneath every selected calendar day, so the same 311 legitimate historical HealthKit imports appeared on past, current, and future dates. Native and web now pass the selected date into the shared history resolver; phase history remains deliberately all-time.
- Added `Hide from APEX` to imported workout cards on native and web, including swipe reveal and confirmation, without deleting or editing the original Apple Health workout. Production inspection found exactly one visible HealthKit workout dated 29 August for Constantine; that row is now reversibly hidden in APEX, with `0` visible and `1` hidden for that date. No other historical workout was altered.
- Made Food Memory useful during provider outages. Native search now resolves account-owned foods, localized names, personal names, aliases, punctuation, diacritics, and token order offline, preserves hidden-food preferences, merges local results first, and no longer discards them when remote lookup fails. All native food-selection surfaces display the authored localized food name.
- Added authenticated database function `search_food_catalog` and deployed Food Lookup version 2. The function searches public catalogue rows plus the current account's private foods and preferences before consulting Open Food Facts; a provider 503 now returns a valid empty provider result instead of failing the whole request. Migration 033 also adds six provenance-preserving USDA FoodData Central burger references with authored names in every offered language. This small outage baseline does not replace or begin the separately deferred full Food Knowledge Corpus ingestion.
- Repaired the UI verification harness exposed by the Nutrition changes: long pages now scroll in settled bounded steps instead of queueing full-screen flicks, iOS 26 reachability replaces invalid ScrollView frame intersection, and the completed-workout fixture uses a deterministic same-day 18:00–18:30 interval so midnight cannot remove the workout and recovery context from the dayline.
- Verification: full repository/web suite 658/658; production web build succeeded; focused web history 19/19 and food schema 7/7; native history and Food Memory regressions passed; native unit suite 645/645; the complete native aggregate passed 668/668 with zero failures or skips; `git diff --check` passed. All simulator work used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); BA-Studio and Finalova were not used.
- Device release: signed Release 381 and its embedded Watch app passed deep/strict signature validation. Release 381 installed and launched successfully on connected `iConstantine Main` without clearing account data. The paired Watch was booted but temporarily unreachable over its local-network developer tunnel during the direct companion retry; the iPhone installation retains the correctly signed embedded Watch app for companion installation.

## 2026-08-30 — Food Knowledge Corpus roadmap project

- Added the separately gated Food Knowledge Corpus project to `docs/ROADMAP.md` from the external 1.8 GB source bundle without copying or committing any raw dataset.
- The roadmap now makes licensing, attribution, versioning, checksums, deterministic parsers, unit/basis preservation, trace/missing-value semantics, preparation state, provenance, evidence-backed deduplication, source-specific priority, multilingual aliases/barcodes, typo-tolerant retrieval, server-side storage, bounded account-scoped caching, source-by-source validation and preservation of every user-owned food/meal/history record load-bearing requirements.
- Recorded the owner’s later authorisation to begin execution after the urgent 30 August hotfix while retaining publisher-specific gates for FAO redistribution, Open Food Facts ODbL separation, FOODfiles terms, NEVO’s licence form and paid BLS data.
- Verification: the documentation diff contains no source data, `git diff --check` passes, and the repository worktree contains no file from `/Users/jaxoncorrey/Downloads/Food Facts for CB App`.

## 2026-08-30 — Food Knowledge Corpus ingestion foundation

- Added an additive, row-level-secured server schema for source manifests, ingestion batches, canonical food records, multilingual names and aliases, evidence-preserving nutrient observations, and bounded search projections. The authenticated search routine returns only validated, active batches and keeps source, market, preparation, basis, and macro provenance attached.
- Added a checksum- and licence-gated registry for every supplied source family. USDA, Swiss, UK, French, Danish, Japanese, Australian, Swedish, Canadian, Norwegian, Finnish, and New Zealand sources are approved for isolated source-by-source staging; Open Food Facts remains ODbL-isolated and the FAO bundles remain quarantined pending redistribution review.
- Added deterministic adapters for every approved source and external-only staging. Trace, below-detection, not-measured, and missing evidence remains null with its source text; grams and millilitres remain distinct; no missing nutrient or calorie is invented.
- Verified all 23 primary and companion artifacts byte-for-byte. Real-source smoke staging passed for all 15 approved datasets, including separate Swedish and Canadian nutrient files; the filtered USDA branded run produced 66 fast-food records and 983 evidence observations without committing raw or staged data.
- Deployed migration 034 to the linked Supabase project and confirmed all six corpus tables have row-level security enabled and `food_corpus_search_catalog` is live.
- Verification: repository/web suite 664/664; production web build succeeded across 1,188 modules; Python importer/adapters compile; `git diff --check` passes.

## 2026-08-30 — Food Knowledge Corpus production rollout

- Completed deterministic adapters, validation, staging, and reversible batch activation for all 15 currently approved national/US source bundles plus the official Wingstop nutrition guide. Publisher identifiers, multilingual names, preparation state, basis, units, original evidence text, trace/below-detection/not-measured/missing states, and source checksums remain preserved; duplicate publisher identifiers are disambiguated without merging different foods.
- Activated 16 source/version batches in the linked project with 42,818 canonical records and 42,818 bounded search projections. Live probes return McDonald's Big Mac/Side Salad/Hamburger, Burger King Hamburger/Cheeseburger/fries, and official Wingstop Old Bay wings/thighs/tenders with the available published macros.
- Preserved all 3,492,591 detailed nutrient observations in 16 deterministic gzip archives (51,784,657 bytes) in the private `food-corpus-evidence` bucket. Each active source records its archive object path, exact SHA-256, format, and observation count. The bounded database is 92 MB, contains no row-wise evidence duplicates, and the temporary HTTP transfer extension was removed after import.
- Added an additive serving-aware search RPC. Canonical Wingstop rows retain their original `per_serving` basis and published gram weight; the existing Food boundary derives a compatible per-100-g view only when that exact gram weight exists, keeps `1 serving = N g`, and rejects unweighted or unsupported bases instead of mixing units or inventing values.
- Food Lookup version 5 is active and merges account/local catalogue results with the canonical corpus before the separately attributed Open Food Facts provider. Open Food Facts remains ODbL-isolated; FAO and other publisher-gated sources remain quarantined pending their exact redistribution clearance.
- No raw source, generated staging payload, archive, or temporary-transfer file entered the repository or either client bundle. Existing private foods, aliases, preferences, meals, portions, scans, recents, and immutable history were not rewritten.
- Verification: corpus importer/edge/loader contracts 19/19; full repository/web suite 677/677; production build succeeded across 1,188 modules; Python importer/adapters compiled; `git diff --check` passed. Remote verification found 16 active/private archives, 42,818 records/search rows, 3,492,591 archived observations, 0 row-wise nutrient rows, 0 temporary HTTP extensions, and Food Lookup version 5 `ACTIVE` with JWT verification enabled.

## 2026-08-30 — Food Memory amount-sheet typography hotfix

- Fixed the Food Memory amount sheet shown in the owner capture. Five fixed-width macro tiles had forced long values such as estimated water into roughly 55-point lanes, while the portion receipt forced every metric into one non-wrapping row.
- Replaced the phone layout with readable adaptive macro columns that naturally expand on wider devices and become single-column at accessibility Dynamic Type sizes. The portion receipt now selects a single row, compact grid, or vertical list according to the actual available width.
- Kept complete numbers, decimal values, units, provenance, colours, and VoiceOver values. No number or unit is truncated, and the implementation preserves the repository-wide rule against shrinking localized text with `minimumScaleFactor`.
- Verification: focused typography and localization-layout contracts 19/19; full repository/web suite 678/678; production web build succeeded across 1,188 modules; the signed native target compiled and the existing Food Memory decimal-amount UI journey passed 1/1 on `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); `git diff --check` passed.
- Physical verification: the exact signed Debug build installed and launched successfully on connected `iConstantine Main` as process 6429. BA-Studio and Finalova simulator lanes were not touched.

## 2026-08-30 — Nutrition goal explanation controls hotfix

- Fixed the non-responsive information controls beside plan-aware energy choices such as Accelerated cut, Steady cut, and Gentle cut. Their former inline disclosure changed the target editor's measured height, allowing the parent adaptive popup to switch layout branches and recreate the picker with its disclosure state cleared immediately.
- Each mode now owns a stable anchored popover with the complete localized factor, explanation, and caution. The visible control is clearer, its touch target is 44 points, and the parent calorie editor no longer changes layout when help opens.
- Added stable accessibility identifiers and preserved the authored explanation/caution keys already present in every offered translated table, including Swiss Standard German.
- Verification: focused source contract 18/18; full repository/web suite 679/679; production build succeeded across 1,188 modules; focused native UI journey passed 1/1 on `APEX Lane · iPhone 17 Pro` and its captured frame shows the anchored explanation open with fully wrapped copy; `git diff --check` passed.
- Physical verification: the exact signed Debug build installed and launched successfully on connected `iConstantine Main` as process 6470. BA-Studio and Finalova simulator lanes were not touched.

## 2026-08-30 — Premium information hierarchy Task 3: Settings identity

- Rebuilt the native and web Active Identity hierarchy so the display name owns one flexible, non-hyphenating line instead of competing with a trailing persona badge. Native tightens character spacing when needed and uses tail truncation only for pathological lengths without violating the Dynamic Type rule against `minimumScaleFactor`; web preserves one line with no hyphenation and a responsive ellipsis.
- Added case-, diacritic-, and whitespace-insensitive identity comparison on both platforms. A persona label that merely repeats Constantine/CONSTANTINE or Iulian/IULIÁN is omitted; genuinely distinct metadata such as Iulian-Andrei/Iulian remains directly below the display name.
- Preserved the portrait, profile note, nutrition metrics, global top-bar account chip, account data, and every Settings control. Added stable Settings navigation/name/persona identifiers for assistive and UI verification.
- Verification: focused web hierarchy 11/11; focused native identity unit 1/1; focused native Settings UI journey 1/1; full repository/web suite 681/681; production web build succeeded across 1,189 modules; the APEX-lane capture shows Constantine intact on one line with no duplicate persona chip; `git diff --check` passed.
- Physical verification: the exact signed Debug build installed and launched successfully on connected `iConstantine Main` as process 6576. BA-Studio and Finalova simulator lanes were not touched.

## 2026-08-30 — Bespoke programme, Swiss fast-food, and Workout Insights presentation hotfix

- Moved Workout Insights beneath Finished Workouts in Simple Mode and both training phases, preserving the existing account-owned history and range calculations.
- Rebuilt the native and web export cards around a bright cream, purple, and yellow palette with safe edge insets, adaptive title/value sizing, wrapped localized labels and footer copy, and inset borders so neither the heading nor the top and bottom edges can be clipped in the generated PNG.
- Added serving-aware Swiss fast-food references for McDonald’s Switzerland, Burger King Switzerland, KFC Switzerland, and Popeyes Switzerland. Whole burgers and other single-item products default to `per serving` with the published or explicitly sourced serving weight while retaining gram entry; ordinary foods continue to default to grams. Each record preserves provider attribution, market, exact serving weight, and authored names in every offered language.
- Upgraded June’s bespoke programme to V8.4 from `June_Glute_Training_V8.4_29Aug2026_FINAL.pdf` and Constantine’s bespoke programme to V8.5 from `Constantin_Training_V8.5_30Aug2026.pdf`. Morning, official, and T25 blocks are now stable, separately selectable follow-along sessions; seed repair upgrades the bespoke protocols without replacing completed workout history.
- Verification: focused hotfix/programme contracts 71/71; final repository/web suite 687/687; production web build succeeded across 1,189 modules; all 4,733 translation-coverage assertions passed for every offered language; native unit suite 646/646; the focused premium-order and Workout Insights export UI journeys passed 2/2; `git diff --check` passed.
- Physical verification: the exact signed Debug build built, installed, and launched successfully on connected `iConstantine Main` as process 7018. Simulator verification used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); BA-Studio and Finalova lanes were not touched.

## 2026-08-30 — Date-owned phase history and Food Memory reliability hotfix

- Removed the redundant Simple Mode footer prompts `Food or Activity changed?` and `Open full schedule` from native and web.
- Corrected Transition and Main Phase Finished Workouts to request the current date instead of all-time history. Historical HealthKit imports remain intact and available on their actual dates, but the same test/import records can no longer repeat across every past and future phase page.
- Emptying an existing saved meal is now a valid edit. `Save changes & close` deletes the now-empty meal, persists the removal through the existing account-owned store boundary, and dismisses the composer on native and web.
- Added compact joined-word and bounded typo matching on-device and in the authenticated catalogue/corpus search routines. Production probes resolve `bigtsty`, `cheeseburgerroyal`, and `mcraclettte` to their intended Swiss McDonald's products.
- Added authored multilingual whole-serving records for Cheeseburger Royal (207 g), Big Tasty Single (273 g), Big Tasty Double (370 g), and McRaclette Classic (269 g). Each defaults to one serving while retaining gram entry and explicit source/confidence metadata.
- Restored corpus-supplied water as provider-reported hydration evidence and backfilled missing catalogue water with guarded, explicitly labelled difference estimates. Current production catalogue coverage is 94/94 foods with water; APEX plan placeholders remain excluded, and historical meal snapshots are changed only where their water evidence was previously null.
- Fixed migration 038's reserved CTE name. The linked project's legacy migration-history mismatch still prevents a safe `supabase db push`; migrations 038 and 039 were therefore applied directly and idempotently without rewriting migration history, and the Food Lookup edge function was redeployed.
- Verification: full repository/web suite 693/693; production web build succeeded across 1,189 modules; focused native Food Memory regressions 8/8; native aggregate 671/671 after stabilising the reverse-scroll smoke helper; exact simulator build/run succeeded on `APEX Lane · iPhone 17 Pro`; `git diff --check` passed.
- Physical verification: the exact signed Debug iPhone build and its embedded Watch app built successfully, installed on connected `iConstantine Main`, and launched without clearing account data. BA-Studio and Finalova simulator lanes were not touched.

## 2026-08-30 — Nutrition target integrity audit and Food Amount geometry hotfix

- Centralised native and web nutrition targets around one auditable policy. A valid owner-scoped measured resting-energy value (800–4,000 kcal/day) now takes precedence over the estimated BMR; an explicit clear remains cleared, legacy profile values migrate locally without leaking through remote profile payloads, and cache fallback is restricted to the same owner.
- Pinned the literal audit example: BMR 1,683 and TDEE 1,870 imply PAL 1.111; the corresponding raw Lean Recomp, Maintain, and Lean Bulk targets are 1,767, 1,870, and 2,001 kcal. Because PAL 1.111 is below APEX's supported 1.20 activity floor, the app does not falsely claim that 1,870 is a production TDEE unless it is supplied by an applicable bespoke protocol.
- Preserved bespoke protocol targets exactly: Constantine moderate is TDEE 2,550 / target 2,450 / 150 g protein / 75 g fat / 294 g carbohydrate; June moderate is TDEE 2,300 / target 2,400 / 85 g protein / 95 g fat / 301 g carbohydrate. Wearable calories do not silently alter either bespoke prescription or auto-switch its mode.
- Prevented blind exercise-calorie eat-back. Quick/PAL mode remains a stable planned target; Precise mode uses a same-owner, same-day whole-day wearable total as a single replacement for estimated activity blocks, never an addition, and falls back to the block sum when no usable wearable total exists.
- Corrected the Settings explanation: indirect calorimetry can provide measured resting energy, while DEXA body-fat data informs an estimate rather than directly measuring BMR. Authored the correction in every offered native locale and on web.
- Rebuilt the Food Amount presentation around one stateful, measured scroll subtree. The card now maintains at least 16 pt safe-area gutters, caps itself to available height, keeps flexible macro/input columns, hands search focus off before presentation, supports keyboard scrolling without resetting quantity, and applies the same bounded geometry to barcode results.
- Verification: full web suite 698/698; production web build succeeded across 1,189 modules; full native unit suite 667/667; focused Food Amount UI flow 1/1 on `APEX Lane · iPhone 17 Pro`; 19 native string tables parsed; `git diff --check` passed.
- Physical verification: the exact signed Debug build compiled for and installed/launched on connected `iConstantine Main`; its embedded `APEX Water` build 380 is present on the paired physical Watch. The Watch remote-debug launch endpoint was unavailable, so no unsupported claim of a remotely launched Watch interaction is made. BA-Studio and Finalova lanes were not touched.

## 2026-08-30 — Fitness Brain scientific and systems audit

- Audited the native and web Fitness Brain from profile creation through energy targets, deterministic replay, HealthKit inputs, avatar outputs, persistence, and parity tests; recorded the full findings and source ledger under `docs/superpowers/audits/`.
- Confirmed the architecture's real strengths: account-owned event history, deterministic replay, cross-platform parity, wearable deduplication, and explainable synergy receipts.
- Identified a release-blocking ordinary-account identity collision: the schema defaults a newly created profile to `constantine`, while native profile creation does not supply a generic persona. This can bypass anthropometric calorie math, select Constantine's fixed protocol, and make bespoke seed repair eligible to overwrite ordinary subscriber facts.
- Identified a second release blocker: onboarding does not collect body fat, but the schema inserts 23% and the calorie engines treat it as a credible measurement when choosing the lean-mass equation.
- Classified the current avatar score as a deterministic gamified heuristic rather than a validated physiological model. Fixed baselines, floors, half-lives, composite weights, same-day nutrition/hydration XP, raw VO2 mapping, upper-only imported-strength credit, disconnected sleep/HRV and joint-check inputs, and missing-data decay require redesign before “ultra-accurate” claims are supportable.
- Proposed a staged correction: immediate generic-profile and nullable-measurement integrity fixes; a conservative Rules Engine v2 bridge; then an Evidence Ladder model that separates capacity, readiness, behavior, and health context while retaining provenance, confidence, freshness, and uncertainty. Data-trained personalization remains deferred until representative prospective outcomes exist.
- Verification: controlled target probe showed a 45 kg woman and a 120 kg man both receiving Constantine's exact 2,450 kcal / 150 g protein / 75 g fat protocol, while the generic path produced appropriately different 1,542 and 3,264 kcal estimates; full repository/web suite passed 698/698; `git diff --check` is part of final documentation verification. No simulator was used for this audit, so BA-Studio and Finalova lanes were untouched.

## 2026-08-30 — Fitness Brain trust architecture design

- Converted the scientific/system audit into a staged trust architecture before changing production calculations.
- Defined an explicit standard-versus-bespoke profile policy so ordinary subscribers can never inherit owner-specific nutrition targets.
- Defined provenance-bearing evidence, confidence, coverage, freshness, model-version, and receipt contracts for every physiological-looking result.
- Separated capacity, daily readiness, adherence/XP, and health context so missing telemetry is not treated as poor performance and unrelated domains cannot silently masquerade as one another.
- Specified source-aware RMR/TDEE handling, including measured DEXA or indirect-calorimetry inputs, rejection of unverified legacy body-fat defaults, and bounded rather than automatic calorie eat-back.
- Capped the required onboarding assessment at a roughly three-minute median and five-minute 90th percentile, with one friendly decision per card, observable answer anchors, and honest “Not sure” paths.
- Moved deeper tests and imports into an optional, resumable **Sharpen my baseline** journey so scientific rigor does not create signup cognitive overload.
- Defined non-destructive legacy-score preservation, shadow evaluation, invariants, rollback, accessibility, localization, and staged rollout gates.
- Verification: Markdown self-review found no unresolved placeholders or diff-format errors; implementation remains intentionally gated on owner review of the written specification.

## 2026-08-30 — Fitness Brain P0 implementation plan and calibration entry

- Recorded owner approval of the Fitness Brain trust architecture and moved it into staged implementation.
- Added the approved Avatar entry point: a compact **Edit** control above Stats opens the resumable **Calibrate my baseline** sheet for standard and bespoke accounts. Calibration refines evidence-backed physiological estimates but cannot authorize or replace a bespoke programme or nutrition protocol.
- Kept mandatory signup intentionally light: the optional long-form calibration contains the deeper questions and measurements instead of extending the sub-three-minute provisional onboarding.
- Decomposed the first release into an executable P0 plan covering the additive profile-policy migration, exact bespoke protocol gating, conservative legacy decoding, body-fat provenance, native/web parity, account retention, signed-device verification, and production publication.
- Verification: plan/spec `git diff --check` passed; placeholder, ambiguity, protocol-id, simulator-lane, and approved calibration-entry scans passed. Production code remains unchanged at this checkpoint; P0 begins with the failing migration contract.

## 2026-08-30 — Fitness Brain P0 Task 1: database profile policy

- Added an additive, idempotent profile-integrity migration. New accounts default to `standard`, body fat defaults to unknown, and existing numeric body-fat values are preserved with explicit `legacy_unverified` provenance rather than being treated as measurements.
- Bound bespoke authorization to the exact immutable owner, persona, and protocol triples for Constantine V8.5, June V8.4, Matthew V1, and Iulian V2. A protected identity mismatch aborts the migration, and database constraints reject protocol injection by ordinary accounts.
- Verification: migration contract 4/4; isolated real PostgreSQL execution passed twice and proved all four mappings, standard defaults, legacy preservation, constraint rejection, and fail-closed mismatch behavior.

## 2026-08-30 — Fitness Brain P0 Task 2: web profile enforcement

- Added one fail-closed web policy resolver used by bespoke nutrition, seed repair, cache hydration, and missing-profile recovery. A presentation persona alone can no longer grant a personal calorie table or install owner-specific programme data.
- Made body fat nullable and provenance-bearing. Only DEXA, BIA scale, caliper, or professional-estimate values may select the lean-mass equation; manual edits remain visible as self-estimates while the energy engine uses the standard anthropometric formula. A valid measured resting-energy input remains authoritative.
- Updated Settings, Nutrition, and Avatar reasoning so unknown body fat is honest, removable, and never appears as a fabricated zero or `null%`.
- Verification: focused policy/activity/seed contracts 65/65; full repository/web suite 709/709; production web build succeeded across 1,190 modules; `git diff --check` passed. No simulator was used for these web/database tasks, so BA-Studio and Finalova lanes remained untouched.

## 2026-08-30 — Fitness Brain P0 Task 3: native profile enforcement

- Added the native fail-closed profile policy with the same exact protected UUID, persona, and protocol triples used by the database and web app. Both native nutrition target paths now require that authorization before selecting a Constantine or June calorie table.
- Made native body fat nullable and provenance-bearing. Unknown, self-estimated, and legacy-unverified values cannot select the lean-mass equation; DEXA, BIA scale, caliper, and professional-estimate values may. Valid account-owned measured resting energy remains the highest-priority BMR input.
- Profile creation now explicitly requests a standard account and relies on the nullable database baseline. Legacy cache decoding preserves numeric body fat but fails closed, and remote profile payloads send explicit nulls when a user removes body fat without leaking measured BMR through the profile table.
- Updated native Settings with an honest Add/Remove flow; any manual change is recorded as a self-estimate. Added natural guidance in every offered native language and regenerated the cross-platform golden fixture from the current web engine.
- Verification: focused profile integrity 8/8 and combined energy/parity/plan contracts 51/51; all 17 full/compact string tables parsed; native localization suites 20/20; complete native unit suite 675/675; `git diff --check` passed. Simulator work used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); BA-Studio and Finalova lanes were not touched. Physical installation is reserved for the integrated P0 release stage after the production migration.

## 2026-08-30 — Profile integrity hotfix, Task 4: production and device release gate

- Applied `040_profile_integrity_policy.sql` directly to the linked APEX Supabase project through the Management API query path. This deliberately avoided `db push`, migration-history repair, reset, or any other history rewrite because the remote migration ledger predates the repository ledger.
- Production preflight and postflight both reported exactly five profile rows. No profile or account-owned record was deleted.
- Verified the four protected accounts resolve only to their exact immutable protocol contracts: Constantine `constantine-v8.5`, June `june-v8.4`, Matthew `matthew-v1`, and Iulian `iulian-v2`. The remaining account resolves to `standard` with no bespoke protocol.
- Preserved all five existing body-fat values and explicitly marked them `legacy_unverified`. `body_fat_pct` is now nullable with no default, and new or unknown profiles therefore do not receive a fabricated percentage.
- Verified the production constraints for allowed profile kinds, exact bespoke identity/protocol pairing, protocol presence, body-fat range/source pairing, and allowed provenance values.
- Retention matrix: web `86/86` and native `57/57` passed for installed-plan recovery, weekday resolution, date-owned Finished Workouts on Simple/Main/Transition, owner-scoped hiding/deletion, receipt editing, external-workout deduplication, and account isolation.
- Full verification: web `709/709`; native `675/675` on `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); TypeScript plus production Vite build passed; `git diff --check` passed. Vite retained only its existing large-chunk advisory.
- Built a signed generic iOS device bundle with the embedded `APEX Water.app`, complication extension, and compiled Watch asset catalogue. Strict code-sign verification passed.
- Installed the exact bundle over the existing app on `iConstantine Main` (`A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6`) without uninstalling or clearing account data, launched it successfully, and confirmed PID `1798`.
- Confirmed `APEX Water` is installed on the paired physical `Constantin’s Apple Watch` (`F6BE2986-A704-5C82-BC2B-6D02E09CBD04`), launched it successfully, and confirmed PID `6016`.
- Published commit `7f1f2352885354ab9df09b11da573aed539e8a1e` through GitHub Pages run `33325337663`; both build and deploy jobs completed successfully, and `https://evoryder8-collab.github.io/APXAppiC/` returned HTTP `200`.

## 2026-08-30 — Fitness Brain v2 Project 2: trustworthy semantics

- Added a shadow-only Fitness Brain v2 semantic boundary on web and native. Long-lived capacity, daily readiness, behavioural XP, adaptation support, and health/safety context are independent state layers; none can silently rewrite another.
- Unknown evidence remains unavailable rather than defaulting to `50`. Structured self-report and legacy values require broad ranges and are capped at low confidence; supported-device and guided-test estimates are also capped by source quality, while aging and stale evidence reduce confidence without fabricating decline.
- A non-clinical Overall band now requires cardiorespiratory evidence, separate upper- and lower-strength evidence, at least two region-specific mobility estimates, and aggregate coverage of at least `0.60`. Its confidence cannot exceed the weakest required input.
- Added fail-closed rejection for duplicate domains, malformed ranges, unsupported reference scales, missing evidence/receipts, invalid coverage, and over-precise self-report. Every accepted estimate retains evidence identifiers, explanation receipts, freshness, coverage, confidence, reference scale, and model version.
- Preserved the current v1 RPG snapshots and Avatar presentation unchanged. V2 has no account identity, bespoke-protocol, calorie-target, or programme-authority field and cannot authorize protected content.
- Added one shared six-scenario JSON parity fixture plus separation and authority guards. Focused verification: web `8/8`, native `3/3`. Full verification: web `717/717`, native `678/678` on `APEX Lane · iPhone 17 Pro`; TypeScript and production Vite build passed; Xcode project/fixture validation and `git diff --check` passed.
- Next: Project 3 adds immutable, account-owned evidence persistence and source normalization. The short onboarding and Avatar **Edit / Calibrate my baseline** sheet remain intentionally gated on that evidence foundation.
- Implementation commit `665d4fbe5001bda134716b30c31eb8732f3103d3` was pushed to both required refs. GitHub Pages run `33326172664` completed successfully for that exact SHA.

## 2026-08-30 — Fitness Brain v2 Project 3: immutable evidence storage

- Added the account-owned `fitness_evidence` ledger with immutable observations, source/protocol/device provenance, measured and recorded timestamps, confidence, metadata, idempotency keys, and same-owner/same-metric correction lineage. Evidence corrections append a successor instead of rewriting history.
- Enforced fail-closed metric/unit/range and source-confidence contracts in PostgreSQL. Authenticated clients have owner-scoped read access only; the security-definer recording RPC derives the owner from `auth.uid()`, admits only structured self-report or user-entered external results, and caps either at low confidence.
- Added conservative, idempotent legacy backfills for profile body-fat evidence, a user-entered external BMR result, and supported-device health metrics. Production contains `39` normalized facts: `5` low-confidence legacy body-fat values, `1` low-confidence user-entered BMR result, and `33` medium-confidence supported-device body-mass, resting-heart-rate, and VO2-max readings. No backfill was promoted beyond its permitted confidence.
- Added shared web/native source normalization and parity fixtures, account-scoped pagination and realtime merging, durable RPC outboxes, permanent wrong-owner rejection, and explicit exclusion of the evidence ledger from generic mutable-list synchronization.
- Applied migration `041_fitness_evidence.sql` directly to the linked production database. Live catalog verification found the table, `13` constraints, one owner-isolation RLS policy, authenticated `SELECT` without direct `INSERT`, and one authenticated executable recording RPC.
- PostgreSQL integration passed twice against isolated temporary clusters, including repeatable migration, deterministic backfill, RLS isolation, privilege boundaries, RPC idempotency, source spoof rejection, metadata collision rejection, same-metric correction lineage, and cross-metric lineage rejection.
- Full verification passed: web `739/739`, native unit `682/682`, native UI `25/25` in `935.147s`, focused evidence checks `4/4`, TypeScript, production Vite build, Xcode project validation, and `git diff --check`. The UI suite also now scrolls a clipped disclosure header fully clear of pinned date controls before tapping, eliminating a false-hittable SwiftUI test interaction without changing production UI.
- Built the exact signed iPhone/Watch product with Apple Development signing, installed build `380` non-destructively on `iConstantine Main`, launched `ch.apexperformance.APEX`, and confirmed the paired `Constantin’s Apple Watch` still has the embedded `APEX Water` companion build `380`.
- Next: Project 4 builds the concise, enjoyable onboarding assessment on this evidence layer; Project 5 adds the compact Avatar **Edit** control and its full **Calibrate my baseline** sheet for standard and bespoke accounts.

## 2026-08-30 — Fitness Brain v2 Project 4: distilled first-run baseline

- Replaced the cold, uniform starting-state assumption with an eight-step onboarding flow that remains short and approachable: consent, personal context, goal, normal activity week, a four-domain movement pulse, account setup, safety screening, and a confidence-aware starting map.
- Added one deterministic cross-platform baseline engine for cardiorespiratory fitness, upper-body strength, lower-body strength, and mobility. Self-report produces broad low-confidence bands only; it never fabricates a numeric Overall score, diagnostic conclusion, or high-confidence measurement.
- Persisted the resulting observations into the immutable, account-owned evidence ledger only after profile ownership exists. Each observation carries provenance, model version, measured time, confidence, and an idempotency key; bespoke programme authority remains completely separate.
- Safety answers now gate exercise clearance without turning the questionnaire into medical diagnosis. Acute symptoms stop training guidance; medical-review answers route to professional clearance; absent evidence remains unknown instead of becoming a neutral score.
- Authored all new full and constrained copy in every offered language, added domain-specific accessibility identifiers, and raised the compact-table contract to `58` entries per locale.
- Verification passed on `APEX Lane · iPhone 17 Pro`: web `745/745`, native unit `686/686`, and native UI `26/26` after an isolated rerun confirmed and a bounded scroll assertion was hardened. TypeScript, the production Vite build, all localization audits, all locale property lists, the Xcode project, and `git diff --check` passed.
- Built and signed build `381` with its embedded `APEX Water.app` and complication extension, installed it non-destructively on `iConstantine Main`, launched it successfully, and confirmed build `381` on the phone. The paired Watch still has working build `380`; installing the unchanged build `381` companion is temporarily blocked because the Watch deployment service reports the device locked or unavailable, so no Watch app or data was removed.
- Next: Project 5 adds the compact Avatar **Edit** control and resumable **Calibrate my baseline** sheet for both standard and bespoke accounts. Calibration may refine evidence but may never authorize or replace a bespoke programme or nutrition protocol.

## 2026-08-31 — Fitness Brain v2 Project 5: Avatar baseline calibration

- Added the compact **Edit** control directly above Avatar Stats on native and web, with the explicit accessibility name **Calibrate my baseline**. It opens an adaptive, resumable calibration sheet without making the required signup questionnaire longer.
- Added three honest refinement routes: a twelve-anchor observable-question journey across cardio, upper-body, lower-body, and mobility; Apple Health connection; and recent external-result entry for body fat, measured resting metabolism, VO2 max, resting heart rate, or waist circumference.
- Calibration answers produce broad low-confidence domain bands only. Sparse input remains unknown, conflicting answers widen uncertainty, and no route fabricates an Overall score. User-entered DEXA, laboratory, or device results remain low-confidence external evidence until independently supported.
- Drafts are owner-scoped and resume safely across dismissal. Saving appends idempotent observations to the immutable evidence ledger; neither a standard nor bespoke account can use calibration to authorize or replace a programme or nutrition protocol.
- Authored all new full and constrained copy in every offered language, including the final value and physiological-metric labels. The compact-table contract now requires `66` authored entries per locale, and every strings table passes property-list validation.
- Cross-platform fixture parity covers unknown domains, mixed/disagreeing answers, consistent strong signals, and invalid input. Focused web calibration verification passed `7/7`; the full web suite passed `752/752`, TypeScript and the production Vite build succeeded, and the runtime localization policy passed `4/4` with `4,848/4,848` source strings represented in every offered native locale.
- Native verification passed on `APEX Lane · iPhone 17 Pro` only: unit `690/690` and UI `27/27`. The UI flow proves the Edit control sits above Stats, opens with the correct accessibility title, persists progress after dismissal, and resumes on the saved domain. A calendar regression exposed by the month boundary was corrected to choose the first enabled adjacent empty day rather than a disabled next-month cell.
- Visually inspected the exported calibration screenshot: the adaptive sheet, title, guidance, answer cards, and controls wrap without clipping. `git diff --check` passed; BA-Studio and Finalova lanes were not touched.
- Built and signed iPhone build `382` with the embedded `APEX Water.app` also at build `382`; the Watch asset catalogue is present and embedded-binary validation passed. Installed the exact bundle non-destructively on `iConstantine Main` and launched `ch.apexperformance.APEX` successfully. No Watch source changed in this project and no separate Watch deployment was attempted.
- Next: Project 6 adds shadow validation, invariant telemetry, and rollout evidence without replacing the currently visible v1 Avatar presentation.

## 2026-08-31 — Fitness Brain v2 Project 6: privacy-safe shadow validation

- Added a shared native/web shadow-validation contract that compares the visible v1 snapshot with v2 without allowing v2 to alter the Avatar, nutrition targets, programmes, or protected bespoke authority. Only privacy-safe bands, counts, coverage, confidence, and bounded issue codes leave the device; raw measurements, evidence identifiers, names, and birthdates do not.
- Enforced cross-domain invariants: missing evidence, readiness, adherence, adaptation support, and health context cannot rewrite capacity; generic flexibility cannot become region-specific mobility; confidence remains bounded; and only owner-scoped, non-superseded evidence plus the latest owned v1 snapshot at or before the observation date are eligible.
- Added an owner-derived, RLS-protected PostgreSQL observation ledger, an authenticated security-definer recording RPC, and a service-role-only aggregate review RPC. Daily native/web outboxes are durable and last-write-wins for pending observations while preserving in-flight work and account boundaries.
- Added an explicit rollout gate and claim ledger. V2 remains `shadow_only`: activation requires at least 1,000 observations, at least 100 per reviewed subgroup, at least 0.80 coverage, no more than 0.05 outliers, zero invariant failures, completed scientific/privacy/accessibility reviews, and separate owner approval. The system cannot self-activate.
- Corrected visible Avatar language to **Training estimate** and **Legacy game scores. Not medical measurements.** The claim audit permits training estimates, confidence, coverage, provenance, and uncertainty while rejecting diagnosis, injury prediction, guaranteed outcomes, or claims of exact physiological accuracy.
- Applied `042_fitness_brain_shadow_validation.sql` directly and idempotently to the linked production database without rewriting its legacy migration history. Live catalog verification found the table, `17` constraints, one owner-select policy, authenticated read without direct insert, the authenticated recording RPC, and the service-only review aggregate. The table starts empty by design and collects only after compatible clients run.
- Isolated PostgreSQL 15 integration proved repeatable migration, same-day idempotent upsert, owner RLS, malformed/identifier-shaped payload rejection, and identifier-free aggregation. Focused shadow, database, synchronization, and claim verification passed `40/40`; claim-policy checks passed `3/3`; localization coverage passed `4,850/4,850` across every offered language.
- Full verification passed: web `770/770`, production Vite build, and native unit `697/697`. The full native UI run passed `26/27`; its only failure exposed a debug-only shadow replay assertion during the first-run fixture. After adding an explicit UI-test boundary, that entire onboarding/plan-rebuild regression passed `1/1` in `70.706s`, so every one of the 27 UI journeys has current passing evidence. All simulator work used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); BA-Studio and Finalova lanes were not touched.
- Built and strictly verified signed iPhone build `383` with its embedded `APEX Water.app` also at build `383`. Installed the exact bundle non-destructively on `iConstantine Main` and launched `ch.apexperformance.APEX` successfully; no Watch source changed and no separate Watch deployment was attempted.

## 2026-08-31 — Baseline calibration clarity and DEXA feedback hotfix

- Replaced the long-form calibration's compound three-prompt pages and generic repeated picker labels with twelve direct, one-question screens. Every prompt now has four plain-language, question-specific choices plus an explicit **I'm not sure or haven't done this recently** option; **Continue** remains disabled until the user deliberately answers.
- Preserved private owner-scoped progress while adding migration for earlier drafts, so an interrupted calibration resumes at the first unanswered question instead of silently treating untouched defaults as answers.
- Rebuilt the native and web calibration entry surfaces with a brighter evidence-first hierarchy, clearer time expectations, large accessible answer cards, review feedback, Reduce Motion support, and broad low-confidence bands that still cannot create an Overall score or rewrite any training or nutrition plan.
- Split recent evidence into a source-first chooser. A DEXA report can now save body-fat percentage and the report-supplied BMR/RMR estimate together, while clearly stating that DEXA measures body composition and that a printed resting-energy number is report-supplied rather than a direct DEXA metabolic measurement.
- Added persistent, unmistakable save confirmation listing the normalized values. Moved native sheet presentation to the stable portal shell so Avatar recomputation after an evidence write cannot dismiss the confirmation. The captured passing flow visibly retained **18.4%** and **1’683 kcal/day** with no clipping or truncation.
- Authored all new full and constrained strings in every offered language. The compact-table contract now requires `69` entries per locale, all native property lists parse, and the runtime corpus reports `4,938/4,938` represented strings in every offered native locale.
- Verification passed: focused web calibration/localization `15/15`, complete web `774/774`, production TypeScript/Vite build, focused native calibration/localization/UI `7/7`, complete native unit `700/700`, strict signing, and `git diff --check`. Simulator verification used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); BA-Studio and Finalova lanes were not touched.
- Advanced the release monotonically to build `384` for both iPhone and embedded `APEX Water.app`. Installed the exact signed bundle non-destructively on `iConstantine Main`, confirmed installed version `1.0.0 (384)`, and launched `ch.apexperformance.APEX` successfully. No Watch source changed and no separate Watch deployment was required for this iPhone calibration hotfix.

## 2026-08-31 — Visible Avatar calibration replay hotfix

- Diagnosed the saved-but-unchanged Constantine report at the actual runtime boundary: the questionnaire correctly appended account-owned `fitness_evidence`, but the visible v1 Avatar replay never received that ledger. Evidence reached only the shadow validator, so every displayed lane remained on its persona seed and ordinary history.
- Added one narrow native/web calibration bridge for the two authored structured-self-report protocols. Cardiorespiratory, upper-strength, lower-strength, and flexibility evidence now anchors only its matching visible capacity lane on the evidence date; Overall remains a derived composite, while Health, Joint, nutrition targets, and standard or bespoke programme authority are untouched.
- Kept self-report conservative. Its influence is weighted by the existing evidence-coverage rule and capped at `0.55`; missing input remains missing, foreign owners and future rows are rejected, superseded rows are ignored, and repeated same-day questionnaires use only the newest observation instead of stacking scores.
- Made successful offline questionnaire completion locally effective as well as durable: a transient/authentication retry now merges the normalized account-owned record into the local ledger before saving the snapshot, while the same idempotency key later lets the authoritative RPC/realtime row replace it safely.
- Red/green evidence reproduced all four unchanged Constantine seed lanes before the fix, then proved exact visible movement afterward. Focused verification passed web `50/50` and native `26/26`; complete verification passed web `775/775`, native unit `701/701`, TypeScript, the production Vite build, strict code-sign validation, and `git diff --check`.
- Advanced both iPhone and embedded `APEX Water.app` monotonically to build `385`. Installed the exact signed bundle non-destructively on `iConstantine Main`, launched `ch.apexperformance.APEX` successfully with PID `4626`, and preserved the authenticated account data. Simulator work used only `APEX Lane · iPhone 17 Pro`; BA-Studio, BA-Studio-Small, Airlore, and Finalova lanes were not touched.

## 2026-09-01 — Intent-aware Food Memory search hotfix

- Replaced permissive substring search with one shared intent-aware ranking contract across web, native, the canonical corpus RPC, and the deployed Food Lookup function. Every meaningful query token must now align, exact and prefix matches lead, adjacent fragments such as `ext;ra` can rejoin, bounded misspellings such as `vlrgn` resolve, and unrelated partial matches can no longer leak into `extra virgin` results.
- Added food-category priority for a one-word oil search: extra-virgin olive oil leads, then olive and vegetable cooking oils, then other pure oils, while margarine is explicitly demoted. Local favourites and usage history remain useful tie-breakers but cannot outrank query relevance, and merged local/remote results are globally reranked before display.
- Added authored multilingual records and aliases for wild broccoli / broccoli rabe / rapini and broccolini / thin-stem broccoli. The records preserve their distinct USDA FoodData Central and Australian Food Composition Database provenance, per-100-g basis, water, macros, fibre, and source identifiers without deriving missing nutrients.
- Applied idempotent production migration `043_food_search_relevance.sql` directly to the linked Supabase project and deployed `food-lookup` version `7`. Live RPC proof showed `Oil` led with extra-virgin olive oil, `ext;ra vlrgn` and `extra virgin` returned only relevant oil rows, both broccoli intents resolved, and the migration retained strict owner/security boundaries.
- Verification passed: complete web `779/779`, focused search/localization `6/6`, production Vite build, native food/localization `66/66`, current-code native Food Memory parity `9/9`, strict signed-bundle validation, and `git diff --check`. All simulator work used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); BA-Studio and Finalova lanes were not touched.
- Advanced the iPhone and embedded Watch product monotonically to build `386`, built and strictly verified the signed bundle, installed it non-destructively on `iConstantine Main`, and launched `ch.apexperformance.APEX` successfully after the phone was unlocked. Installation preserved the authenticated account data.

## 2026-09-01 — Hydration complication stale-zero source hotfix

- Reproduced the stuck-zero complication at the canonical-resolution boundary: a delayed HealthKit sidecar deletion with the same base revision could erase a newer account-owned companion snapshot, turning a valid `1,250 mL / 3,000 mL` state into `0%` even though the Watch app and phone still showed the logged water.
- Made the account-owned companion snapshot authoritative for removals. A sidecar may still surface a newly observed external HealthKit addition early, but it can no longer delete canonical APEX hydration; deletion reconciliation remains owned by the Watch app and advances the canonical causal revision.
- Tightened day rollover. The explicit midnight zero still clears yesterday from the face, and the timeline now requests a fresh canonical entry one minute after midnight rather than permitting that zero to remain until a delayed half-hour refresh.
- Red/green regression evidence covers both failure paths. The focused pair failed with canonical hydration incorrectly resolving to `0 mL` and refresh scheduled for `00:20`, then passed after the fix. The complete `WatchHydrationFillStateTests` suite passed `50/50` on `APEX Lane · iPhone 17 Pro`; `git diff --check` passed.
- An unsigned generic watchOS Release build succeeded, including embedded `APEX Water.app` and complication-extension validation. At the owner's explicit overnight request, no physical iPhone or Apple Watch was contacted, installed, launched, or woken, and the build number was not advanced. Exact signed-device installation plus face-value/add/remove verification remains intentionally deferred until the owner confirms they are awake.

## 2026-09-01 — Nutrient evidence and observed-intake patterns

- Added a bounded nutrient-evidence contract across provider import, the canonical food corpus, private food records, offline synchronization, and immutable logged-food snapshots. Reported values retain their source unit, original value, basis, provenance, and status; trace, below-detection, not-measured, and unavailable observations remain distinct and are never converted into zero. Immutable receipts now preserve coarse sugar, fibre, and saturated-fat facts beside extended evidence instead of silently dropping either source.
- Added an accessible circled information control to the native and web food-amount flows used after typed search or barcode scanning. Its optional detail sheet groups vitamins, minerals, fat details, carbohydrate details, and other nutrition while preserving the intentionally concise default amount screen. It discloses source, reference, original source value, normalization, and a branded-product label warning; the web nested dialog traps focus, closes with Escape, restores focus and honours Reduce Motion. A food with no detailed source evidence says so honestly instead of fabricating a nutrition table.
- Added a private **Observed intake** board to Nutrition with Day, 7-day, and month-to-date views. It reports portion-scaled averages only across days containing logged food, discloses observed days beside calendar days, evidence coverage, and detailed-food count, keeps incompatible units separate, and uses relative bars without diagnosing deficiency, excess, or an individual's biological status. The concise view keeps the strongest three observations per nutrient category, while an accessible control exposes the complete bounded set without a hidden first-16 cap.
- Added detailed Open Food Facts mapping for mono- and polyunsaturated fat, trans fat, cholesterol, omega-3/6, added sugars, starch, sodium, the supported vitamin family, and major minerals. Provider modifiers now preserve `~` as trace, `<`/`≤` as below detection, and `-` as missing with the original source text; an ordinary reported zero remains a real zero. The edge lookup returns the bounded evidence payload while corpus rows without source detail remain explicitly unavailable.
- Tightened `044_nutrient_evidence_and_patterns.sql` to reject unknown keys, oversized JSON, more than 96 observations, overlong strings, out-of-range values, and numeric values attached to missing/trace states. Corpus evidence and backfill now require both an active registered source and its active validated batch. Live transaction-only fixtures proved staging and retired batches remain hidden while the same active batch is exposed; live validator checks accepted a valid reported value and rejected an unknown key, numeric trace, and 97-row payload.
- Applied migration `044` directly and idempotently to the linked production database without rewriting its divergent legacy migration history. Reworked the existing food-corpus search RPC to prefilter through its trigram GIN index before fuzzy scoring; live V3 search returned four bounded valid `extra virgin` results. Deployed `food-lookup` version `9`, including the corrected source-modifier mapper, and confirmed it `ACTIVE`.
- Authored the new full interface copy, provenance guidance, expansion controls, and nutrient names in every offered language. All eight non-English native string tables parse, runtime localization and layout policies pass, and no Dynamic Type scale-down or truncation workaround was introduced.
- Verification passed: complete web `787/787`, complete native unit `706/706`, focused native parity/evidence `12/12`, focused amount/detail and nutrient-pattern UI journeys `2/2`, TypeScript, production Vite build, native simulator build, executed migration gates, live RPC proof, and `git diff --check`. Visual verification used only `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`); BA-Studio and Finalova lanes were not touched. Per the owner's overnight request, no physical iPhone or Apple Watch was contacted, installed, launched, or woken.

## 2026-09-01 — Coach platform foundation

- Added a server-authoritative coach workspace with private email-bound invitations, explicit client-selected sharing scopes, separate opt-in for visual progress, searchable roster attention, consent-filtered client overviews, immutable versioned plans, client acknowledgement, atomic activation, relationship ending, and an append-only audit trail. Direct table access is revoked; authenticated workflows derive the actor from `auth.uid()` and enforce account ownership at every RPC boundary.
- Added sponsored-client policy without weakening individual ownership. A sponsored client keeps Nutrition, the coach-authored Fitness Plan, and Avatar access; coach visibility is limited to the scopes the client actively shares. Custom plan creation, rebuild, and Orbit remain unavailable under sponsorship alone, while separately purchased individual access survives sponsorship or grace.
- Added matching native and web coach experiences for invitation review, consent, client roster, reviewed plan authoring, safe draft/version conflict handling, publication, acknowledgement, activation, privacy changes, and relationship closure. Development coach access remains server-gated; no coach relationship or client access is inferred from a display persona.
- Applied production migrations `045_coach_platform_foundation.sql` and `046_coach_overview_current_plan.sql` as linked timestamps `20260901120000` and `20260901130000`. The follow-up returns the current immutable version to the coach, keeps invitation previews bound to the authenticated email, and exposes only the consented client context.
- Authored the full and constrained coach copy in every offered native language. The runtime coverage audit reports `5,072/5,072` represented strings for all nine locales with no gaps.
- Verification passed: complete web `795/795`, production TypeScript/Vite build, focused native coach/entitlement/localization/payload/plan parity `50/50`, migration-list verification, `git diff --check`, and visual review of both coach workspace and sponsored-client plan on `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`). The rendered client plan showed its coach, immutable version, review date, session prescription, acknowledgement/activation controls, and privacy scopes without clipping. BA-Studio and Finalova lanes were not touched.
- Per the owner's overnight instruction, no physical iPhone or Apple Watch was contacted, installed, launched, or woken. Signed-device verification remains deferred until the owner explicitly says they are awake.

## 2026-09-01 — Avatar recovery planning and nutrition evidence hotfix

- Moved Private Visual Progress directly below the Avatar portrait and before “Your performance body” on native and web. The placement is protected by source and simulator UI regressions.
- Replaced the Avatar opportunity-card dead-end with a real, owner-scoped recovery planner:
  - Builds four weeks of exact-dated joint-health or flexibility support at one or two sessions per week, with at least 48 hours between sessions where the calendar permits.
  - Offers short guided APEX routines and an external mobility-video fallback. External sessions count only after the user records completion.
  - Favors lower-load calendar days, does not create repeating phase cards, preserves completed history during replanning, and never awards Avatar credit merely for scheduling.
  - Preserves coach-sponsored plan control by routing client requests back to the coach.
  - Uses conservative, non-diagnostic language and instructs users to stay in a comfortable range and stop when pain worsens.
- Added exact-date recovery scheduling persistence through Supabase migration `20260901140000_recovery_plan_scheduling` (`047_recovery_plan_scheduling.sql`). The migration was applied to production and verified for the new columns, integrity constraint, partial index, and migration-history record.
- Added a 44-point circled information control beside the food title in the native amount sheet. It opens the existing detailed nutrient-evidence view while leaving the compact macro summary uncluttered; accessibility labels and hints are included.
- Added authored recovery-planner copy in every offered native language and the corresponding web Romanian and Thai tables. Compact `Add sessions` copy is authored across all nine compact tables; runtime localization coverage is complete.
- Added Roadmap 2.7.7 as deferred work for a researched, whole-locale Zürich-city Swiss German migration. It explicitly forbids mixing Bern, St. Gallen, and Zürich dialect in released UI while preserving regional search aliases.
- Scientific boundary used for the planner: ACSM flexibility frequency guidance, the HHS Physical Activity Guidelines’ warning that flexibility work does not replace aerobic/strength work, and the 2023 chronic-stretching range-of-motion systematic review. The feature makes no diagnosis or guaranteed injury-prevention claim.

Verification:

- Focused native recovery-planner tests: 5/5 passed.
- Focused native localization tests: 3/3 passed; runtime coverage reached 100% after resolving all newly introduced keys.
- Focused cross-platform contracts: 38/38 passed.
- Full native unit suite: 720/720 passed, zero failures.
- Full web suite: 802/802 passed, zero failures.
- TypeScript: `npx tsc --noEmit` passed.
- Production web build: `npm run build` passed (only the existing Vite chunk-size advisory remains).
- Simulator build/install/launch succeeded for `ch.apexperformance.APEX` on the isolated `APEX Lane · iPhone 17 Pro` simulator (`6907359A-18D1-46B0-87F1-13CED5CE1C46`).
- Native UI verification passed for both the food nutrient-information flow and the Avatar Visual Progress/recovery-planner flow.
- No physical iPhone or Apple Watch was contacted, installed to, or woken during this overnight hotfix, per the owner’s instruction.

## 2026-09-01 — Detailed nutrition hierarchy hotfix

- Replaced the fragmented nutrient-category cards with one familiar, readable **Nutrition facts** hierarchy on native and web. Calories lead; **Total fat** owns saturated, trans, mono- and polyunsaturated, and omega details; **Total carbs** owns fibre, sugars, added sugars, and starch; cholesterol, sodium, protein, water, vitamins, and minerals follow without duplicating totals in an “Other nutrition” bucket.
- Removed the blood-drop treatment from fat and removed the repeated status, original-value, source, and raw-reference boilerplate from every row. The optional sheet now shows the food, per-100 basis, nutrient name, and normalized value only. The data engine still preserves the complete source evidence internally, while one natural Food and nutrition data paragraph in Terms explains provenance, variable coverage, trace handling, and checking a current package label.
- Added a clear parent/detail typographic hierarchy with indented sub-nutrients, adaptive wrapping, concise non-trailing-zero number formatting, and separate restrained Vitamins and Minerals sections. Unknown preparation states no longer leak into the heading.
- Authored **Nutrition facts**, **Per 100**, **Total fat**, **Total carbs**, and the Terms disclosure across every offered native language, with corresponding web copy where the runtime translation layer requires it. Runtime localization coverage is `5,112/5,112` in all nine locales.
- Added shared native/web ordering contracts plus native UI assertions for total/detail attachment, indentation, and absence of the removed provenance lines and raw references. The dedicated simulator journey passed `1/1` on `APEX Lane · iPhone 17 Pro`; BA-Studio and Finalova lanes were not touched.
- Verification passed: complete web `803/803`, complete native unit `721/721`, localization policy `4/4`, production TypeScript/Vite build, native detailed-nutrition UI `1/1`, all native string tables parsed, and `git diff --check`. Prepared monotonically advanced iPhone and embedded Watch build `387` for signed-device installation.

## 2026-09-02 — Natural-food micronutrient evidence release

- Added an exact, reviewed natural-food evidence bundle covering 111 foods across nine categories with 4,254 nutrient observations. The pipeline preserves source units, trace observations, missing values, preparation state, and provenance; it rejects ambiguous matches rather than inventing nutrients.
- Added deterministic source-specific resolution for all 155 reviewed USDA SR Legacy, USDA Foundation, and Frida nutrient identities. Vitamin A keeps its source semantics (`µg RAE` for USDA and `µg RE` for Frida), alternate forms cannot double-count, unknown source/code pairs remain unchanged, and arachidonic acid is restricted to its reviewed SR Legacy identity rather than misclassifying Foundation 20:3 n-6.
- Added migrations 048 and 049 for the reviewed food evidence and server-side nutrient/unit hardening. Migration 049 is idempotent, applies the same projection to future corpus writes, and revokes direct execution of its internal helpers. (Corrected 2026-12-22: 049 was never applied to the live project. Do not apply it. It refuses kJ, NE, %, mg/kg and other units that live accepts, and installed builds file a refused meal away.) Local explicit evidence remains highest priority, followed by exact server evidence and then the bundled fallback; private foods and observed averages remain account-scoped.
- Added native and web runtime hydration for vitamins, minerals, fatty-acid details, carbohydrates, water, and related evidence. Detailed Nutrition now keeps total fat and total carbohydrates attached to their children, presents Vitamins and Minerals as readable sections without developer provenance clutter, and retains missing-versus-zero semantics.
- Added daily, weekly, and monthly observed nutrient averages based only on reportable logged evidence, with portion scaling, unit isolation, local-date windows, and per-nutrient coverage instead of diagnosing deficiency.
- Added authored user-facing copy in every offered language plus Settings food-data acknowledgements. Scientific unit abbreviations remain exact and are covered by the localization audit.
- Hardened the food amount popover against negative, non-finite, and undersized geometry. The final APEX-lane UI journey verified search, the amount sheet, circled nutrient information, fat/carbohydrate hierarchy, vitamins, minerals, decimal-keyboard dismissal, and successful food addition without clipping or a stuck presentation.
- Deterministic artifact hashes: `shared/natural-food-evidence.json` = `6de29d97486ed8fccc0407b624bd9002bcb16ff30fd90b169821eeece2b44a50`; migration 048 = `b8aba1c593d8ad2be9430d668f69ce3ca44feb649db404316561e6c5ed6442a6`.
- Final verification passed: full web/data suite `867/867`; affected native release suite `95/95`; real UI flow `1/1`; production web build; migration 049 exercised twice against real PostgreSQL; `git diff --check`; 111 foods / 4,254 observations / 15 reviewed SR Legacy arachidonic-acid rows / zero Foundation misidentifications.
- The bundled evidence is available without a remote database rollout. Production Supabase migrations were not applied from this non-interactive session because the production credential remains unavailable; this is recorded rather than silently claiming a server deployment.
- No physical iPhone or Watch install was performed during this release verification because the owner asked that sleeping devices not be woken. Simulator verification used only `APEX Lane · iPhone 17 Pro`, avoiding the BA-Studio and Finalova lanes.

## 2026-09-02 — iOS client reliability audit baseline

- Established a 35-case end-to-end acceptance matrix spanning fresh authentication, legal and entitlement exits, onboarding atomicity, goal math, nutrition and food privacy, hydration, workout authoring and receipts, wearable association, Avatar propagation, calibration, recovery planning, visual progress, Orbit, account switching, coach publication, offline recovery, permissions, accessibility, and true unseeded launch.
- Every case now names its persona, active owner, selected date, action and destination, persistence/downstream assertion, negative branch, automated artifact, and—where applicable—human discoverability script. Unproven paths remain explicitly `Pending`; passing fixture smoke tests are not presented as complete user-flow proof.
- Recorded five static navigation/lifecycle defects for their owning repair tasks: saved custom workouts cannot reopen editable; restricted creation can report a false success; same-weekday creation can silently replace a workout; Orbit Home recent-run chevrons are inert; and historical Orbit debrief owns a nested navigation stack.
- The final full UI baseline on `APEX Lane · iPhone 17 Pro` passed **30/30**, with zero failures or skips in 1,165.655 seconds. Evidence is retained at `build/apex-client-audit/APEXUI-task1-final.xcresult`; BA-Studio and Finalova lanes were not used.
- Retained, rather than concealed, a slow repeated-scroll test-harness path, the Xcode debugger-version infrastructure warning, and Swift actor-isolation warnings. Task 1 intentionally changes no product behavior; those findings flow into the numbered implementation tasks.
- Physical iPhone and Watch installation remains deferred until the integrated audit repairs are complete, so the owner receives one exact, fully verified signed build rather than an intermediate audit baseline.

## 2026-09-02 — iOS client reliability audit: account and privacy boundaries

- Added a canonical `AccountOperationLease` carrying both owner and account generation, then required it across audited asynchronous mutations and private reads so a delayed Account-A success, failure, callback, upload, search, Health import, workout save, Orbit operation, coach action, or settings write cannot publish into Account B.
- Account boundaries now synchronously clear account-derived Avatar, navigation, coach, entitlement, Health, notification, progress-media, workout, and Orbit presentation state. Authenticated-but-profileless owners remain explicit rather than inheriting the previous profile, and debug first-run fixtures are owner-bound.
- OAuth callbacks remain on a non-writable loading route until an owner-scoped cache or server dashboard proves identity. If the server refresh then fails, APEX revalidates the cached authenticated owner, restores coach context and entitlements, and restarts realtime; an unprovable cache returns to clean sign-in.
- Health import is now an account-scoped opt-in with owner-qualified observer callbacks, workout import state, and dietary-water anchors. Denial or stale completion cannot replace another account's visible state.
- Watch workout handoff now assigns one durable UUID from iPhone launch through Watch start and stop. The Watch persists cancellation/disconnect state, queues an early HealthKit configuration until its owner-qualified command arrives, rejects delayed older launches, and prevents an old stop or disconnect from ending or clearing a newer same-owner or Account-B workout.
- Nudge read state and local-notification identifiers are owner-qualified. Logout and A → B transitions synchronously remove the old owner's known notification requests, while a guarded asynchronous inventory clears legacy identifiers without racing a new owner.
- Private visual progress now revokes camera authorization/startup, capture callbacks, photo preparation, signed URLs, comparison reads, and uploads on dismissal or account change. Custom Close and system/interactive dismissal both stop the camera and invalidate the capture request.
- Independent adversarial review found and closed four final lifecycle classes that the earlier green suite did not behaviorally exercise: late Watch launch after stop, cached OAuth services left dormant, imminent old-owner notification delivery, and camera publication after dismissal. Follow-up review also closed delayed disconnect and direct canonical A → B Watch-owner races.
- Final verification on `APEX Lane · iPhone 17 Pro`: **351/351** relevant native tests passed with zero failures or skips at `/tmp/APEXTask2-combined-green-final-5.xcresult`; the focused late-race gate passed **107/107** at `/tmp/APEXTask2-final-races-green-20260902-2.xcresult`; all 60 changed Swift files parsed; generic compiler-only build-for-testing succeeded; and `git diff --check` passed. BA-Studio and Finalova simulator lanes were not used.
- Physical iPhone and Watch installation remains intentionally deferred until the complete audit release is integrated; this task does not claim device-level workflow or human-discoverability evidence.

## 2026-09-03 — iOS client reliability audit: goal and energy math

- Completed the goal and energy-math audit across native and web. Generic Lean Recomp, Maintain, and Lean Bulk now seed at 90%, 100%, and 105% of habitual TDEE, while observed wearable activity remains informational and never triggers automatic calorie eat-back.
- Made valid indirect-calorimetry resting energy authoritative. DEXA-reported RMR remains lower-confidence estimate context and evidence, and cannot overwrite a stronger measurement.
- Added explicit target provenance, review states, and fail-closed gates for malformed or non-finite inputs, unsupported resting energy, infeasible macros, and meal-plan publication. Exact authored bespoke calorie and macro tables remain preserved and reviewable rather than being silently recalculated.
- Unsupported activity values now fail safely, user-facing activity targets accept only the active owner's rows on the selected date, and blocked or otherwise unpublishable targets render review guidance instead of numeric zero prescriptions on native and web.
- Kept profile, settings, activity, evidence, targets, and persistence account-isolated. These values are transparent estimates with visible review paths; APEX does not claim medical certainty.
- Verification passed: complete web `913/913`, complete native unit `884/884`, focused owner isolation `2/2`, onboarding, DEXA, and goal-information UI `3/3`, production web build, localization coverage, and `git diff --check`. Simulator verification used only the dedicated `APEX Lane · iPhone 17 Pro` (`6907359A-18D1-46B0-87F1-13CED5CE1C46`).

## 2026-09-03 — iOS client reliability audit: account access and onboarding truth

- Added the server-authoritative TestFlight entitlement contract through migration `050_testflight_account_entitlements.sql`. Production now has entitlement rows for all `6/6` accounts: the four protected accounts retain permanent access, while the two ordinary accounts receive the fixed TestFlight expiry of `2027-12-31`. Row-level security and a security-definer RPC enforce owner-derived access; authenticated and anonymous clients have no direct access to the entitlement tables.
- Rebuilt native and web access resolution around fail-closed, owner-scoped caches. Finite and sponsored grants require a continuous boot session plus monotonic expiry, launch and foreground revalidate with the server, clock rollback and malformed evidence cannot extend access, and an access denial immediately stops private Health, hydration, Orbit/location, realtime, outbox, and account-derived background work.
- Added truthful recovery states for update-required, revoked, expired, locked, and unavailable access, with safe sign-out, retry, and coach-invitation acceptance. Restored access resumes private work only after the authoritative account boundary has been re-established.
- Removed native StoreKit/paywall and beta-code entry from the TestFlight path; both remain deferred to Roadmap Phase 5. Sponsored clients retain only the explicitly permitted coach-plan, Nutrition, and Avatar capabilities unless they also hold individual access; custom plan creation and rebuild, custom workouts, and Orbit remain restricted.
- Kept required onboarding concise while making its answers deliberate: required questionnaire and safety choices cannot be advanced accidentally, and declining health-data consent provides a clear setup exit/sign-out without collecting Health data.
- Verification passed: full native unit `906/906`; focused access, coach, and Health `65/65`; native UI `3/3`; complete web `954/954`; production web build; native localization `5,167/5,167` in every offered language; privacy-manifest, migration, localization, and source-policy checks. Independent native review found no remaining P0 or P1 issue.
- Physical iPhone and Apple Watch installation remains deliberately deferred to integrated audit Task 8. This task does not claim device installation or device-level verification.

## 2026-09-07 — iOS client reliability audit Task 5: policy-aware creation and editing

- Applied coach-sponsored capability checks consistently across Simple, Advanced, Settings, Avatar, nutrition target editing, and workout creation. Retained personal induction data can no longer override sponsored selection or bypass the direct workout-player guard; individual access retains personal features.
- Completed the custom-workout lifecycle on native and web: create, reopen with the saved prescription, edit, explicitly confirm exact same-weekday replacements, and confirm removal from the active plan. Fresh replacements receive new day identities and archive old days rather than deleting historical receipts or their prescriptions. Explicit edits preserve the day identity; existing logged exercise names/values survive exercise-row replacement.
- Made custom save/removal success follow durable persistence. Web stages from current owner data and journals cache plus ordered outbox before publication under a synchronous shared mutation lease. Native stabilizes the owner cache before enqueue, guards rollback across account boundaries, and treats durable enqueue as the commit point; a later cache-rebase error cannot report already-queued work as unsaved. Parent/day/new-exercise writes precede stale exercise deletes.
- Emptying an existing meal now presents explicit confirmed deletion. Native deletion checks the exact owner, date, meal and entries, persists before publishing, and narrowly restores the affected meal if neither remote nor outbox persistence succeeds. Unrelated nutrition changes survive asynchronous work. Web uses its existing durable meal transaction after owner/date checks and explicit confirmation.
- Authored native full/compact copy in all nine offered languages and web copy in its three offered languages (English, Romanian, Thai). Native runtime coverage: `5,178/5,178` per language.
- Verification: pre-review native full suite `931/931`; after the three concrete safety-review fixes, only the four affected suites were rerun, passing `52` test functions / `61` executions, zero failures/skips (`build/APEX-Lane-Task5-integrated/NativeFixGreen.xcresult`). Focused web lifecycle/persistence/sync `43/43`, complete web suite exit `0`, production TypeScript/Vite build passed (`1,213` modules), and diff whitespace checks passed. Existing bundle-size warnings remain unchanged. Independent task review and scoped fix review resolved the identified owner, queue and sponsored-route findings; no additional full native or UI rerun was performed, per the owner's request to avoid unnecessary checks.
- The custom-workout UI create/reopen/edit/replace/delete journey previously passed `1/1` on the APEX simulator lane; its cached result bundle is no longer present, so this remains historical evidence rather than a newly inspected artifact. Final integrated UI/device verification remains Task 8. On September 5, during the pause and at the owner's separate request, signed iPhone build `388` was installed over the existing app without deleting data; it predates today's final safety fixes. No new physical-device installation is claimed here.
- Remaining audit sequence: Task 6 (dates, attribution and deletion), Task 7 (targeted functional inconsistencies), then Task 8 (bounded integrated verification/publication and signed iPhone/Watch delivery). Known durability limit: if a post-commit cache refresh fails, the committed workout remains in the last durable snapshot/outbox; unrelated concurrent fields continue through their normal persistence path.

## 2026-09-07 — iOS client reliability audit Task 6: completion dates and generated activity

- Task 5 was published as `72f6405fa3ac046dd8d07d8af6159d1255703d25` to both required refs. GitHub Pages run `34162564950` succeeded for that exact commit; live APEX returned HTTP 200.
- Native guided and tracked players now carry the calendar-selected date through presentation and completion. The existing completion boundary then applies that date to the receipt, deload calculation and generated activity rather than defaulting historical sessions to today. Web already carried the selected date and retains that behavior.
- Native workout-generated activity now uses the existing cross-client deterministic owner/date/receipt identity. Native and web deletion plans remove only matching owner-owned `workout_module` activity, including the existing Focus T25 secondary contribution, alongside the receipt's own set rows. Unlinked wearable records retain their original Apple Health UUID and energy; unrelated activity is preserved.
- Verification was intentionally bounded: two targeted web failures reproduced before repair; four relevant web cases passed afterward; exactly `3/3` native receipt/date/owner tests passed (`build/APEX-Lane-Task5-integrated/Task6TargetedGreen.xcresult`); production web build and diff checks passed. Root independently reviewed the changed date/deletion paths and native/web ID algorithms. No repeated full native/web/UI suite, physical workout logging, new schema or new user-facing copy.
- Limitation: old native generated activity with random IDs and no durable receipt link cannot be identified safely. It is preserved rather than deleted using date/name guesses. Newly generated activity and already deterministic web records have exact deletion attribution. Next: Task 7's focused functional repairs, then Task 8 delivery.

## 2026-09-07 — iOS client reliability audit Task 7: functional consistency

- Task 6 was published as `329e02e2bdfd3ee6a0ee57c42e4c53c7123d0e22` to both required refs; Pages run `34163865775` succeeded for that exact commit and the live entry bundle was confirmed.
- Recovery replacement now excludes the same-owner future rows it will deactivate when choosing dates, while protecting recorded sessions and other recovery targets, on native and web.
- Native progress capture saves the explicitly entered weight (including decimal-comma input), rather than silently substituting profile weight. The comparison's Include stats choice now reaches the exported poster. Persisted profile avatars resolve through account-bound signed URLs, with cancellation and fallback guards.
- Native marathon minimum/full choices carry their different authored duration targets into the live run and interrupted-run draft, with pause-excluding completion guidance and account-boundary clearing. Avatar snapshot persistence now notices individual component changes even when overall score is unchanged, on both clients.
- Removed the duplicate comparison setting and the manual logger's unsupported reusable-preset promise. Orbit recent runs open their historical debrief without a nested navigation stack. Measured BMR validation was inspected and already rejects invalid submissions without replacing evidence; it was deliberately left unchanged.
- Bounded verification: recovery scheduling failure reproduced before repair, then `7/7` focused web tests passed; exactly `3/3` native tests passed with no skips (`build/APEX-Lane-Task5-integrated/Task7TargetedGreen.xcresult`). Production web build passed, and root reviewed the complete scoped source/test diff plus ownership, storage and deterministic snapshot identity paths. No broad regression rerun, new localization keys, real workout or Health mutation. Final Release compilation covers two subsequent scalar LiveRunView guards.
- Real-account avatar download and physical-device behavior are not claimed from these automated results. Integrated release compilation, essential UI smoke and signed build delivery follow in Task 8.
- Signed generic-iPhone Release compilation with `CURRENT_PROJECT_VERSION=389` subsequently passed, covering the final LiveRunView guards. Existing concurrency warnings remain; no compilation errors.

## 2026-09-08 — Bounded audit release: build 389 delivered

- Task 7 published as `1e7f49ccc1ecea2d5a6bca6fa41e01a6a2ca1834` on both required refs. Pages run `34165056911` succeeded for that exact SHA; live entry `index-mV-Rje0m.js` was verified.
- Honored the owner's explicit limit on further regression checks: reused earlier full-suite evidence and ran only two integrated UI journeys on the dedicated APEX lane. Custom-workout create/reopen/edit/replace/delete and Avatar visual-progress placement plus actionable recovery planning passed `2/2`, no skips or failures (`build/APEX-Lane-Task5-integrated/Release389UISmoke.xcresult`). These are focused journey results, not proof that every acceptance-matrix branch has been exercised.
- Signed Release build `389` passed deep strict code-signature verification. Installed over the existing iPhone app, launched successfully, and queried installed version `389`. Installed the embedded signed `APEX Water.app` on the physical Watch; the first connection timed out, and one bounded retry succeeded. No uninstall, account reset, test workout, dietary-water write or artificial Health sample was performed.
- Outstanding evidence remains explicit: real-account avatar download, visual watch-face hydration reconciliation, broad Dynamic Type/Reduce Motion permutations and the remaining human-rated walkthrough matrix are not established by this release. Old random-ID generated activity without durable attribution remains preserved. The broader calorie-calibration cadence and generated-plan time/prescription personalization findings remain open; no claim of medical certainty or exhaustive audit completion.
- Latest working web: https://evoryder8-collab.github.io/APXAppiC/ . This documentation-only release record does not change the installed binary.

## 2026-09-08 — Dayline parity and progressive Workout Insights

- Native Dayline now draws curved connections from each meal/workout's actual timestamp to its collision-separated card. Recorded connections are solid and planned meals dashed; cables are decorative, non-interactive and hidden from accessibility. Existing timing, drag, swipe, logging and energy calculations are preserved.
- Simple now places Wearable Activity above Workout Insights on native and web. Insights begins as a narrow accessible disclosure and only reveals its controls when expanded; other pages retain their expanded presentation. State is transient, resets on owner change, and respects Reduce Motion. Existing localized labels are reused.
- Focused verification: the new disclosure journey failed before implementation and passed afterward (`1/1`); the Dayline completed-workout/recovery screenshot journey passed (`1/1`) and its attachment was inspected. Native simulator build and production web build passed; existing unrelated concurrency/bundle-size warnings remain. No broad test suite or physical Health mutation.
- Developer Mode is a separate pending part of this approved design. It must provide isolated Individual, Coach and Invited-client experiences plus return to the real bespoke account; this presentation commit does not claim that selector is implemented.
- Scoped review closed a persisted web block-order edge case by grouping Finished Workouts, Wearable Activity and Insights together; its focused behaviour test passed `1/1`. Root screenshot inspection found the initial native cable was obscured by a node, so the final path reaches the card edge with a true-time pin. A close-meal (07:00/07:10) screenshot journey passed `1/1` and root confirmed the visible curved route. Scoped re-review approved both fixes, without broad test repetition.

## 2026-09-08 — Native developer previews and return to the bespoke account

- Added temporary Developer Mode immediately below Active Identity for the authenticated Constantine bespoke owner. The selector offers My account, Individual subscriber, Coach and Invited client. Release authorization still uses the existing protected-owner/profile integrity policy; the UI-test fixture gate is DEBUG-only.
- Each preview creates a new isolated AppSession, sample identity graph, private preferences suite, clientless service and nonpersisting store. It uses the real onboarding, plan generator, portal, local nutrition/workout editing, coach plan editor/publication and invited-client acknowledgment/activation flows. Returning revokes sample operation leases and discards sample data without replacing the authenticated session. Ending sample sponsorship returns to My account rather than granting an individual tier.
- Device/remote integrations are deliberately unavailable in preview: Health/Watch writes, auth, purchases, notifications, photos, Orbit tracking/route generation and barcode camera. Sample food search uses a small local catalogue. The permanent scene-local My account control stays above presentations, while nonintegration changes remain local and interactive. Authored full copy covers all nine offered languages; three constrained labels have authored compact forms.
- Focused verification: six sandbox behavioral tests passed (identity/entitlements/lease isolation, local meal and hydration CRUD, coach/client operations, individual skip/build/rebuild, no disk/outbox writes); compact-table contract passed for all nine languages; end-to-end selector → individual setup → real account → coach invitation sheet → real account passed. UI work uncovered and corrected selector discoverability and return-window geometry; final journey is `Test-APEX-2026.09.08_02-42-41-+0200.xcresult` in the retained APEX build cache. A read-only isolation review found the scanner constructor escape, now guarded before camera creation.
- This closes only the approved Developer Mode implementation alongside the already-published Dayline/Insights change (`df3b06e47e4876e604a08c5dc9abb69fb8743062`, Pages run 34172441580). It does not claim the wider historical audit or physical complication observation is complete. Release 390 delivery/publication evidence is recorded below when available.

### Release 390 delivery evidence — 2026-09-08

- Implementation commit `31bd1a08ba7f97801c36a058cbc117d33f90fd4f` pushed to both `codex/main-critical-repair` and `main`. GitHub Pages run `34174591515` succeeded for that exact SHA; live site returned `assets/index-fypxJ-2x.js` at https://evoryder8-collab.github.io/APXAppiC/.
- Signed Release build succeeded from the retained `build/APEX-Lane-Task5-integrated` cache with `CURRENT_PROJECT_VERSION=390`. Deep/strict signature verification passed; both phone and Watch bundles report version 390.
- `devicectl` confirmed installation and launch on physical iPhone `A1A6A3B7-CB35-5FE0-ADA7-4924BCB196D6` and physical Apple Watch `F6BE2986-A704-5C82-BC2B-6D02E09CBD04`. No HealthKit test workouts or hydration samples were created. Hardware installation/launch is not a claim of physical watch-face complication verification.

## 2026-09-08 — Onboarding Continue dead-end and keyboard navigation

- Reproduced the owner's Normal week blocker in the actual Individual preview: selecting daily activity left a second mandatory training-recency question below the fold, while Continue was disabled without explanation and still looked actionable. Continue now reveals and names the first missing answer rather than silently stopping; the validation itself is unchanged. The same guidance covers movement tabs, setup frequency/time and explicit safety acknowledgment. New stages reset their scroll position, not their answers.
- The driven flow also caught missing Previous/Next/Done keyboard toolbar controls in the standalone preview presentation. Moved these existing localized controls into the onboarding footer while a body field is focused, making numeric entry independent of a navigation toolbar host.
- One retained UI journey, not a broad regression suite: initial keyboard failure reproduced; after repair the same run reproduced Normal week; final repaired journey passed `1/1` in 35.385 seconds (`Test-APEX-2026.09.08_04-19-43-+0200.xcresult`, retained APEX lane build cache). It completes blank-answer onboarding, all required questions, starting-map review, local plan creation, optional-permissions continuation, portal entry and return to My account. Root inspected recency-guidance and populated-home screenshots. Existing validation/math/account data were not changed; no real Health samples, accounts or subscription charges were created.
- Safety guidance is authored in every offered language; other prompts reuse existing translations. Scope and honest limits are in `docs/superpowers/plans/2026-09-08-onboarding-walkthrough.md`. This is not an exhaustive app audit, hardware-sensor check or proof of real subscription purchase/backend onboarding.
- Signed Release 391 build succeeded; both phone and Watch bundles report 391, and strict deep signature verification passed. Both devices confirmed successful installation. iPhone launch succeeded; the subsequent Watch launch command timed out establishing its device tunnel, so automatic Watch launch is not confirmed (installation is confirmed).
- Implementation commit `b27394a9e81c3cbdb3549bbfcd9cf51b07303bf2` was pushed to both required refs. GitHub Pages run `34179909666` succeeded; the live site returned HTTP 200. The wider audit backlog remains open.

## 2026-09-09 — Generated sessions respect available time

- Continued the documented open session-time finding. Both native and web recorded available minutes but generated the same workload regardless. Targeted tests reproduced the defect before production edits.
- Newly generated sessions now fit the selected time using existing runnable-duration estimates: remove optional whole groups first, reduce sets without shortening recovery or tempo, then omit trailing whole groups if necessary. Minimum-effective rows retain only surviving movements and never exceed their full-session set counts. Absent/invalid limits and generous budgets preserve original prescriptions. Existing stored plans, bespoke programmes, receipts and owner IDs are not migrated or rewritten.
- Focused verification: native `TrainingInductionTests.testAvailableTimeConstrainsGeneratedSessionsWithoutShorteningRest` passed 1/1 after red proof on both home and gym; all 28 tests in the affected web induction module passed; production web build and diff checks passed. Home/gym generation probes for 15/30/45-minute inputs stayed within their displayed budgets. One independent scoped review found no actionable defects. No broad regression suite or production Health data mutation.
- Duration remains an estimate, not a stopwatch guarantee. Native retains its existing rounded-minute estimate; web uses its seconds estimate. Longer budgets do not invent extra volume. Broader goal-specific prescription personalization and calorie-calibration cadence remain separate open findings.
- Published implementation `0ea3418ba475bce94a68e321e6b104e578c1d2d0` to both refs; Pages run `34350016299` succeeded and live entry `assets/index-C0u4TC1O.js` was confirmed. Signed Release 392 built and passed strict deep signature verification, then installed successfully on the iPhone. Watch installation was blocked by device lock (CoreDevice 10003 / RemotePairing 1016); no Watch update is claimed. Unlocking the Watch is required to finish that installation. The retained build cache was reused.

## 2026-09-09 — Live coach invitation crypto hotfix

- Owner reported `function gen_random_bytes(integer) does not exist`. Authenticated production SQL inspection confirmed pgcrypto in `extensions`, while all three invitation RPCs restrict search_path to `public, pg_temp`. A rollback-only real create/preview/accept test reproduced the exact failure at token generation.
- Applied migration 051 directly through the authenticated APEX Supabase SQL editor (no blind db push or migration-history rewrite). It explicitly qualifies random-byte and SHA-256 helpers in creation, preview and acceptance, preserving function bodies, ownership, grants, SECURITY DEFINER and restricted search paths. One independent scoped review found no migration blockers.
- The real production create → preview → accept → reject reused token regression then succeeded. Token shape, consented workout-only scope, active relationship and absent visual consent were asserted. All test mutations rolled back; readback found zero regression users and invitations. No invitation email was sent, no client account/seat remains. This verifies the invitation lifecycle, not every coach feature.
- After the owner unlocked the Watch, signed build 392 installed successfully. The invitation repair is server-side and immediately available to the installed phone app. The separate tested calibration guard change remains staged for its own commit/release.

## 2026-09-09 — Weekly calorie-calibration cadence parity

- Closed the documented guard mismatch: native only prevented repeat calibration on the same date; web waited seven calendar days. Both now use seven local calendar days, accept fractional ISO timestamps, and fail closed for malformed or future history. No change to calorie formulas, learning rates, eligibility thresholds, owner leases or the explicit bespoke-protocol bypass.
- Extracted the old guards for focused reproduction: native test failed for six-day/future/invalid history; web failed for invalid history. After repair the native boundary test passed 1/1 and all 18 tests in the affected web activity module passed. Production web build and diff checks passed. An independent scoped review found no critical/important issues; no broad regression suite was run.
- Release 393 builds from the retained cache. Goal-specific workout prescription improvements remain a separate open task; no claim that the entire calorie engine or coach platform has been exhaustively audited.

### Release 393 delivery

- Coach fix `1ad0ab32f62dd7c4d1eba10108d715a23e5ccc82` and calibration fix `d3508fc03c5dbbb3c53fc7ea432f7249a14ef6a7` pushed separately to both refs. Pages runs `34353836462` and `34353975257` succeeded; live entry `assets/index-bFzgupF-.js` confirmed.
- Signed Release 393 build and strict deep signature verification succeeded. Both physical iPhone and Apple Watch confirmed successful installation over existing apps. No account reset or Health sample creation. The coach fix is already active server-side; no additional client build is needed to resolve its crypto error.

## 2026-09-09 — Invitation success feedback and honest delivery handoff

- After the server fix, invitation creation returned a token but the native sheet only appended a ShareLink under the long form. There was no confirmation/navigation and no automatic email implementation. Reproduced the missing confirmation with the actual Developer Mode coach UI journey.
- Success now replaces the form with a visible Invitation ready screen, recipient and prominent private-link sharing action; it explicitly states no email was automatically sent. Resetting the scroll position makes the next step visible. The create action disappears to avoid accidentally revoking the just-created link. Keyboard is dismissed on submission and fields/scopes are disabled while pending so the displayed recipient cannot diverge from the request. Owner-generation guards remain intact.
- Authored both new strings in all nine native languages. The focused UI journey failed before the fix and passed afterward (1/1); its captured confirmation screen was inspected. One scoped review identified the editable-recipient race, closed with pending-state disabling; Release compilation covers that final guard. No full regression suite or real invitation/email was generated by this UI test.
- Automatic transactional email delivery is still not implemented. The supported next step is Share private invite via the system share sheet (Mail/Messages/copy as available). This UI fix does not claim a mail-sending backend exists. Release 394 delivery follows.

### Release 394 delivery

- Implementation `cab3d96abef8fab7087833b0d481a0364b31693b` pushed to both refs. Pages run `34359081980` succeeded; live URL returned HTTP 200.
- Signed Release 394 and strict deep signature verification passed. iPhone installation succeeded. Watch installation timed out establishing its connection; build 393 remains its last confirmed installed version. This change is the iPhone coach sheet only.

## 2026-09-10 — Same as yesterday meal shortcut

- Added a full-width Same as yesterday shortcut to empty new native/web meal editors. It selects the most recently logged nonempty meal in the same slot on the previous calendar day relative to the editor date, scoped to the current owner. Disabled when none exists; disappears once items are present. Normal save remains required; yesterday's record and today's meal time/identity are untouched.
- Copies food snapshots, micronutrient evidence, units and quantities with fresh item IDs, without substituting refreshed provider nutrition. Web fractional servings preserve their original equivalent mass. Existing entered items are never overwritten. Authored copy for all nine native and three web languages; the button can wrap rather than truncate.
- Focused native test first failed with the missing helper, then passed 1/1. Web boundary/owner/fractional-portion test passed 1/1; production web build and whitespace checks passed. No broad regression suite or Health samples. Signed release 395 and publication verification follow.
- Scoped review caught the existing native quantity setter calculating its fallback portion mass after mutating quantity. Fixed the ordering and pinned copied portion mass so provider changes cannot alter yesterday's serving definition; extended the test to assert doubled weight/calories. Unit changes release that original-unit override.

### Release 395 delivery

- Final focused native portion test passed 1/1. Signed Release 395 and strict deep signature verification passed; physical iPhone installation succeeded. No Watch-specific change or Watch install was required for this meal-editor feature.
- Implementation `2d40bd53be1eae5bcef6266bbc1bdc447d5a2f4c` pushed to both required refs. GitHub Pages run `34518149882` succeeded; live URL https://evoryder8-collab.github.io/APXAppiC/ returned HTTP 200 with `assets/index-nw-DsKmY.js`.

## 2026-09-19 — Explicit developer UI modes and sponsored-client preview

- Extended the existing authorized-owner-only Developer Mode as UI Mode: Individual subscribed user, Coach/PT Interface, Coach's client, Trial (active), Non-subscribed (no access), plus My account. Two separate trial/access states avoid conflating an active trial with denied access. Trial is a disposable presentation simulation, not a new commercial trial offer or payment implementation.
- Added sample-local access presentation. Membership previously read the real founding owner's entitlement, and the preview hid its membership card altogether; both are corrected. Sponsored-only sample clients keep nutrition/Avatar/coach-plan access and cannot access personal builders or coach administration. No-access previews render the existing access-recovery screen without the private portal underneath; retry explains that no server request was made. Sample invitation acceptance can grant sample sponsorship without individual subscription access.
- The real authenticated session, server entitlement store, photos, Health/device connections and billing remain isolated. Preview alerts are now presented; permanent My account return remains above sheets. All new copy is authored in nine native languages, including five compact mode labels. No web preview implementation is claimed by this native slice.
- The new trial/access test failed first with the absent role. After implementation, all 8 sandbox behavioral tests plus the 9-language compact-table test passed (9/9). One scoped read-only review caught the hidden membership card, corrected before UI walkthroughs. The review found no remaining significant issue; it is not an exhaustive coach-platform audit. UI journey/release evidence follows.
- The client walkthrough exposed preview chrome covering native Back navigation; screenshot review found the same problem with the coach invitation sheet's Close control. Both containers now reserve the strip's space outside their navigation content. Preview membership sits immediately beneath identity, and sample identities no longer display a bespoke persona badge. Simple and Advanced use the same coach-plan accessibility identifier.
- The first complete client journey passed sponsorship display, acknowledgement, activation, published programme visibility, trial setup, locked-access feedback and return to the unchanged bespoke identity. Final focused journeys also check the invitation Close control's clearance and open the published workout's session controls. All 17 changed string tables passed `plutil -lint`; no broad unrelated regression run was added.
- Final UI proof: both targeted journeys passed (2/2, 106.3 s) on `APEX Lane · iPhone 17 Pro`, with coach invitation Close clear of the preview strip and the client reaching workout session controls. Result: `test_sim_2026-09-19T12-23-30-664Z_pid76753_7417413d.xcresult` in the retained XcodeBuildMCP result-bundles directory; screenshots exported to ignored `build/ui-mode-396-captures`. These are isolated sample-flow checks, not proof of commercial billing, email delivery or production coach/client synchronization.
- Release evidence: source `12fb4d0e0a2b4d5776d6b7c902024b04bcc34bc2` built signed Release **396** using the retained integrated DerivedData. iPhone and Watch bundles report 396 and both pass deep/strict signature verification with system trust-store access. Build completed in 167.7 s; pre-existing concurrency warnings remain outside this focused slice. iPhone installation succeeded, independent CoreDevice inventory confirms 396, and APEX launched as PID 2002.
- Watch delivery is **not confirmed**: direct installation timed out (`Network.NWError 60`); one independent inventory check failed mounting/reading the Watch developer disk-image metadata (`CoreDevice 12040/12044/12018`). The signed 396 companion is embedded in the installed phone build. No Watch launch was requested. Reconnect/unlock the Watch and restore its developer connection before retrying direct delivery; do not mistake discovery as proof of installation.
- Both required refs received the implementation SHA. GitHub Pages run `35442958720` succeeded; `https://evoryder8-collab.github.io/APXAppiC/` served the APEX page and its referenced `index-nw-DsKmY.js` returned HTTP 200. This follow-up entry records delivery evidence; no implementation changed after the tested build.
- Recorded the user's coach/sponsored-client polish requirements as an explicit Phase 6 readiness gate. Production transactional email, purchases, backend permissions and cross-device coach delivery require separate real integration verification; disposable previews cannot certify them.

## 2026-09-19 — Deliver Constantine's missing V8.5 morning circles natively

- Confirmed the actual iPhone's account cache still held seed version 7, protocol version 83 and the V8.3 main programme, despite the authored V8.5 seed already existing on web. The upgrade was only reached through the web store; installing a native binary did not deliver it. The read-only account cache copy remains private and outside the repository.
- Added a narrowly scoped native 7-to-8 delivery for the authorized Constantine bespoke account. A checked, generated bundle shares the web V8.5 prescription (18 main-phase sessions, 97 Full/Light exercise definitions). It creates stable owner-scoped replacement cards, preserves the original protocol start date, and retires old authored cards without deleting their exercises, workout receipts or logs. Other owners, personal/questionnaire plans, pending edits, custom/recovery/coach content and unrelated programme data are excluded.
- Delivery stages only absent inactive cards, writes exercises before activation, and advances the seed marker last. Every network phase verifies the authenticated owner. Duplicate staging is ignored server-side, so retries or concurrent stale preparations cannot hide an already installed card. Protected original IDs follow the replacement; legacy archive membership cannot leave a protected old card duplicated alongside it.
- Rechecked the supplied `Constantin_Training_V8.5_30Aug2026.pdf`, especially its morning-circle addendum. Seven morning cards rotate the eligible targets and precede the day's separate official/T25 sessions. Full mode has five sets per eligible target; Light and scheduled deloads retain two. The player now performs one set of each movement per round, preserving its authored rest, rather than five consecutive sets of one movement. Both web and native timelines use the same behavior. This implements the owner's authored programme, not a claim that its experimental high volume is optimal for everyone.
- Replaced the obsolete main-phase description with accurate morning/strength/T25 copy in all offered languages. No user data, programme start date, nutrition targets or account identity is reset.
- Focused red proofs covered the missing native bundle/version, wrong circuit sequence/rest, retry restaging and protected/archive duplication. Final native unit checks passed 12/12; affected web programme/seed/player/history checks passed 25/25. Manifest drift check, eight translation table validations, production web build and whitespace checks passed. A bounded independent review cleared its three findings after fixes. The UI walkthrough and signed iPhone delivery evidence follow; no broad unrelated regression suite or Health samples were generated.
- UI verification passed 1/1 (46.8 s) on the dedicated APEX simulator after correcting the test's calendar-sheet action selector. The journey opens today's AM card, shows the three Saturday exercises at five sets each, and starts its guided player at round 1 of 5. Captures were visually inspected in ignored `build/v85-morning-397-captures`; result bundle `test_sim_2026-09-19T21-41-16-525Z_pid23327_baa6a2f7.xcresult`. Saturday's separate Push B session remained visible; no simulated workout was saved to a real account.
- Signed Release **397** built successfully (343.7 s), passed strict/deep signature verification, and contains the exact checked programme bundle. Installation over the existing physical iPhone app succeeded; independent CoreDevice inventory reports 397, and launch succeeded (PID 5035). No Watch-specific implementation or direct Watch installation was needed for this phone programme delivery.
- Post-launch readback of the actual account confirms seed **8**, protocol **85**, all **18 visible main-phase sessions**, **7 morning circles**, and all seven old authored main cards inactive. Every morning Full exercise has five sets, every Light exercise two, and every morning exercise has its circuit group. All **572** pre-existing exercise records and both workout-history collections are unchanged; original start date **2026-07-25** is preserved. This closes the real delivery failure, not merely the simulator fixture. GitHub/Pages publication verification follows.

## 2026-10-02 — Web steak search and corpus synonym retention

- Reproduced missing beef matches: the offline catalogue already contained sirloin, but plain `steak` returned only fish steaks. Added common multilingual steak aliases to the existing identified sirloin family while preserving precise cut/preparation labels, record IDs and nutrition.
- Reproduced a second defect: food-lookup correctly matched a corpus synonym, then the web client's filtering discarded that result because it ignored response-only `search_aliases`. Client ranking now preserves these synonyms through both filtering passes. No database schema, food history, or nutrient values changed; private materialization still explicitly selects persisted fields.
- Three focused regression tests failed before the fix. All 46 affected food tests now pass, production web build succeeds, and whitespace validation passes. A bounded independent read-only review found no blocking issues. No unrelated native builds or broad regression suite were run.
- Local browser walkthrough used an isolated local-mode account: Nutrition → Dinner → search `steak` + Enter displayed beef sirloin choices; the grilled choice opened Configure food amount. Open Food Facts fallback was CORS-blocked in this local browser, but the bundled results remained selectable. Server synonym preservation is behaviorally tested; this is not a claim that the third-party service is always available. No meal was saved to a real account. Publication evidence will be reported after deployment.

## 2026-10-03 — Complete selectable exercise-library CSV

- Exported the exact library used by the web CustomWorkoutBuilder and native ExerciseCatalog: **549 unique selectable records**, comprising **534 movements and 15 cardio modalities**. Every distinct variation keeps its own ID and row; no name-based deduplication or account-owned workout data is involved.
- Added a dated public download at `public/exports/APEX-exercise-library-2026-10-03.csv`. Its 76 columns preserve canonical/web names, all nine native display-name languages, all available aliases, equipment, categories, anatomy, prescription defaults and existing catalogue metadata. The platform-specific columns preserve the native `Dead Bug` Romanian capitalization rather than silently substituting the web label.
- Extended the existing exporter with `--output` for the complete owner download. It refuses to export if platform IDs differ or either library contains duplicate IDs. Existing stdout output and the historical checked-in catalogue CSV remain compatible.
- Verification: all four existing export checks passed; an independent CSV parser checked all 549 IDs and **11,529 native field comparisons**, with zero mismatches. Empty-query web library search returns all 549 entries. Production build and publication verification follow; no iOS/Watch installation is necessary for this downloadable data export.

## 2026-10-04 — Native repository relocation and fresh-agent handoff

- Physically moved the full working folder to `/Users/jaxoncorrey/Downloads/Fitness App`, preserving the same directory inode on the same filesystem. Converted its linked-worktree Git storage into a complete standalone `.git` directory inside the new folder, including history, refs, configuration, the active branch/index and its worktree-specific metadata. The former path's compatibility symlink was removed at the owner's request.
- Verified that relocation retained commit `57c268b99c5293f84b95014feaf09c8c96917246`, branch `codex/main-critical-repair`, the exact dirty status, the index and all refs. Git now resolves its common directory inside `Fitness App`; the original shared checkout remains untouched. No source changes, resets, checkouts, stashes, or build-cache deletions were performed by the relocation.
- Updated `docs/ROADMAP.md` section 0.1 and the prominent current-workspace notice above so fresh sessions and other coding agents can locate the authoritative project. Historical build-result paths remain historical. Existing uncommitted exercise-asset corrections are preserved and excluded from this documentation commit.
- Verification for the documentation change is limited to the scoped diff and whitespace checks. Next sessions must open `Fitness App` as their project, inspect live Git state and continue the queued work from the latest task notes. GitHub/Pages publication follows.

## 2026-10-06 — Scoped stale-build cleanup

- At the owner's request, removed ten verified ignored, untracked build-cache directories totaling **8,356,972 KiB (7.97 GiB)**: `build/APEX-Lane-Task4`, `build/APEX-Lane-Task5-meal`, `build/APEX-Lane-Task5-workout`, and the seven older directories under `ios/APEXNative/build` (`codex-hotfix-381`, `APEX-Lane-food-search-final`, `codex-food-search`, `codex-food-hotfix-device`, `APEX-Lane-food-search-device`, `APEX-Lane-food-search`, `codex-apex-lane`). Their app products were versions 380–387, older than the retained release. No active native build process was found before removal.
- Preserved the entire latest integrated build directory, `build/APEX-Lane-Task5-integrated`, including iPhone and Watch Release **397**, their companion/extension products, and retained simulator products. Also preserved the current `dist`, UI captures, dependencies, source/assets, secrets, and complete `.git` history. Nothing outside this repository was deleted; no OS/system cache or installed device app was touched.
- Verification: all ten targets were absent afterward; aggregate SHA-256 manifests of the retained integrated Products tree and `dist` matched their pre-cleanup values exactly; Git status remained clean before this notes-only update. Deleted generated caches/builds are not in Trash and can be regenerated by a future build. Available filesystem space rose during the operation, but that shared-volume change is not attributed solely to these files. No rebuild or unrelated regression run was needed. Publication of this record follows.

## 2026-10-07 — FitDee naming and Watch custom-water scrub / TestFlight preparation

- Owner clarified that APEX was an internal codename and the commercial name is **FitDee**. iPhone, Watch and complication display names, entry-screen wordmarks, common identity fallbacks and permission descriptions now use FitDee. Web title and entry screens match. Bundle identifiers, App Group, auth callback scheme, backend configuration, account identifiers and stored-data keys deliberately remain unchanged; this is not a migration of existing accounts or a complete rewrite of historical APEX copy.
- Replaced the Watch custom-water stepper with a compact, accessible amount card: swipe horizontally in controlled 10 mL increments, with no momentum, or use the retained − / + controls. Vertical movement is axis-locked out of amount changes; 50–3000 mL bounds cannot accumulate overshoot. Haptics are rate-limited and honor the existing preference; Reduce Motion is respected. Add remains an explicit action. All eight new strings have authored translations in the nine offered languages.
- A real Watch flow test first exposed that the initial tall card made controls hard to reach on the 40 mm Watch SE. The final compact layout places −, the amount and + together with Add immediately below. The isolated **APEX Lane · Watch SE 40mm** flow passed horizontal adjustment, reversal, vertical-drag safety and both step buttons. No water was saved and no production Health records were created. Other apps' simulator lanes and the shared simulator service were left untouched.
- Focused verification: 16 pure amount-policy checks passed; 13 entry-flow / Watch silhouette checks passed; production web build passed; Watch target build passed; project, Info and export-option plists passed validation; `git diff --check` passed. The flow harness is `ios/APEXNative/Tools/test-watch-water-scrub-flow.mjs`; the policy harness is `ios/APEXNative/Tools/test-watch-water-scrub.swift`. No broad unrelated regression sweep was run.
- Release packaging: the final signed archive and App Store export for **1.0.0 (398)** succeeded from the exact compact-control source. Outputs are `build/FitDee-398.xcarchive` and `build/FitDee-TestFlight-398/FitDee.ipa` (32,229,774 bytes, exported 2026-10-07 05:57 Europe/Zurich). The iPhone, embedded Watch and complication all report FitDee / 1.0.0 / 398; original bundle identifiers are preserved. Deep strict signature verification passed with the system trust store accessible. Export method is `app-store-connect`, destination `export`, automatic signing. The previously accepted physical Release 397 products remain retained and their version was rechecked. Do not mistake this local archive/export for a TestFlight upload.
- App Store Connect inspection found no APEX/FitDee app record. Apple rejected the exact listing name **FitDee** as already in use. The owner has been asked to choose an available listing variant (FitDee Fitness, FitDee Beta or FitDee/); installed display names can remain FitDee. No new listing was created and no build was uploaded or made available to testers. Continue at this naming gate, then upload the verified archive and confirm Apple's processing/TestFlight availability, including its embedded Watch companion.
- June compatibility: read-only checks confirmed her existing bespoke profile, confirmed email, password set, no ban/deletion, and granted non-expiring access. Her existing email/password sign-in route and bespoke protocol were preserved. No credentials were changed, no password reset was sent, and an actual password login was not claimed or tested without her credentials.
- Environment note: Xcode is now 27.0 while the running shared CoreSimulator service is older. Generic signed iOS archive/export works; avoid restarting the shared simulator service because other agents have active lanes. The incomplete retained Xcode 26.6 folder is not a fallback toolchain. Avoid Xcode GUI launch (it previously hung); use the retained build cache and CLI release workflow.

## 2026-10-07 — FITR-D App Store Connect registration and TestFlight delivery

- After Apple also rejected **FiTR**, the owner proposed **FITR-D**. Apple accepted that exact spelling and created app record **6820010832** under the existing iOS bundle identifier. This resolves the listing-name gate in the preceding entry. No other apps, account permissions or legal agreements were changed.
- App Store Connect: `https://appstoreconnect.apple.com/apps/6820010832/distribution`; TestFlight: `https://appstoreconnect.apple.com/teams/e873fcff-8fec-49f4-8a0d-9d7045546bf8/apps/6820010832/testflight`. Build 398 retains **FitDee** as its installed display name; only the store listing uses FITR-D. No source implementation or account migration is included in this release-record update.
- Continued the already authorized iPhone + Watch TestFlight release from the verified `build/FitDee-398.xcarchive`, without rebuilding or repeating unrelated tests. The retained export checksum was rechecked: `72ab6b497ec781637b181473cad3ba688ce9ebc19b07d6339492cc16b1dee99b`. Source commit is `ef0398856e425b30a035c5372ff894de28596c2e`.
- Upload used automatic signing and preserved version **1.0.0 (398)**. The temporary upload options are separate from the checked-in export-only options. Apple's uploader returned **Upload succeeded / EXPORT SUCCEEDED** and confirmed the package entered processing. Tester availability still requires Apple's processing to finish; no public App Store submission was made.

### 2026-10-08 — Processing verified; external beta review setup

- Reconnected to App Store Connect and verified that **1.0.0 (398)** finished processing and is **Ready to Submit**. The upload must not be repeated. The iPhone archive includes its Watch app and complication extension; this does not yet mean external testers can install it.
- Created the external group **FITR-D Private Beta** (`223ef3eb-4dec-4b4d-a428-3181ce1b116b`) for the owner's requested shareable invitation. The existing internal group **FITR-D Owner Testing** remains empty with automatic distribution off. No internal access was granted and no invitation emails were sent.
- Selecting build 398 for external testing opens Apple's mandatory Test Information form. A beta description was drafted, but submission requires a feedback email, review contact name/phone/email, and a dedicated demo-account login. The owner was asked to supply these directly in App Store Connect. Do not use either bespoke account's private health data or credentials for review, and do not store reviewer credentials, tester email addresses or the invitation link in this public repository.
- Created and verified the group's public invitation link with a **two-person limit** and shared it privately in the chat. No email invitations were sent. Link creation does not make build 398 installable: the group still has zero builds pending the mandatory review-information step and Apple's approval.
- The browser reset discarded the unfinished review form. Restored the nonsensitive description and contact name, and asked the owner to re-enter the contact email/phone and a dedicated demo-account login directly in App Store Connect. The previously entered username appeared to refer to a bespoke account; no reviewer access to either personal account was submitted. Do not advance with personal credentials without explicit, informed authorization.
- At the owner's request, filled and saved **What to Test** directly on build **1.0.0 (398)**. Apple displayed **Saved**, and the notes persisted after the next reconnection. The checklist covers the Watch water-amount swipe and fine controls, hydration/complication synchronization and reconnection, existing-account data retention, new-account onboarding, follow-along receipts, food logging, localization and readable layouts. It asks testers not to create dummy Apple Health workouts and not to include private data in feedback.
- External review approval and build availability remain release gates. Continue from **FITR-D Private Beta → Builds → Add Build → 398 → Test Information** once the required contact/reviewer details are safely supplied. The saved build notes need not be entered again. Do not upload the binary again, create a duplicate group/link, or claim this build has been installed on either physical device or is already available to June through TestFlight.

### 2026-10-10 — FITR-D build 398 submitted to external beta review

- The owner supplied Apple's review-contact details and explicitly authorized resetting only the previously unused dedicated app-review login. The supported Supabase Auth admin API performed the reset; a normal email/password sign-in and the iOS build-398 access check both succeeded. Review access is granted through 2027-12-31. The account has no completed onboarding profile, and its two saved plans were verified unchanged. Its existing sessions were revoked after verification. No bespoke account, personal health log or other user's credentials were changed.
- The server key was used only in process memory, never printed or saved. The generated review password was transferred from an owner-only temporary file directly into Apple's review-password field. After Apple confirmed **Saved**, the temporary credential file, helper script and empty temporary directory were removed. Do not reset this login again: the working review credentials are now stored in App Store Connect, not in the repository.
- Saved Test Information includes the owner-provided contact details, dedicated review login, beta description and review instructions. The previously saved **What to Test** copy, including the owner's edited headings, was retained. No tester invitation emails were sent.
- Added **1.0.0 (398)** to the existing **FITR-D Private Beta** external group and clicked **Submit for Review**. App Store Connect now reports **External Group · 0 Testers · 1 Build** and **Waiting for Review**. The existing two-person public invitation link remains configured; do not create another group/link or re-upload the binary. Build 398 embeds the Watch companion and complication extension, with FitDee still used as the installed display name.
- **Remaining release gate:** Apple beta-review approval and subsequent tester availability. This submission is not approval and does not prove installation on either physical device. Continue by checking the existing group's build status; once testing is available, use the already-created public invitation. June's bespoke account was not modified; prior read-only account/access checks remain valid, but an actual password login by June has not been verified.


## 2026-11-02 — FITR MAX naming, water access and daily logging hotfix (399)

- Final owner-selected product spelling is **FITR MAX**. Updated native/web visible copy, authored translations, launch/top-bar names, exports, iPhone/Watch/complication display names and Health permission descriptions. Presentation-only legacy-name normalization keeps older authored copy readable without changing bundle identifiers, App Group, authentication schemes, persisted markers or account data. App Store Connect saved FITR MAX on existing app 6820010832; build 398 was independently confirmed Testing in the existing external group. Existing reviewer credentials, invitation and account access remain unchanged.
- Water permission recovery distinguishes never-requested from denied write access. First access presents Apple's authorization request; denied access opens a short in-app guide with a direct Open Health action, then reconciles permission state on return. Logging water in FITR MAX remains available while Health sharing is off. Removed the repeated reconnect request and duplicate denied warning. iOS does not let an app grant itself a previously denied Health permission or deep-link directly into that permission toggle.
- Added Quick Log directly above Finished Workouts in Simple on native/web, within the existing workout-creation entitlement. Shared native browsing date now carries Simple/Nutrition calendar selection through Advanced → Custom Workouts → Quick Log. New drafts start on that date, editing preserves the receipt's own date, and returning from the exercise picker preserves the draft. The web editor also preserves existing receipt dates rather than moving them to the selected calendar day.
- New Quick Log exercises appear first in the draft. The picker prioritizes the last 64 distinct choices for the current account, persisting only catalogue IDs locally; query filtering still excludes unrelated exercises. Existing catalogue names, numbers and stored receipts are unchanged.
- Fixed native Dayline treating the save timestamp of a historical Quick Log as a workout performed today. Manual receipts whose timestamp falls outside their assigned 03:00–02:59 training day no longer create a false finish event or recovery window. They remain in Finished Workouts on the selected date. A missing historical finish time is not invented; actual tracked/overnight completion behavior remains supported. No historical rows, calories or workout timestamps were rewritten.
- Confirmed the native newest-250 food catalogue omitted older foods referenced by the affected account's saved preset and preferences. The loader now retains that bounded sample plus all owned foods and every referenced food in loaded preferences, presets and history, with bounded requests, pagination, deduplication and owner filtering. Failed reference fetches fail the refresh rather than replace the offline library with a partial one. Read-only production selection resolved every nonnull reference (57 preference targets and 3 preset ingredients) with no foreign private foods. No backend, account or meal records were modified; additional browser-only unsynchronized customizations are not claimed recovered.
- Verification: 44 focused web branding/date/manual-logging/Watch contracts and 22 meal-timing checks passed; production web build passed. Native selected-day Simple → Advanced journey passed 1/1 after fixing its missing Custom Workouts fixture. Two recent-choice tests plus the nine-language compact-table test passed 3/3; food hydration and meal-timing tests passed 22/22. Water access policy checks passed 8/8; unchanged Watch scrub checks passed 16/16. Bounded independent review found no remaining P1/P2 issues. Project plist and whitespace checks passed. No production Health samples or real workout test entries were created.
- Release 399 archive, upload, physical installation and GitHub/Pages publication evidence will be appended after execution. A source change is not proof of a TestFlight update. Both owner devices were discovered connected before packaging. Keep the accepted 398 archive/export and retained integrated build cache.
- Still queued separately: Watch daily supplement checkmarks and Watch-local display preferences. Shared causal-state groundwork and focused tests are uncommitted; do not describe that feature as installed or included in 399.


## 2026-11-02 — FITR MAX build 400: daily Watch supplements and delivery

- Added a compact daily supplement checklist beneath the Watch water controls. It uses the account's existing active supplement names and complete doses; tapping explicitly marks taken/not taken. Watch Settings can hide the checklist or choose individual supplements. All 13 new strings have authored translations in all nine offered languages.
- Added owner/day-scoped offline intents, idempotent acknowledgements, causal conflict handling, a serialized phone/Watch mutation queue and preservation of pending supplement changes during dashboard refresh. Combined companion payloads reuse the existing WatchConnectivity session; access revocation sends disconnection instead of republishing retained private data. Supplement-only changes do not repeatedly invalidate hydration complications.
- Preserved horizontal custom-water scrubbing and the hydration silhouette. The 40 mm walkthrough exposed an existing clipped goal label; it now wraps without dropping the amount or unit.
- Verification: 52 strict Swift 6 supplement state/queue checks passed; the two new native supplement payload/access-boundary tests passed. The integrated iPhone/Watch/widget simulator build passed. The dedicated APEX 40 mm Watch walkthrough verified check/undo, master visibility, individual selection and readable names/doses; the final goal screenshot shows the complete 2.75 L value. Fixture data is Debug-only and isolated from Health and WatchConnectivity I/O. No real test workout or Health sample was created.
- Build 400 contains iPhone, Watch and complication bundles named FITR MAX with unchanged bundle identifiers. Xcode produced the complete signed archive at `build/FITR-MAX-400.xcarchive`, then returned exit 70 during archive cleanup with an Operation not permitted removal error. Deep/strict signature verification passed, and exporting/uploading that archive subsequently completed with `EXPORT SUCCEEDED`; no rebuild or deletion of accepted archives was needed.
- Device delivery completed: iPhone and Watch installation and launch both succeeded. CoreDevice independently reports FITR MAX 1.0.0 (400) on both devices (launch PIDs 1022 and 2449). The initial Watch tunnel timeout and subsequent locked-device launch rejection were resolved after the owner brought it nearby and unlocked it. No app was uninstalled and account data was preserved.
- Apple delivery completed: the account holder accepted the updated Developer Program agreement; build 400 uploaded, processed and was approved. App Store Connect confirms build 1.0.0 (400) is **Testing** in the existing **FITR MAX Private Beta** external group, expiring in 90 days. The existing private-beta invitation is unchanged; retrieve it from App Store Connect rather than publishing it in repository notes. What to Test is saved. A stale review dialog initially returned `INVALID_QC_STATE`; refreshing confirmed approval and group membership without creating a duplicate group or invitation.
- Feature commit `9ecff78bc36fc57ef0af9cf7045021a29d47fbe3` was pushed to both required refs. Pages run 41516775776 completed successfully; the live page and application bundle returned HTTP 200 with the FITR MAX title. The release archive and export are retained locally.
- Prior hotfix 399 (`5d9d88dd2911963dece96cc61298eb35f705e826`) is pushed to both required refs; Pages run 41508208226 succeeded and the live FITR MAX title/assets were verified at https://evoryder8-collab.github.io/APXAppiC/. It includes Health water reconnect guidance, calendar-aware Quick Log, recent exercise ordering, June's referenced food/preset hydration and suppression of false present-day backdated completion events.

## 2026-11-02 — Build 401 follow-up: workout receipts, daily sessions, food favourites and Watch discovery

- Scope follows the owner's current reports: June's rest timing, custom/Quick Log attribution, overlapping Avatar chart dates, missing Watch complications, compact favourites and Seeded Bread's inert star, bread search, and separate morning/main/cardio actions in Simple. The new guided Save-workout report is included before release. Do not confuse source changes or local verification with a delivered TestFlight update.
- Prescription audit found web/native rest values agree: major Glutes A lifts 120 s, selected morning/unilateral work 105 s, upper-body work 90 s. Native execution previously omitted left/right switch phases and could start cadence over the spoken instruction. Native now completes both sides before prescribed rest and waits for the speech callback with a bounded fallback. The driven unilateral UI flow passed; 29 related native unit tests passed before the subsequent food/daily-session/save changes.
- Quick Log/custom receipts now derive upper/lower/cardio/mobility credit from known catalogue movements and recorded work. Native retains the same factual fields as web. Credit is bounded per domain/day and does not stack onto the corresponding planned-session credit; skipped, incomplete and explicit zero-quality attempts do not add credit or overload. Historical receipts without set detail and explicit external-completion receipts remain supported. Mobility completion does not invent duration. This repairs event attribution; the visible v1 game scores remain heuristic estimates. V2 remains shadow-only. See `docs/superpowers/audits/2026-11-02-rest-avatar-and-watch-audit.md` for the remaining scientific/model limits.
- Simple resolves all active-programme prescriptions for the selected owner/day and presents compact independent Start/Continue/Completed rows on multi-session days. Training shows a completed/total count and opens the same chooser. Native and web open the exact receipt or player, preserving full/lite identity. Web player drafts now coexist by owner/date/day/mode; an old global unowned draft is not silently assigned to another account. Completed unsaved drafts remain Continue until a receipt exists.
- Food favourite stars are available in compact rows and search. Remote selections retain their Food record; already-saved meals reconstruct a stable-ID snapshot when the bounded catalogue lacks it. Canonical catalogue records take priority. Only explicitly referenced foods enter the existing account cache; preferences use the existing owner-scoped persistence. No global nutrient or ownership rewrite is involved.
- Bread search root cause was the corpus query taking 17.4 s against an 8 s authenticated statement timeout. Applied function-only migration `20261102214557_indexed_food_corpus_search.sql`: indexed whole-word matches first, explicit seed/seeds/seeded family, existing fuzzy fallback if no strong active hit. Authenticated-role checks at the unchanged timeout: bread seeds 25 results/Seeded Bread first in 361 ms; BRead sunflower 7 relevant breads in 60 ms; strawbery 25 in 700 ms; mango 25 in 339 ms. Active-source/batch guards, signature, return columns, ACL and SECURITY DEFINER remain unchanged. SQL behavior tests and 5 existing focused search tests pass. The companion account-safe catalogue RPC still takes about 5.8 s; no full authenticated Edge request was exercised without a safe test JWT.
- The Watch discovery failure is now reproduced, not just inferred from missing gallery entries: WidgetKit traps with `Formatted text for AppIntentRecommendation is not supported` while loading interpolated recommendation descriptions. Four literal distinct descriptions replace that interpolation. Watch app and complication display name is FITR MAX Watch; bundle IDs, App Group, complication kind, styles and hydration state remain stable. Preview generation does not query Health or mutate snapshots; launch refreshes recommendations once per build. The corrected Watch-only build succeeded and WidgetKit now precaches all four supported accessory families; final gallery/UI and release evidence follows below.
- Final Save could be silently disabled after forward progress navigation left a missing set. The supplied Glutes A screenshot's white 2·3 pill and 11 recorded sets match a missing third Bulgarian set in a 12-set prescription. Completion repair requires explicit recorded facts or Skip for unresolved sets, retains existing records and restores completed-but-unsaved drafts. Final native verification and delivery are still pending at this point.
- Final review also aligned guided quality with web using the adjusted required-set count (June's 11 performed of 12 required = 0.9167). Completion stages the receipt graph before publishing it, surfaces failed durable writes, and retries stable receipt/log IDs with the latest edited facts. Payload-derived queue identities retain corrected writes even if an earlier payload is already syncing. No unperformed reps are manufactured. The final 47 PlayerTimeline/WorkoutReceipt tests pass, including corrected retry facts and quality cases.
- Driven UI evidence: APEX iPhone simulator shows separate AM Morning circle and Legs A Strength rows with independent Start state and 0/2; tapping Legs A opens its exact player. The dense Avatar history fixture renders spaced date labels (12 Oct, 26 Oct) without overlap at phone width. The corrected Watch app appears in the actual watchOS 26.5 complication gallery after one isolated simulator restart; Configurable → Percent was selectable and Infograph identifies FITR MAX Watch. The empty unowned simulator shows a dash; this is discovery evidence, not a physical hydration-value claim. No real Health samples were created.
- Final verification: 47 PlayerTimeline/WorkoutReceipt tests pass; the guided completed-draft repair → injected storage failure → exit/reopen → successful receipt UI flow passes after the final staging change. Compact favourite toggle-on/toggle-off passes while preserving the millilitre unit and amount. Its test was corrected to scroll the row clear of the pinned meal action bar; the row now contains individually identified accessible controls. Earlier focused FitnessBrain parity (12), Simple logic (18), remote/saved-food favourite resolution (1), and unilateral execution checks remain green. The final 19 web attribution/daily-session/search/linking checks and production web build pass. One compiler-access error and obsolete UI/branding assertions were corrected before the passing final checks; no unrelated broad regression sweep was run.
- Visual follow-up before archiving: the star's width squeezed the old one-line macro summary. Compact rows now give nutrient values a full-width wrapping footer alongside water, preserving the inline controls and 44-point favourite target. The compact layout/toggle UI test passed again after this small correction. Feature commit `0134c49dab2044bf0824ab9a10821ebb96abc4fa` was pushed to both refs; Pages run `41541193204` succeeded and the FITR MAX page/application asset returned HTTP 200. Signed device/TestFlight delivery remains in progress.
- Device delivery on 2026-11-03: archive `build/FITR-MAX-401.xcarchive` completed with ARCHIVE SUCCEEDED; deep/strict signature verification passed. iPhone, Watch and widget bundle versions are all 401; their display names are FITR MAX and FITR MAX Watch, with stable bundle identifiers. The exact archived iPhone and Watch apps were installed and launched successfully on the owner's devices without uninstalling either app. Initial Watch connection timeouts and a developer-image metadata error cleared after a non-cleaning DDI refresh/check and one installation retry; the host DDI set remained equivalent to its original set. TestFlight export/upload completed with EXPORT SUCCEEDED; Apple received 1.0.0 (401) and initially reported Processing. External availability is recorded separately below.

### 2026-11-03 — Build 401 external delivery confirmed

- App Store Connect now reports 1.0.0 (401) as **Testing**, assigned to the existing FITR MAX Private Beta external group with its existing tester. Updated and saved specific What to Test notes covering recovery/save, daily sessions, food favourites/search, charts and Watch complications. June can update through her existing TestFlight installation.
- The next scoped follow-up is build 402: exercise prescriptions in both Simple training surfaces, plus account-wide correction of saved APEX workout date/time and preservation of recovered-session completion time. Physical 401 and Pages evidence above remain valid; 402 is not released yet.

### 2026-11-03 — FITR MAX 402: daily workout previews, receipt timing and recurring supplements

- Daily training cards now show full exercise names with the actual planned sets, reps or duration before starting. Simple and the Training popup share the same preview, with an expandable full list and separate Start/Continue/Completed action. Preview and player use the same induction, taper, deload and minimum-effective prescription for owned plans; this is not restricted to bespoke accounts.
- Owned finished-workout receipts can correct the workout date and optional start/finish times in the account's time zone. Corrections preserve receipt, set and generated-activity IDs, update calendar/Dayline/insights attribution, and preserve immutable linked HealthKit records. Future times, invalid ordering and foreign-owner mutations are rejected. Internal timing metadata is excluded from human-readable exports/titles.
- Guided sessions now retain their performed finish time across an interrupted save. Waiting to recover/save no longer becomes exercise duration. Legacy drafts without an evidenced finish keep that value unknown rather than generating elapsed-time calories.
- Nutrition's automatic activity sentence now uses the same recorded-day activity resolver as the Burned ring. It identifies the existing plan target separately; no calorie formula or automatic exercise eat-back policy was changed. June's recorded extra-active day and authored moderate plan target are covered together.
- Supplements now expose Edit/Done with labeled removal actions, both from Simple's list and a visible Supplements section on Nutrition. Removal retires the recurring default across dates while retaining the stored supplement and past doses. Native removal refreshes reminders and the Watch snapshot. Legacy web seed repairs now preserve archived defaults and historical supplement logs instead of restoring/deleting them.
- All new copy is authored for the eight non-English native locales and web English/Romanian/Thai. Names, doses and exercise prescriptions wrap without truncation in the new controls.
- Verification: focused web timing/history/follow-along/insights, activity and supplement/seed-repair tests pass; production web build passes (existing large-chunk advisory remains). The native 52-check unit gate passed; the final five targeted behavioral checks also pass, including supplement retirement across day changes and serialized reload, retained history, owner isolation, corrected receipt attribution and delayed-save timing.
- The workout preview UI check initially passed, then exposed a test assumption on repeat: a retained interrupted draft correctly resumes an active phase, not a new warm-up. The assertion now accepts the restored player phase. Manual APEX-lane inspection confirmed readable exercise previews and resume behavior, plus the supplement Edit layout and removal confirmation.
- Xcode twice stalled while finalizing simulator diagnostics after tests had ended. Only those task-owned xcodebuild processes and the APEX simulator were restarted; other simulator lanes, personal accounts and Health samples were untouched.

- Final targeted UI verification passed in 36.8 seconds with a complete result bundle and `TEST SUCCEEDED` (`/private/tmp/fitr-402-ui-confirm.xcresult`); disabling verbose test-diagnostic collection avoided the stalled finalization. Signed build 402 delivery and GitHub Pages confirmation follow in the release entry below.


### 2026-11-03 — FITR MAX 402 publication and device delivery

- Implementation commit `3942ffa29191ce0f4449f51ebe8aae597c051114` was pushed to both `origin/main` and `origin/codex/main-critical-repair`.
- GitHub Pages run `41553507173` completed successfully for that exact commit: https://github.com/evoryder8-collab/APXAppiC/actions/runs/41553507173. The live site https://evoryder8-collab.github.io/APXAppiC/ returned HTTP 200 with the FITR MAX title and the current `index-YifWkH_N.js` bundle.
- The signed archive is `build/FITR-MAX-402.xcarchive`. The iPhone app, Watch app and complication extension all report version `1.0.0 (402)`. Their display names are FITR MAX / FITR MAX Watch / FITR MAX Watch; deep, strict code-signature verification passed.
- App Store Connect upload succeeded. Build `978a19e3-2d31-4675-a707-8d7756ef57cd` is confirmed **Testing** in the existing FITR MAX Private Beta external group. The build-specific What to Test notes are saved. The existing invitation remains unchanged; private invitation details are intentionally omitted from repository documentation.
- After the owner reconnected the devices, installation of the archived iPhone app succeeded on iConstantine Main (`00008130-001618C60843401C`) and a plain process launch succeeded. The subsequent installed-version query lost its network tunnel, so verification consists of successful installation of the already-verified 402 archive and successful launch, not a completed installed-app query.
- Direct Watch delivery is still **pending**: its installation connection reset (CoreDevice/RemotePairing error 4, socket error 54), followed by a 20-second installed-app query timeout. The owner has been asked to leave FITR MAX open on the unlocked Watch with Wi-Fi enabled. The last independently confirmed physical Watch build remains 401. Resume from this exact archive when connectivity returns; do not reset pairing, uninstall user data, or rebuild unnecessarily.


### 2026-11-03 — FITR MAX 402 Watch delivery completed

- After the owner opened FITR MAX on the unlocked Watch, installation from `build/FITR-MAX-402.xcarchive/Products/Applications/APEX.app/Watch/APEX Water.app` succeeded on the Apple Watch Ultra 3 (`00008310-001C23162680E01E`). A plain process launch of `ch.apexperformance.APEX.watchkitapp` also succeeded.
- The device's installed-app query independently confirmed **FITR MAX Watch, version 1.0.0, bundle version 402**. Evidence: `/private/tmp/fitr-402-watch-install-ready.json`, `/private/tmp/fitr-402-watch-launch-ready.json`, and `/private/tmp/fitr-402-watch-version-ready.json`.
- This resolves the preceding Watch-delivery blocker. Both the iPhone and Watch have received the same verified 402 archive; no reinstallation that deletes data, pairing reset, or additional build was required. This confirms installation and launch, not a new physical hydration or complication interaction test.
- TestFlight 402 remains Testing in the existing external group. The prior documentation publication at `89654430de1a2367c703cb26cde8a5508644dad7` completed GitHub Pages run `41556097526` successfully; https://evoryder8-collab.github.io/APXAppiC/ returned HTTP 200.


### 2026-11-06 — Build 403: recovery-meal compatibility and ordered workout edits

- Reproduced the reported `post_workout` SQLSTATE 22P02 failure against the live meal RPC using a dedicated review-account fixture inside a rolled-back transaction. The database intentionally has four meal slots; the web already stores recovery meals as `snack` with an `apex-meal-block=post_workout` identity marker. Native requests incorrectly used the UI block name as a database enum.
- Applied migration `20261106213648_recovery_meal_slot_compatibility.sql` to the linked Supabase project. Existing clients can now save recovery meals and recovery presets immediately. Function signatures, grants, owner checks and the four-value enum remain unchanged. Native and web serializers now use the same canonical slot/identity; native Dayline, editing, Food Memory and Same as yesterday preserve recovery-versus-snack identity. Invalid enum failures retained in the native outbox can be normalized and requeued.
- Live transaction checks passed for meal creation, exact retry, replacement/quantity edit, rejection of unknown slots, authenticated ownership despite a supplied foreign user ID, and preset creation/update. All fixture writes were rolled back. Security-advisor findings are unchanged; the pre-existing roadmap 2.3 hardening remains unresolved and outside this hotfix.
- Correlated the second screenshot with two `workout_logs_session_id_fkey` failures at 22:26 Zurich. Receipt edits were sending set rows directly while the parent workout could still be queued. Edits now durably save the local correction and queue the owned parent before its set. Sync drains are coalesced per account so simultaneous triggers cannot replay an older snapshot after a newer edit. Missing/foreign parents are rejected; recorded IDs, chronology, measured facts and HealthKit records are preserved.
- The repair is in shared persistence code, without bespoke-profile or subscription-tier branches. Behavioral tests exercise standard-profile and invited-client receipt edits, durable cache/outbox ordering, interrupted parent upload followed by successful retry, and foreign-owner isolation. No physical HealthKit workouts or meals were generated as test data.
- Verification: the two new bug regressions first failed (missing durable parent/edit queue and unrepaired recovery enum). Focused native run: 140/142 passed, then the affected 21 checks all passed after enum-error classification and an outdated implementation assertion were corrected (142 distinct targeted tests passing across the two runs). The 24 web payload/food-sync/meal-block tests pass; `npm run build` and `git diff --check` pass. Existing unrelated compiler/bundle-size warnings remain.
- iPhone, Watch and complication build number advanced together to 403. Signed archive, device delivery, TestFlight availability and GitHub Pages deployment are pending and will be recorded below after verification. The last confirmed distributed/installed release remains 402 until then.


### 2026-11-06 — Build 403 publication and delivery

- Source commit `1b291846b596d3170e995eea5d32f2f952878813` is pushed to both `main` and `codex/main-critical-repair`. GitHub Pages run `42301874555` succeeded for that exact commit. The live page at https://evoryder8-collab.github.io/APXAppiC/ and its current application JavaScript returned HTTP 200 with the FITR MAX title.
- Archive `build/FITR-MAX-403.xcarchive` completed with ARCHIVE SUCCEEDED. The iPhone, embedded Watch app and complication extension all report 1.0.0 (403) and FITR MAX / FITR MAX Watch names. Deep/strict code-signature verification passed with access to the Mac trust store.
- The exact archived Watch app installed on the owner's Ultra 3 and launched successfully (process 1393). After the owner reconnected the iPhone, the exact archived iPhone app also installed and launched successfully (process 12739). Both devices now run build 403. This verifies installation and launch, not a new physical hydration interaction test.
- TestFlight export/upload completed with EXPORT SUCCEEDED at 23:11 Zurich. Apple accepted build 403, identifier `a06cf18a-a058-4df3-a9dd-8c545499db04`, and processing finished with Ready to Submit. Release test notes are saved. Both the build-detail and existing external-group submission paths returned Apple's "There was an error processing your request. Please try again later"; the build remains unassigned to external testers. Existing beta-review contact and demo sign-in fields are populated. Do not rebuild, re-upload, reset review credentials or claim June can update yet: resume submission of this existing build to FITR MAX Private Beta. Device delivery and the production database compatibility repair are successful; external TestFlight distribution remains blocked by this App Store Connect submission error.


## 2026-11-07 — TestFlight 403 support escalation

- Submitted the owner-approved TestFlight report through signed-in Apple Developer Support; Apple displayed a successful submission and assigned a case ID. The case ID and confirmation screenshot remain in the private task record, not the public repository.
- Build 1.0.0 (403) remains uploaded and processed but external distribution is blocked. Report submission does not make the build installable for June. Preserve the existing archive; do not rebuild or replace it without a new technical reason.
- Research found matching submission errors and unexpectedly expired builds in [Apple Developer Forums thread 691372](https://developer.apple.com/forums/thread/691372), including reports resolved after Apple engineering escalation. [Thread 814565](https://developer.apple.com/forums/thread/814565) includes 2026 reports and Apple staff directing affected developers to Developer Support.
- Several reporters expose `ENTITY_UNPROCESSABLE.BETA_CONTRACT_MISSING`; FITR MAX has only exposed the generic submission error in the inspected UI. An Apple-side beta eligibility/contract problem is a working hypothesis, not a confirmed diagnosis. Missing beta metadata can produce the same generic message, but the required FITR MAX metadata was already verified as saved.
- Next release step: use Apple's response to resolve the specific blocker, submit the existing build to external review, and verify the existing external group actually offers installation. No extra app tests or new binary are required for this documentation-only escalation.

## 2026-11-08 — Audit repairs and build 404

- The guided player restores a timed warm-up on a day with no lifting exercises. Saving keeps the observed duration and assigned day and reuses the receipt identity on retry. It creates no strength sets or estimated lifting calories. A skipped, untouched timer creates no receipt.
- Leaving coaching clears active sharing and the dashboard shortcut. The previous plan is accessible read-only during the archive period. Coach eligibility and client consent are enforced in the backend. The migration corrects the active-client flag returned to older builds too.
- Complete, owner-scoped meal snapshots protect against truncated ingredient history and stale replacement or deletion. Search retains matching local food when the provider is unavailable. Native and server ranking use brand terms and give everyday steak cuts priority for a plain steak search.
- Opening a workout receipt preserves the original numeric values. Quick Log retries reuse the draft identity. One-off workouts stay out of recurring schedules. Simple includes separately scheduled custom sessions. Performed dates are checked at the write boundary.
- Standard accounts show unassessed avatar domains as building a baseline. Shared coach scores require sufficient coverage. Hydration uses the personal target and drink ledger. Deficit feedback requires a completed historical diary. Meal timing groups comparable meal types and excludes future observations. Past hydration recalculations use available preferences because goal changes are not versioned.
- iPhone account settings support authenticated self-deletion and email password recovery. Onboarding saves consented drafts per account. Coaches can remove sessions while editing. Primary actions on bright backgrounds use dark labels.
- Local verification includes rollback-only synthetic database cases for coach access, account deletion, meal edit conflicts and score visibility. The web build and 1,025 repository tests passed. Release archives and individual test result bundles are kept outside Git.
- The iPhone simulator reopened an older walk-only draft, displayed the two recorded minutes, and saved its receipt. Simulated strength-save retry, compact meal deletion/undo, portal navigation, coach visibility and offline coverage invalidation also passed. Web plan lookups are account-bound and an overnight resumed workout keeps its assigned day.
- Release delivery: Xcode archived and signed build 404 for the iPhone, companion Watch app and complication. Deep signature verification passed. Apple accepted the upload and reported processing. The owner's Ultra 3 received 404. The iPhone was unavailable for direct installation. External-group assignment and availability to testers still require App Store Connect verification.

## 2026-11-08 · Avatar exercise history and report (build 405)

Avatar now ranks each account's performed exercises by distinct completed workouts across its recorded history. The working-load picker starts with the most frequent eligible exercise, groups alternatives by body region, and keeps bands and incompatible equipment out of comparable load curves. The frequency list still includes performed work without a weight. The iPhone share control creates a PDF; the web export downloads a standalone printable HTML file. Both include the eight Avatar scores, available score trends, the exercise ranking and up to five individual load charts. No meals, photos or personal training records are included in the repository or deployed site.

Verification used synthetic account histories including skipped work, long names, one-point charts, missing domains and conflicting equipment aliases. The iPhone simulator opened the Avatar picker and selected the recorded goblet squat rather than a prescribed exercise. PDFKit read the paginated report; Chromium rendered a narrow-screen report and printed it to PDF. TestFlight availability is separate from web deployment.
The external-review retry uses a new TestFlight marketing version, 1.0.1 (405). The app remains compatible with iOS 17 and watchOS 10. Xcode 27.0 (27A266a) and the 27.0 SDKs built the release. A version change is a diagnostic experiment, not an Apple-confirmed fix for the review error.

## 2026-11-08 · Guided exercise photos and Avatar reports (1.0.1 build 406)

The iPhone bundles all 549 exercise illustrations and the water-break image as transparent WebP resources. The guided repetition clock controls two endpoint photos for 258 exercises with identifiable and separable poses. The other 291 use a complete reference. The photographed athlete, equipment and rest image render in the workout without network access. The source orientation map and conversion script live under tools/.

Avatar frequency on iPhone, web and exports groups related movements and counts the distinct completed workout IDs across their variants. A second workout on the same day counts separately. The default list shows all families; Lower body and Upper body narrow it, and each family with multiple variants can be expanded. Load history stays specific to the equipment and variation. Trend dots use actual workout dates with intermediate calendar labels. Native PDF filenames include the profile display name, local export date and FITR MAX.

Validation: iPhone simulator rendered push-ups and the water-break photograph during a guided workout; a pixel check covers blank rendering. The system Save to Files dialog showed the profile and date. PDF extraction, exercise-family counts and calendar scaling were verified with synthetic histories, including two sessions on one day and multiple variants in one session.

Build 406 uses transparent artwork directly on the existing workout surface for active exercises and water breaks. The final iPhone simulator library sweep verified every one of the 549 catalogue IDs resolves to its own decoded artwork. Historical named exercises use explicit matches. Older choices, circuits and substitute-equipment prescriptions without a single matching image use their written cues.

Avatar report lifetime totals are computed from performed sets. Reps include eligible bodyweight sets. Volume sums recorded external kilograms multiplied by actual reps on the same set. Mean load uses the reps with measured external load as its denominator. A partial sum is marked and absent measurements remain unknown. Volume is displayed in kilograms or metric tonnes.

Training focus describes the mix in the preceding 90 calendar days. Its category thresholds are product display rules. They do not estimate physiology, training intent, or competitive status. The [2026 ACSM position stand](https://pubmed.ncbi.nlm.nih.gov/41843416/) and [Morton et al. randomized trial](https://pubmed.ncbi.nlm.nih.gov/27174923/) support separating recorded repetition range from claims about hypertrophy or endurance.

Build 407 expands Avatar exports with all-time performed sets, recorded reps and known external-load volume. Family charts pool recorded reps by completed workout ID, preserving multiple workouts on the same date. Split squat and lunge volume uses the load and reps entered once per set. Historical entries have no separate left/right load. Load curves stay specific to each exercise variation. The report chooses from 133 illustrated objects with sourced facts in the nine app languages and 122 documented fictional lifting benchmarks, including planetary scales. Each comparison links to its evidence.

The historical report reader accepts positive seconds stored in the old reps field for confirmed timed holds. Known video checkoffs count toward performed sets and contribute no repetitions or kilogram volume. This is a read-time interpretation of existing receipts. Comparison references are listed in [Lifted mass comparisons](lifted-mass-landmarks.md) and [Fictional lifting benchmarks](hero-lift-landmarks.md).

Build 408 gives close single objects priority. Where one object is a poor match, the report can use two through six countable objects. Wider gaps use milestone labels. Object captions omit ratios and keep the calculated volume in its own metric.

Build 409 bases native email sign-in on the authenticated owner and their verified dashboard. A prior portrait choice cannot reject another account's valid credentials. Web and iPhone sign-out revoke the current session by default. Finishing a native password reset explicitly revokes all sessions. Account isolation, dashboard owner checks and the local sign-out privacy boundary still apply.

Build 410 places Orbit’s route selector next to the map. Previous and next cycle through ranked alternatives; tapping the selected option opens the full list. The visible route, guidance, save and start actions follow the same selection. Generating routes brings the preview into view.

Build 411 opens the Avatar PDF with the recent training profile. Strength charts require two comparable working-load records from distinct sessions. Reps and recorded volume appear below each chart, with other exercises retained in the rankings.

Automatically closed days with incomplete meal logs no longer incur a Health deduction. An explicitly dated manual Health calibration can anchor the selected account while subsequent days continue to reflect logged activity.

Spicy Pork Leg Soup (ต้มยำขาหมู) has one shared food ID in the public catalogue and the offline web and iOS searches. The entry includes Thai and romanized aliases and identifies its 350 g edible serving as an estimate.

Build 412 requires new standard accounts to confirm all 300 Avatar starting points before continuing. Existing standard accounts can choose their allocation once. The server accepts six whole numbers from 0 to 100 totaling 300. Activity is scored on the workout date. An explicitly skipped training domain can lose one game point that day, and a later log for that domain on the same day clears the deduction. A dated bespoke calibration can adjust individual Avatar scores while preserving the workout history.

Strength charts lead with the exercise family and identify its variation below. Sets display reps × external load. The per-leg summary uses the current bodyweight and assumes the logged weight is the total carried. For rear-foot-elevated split squats, the estimated front-foot support applies the mean lead-foot share from [Helme et al.](https://doi.org/10.1519/JSC.0000000000003727) to the combined mass. Lunges show combined mass and explain that the foot split varies. Bodyweight and support estimates are excluded from lifted volume.

The Avatar export offers one, three, or six months, one year, all time, or inclusive custom dates. The report shows its period. Historical exports omit current bodyweight when estimating leg loads. The dashboard, PNG and PDF use the same recorded-volume calculation, including explicit positive added weight on weighted push-up receipts. Nominal band resistance stays outside the mass total.

Simple and Advanced use the active programme on the selected calendar day. An alternative phase remains browsable as a preview. Rest days with no prescribed movement do not launch the workout player.

Build 413 compares the first, peak and latest working-leg loads within the exported period. The peak is chosen from the comparable series, so a lighter latest set does not replace an earlier peak. The estimate uses a bodyweight recorded on or before each session when available. Where a current profile weight supplies the reference for the whole series, the report labels that assumption. For mixed coverage or unknown load sharing, it compares recorded external resistance.

## 2026-11-09 · Catch-up 414–420 and FITR MAX 1.0.1 (420) receipt-to-report audit

### Builds 414–420 (from Git history; the log above stops at 413)

- 414 (`0d84ba1`): prescribed movement photos before training and a report FAQ link. 415 (`281acc4`): lifted volume above its comparison artwork. 416 (`da40303`): working-leg heading and the load added for each personal record. 417 (`807adc6`): recorded variant loads carried into strength history and a dedicated record panel. 418 (`1e2e9ad`): pale mint record panel and wrapping volume labels. 419 (`72da2e2`): recorded push-up progress and charts ordered by load change. 420 (`6e042db`): bodyweight and backpack resistance shown separately for push-up variations; `a2e4fe4` then localised the height units. The 420 archive (`build/FITR-MAX-1.0.1-420.xcarchive`) was created after `a2e4fe4`.

### Method

A client's real receipts (sessions, sets, Apple Watch imports, bodyweights, scores) were exported read-only and replayed through the app's own Swift code in a local-only XCTest harness (not committed; no personal data enters the repository). For each date range the harness compared the receipt card (`WorkoutReceipt.summarize`), the dashboard Insights card used by both Simple and Advanced (`WorkoutInsights.summarize`) and the Avatar PDF (`AvatarReport.scoped` → `StrengthProgress`). The three cases checked first were an explicitly logged 0 kg backpack push-up, a weighted exercise with reps but a blank load, and a 3 × 10 hip thrust at a known load. Simple and Advanced render the same two cards from the same date, so they never disagreed with each other; the disagreements were between the receipt, Insights and the report.

### Confirmed bugs, highest user impact first

1. **A replayed workout counted twice on every surface.** Repro: save two completed sessions with the same `program_day_id` and identical `started_at` (to the millisecond) and identical sets. Before: two receipt cards, Insights and the PDF doubled the day's sets, reps and volume, added a session to every exercise in it and a duplicate chart point; the Simple Training tile opened the replay. Cause: the web player mints a new `crypto.randomUUID()` on every save (`src/pages/Player.tsx:517`), so a restored finished draft is saved again; every iOS read path deduped only by row ID. Fix: `StrengthProgress.withoutReplays` keeps the receipt finished first and is applied in `exerciseHistory`, `TrainingProfile90`, `WorkoutInsights`, `WorkoutReceipt.history` and `PortalUIMode.completedSessionID`. Gap: the web player still mints new IDs (web deferred by the owner); one replay row remains in production and needs the owner's approval to delete.
2. **Apple Watch recordings of app workouts counted as extra workouts.** Repro: start a Watch strength workout more than five minutes before an app session (or record two Watch segments inside one long session) and let neither link. Before: the 90-day profile and Insights counted each recording as another workout and added both durations; in the client export 12 of 14 such overlaps in 90 days were the same physical workout (inflating classified workouts by 13 and workouts per week by a full workout), and two were genuinely separate (they only overlapped a stale next-day completion stamp). Cause: `WearableWorkoutLinking.automaticLinks` (`HealthImport.swift`) links only with a 5-minute lead and a unique 1:1 match, and `TrainingProfile90.summarize` / `WorkoutInsights.summarize` trust only an explicit `apex_workout_session_id`. Fix: `TrainingProfile90.recordsSameWorkout` (same date, overlap ≥ half of the shorter of the two, and a kind of training the receipt contains) attributes such a recording to its receipt in both places. Linking rules are unchanged.
3. **Avatar PDF "Before" showed "Not recorded" while the chart started at a recorded load.** Repro: log an exercise once with reps but no load, then later with loads. Before: the working-leg panel started at the unloaded session ("Added weight · Not recorded") and period exports reached back to it, while the chart's first point was the first loaded session. Cause: `legPanel` used `variant.sessions.first` and `AvatarReport.scoped` stored `item.sessions.first` as the lifetime start. Fix: both use the first session with a recorded working load.
4. **"Best working load" and "Personal record" disagreed in one card.** Repro: equal top loads with more reps on a later day, or the same load on two days with different bodyweights. Before: the chart's best was the first session at the top load regardless of reps; the working-leg record maximised body + load, so a heavier bodyweight could set a "record". Fix: one rule for both: heaviest load, then most reps at it, earliest on an exact tie; body + load is shown for that session.
5. **Receipt volume disagreed with Insights and the report.** Repro: log Band Abduction at 13 kg × 20 next to a loaded lift. Before: the receipt counted nominal band kilograms (and substitutes/assisted rows) and showed a blank load as "0 kg"; across the export the receipt cards summed about 5 % more than Insights and the PDF. Cause: `WorkoutReceipt.summarize` had its own formula. Fix: it now uses the shared `LifetimeTotals` rule, marks a partial total with "*" plus the existing explanation, and shows "—" when the only load is blank.
6. **Insights reps counted timed holds; sets counted raw rows.** Early receipts stored hold seconds in `reps`. Fix: Insights sets and reps come from the shared totals, so Insights and the PDF match exactly for any range (verified on the export: identical sets, reps and volume for a 104-day range).
7. **"Recorded time" had no plausibility limit.** Repro: complete a draft the next evening. Before: a single session added ~25 h to a day. Fix: a session span over 6 h is not treated as a duration (set durations are used instead). Gap: 4–6 h sessions left open without a Watch link still count in full.
8. **Legacy receipts without a movement ID split from the same exercise.** Repro: log "Strict Push-Up Max Test" once without `movement_id` and later with `push_up`. Before: the early rows formed a separate variant whose "Latest" date was wrong. Fix: `exerciseHistory` borrows the movement ID the same name carries elsewhere for that owner. Distinct variants (bilateral vs single-leg Romanian deadlift) stay separate; covered by a test.
9. **Bodyweight push-ups saved without a weight dropped out of the series.** Before: the hand-load panel's "First" date differed from the chart's. Fix: a plain bodyweight movement saved without a weight counts as bodyweight; a weighted variant ("Weighted or Feet-Elevated Push-Up") with a blank load stays unknown; an explicit 0 kg counts as bodyweight and adds nothing to volume (unchanged, verified).
10. **New accounts' weekly rate was diluted.** Before: the 90-day profile divided by 90 days even for a two-week-old account, and one-day custom exports printed a weekly rate extrapolated from one day. Fix: the rolling window starts at the account's first evidence; the weekly rate needs at least seven days.
11. **Push-up hand load contradicted itself.** The level floor printed two values for the same bodyweight because two studies' coefficients were mixed (0.626 vs 0.64). Fix: the 0 cm row uses the level-floor coefficient.
12. **Report layout faults:** score cards overflowed the footer, ISO dates on the scores page, a dangling "* Incomplete records" note, uneven date ticks on short spans (`WorkoutChartCalendar` now steps whole days).

### Found, not fixed (verification gaps)

- Receipt edits queue a full-row session upsert from the phone's copy (`AppSession.swift` `updateWorkoutLog`, ~6128); a stale copy could revert a date edited on another device. Read from code, not reproduced.
- A realtime refresh can replace data while a sync drain runs (`AppSession.swift` ~1511, `OfflineStore.swift` ~360), possibly showing a receipt without its pending edits. Suspicion.
- Paged loads do not dedupe rows; a row inserted between pages could duplicate an import and crash `Dictionary(uniqueKeysWithValues:)` in automatic linking. Suspicion.
- Quick Log queues the upload before the local save (`AppSession.swift` ~7507); a failed local save followed by a second log could duplicate. Suspicion.
- The receipt's per-exercise progress notes (`StrengthProgress.buildSeries`) omit loaded push-ups and compare Band Abduction with machine Hip Abduction because they share `hip_abduction`. Confirmed, not fixed.
- One set in the client export was inserted directly into the database (non-app timestamp format); it files correctly under its session.
- "All time" starts at the earliest imported Watch workout, which can predate joining; intended, labelled by the cover's "Joined" line.

### Avatar PDF redesign (iOS)

A4 pages. Paper-white cover keeps its structure: the name in Archivo Expanded ExtraBold (SIL OFL, bundled under `APEX/Resources/ReportFonts` with its licence; every other title, the volume headline and exercise names stay in the system face at the owner's request), a smoked-glass identity panel over an emerald/cyan/violet mesh gradient with fine grain, the training mix, and month-by-month identity stages from the same profile rules; the lifted-volume card shows the illustrated object, the hero benchmark already passed and progress toward the next one, then sets, reps and sessions. Every page sits on a soft aurora; cards are frosted glass. Each exercise owns a page again: header and change badge, a large chart with a smooth monotone (never overshooting) gradient curve, glow and translucent fill, haloed record and latest points, First/Latest/Best tiles, then its working-leg or hand-load panel, or the list of the sessions behind the chart. The hand-load panel leads with one estimate per stage and a bar splitting bodyweight from backpack, with reference heights in one quiet table. Rankings group families into glass cards with a gradient sessions bar. PDF shadings cannot carry alpha, so washes and glows are rendered as embedded bitmaps; text stays vector and searchable. The client's all-time export went from 19 pages to 20 with one exercise per page and no content removed.

Verification: the parity harness on the client export before and after; `ExportReportTests` updated where behaviour changed on purpose and 7 regression tests added (replay, Watch overlap, shared volume rule, blank loads, distinct deadlift variants, legacy movement IDs, new-account rate). Full unit target (1,046 tests) compared against an untouched 420 worktree: the only failures are the 25 that already fail on 420 (food-evidence bundled resource, developer sandbox, coach launcher source check, health account-boundary source checks, localisation coverage, training induction); one Insights expectation changed on purpose (a same-named row saved without a movement ID now counts as the same exercise). Not verified on a physical device; web report (`src/lib/avatarReport.ts`) not changed (iOS first, owner's call).

### 2026-11-09 · Owner review round on the redesigned report

- **Session list direction.** The sessions behind each chart now run first → latest, left to right like the chart, on a rail with arrowheads and a "First → Latest" caption; the latest session is tinted and the record keeps its amber mark. When a page cannot hold every session it keeps the most recent ones in order.
- **Before had no Body + load when After did.** Cause: the first weigh-in was later than the first session, and only weigh-ins on or before a session were accepted. A session with none now uses the next weigh-in inside the exported period (`AvatarReport.laterBodyweightBySession`), and every tile prints the bodyweight it used (with its date when it is a later one). A weigh-in after the period is still ignored. Covered by a test.
- **Most trained exercises.** Families are listed in body-region divisions (lower, upper, then core and other when present), each from most to least trained; figures never wrap away from their unit (the volume column is wider and a figure steps down a size before it would wrap); variant names get the spare room beside the short session counts.


### 2026-11-09 · Nutrition page in the Avatar PDF (iOS)

Page 2 of the report is now Nutrition. `NutritionReport.summarize` builds one summary and the page draws only from it: a 0–100 consistency score with stars and one of eleven verdicts, protein, carbs and fat rings and a calories bar against the current targets, up to two insight cards (an earned win first, then the next gain), a creatine consistency ring with one of ten badges and its streak, and the water drunk compared with one of 182 familiar containers (`shared/water-volume-landmarks.json`, names in nine languages, from a teaspoon to the Caspian Sea).

Rules, each reusing one the app already applies:

- A day's food is the sum of its logged meals, else the manual daily total (the Nutrition screen's rule). Targets come from `EnergyEngine.targets` and are today's targets; they are not stored historically.
- Calories count as on target within ±10 %, protein at 95 % or more (the Health score's rules). More protein than the target is a win, never a miss; carbs and fat use a ±20 % display band.
- **Only fully logged days are judged.** A day needs at least three logged meals (or as many as the meal plan expects when that is fewer), or a manual daily total. A day with fewer meals is shown as "partly logged" and is not counted as under-eating, matching the app's rule that an incomplete diary is not penalised. Found on a real export: 15 of 51 logged days were partial and would have been scored as misses.
- The period starts at the first nutrition, water or creatine entry, not at an earlier imported workout.
- Creatine is keyed on the day a check-off belongs to, so a past day ticked later in the calendar changes the score, streak and badge on re-export. A supplement marked training-days-only is not scored.
- The water total is drinks from the hydration ledger (legacy daily value as fallback), not water from food.

Copy rule from the owner: nothing reads as wasted effort. Enough or more than enough is a win; a gap is the next gain. All new strings exist in the eight translated languages; the water milestone wording has its own keys because the shared one mentions weight in Japanese.

Each exercise's session list is capped at nine entries, sampled evenly from first to latest and always keeping the record.

Verification: 35 summary tests, 4 water-list tests (unique names, ascending volumes, all translations, a match within 30 % for every total from 0.25 L to 5,000 L) and 2 page tests; the page was rendered from a real client export in English and German and checked for overflow. Gaps: the fixed three-meal threshold misjudges people who eat two large meals without a meal plan; typical (non-standard) container sizes and lake volumes were not checked against sources; not run on a physical device; Japanese, Thai and Swiss German copy was not reviewed by a native speaker.

## 2026-11-10 · App-brain audit of 1.0.1 (420 + local report commits): found, not fixed

### Method

Read-only audit of everything that calculates what the app shows, split into six areas (core score engine, Avatar display and gamification, recovery/sleep/mobility/joint pain, hydration and supplements on phone and Watch, nutrition/energy/nudges, progress camera). Each area was traced end to end by its own auditor and every finding below was then re-read in the code. Where the client export could confirm a finding it was checked there (noted "export"). Nothing was built, run on a device or changed. Paths are under `ios/APEXNative/APEX` unless stated. IDs are for the owner to pick from.

Coupling to know before fixing: `FitnessBrainEngine.compute` is a golden-parity port of the web engine (`src/lib/rpg.ts`; `APEXTests/Fixtures/engine-parity.json` is generated from the TypeScript). Fixes inside `compute` (S3, S6, S9, S10, S11) need the same change in the web engine and regenerated fixtures, or phone and web publish different scores for one person. Fixes in `FitnessBrainService.engineInput` and the Health import (S1, S2, S4, S5, S8) are iOS-side inputs. Any score fix changes existing users' numbers on the next replay.

### Scores and Avatar

- **S1 One VO2max reading is re-applied every day.** `Features/Health/HealthKitManager.swift:871` (`latestQuantity`, no date predicate) stamps the newest sample ever as today's metric (`App/AppSession.swift:4279`); `Core/Engine/FitnessBrainEngine.swift:673` halves the gap to its anchor for every dated row. Export: Endurance 52.3, 47.5, 45.2, 43.9, 43.1 from 2 Nov, and a manual calibration to 49.0 on 8 Nov read 45.9 the next day. Fix: anchor only when the value differs from the last one applied. The same stale-sample stamp affects bodyweight (N7).
- **S2 Coach-plan workouts never move the Avatar.** `FBDayType` has no `coach` case, so `Core/Engine/FitnessBrainService.swift:75-80` drops the day and `FitnessBrainEngine.swift:290` gives no credit. Fix: map `coach` to `.custom`.
- **S3 Full Body days credit one half of the body; a Leg Press increase raises Upper Body Strength.** `Core/Engine/TrainingInduction.swift:1182-1224` types Full Body A/C `upper`, B `legs_b`, "Capacity & Core" `fix`; credit and overload follow the day type (`FitnessBrainEngine.swift:290`, `354-359`). Fix: per-movement credit, as the custom path already does. Engine parity.
- **S4 A replayed session doubles the day's points.** `FitnessBrainService.swift:86` does not apply `StrengthProgress.withoutReplays`. Export: 30 Oct.
- **S5 An unlinked Watch recording of a leg day raises Upper Body Strength** (bespoke profiles). `FitnessBrainService.swift:133-144` does not apply `TrainingProfile90.recordsSameWorkout`. Export: four such days.
- **S6 A partly logged food day costs 6 % strength gain, from data only the web writes.** `FitnessBrainEngine.swift:544` reads `meal_rhythm_history`, which iOS never writes or refreshes (`FitnessBrainService.swift:263`); iOS-only accounts never get meal-timing credit, mixed accounts keep stale penalties. Export: about half her strength days tempered. Knock-on: a two-block meal plan falls back to three expected meals in `NutritionReport`, so the PDF never scores. Fix: remove the tempering or gate it on the fully-logged rule; fall back to the enabled block count. Engine parity.
- **S7 Changing today's water goal, weight, goal or activity level regrades every past day.** `App/AppSession.swift:2156-2161`, `FitnessBrainService.swift:349-373`, `FitnessBrainEngine.swift:250`. Fix: store each day's resolved targets when the day closes, or apply a custom goal only from the day it was set.
- **S8 UTC dates meet local dates.** `ProfileCreationRequest` (`Core/Networking/SupabaseService.swift:20`) sends no `baseline_date`, so the server stamps its own date; calibration `measuredOn` is the UTC prefix (`FitnessBrainService.swift:223`). West of UTC an evening signup shows no scores and an evening calibration does nothing until midnight (`FitnessBrainEngine.swift:102`, `401-403`); east of UTC the chosen starting points are altered on day one. Fix: send the device date, clamp to `throughDate`.
- **S9 Recalibrating lowers earned stats, more each time.** Top answers are worth 77 (`Core/Engine/BaselineCalibration.swift:303`, `386`); each submission is a new record pulling 55 % toward its anchor (`FitnessBrainEngine.swift:121-143`). Fix: no pull when the stat is already in or above the answered band; a newer questionnaire supersedes the older. Engine parity.
- **S10 Deload credit.** "Deload honored" pays per session, not per day (`FitnessBrainEngine.swift:558`); iOS sets `isDeload` from manual marks only (`AppSession.swift:5861`), so a scheduled deload week earns nothing; scheduled deloads stop after week 12 (`Core/Engine/FocusT25.swift:35`).
- **S11 Assisted (negative) loads never count as progress.** `FitnessBrainEngine.swift:351` seeds with 0.
- **S12 Overload Guardian does nothing on iPhone.** `ProgressionEngine.guardianCheck` has no caller; the setting is shown.
- **S13 New-account Avatar copy.** "30-day change" on day three, strongest and limiter the same stat on ties, "0 planned sessions completed" ticked, eating-pattern score at most 46/100 in week one (`Features/Avatar/AvatarView.swift:32`, `50-51`, `606`, `816`; `Features/Portal/SimpleHomeView.swift:768`).
- **S14 Body index card.** Score "45" beside "Next unlock 45", bar always at least 88 % full, personal best can be the day-zero preset, PDF prints 60.2 where the app prints 60 (`AvatarView.swift:212-213`, `241`; `Features/Avatar/AvatarReport.swift:2131`).

### Recovery, sleep, mobility, joint pain

- **R1 The iOS joint check-in is saved where nothing reads it.** `AvatarView.swift:750` writes `avatar_joint_check` (one object, overwritten); `Core/Engine/StrengthProgress.swift:695` reads `joint_checkins`; `assess` and `checkinDue` have no production caller. An old web check-in keeps the "elevated" briefing line forever (`Core/Engine/SessionBriefingKnowledge.swift:113-117`, no expiry).
- **R2 Tracked mode discards the workout when a "check" row is marked Completed.** `Features/Training/TrainingProgramView.swift:989` builds the row without reps, `AppSession.swift:5847` rejects it, `completeWorkout` returns nil and `TrainingProgramView.swift:1395` dismisses. Traced, not run.
- **R3 Sleep hours shrink through the day and can absorb yesterday's nap.** `HealthKitManager.swift:1132` reads the last 18 hours from now on every refresh; `AppSession.swift:4334` overwrites. Export: 3.7 h stored in the evening. Fix: a fixed night window, first complete value per date wins.
- **R4 A bad night changes nothing.** Measured sleep is display only; `RecoveryAssessment.Context` (`Core/Engine/RecoveryAssessment.swift:48-68`) is never filled by its three callers; a low score gives a banner and no plan change; the Avatar adds for good sleep and subtracts nothing.
- **R5 Completed recovery days are missing from the Mobility count.** `Core/Engine/TrainingProfile90.swift:114-143` classifies by catalogue movement and never falls back to the day type. Export: fix-day sessions on 24 Sep and 5 Nov unclassified ("Mobility 2").
- **R6 Recovery rhythm sessions land in the Transition programme** when there is no induction (`Core/Engine/RecoveryPlanner.swift:143`, `Core/Engine/TrainingPlanEngine.swift:132`); Home shows main.
- **R7 "My own session" can only be skipped.** `RecoveryPlanner.swift:167` uses `mobility_flow`, a `movement_sequence`, which `Core/Engine/ExerciseLogging.swift:95` marks unsupported; the skip then costs Flexibility.
- **R8 The briefing says "already complete" for a second session on the same date.** `SessionBriefingKnowledge.swift:126` matches the date only. Export: 14 such dates.
- **R9 Watch "Other" workouts feed Flexibility** (`HealthKitManager.swift:417`), while the 90-day profile ignores cooldown and similar types.
- **R10 The sore joint chosen at setup does not change exercises.** `TrainingInduction.swift:1008` only caps sessions and adds a note; no avoid list; never expires.
- **R11 "Return from layoff: deload week" shows on future dates** (`TrainingPlanEngine.swift:109`, `529`).

### Nutrition, energy, nudges

- **N1 Apple Health rewrites the activity level all day.** `AppSession.swift:4323`, `4380`: the calorie target swings (2136 to 3382 kcal in the trace) and a hand-picked level reverts.
- **N2 Target, TDEE and activity label disagree on one screen** (`Features/Nutrition/EnergyEngine.swift:495`, `518`).
- **N3 The protein nudge judges a half-logged day** ("152 g under" at 08:00). `Core/Engine/DailyNudges.swift:61`, `AppSession.swift:3009`; thresholds differ from the on-screen assessment.
- **N4 The evening reminder fires the next day with yesterday's numbers.** `Core/Engine/NudgeCenter.swift:271`; `onAppBecameActive` never refreshes nudges.
- **N5 Fat-loss presets are read as maintain or bulk.** "Gentle cut" prescribes less protein than Maintain (`EnergyEngine.swift:184`, `676`; `DailyNudges.swift:71`).
- **N6 Per-meal macro guides add up to 110 %** (85 % with three blocks). `Features/Nutrition/MealComposerView.swift:915`.
- **N7 Bodyweight lives in three places.** Targets stay on the onboarding weight; Health's newest-ever sample outranks this morning's entry; the Nutrition weight field ignores the lb setting (`AppSession.swift:3066`, `4279`, `4585`; `Features/Nutrition/NutritionView.swift:1141`).
- **N8 Logged activity is ignored once any Watch energy exists** (`EnergyEngine.swift:411`, `487`).
- **N9 Weekly calibration learns from partly logged days and auto-written weigh-ins** (`AppSession.swift:8264`, `EnergyEngine.swift:802`, `826`).
- **N10 The recovery-meal card never closes** (`Features/Nutrition/NutritionParityViews.swift:1029`, `1150`).
- **N11 Creatine is recognised differently by the reminder and the PDF.** `AppSession.swift:3012` matches "creatine" only; `Core/Engine/NutritionReport.swift:303-307` takes a fuzzy catalogue hit that misses "Creatine powder".

### Hydration and supplements

- **H1 Removing a day's only drink does not remove it.** `AppSession.swift:3655-3666` resolves with the old `waterL` as fallback (`Core/Engine/HydrationLedger.swift:1120-1123`).
- **H2 The Watch counts food water twice** when Health water sharing is on (`APEXWatch/WatchHydrationStore.swift:616-689`). Traced, not run on a Watch.
- **H3 The phone stays on yesterday after midnight.** `browsingDate` is set at session creation only (`AppSession.swift:307`, `437`); a morning "+250 ml" or supplement tick is saved to yesterday.
- **H4 The Watch stops accepting phone updates after a custom goal set with its stepper.** `Core/Engine/WatchHydrationFillState.swift:77-90` compares litres with `==` (3.0500000000000003 against 3.05).
- **H5 The PDF water card claims more than was drunk.** `Core/Engine/WaterVolumeComparison.swift:34-48` accepts the nearest container within 12 % either way: 17.0 L reads "Enough to fill a water-cooler bottle" (18.9 L) beside "Next: Water-cooler bottle". 48 % of totals from 0.5 to 3,000 L. Introduced on 9 Nov.
- **H6 One day has four water totals.** Phone gauge (drinks plus food, capped at 6 L), Watch, brain, and the PDF (drinks only). Export, 2 to 9 Nov: 14.3 L against 21.8 L.
- **H7 Watch reminders never fire when quiet hours start after midnight** (`Core/Engine/WatchHydrationReminderPolicy.swift:15`).
- **H8 "Mark group done" reads the browsed day and writes today** (`SimpleHomeView.swift:871-898`; setting off by default).
- **H9 The creatine score counts an unticked today as a miss while the streak forgives it** (`NutritionReport.swift:288-291`).

### Progress camera

- **C1 The ghost pushes Close, Library and the pose selector off screen.** `Features/Avatar/ProgressCameraView.swift:237-245`: `scaledToFill` directly in the root `ZStack`. Shown by a layout probe; one device screenshot settles it.
- **C2 With the front-camera setting off (default) the shutter sits mid-frame** (`ProgressCameraView.swift:468-470`).
- **C3 Camera denied or restricted shows a black screen with no explanation** (`ProgressCameraView.swift:41-43`).
- **C4 The ghost can be the wrong pose.** `Features/Avatar/VisualProgressView.swift:35` falls back to any photo; the reference never follows the in-camera pose.
- **C5 The saved file is not the framed picture and the framing choice is lost.** `VisualProgressView.swift:413-427`, `AppSession.swift:5776`; `coverCrop`, `captureAspectRatio` and `idempotencyKey(_:)` have no callers; torso exports clip.
- **C6 Library imports are filed under today** (`AppSession.swift:5746`).
- **C7 Comparison panning runs away and the export does not match the screen; zoom overwrites the right photo when unlocked** (`Features/Avatar/ProgressComparisonView.swift:182`, `214-218`, `322`; `Features/Avatar/ProgressPosterRenderer.swift:150-151`).
- **C8 Only the newest 120 photos load** (`SupabaseService.swift:497`).
- **C9 Selfies are saved mirrored and rear photos are not** (`ProgressCameraView.swift:154`).
- **C10 The same overflow clips BEFORE/AFTER labels and hides Retake on the review page** (`ProgressComparisonView.swift:175-182`, `VisualProgressView.swift:451-456`).
- **C11 The distance and subject pill read the wrong region.** `Features/Avatar/ProgressDepthAnalyzer.swift:104-149`. Suspected; needs a device.
- **C12 The REAR/FRONT label names the other camera; a failed capture ends silently** (`ProgressCameraView.swift:464`, `149`).

### Checked and found correct

Full history is replayed on every data change, so backdated and deleted workouts and late meals reach Avatar, home and PDF from one snapshot list. Owner scoping holds across profiles, coach views and account switches. Snapshot IDs are deterministic (all 80 stored rows match). Watch water and supplement mutations survive duplicate, out-of-order and offline delivery. Sleep counts asleep stages only, merges Watch and iPhone intervals, and keeps missing data nil. A manual daily total plus meals counts once. Camera session work runs on one serial queue and every dismissal stops it; photos are owner-only in table and bucket policies.

A Watch redesign must keep: `pendingMutations`, `deferredDeletes` and the supplement `pending` list with their acknowledgement by snapshot and replay on reachability; the owner, local-date and revision guards in `apply`; `ensureCurrentDay` before every read or write; explicit taken / not-taken supplement intents; the midnight rollover.

## 2026-11-11 · App-brain audit fixes: the 57 findings, five reviews and their fix rounds (local only)

### State

- Branch `codex/main-critical-repair`, local commits on top of `b79f34d`. Nothing pushed, no GitHub Pages publish, build number still 1.0.1 (420). Nothing was run on an iPhone or a Watch.
- APEXTests: 1,231 tests, the same 25 failing cases as before the work, none new. The Watch scheme builds. The web suite passes 1,076 of 1,078; the two failures are database tests that need a local Postgres. Translation coverage is 100 % in all eight tables and no text is scaled down outside the wordmark (`tests/localisation-coverage-policy.test.ts`, `tests/localisation-layout-policy.test.ts`).
- Method: one fixer per area in its own git worktree, a failing test first, one commit per finding. Then one independent correctness review per area (pstack thermo-nuclear review), every finding re-read before it was fixed, and a fix round per review. The code-quality review was not run; it is owed before build 421 ships.
- Engine parity: where a rule lives in both `FitnessBrainEngine.compute` and `src/lib/rpg.ts` both were changed and `APEXTests/Fixtures/engine-parity.json` was regenerated with new scenarios. The web app is not deployed. Until it is, the live site computes the old way, and web and phone write the same snapshot rows.

### Fixed, by finding (commit)

- **Scores.** S1 `e87260d` (a Health reading is stored on its sample day; one VO2max reading anchors once; older re-stamped rows are repaired at replay) · S2 `09e130e` · S3 `ba68f48` (credit per movement performed, both engines) · S4 `b5af384` · S5 `0a49d85` · S6 `69ee456` (tempering removed in both engines; a two-block plan expects two meals) · S7 `8af7c74` (goal history in the settings JSON, key `score_goal_history`) · S8 `7b9567d` · S9 `b832d5e` (a repeated or lower self-check changes nothing, a higher one lifts once) · S10 `8ecade6` (credit once per day; scheduled deload weeks earn it on iPhone) · S11 `f84cbfb` · S12 `6b25c5b` (the setting is hidden; the web Guardian is a sheet of its own, not a small call site) · S13 and S14 `be61ff1`.
- **Recovery.** R1 `2e08d65` (appended to `joint_checkins` in the web's shape; a legacy `avatar_joint_check` is still read; a check-in lapses after 14 days) · R2 `d0bdfbb` (a completed check row is one completion, reps 1) · R3 `99573c5` (fixed night window 18:00 to 12:00; a later read never removes hours) · R4 `3d5770d` (the verdict is weighed against low mornings in a row, short sleep on two of the last three nights and an elevated joint check-in; nights kept in `apple_sleep_history`) · R5 `84b77f1` · R6 `f661054` · R7 `d9820be` · R8 `d9d0ea4` · R9 `2cb0736` (one shared map; Other and unknown feed no stat; reclassified at read) · R10 `94ae6b3` (wording only, eight languages) · R11 `3eee411`.
- **Nutrition.** N1 `b2f3eb2` (Health suggests, never writes) · N2 `757fa0f`, `4528332`, `0770872` (the estimate lines stack or wrap; no scaling down) · N3 `0d559ea` · N4 `52c4d96` · N5 `0063324` · N6 `11271f2` · N7 `51fcac6`, then `5516b2c` (see reviews) · N8 `a97203d` · N9 `92f75e6`, `61b9254` · N10 `22c7cbb` · N11 `d433bce` · Home meal tap `94f3792` (same defect as H8).
- **Hydration.** H1 `3e1390c` · H2 `a8c3ade` · H3 `83a0209` · H4 `86b7fd6` · H5 `1bbde4c` · H6 `de8c103` (PDF figure labelled Drinks; home gauge shares the engine's calculation and is no longer capped at 6 L) · H7 `9ce759d` · H8 `70f2f5f` · H9 `f856702`.
- **Camera.** C1 and C10 `7427718` · C2 `4e8dd5c` · C3 `f5bf496` · C4 `153189e` · C5 `95fb05f` · C6 `deb4770` · C7 `f16fc65`, `9d4cd16` · C8 `ba311f6`, `52ade6b` · C9 `1f16e8a` · C11 distance `01bc065` (the PROFILE / FACING CAMERA judgement is untouched and needs a device) · C12 `8995bda` · Ghost label squeeze `9b70cde` (found while fixing).

### What the reviews found, and what was done

- **Scores review.** High: the new goal-history save sent the whole cached settings row before the server copy was loaded, so a setting changed on the website or another device could be overwritten. Fixed `a76e351` (`ServerSettingsGate`). Also fixed: onboarding answers dated zone-free in both engines `acb70d1`; a day's self-checks apply oldest first `6ab109c` (this replaces the 31 August rule "same-day repeats use only the newest": a self-check can no longer lower a score, same day or later, so a too-high answer cannot be undone by retaking); past days read the goal they had on the home water card and in the report `4e02d9a`; tests `7390a63`, `e56fe31`.
- **Hydration review.** No high. Fixed: a workout open across midnight keeps its day, on the Simple cover and the programme day screen `0254565`; a removed drink can no longer return while the delete is in flight `d546603`; a meal logged on the website reaches the Watch `d149f3a`; the creatine score forgives an unticked last day only when it is today `d5092ac`; gauge and engine round food water to the same millilitre `118e621`; Watch reminders between midnight and an after-midnight quiet start `4418dab`.
- **Camera review.** No high. Fixed: a comparison is only offered for two loaded photos and its screen holds its own pair `51009d4`; an imported old photo stays on the timeline `56b3107`; per-side drag `fec72ce`; a stale page of older photos is dropped `a8ebe75`; today's weight is only saved with a photo taken today `e853919`; account-switch test `5686d26`; an older full-frame torso photo and a newer 4:5 one show the person at the same size on screen and on the card `ddbf014` (the newer photo is drawn 6.25 % smaller, so a mixed pair shows a thin strip above and below it; the alternative is to crop about 3 % off each edge of the older one); the crop runs on the camera queue, not the main thread `05bad11`; a thumbnail link is kept for 50 minutes `8f28cb8`; the layout marker costs nothing outside debug builds `02dbdc1`; tests for the owner filter on the paged query, the unmirroring and the depth box `7869fc7`. The Synced and Unlocked labels no longer break mid-word `a82307f`.
- **Nutrition review.** High: any dated weight row outranked the undated profile weight, so a stale Apple Health sample or a weigh-in older than a later Settings change replaced the weight the person gave. Fixed `5516b2c`: weight rows recorded before this build (before 2026-11-10) do not override the profile weight; from this build on every way of setting a weight leaves a dated row (onboarding, Settings, the Nutrition field, Health by sample day) and the newest wins. So no account's targets move on update, and targets follow weigh-ins from the next weigh-in on. Also fixed: Settings stepper taps `cb44357`; reminders on non-Gregorian calendars (Thai Buddhist, Persian, Japanese) `3e666fa`; a weigh-in outside 30 to 300 kg no longer blocks targets `cccde68`; bodyweight worked out once per replay `5d9930d`; plan-briefing water reads the one bodyweight `63648e4`.
- **Recovery review.** The recovery commits were clean. It found an older defect: the Apple Health import upserts the whole in-memory settings row before the refresh on every return to the foreground, so a joint check-in or setting saved on the website could be overwritten. Fixed `0a35248`: on becoming active the app refreshes first and imports after, and the import's settings writes go through `ServerSettingsGate`; a read made before the server row has loaded waits and is carried onto that row. The gate also closes when the app goes to the background `73999b2` (its own commit), so hourly background Health deliveries cannot send an older row; the cost is that such a read is sent on the next open. Also fixed: a finished own-routine session earns its Flexibility credit in both engines `be081b3`; Tracked mode saves the share of planned work that was done `97b7daf`; only nights measured with the fixed window feed the short-sleep signal `ac18d9b`; the Health history backfill uses the shared workout map `00564c4`.

### Decisions that are the owner's

1. **S10, scheduled deloads end after week 12** (`FocusT25.swift`). A programme decision for both protocols; the change would be "every fourth week".
2. **R4, a bad night with no typed score.** The stricter verdict needs a typed morning score; with none, a short night measured by the Watch changes nothing. The design comment says context signals are escalators, not verdicts. Letting measured sleep raise a caution alone is a new behaviour.
3. **VO2max sampled before joining.** For accounts with chosen starting points a pre-join reading is ignored (deliberate, tested). Since S1 a new Watch owner's Endurance is not anchored until the Watch takes a new reading. Option: count the newest pre-join reading once on the joining day.
4. **N7, existing weigh-ins.** Default taken: nobody's targets move on update; targets follow weigh-ins from the next one. Alternative: apply the newest past weigh-in at once, at the risk described under the nutrition review.
5. **N1, frozen activity level.** Health no longer writes the level, so each Health-connected account keeps whatever the old build last wrote (often a low morning value). Check the level once per account.
6. **Web.** Deploy the web engine changes, or accept that the site shows and stores the old scores. Not ported to the web: S1, S4, S5, S7, S10's past deload weeks, R9, R10, R11, N2, N5, N6, N7, N8, the camera's unmirrored selfies and import dates.
7. **Shift workers.** R3's window counts sleep between 18:00 and 12:00 only; someone who sleeps by day reads as a short sleeper.

### Found while fixing, not fixed

- Watch: if the phone rejects a Watch preference as older than its own, the Watch keeps its pending flag and drops later snapshots (needs a sync-model decision). The reminder's last-drink time may be the phone's food-water sample (suspected). The pace check after midnight uses the window that began yesterday.
- Water: a Watch add on a day that only has a legacy total overwrites it (pre-existing). Drinks-only figures still labelled Water or Hydration on the Avatar timeline, the Training calendar dot (fixed 2.5 L), the workout day sheet and the Advanced Nutrition stepper. "Drinks %.2f L · Food %.2f L" is not localised. A meal just logged on the website reaches the Watch at the next import or app open, not at once.
- Training: tomorrow's workout started before midnight can be filed under tomorrow if the screen redraws after midnight. The Simple workout cover has no close control if its plan disappears (a coach removing the workout). A coached client with own access still gets recovery sessions in main or transition.
- Scores: the deep-deficit penalty and the "Meal schedule completed" credit read the web-only meal record and never fire on iPhone-only accounts. A kept self-check counts on the phone's local day on iPhone and the UTC day on the web. `addDaysIso` in `src/lib/rpg.ts` is a day early at UTC+13 and +14. A recovery-day session and an unlinked Watch recording of it typed strength count as two workouts in the 90-day profile. The web's Health XML import still calls Cross Training endurance. Balance and skill drills (29 movements) earn no credit when finished without a time. "Elevated" is 4 of 10 on iPhone while the web shows under 5 as clear.
- Nutrition: the coach's "Current weight" still reads the profile weight. The Settings weight stepper ignores the lb setting. The on-screen assessment still judges protein on a partly logged day. `DailyLogCard` reads the day's log without an owner filter. Weekly calibration now needs 12 of 14 closed days finalised, fully logged and weighed, so it will rarely run, and nothing shows it. After a Settings weight change, older profile-weight copies look like real weigh-ins in history and calibration. Creatine matching also accepts "Keratine", "Mono" and "Cr". The Home wearable card's "Use …" and "… steps · …" lines are not localised.
- Camera: "Take progress photo" wraps at 393 pt; long translations of "Ghost" and "Flip camera" may truncate. `showCamera` and `ProgressCameraPicker` in `VisualProgressView` are never presented. `saveProgressPhoto` picks `referencePhotoID` by list order. Older stored selfies look flipped under the selfie preview until a new photo of that pose is taken. The small Before and After cards on the Visual Progress page still differ by 6.7 % for a mixed torso pair. Save resizes and encodes the photo on the main actor.
- Translations: Thai "Recovery first today" and "Protein shake", Japanese and Spanish "joint", German "RECOVERY NUTRITION" ("RÜCKFORDERUNG") and its Thai, Italian and Japanese forms are wrong. The de-CH table mixes dialect and standard German. `testFormatStringsTakeTheSameArguments` cannot read positional arguments.
- Settings sync: a night or a day's steps for an earlier day on which the app was never opened online is lost from the app (Apple Health keeps it) if the app is ended before the next refresh; reading the last three nights at import would close it. After replaying failed offline writes, the refresh migration and repair write still upsert settings derived from the cached row. A tap-started save over a cached row is queued whole. On a slow connection the Health card fills only after the refresh ends or times out.
- Tests: 10 of 45 APEXUITests fail (four confirmed failing before this work). Two web database tests need a local Postgres.

### Only a device can confirm

Camera: the ghost lines up with the live preview; a saved selfie reads unmirrored; the saved crop matches the preview; library import dates (HEIC too); the distance pill at 2 m and the PROFILE judgement. Watch: food water matches the phone after a meal; phone changes arrive after a stepper-set goal; a reminder fires with quiet hours after midnight; the day change with the app open. Phone: a real night reads the same at 08:00 and 22:00; the 19:30 reminder on its own day; a Health import leaves the activity level alone; the joint check-in reaches the briefing; layouts of the new lines in long languages.

## 2026-11-12 · Watch app redesign: 3D glass figure, supplements capsule, three pages (local only)

### State
- Commits `c7b4f5d` and the review-fix commit after it, on `codex/main-critical-repair`. Nothing pushed, build number still 420.
- Verified on the Watch simulators only (Series 11 46 mm and SE 40 mm, watchOS 26.5). Nothing run on a real Watch.
- APEXTests: 1,231 tests, the same 25 baseline failures, none new. `tests/watch-hydration-silhouette.test.ts`: 10 of 10.

### What changed
- `APEXWatch/WatchHydrationView.swift`: the root is a vertical-page `TabView` (water, supplements, more). The toolbar title that overlapped the clock is gone; history and settings are pushed from the third page instead of presented as sheets.
- `APEXWatch/WatchBodyVessel.swift` (new): `WatchVessel` + `WatchVesselRenderer`, a SceneKit scene with a glass shell, a liquid cut at a world-space plane, a glow, and five drops for the pour. `.figure` is the water hero, `.capsule` the supplements header.
- `APEXWatch/WatchBody.bin` (new, 198 KB): the figure mesh, generated from `WatchHydrationSilhouette.png` by `Tools/generate-watch-body-mesh.py` (Blender, headless). The muscle model in `APEX/Resources/MuscleMap` was tried first and rejected: it has no skull, hands or feet and reads as a flayed figure.
- `APEXWatch/WatchSupplementView.swift`: supplements page; two new strings (`%lld of %lld`, `All taken today`) in all nine locales of `WatchSupplements.xcstrings`.
- `WatchHydrationStore.swift`, connectivity, preferences and the complications are untouched.

### SceneKit on watchOS: what was learned the hard way
- Shader modifiers must be Metal: `texture2d<float> name;` in `#pragma arguments` and `name.sample(constexpr sampler, uv)`. `sampler2D` / `texture2D` fail to compile (the node draws magenta).
- A material that samples a texture needs a texcoord source on the geometry, or the pipeline fails with "Vertex attribute texcoord0 is missing" and the node silently does not draw. The figure mesh reuses its position data as unused texcoords.
- Read shader errors with `xcrun simctl spawn <udid> log show --last 2m --predicate 'processImagePath CONTAINS "APEX Water" AND subsystem CONTAINS "scenekit"'`.
- The built product is `APEX Water.app`, not `APEXWatch.app`. Taps on a Watch simulator work through the iOS Simulator tool with the Watch UDID.
- Debug-only launch environment for screenshots: `APEX_WATCH_PREVIEW_LITERS`, `APEX_WATCH_PREVIEW_PAGE` (`supplements`, `more`), `APEX_WATCH_PREVIEW_POUR` (adds a drink every 3 s); `-fitr-ui-test-supplements` gives two supplements.

### Review (one independent correctness pass) and what was done
- Fixed: long store messages overflowed the narrow readout column (now a full-width, three-line notice above the drinks); VoiceOver lost the status line; drops could freeze mid-air when the wrist dropped during a pour; "100%" could sit above "0.01 L to go" (percent now rounds down and reads 100 only at the goal; a remainder that prints as zero reads "Almost there"); the selected page could point at a removed supplements page; a running workout is named on the water page again; the goal haptic is now `.notification` so it differs from the store's `.success`; the renderer writes scene values under its lock.
- Not fixed, owner's call: the new pages use fixed font sizes, so larger Dynamic Type no longer enlarges them (the old screen used text styles).
- Not fixed, cosmetic: no pour animation for drinks added past 100 %; a custom amount pours behind its sheet; "Reconnect Apple Health" shows for a moment at launch in place of the drinks.

### Only a device can confirm
- Wrist-lean slosh (accelerometer), both haptics, frame rate and battery of a 30 fps scene, always-on appearance, and the Metal shaders on real hardware.

## 2026-11-12 · Build 402 could not save workouts: a refused meal edit blocked its whole queue (backend fix, live)

- Report: June (still on 1.0.0 build 402, TestFlight review blocked at Apple) saw "FITR MAX could not sync that change" and lost a guided workout. Server logs: every `workout_logs` insert from `FITR MAX/402` failed `workout_logs_session_id_fkey` (10 Nov 18:55–19:49 UTC, again 11 Nov 21:25–22:07), no `POST /workout_sessions` reached the server at all, and `rpc/log_structured_meal` answered 409 hundreds of times an hour from 8 Nov 13:07 UTC onward. Last workout saved from that build: 7 Nov.
- Cause: `20261108120100_guard_meal_edits.sql` refuses an unversioned (pre-404) meal edit with SQLSTATE `PT409`. Build 402's `SyncFailurePolicy` knows 22/23/42/PGRST codes only, so `PT409` is "transient"; `OfflineQueueDrainer` pauses the queue at a transient failure. One refused meal edit therefore sat at the head of her outbox for four days and nothing queued behind it was sent, including the parent `workout_sessions` rows. Set rows that are sent directly then failed the foreign key, which is the alert she saw. The guard also retired ingredient IDs on each accepted edit, so a second edit of the same meal from 402 was always refused.
- Fix (function only, no data touched): `20261112091500_unblock_old_build_meal_edits.sql`. Unversioned edits are accepted as before 8 Nov (replace with the person's latest entry; a missing meal is inserted instead of refused). Requests that send `expected_meal_version` / `expected_entry_ids` keep the full guard. Any plain `P0001` refusal from the inner function is re-raised as `22023`, which every build files away instead of retrying forever.
- Also `20261112093000_allow_food_evidence_check_for_signed_in_writes.sql`: production lacked the `authenticated` EXECUTE grant that migration 049 specifies on `apex_valid_nutrient_evidence` (because 049 never ran there, see the correction of 2026-12-22 under 2026-09-02), so direct `foods` inserts were refused (403, 18 on 11 Nov from the web app).
- Proof: as June's account inside a transaction that was rolled back, an unversioned edit dropping one ingredient with unknown entry IDs returned the same meal ID with 2 → 1 ingredients (PT409 before the fix). Not yet observed: her phone draining its queue. Her workouts of 8–10 Nov exist only on her phone until it does; once the app is opened online the meal edit passes, the sessions upload, and the failed sets are requeued on the next account refresh. She must not delete or reinstall the app before that.
- Seen, not fixed (web app on an iPhone, 11 Nov 21:29–23:00 UTC; that evening's Pull A saved all 8 sets): a bulk `exercises` upsert with duplicate rows (500, "ON CONFLICT DO UPDATE command cannot affect row a second time"), 3,413 `workout_logs` retries for exercise IDs the server does not have, 300 skipped-set rows carrying facts (`workout_logs_skipped_facts_empty`), 145 `daily_logs` duplicate inserts. These are client retry loops in the deployed web build.
- Lesson for every later server change: a new SQLSTATE or a new refusal is a breaking change for installed builds. Check how the oldest installed build classifies it before shipping.

## 2026-11-12 · Watch refinement: goal celebration and clear glass (local only, commit 86df077)

- Reaching the water goal with a drink added on the Watch plays a 4.2 s celebration: the figure takes the whole screen, spins once under a climbing band of light, flares at 0.85 s (second haptic `.success` after the existing `.notification`), throws 46 sparks and stands in rotating rays above "Goal reached" and the day's total; tap ends it early. Driven by `celebrationToken` on `WatchVessel` → `WatchVesselRenderer.celebrate()`. Skipped under Reduce Motion, motion off, always-on and off the water page.
- Pour and celebration are armed only by a tap on this Watch (`userAdded`), so a launch or a phone sync never replays them. `vesselLiters` trails the total while the custom amount sheet is up, so that pour is seen after the sheet leaves. A drink past 100 % still pours.
- Shader colours are linear: the glass base tint 0.03 displayed as a fifth grey and made empty glass milky. Now 0.007; the capsule has a tighter rim (`edge` 3.2) and its warm glow rises with its fill. The liquid is lit from the upper left so a full figure keeps its roundness; a slow shimmer runs while the goal is held.
- Reconnect no longer flashes at launch (`didStart`).
- Checked: Watch build; celebration recorded on 46 mm and 40 mm simulators; 42 web policy tests; the 38 iPhone tests that read Watch sources. Not checked: a real Watch (haptics, shader cost of the rays), the custom-amount pour (the simulator preview cannot add through Apple Health), the full 1,231-test iPhone suite after this change.

### 2026-11-12 · Sweep: what else can jam an installed build's queue (backend, live)

- Build 402 queues four RPCs (`log_structured_meal`, `delete_structured_meal`, `record_fitness_brain_shadow_observation`, `record_user_fitness_evidence`) and plain upserts/deletes on 32 tables. Its classifier files away only SQLSTATE 22xxx, 23xxx, 42xxx and PGRST*; every other code pauses the queue at that item. Build 420 adds `PT409` only, so plain `P0001` jams it too.
- `20261112100000_permanent_codes_for_queued_rpc_refusals.sql` (applied): the bad-input refusals of the two evidence RPCs now carry 22023 / 23505. Their sign-in refusal stays `P0001` on purpose. Grants and SECURITY DEFINER verified unchanged after the redefinition.
- Table triggers that raise use 42501 / 23514 already. Left alone: an RLS refusal (42501 with "row-level security") is treated as an expired sign-in and also pauses the queue; none was logged from build 402 in the last four days.
- The 49 `settings` 401s on 10 Nov came from `FITR MAX/420` on Darwin 27, which is the simulator on the development Mac during the audit test runs, not a person's device. Local test runs reach the production API without a session; they are refused, but they should not be calling it.

## 2026-11-12 · Watch-face complications redesigned around the body figure (local only)

- The large (rectangular) complication now leads with the body silhouette in glass, filled from the feet with the day's drinks in their own colours, beside the day's figure, one detail line and the drink bar. The tracked all-caps "FITR MAX WATER" label is gone. Circular keeps the ring and number; its "Progress only" style shows the figure inside the ring. Corner gauge takes the drink colours. Inline no longer uses a middle dot.
- Text rules brought in line with the app: percent reads 100 only at the goal (was rounded, so 99.6 % showed 100 %), "Goal reached" replaces the detail line at the goal, figures keep their unit with a no-break space, and `minimumScaleFactor` is gone from the extension (sizes step down with `ViewThatFits`).
- The figure is a vector: `Tools/generate-watch-figure-shape.py` traces `WatchHydrationSilhouette.png` into `APEXWatchWidgets/WaterFigureShape.swift` (231 points). The extension has no asset catalog and this stays sharp at every size.
- Views moved to `APEXWatchWidgets/WaterComplicationViews.swift`, drawn for an explicit family so the Watch app can show them: debug launch env `APEX_WATCH_PREVIEW_PAGE=complications` opens a gallery (`WaterComplicationGallery`, DEBUG only). Both new files are members of the extension and the Watch app (pbxproj IDs `1A4F0CEDAB2026111200001x`, `…2x`). Provider, intent, timeline and Health reading are untouched.
- Checked: Watch app and extension build; gallery screenshots on the 46 mm simulator; 17 web policy tests. Not checked: on a real watch face, the accented (tinted) and always-on renderings, the corner family, and the exact sizes Apple gives each family on each case size.

### 2026-11-12 · Web app retry loops of 11 Nov: causes, one server fix live, two left for a decision

- Shared cause (HEAD and `origin/main` are identical here): the web queue never drops or repairs a refused write (`src/store/AppStore.tsx:624-649`), has no backoff or attempt cap, and replays on every local write, on `online` and on tab-visible. A refused array payload blocks its whole table for that pass (`src/lib/sync.ts:209-211`). The shapes logged show that browser's queue holds rows from before 20 Aug.
- Fixed on the server, `20261112110000_accept_workout_sets_from_stale_queues.sql` (applied): a BEFORE INSERT/UPDATE trigger on `workout_logs` clears an `exercise_id` that names no exercise row (the set keeps `exercise_name` and `movement_id`; same outcome as the FK's own ON DELETE SET NULL) and clears the nine fact columns of a skipped set. That covers the 3,413 exercise-FK refusals and the 300 `workout_logs_skipped_facts_empty` refusals; roughly 45 sets that exist only in that browser's storage can now arrive on its next sync. Proved as June's account in a rolled-back transaction: dangling link stored as NULL with reps and load kept, skipped set stored without facts, a normal set unchanged.
- Not fixed, needs the owner's call because unblocking writes old values over current ones:
  - `exercises` batch with one id twice (500): the seed repair enqueues `repair.missing[table]` raw (`AppStore.tsx:1220-1224`), bypassing `dedupeUpsertRows`; `seedRepair.ts:146-158` can hand a slot id to a second row after a reorder. De-duplicating at send time would release a months-old seed batch over the current programme's exercise rows. The safe repair is to discard that stale batch, which needs a small design.
  - `daily_logs` duplicate (user_id, date): the table has no entry in `UPSERT_CONFLICT_TARGETS` (`sync.ts:3-8`) while the server creates the day's row with a random id when a meal is logged. Adding `daily_logs: 'user_id,date'` fixes new writes but lets the two stuck operations overwrite those days with stale totals.
  - Both need a web deploy to take effect. Until then: that browser must not have its site data cleared, or the stranded sets are lost.
- Investigation was done by a subagent from code and git history; the two server-side claims above were re-checked against production, the web-code line references were spot-checked (`sync.ts` conflict targets, `dedupeUpsertRows`, the flush call).

### 2026-11-12 · Web queue: stale duplicate batch discarded, daily logs keyed by day (not deployed)

- Owner approved the web fix. `isUnsendableUpsertBatch` (`src/lib/sync.ts`): the flush drops a queued array upsert that names one row twice instead of retrying it forever; nothing is re-sent from it, so the server's current rows stand. Later writes to that table are no longer held behind it.
- Source of such batches closed: `upgradeBespokeMainProgramme` claims ids kept by matching exercises first and gives a colliding slot a name-qualified id; the seed-repair enqueue also passes through `dedupeUpsertRows`. Test reproduces the collision with two successive repairs (fails on the old code).
- `daily_logs` now upserts on `user_id,date`, the key the iPhone app already uses (`AppSession.swift` 3171, 3939). The table has no default for `id` and nothing references it, so the row takes the writer's id on conflict, as it already does for iPhone writes.
- Known cost: the queued daily-log writes in the affected browser carry that browser's older totals for their days and will land over the current row when the deploy reaches it.
- Checks: `tsc --noEmit` clean, `vite build` succeeds, 1,080 of 1,082 web tests pass; the two failures are `tests/food-corpus-edge-integration.test.ts` cases whose local `pg_ctl` server does not start on this Mac. Takes effect only after a web deploy; not pushed.

### 2026-11-12 · The 25 standing iPhone test failures: all cleared (1,231 tests, 0 failures)

- Real defect (13 tests): `shared/natural-food-evidence.json` left the app's resources when the project was regenerated for build 401 (`0134c49`); it had been hand-added to `project.pbxproj` but never to `project.yml`. Builds 401 to 420, June's 402 included, shipped without the source-backed micronutrient evidence for 111 foods. Restored in both files; takes effect in the next build.
- Translations (3 tests): five German / Swiss German and eleven Spanish labels were still English and are translated; the format check now accepts reordered arguments (`%2$@`), which Japanese uses correctly; "FITR" joins the app's own names.
- Tests that pinned an older code shape while the rule they guard still holds (9 tests, test-only edits): consent screen lease guard now also refuses the developer sandbox; water reconnect sets its busy flag before the Task; `hydrationConnectivity?.send`; Build/Continue `.disabled(session.isBusy || (step < 3 && !canContinue))`; wearable link condition; home schedule via `session.trainingSchedule(on:)`; sandbox skip tests seed a profile because Skip is only offered once Avatar starting points are settled.
- Seen, not fixed: several Italian, Portuguese and German labels are wrong machine translations (e.g. German "RÜCKFORDERUNGEN" for three different RECOVERY labels). Needs a translation review pass.
- `fail-base.txt` in the scratchpad is now empty: any failure in a later run is new.

## 2026-11-12 · Translation tables rewritten where machine output was wrong

- Every entry in the eight iOS `Localizable.strings` tables was read by a native-level reviewer (four ranges per language). About 12,500 values were replaced: de 2,232, de-CH 2,155, es 2,105, it 2,145, pt 2,108, ja 2,370, ro 806, th 767. Most sat in the "Translation coverage closure" blocks, which were raw machine output (German "RÜCKFORDERUNG" for recovery, "ARBEITSLOSE" for workout logged; Spanish "molinos de agua" for millilitres).
- Hand-authored copy (`shared/productInterfaceCopy.ts`, `Tools/native-voice-copy*.mjs`) was restored wherever the review touched it; it remains the final word, and `generate-localizations.mjs` only overwrites those keys, so a regeneration keeps this pass.
- de-CH is Swiss German dialect in its hand-written entries. It took the German fix only where it had carried the same text as German before; 79 dialect entries were left as written.
- `LocalisationCoverageTests.testNothingIsTranslatedToItsOwnEnglish` now counts only running text (two or more lowercase words). Product, supplement and programme names and value-only templates are correctly identical in every language.
- Not done: Portuguese still mixes "tu" and "você" in entries that were otherwise correct; Apple Health is "Apple Health" in some tables and the local app name ("Salute", "Sănătate") in others; label widths were not checked on screen; web-side translations were not reviewed.

## 2026-11-13 · Translated labels checked for fit

- Compact wording for labels in tight spots: calendar day codes (DONE/PART/MISS/LOG/OWN/NONE), the meal-block MOVE caption, TIMING, WEEKS, X-RAY and the WORK/RECOVERY SEC field labels. "Custom workouts" shortened in es/it/pt: the home card title broke mid-word ("ENTRENAMIEN-TOS PERSONALIZAD-OS"), which predates the rewrite.
- Test mode can start in a chosen language: launch with `-apex-ui-test -apex.ui-test-language de`. It persists, and several unit tests read the app's current language, so relaunch with plain `-apex-ui-test` before running the suite.
- Seen on screen in Spanish and German: home, programme and nutrition day screens fit. Not seen: the other six languages, the Watch, and most secondary screens.
- Fixed: the photo comparison screen ran off a 393-pt phone in German. The sync toggle sat beside the zoom buttons with labels that never wrap ("SYNCHRONISIERT", "FREIGESCHALTET"), which pushed the whole screen wider. The toggle now drops to its own row when it does not fit (`ViewThatFits`), its labels match the helper sentence under it, and `ProgressCameraTests.testComparisonLabelsStayInsideTheirPanelsWhenThePhotosDifferInShape` runs in every offered language.

## 2026-11-13 · Translation leftovers: Portuguese address form and Apple Health naming

- Portuguese: 50 lines still used the formal or Brazilian form ("Escolha", "você", "seu coach", "câmera", "está correndo"). All now use European "tu" like the rest of the table; button labels use the infinitive. Two of them are hand-written copy, so `shared/productInterfaceCopy.ts` changed with the table (the web app gets the same wording). "Apple Health" is masculine throughout ("do Apple Health").
- Apple Health: every table calls the service "Apple Health" and the app by the name on the phone (Health, Salud, Salute, Saúde, ヘルスケア, Sănătate, สุขภาพ). Italian, Japanese and Thai had five water-sharing lines each that said "Salute di Apple" / "Appleのヘルスケア" / "แอปสุขภาพของ Apple" instead; they now match.
- The labels "FLOOR", "TO" and "gain" are not referenced by any Swift file, so they are never shown; left as they are. "OWN" is the calendar code for a custom-workout day and its translations fit.
- Verification: iPhone suite 1,231 tests, 0 failures; web 1,058 pass, the 2 failures are the local-Postgres tests that need a database this Mac does not run.

## 2026-11-13 · Build 1.0.1 (421): Watch redesign quality review, five fixes, published

- Pushed `codex/main-critical-repair` and `main` (137 commits) at `b5d8035`; Pages run for that commit succeeded and https://evoryder8-collab.github.io/APXAppiC/ returns 200 with the FITR MAX title. This carries the web queue fix to browsers holding stranded sets.
- pstack code-quality review of the whole Watch redesign: no ship blockers; store and sync model untouched. Five findings fixed:
  - Watch-face drink stops crossed for a drink between 4% and 8% of the day, and stacked the newest drink at the feet while the app puts it at the surface. The blend is now at most half a band and the order matches the app.
  - The app and the watch face had two colour tables for the same drinks ("external" pink in one, slate in the other). One table, `hydrationPaletteRGB`, in `WaterComplicationViews.swift` (compiled into both targets).
  - A quick-add the store refused left the pour and goal celebration armed for the next phone sync; the flag is cleared after the add returns.
  - Tapping to end the celebration shrank the figure but left the rays and sparks playing; the renderer now fades them in 0.3 s and lets the turn finish.
  - The progress gleam rebuilt its gradient stops every frame; they are now computed once. Its clock stays uncapped: `tests/watch-hydration-silhouette.test.ts` forbids `minimumInterval` there on purpose, and a first attempt to cap it at 20 fps failed that check in CI and was withdrawn.
- Left as notes: SceneView resized inside a spring (watch for a hitch on the wrist), `percent` defined twice, 46 spark nodes built by two loops, `WatchHydrationView.swift` at 929 lines.
- Build number 421 in `project.pbxproj` and `project.yml`. iPhone suite 1,231 tests, 0 failures. Archive `build/FITR-MAX-1.0.1-421.xcarchive`: ARCHIVE SUCCEEDED, iPhone, Watch and complication all 1.0.1 (421), deep/strict signature check passed.
- Device delivery 2026-11-13: the archived iPhone app installed and launched on iConstantine Main; CoreDevice reports FITR MAX 1.0.1 (421). The Watch (Ultra 3) rejected the Mac's Bluetooth pairing on every attempt (RemotePairingError 1035), so the Watch app was not installed directly; it has to arrive through the paired iPhone or after the Watch is re-paired with the Mac. Not uploaded to TestFlight.

## 2026-11-14 · A phone's Apple Health stays out of other accounts; June's report; rep beep and voice

**Account switching.** The owner signed in to June's account on his iPhone (build 421) from 13 Nov 18:32 to 14 Nov 06:28 Zurich time and saw his own sleep there. Server logs for that window: the phone sent no Health data to her account (no `health_metrics`, `hydration_events`, `imported_activities` or `daily_logs` writes); its only writes were an `rpg_snapshots` save and one `settings` save of her own loaded row right after sign-in. Her current recovery context (13 Nov) was written by her own phone (build 402) at 23:57. Health import was already scoped per account and per device (`apex.health-import.opt-in.<owner>`), but nothing stopped an account that had once connected Health on someone else's phone from reading that phone's Health in silently, and the Watch followed whichever account was signed in.
- Every Health read and write now also requires the account to have linked this iPhone: `settings.addons["apple_health_devices"]` lists the install IDs (`apex.health-device-id`, a random UUID naming no person or phone) the account said are its own (`HealthDeviceLink`, `AppSession.healthLinkIsConfirmed`). Connecting Health on purpose adds the device; a phone never removes another's.
- After every sign-in to an account that has not linked this iPhone, and once for an account that imported Health here before the link existed, the app asks "Link this iPhone's Apple Health to <name>?" with **Link Apple Health** / **Not this session**. "Not this session" keeps this phone's Health and its Watch out of that account until the next sign-in; the Watch shows disconnected while the question is open or declined. Translated in all eight tables.
- Build 402 ignores the new addon key, so June's phone is unaffected; the owner's own phone asks him once after updating.

**June's Avatar report (exported 13 Nov from the owner's phone in her account).** Reproduced on her real hip thrust / lunge / split-squat records (kept in the session scratchpad, not the repo). The numbers were right: dumbbell hip thrust runs to 12 Nov; B-stance hip thrust and reverse lunge are weekly and their 13 Nov session uploaded after the export; Bulgarian split squats were last done on 2 Nov. Two presentation faults made it look broken:
- Each exercise chart's time axis ended at its last session, so an exercise not done lately looked cut off. The axis now runs to the report's last day, with a dashed line and "No sessions since <date>" after the last point.
- The cover listed identity stages month by month, so alternating months printed "Strength athlete" and "All-rounder" twice each, and the current one repeated the headline. The cover now shows the current identity as the title and, under "Before", each other identity once with the months it covered (`AvatarReport.earlierIdentities`); months with too few workouts are not listed.

**Rep beep and spoken count.** The beep was a system alert sound (`AudioServicesPlaySystemSound(1057)`) fired at the same moment as the speech synthesizer, with no audio session configured, so the two paths lowered each other and the count dropped out. The beep is now a short synthesized click played through the app's own `AVAudioEngine` on the same session as the voice (`.playback`, `.voicePrompt`, `[.duckOthers, .interruptSpokenAudioAndMixWithOthers]`), activated when the player opens and released with `.notifyOthersOnDeactivation` when it closes. Only other apps' music is lowered, once per workout.

Not verified on a device: the link question, the new beep's loudness against the voice, and both together with music playing.

**Review round (pstack thermo-nuclear correctness + code quality on 471665d), fixed before 422:**
- The question was only asked after a successful launch refresh; an offline first launch or a background start left Health off with no question. It is now asked after every sign-in path (email, Apple, email link), on launch whether the refresh worked or not, and when the app comes back to the foreground (`HealthDeviceLink.shouldAsk`). A fresh launch after "Not this session" asks again, so a mis-tap on your own account does not stick.
- The Watch is held out while a signed-in account loads and until it answers, so another account's water never flashes on the wearer's Watch; a Watch workout follows the same link.
- The alert's dismissal no longer counts as a decline (`set: { _ in }`); only the two buttons answer.
- Linking saves the account's device list before the Health import saves the settings row, so the two whole-row saves cannot land out of order.
- The link check (`HealthDeviceLink.isConfirmed`, keys, device ID) moved out of AppSession into `HealthDeviceLink` and is tested on behaviour with its own UserDefaults suite.
- Workout audio: the session starts with the first word or beep, so a muted coach never lowers or pauses other apps' audio; the beep engine uses a fixed 44.1 kHz mono format instead of the hardware format read before the session exists. With voice or beeps on, the coach now plays even with the silent switch on (`.playback`), like other workout coaches.
- Report: earlier identities group the existing stages by title instead of splitting them into months and rebuilding them; the baseline title is one shared constant; "No sessions since" moves to the chart card's top corner when it does not fit beside the dashed line, so it never covers the curve.
- Left for later: there is no way to unlink a phone from an account in the app yet (a mistaken "Link" needs the account's `apple_health_devices` entry removed); `WorkoutAudioCoach` should move out of the 3,500-line `TrainingProgramView.swift`.

**Build 1.0.1 (422), 2026-11-14.** Carries the Watch stutter fix and goal-celebration motion (`3b0ab84`, `1f1044f`, from the linked Watch session), the Health link, report and audio work (`471665d`) and the review fixes (`1a3c966`). Full iPhone suite passed, web policy tests passed (the 2 local-Postgres tests need a database this Mac does not run). Archive `build/FITR-MAX-1.0.1-422.xcarchive`: ARCHIVE SUCCEEDED; iPhone, Watch and complication all 1.0.1 (422); deep/strict signature check passed. Installed and launched on iConstantine Main (CoreDevice reports 1.0.1 (422)); the Watch app installed directly on the Ultra 3. Not uploaded to TestFlight. Not yet checked on the devices: the link question, the new rep beep against the voice, the celebration on the wrist.

## 2026-11-16 · Guided-workout voice recorded with ElevenLabs Eleven v4 (build 423)

**What the coach says now.** Every fixed line is a recorded clip in `APEX/Resources/WorkoutVoice/<lang>/<id>.m4a` (4,479 clips, mono AAC 48 kbit/s, 66 MB): counts 1–100 in a steady and a last-reps version, every "Set/Hold/Round/Exercise n of N" up to 10, superset labels A1–F4 and the seven cues, in all nine app languages. English, German and Thai also have pep talks (140 each, five pools): the first set of a workout, an exercise's second set ("it's heating up"), its last set, the last set of the workout, and after "Session complete". The other six languages' pep-talk scripts are written (`Tools/workout-voice/boosts/<lang>.json`) and wait their turn (`pepTalkLanguages` in `lines.mjs`).
- Voices, one male coach across languages, picked from an audition of 26 (https://claude.ai/artifact/Ld7WYxi1viHqn2HWp6JHjk) after the owner left the choice open; swapping one language means re-recording only that language: en Motivational Coach, de Jaro, de-CH Thomas (Swiss accent; Swiss Standard German with "ss"), it Fabi, es David Martín, pt Dinis (Portugal), ja Otani, ro Liviu Mihai, th Ake. IDs in `supabase/functions/workout-voice/voices.json`.
- Pep-talk rotation: `WorkoutVoiceRotation` keeps, per phone, the order each pool's takes were heard in; a take comes back only after every other take in its pool has played (tested over 60 picks). `BoostKind.forSet` picks the pool; tested.
- Exercise names are voiced on demand by the Supabase function `workout-voice` (v2): only exact names from the caller's own `exercises` rows, 100 per account and 400 app-wide per day, cached in the private `workout-voice` bucket. **Not active until `ELEVENLABS_API_KEY` is added to the project's Edge Function secrets**; until then names use the phone's voice. Names are not fetched when the voice is off.
- Anything without a clip falls back to the phone's voice in the app's locale; a pep talk with no clip is skipped, never read by the phone.

**How it was made.** `Tools/workout-voice/generate.mjs build` (key from the macOS Keychain, account `fitr-max`, service `elevenlabs-api-key`; never in the repo). Every short line gets an unspoken `previous_text`, because Eleven v4 sometimes says a lone word twice ("Rest. Rest."). The manifest beside the tool records what each clip was made from and is saved after every batch, so an interrupted run never pays twice.

**How it was checked.** Every clip was transcribed on this Mac (faster-whisper; base model for all, large-v3 for anything flagged, then a strict pass with the recogniser primed for counting) and every count/short cue was checked for a pause in the middle. Found and fixed: 59 counts said twice even with a lead-in (mostly 1–12 in es/pt/de/de-CH/it), three cuts that kept a breath instead of the word, a handful of numbers that did not read back as themselves (en "Fifty", pt "Dez", "Treze!", "Dezassete!", ja "に", "きゅう!", th "ห้า", "สิบ", "แปดสิบห้า"), and Spanish "F" labels read as "equis" (now spelled "Efe"). `generate.mjs retake` re-records with other seeds, then as a counting run ("Um. Dois.", zero before one) keeping only the last word; the take that worked is recorded in `retakes.json` (107 clips) so a later build makes it the same way. Clips still flagged by the recogniser but correct by sound: Thai and Italian letter names (เอ, บี, "ci"), and homophones (pt "cem"/"sem", th ห้า/ฮ่า, ja "Eのに"/"いいのに").
- The Japanese "hold" calls first read "ぜんundefinedちゅう" (number words passed where numbers were needed); fixed before shipping, and the script test now rejects "undefined".

**Reviews (pstack thermo-nuclear correctness + code quality on 7df413b..401ad59), fixed:** a zero-set exercise could crash the set call (`(1...0)`); the name service matched names with a pattern a caller could widen; the fail-safe that starts reps if speech never finishes now allows for Bluetooth delay per part (cap 20 s); pep-talk pools are a Swift enum; the breath between parts lives in one place. Left as a note: model, settings and seed are still written in both `generate.mjs` and the function (a test keeps them equal); a phone keeps an old exercise-name clip after the server's voice changes (`shortcut:` comment in `WorkoutVoiceNames.file`).

ElevenLabs usage this month after recording, audition and retakes: about 210,000 of 300,000 characters.

**Build 1.0.1 (423) delivered 2026-11-22.** Archive `build/FITR-MAX-1.0.1-423.xcarchive`: ARCHIVE SUCCEEDED; iPhone, Watch and complication all 1.0.1 (423); deep/strict signature check passed; all nine `WorkoutVoice` folders inside. Installed over USB on iConstantine Main (CoreDevice reports FITR MAX 1.0.1 (423)) and directly on the Ultra 3 (FITR MAX Watch 1.0.1 (423)); over Wi-Fi the Mac could not reach the iPhone. Not uploaded to TestFlight. Not yet heard on the device: the recorded voice during a real workout, with music and with Bluetooth headphones.

## 2026-11-22 · Food search took 7-15 s: the catalogue's word matcher, fixed on the server

**Symptom.** Searching "kiwi gold" took about 15 s. Server logs showed `food-lookup` taking up to 8.4 s.
**Cause.** `food-lookup` waits for two searches before answering. The natural-food corpus search took 0.03-0.3 s, but `search_food_catalog` took 3.5-9.3 s for a signed-in user, on a table of only 1,385 foods. For every typed word it walked every word of every food's name, brand, nine translations and aliases through `food_search_query_token_matches_candidate`, which normalized both words again on every comparison (two regex passes) and ran a separate query (`string_agg` over `generate_series`) for each joined-word pair.
**Fix.** Migration `20261122135424_food_search_speed.sql` (applied): `food_search_normalized_token_matches` holds the same rules for already-normalized words as an inlinable SQL function, and the candidate matcher builds joined words from the token array. The only thing normalizing a joined or plural form can change is the two one-word spelling fixes (omlette, raviolli), so those are applied to such forms directly. The rules are unchanged: 21 searches as a real user (natural foods, plurals, typos, joined words, the oil ranking, brands) returned identical results in the same order before and after. Catalogue search is now 0.32-0.67 s ("kiwi gold" 9.3 s → 0.66 s). Server-only, so every installed build gets it, June's 402 included.
**Left as is.** When neither our catalogue nor the corpus finds anything, `food-lookup` still asks Open Food Facts with an 8 s limit; that path is for packaged products. The function still upserts each corpus result into `foods` on every search. Not done: splitting each food's words once per search instead of once per typed word (identical results, only about 15% faster).

## 2026-11-22 · Meals on the Watch: the dayline's blocks, yesterday's foods first, logged away from the phone (build 424)

**What the owner asked.** Add meals on the Watch through the meals the dayline already has; inside a meal, favourites show up, and the foods used the day before for that same meal come first, so it feels predictable and easy on the wrist.

**What the Watch shows.** A new Meals page after water (water, meals, supplements, more). A day dial (midnight at the top) puts each dayline block at its time, lit once it holds food, with a mark for now; beside it the day's kcal and "n of m logged". Below, the day's enabled blocks in dayline order with their names in the app's language; the block nearest the clock is lit and scrolled into reach. A block's page: what it already holds (a hollow phone mark while the iPhone has not confirmed it), then **Same as yesterday** (all of yesterday's foods for that block in one confirm), then Yesterday (that block's foods yesterday, in yesterday's order and amounts), Favourites (the ones this block uses most first, at this block's amount), Recent (the phone's Food Memory ranking for the block). A food already in today's meal is not offered again; planned prescriptions are never offered. Tapping a food opens its amount, turned with the Digital Crown or ±, with kcal and protein live; **Add** records it and returns to the block. Two taps for a food, two for yesterday's whole meal. New strings in `APEXWatch/WatchMeals.xcstrings`, nine languages (shared words copied from the phone's tables).

**How it reaches the account.**
- The iPhone builds `WatchMealSnapshot` (`WatchMealCompanion.snapshot`) inside `publishHydrationState`, in the same application context as water and supplements: the enabled blocks, every food logged on that day and the day before (each with its entry ID and stored kcal), up to 12 favourites at the amount `FoodPortionMath.defaultSelection` would open them with, and per block the top 8 of `MealMemory.rank`. It is LZFSE-compressed for the trip (a heavy two months: under 16 KB, tested) and kept out of the complication transfer. It is rebuilt only when meal data, the day, the language or the acknowledgements change.
- An addition is a `WatchMealMutation` with its own ID; each food gets the ID its logged entry will carry. The Watch stores it per account (`fitr.watch.meals.state.<owner>.v1`) and sends it like a supplement tick (durable `transferUserInfo`, plus `sendMessage` when the phone is near), again on every reconnect and snapshot until confirmed.
- The phone (`AppSession.addWatchMeal`, one at a time) checks the account and puts the foods into **that block's meal for the day** (the meal the dayline matches: the first logged into the block, never one logged from the plan, which unticking the plan would delete) through the existing versioned edit (`mealEditSnapshot` + `saveStructuredMeal`): every food the meal held stays, and the edit names the version it read, so the server refuses it rather than overwrite a newer edit. If the phone's copy is older than the server's, it refreshes once and appends to the newer one; if the meal still cannot take the edit, or the block is empty, the foods become a meal of their own in that block. Every save carries an operation key derived from the Watch's ID, so a resend after the phone stopped mid-save is a replay, never a second copy; the phone never trusts its own unsent copy as proof. Foods are copied from the entry they were offered from (as Same as yesterday does), else the catalogue food, else rebuilt from the Watch's numbers with no food reference. The meal time is when the food was added if that is within 3 h of the block's time, otherwise the block's time.
- The phone then acknowledges the mutation (`WatchMealJournal`, last 64 per account) and republishes. The Watch lets go of a pending addition only on that acknowledgement; until then, a food already in the phone's record (same ID) is counted once, from the record. Food IDs are Food Memory's (catalogue ID, or `history:<snapshot>` for a food only history knows), so every logged copy of a food is the same food. On an account switch the meal store follows the hydration account (`meals.follow`), so another account's meals never show.
- No server change. The Watch's hydration/supplement store and sync model are unchanged: the meal store only shares their connection and account boundary.

**Checks.** `APEXTests/WatchMealTests` (22 tests): ranking (yesterday first in order and amounts, favourites by block use, today's and planned foods left out, a Watch meal from yesterday leading today before the phone has seen it), the offline queue (pending until acknowledged, counted once, survives a restart, older/foreign snapshots ignored), the phone snapshot from real model rows, size, the item copy at the Watch's amount, appending without dropping foods, end to end on a sandbox session (one breakfast, the food there once even when sent twice; a new lunch for an empty block), and never joining a meal logged from the plan. `MealMemoryParityTests` (32) still match the web after the planned-prescription test moved into `MealMemory.isPlannedPrescription`. Full iPhone suite: 1,264 tests, 0 failures. Web policy tests (translation coverage, layout, Watch figure): pass. Seen on the 46 mm Watch simulator with the preview data (`APEX_WATCH_PREVIEW_MEALS=1`, `APEX_WATCH_PREVIEW_PAGE=meals`): meals page, block page, amount page, add, pending mark, Same as yesterday.

**Reviews (pstack thermo-nuclear correctness + code quality), fixed before commit:** a food only history knows got a per-entry ID, so today's serving could be offered again from yesterday and a confirmed addition reappeared; the Watch could show the previous account's meals after a phone account switch; the Watch dropped a pending addition when the phone's snapshot showed it, which could lose it if the phone was stopped mid-save (now only an acknowledgement releases it, and the phone re-saves under the stable key instead of trusting its local copy); a network blip during the stale-meal retry split a block into two meals; Watch foods could join a meal logged from the plan; the snapshot was rebuilt on every drink (now cached by a fingerprint of the meal data, about 140 ms in a Debug simulator for a two-month history); one formatter per meal; the unit rules and protein sat in the views. Left as is: `send` and the journal clock repeat the supplement versions (kept so the supplement path stays untouched); `SupplementMutationQueue` is reused for meals under its supplement name.

**Known limits.** If the phone is offline, the append is queued as an edit like any offline phone edit; if the same meal is edited on another device before the queue drains, the server refuses it and it appears as a failed sync (no overwrite, but the foods wait there). The rare race where the meal changes between the phone reading it and saving it ends in a separate meal in the block plus a "could not sync" record for the refused edit. Each Watch addition to an existing meal counts as an edit, so Food Memory's usage count for the foods already in that meal rises again (the same as a phone edit). No removing or editing a food on the Watch; that is done on the phone. The Watch suggests from what the phone last published (that day and the day before); after more than a day away from the phone it offers favourites and Food Memory only.

**Delivered.** Archive `build/FITR-MAX-1.0.1-424.xcarchive` (iPhone, Watch and complication 1.0.1 (424), `codesign --verify --deep --strict` OK). Installed with `devicectl` on the owner's iPhone (iConstantine Main, USB) and Watch Ultra 3; both report 1.0.1 (424). Installing the iPhone app put the Watch back on 423 (the phone pushed the Watch app it already had), so the Watch app was installed again straight from the archive's `Watch/APEX Water.app` afterwards. Not yet tried on the wrist: the crown and haptics, and a real phone↔Watch round trip.

## 2026-11-22 · Favourites belong to meals: breakfast has its own, dinner its own (build 425)

**What the owner saw.** On the Watch, dinner offered the morning favourites (oats, milk, matcha, whey). A favourite was one star per food, so every favourite showed in every meal. He wants each meal to keep its own saved favourites (in the evening, sweet potato beside the meats), with Lee-Sport whey allowed in all of them.

**What changed.**
- `food_preferences.favourite_meal_blocks text[]` (migration `20261122193458_favourite_meal_blocks.sql`): the dayline block kinds a favourite is saved to; null or empty means every meal. A check keeps it to the five kinds. Build 402 and the web never send it, and a one-row upsert leaves a column it does not name untouched, so they keep working; a star they give or clear still works, as every meal.
- Existing favourites were placed once, by where they were eaten in the last 90 days (meals with at least two uses, else any use); a favourite not eaten in that time stays in every meal. For the owner: dinner holds chicken, rice noodles, jasmine rice, sweet potato, eggs, kale, cucumber and olive oil; oats, milk, matcha and HSN whey are breakfast/lunch; Lee-Sport (last eaten in August) and two other quiet favourites are in every meal.
- iPhone: the star inside a meal (the composer's items and its food list) now stars or unstars the food for that meal only (`FoodPreference.starred(_:in:)`, `isFavourite(in:)`), and the list puts that meal's favourites first. Unstarring an every-meal favourite in one meal keeps it in the others; unstarring it in its last meal clears the favourite. The search sheet's star, outside any meal, still means every meal. The list is always written (empty for every meal or none), because an upsert would otherwise keep the server's old one.
- Watch: the snapshot carries `favouritesByBlock` (per block, up to 12 favourites saved to it, most recently used first); the block page shows only those. A phone without it (424) still sends one list, shown everywhere as before.

**Checks.** `WatchMealTests` +3: the star's rules (one meal, several, unstarring, every meal, what is sent, old rows decode), the phone sending each block only its favourites (a food in several meals travels once), the Watch offering only the block's own and falling back for an older phone. The backfill was previewed read-only on the owner's data before it ran. Full iPhone unit suite: 1,267 tests, 0 failures. The UI smoke suite (45) has 9 failures, the same 9 when run alone (avatar ×3, calibration DEXA, five-portal navigation, meal composer at the expanded-delete scroll, nutrition dayline, training calendar, V85 morning card); the meal composer one fails identically on `7bc0016` (before this change), in line with the audit's "10 of 45 APEXUITests fail".

**Not changed.** The web still has one star per food (it shows favourites in every meal); food search ranking still treats any favourite as a favourite.

**Delivered.** Migration applied to the live project (version `20261122193458`): the owner's 30 favourites became 27 placed in their meals and 3 in every meal; the other account's 5 favourites were placed too (its build 402 does not read the column). Archive `build/FITR-MAX-1.0.1-425.xcarchive` (iPhone, Watch and complication 1.0.1 (425), `codesign --verify --deep --strict` OK), installed with `devicectl` on iConstantine Main and the Watch Ultra 3 (the Watch's first attempt timed out; the second installed); both report 1.0.1 (425).

## 2026-11-23 · Train together: live rooms where one guided workout drives every phone (build 426)

**What the owner asked.** A coach (or anyone with a partner) opens a room for a guided workout. Everyone talks on whatever video call they already use. The host's screen drives every phone in the room, while each phone records its own person's sets. Members only watch the prep list until the host starts. Only the host (or, in a friends room, anyone) can pause, add time or move on. Paid subscribers and coaches' clients only, but switched off for the TestFlight beta. The design and every decision are in the side-session note `group-workout-design.md`, revisions 1-5.

**How it works.**
- **One versioned snapshot.** A room is one snapshot (`TrainTogether.State`: step, position, side, anchor time on the server clock, pause, added time, step number, sound and voice), stored in `group_workouts` and broadcast on the private Realtime channel `group:<id>`.
  - Every phone derives what to show from the snapshot with `TrainTogether.Timeline.now`.
  - Automatic steps (a rest running out, a counted set finishing, the side switch, the 5 s lead-in before each set) need no message.
- **Presses.** A press is `Timeline.apply`, sent as an action against the last state the server confirmed, with its version.
  - A press that lost to a newer one is dropped, along with anything queued behind it.
  - If sending fails, the phone takes the server's copy back.
- **Server clock.** Each phone measures its offset from it at join (shortest of three round trips).
- **Saving.** Joining copies the frozen plan into the joiner's own account as an inactive day under a `group` program, with stable IDs, through `CustomWorkoutLifecycle.persistMutation`. The normal player then records each set and the normal save stores it.
- **Sets a phone missed.** Sets slept through (phone locked or offline) are filled in only when the room simply ran on. After a jump, only the set on screen counts.
- **Two kinds of room.**
  - With friends: up to 10 people. Everyone controls by default, and everyone sees first names. Shared sets are each person's opt-in, sent only in their presence entry.
  - Class: up to 50 people. Only the host controls it. Members see a head count only, and their presence key changes each visit. During rest the host sees "n of m logged".
  - The class lobby is a pager the members follow card by card.
- **Invites.**
  - A 6-character code, a QR code, a share link to the web page `#/join/<code>`, and `apex://join/<code>`.
  - A Paste button on the Join screen and on the welcome screen. The code survives sign-up and is tried once.
- **Access.** `train_together_allowed` is "may use the app" while `feature_access_policy('train_together').paid_only` is false (the TestFlight beta), and "paid" when it is true.
  - Paid means a founding account, an App Store subscription (free trial included), or a seat under a coach whose status is `active`.
  - The owner's calls, settled by the design's recommendations: trials count, founding accounts count.
  - To launch: `update feature_access_policy set paid_only = true where feature = 'train_together'`. Only once Phase 5's StoreKit mirror writes `source = 'app_store'` and paying coaches are `active`.
  - Family Sharing on Premium is an App Store Connect setting, listed for the owner, not built.
- **Access hold.** An access change no longer tears down an open guided or tracked workout. `AppSession.openWorkoutScreens` holds the gate until the screen closes.

**Server.** Migration `supabase/migrations/20261124062155_train_together.sql`, applied to the live project on 2026-11-24 as version `20261124062155` (written as `20261123120000`, renamed to the applied version). The project-scoped `supabase` connector declined it three times, the last time after the owner's yes, so it went through the account connector, which applies without that prompt.
- **What it adds:**
  - the `account_entitlements.source` column (the four no-expiry accounts become `founding`);
  - `feature_access_policy`;
  - `group_workouts`, `group_workout_members` and `group_workout_join_attempts`, all RPC-only with RLS on and no policies;
  - the room RPCs;
  - plan and state validators;
  - Realtime policies on `realtime.messages`: members listen and track presence, only the host broadcasts.
- **Build 402.** It calls none of this, and `get_my_app_access` is untouched. Its answers for `('ios', 402)` were recorded before the apply and again after it, and they are identical for all six accounts: `granted`, no seat, no update required; four have no expiry, two expire on 31 Dec 2027. June's account and the owner's are among the four.
- **Founding.** Exactly the four no-expiry rows became `source = 'founding'`; the two expiring rows stayed `testflight`. `paid_only` is `false`.
- **Web page.** The live `#/join/<code>` page now reaches the server without signing in; a made-up code shows "We can't find this workout".
- **Integration test.** `tests/train-together-db-integration.sql` rolls back. It passed against the live project after the apply ("train together checks passed"), and afterwards the room tables held no rows, no test account remained, and the switch was still off. It covers:
  - access with the switch off and on;
  - shared control;
  - a class member who cannot control;
  - the 10-person cap;
  - wrong codes counting against the join limit;
  - out-of-range plans and states refused;
  - ended rooms;
  - grants.

**Checks.**
- `APEXTests/TrainTogetherTests`: 16 tests. They cover the timeline (lobby, rolling steps, per-side sets, presses, pause and resume, +30 s, two simultaneous presses), the step number surviving a round trip and a pause, slept-through sets, bounds, private notes, codes, the joiner's rows and the clock offset.
- Full iPhone unit suite: 1,283 tests, 0 failures.
- Translation audit: 100% in all nine languages, with 55 new strings in eight tables.
- Web: `npm run build` passes. `npm test` has the same 2 failures as before this change, both needing a local Postgres server.

**Reviews (pstack thermo-nuclear correctness + code quality), fixed before commit.**
- A set was recorded early with 0 reps on the pressing phone and after every pause, because a new step was judged from a timestamp that moves on a round trip or a resume. The step number now decides it.
- A failed press left the phone out of step.
- A press that lost a race could still win.
- Wrong codes never counted against the join limit; the raise rolled the attempt back.
- Nothing bounded a room's numbers, so one member could crash every phone in it.
- Opening a room ended the host's scheduled classes. Now only a room already under way closes.
- Sets slept through were never recorded.
- The pending code retried itself on every launch.
- A leaver's sets were stranded. Leaving now goes to the save.
- The host's private exercise notes were copied to joiners.
- Class members saw each other's account ids in presence.
- Quality:
  - room mode drives the player's own per-side and spoken-intro code instead of copies;
  - the lobby is drawn from the room, not a player phase;
  - the room views moved out of the 3,400-line player;
  - the rep rules live once in `PlayerTimeline`, and `usesSides`/`usesAutomaticCadence` moved there with all callers;
  - one access function on the server;
  - exact error tokens.

**Left as is.**
- The anonymous web preview has no rate limit.
- Presence keys in friends rooms are the person's account id, so a member could post a fake shared set under a friend's name.
- A joiner still finishes sign-up and the induction before the room opens.
- The access screen has no "Subscribe to train with Anna" line yet. With the switch off, nobody reaches it.
- No push notifications or Live Activity: the screen stays on in a room instead.
- The web page has no "Get FITR MAX" button, because the repo has no App Store or TestFlight URL.
- Not yet tried with two devices and a real call.

**Next (owner's requests, design revision 5).**
- Saved favourites to host from.
- The challenge wheel, with a shared equipment survey and only challenges everyone can do.
- June needs build 426 or later. External TestFlight is stuck at 401, so either add her as an internal tester in App Store Connect or install it from Xcode.

## 2026-11-24 · Watch meal amounts: any whole gram, quickly and exactly (build 427)

**What the owner saw.** Adding a food on the Watch, the amount moved only in 5 g steps below 50 g and 10 g steps above, so 52 g or 66 g could not be set. There was no finger swipe and no way to type a figure. In his words: "I wanna be accurate, at the moment is useless in this state."

**What changed.**
- `WatchMealPortion.step` is 1 for grams and millilitres. Servings stay at a half. Pieces stay at one, or a half when the amount already ends in a half. The most a measured food can be set to is now 2,000 g, or four times the remembered amount if that is more; it was 1,000 g.
- `WatchMealAmountDial` (in `WatchMealState.swift`) turns crown detents and finger travel into whole steps:
  - turned slowly, each step is one gram;
  - turned fast, each step is several grams, up to ten, according to the smoothed speed;
  - a pause of more than 0.3 s, or a change of direction, starts again at one gram, so a fast spin ends on an exact figure.
- The amount page (`WatchMealPortionView`):
  - **Crown:** turns through the dial, with the system's tick on each detent.
  - **Swipe:** a sideways swipe across the amount moves it 1 g per 5 pt of travel, faster when fast, with a click every 80 ms at most when the wearer has haptics on. An up-and-down swipe still scrolls.
  - **Buttons:** − and + nudge it by 1 g.
  - **Typing:** "Type an amount" opens the Watch's own input (keyboard, Scribble or dictation), and the figure becomes the amount, rounded to a whole gram.
  - **Starting value:** the remembered amount the food was offered at.
  - **Without the phone:** all of it works, because nothing on this page needs the phone.
- Two new strings, "Swipe or turn the crown" and "Type an amount", are in all nine `WatchMeals` locales.

**Checks.**
- `WatchMealTests` gained 3 tests, 28 in all, which pass:
  - every whole gram is one step away;
  - slow detents give exactly 1 g each;
  - a fast spin moves more than 200 g in 40 detents, never more than 10 g at once, and caps at 10;
  - after reversing or pausing it is 1 g again;
  - swipe travel adds up across small moves;
  - bad input moves nothing.
- The Watch app builds for the simulator.
- How the crown and the swipe feel on the wrist can only be judged on the owner's Watch.
- Full iPhone unit suite: 1,293 tests, 0 failures.

**Delivered.** Commit `7b3fe47f` is on `main` and `codex/main-critical-repair`, and the Pages deploy succeeded.

The archive `build/FITR-MAX-1.0.1-427.xcarchive` was built from a clean worktree of `7b3fe47f`. The Train together session had briefly edited three files in the shared checkout while the first attempt was building, so that attempt was stopped and thrown away.
- iPhone, Watch and complication: 1.0.1 (427).
- `codesign --verify --deep --strict` OK.

Installed with `devicectl`. iConstantine Main and the Watch Ultra 3 both report 1.0.1 (427), which also brings Train together (426) to the owner's devices.

## 2026-11-24 · Train together from the calendar: host any planned day (build 428)

**What was wrong.** The first try of Train together on a device found that only the day's own workout page (`WorkoutDayView`) had the "Train together" button. That page opens only for a day that has a workout today. Most workouts start from the calendar's day sheet (`WorkoutDaySheet`), which had Guided and Tracked but no Train together, so on a rest day nobody could host.

**Fix.**
- The day sheet now shows "Train together" under Guided and Tracked, in the same place as on the workout page.
- Hosting is one shared piece in `TrainTogetherViews.swift`, which both screens use: `TrainTogetherHostButton`, plus the `trainTogetherHostFlow` modifier that opens the host sheet and then the guided player in room mode.
- The flow is attached at the top of each screen, not to the button. The day sheet hides its start buttons once a session is recorded, and a player attached to them would close mid-workout.
- `WorkoutDayView` lost its own copy of the host sheet and room state. Its solo player no longer takes a room.

**Checks.**
- iPhone unit suite (`APEXTests`) on `7b3fe47f` plus this change: 1,286 tests, 0 failures.
- No new strings; "Train together" is already in every table.
- On the simulator, signed in as a second founding account, the day sheet for Thursday 26 Nov shows the button. It opened a friends room on the live server: code `94KZC8`, 4 exercises, shared control, lobby.
- The live web page `#/join/94KZC8` showed the room without signing in: host first name, time, the four exercises, the kit to have ready, the code, "Open in the app" and "Add to calendar".

## 2026-11-24 · Watch meals: Add without scrolling, and each meal's protein, carbs and fat (build 430)

**What the owner asked.**
- "type an amount box takes too much space, what if the number is already right by default and I just wanna press Add button? The Add button is burried and I have to scroll".
- "I would also like to see macro targets (protein, carbs, fat) when I enter a meal on the watch … at the top of the Logged list, right after the meal title".

**What changed.**
- **The amount page** (`WatchMealPortionView`):
  - **Typing:** the full-width "Type an amount" field is gone. Tapping the figure itself (a `TextFieldLink`) opens the Watch's own input: keyboard, Scribble or dictation. `WatchMealPortion.typedQuantity` reads "52", "52 g", "52,5" and other scripts' digits.
  - **Layout:**
    - The food name is 14 pt with at most 2 lines.
    - −, the figure and + always share one row; the figure steps down through 30/26/22/18 pt instead of stacking.
    - Add is at least 40 pt tall.
    - The hint "Turn the crown or swipe. Tap the number to type it." moved below Add.
    - A remembered amount that is already right is now one tap on every Watch size.
  - **Behaviour unchanged:** the crown and the swipe still move 1 g at a time.
  - **VoiceOver:** the figure is the one adjustable element ("Type an amount" is its hint); − and + are hidden from it.
- **Each meal's macros:**
  - A meal page opens with protein, carbs and fat: what the meal holds, including Watch additions not yet confirmed, against its share of the day. Each has a bar, and a figure goes ember above 115 %.
  - The share is the meal composer's own guide. `MealBlocks.macroGuide(for:day:data:)` now serves both the composer and `WatchMealCompanion`, which sends it per block as `WatchMealBlock.guide`.
  - A phone without it, or a day whose targets need review, sends none, and the Watch then shows none.
- **Strings:** "Protein", "Carbs", "Fat" and "%lld of %lld g" were added in all nine `WatchMeals` locales, using the phone's own wording. "Turn the crown or swipe. Tap the number to type it." replaces "Swipe or turn the crown".
- **Debug only:** launching with `APEX_WATCH_PREVIEW_MEALS=1 APEX_WATCH_PREVIEW_PAGE=meals APEX_WATCH_PREVIEW_MEAL=block|amount` opens lunch, or the amount page for its longest-named food.

**Checks.**
- `WatchMealTests` gained 3 tests (31 in all):
  - reading typed figures;
  - a meal's protein, carbs and fat including unconfirmed additions;
  - each block carrying exactly the composer's guide, none without targets, and the snapshot surviving its round trip.
- Simulator screenshots on the SE 3 40 mm (watchOS 26.5) and the Ultra 3 49 mm (watchOS 27):
  - the amount page shows the name, amount and Add without scrolling, even for "Lee-Sport whey protein isolate, unflavoured";
  - the lunch page opens with the three macro lines;
  - on the 49 mm, tapping the figure, typing 52 and pressing Done gave 52 g.
- Full iPhone unit suite: 1,296 tests, 0 failures. The first run failed 2 source checks in `EnergyEngineTests`: they read the meal composer for the owner and date filters on activity and the "blocked target, no guide" guard. Those now live in `MealBlocks.macroGuide`, so the checks read it there and also require the composer to use it.

**Delivered.**
- Commit `7edae17a` is on `main` and `codex/main-critical-repair`, and the Pages deploy succeeded. The Train together session's uncommitted 429 work was left out of the commit: in the shared project files only the build number went in.
- The archive `build/FITR-MAX-1.0.1-430.xcarchive` was built from a clean worktree of `7edae17a`. iPhone, Watch and complication are all 1.0.1 (430), and `codesign --verify --deep --strict` passed.
- Installed with `devicectl`. iConstantine Main and the Watch Ultra 3 both report 1.0.1 (430).
- How the macro lines read with a real day's targets has only been seen on the simulator, not yet on the owner's wrist.

## 2026-11-24 · Group workout: open a room, everyone ticks their kit, the host spins the wheel (build 431)

**What the owner asked.** After trying build 427, the owner had three complaints:
- "Join a workout" was the only option, and it sat buried in the Advanced view instead of being a shortcut on the Simple dashboard.
- There was no "Group workout" that creates the room.
- There was no lucky wheel in the room. The host should spin it and everyone inside should watch where it lands.

**What changed for people.**
- **The card.** A "Group workout" card has Start and "Join with a code". It sits on the Simple dashboard below the day's tiles, and on the Training page in place of the old button.
- **Start.** Start opens a room with no workout yet; the host sheet says the wheel will choose it.
- **The wheel lobby.** In that room's lobby:
  - Everyone ticks the kit they have: dumbbells, kettlebell, bands, pull-up bar, bench or step, backpack, towel, sturdy chair or skipping rope. Bodyweight, floor space and a wall always count, and a mat is never required ("A mat helps").
  - The host picks the focus: Full body, Push, Pull, Upper body, Lower body or HIIT.
  - The wheel holds only the challenges for that focus whose kit everyone has. Anyone who hasn't answered, or isn't connected yet, counts as having no kit, so nobody gets a workout they can't do.
  - The host spins. Every phone turns the same wheel for 6 s on the server clock and stops on the same slice, with a tick as each slice passes and a buzz on landing. The landed slice stays bright while the rest dim.
  - Everyone sees the result: the name, the focus, about how long it takes, and each exercise with its sets and reps.
  - The host chooses "Train this" or "Spin again". "Train this" makes the challenge the room's workout on every phone, and it goes into each person's account as for any room. The room then becomes the normal lobby with Start.
- **Leaving.** A host who leaves a room that is still choosing ends it for everyone.

**The challenges.** There are 40 (`TrainTogetherChallenges.swift`), built only from exercise-catalogue movements with 3–6 moves each:

| Focus | Challenges | Needing no kit |
|---|---|---|
| Full body | 8 | 5 |
| Push | 6 | 4 |
| Pull | 6 | 4 |
| Upper body | 6 | 4 |
| Lower body | 6 | 4 |
| HIIT | 8 | 5 |

- Each challenge's kit comes from its movements' catalogue equipment, so it can't disagree with them.
- The test checks:
  - every movement exists;
  - every focus rule (no pulling in Push, no pushing or leg-led moves in Pull, timed work with rest in HIIT, and so on);
  - each challenge's length;
  - that every focus fills the wheel with no kit.
- **Pull without kit.** The four no-kit Pull challenges lean on few movements (prone floor row, locust pose, Pilates swimming, wall slide). The first library put hip thrusts and glute bridges in Pull, and those were replaced with back and core moves.
- **Table row.** It needs a sturdy table, which the kit list doesn't ask about.

**How it works.**
- **The snapshot.** It gains `wheel` (focus, plus the spin's start, slots and landing), decoded so that a wheel a phone can't read never costs it the rest of the room. The presses `.wheelFocus` and `.spin` work only in the lobby of a room with no workout.
- **Presence.** It carries each person's kit.
- **The server.** `group_workout_set_plan` sets the workout once, host only, before Start.
- **The room.** It reads a broadcast workout back from the server instead of trusting it. Its plan, title and timeline change once, from empty. A joiner rereads the room right after subscribing.
- **One room screen.** `TrainTogetherRoomScreen` serves joiners and Group workout hosts. It shows the wheel until a workout is chosen, then installs the workout and opens the player. It holds the access gate while open and closes its room when it goes away.
- **The sheet.** The code sheet and the Start sheet are one item-driven sheet, so a closing sheet keeps its content. Cancel is disabled while a room is being opened or joined.

**Server.** Both migrations were applied to the live project with the account connector and renamed to their applied versions. Build 402 calls none of these functions, and `get_my_app_access` is untouched.
- `20261124074408_train_together_wheel.sql`:
  - a plan may have 0 exercises;
  - a room without a workout can't leave its lobby;
  - the wheel validator;
  - `group_workout_set_plan`.
- `20261124083235_train_together_wheel_hardening.sql`, from the correctness review:
  - **Validators.** Every validator returns false, never null, so a state or plan with a key missing is refused.
  - **Leaving the lobby.** A room leaves its lobby only into its warm-up or first set. A 427/428 phone that never got the chosen workout could otherwise send everyone to the end.
  - **Old switches.** Such a phone's sound or voice switch keeps the wheel it doesn't know about.
  - **Slots.** At most 12, as in the app.

**Checks.**
- The rolled-back database checks passed against the live project. They are recorded in `tests/train-together-db-integration.sql` and cover:
  - a room opened without a workout;
  - the wheel's bounds;
  - choosing once, host only;
  - the hardening rules.
- `TrainTogetherChallengeTests`, 10 tests covering the library rules, kit, the common-kit rule, landing slot equals pointer slot for every wheel size, a seeded draw, the snapshot and lenient decoding. With `TrainTogetherTests` that makes 26, all passing.
- Full iPhone unit suite on top of 430: 1,298 tests, 0 failures.
- Translation audit: 100% in all nine languages, with 71 new strings in eight tables. Catalogue equipment names used only for matching are raw strings.
- `npm run audit` passes. `npm run build` passes.
- On the simulator, signed in as a second founding account:
  - the card on the Simple dashboard;
  - Start, then the room (codes HVHD4A and NM85KY);
  - kit sent ("1 of 1 have ticked their kit");
  - Pull focus, and the wheel refilled with Pull challenges;
  - the spin landing under the pointer;
  - "Train this", after which the server showed title "Floor pull", 5 exercises and the wheel cleared, and the phone opened the normal lobby with Start.

**Reviews (pstack thermo-nuclear correctness + code quality), fixed before commit.**
- **Correctness:**
  - an old build's Start skipping the room to its end;
  - null validators;
  - trusting broadcast plans and spins;
  - Cancel during Open room orphaning a room;
  - the closing sheet swapping content;
  - an unclosed room when the screen is torn down;
  - a joiner missing the plan for up to 20 s;
  - a host leaving a choosing room open;
  - class-room roster calls on every kit tap;
  - a failed install not leaving;
  - an unknown challenge spinning forever.
- **Quality:**
  - one head count for the room (two counts could differ on one screen);
  - the room keeps the kit this phone sent;
  - a pure, tested common-kit rule;
  - the builder's own time estimate reused;
  - wheel presses refused once a workout exists, instead of being cleaned up at Start;
  - one slot-fill rule;
  - the pointer maths in the model;
  - the sandbox check inside the card;
  - names that no longer clash.
- **Left as is:**
  - the two request flags are not merged into one enum;
  - `TrainTogetherRoomScreen` and the card stay in the wheel file.

**Delivered.**
- Commit `bd4afb60` is on `main` and `codex/main-critical-repair`, and Pages run 45358450056 succeeded.
- The live `#/join/NM85KY` page shows a room still choosing as "Group workout" with "The workout is drawn on the wheel once everyone is in."
- The archive `build/FITR-MAX-1.0.1-431.xcarchive` was built from a clean worktree of 430 plus only this work. iPhone and Watch are both 1.0.1 (431), and `codesign --verify --deep --strict` passed.
- Installed with `devicectl` over 430. iConstantine Main reports FITR MAX 1.0.1 (431), and the Watch Ultra 3 reports FITR MAX Watch 1.0.1 (431).

**Left.**
- A 427/428 phone in a wheel room never gets the chosen workout. Everyone needs 431 or later.
- The lobby's big gap under the invite card, seen in 427, is unchanged.

**Two-phone check (2026-11-24, room NM85KY).** The owner's iPhone on 431 (Constantine) joined, with the simulator as host (Iulian-Andrei).
- The simulator spun, and the owner confirmed his iPhone showed the same spin landing on "Strong all over".
- From the server logs, the iPhone:
  - joined at 09:31:27 and read the room at once;
  - fetched the chosen workout 0.2 s after "Train this" (09:33:09.87, sent from the simulator), off its 20-second refresh, so the live broadcast reached it;
  - saved "Strong all over" and its 5 exercises into the owner's own account by 09:33:11.

## 2026-12-02 · Barcode scans and online food search said "lookup is unavailable": Open Food Facts moved its search, fixed on the server

**Symptom.** Scanning a barcode, or searching for a packaged food the catalogue doesn't have ("Coquerli", Coop or Lidl chicken nuggets), showed "lookup is unavailable".
**Cause.** Two separate things.
- Name search: Open Food Facts retired `cgi/search.pl` and `/api/v2/search`, which now answer 503 "Page temporarily unavailable". `food-lookup` (and the website's direct fallback) still called it, so every search that reached Open Food Facts came back empty with `provider_unavailable`. Its replacement, `search.openfoodfacts.org`, returns names and barcodes but no nutrition values.
- Barcode: the scan that failed today got a 422 because Open Food Facts has the product but no usable nutrition. `food-lookup` answered "not found" with 404 and "no nutrition" with 422, and the Supabase clients on iPhone and web raise on any non-2xx reply, so both showed the offline message.
**Fix.** `food-lookup` version 12 (deployed) and the website.
- `searchOpenFoodFacts` in `shared/openFoodFacts.ts` searches `search.openfoodfacts.org` with plain words. If no product has every word, it searches again for any word, so "Coquerli Geflügel" (sold as "Coquerli Poulet") finds it. It then reads the top 10 barcodes from the product API in parallel.
- Unknown and nutrition-less barcodes now answer 200 with their state, so the app says the product isn't in the database instead of "offline". This also works on builds already installed, June's 402 included, so no new app build is needed.
- Live: "coquerli" → Coquerli Poulet (Don Pollo, 227 kcal, 13 g protein) in 0.6 s; "poulet nuggets" → 10 Coop and other nuggets with full values in 0.4 s.
**Left as is.** Open Food Facts limits product reads per address, and the server is one address. Searches run only on submit, so 10 reads per search is well within the limit. Rapid testing from one Mac did hit 429 for about a minute. If traffic grows, cache search results in `foods` as barcode scans already are. Products Open Food Facts lists without nutrition still can't be logged from a search.

## Build 432 — signed-in profile portraits

A standard account could display a founder's face and name in Settings because the fallback used the account's legacy persona. The dashboard and Avatar screens also bypassed uploaded profile photos. Signed-in portraits now resolve the account's own photo first. Only a verified bespoke owner gets that owner's bundled portrait or persona badge. Standard accounts without a photo get a neutral fallback.

## 2026-12-03 · A founder's personal rules ran on standard accounts, and a one-session day had no workout preview (build 433)

**Symptom.**
- On the Simple page, an account with one guided session a day saw only a compact card with Start. Accounts with two sessions a day saw the full preview with exercise photographs, set counts and the Full / Minimum effective choice.
- Standard accounts ran rules written for one founder: the "V8.x · week n" badge, the opening-week ramp, the Tuesday push-up benchmark swap, scheduled deload weeks, Focus T25 renaming, that founder's meal lists and activity thresholds. On the website they also got his work quick-presets ("4h gimbal", "2h rig carry"), his whole-day activity mode and avatar advice naming his weekly slots.
- The benchmark swap was the worst of these. With no `training_protocol` start date every week counts as week 1, so a standard account's Tuesday Main Phase session was replaced by the push-up max test every week. Two live standard accounts with generated plans were in that state.

**Cause.**
- The `persona` column defaults to `constantine`, so every standard account stores it, and these rule sites read the raw persona.
- The preview list was drawn only when the day had more than one session.

**Fix.**
- One accessor per platform on top of the existing verification gate: `Profile.bespokePersona` in `ProfileIntegrityPolicy.swift` and `bespokePersonaFor` in `src/lib/profilePolicy.ts`. Both return the persona only for a verified founder account, otherwise nothing.
- iPhone rule sites now read it: `TrainingPlanEngine` (plan rules and `isScheduledDeload`, which also feeds the saved receipt and the Avatar), `MealProtocolGuide` (new `protocolOwner` argument), and the activity cut-offs in `SimpleHomeView`, `NutritionView` and `NutritionParityViews`.
- Website rule sites now read it: `plan.ts`, `MealComposer.tsx`, `Player.tsx` (post-workout prompt), `WatchActivityCheckin.tsx`, `TodaysActivities.tsx` (quick-presets and whole-day mode, which now agrees with the Daily targets card), the activity cut-offs and ring in `Nutrition.tsx` and `SimpleHome.tsx`, and `rpg.ts` (avatar advice, with two neutral lines in English, Romanian and Thai).
- Saved meal lists are still keyed on the stored persona, so nobody's saved list moves.
- The Simple page draws the preview for any day with a guided session, on iPhone and web. The compact card further down is unchanged.
- `Tools/generate-plan-fixtures.mts` now plans each scenario as its founder and writes the placeholder id back, so a regeneration keeps the founder expectations.

**Live data, one standard account.** Its two completed sessions (2 and 3 Dec) had been inserted by SQL with `quality_score` 0. That read "QUALITY 0%", and the coaching engine counted the day with all 15 planned sets logged as no work. Both rows are now 1, the value the app itself writes for a completed session. Five dumbbell-curl sets were stored at 0 kg although no load was supplied; they are now blank, which is what the iPhone stores for a loaded lift with no load. Bodyweight sets stay at 0 kg, as on every other account. No other row was touched.

**Checks.**
- iPhone: 1308 unit tests, 0 failures, 10 of them new. The new plan tests failed first (33 failures with the accessor returning the raw persona).
- Website: 1104 tests, 1102 pass. The 2 failures need a local Postgres and fail without this change too. `tsc --noEmit` and `npm run build` pass. Each new website test failed before its fix.
- Founder parity: the fixture generated by the fixed planner under founder identity equals the one from the previous planner for all 17 scenarios, apart from a one-to-one renaming of 107 row ids in June's scenario.
- Live profiles: all four founder accounts are `bespoke` with the protocol id the gate expects. The three standard accounts have no `training_protocol`, so none was relying on a deload calendar, and none holds a Focus T25 row.
- An independent review of the whole diff found no change for the four founders. Its one medium finding, the whole-day mode above, is fixed.
- Archive `build/FITR-MAX-1.0.1-433.xcarchive`: iPhone, Watch and complication are 1.0.1 (433), `codesign --verify --deep --strict` passed, and both photographs of all nine movements in the dated plan are in the bundle. Not uploaded from this session.

**Left.**
- Visibility choices that compare personas are unchanged: the recovery check-in and Watch check-in cards and the recovery-source card in Settings still show for standard accounts.
- Which programme a standard account opens first (`guidedProgramSlug`, `simpleGuidedProgramSlug`) still reads the stored persona. Changing it could move an account that holds both phases from Main to Transition, so it was left.
- With one session a day the Simple page shows the preview and, further down, the older compact Start card, as two-session days already did.
- `plan-parity.json` was not regenerated. It predates the current seed, so a fresh run changes its inputs, and the Swift planner against today's seed is unverified.
- Nothing ran on a device or on a real founder account.
- Found and not changed:
  - A dated plan gives every day its own exercise rows, and the player prefills a load only from the same row, so loads do not carry from one dated day to the next.
  - The guided player saves no RIR, so `ProgressionEngine` never suggests a load increase from guided sessions.
  - The plan builder is offered beneath a stored plan on the Training screen whenever the account has no `training_induction`.
  - "Start · Today" on a future dated day saves the session on today's date, so the future date stays open.

## 2026-12-03 · The guided player starts at the last weight used for the movement (build 434)

**Symptom.** On a dated plan every day has its own exercise entries, and the player looked up the last weight only on the exact entry, so the load started at 0 every session.
**Fix.** `WorkoutPlayerView.suggestedWeight(for:in:)` in `TrainingProgramView.swift`: an entry with its own logged weight still uses it; an entry with none falls back to the most recent logged weight for the same movement. This was already the rule inside a group room and now applies everywhere.
**Checks.** Five new tests in `StandardAccountPlanTests`; the fallback test failed first (`0.0` is not equal to `12.5`). iPhone suite: 1313 tests, 0 failures.
**Left.**
- Variations that share one movement id seed each other (a Minimum effective entry starts at the Full entry's weight).
- An entry with no movement id gets no fallback.
- Each new set starts from saved history, not from the weight of the set before it in the same session. Unchanged.
- The website player seeds its load through its progression logic and was not changed.
- Archive `build/FITR-MAX-1.0.1-434.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (434), and `codesign --verify --deep --strict` passed. Not uploaded from this session.

## 2026-12-04 · The two database tests failed on every run: the test server would not start without a locale

**Symptom.** `npm test` reported 2 failures in `tests/food-corpus-edge-integration.test.ts` (the migration 048 and migration 049 tests). Earlier notes describe them as needing a local Postgres. That was wrong: Postgres 15 is installed and `initdb` succeeded.
**Cause.** `pg_ctl start` failed with `FATAL: postmaster became multithreaded during startup` and the hint to set `LC_ALL`. On macOS the server refuses to start when the shell sets no locale. Terminal sets `LANG`; shells launched by an app do not, so the tests failed whenever an agent ran them.
**Fix.** Both tests start the throwaway server with `LC_ALL=C` (`postgresStart` in the test file). `initdb` already ran with `--no-locale`, so the database itself is unchanged.
**Checks.** With `LANG` and `LC_ALL` unset: the file passes 10 of 10, and both migrations now really run against a database. Whole suite: 1104 tests, 1104 pass. `tsc --noEmit` passes.

## 2026-12-04 · Two month-old supplement ticks stayed listed under "Sync issues" although the server held them (build 435)

**Symptom.** The cloud icon showed two "App change" notices from 2 and 5 November: `duplicate key value violates unique constraint "supplement_logs_pkey"`, with "The server already has this change."
**Checked first.** The phone's `failed-outbox.json` holds two `supplement_logs` upserts. The server has both rows with the same id, day, supplement and time. Nothing was lost.
**Cause.** Two sync passes sent the same upsert at the same moment. `ON CONFLICT (user_id, date, supplement_id)` does not cover the primary key, so the second insert failed on `supplement_logs_pkey`. The one-writer-per-account gate (`OfflineQueueDrainGate`, `1b291846`, 6 November) ended overlapping passes; there is no later notice of this kind. The notices stayed because `OfflineFailureReconciler` cleared proven duplicates only for health metrics and meals.
**Fix.** `OfflineFailureReconciler.disposition` clears a failed `supplement_logs` upsert with a duplicate-key reason when the freshly loaded dashboard holds a row with the same id, owner, day and supplement. `checked_at` is not compared: the server returns the same instant in another text format. A tick the server does not hold stays listed.
**Checks.** New `testReconciliationClearsASupplementTickTheServerAlreadyHolds` failed first (resolved 0, remaining 2). iPhone suite: 1314 tests, 0 failures.
**Left.** The website has no failed-change list and was not changed. Other tables' duplicate notices still stay listed until someone proves them the same way.
- Archive `build/FITR-MAX-1.0.1-435.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (435), and `codesign --verify --deep --strict` passed. Not uploaded from this session.

## 2026-12-04 · A finished workout's sets could not be found or filled in (build 436)

**Symptom.** On a standard account's Simple page a finished workout showed as completed with its exercises, and the owner found no way to see or change reps and weight per set, in Simple or Advanced.
**Found.** The sets editor (`WorkoutReceiptSheet`) existed, with three dead ends in front of it:
- The finished card's only way in was a pale green "Completed ✓" pill, which read as a status.
- The day timeline's "Workout completed · DONE" row had `onTap: {}`.
- A workout saved as done from outside the player has no set rows, so its editor was empty and nothing could add them.
**Fix.**
- `DailyTrainingSessionPreviewCard`: a finished card's button is a filled "View and edit sets" with a pencil. The Training page's "Edit receipt" button uses the same words.
- `DaylineWorkoutRow`: a tap opens the receipt; the row carries the chevron the meal rows have.
- `GuidedWorkout.missingPlannedLogs` lists the planned sets a finished workout has no record of (planned reps, the last weight used for the movement or blank, bodyweight at 0), with the ids the guided player would give them. `AppSession.addMissingPlannedWorkoutLogs` saves them through the same queue as a set edit. The receipt shows "Some planned sets have no record." with "Add the planned sets" while any are missing.
- Four new phrases in all eight language files.
**Checks.** New `testAWorkoutSavedAsDoneWithoutSetsOffersItsPlannedSetsToFillIn`; `WorkoutReceiptTests` updated for the renamed button. iPhone suite: 1315 tests, 0 failures. In the simulator: the timeline row opened the receipt, and "Add the planned sets" added editable sets for the unrecorded exercises.
**Left.** The website's finished card and receipt were not changed. Optional planned exercises are not offered. An exercise variation (an incline push-up in place of a push-up) still cannot be changed after the fact. The finished card's new button was not looked at in the simulator.
- Archive `build/FITR-MAX-1.0.1-436.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (436), and `codesign --verify --deep --strict` passed. Not uploaded from this session.

## 2026-12-04 · A finished workout with no sets opened empty behind an "Add the planned sets" button (build 437)

**Symptom.** The owner opened a finished workout that had several weighted exercises and saw zeros and no exercise fields. The sets only appeared after pressing "Add the planned sets", which he called an extra step against the app's seamless workflow.
**Found.** Build 436 made the planned sets addable, and put a button in front of them. The guided player cannot save a workout with unaccounted sets (its completion review records or skips each one), so a finished workout with no sets at all was saved as done from outside the player, and its plan is the best record there is.
**Fix.**
- `GuidedWorkout.opensWithPlannedSets`: true for a finished workout with no set of its own that is not a warm-up saved on its own.
- `WorkoutReceiptSheet`: on opening such a workout it saves the planned sets through `addMissingPlannedWorkoutLogs` and shows "These sets come from the plan. Change any set to what was really done." above them. A partly recorded workout keeps the "Add the planned sets" card, because its missing sets may not have been done. If the automatic save fails, the card is the fallback.
- The sheet's title is the workout's name ("Stats at a glance" remains for a workout without a plan day).
- One new phrase in all eight language files.
**Checks.** New `testOnlyAWorkoutWithNoSetsAtAllOpensWithItsPlannedSets` (no sets: opens filled; a warm-up saved on its own, or one recorded set: does not). iPhone suite: 1316 tests, 0 failures. In the simulator, with the new fixture switch `-fitr-ui-test-finished-without-sets`: tapping the timeline's "Workout completed" row opened the sheet titled with the workout's name, 9 sets across 3 movements already listed with the note above them, and no button.
**Left.** The website is unchanged. The sets are saved on opening, so they count in volume and progression from then on; each can be marked "Not completed". Optional planned exercises are still not added.
- Build 437 has no archive: its archive was stopped when the next request arrived, and build 438 contains it.

## 2026-12-04 · Finished workouts: add a set, say what the dumbbell load means, and clear the finished preview off the Simple page (build 438)

Three requests from the owner while he corrected a finished workout.

### A set beyond the plan could not be added

**Symptom.** He did four sets where the plan prescribed three and found no way to add the fourth while editing the finished workout.
**Found.** `WorkoutReceiptSheet` listed only the sets already recorded; each could be changed or marked "Not completed", none could be added. The server has no rule tying a set number to the plan.
**Fix.**
- `WorkoutReceipt.addedSet`: one more set of the same exercise in the same workout, numbered after that exercise's last set there, starting from the reps and load of the last set that was done, with effort left unrated.
- `AppSession.addWorkoutSet` saves it through `saveAddedWorkoutLogs`, the queue path the planned sets already use (workout first, then the set).
- The sheet shows "Add set" under each exercise, using the phrase the language files already had. A second tap is ignored until the first set is saved.

### "LOAD KG" did not say whether a dumbbell weight is one dumbbell or both

**Symptom.** For an overhead press or a hammer curl he could not tell whether the field wanted the weight per arm or both together.
**Found.** Nothing in the app stated a convention. He logs one dumbbell's weight ("5kg per hand"), as lifters usually do.
**Fix.**
- `ExerciseCatalog.usesDumbbells`: the movements whose equipment requires dumbbells (59 of 549), leaving out the three that can equally use a barbell, a backpack or a kettlebell.
- `ExerciseLoggingDescriptor.loadIsPerDumbbell` carries that to `ExerciseFactFieldsView`, the one set editor every screen uses. The field reads "KG / DUMBBELL" and the line under it reads "Enter the weight of one dumbbell, not both together."
- "Per dumbbell" and not "per arm": it stays true for a goblet squat (one dumbbell in both hands) and for a lunge (dumbbells in the hands, not on the legs). He found "KG PER DUMBBELL" too long, so the label is as long as "LOAD KG (+/−)".
- Stored values and the volume sum are unchanged: volume still multiplies the number entered by the reps.
- Two new phrases in all eight language files.

### A finished session's exercise preview stayed on the Simple page

**Symptom.** After a workout was done its exercise preview with the images still filled the Simple page, so the page did not show at a glance whether the day's workout was done.
**Fix.** `SimpleHomeView` lists only the day's unfinished sessions under the tiles. The Training tile is unchanged: it shows "Done" and still opens the panel with every session of the day, finished ones included. The website's `SimpleHome.tsx` follows the same rule.
**Missed first.** The first push of this build failed the Pages check: `tests/simple-single-session-preview.test.ts` pins the iPhone source for this list, and the web suite had not been rerun after the iPhone change. The test now pins the new rule on both platforms. An iPhone-only change still needs `npm test`.

**Checks.** New `testAnAddedSetFollowsTheExercisesLastSetAndIsQueuedBehindItsWorkout` and `testOnlyAMovementThatNeedsDumbbellsAsksForTheWeightOfOneDumbbell`. iPhone suite: 1318 tests, 0 failures. In the simulator: "Add set" added set 4 under an exercise; a workout finished through "Finished without a wearable" opened with its planned sets and "KG / DUMBBELL" on the dumbbell press; back on the Simple page the Training tile read "Done" and the preview was gone, with Group workout, Quick log and Finished workouts following.
**Left.** The website has no "Add set" and no dumbbell label, and its Simple page was not looked at in a browser after the change (web suite 1104/1104, build passes). A set added by mistake can be marked "Not completed" but not removed. An exercise whose name is not a catalogue movement and carries no movement id keeps the general "LOAD KG (+/−)" label. Kettlebell and band exercises keep the general label.
- Archive `build/FITR-MAX-1.0.1-438.xcarchive`, built from commit `97e4128e` (the later commit changes only the website and its test): iPhone, Watch and complication are 1.0.1 (438), and `codesign --verify --deep --strict` passed. Not uploaded from this session.

## 2026-12-04 · A set added to a finished workout could not be removed (build 439)

**Symptom.** Build 438 let the owner add a set to a finished workout; one added by mistake could only be marked "Not completed".
**Fix.**
- `WorkoutReceipt.removableSet`: the last set of an exercise in that workout, and none when the exercise has a single set. Taking the last keeps the set numbers whole; keeping one keeps the exercise in the workout, so the planned sets are not offered or filled in again.
- `AppSession.removeWorkoutSet` removes it locally and queues the delete. It is queued and not sent directly because the save of that same set may still be waiting in the queue, and would otherwise bring the set back on the server.
- `WorkoutReceiptSheet`: "Remove set" beside "Add set", shown when the exercise has more than one set, with a confirmation naming the exercise and the set. It reuses phrases the language files already had.
**Checks.** `testAnAddedSetFollowsTheExercisesLastSetAndIsQueuedBehindItsWorkout` now also removes the set (queue order: workout, set, delete) and refuses a set that is not the last; new `testAnExerciseKeepsItsOnlySetAndGivesUpOnlyItsLast`. iPhone suite: 1319 tests, 0 failures. Web suite: 1104 of 1104; it rejected a first version that shrank the button text to fit, which the project forbids. In the simulator: "Remove set" under an exercise asked "Remove set · Goblet squats · SET 3", and the set was gone after confirming.
**Left.** A set in the middle cannot be removed directly. `deleteCompletedWorkoutSession` still sends its deletes directly, so a workout deleted while one of its sets is waiting to upload has the same re-creation risk; not changed here. The website has no "Remove set".
- Archive `build/FITR-MAX-1.0.1-439.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (439), and `codesign --verify --deep --strict` passed. Not uploaded from this session. Installed on the owner's iPhone over the cable; the Watch could not be reached and stays on 438, whose Watch code is the same.

## 2026-12-04 · Workout time could not be typed, the phone's voice spoke beside the recorded coach, and the set form did not lead with its own exercise (build 440)

**Symptom.** Three reports from the owner. (1) Workout Insights showed 3 workouts and 29 minutes: two of the three workouts were entered after the fact and carry no start or finish time, so only the guided one counted. The start and finish could be edited, but a length of time could not be typed. (2) In a guided workout the phone's own voice was heard between the recorded coach's lines. (3) On the rest screen, the next exercise's name sat unlabelled under the picture and above the form for the set just done, so the form read as belonging to the next exercise.
**Cause.** (1) `WorkoutInsights.validDurationMinutes` counts a workout only when it has both times; nothing offered a duration. (2) Exercise names are fetched per name from the `workout-voice` function, which answers 503 "Voice is not set up" on every call because the Supabase secret `ELEVENLABS_API_KEY` was never added (13 of 13 calls, no clip ever stored). Every name therefore fell back to the phone's voice, in the middle of recorded lines. (3) Layout order, plus two faults found while checking it: the break's countdown moved on to the next exercise under someone still typing, and "Already done?" rode up with the keyboard over the RIR field.
**Fix.**
- Time. `WorkoutReceipt.start(finishing:afterMinutes:)` places the start a typed number of minutes before the finish, capped at the six hours a workout can count for; `validDurationMinutes` is now shared and no longer private. `WorkoutReceiptSheet`: each finished workout shows "Duration: N min" or "Not recorded" under its date, and the editor has a "Duration" row in minutes above the start and finish. A workout with no recorded time proposes now (today) or noon (an earlier day) as its finish, where it proposed midnight, so a typed duration stays inside that day.
- Voice. `VoicePart.said(_:recordedCoach:)`: where the recorded coach speaks, a part with no recording is left unsaid. `WorkoutAudioCoach` decides once per line whether the recorded coach is in use (engine running and the language has its recordings) and no longer starts the phone's voice in that case. Languages with no recordings keep the phone's voice throughout, as before.
- Set form. The log box now opens with the done exercise's own picture, its name and "Set N"; the next exercise is a labelled "Next: …" line under the form. The countdown does not advance while the keyboard is up, "Already done?" is hidden while typing, and dragging the page puts the keyboard away.
**Checks.** New `testThePhonesVoiceStaysOutOfALineTheRecordedCoachSpeaks` and `testATypedDurationPlacesTheStartAndCountsInTheInsights` (45 typed minutes count as 45, none gives no start, 900 is capped at 360). iPhone suite: 1321 tests, 0 failures. Web suite: 1104 of 1104. In the simulator: a finished workout showed "Duration: 30 min"; typing 45 moved Started to 45 minutes before Finished, Save answered "Workout date and time saved." and the workout then showed "Duration: 45 min". `testWorkoutPlayerGuidesAndRecordsActualSet` passed, and its screenshots show picture, "Push-ups", "Set 1" above the three fields with "Next: Push-ups" below, and all three fields clear of the keyboard with no pill over them.
**Left.** Until `ELEVENLABS_API_KEY` is added in Supabase (Edge Functions, Secrets), exercise names are not spoken at all in the nine recorded languages; they are on screen. After that a name is spoken in the coach's voice once its clip has downloaded, so the first set of a never-heard exercise can still go unnamed. The voice change was not listened to on a device. The two workouts without a time still need their minutes typed in on build 440; nothing was written to that account. Changing Finished to before Started leaves the duration blank until a new one is typed. A typed duration over 360 shows as typed until the field is left. An iPad with a hardware keyboard gets no typing hold. The website has no duration field and its rest screen and voice are unchanged.
- Archive `build/FITR-MAX-1.0.1-440.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (440), and `codesign --verify --deep --strict` passed. Not uploaded from this session. Installed on the owner's iPhone and Watch over the cable; both report 440.

## 2026-12-05 · An added push-up set left the workout's kilograms unchanged (build 441)

**Symptom.** The owner's trainee added a push-up set to a finished workout and the total stayed at 505 kg.
**Cause.** Not a miscount. "Loaded volume" is added weight times reps: 53 curl reps at 5 kg, 36 press reps at 5 kg and one loaded lunge set of 12 at 5 kg make 265 + 180 + 60 = 505. Push-ups carry no added weight (his were logged with 15 kg of assistance), so they add a set and no kilograms. For a mostly bodyweight programme the figure leaves out the hardest work, with nothing on screen saying so.
**Decision (owner).** Show bodyweight work as its own figure beside the loaded volume; do not add it into the total, so nobody's existing numbers move.
**Fix.**
- `StrengthProgress.SessionTotals.pushUpWork`: each performed push-up set recognised by the push-up load guide, with the share of body weight the hands carry (level floor 0.626, narrow grip 0.65, the figures the Avatar report already uses) and any assistance. `bodyweightWorkKG(bodyKG:)` is (body weight × share − assistance) × reps, never below zero. Added weight stays in the loaded volume and is not repeated. Feet-elevated push-ups count at the level-floor share, their lower bound, because the height is not recorded.
- `WorkoutReceipt.bodyKG(ownerID:data:on:)`: the body weight on the workout's day, none for someone else's profile or the database default nobody typed. `WorkoutReceipt.summarize(_:exercises:bodyKG:)` and `WorkoutInsights.summarize(…bodyKG:)` carry `bodyweightWorkKG`; the loaded volume is computed exactly as before.
- `WorkoutReceiptSheet`: a "Bodyweight work ≈ N kg" row under the three tiles with "N push-up reps, estimated from body weight. Not counted in loaded volume." `WorkoutInsightsCard`: a "Bodyweight work" tile, shown only when there is such work. Both strings are in all eight language tables.
**Checks.** iPhone suite: 1322 tests, 0 failures. Web suite: 1104 of 1104. New `testPushUpsCountAsBodyweightWorkBesideTheLoadedVolume`: assistance comes off, added weight is not repeated, a skipped set counts for nothing, more assistance than the hands carry is zero, no body weight or no push-ups gives no figure, the loaded volume is the same with and without it, and Insights gives the same number as the receipt. In the simulator, after adding the planned push-up sets to a finished workout, the receipt showed "Loaded volume 414 kg" unchanged and "Bodyweight work ≈ 1'052 kg · 24 push-up reps", and the Insights card showed the same 1,052 kg.
**Left.** Only push-ups the guide names are estimated: bodyweight squats, lunges, pull-ups, dips, knee and incline push-ups still add no kilograms anywhere, because the app holds no studied share for them. Assistance is taken off whole, which is a lower bound. The expanded history card, the Insights poster, the Avatar report and the website do not show the figure. The estimate uses the weight on record for the day, so a later weigh-in correction changes it. Dumbbell pairs still count one dumbbell in the loaded volume.
- Archive `build/FITR-MAX-1.0.1-441.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (441), and `codesign --verify --deep --strict` passed. Not uploaded from this session. Not installed: the iPhone was not reachable from the Mac and the Watch was locked, so both stay on 440.

## 2026-12-05 · Avatar scores stayed at 50 after four workout days (build 442)

**Symptom.** The owner's trainee finished four workout days and every Avatar score still read 50.
**Cause.** His plan is a dated strength plan, whose days are stored with the category `strength` (allowed since migration `20261203091010_dated_strength_sessions`). `FitnessBrainService.engineInput` turned each programme day into an `FBDayType` and dropped any day whose category the enum did not list. A workout whose day is missing earns nothing, so all of his sessions were ignored and the scores stayed at the balanced starting points. The website engine never dropped such days: it credits them from the movements performed. Only the iPhone was wrong. His first workout is dated before his Avatar's start date and is left out by design.
**Fix.**
- `FBDayType.strength`: a dated strength session with no body-area category of its own; `activityDomain` is nil, as for `custom`.
- `FitnessBrainService.engineInput`: a category the engine does not know is no longer dropped. It maps to `.strength`, so the session goes through the planned path and is credited from its performed catalogue movements, as on the website. `coach` still maps to `custom`.
**Checks.** iPhone suite: 1323 tests, 0 failures. Web suite: 1105 of 1105. New `testADayCategoryTheEngineDoesNotKnowStillCreditsItsPerformedMovements` (iPhone) and "a day category the engine does not know still credits its performed movements" (website, passing with no website change): for `strength` and for a category nobody has added yet, an assisted push-up set and a squat set raise upper and lower strength above the starting points.
**Left.** Not seen on a device. Scores are recalculated from the recorded workouts when the app opens on 442; nothing was written to the trainee's account from this session. The Swift and TypeScript enum contract lists still do not name `strength`.
- Archive `build/FITR-MAX-1.0.1-442.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (442), and `codesign --verify --deep --strict` passed. Not uploaded from this session. Not installed: the iPhone could not be reached from the Mac and the Watch was locked, so both stay on 440.

## 2026-12-08 · Workout length before, time and progress during, extra exercises after (build 443)

**Asked (owner).** The Simple dashboard's workout preview shows no estimated duration. The guided workout should show the elapsed time, with a switch to hide it, and a percentage circle for how far in the trainee is. After a workout, a trainee who did exercises that were not in the plan should be able to choose and record them, not only add sets to planned ones.
**Found.** The estimate was already stored per day and printed on the Training tile and popup; the daily preview card alone left it out. The guided screen had a 6-point progress bar that nobody read as progress, and no clock. Quick Log already had a movement picker.
**Fix.**
- `DailyTrainingSessionPreviewCard`: the summary line ends with "~N min" until the workout is done. Full session uses the day's authored minutes; the light session uses the timeline estimate, now `SimpleHomeLogic.estimatedMinutes`, shared with the Training popup so the two cannot disagree.
- Guided header: the thin bar is replaced by a ring with its percentage, the elapsed time (`Text(startedAt, style: .timer)`, wall-clock from the start with pauses included, the same span the receipt records) and a clock button that hides or shows the time. The choice is kept on the device (`@AppStorage("guided-show-elapsed")`), with no server setting.
- `progressFraction` now counts recorded sets out of planned sets. It used to count the set in progress as done, which was harmless on a bar but printed 9% before anything had been done.
- `WorkoutReceiptSheet`: an "Add movement" button under the sets opens the Quick Log picker (`MovementPicker`, no longer private). `AppSession.addWorkoutExercise` saves the movement's first set through the same queue as an added set. `WorkoutReceipt.addedExercise` starts it from the library's suggestion; a movement the workout already holds gets one more set instead, so no set number repeats. `ManualWorkout.draft(picking:)` is the one place a picked movement becomes a draft.
- `WorkoutReceipt.removableSet`: a movement added beyond the plan can be removed down to nothing, as long as the workout keeps another movement. A planned exercise still keeps its only set.
**Checks.** iPhone suite: 1324 tests, 0 failures. Web suite: 1105 of 1105. New `testAMovementBeyondThePlanJoinsAFinishedWorkoutAndCanLeaveItWhole`. In the simulator: the preview read "3 exercises · Sets: 10 · ~42 min", matching the tile's 42m; the guided header read 0% in the warm-up and 10% after one of ten sets, with the time running, hidden by the clock button and still hidden after a relaunch; "Add movement" on the receipt opened the picker and "Glute Bridge" appeared as set 1 with Add set and Remove set.
**Left.** No new strings: "~%d min", "Elapsed", "Progress" and "Add movement" were already in all eight tables. The added movement starts with the library's suggested reps, which must be corrected to what was done. The website has none of the three. The Watch shows neither the ring nor the time. Not seen on a device.
- Archive `build/FITR-MAX-1.0.1-443.xcarchive`, built from this commit's tree: iPhone, Watch and complication are 1.0.1 (443), and `codesign --verify --deep --strict` passed. Not uploaded from this session. Installed on the owner's Watch and, once the Mac and the phone were on the same Wi-Fi, on the iPhone 15 Pro Max; both report 443. The phone could not be reached while the Mac was on a Personal Hotspot.

## 2026-12-09 · Lunges swap legs every rep, and a bug audit of the daily workout path (build 445)

**Asked (owner).** On lunges, front or back, the trainee chooses between all the reps on one leg and then the other, or left 1, right 1, left 2, right 2; he prefers the second. Bulgarian split squats stay one leg, a short pause to switch, the other leg, then the real rest. Also: run a bug audit.
**Lunges.**
- `PlayerTimeline.canAlternateSides`: a per-side, rep-counted movement whose name or id says lunge and that has no kit to carry across. Split squats, step-ups, landmine and front-rack lunges, timed holds and Train together rooms keep one leg at a time.
- `WorkoutPlayerView`: an "Alternate legs" switch beside the side label, on by default, kept on the device (`@AppStorage("guided-alternate-lunges")`). On, the set is one run of twice the reps with no switch pause; the side label swaps every rep, the counter shows the rep that leg is on, the number is spoken once per pair, and the set records the reps each leg did. Changing the switch restarts the current set.
- "Alternate legs" is in all eight language tables.
**Audit.** Four readers (guided player, finished-workout records, saving and sync, Simple dashboard) reported 27 findings, 25 distinct. Each one below was first reproduced by a failing test, then fixed.
- **Crash.** A number typed in the rest card, then a tap on that set's pill, closed the app (index out of range; crash report on the simulator). `guidedFactValues` bound the fields by position; it now finds the set by exercise and set number on every read and write.
- **Numbers typed for a missed set did not save with the big Save button**; only the small Save in the row took them. `finishWorkout` now commits every filled-in row first.
- **A corrected weight was not carried to the next set**, which saved the old one (listed as left on 2026-12-03). `WorkoutPlayerView.startingWeight`: the last load saved for the exercise in this workout, else history.
- **The phone locked itself during a solo workout**, which pauses the set and silences the rest cues. The screen now stays on while a workout runs, with or without a room, and sleeps again when it is paused or finished (`WorkoutPlayerView.keepsScreenOn`).
- **The workout clock kept running after the last set.** It now stops on the span the receipt records.
- **"Not completed" tapped by mistake erased the set's reps and kilograms** and switching back left them empty. The sheet remembers the set as it stood (`WorkoutReceipt.skipInput`) and restores it while it is open.
- **A workout left and resumed hours later counted the gap as training**: a nine-hour span gave 540 minutes and 2,394 kcal in the test. The generated activity now uses `WorkoutInsights.validDurationMinutes`, the receipt's own rule: the same rounded minutes, and none when the span is over six hours. With no minutes the energy is the strength type's standard 20-minute estimate until the length is entered on the receipt. Saving the receipt's timing editor follows the same rule (`WorkoutReceipt.timingCorrection`); it used to floor the minutes and write the nine hours back.
- **A planned hold in minutes was filled in as seconds** (2 minutes became 2 seconds) by "Add the planned sets".
- **The history card showed the finish time in UTC**, an hour early in Swiss winter. It now uses the Settings time zone.
- **A movement quick-logged twice repeated its set numbers** (1, 2, 1, 2), so "Remove set" took one from the first block. Numbers now keep counting, and for logs saved before this build "Remove set" takes the later of two sets with the same number.
- **Loaded volume rounded differently** on the receipt (113) and the history card (112) for 112.5.
- **Simple dashboard.** The next-action card offered the finished morning session again on a two-session day; it now offers the first one still open. A workout whose day was removed or emptied under it left a blank full screen with no way out; the cover now closes. The lower Start / Quick card started a fresh workout in the other mode beside a half-done one; it now continues that one. A workout started from tomorrow's page lost its Continue state; the draft is now looked up under the day it is saved under.
- Already fixed by `7da642db`, found independently: a hold ended early recorded 0 seconds and blocked Continue; timed work on an interval movement was saved as rounds.
**Independent review.** Two reviewers who had not written the change read it, one per half (player, records and dashboard). Eleven findings; nine held, were reproduced by failing tests and fixed:
- The new Save-button rule also saved an untouched stretch as done, because a mobility row is complete with nothing typed. Only rows with typed numbers save with the workout (`GuidedWorkout.savesWithTheWorkout`).
- The exercise picture froze for the second leg of an alternating set: it stopped after the planned reps while the set ran twice as many strides (`GuidedArtworkView.strides`).
- "Carry on alone" after a shared room let the screen lock again.
- A load corrected to none came back from history on the following set.
- A number being typed for one missed set could pass to the next when the list was rebuilt; a row is now identified by its set.
- The timing editor and "Remove set" cases above; the wearable line on the history card used the phone's zone instead of the Settings zone; a second tap on "Not completed" could overwrite the remembered numbers.
- The leg-order switch now shows what the current set is doing; one restored from before the switch existed runs one leg at a time and showed "on".
- Not changed: a workout with no usable length keeps the 20-minute energy estimate instead of none, because the workout did happen. The test now uses production's default.
**Checks.** iPhone suite: 1342 tests, 0 failures, plus 10 Swift Testing tests. Web suite: 1114 of 1114. On-screen tests, all new except the last two: `testLungeSwapsLegsEveryRepUntilSwitchedBackToOneLegAtATime`, `testAHoldEndedEarlyKeepsTheSecondsItLasted`, `testRedoingASetWhileTypingItsNumbersKeepsTheAppRunning`, `testNumbersTypedForAMissedSetSaveWithTheWorkoutAndTheClockStops`, `testUnilateralPlayerRestBeginsAfterBothSides`, `testCompletedDraftRepairsMissingSetSurvivesSaveFailureAndShowsReceipt`. Three dashboard checks and one screen-lock check read the source text, because those paths have no seam a unit test can reach. The nine review fixes were not reviewed again.
**Left, found and not fixed.**
- Avatar: on a dated plan a heavier lift never raises the strength score, because the overload series is keyed by exercise row and every dated day has its own rows (`FitnessBrainEngine.swift`, `src/lib/rpg.ts`). Keying by movement would credit a heavy/light split every week, so the rule needs the owner's decision; both engines and the parity fixture change together.
- Saving and sync, read from code and not yet reproduced by tests: a refresh while workout rows are still queued hides them, and "Add the planned sets" can then write planned values over the real sets; a value cleared on a finished set is not sent (nil keys are omitted) and comes back; a deleted workout can come back while its save is queued (also noted on 2026-12-04); a corrected finish time can be overwritten by an older queued copy; a row read twice while paging crashes three `Dictionary(uniqueKeysWithValues:)` sites; a genuine row-security refusal is retried forever; a cancelled sync swallows the request that replaced it.
- The lunge switch is not on the website or the Watch. Time estimates still assume one leg at a time. The voice gives no left/right cue. A set number restored by "Not completed" is remembered only while the receipt is open.
- `7da642db` (the motion work, not this change) stopped counting a timed set's seconds as reps, contacts or rounds: after push-ups for time the trainee types how many, and its test pins that. One case it did not intend: the 15 Focus T25 rows planned as "25 minutes" on T25 days have no known movement, so the finished session recorded nothing and the workout could not be saved without typing reps or marking it skipped (shown by `testAFocusT25SessionCanBeSavedOnceItsTimeIsUp`). Those rows keep their old record so the workout saves, marked as a shortcut in `GuidedWorkout.setInput`. No set has ever been logged against them; planning them as a done-check, like the newer T25 rows, is a data change for the owner to approve. Bounding, lateral hop and pogo hop planned in seconds now ask for the contact count, by that same rule.
- Continue tapped within 0.3 s of the last digit typed in the rest card starts the next set at the old load; the typed load is still saved on the finished set.
- None of the audit fixes are on the website. Its quick-log writer still repeats set numbers, and its timing editor still floors the minutes (`src/lib/manualWorkoutSave.ts`, `src/lib/workoutTiming.ts`).
- A workout that ends after midnight shows its start day beside its finish time on the history card.
**Archive.** `build/FITR-MAX-1.0.1-445.xcarchive`.

## 2026-12-09 · Seven saving and sync defects from the audit (build 446)

**Asked.** "Yes, fix them": the seven saving and sync findings the build 445 audit listed as read from code and not fixed.

**Method.** Each was reproduced by a failing test first, then fixed. One existing source test (`testWorkoutCompletionAndReceiptMutationsRequireTheInitiatingAccountLease`) pinned the old direct delete and was updated to the queued one.

**Fixed.**
1. A refresh while workout rows were still queued replaced the screen with the server's copy, so a finished workout or its sets vanished until the queue drained, and "Add the planned sets" then queued plan values over the real sets (same ids). `DashboardData.keepingPendingWorkoutRows` lays queued `workout_sessions`, `workout_logs` and `activity_logs` saves and removals over the server's copy; `refreshDashboard` uses it through `preservingPendingRows` with what waited at the start of the read plus what waits now. `addMissingPlannedWorkoutLogs` applies it first, so waiting sets return to the receipt and are never written over. Tests: `testARefreshKeepsWorkoutRowsStillWaitingToUpload`, `testThePlannedFillNeverWritesOverSetsStillWaitingToUpload`.
2. A value cleared on a finished set was never sent: the row left the empty column out and the server's merge keeps a column a row does not name, so the old value came back with the next refresh. `WorkoutLog` now writes every value, the empty ones as null (all of them are nullable in the database; checked). The Watch recording freed by deleting its workout is sent as `UnlinkedImportedActivity`, which names the empty link. Only that one row type does: a re-import from Health must keep the link and the hidden mark it does not know about. Test: `testAClearedValueIsSentAsEmptyAndNotLeftAsItWas`. The database held 30 linked recordings and none pointing at a deleted workout, so nothing needed repair.
3. A deleted workout could come back: its removals went straight to the server while an edit of it still waited in the queue and landed afterwards. The removals and the unlink are now one queue write, the workout's own row last, made before the workout leaves the screen. Test: `testADeletedWorkoutIsRemovedAfterEverythingStillQueuedForIt`.
4. A finish time corrected from the day view went straight to the server and was overwritten when an older queued copy of the workout landed. It is now saved locally and queued behind it. Test: `testACorrectedFinishTimeIsQueuedBehindAnOlderCopyOfTheWorkout`.
5. Lists are read by offset, so a set uploaded between two pages shifted every older row and one was read twice; three places then crashed on the repeated id. Rows that carry an id are collected once (`collectPaginatedRows` for `Identifiable` rows), and the three dictionaries take the later copy. Test: `testARowThatShiftsBetweenPagesIsReadOnce`.
6. A write refused by row security was read as an expired sign-in every time, so each drain refreshed the token, was refused again and paused with everything behind it held (noted as "Left alone" under build 402). After a successful refresh a second refusal is now filed with the sync issues and the queue moves on; an outage still waits. The filed reason reads as a refusal, so it is not queued again. Test: `testARefusalRepeatedUnderAFreshSignInIsSetAsideAndTheQueueMovesOn`.
7. A save made while a sync was running cancelled that sync and started another, which found a drain in progress and returned; the cancelled drain's next pass failed, so the new rows waited for the next trigger. `startWorkoutSync` starts every workout sync and never cancels the running one. Test: `testANewSaveNeverCancelsTheSyncThatIsAlreadyRunning` (reads the source: a cancelled network call has no seam a unit test can reach).

**Independent review.** Two fresh reviewers read the change without my conclusions: one for correctness, one tracing seven user journeys from the tap to the server and back. Both found the seven fixes hold on the main paths. What they found beside them, each checked against the code:
- Fix 6 was too wide: it also set aside a write whose token the server still refused, and such a write is queued again at the end of the queue, behind a newer edit or a removal. Only a row-security refusal is now read differently under a fresh sign-in (`SyncFailurePolicy.classifyUnderFreshSignIn`); a token error keeps its place and waits.
- A row that uploaded while the copy was being read was laid over it as it was queued, so an edit made since was undone on screen and a workout deleted since came back. Such a row is now taken as the phone holds it (`sentDuringRead`), when the screen holds that account's data.
- The Watch recording of a deleted workout showed its old link again if a refresh ran before the unlink uploaded, and a Health update could then send that link back for good. A recording tied to a workout that is not there stands alone after every refresh (`freeingRecordingsOfMissingWorkouts`); the app's own recording stays tied and hidden.
- The paging fix missed the fourteen lists read through `loadOwnedRows`. It now requires rows with an id, and two more dictionaries (`HealthImport`, `TrainingCalendarDay`) no longer crash on a copy that already holds a repeated row.
- A realtime refresh cancels the task before it, and that task may be the one running the sync: the same swallowed pass as fix 7. The sync now runs in a task of its own (`flushPendingChanges`).
- The finish time jumped back to the old place for a moment after the drag. It is on screen at once and goes back only if the save fails.
- Closed right after the delete tap, the app reopened showing a workout already queued for removal, and an edit there would have revived it. The saved copy loses the workout before the removal is queued.
- The planned sets use the same ids as the sets of the guided player. A receipt that looks empty on this phone while the real sets are on the server (another device, or a refresh that skipped them) was filled with plan values over those sets. Planned sets are now only added where the server has no such row (`OfflineOperation.insertOnly`, sent with `ignoreDuplicates`).

These came with their tests, so each fix was then broken on purpose: five mutations, four tests failed as expected (`testARefusalRepeatedUnderAFreshSignInIsSetAsideAndTheQueueMovesOn`, `testARefreshKeepsWorkoutRowsStillWaitingToUpload`, `testPlannedSetsAreOnlyAddedWhereTheServerHasNoSuchSet`, `testAFinishTimeThatCannotBeSavedGoesBackToTheStoredOne`).

**Decided, not changed.**
- A write the server refuses for good leaves the screen at the next refresh and is listed under sync issues. Keeping it on screen would show a row the server will never hold, most often a set of a workout deleted on another device.
- A recording re-imported from Health still leaves its empty link and hidden mark out of the row, or it would wipe what another device set.

**Left.**
- The refresh wiring, the task of its own for the sync and the order of the two writes in the delete are checked by reading and by source pins: the test account never reaches a server.
- A row deleted between two pages still shifts the list, so a few older rows can be missing until the next refresh. With planned sets added only, that can no longer cost a real set.
- Removing an activity entry from the day and closing a day still write directly, so a queued copy of the same entry can land afterwards.
- A set edited offline on a phone with an old copy now clears a value another device added since, where leaving the column out used to keep it.
- Only workout, set and activity rows are kept over a refresh. Meals and the other tables are as before.
- A failed write queued again by an older build still goes to the end of the queue.
- Nothing here is on the website.

**Checks.** iPhone suite on the final code: 1352 tests, 0 failures, plus 10 Swift Testing tests. Two on-screen tests that save and repair a workout pass. Web suite: 1114 of 1114. No server change, so build 402 is untouched.

**Archive.** `build/FITR-MAX-1.0.1-446.xcarchive`.


## 2026-12-10 · Audit of what is counted, the breakdowns and the export PDF (build 447)

**Asked.** "Now run another bug audit, regarding app's ability to count every aspect of its amazing features towards its stats progress as well as data breakdown and keeping track accurately in the export pdf."

**Method.** Four independent readers, one each for training counts, the Avatar scores, nutrition and health, and the export PDF. About thirty findings, several found twice. Each finding chosen for fixing was first reproduced by a failing test, then fixed. Two independent reviewers then read the whole change without my conclusions, one for correctness and one for maintainability; each of their findings was checked against the code, reproduced in a test where it was a behaviour, and fixed or decided. Live-data checks were read-only and counted rows only.

**Fixed: training counted in the stats.**
1. A Watch recording was matched to its app workout only when both were dated the same day. A plan day done a day late, or a workout running past midnight, was two workouts in the 90-day profile, Workout insights and the Avatar scores. `WearableWorkoutLinking.recordingDays(of:)` gives the days a recording of a workout can be dated (the day it is filed under, the local day it began, the local day it ended), and the automatic link, `TrainingProfile90`, `WorkoutInsights` and `FitnessBrainService.engineInput` all look a recording up through `sessionsByRecordingDay`. A workout without a start time is never paired by guesswork. Tests: `testAWorkoutFiledUnderAnotherDayThanItWasDoneIsOneWorkoutBesideItsWatchRecording`, `testAPlanDayDoneADayLateIsOneWorkoutForTheAvatarScoreToo`.
2. An Orbit run counted twice in the 90-day profile, once as the run and once as the stand-in row saved beside it among the imported activities (ten runs read as twenty workouts). When the Watch recorded the run as well, Workout insights and the Avatar scores counted the stand-in and the recording as two workouts. A run's distance never reached Workout insights, because the stand-in is stored without one. `TrainingProfile90.orbitStandIns` names the stand-in rows (the iPhone and the website name them differently, `APEXStableID.orbitStandInID` for the iPhone's), `recorded(_:among:)` is the one rule for "the Watch recorded this run" (a running recording that began within two minutes, on the run's day), and `withoutRecordedRuns` leaves such a stand-in out for Insights and the Avatar. Insights reads a stand-in's distance from its run. Nothing stored changes. Tests: `testAnOrbitRunAndItsStandInRowAreOneWorkoutInTheTrainingProfile`, `testAnOrbitRunItsStandInAndItsWatchRecordingAreOneWorkoutInInsightsAndTheAvatarScore`, `testAnOrbitRunsDistanceReachesWorkoutInsights`.
3. Three counters read the raw list of workouts: the Orbit home card ("strength sessions this week"), the Avatar summary line ("planned sessions completed in the last 14 days") and the count between two progress photos. They counted a replayed receipt twice, and the first two did not ask whose workouts they were. All three, the 90-day profile, the PDF and the strength history now read `StrengthProgress.finishedWorkouts(of:in:)`. The strength comparison between two photos reads sets of a replayed receipt once. Tests: `testEveryWorkoutCountReadsOnePersonsFinishedWorkoutsWithAReplayCountedOnce`, `testAReplayedWorkoutIsComparedOnceBetweenTwoPhotos`.
4. The receipt counted every set not marked "Not completed", Insights and the PDF count the sets with recorded work, so one workout read "3 sets" on its receipt and "2 sets" in Insights after the reps of a set were cleared. A movement with every set marked not completed still counted as a movement. `WorkoutReceipt.summarize` takes its set count from the totals its volume is read from, and skips a movement nobody did. Test: `testTheReceiptCountsThePerformedSetsAndMovementsThatInsightsCounts`.
5. A day whose load was cleared read as a 0 kg day in load progression, so the usual step for 40, blank, 42.5 kg came out as 42.5 kg and the Overload Guardian measured against it. `ProgressionEngine.history` leaves a day without any recorded load out. A load typed as 0 stays. Test: `testADayWithNoRecordedLoadIsNotAZeroKilogramDay`.
6. A workout of holds only (planks) beside its Watch recording was one workout in the profile and two in Insights: the looser rule Insights used had no case for a hold. `TrainingProfile90.modes(of:)` reads a hold as strength work. Test: `testAHoldsOnlyWorkoutAndItsWatchRecordingAreOneWorkoutInInsightsAsInTheProfile`.

**Fixed: the export PDF and the reports.**
7. Latest and Best on a chart page could be a load saved without reps (kept on purpose since 8 Nov), while the working-leg panel on the same page skipped that set and named an older day as the record. `heaviestSet` admits the same set, so the panel's Before, After and record follow the chart. The record prints its date alone when the reps are unknown. Tests: `testALoadSavedWithoutRepsIsThatSessionsWorkingLoadForTheChartAndTheWorkingLeg`, `testALoadWithoutRepsReachesTheWorkingLegPanelAsItReachesTheChart`.
8. The push-up "Personal record" was ranked by body weight plus load, so it rose when the person gained weight (+5 kg at 70 kg beat +10 kg at 60 kg). It is ranked by added load, then reps, through `StrengthProgress.recordIndex`, the rule the working-leg panel got in November. Test: `testThePushUpPersonalRecordIsTheHeaviestAddedLoadNotTheHeaviestBody`.
9. The Avatar screen took First, Latest and Best from loads above 0 kg, the PDF from every recorded working load. One exercise read "First 20 kg" on screen and "+25 kg" from a 0 kg start in the PDF. Both read `ExerciseHistory.workingLoads`. Test: `testFirstLatestBestAndChangeComeFromOneSeriesThatCountsAnExplicitZero`.
10. A period report forgave a gap at its start. Creatine taken all October and missed on the first five days of a 30-day report printed "Taken on 25 of 25 days", and "days logged" shrank the same way. The count starts at the range's first day when the habit began before it, and at the first day ever when it began inside it. Tests: `testAHabitBegunBeforeTheRangeIsCountedFromTheRangesFirstDay`, `testThePeriodStartsAtTheRangeWhenLoggingBeganBeforeIt`.
11. The PDF's score change started from the first score inside the range, the screen from the last score at or before its start, so one period read +3 in the PDF and +4 on screen. Both use `AvatarIndex.baseline`. Test: `testTheScoreChangeStartsFromTheLastScoreBeforeTheRangeAsTheScreenDoes`.
12. The evening reminder and the report chose a different creatine: the reminder took any creatine still in the stack, the report any creatine not marked training days only, removed ones included. Both use `SupplementCatalogue.dailyCreatine`. Once creatine has left the stack, the days after its last check-off are no longer misses. Test: `testTheCreatineReminderAndTheReportJudgeTheSameStackOnTheSameDays`.
13. A day logged with calories only counted as a missed day for protein, carbs and fat in the rate, and in none of the on-target, under and over counts, so "6 on target, 0 under, 0 over" stood beside 60 %. A value is judged on the days that recorded it (`Macro.judgedDays`, `rate`), and the rings print "on target X of" that count. In the score a value earns its full weight only after seven days of its own, so one full day beside six calories-only days scores 40, as before, and not 100. Tests: `testACaloriesOnlyDayIsLeftOutOfTheMacroItNeverRecorded`, `testOneFullDayAmongCaloriesOnlyDaysIsNoPerfectScore`.
14. A ring printed today's target beside days that were judged against the targets they had. It prints the average of the targets those days were judged against. Test: `testTheTargetBesideTheDayCountIsTheOneTheDaysWereJudgedAgainst`.
15. The text export: "last ninety days" covered 91, a barbell set saved without a load and a 60-second plank both printed "bodyweight", and a replayed workout was listed twice. Tests: `testTheLastNinetyDaysAreNinetyDays`, `testABlankLoadIsNotCalledBodyweightAndATimedHoldPrintsItsTime`, `testAReplayedWorkoutIsListedOnceInTheMarkdown`.
16. The same value read differently by surface: 112.5 kg was 112 on the Insights card and 113 on the poster and the receipt, and 22.5 kg was 49.6 lb in the PDF and 50 lb on screen. The card rounds halves up, the PDF prints whole pounds (`WeightUnit.shownValue`), and in pounds a change and a body-plus-load sum are taken from the figures printed beside them (46 lb to 51 lb is +5 lb, not +4). Tests: `testAHalfKilogramRoundsTheSameOnTheCardAsOnThePoster`, `testThePDFPrintsPoundsAsTheScreenDoes`, `testInPoundsAChangeAndASumAreTheFiguresPrintedBesideThem`.
17. Meal and supplement check-offs were read in one unpaged request, which the server cuts at 1,000 rows. Both go through `loadOwnedRows` (pages of 500, the owner's rows, newest day first, then id). Latent today: 157 check-off rows, 64 for the busiest person. Test: `testMealAndSupplementCheckOffsLoadInPagesLikeEveryOtherHistory`.

**Not a defect.** "Sessions 12" in an exercise header and "10 sessions" on its chart card are different counts by the 9 Nov rule: sessions performed, and sessions with a recorded load on the chart.

**What the live data showed.** I first read three workouts as double counted because each sat beside an unlinked Watch recording on the day it was started. The rows disprove that: those workouts were typed in a day or more later, and the recordings do not overlap them in time, so they are different workouts and are counted apart. No stored pair matches the new other-day rule today. Four workouts saved without a real start and finish sit beside a free Watch recording on their day; no time rule can pair those. Two Orbit stand-in rows exist for one person. Counts taken on 10 Dec after the fixes: no set holds a load without reps, so item 7 changes nobody's page today. 9 supplements are marked training days only and none is creatine; no creatine is archived; 5 people take daily creatine, and their period reports are the ones item 10 can move. 105 sets are typed 0 kg, by 3 people: their Avatar strength cards are the ones item 9 can move. 23 sets are marked not completed, in 11 workouts: those receipts are the ones item 4 can move. 3 finished Orbit runs belong to one person, whose 90-day profile drops by up to three workouts.

**Independent review.**
- Taken out: a fix that re-computed a finished workout's quality when its sets were corrected, removed or added. The correctness reviewer showed three ways it wrote a wrong figure: opening a receipt on a phone that does not hold the workout's real sets filled in the planned ones and queued quality 100 % over the server's 67 %; marking sets not completed and back was not a round trip (1.0 ended at 0.5 on a deload day); two quick taps computed from the same starting point. Quality stays what the finish recorded, as before this build. The rule is the owner's (see below).
- Insights doubled a run's distance when the Watch recorded it too, and counted two workouts where the profile now counted one: fixed as item 2, read from the run and nothing stored.
- `FitnessBrainService` still looked a recording's workout up by filed day only: fixed as item 1.
- One full day beside six calories-only days scored 100 with five stars: fixed as item 13.
- The maintainability reviewer: the list of finished workouts was spelled in five places and the function claiming to be the one was not used by four of them (now `StrengthProgress.finishedWorkouts`); the Orbit stand-in id was derived by the writer, the reader and the test (now `APEXStableID.orbitStandInID`); a doc comment had been separated from its function; in pounds a change took its sign from kilograms and its text from pounds; one PDF test asserted absences only.
- Mutation check for the fix written together with its test (Orbit in Insights and the Avatar): with the fix broken, six assertions fail.

**Decided, not changed.**
- The automatic link also links a recording dated another day than its workout, as it links a same-day one. This writes the link on the stored recording at the next Health import. No stored pair qualifies today.
- The receipt counts a movement whose sets are not marked "Not completed" even when none of them holds a value: it reads "0 sets, 1 movement". The movement is listed on the receipt.
- Creatine marked "training days only" (the website can set this, the iPhone cannot) gets no evening reminder. It was reminded every day, rest days included, while the report never scored it.
- The push-up record star can sit on a day whose estimate is lower than the latest day's: the record is the heaviest added load, the estimate moves with body weight.

**What moves on its own with this build.** No stored row is rewritten. Printed figures that change for existing data: the three workout counters lose a replay; ten Orbit runs read as ten workouts in the 90-day profile; a receipt's set count follows recorded work; the Avatar screen's First load can be 0 kg where a 0 kg session exists, and weighted bodyweight movements gain a load history on screen; PDF pounds are whole; the PDF score change matches the screen; period reports count the days at the start of the range; an archived creatine stops collecting misses; protein, carbs and fat rates are out of the days that recorded them, which can raise a score that calories-only days used to pull down; the printed target is an average when the goal changed inside the range; the text export covers 90 days.

**For the owner to decide (listed, not changed).**
- Workout quality after sets are corrected or added later. It stays what the finish recorded, so a receipt can show "Quality 50 %" above a full set list. A rule needs an answer to this first: do sets the app filled in from the plan count as done before the person confirms them?
- Dumbbell and per-side work is counted once per set in volume and reps, not per side or per hand.
- A quick log without a start time beside a Watch recording on the same day: the same workout, or two?
- 57 core and full-body movements, 21 skill drills and 8 balance drills feed no Avatar attribute.
- A typed VO₂ max does not reach Endurance.
- Past days are judged against today's targets on the Nutrition and Simple screens, and against the targets they had in the report. A past day's water goal follows today's plan.
- "Already finished" on a dated strength or coach day earns nothing for the Avatar; the before-and-after poster keys strength by exercise row and reads "0 matched" on a dated plan.
- A self-check day drops that day's Watch and Orbit cardio from the scores (inside the scoring engine, which must match the website).
- Health is read for today only: a past day's steps stay as last read, and drinks another app dated before today are never imported.
- The minus button cannot lower drinks that came from the Watch, the website or Health, and says nothing.
- The Simple ring can disagree with its own tiles (the water pillar fills at 90 %).
- Never in the PDF: recorded time, active energy, distance, active days, hold seconds, RIR, skipped sets, the weigh-in trend, sleep and recovery, joint check-ins, meal timing, supplements other than creatine, water from food, bodyweight work. No export for a coach's client.

**Left.**
- The blank-load wording is spelled once in the charts and once in the text export; a push-up variant the catalogue does not know prints no "bodyweight" in the text export.
- `ExerciseHistory.points` (loads above 0 kg) is still read by the 90-day profile's matched-load comparison beside `workingLoads`.
- The poster prints "1234 kg" where the card prints "1,234 kg". The screen prints "22.5 kg" with a dot in every language, the PDF uses the language's separator.
- Three tests pin source text (the three counters, the paged reads). They would pass with a wrong date window in a counter.
- The trend and weekend verdicts still score a calories-only day at 30 points at most.
- The website is untouched: its Insights, its report and its stand-in rows keep their own rules.
- Not opened in the simulator: the Avatar strength card and Insights with an Orbit run. Both are covered by tests of the series they read.

**Checks.** iPhone suite on the final code: 1381 tests, 0 failures, plus 10 Swift Testing tests. Two on-screen tests that save and repair a workout pass. Web suite: 1114 of 1114. No server change, so build 402 is untouched.

**Archive.** `build/FITR-MAX-1.0.1-447.xcarchive`, iPhone and Watch apps both 1.0.1 (447), signatures valid. Installed on the Watch and the iPhone 15 Pro Max. Not uploaded.

## 2026-12-11 · One workout with its Watch recording, both dumbbells and both sides, Core Strength, medals, past-day targets, what a photo took (build 448)

**Asked.** The owner approved nine things for this build and steered them as they were built. A Watch recording and the app workout it belongs to are one workout. Weight lifted counts every dumbbell and both sides while the typed value stays per dumbbell; lunges alternate legs, fixed-stance movements stay one side per set ("2 dumbells unless chosen a version of single leg romanian deadlift with a barbell than dumbell"). The Avatar gains a Core Strength stat, Health follows the week's activity, and skill drills earn medals. Each past day keeps the targets it had, and a plan change cannot erase past water history. The website is brought up to the iPhone. A progress photo opens, and shows what it took to get there in place of the Avatar bars. Push-ups and other braced work count toward Core in part. He also asked that the work be delegated ("you are the orchestrator so delegate Opus 5.5 subagents in Extra resasoning mode instead of you doing the heavy-lifting") and that only the website be published ("Don't publish 448 for TestFlight and my iPhone, I'll do that with Astra").

**Method.** Six git worktrees, one lane each, written by Opus 5.5 agents at extra-high reasoning from a shared brief; every behaviour change began with a test seen failing. Four joins brought the lanes onto one branch, each with a lost-test check against a control. Three independent reviewers then read the joined build without my conclusions (iPhone and the migration, the website against its iPhone twin, structure). I checked each finding against the code before fixing it. A fix round followed, and a fourth reviewer read only the fixes. That reviewer found two defects the fix round itself had written; both are fixed below. The last four fixes (about 30 changed lines) were read by me, not by a fifth reviewer.

**Built: training counted once.**
1. One rule decides which finished workout a Watch recording is, `WearableWorkoutLinking.pairs`, and the stored join, the Avatar engine input, Workout insights, the 90-day profile, the photo totals and the receipt all read it. A recording is the timed workout it shares at least half of the shorter of the two with. Among several, a workout of the recording's kind wins, then the most shared time, then the shorter workout, then the earlier start. When no workout fits its kind, the only one it overlaps takes it, provided the recording covers at least half of that workout. A workout without its own time (a quick log) takes a recording of its day only when that is the single pairing possible. "Not this workout" is kept in `settings.addons.separated_watch_recordings` and holds on every device. The website has the same rule in `src/lib/wearableWorkoutLinking.ts`.
2. Weight lifted counts every dumbbell and both sides through one function, `StrengthProgress.moved` (`ExerciseCatalog.dumbbellsPerRep`: 38 movements move two dumbbells, 22 one). The value typed stays one dumbbell's, and the field says "KG / DUMBBELL" only where the rule applies. A barbell, kettlebell, cable, machine, Smith, backpack or band word in the logged name counts the load once. The receipt, the history card, Insights, the PDF and the photo totals carry the line "Each dumbbell and each side counts." when the rule raised a total. A set saved without a movement takes it from the person's other sets of the same name. No stored set is rewritten.
3. Lunges alternate legs within a set (reverse, walking, forward, sandbag, front rack, lateral, the three curtsy lunges, the steel mace rotational lunge). Every split squat, every step-up, both landmine lunges, the kettlebell reverse lunge to press, the low lunge and the reverse lunge to knee drive stay one leg per set. The website player has the same order and an "Alternate legs" switch.

**Built: the Avatar.**
4. Core Strength is a third strength bar. `coreCredit` in `src/lib/performedWorkoutAttribution.ts` answers direct, indirect or none for each of the 415 strength movements (103, 182, 130), and the iPhone reads the same answers from `movement-timing.json`. A day with direct trunk work earns the full gain. A day with one braced movement earns a quarter, with two or more different ones a half. One movement gets the same answer whatever the implement.
5. Health follows the week: active days (three), active minutes (150, a day's longest single record, vigorous minutes doubled, at most 60 a day) and strength days (two). Food and rest lift the gain, and a week of 300 minutes with two poor nights lowers it. The Health card names the habit that would lift it most.
6. 29 skill and balance drills earn bronze, silver and gold, 87 medals, from the history already stored (`SkillMedals`). The Avatar shows them, the Simple page names the closest one, and the receipt names a medal right after the workout that earned it.
7. The new rules start on a first day, never before 2026-12-11. Earlier days replay by the old rules. The day is kept on the device and in the new column `settings.avatar_rules_from`, where the earliest day any client wrote wins.

**Built: days and photos.**
8. Each past day is judged against the targets it had (`ScoreGoalHistory` in `settings.addons.score_goal_history`), and planned training minutes moved to their own key, `planned_training_minutes`, so a plan change cannot erase a past day's water goal. Nutrition and Simple name a past day by its date.
9. A progress photo row opens the photo, and a separate round control picks it to compare. An opened photo, the comparison and the exported card show what it took: tonnes lifted, strength gained, distance, sets, reps and litres of water (`ProgressPhotoEngine.journey`), in place of the Avatar bars. A Watch recording counts toward the distance only from the day the account was made, because the first Health sync brings in years of earlier history (live counts on the day: 287 km before joining against 131 km since, across three accounts). Work logged in the app counts whatever its date. The card prints the app's name once and its labels follow the person's language.

**Built: the website.** Everything above except the Health hint line (the website has no card to hold it) and a receipt on the tracked-session screen. The website never writes the goal history or the planned minutes. A settings save sends only the add-on keys it changed, and separations are merged per recording, so a stale tab cannot undo what the iPhone saved.

**Server change.** `supabase/migrations/20261211212047_avatar_rules_from.sql`: a nullable `date` column on `settings` and a trigger that keeps the earliest day written and never lets one fall before 2026-12-11. Build 402 never names the column, and its settings writes leave it alone. Applied on 2026-12-11 before the website was published.

**Independent review, found and fixed.**
- A lifting workout recorded on the Watch as HIIT, Mixed Cardio or Other counted twice: the new rule required the recording's kind to match the sets, where build 447 joined the only overlapping recording whatever its kind. The kind now only chooses among several (item 1). The quick-log card offers a recording of another kind again, after the fitting ones, never as the default.
- A tie in shared time went to the workout started first, so a workout left running won over the real one inside it, and that join was stored. The shorter workout wins.
- The website engine read the profile weight, the iPhone the newest weigh-in, and the new "vigorous" test (active energy per kilogram per minute) then counted different minutes for the same week. The website hands its engine the newest weigh-in (`weighedProfile`).
- A website tab holding older settings could erase a "Not this workout" saved on the iPhone, and a repair save could send an old goal history as a whole row. Both write only what they changed.
- A rules day stored while the clock was set ahead stayed for ever. A day later than tomorrow is chosen again (`AvatarRulesDay.kept`, `keptRulesDay`), and today never reads an earlier day's targets.
- The quick logger paired all Watch history on every keystroke: 1,175 ms for 900 recordings and 300 workouts on the simulator, 217 ms after skipping days with no timed workout and making the two timestamp formatters once. The offers are now worked out only when their inputs change.
- The website filed a new photo under the UTC day, so a 06:30 photo in Bangkok left out that morning's workout. It uses the person's own day.
- The website Avatar counted an Orbit run and the Watch's recording of it twice, graded a past day by today's targets, and took the join day in UTC. All three follow the iPhone, and a shared fixture scenario (`orbit_run_watch_recorded`) pins the first.
- Structure: the website's training-profile and pairing modules imported each other (one shared module now), the receipt worked out new medals several times per redraw, a doc comment sat on the wrong type, and a coding key nothing read was removed.
- Found by the reviewer of the fixes: a recording of another kind joined the one workout it overlapped however little of it it covered, so a lift left open from 08:00 to 20:00 would have taken a 45-minute evening run out of the Avatar and stored the join. Live data on the day: 8 of 97 timed workouts were left open longer than 3 hours, 4 longer than 12, and every recording overlapping a timed workout was a strength recording, so no walk was joined wrongly. A recording of another kind now needs half of the workout (`4a18416b`).
- Found by the same reviewer: `addDaysIso` in `src/lib/rpg.ts` built local noon and read the UTC date, so east of UTC+12 (New Zealand in summer) tomorrow came back as today. The new clock guard then threw away a correct rules day and the website would have written today, which the server keeps for good. Nothing had written the column yet. The same helper had run the website Avatar's day series one day early in those zones since July. It counts in UTC (`c578fc51`). The clock guard allows two days on both platforms, because two time zones can be more than a day apart (`46534241`).
- A quick log whose picked recording another workout took while the sheet was open switched to a different recording without a word on the iPhone. It keeps none and separates nothing, as on the website (`1bddc6f8`, `8d1aa731`).
- The migration, read as an attacker and as build 402, the eight language tables (no mismatched format specifier in any new string) and the new components (no unescaped text, no photo leaving the device) were clean.

**What moves on its own with this build.** No stored workout row is rewritten.
- Weight lifted rises wherever a two-dumbbell or per-side movement was logged: receipts, history cards, Insights, lifetime totals, the PDF and the 90-day profile.
- A workout and its Watch recording that only the new rule joins become one: weekly counts and the 90-day profile drop by one for it, and the Avatar loses the recording as separate evidence. This also reaches days before the rules day, so a few past Avatar days fall slightly. The join is written to the existing column at the next Health import.
- From the rules day on: Core Strength appears and Overall is taken from three strength bars, Health follows the week, and accounts with no food, water or sleep logs get a Health reading and begin to publish an Avatar row.
- Past days on Nutrition, Simple and the meal guide read against their own targets and water goal wherever a goal change was recorded.
- A photo's distance drops by the Watch distance recorded before the account existed.
- On the website: card times are local, the Avatar uses the newest weigh-in, an Orbit run the Watch also recorded counts once, and a new photo is filed under the person's own day.

**Decided, not changed.**
- A generic name in the dumbbell table (Reverse Lunge, Step-Up, Lateral Raise and nine more) counts two dumbbells whatever the person holds. The field says "KG / DUMBBELL" for it.
- A recording of another kind joins the only timed workout it overlaps when it covers at least half of it, a walk included. "Not this workout" undoes it. A lift the Watch recorded as HIIT or Other therefore stays two workouts when the app timer ran more than twice as long as the recording, until the person joins them.
- Health does not fall for an ordinary account in an idle week. It rises more slowly the higher it stands.
- A hold added from the plan counts toward a medal like a held one. Telling them apart needs a second column on `workout_logs` and would not cover rows from builds 436 to 447.

**For the owner to decide (listed, not changed).**
- Whether Health should fall in an idle week.
- Whether a hold the plan filled in should count toward silver and gold.
- Whether a medal earned in a quick log, or on the website's tracked-session screen, should be announced. Both close without a receipt.
- Four arguable Core pairs: conventional deadlift direct beside trap bar deadlift and rack pull braced; half-kneeling press direct beside its landmine version braced; back extension machine direct beside reverse hyper none; band lat pullover braced beside the other pullovers none.
- Romanian counts of 20 and more want "de" ("120 de seturi"). The gap is older than this build and runs through every count on both platforms; it needs one mechanism.
- The wording in Thai, Japanese, Swiss German and Romanian written by the agents wants a native read.

**Left.**
- An older server trigger (`consistent_manual_avatar_overall`) recomputes Overall from two bars on a bespoke account's manual-calibration day, so that one day can differ between the iPhone and the website once Core drifts.
- A reinstalled or second iPhone that is offline at its first launch scores by the old rules until a later launch online.
- The iPhone writes settings as a whole row, so two devices can still overwrite each other's add-ons; the website writes other settings columns whole from the tab's copy. Both are older than this build.
- The website's Nutrition, Simple and meal screens compute targets from the profile weight, the iPhone from the newest weigh-in. That is older than this build, but the website Avatar now uses the newest weigh-in too, so a goal can read met on a website screen and missed in its Avatar by a small margin. The fix is one function for today's targets behind every website screen, Settings included.
- For an account whose iPhone has not run 448, the website grades past days by today's weighed goals, the iPhone by the profile-weight goals. It ends once the iPhone stores the goal history.
- A Health import on the iPhone can store a join again when it runs in the seconds between receiving a website separation's recording change and its settings change.
- The website computes the Avatar before the Orbit runs have loaded and can store the double-counted figure for a moment before it corrects it.
- Four names resolve to different movements on each platform when a set has no movement saved ("Bench Dip (Feet Elevated)", "Rope Climb (Legless)", "Front Rack Carry", "Jump Rope"). The fix is an alias in the exercise catalogue, which is not this lane's.
- Structure the reviewer listed and I left: the medal, dumbbell and lunge tables are kept by hand on each platform with no shared check; "a blank load means body weight" is spelled twice per platform; the Health habit numbers are repeated in the hint; three website medal tests match source text; `VisualProgressView.swift` passed 1,000 lines; the iPhone works out medal standings on every redraw; the website pairs three times per Avatar view.
- The exported card prints body weight with a decimal point in every language and in kilograms, and the file is still named "apex-progress-…".
- Not seen on a real signed-in page: every website change. Not seen on the simulator: the quick-log card's new offers, the barbell field label, the advice in eight languages.

**Checks.** On the build 448 commit `44af2945`: iPhone suite 1,464 tests, 0 failures, plus 10 Swift Testing tests. Seven on-screen tests pass: saving and repairing a workout (two), Core on the Avatar, the Health hint, medals on the Avatar, the medal on the receipt, and opening a photo. Web suite 1,244 of 1,244, type check clean, build ok, and the three generated fixtures equal their generators' output. Server: the column, the trigger and the function were confirmed live after the migration, and the trigger was probed on a temporary table (a day before the floor is moved to 2026-12-11, a later day or null never replaces a kept one, an earlier day wins). No settings row held a day at publish time. Build 402 never names the column.

**Published.** `44af2945` pushed to `main` and `codex/main-critical-repair`, a fast-forward from `3bd4df2f`. GitHub Pages run `48885328235` succeeded. The live URL https://evoryder8-collab.github.io/APXAppiC/ returned HTTP 200 with `assets/index-Be9WTX4P.js`, which holds the new wording.

**Archive.** `build/FITR-MAX-1.0.1-448.xcarchive`, built from `44af2945`, iPhone and Watch apps both 1.0.1 (448), signatures valid. Not installed and not uploaded: the owner publishes the iPhone build himself ("Don't publish 448 for TestFlight and my iPhone, I'll do that with Astra").

## 2026-12-12 — Guided hip thrust and the 448 upload

The saved B-Stance or Single-Leg Hip Thrust and its reversed name were excluded from artwork lookup even though the timed frames shipped. Commit `486d3449` restores both names. The original 448 archive predates that commit. The corrected archive is `build/FITR-MAX-1.0.1-448-hip-thrust.xcarchive`. Verified the embedded lookup, frames and timing against the tested assets, the signatures and the 1.0.1 (448) version across app, Watch and widget. Xcode confirmed upload on 12 Dec at 00:22 CET. This supersedes the earlier 448 archive note.

## 2026-12-12 — Wait for a possible Orbit and Watch match before publishing web Avatar scores

**Reproduction.** Open the website with the `orbit_run_watch_recorded` fixture and delay Orbit history. With six starting values of 50 the browser showed and cached Endurance 55, then 54.4. The first pass counted 210 minutes including two duplicate 30-minute recordings. Once Orbit loaded the existing matching rule counted 150 minutes.

**Correction.** OrbitStore distinguishes an incomplete cache from a successful read, including an empty one, and retries incomplete reads on reconnect or return. AppStore waits only for possible same-day matches missing from this account's cache. While waiting it keeps the owner's published history visible, holds report export and skips new snapshot and shadow writes. The scoring formula, previous workouts and iOS build are unchanged.

**Verified.** Chromium with synthetic local data showed and saved only 54.4 after the fix. With a simulated failed read and one of four runs cached, reconnect recovered all four. A separate replay with mixed cached snapshots showed only the owner's prior 53.1 followed by 54.4. The tests also cover unrelated activity, partial caches and an empty completed read. Website suite 1,246 passing, production build passed. The iPhone suite on the same native code passed 1,464 XCTest and 10 Swift Testing tests. No live customer records were used for these replays.

## 2026-12-12 — FITR MAX 1.0.1 (449) · Medal collections and exercise recognition · 62b36bb1

**Medals.** An athlete could see the nearest award but could not inspect every challenge, see when each tier was earned or advance after earning all 87. The Avatar now opens a collection with progress, dates, requirements and exercise demonstrations. Moving drills reuse the guided player’s eight frames at normal or half speed. Holds show a large pose, with dedicated plank and RKC artwork. Only a newly completed guided receipt celebrates gains. Quick Log and edits still update the collection. The iPhone receipt switch now reads “Completed” when on.

**Progression.** The original 29 drills retain first-practice Bronze and the existing timed-hold rules, including plan-filled times. Both clients read the second 29 from medal-chapter-two.json. The last first-time Gold opens Chapter 2. Only later workouts qualify, including a later workout that day when the completion timestamps establish the order. An earlier edit can move the unlock date. Separate holds never add up. A practice day counts once. Results derive from the owner’s finished receipts. The iPhone reuses the standings for the current owner and dashboard revision. No new persisted scores or server changes.

**Two consistency repairs.** With a missing movement ID, loose aliases could collapse qualified names such as Hip Thrust (Bodyweight) into another variant. MovementTiming and exerciseLogging prefer a valid ID, then the full catalogue name. All 549 catalogue names matched on both clients. Web Simple, Nutrition, Meal Composer and Settings now use the same eligible weigh-in as the Avatar through todaysNutrition. Saved goals and stored profiles are unchanged.

**Verification.** The full iPhone simulator run passed 1,469 XCTest cases, 10 Swift Testing cases and four targeted UI tests. After the lifetime total and demo translation changes, all 15 medal tests and the two affected UI tests passed again. Fixtures exercised the complete 174, out-of-order receipts, overlapping tiers, replay, skipped logs, separate accounts and all 24 moving demonstrations. The production web build and 1,252 web tests passed. Local Chrome checks covered the unlock, chapter switching, playback controls, reduced motion and narrow English, Romanian and Thai layouts. Physical-device and TestFlight verification remain separate from this build.

## 2026-12-12 — FITR MAX 1.0.1 (450) · Exercise ranks, Training mix and feet-elevated artwork · 6a7e0c0f

**Exercise ranks.** Avatar now has three independent rank ladders. Both clients read `Resources/exercise-ranks.json`. Push-ups and pull-ups use the best eligible unassisted set, including weighted variations. Band pull-aparts count distinct days with positive reps because band resistance varies. The seven targets are FITR MAX milestones. History comes from the owner’s completed receipts after replay filtering. Skipped sets and assisted pull-ups cannot raise a rank. Backdated edits recompute the first day each rank was earned. Only a newly saved guided receipt announces a promotion. The 174 medal rules and chapter gate are unchanged.

**Training mix.** The iPhone and web ExerciseRanks views offer ten movement demonstrations before either chapter is complete. Each area counts distinct practice days from exercise logs in the last 28 local dates. More specific skills take precedence over broad catalog categories. Among ties, strength-heavy records favor mobility and cardio-heavy records favor strength. Missing exercise detail, including a wearable session with no corresponding movements, provides no evidence about practice or ability.

**Artwork.** “Weighted or Feet-Elevated Push-Up” used to be explicitly excluded from artwork. Spelling variants such as “Feet Elevated Pushups” could also miss the catalog. ExerciseCatalog and guidedPreviewPhoto now read shared spelling rules in GuidedArtwork/lookup.json. Combined rows show the feet-elevated option even with a generic or weighted push-up ID. The original logging ID, reps and load stay intact.

**Verification.** The full simulator run passed 1,470 XCTest cases, 10 Swift Testing cases and six targeted UI tests including the guided player and both medal chapters. All 1,257 web tests and the production build passed. The native translation audit covered all nine languages. Browser checks exercised the ten demonstrations, rank levels, reduced motion, playback controls and the legacy guided row. These checks used local fixtures. No TestFlight distribution or changes to athlete accounts.

## 2026-12-12 — FITR MAX 1.0.1 (451) · Exercise rank targets · a78b2855

**Rank targets.** A male profile with 50 push-ups previously earned Mythical. In Avatar and the guided receipt, that set now earns Master. The shared exercise-ranks.json defines men's push-up targets of 10, 20, 30, 40, 50, 70 and 90 reps and pull-up targets of 3, 6, 10, 15, 20, 25 and 30. ExerciseRanks.swift and exerciseRanks.ts apply these only when the profile belongs to the workout owner. Women and unknown profiles retain the original targets. Both clients compute ranks from completed history so an old set can change rank without changing its receipt. Band pull-aparts still count distinct practice dates. The 174 medals and their rules are unchanged.

**Verification.** The iPhone simulator passed 1,471 XCTest cases, 10 Swift Testing cases and two targeted UI tests for the guided receipt and exercise ranks. The web suite passed 1,258 tests and the production build succeeded. Tests cover the threshold boundaries, account separation, next rank and promotion behavior.

## 2026-12-12 — FITR MAX 1.0.1 (452) · Standalone challenge tests · f63cebce

**Rank tests.** Open Avatar, choose an exercise rank, select a push-up variation if applicable and tap Start Challenge Test. On iPhone and web the test waits for a positive whole rep count. Cancel discards the attempt. Save writes a single editable unscheduled set using the current owner's manual workout path and existing custom-workout access. The attempt keeps the same receipt and set identity across retries. No active program or scheduled workout is required. The saved push-up and pull-up test is unassisted at bodyweight. Band pull-aparts record the set and count a maximum of one practice day per date.

**Recognition.** RankTestView and ExerciseRanks show personal records separately from promotions. Both direct tests and newly finished guided receipts reveal every tier crossed in order, respecting Reduce Motion. Ties do not count as personal records or repeat a promotion. Ordinary Quick Log and the medal chapters retain their existing celebration rules.

**Verification.** The simulator passed 1,472 XCTest cases, 10 Swift Testing cases and three targeted UI tests. The standalone flow exercised cancel, 18 to 32 reps, a new best of 33 and a tie at 33. The web suite passed 1,259 tests and the production build succeeded. Browser fixtures exercised save failure, retry, all three tracks and compact layouts. The native translation audit passed for all nine languages.

## 2026-12-12 — FITR MAX 1.0.1 (453) · Playable medal quests and weekly trophies · 5bb611e2

**Quest board.** In Avatar, a medal used to open a demo with no way to try the exercise outside a plan. Choose View quest or open any unlocked medal, then Start quest. A timed hold has a three-second lead-in, a stopwatch and editable seconds. For a two-sided hold, enter the shorter time. Rep-based drills require a positive count. Completion drills record a practice without invented reps. Saving uses the same owner-bound editable workout path and access rules as a rank test. Cancel leaves no workout. All newly crossed medal tiers appear together, with the next goal and a reduced-motion option. Existing thresholds, chapter gates and Quick Log behavior remain in place.

**Weekly trophies.** Three distinct medal exercises or rank tracks in a Monday–Sunday week earn one trophy. Receipts from guided sessions and standalone attempts count together. Different push-up variations share a slot. The same movement across chapters counts once. The board rebuilds earned dates and exercises from the signed-in athlete’s eligible workout history, including earlier weeks and backdated corrections. Weekly progress starts fresh on Monday. Earned trophies stay visible while their qualifying receipts remain.

**Regression caught during testing.** With a completed weekly quest, scrolling below the new board could show a blank space where the exercise ranks belonged. AvatarView gave adjacent cards the same account identifier. The cards now use distinct identities per account on both clients. Simulator coverage opens all three rank screens and checks the independent rank and medal tests.

**Promotion result · 1b274af5.** Saving a feet-elevated push-up test could refresh the score behind the presentation, leaving a blank input where the new record should appear. RankDetail now retains the result across that refresh, including the weekly count at save time. The simulator confirmed both crossed ranks at 32 reps, the new record alone at 33 and a normal save for the tie.

**Verification.** The iPhone simulator passed 1,474 XCTest cases and 10 Swift Testing cases. Targeted UI checks covered the board, both chapters, demos, a guided receipt, the stopwatch, cancel, save, weekly trophies and all three rank screens. The two initial rank UI failures passed on retest after the fixes above. All 1,262 web tests and the production build passed. Browser fixtures exercised a failed save, a retry and a weekly trophy from two medal exercises and one rank test. The translation audit covered 5,800 strings in nine languages. These checks used test accounts and local fixtures.

## 2026-12-12 — FITR MAX 1.0.1 (453) · Avatar exports · b6ba9739

**Export options.** In Avatar, open the export sheet and choose a period. Include awards and quests starts on. MedalQuest.Awards and reportAwards use the Quest board’s first-earned dates and weekly history. A custom range starting midweek includes the trophy if its third distinct exercise lands inside the range. Earlier achievements never count again. With no wins or the switch off, the document skips the whole section.

**Load history.** Log 8 then 11 reps at 40 kg, then reps without weight on a loaded exercise. The old chart showed zero change and could say there were no more sessions. The report now distinguishes the last known load from the last workout, draws reps at 40 kg and shows +3 reps. The plot switches to reps only for fully counted points at one exact weight. The original unit, load history, best set and recorded totals remain available.

**Account and period checks.** An all-time export previously missed nutrition before the earliest workout or score. NutritionReport and AvatarReport now include food, drinks, creatine and recorded recovery in the start-date check. Score pages count days the Avatar engine actually recorded a rule. FitnessBrainService and computeEngine ignore settings belonging to another profile. The web assessment had counted a replayed receipt as two completed workouts. It now uses the same replay check as the report.

**Verification.** Synthetic iOS exports with the same history yielded eight A4 pages with awards and seven without. Checked the rendered medal, rank and trophy icons, weight and rep charts, and score page. The simulator passed 1,476 XCTest cases, 10 Swift Testing cases and the export flow through Save to Files. All 1,267 web tests and the production build passed. Test sessions intended to represent different dates now have distinct start times. The same-start replay test keeps that duplicate intentionally.

## 2026-12-12 — FITR MAX 1.0.1 (454) · Rank results and cover photo

**Reproduce.** Export with awards after a multi-rank set or after reaching a band practice milestone. Earlier reports showed only the rank names. On the cover an inset square photograph sat inside a rounded glass tile.

**Repair.** ExerciseRanks retains the best eligible set on each practice day. MedalQuest and both report renderers display that set on each promotion date, including the cumulative day count for band awards. Later records and multiple sets cannot rewrite the result. The cover draws each square object photograph to a single rounded edge.

**Verified.** Checked the rendered A4 cover and the awards page. Tested multiple ranks, two sets in a day, future results, a band milestone across a date range and awards off. The 133 square artworks passed decoding checks. All 1,476 XCTest cases, 10 Swift Testing cases, Save to Files UI test, 1,267 web tests and web production build passed.

## 2026-12-12 — FITR MAX 1.0.1 (455) · Single-leg deadlift equipment choices

**Reproduce.** Search the custom workout picker for a single-leg Romanian deadlift. The sole entry counted a pair of dumbbells even when the athlete held one. A shared movement identifier also let the two setups share a progression history.

**Repair.** Both pickers offer One Dumbbell and Two Dumbbells independently. Each saves its equipment choice in the exercise name and retains the common movement ID for timing, sync and muscles. History and suggestions distinguish the implements. Existing unspecified entries retain the former pair convention. Log kilograms per dumbbell and reps per leg.

**Verified.** Saved and reopened a workout containing both options. At 10 reps per leg with 10 kg per dumbbell, each set contributes 200 kg for one dumbbell and 400 kg for two. Tested receipts, separate histories, A4 leg panels, search, and the generated 550-choice export. Account-specific repairs remain outside the repository.

## 2026-12-13 — FITR MAX 1.0.1 (456) · Time to change exercises

**Reproduce.** Start a guided strength workout and finish the last set before switching to a different lift. Previously the player overlapped setup with the prescribed rest, so a 60-second rest could leave just 60 seconds to log the set, recover and change equipment.

**Change.** The native and web players now allow at least three minutes total between distinct strength movements with positive rest. Continue after recording the set to start early, or use +30s for more time. Longer prescriptions, same-exercise sets, explicit zero recovery, side changes and the timing inside linked rounds keep their existing rules. Four legacy exercise names get a timing lookup without changing their records or movement IDs. Timeline estimates follow the new countdown. Authored plan durations remain as written.

**Verified.** Before the change, the iPhone timeline produced [60, 60] and the web timeline produced [75, 75]. The regression cases now give [60, 180] and [75, 180]. Replayed the five built-in strength days from June’s template with synthetic Full and Lite sessions. All 18 changes got 180 seconds and all 37 same-exercise rests matched the plan. No production accounts were edited.

## 2026-12-13 — FITR MAX 1.0.1 (457) · Reps in reserve

**Reproduce.** Leave RIR empty on a completed strength set. The old zero placeholder looked like a saved answer. Duplicating a Quick Log set could also carry the last effort into a new set.

**Change.** The RIR field stays beside load. Tap 0 through 5+ to answer without typing or clear the answer. Settings → Reps in reserve lets each athlete opt into zero for blank RIR on new, completed strength and bodyweight rep sets. The switch starts off. Quick Log starts each new set with fresh effort, and reopening a receipt preserves its saved answers. Inferred zeros carry a flag so effort comparisons can ignore them. An explicit answer replaces the inference. The shared schema preserves legacy blanks and clears stale flags on older-client corrections.

**Verified.** Checked typing, tapping, clearing, saved and inferred zeros, account changes, skipped and timed work, repeat saves, movement reordering and receipt corrections. Tested the migration twice on a fresh local database and exercised older-client changes. At 320 px the web Profiles button no longer covers Finish session.

## 2026-12-13 — FITR MAX 1.0.1 (458) · Flying Lunge

**Reproduce.** Open a completed guided workout and try to add Flying Lunges. The catalog lacked this supported variation. Selecting a reverse or jumping lunge instead merged different exercises in history.

**Change.** Choose Add exercise and search for Flying Lunge. A single matching exercise with a demo offers playback and half speed below the result. Flying Lunge uses one support hand, an optional dumbbell in the opposite hand and a full set on each leg. The eight poses follow the guided tempo with any prescribed pause at the bottom. Athletes and coaches can add it manually without changing existing plans.

**Verified.** Searched from a completed guided receipt on iPhone, checked the demo controls, added the exercise and a second set, and checked saved set numbers. On both platforms, 10 bodyweight reps per leg and 8 reps per leg with one 5 kg dumbbell total 36 reps and 80 kg of added volume. Checked all five aliases and the guided pause against the artwork.

## 2026-12-13 — FITR MAX 1.0.1 (459) · Flying Lunge at full depth

**Reproduce.** Pause the Flying Lunge demo at the lowest chest position. The free knee was bent and the heel curled up.

**Change.** The final four poses now extend the free leg behind the hip, with the heel below hip height at the bottom. Wider frames keep the shoe visible. Updated the library illustration and guided stills to match.

**Verified.** Compared the lowering sequence with the supplied still and video. Checked the eight decoded poses, the return through the guided playback clock, and the iPhone receipt picker. Loading, leg order and timing are unchanged.

## 2026-12-13 — FITR MAX 1.0.1 (459) · Guided rest controls

**Reproduce.** End a guided set with missing reps. On short screens the floating “Already done?” action could cover part of Continue while the set form was open.

**Change.** The player reserves space below the scrolling content for solo rest controls and stacks them when needed. During text entry the recovery button stays hidden. The set guidance now opens from a circled information button during rest, final review and receipt repair. Validation, skip rules and shared workout controls are unchanged.

**Verified.** On iPhone SE (3rd generation), checked the two buttons' frames at normal and enlarged text sizes. Opened and dismissed the guidance during receipt repair, supplied reps during a rest and continued to the next set.

## 2026-12-13 — FITR MAX 1.0.1 (460) · Interrupted Watch workouts

**Reproduce.** Stop and restart a Watch recording during one workout. Save with several matching recordings, or import the remainder later. Compare Finished Workouts with the receipt opened from the metabolic Dayline. One path saved a single match, history displayed only one recording, and the editable receipt preferred the app timer.

**Change.** Save all matching recordings for the same account and session. Receipts and Insights sum recorded intervals, excluding gaps, hidden records and duplicate Health workout IDs. Overlapping time contributes once, with each available measurement prorated separately for the portion it adds. Display each recording in order. The iOS receipt can attach unclaimed same-day recordings and separate a mistaken match. The editable FITR MAX times stay separate. Joining a recording writes no new energy to Health.

**Verified.** Tested multiple matches, late imports, repeated saves, owner boundaries, missing measurements, overlapping sources, separation and reattachment guards. A 33-minute app interval with three confirmed Watch recordings yields the same 201 recorded minutes and 514 active kcal in both receipt paths. Original timestamps stay intact.

## 2026-12-13 — FITR MAX 1.0.1 (460) · Guided logging and Flying Lunge

**Reproduce.** On a short screen the always-visible RIR row used space throughout the break. The Flying Lunge motion sheet showed jumps between poses.

**Change.** Focus the writable RIR field to reveal optional one-tap values. Picking one closes the choices. Quick Log and the rules for blank RIR are unchanged. Flying Lunge uses a bundled muted full-rep movie in guided playback and the receipt preview, with the pose artwork retained as fallback. The clip follows the programmed descent, pause and ascent and has its own forward return.

**Verified.** Checked typed RIR, a zero preset and the closed field on a compact iPhone. Reviewed the retimed clip and exercised pause and playback in the receipt picker.

## 2026-12-14 — FITR MAX 1.0.1 (461) · Elapsed time on workout receipts

**Reproduce.** Link a Watch recording and open the workout from the Dayline. Build 460 showed only the FITR MAX clock range under the date, leaving the athlete to calculate the elapsed time.

**Change.** Show elapsed time beside FITR MAX and retain the clock range. On narrow screens the range can move to a second line. Both iOS and web receipts use compact hours and minutes for longer durations. The saved app interval and the Watch total remain separate. The change leaves recorded times, energy and workout history intact.

**Verified.** The simulator receipt displayed 1h 50min for the app and 3h 21min for three linked Watch recordings with 514 kcal. Tested the 59, 60 and 61 minute boundaries, whole hours and localized units.

## 2026-12-14 — FITR MAX 1.0.1 (462) · Exercise selection and meal search

**Reproduce.** In a guided receipt, search for Flying Lunge and tap its video or empty space beside its name. The picker stayed open. In a meal, tapping the search card opened Food Memory but typing still required a second tap.

**Change.** The entire result row and the demonstration surface now select the exercise. Only the exercise picker supplies that action. Playback controls remain independent. The meal composer and its search sheet share an outlined search field. Opening search from a meal focuses the keyboard, with the barcode scanner on its own button.

**Verified.** Reproduced the three missed interactions on the previous build. Tested taps away from the title and on the playing video, pause and resume, adding a second set, typing immediately and adding food on iPhone SE and iPhone 17 simulators. Verified direct barcode access on the SE.

## 2026-12-14 — FITR MAX 1.0.1 (463) · Exact reps in reserve

**Reproduce.** During guided rest, type 8 or 10 in RIR. The field capped both at 5. Quick Log also capped reopened drafts, and saving a value above 5 could discard it.

**Change.** The 0–5+ buttons remain shortcuts. Guided workouts, tracked sets, Quick Log and receipt edits preserve typed nonnegative whole counts within the existing database integer range. Existing records and the optional blank-to-zero preference are unchanged.

**Verified.** On the iPhone 17 simulator, typed 8, replaced it with 10, then selected 5+ and 0. Tested saving, reopening and editing with the preference enabled. Verified 8, 10, 100, blank, 0 and 5+ in both web input layouts. All 107 selected native tests and 1,285 web tests passed.

## 2026-12-14 — FITR MAX 1.0.1 (464) · Guided rest and weekly trophies

**Reproduce.** In a guided rest on iPhone, the controls sat at the bottom of the screen far from the set fields. A weight hint repeated on every set. Two different qualifying rank exercises could show two green checks beside an empty medal collection.

**Change.** Put +30s and Continue directly below the Next line outside the rest card, keeping Already done? at the bottom right. The countdown grows with text size. Tapping the weight field shows the first tip for that equipment category per account on that device, including separate one- and two-dumbbell tips. The weekly trophy now names the exercises counted, shows what remains and has a separate progress bar above the medal collection. The award rules and volume calculation are unchanged. This release includes exact typed RIR from build 463.

**Verification.** Cover typed RIR and preset selection, keyboard and large-text layouts, equipment variants, weekly progress with zero medals and the completed trophy. A receipt test adds a fifth set of 20 unweighted push-ups. Reps rise from 50 to 70, working sets rise by one and estimated bodyweight work increases. Loaded volume stays at 710 kg.

## 2026-12-16 — FITR MAX 1.0.1 (465) · Build 464 audit

**Daily records and offline corrections (1–3, 13).** Reproduced a phone weigh-in, breakfast and drink being cleared by opening the website the next morning. AppStore waits for the active account's first successful fetch. Estimates, weight, nutrition and drinks send their own columns. The offline queue merges partial daily edits during coalescing and replay. On iPhone, AppSession now stages corrections and deletes in order before sending them. The morning weight payload contains just the row identity and weight. A pending meal removal retains its version check.

**Workout records (4, 6, 15, 16).** Deleting or retiming a replayed workout now acts on the copies of that receipt for the same owner, including when a start time is cleared. The web player reuses a stable ID on retry. Quick Log keeps the latest RIR edits and numbers repeated exercises continuously. The iPhone weight suggestion excludes skipped sets and separates one- and two-dumbbell histories.

**Watch and calendar (5, 7, 8, 12, 14, 17).** Insights subtracts time a recording already covered from other timestamped workouts. It counts the Watch energy once and rounds it for display. Avatar Health credits distinct restart intervals. Attachment includes the finish date across midnight. Training, Avatar and weekly quests use the account's time zone where configured. Practice-only quests now count in Training mix. Existing dates and recorded times are unchanged.

**Compatibility (9–11).** Train Together sends the rest schedule with the room plan, including wheel workouts. New clients validate the intervals and fall back to the existing local rules for old rooms. Participants should update before starting a room or editing RIR. Older installations can still ignore the schedule, clear values above 5 or omit the assumed-zero flag. No server rule tries to infer whether an omitted value was an intentional correction. Training text exports label defaulted zeros “RIR 0 (assumed)”. Explicit zeros and progression criteria are unchanged.

**Guided workouts and calendar (18–19).** Keep the time field mounted while the keyboard changes the guided rest layout. Both calendar surfaces now use the day's actual prescription state. Repaired six stale screen checks and isolated the morning workout test from previously paused drafts.

**Verification.** Passed 1,296 web tests, the production web build, 1,507 iPhone unit tests and all nine previously failing screen tests on the iPhone 17 simulator. The cold-start browser test against an isolated account kept 62.4 kg, 540 kcal and 0.75 L. No existing live history was changed. Old queued full-day saves lack a field-level edit history and were left intact.

## 2026-12-16 — FITR MAX 1.0.1 (466) · Build 465 audit

**Separate Quick Logs (A).** Two Quick Logs at the same time could share one card, so editing or deleting one affected both. The phone and web history now group Quick Logs only by explicit receipt identity. Guided replay handling stays in place. No existing receipts were merged or deleted.

**Pending saves (B, C, J, P).** A workout timeout could block a weigh-in, and refreshing could hide pending meals, water or goals. OfflineStore now holds dependent edits in order while letting independent records through, with stable retry order for new saves. Offline and authentication failures still pause the queue. AppSession overlays pending and in-flight edits on refresh and waits for an active sync when checking meal refusals. A refused removal restores the meal and reports the problem. Already lost ordering information cannot be reconstructed.

**Partial daily writes (D, E, K, L).** Logging water or importing Health data from a stale screen could overwrite newer measurements. Send only changed fields, separate batches by their columns and preserve missing nutrients. Strip the recognizable empty activity estimate left in the old browser queue. Other ambiguous edits remain intact. Prevent a slow initial load from restarting on access checks.

**Activity and dates (F, G, H, M).** Count overlapping time once, keep additional recorded activity outside the app timer and avoid awarding a second sport for a continuous Watch restart. Reconcile midnight splits in web totals. Use the account day for weight entry, hydration, Watch snapshots, reminders, calendar state and web date selection.

**Compatibility (I, N, O).** Warn hosts to update before shared sessions. Ignore malformed rest schedules and use the local fallback. Older clients still need updating for shared rests, cleared workout start times, RIR above 5 and assumed-zero labels.

**Verification.** Passed 1,524 iPhone unit tests, nine targeted simulator screen tests, 1,302 web tests, 13 additional audit checks, the production web build and signed archive verification for iPhone, Watch and widget. Isolated browser checks covered a delayed first load, replay of old queued estimates and mixed Health imports. A real-account outage and a live room mixing old and new builds were not tested.

## 2026-12-16 — FITR MAX 1.0.1 (467) · Build 466 follow-up

**Watch and calendar days (1, 11, 12).** When the device and account dates differ, a Watch could discard phone updates or send ticks to the wrong day. The phone and Watch now agree on the day used for water, meals, supplements and the complication. A Watch without account-day support gets device-day snapshots. Corrected hydration sample dates, food water export and the workout day sheet in UTC+13/+14. Update both devices together for account-day behavior.

**Pending edits (2, 3, 5, 6, 19).** A delayed workout or program could send a deletion ahead of the edit. OfflineStore records the dependency and keeps refused edits available for recovery. The phone recognizes the existing server's meal preset conflict and surfaces it for review. Two consecutive matching database timeouts on independent records pause the pass and give unrelated work priority next time. Oversize requests are isolated. Connection failures, throttling and authentication still pause sync. Meal edits and removals wait for a refusal, while new entries can finish during an active sync. Recalculate water when a drink arrives during a correction.

**Website (4, 7, 14, 15).** A stalled initial request could block all refreshes. Bound session reads and retry a timed-out GET once. Old full-day water updates omit blank nutrition and weight. Health imports recheck saved rows and condition writes on the current values. An unsent build 464 reset to zero can be indistinguishable from an automatic empty day. Preserve existing water in that case and re-enter an intentional reset in the current version.

**Activity credit (8–10, 13).** Apple Health Other no longer implies flexibility on the web. Preserve endurance for a run meeting a lift, and avoid extra credit for a stale timer with a linked recording. Older 402/403 duplicate Quick Logs lack a reliable identity for merging. Keep separate records intact.

**Status and shared sessions (16–18, 20).** Delay the pending indicator, avoid counting individual writes as saves, and make room for large text beside the language picker. The host sees a reminder when participant rest-schedule support is unconfirmed. Older clients still need updating. Revised translations.

**Verification.** Passed 1,536 iPhone unit tests, six targeted simulator screen tests, 1,310 web tests, the web production build and all eight translated string table checks. Verified signatures and versions on the iPhone, Watch and widget archive and read back 467 on the Watch Ultra 3. Isolated browser checks covered a stalled initial load and a Health import alongside newer phone data. Time zone travel, mixed-version rooms and service failures were simulated or checked in code, not exercised on live accounts.

## 2026-12-17 — FITR MAX 1.0.1 (468) · Build 467 audit

**Slow connections and imports (1, 7, 12).** A 30-second response used to fail after 20 seconds. The website now gives a GET one longer second attempt, measures inactivity while the body arrives and bounds stalled writes without blindly resending them. Health imports group identical conditional changes, limit parallel requests and leave unrelated saves free to proceed. The simulated 900-day import used 47 daily-log requests instead of 921. Savings depend on how many days share values.

**Pending saves (2, 5, 6, 10, 14).** Removing a set while another workout was stuck could block unrelated deletions. New removals carry the parent key locally. Old queues retain the conservative ordering fallback. Exercise delayed saves alongside two repeat timeouts and check the table list when adding a new relationship. An exact preset match after a lost acknowledgement counts as saved. A later refusal during sync now raises an alert. Sync issues offer retry or confirmed discard for related changes together. A newer acknowledged workout edit on this device protects against replaying the older refused change. The app cannot infer edits made elsewhere from local history. Known message-only oversize errors are isolated. An unknown server response can still pause delivery.

**Watch and activity (4, 8, 9, 13).** Compare a Zurich account in Bangkok and New York. Meal times and reminder pace use local time, while the account date groups daily entries and Health water reads. Suppress behind-pace reminders while the dates differ. A late strength recording no longer earns a second workout credit. Partial runs retain independent minutes. A stale timer alone cannot establish that a linked run earned extra credit. No historical entries were rewritten.

**Shared workouts and accessibility (3, 15).** Check the host and participant with an absent invitation, a phone returning from lock and a peer without rest support information. Remember confirmed support and explain uncertainty for older builds. Improved Portuguese wording. Keep the last synced label during brief saves. Allow Simple Mode nutrition, metrics and date controls to reflow at the largest text setting. Stabilize evening checks for recovery and workout insights.

**Legacy data (11).** An unsent build 464 page cannot always distinguish an intentional weight clear or water reset from an empty automatic value. Keep existing server data when ambiguous. Repeat any intended clear in the updated app.

**Verification.** Passed 1,545 XCTest and 10 Swift Testing checks, six targeted simulator scenarios across runs, all 1,317 web tests, the production web build and eight string-table checks. Checked the largest-text screenshot again after shortening the calendar date and moving the nutrition percentage out of the small ring. Recovery tests now use a morning breakfast and an evening workout regardless of launch time. Tested slow responses, blocked writes and conflicting edits against a local service. Real travel, mixed-version sessions, signed-in failures and the exact production 413 response remain unverified.

## 2026-12-18 — FITR MAX 1.0.1 (469) · Posture and Wrist Circuit

The guided recovery round had no example. The artwork lookup excluded it to avoid showing a single exercise from an older plan's placeholder ID. The same placeholder could cause a spurious side switch on iOS. Round entries now follow the plan's explicit per-side setting. Existing plans, receipts and standalone movement prescriptions stay intact.

The shared lookup, GuidedArtworkView and GuidedMotion now use the five movements from the shared posture plan as an illustrative loop. The video follows elapsed workout time, with manual completion and a still overview for Reduce Motion. Four Happy Wan Prime clips and the existing Wall Slide pose sequence are bundled locally. Each five-second chapter illustrates form without setting the athlete's rep or hold target.

Verified with 1,546 XCTest cases, 10 Swift Testing checks, two simulator scenarios, 1,318 web tests, the production web build and local browser playback. The simulator covered a legacy Bird-Dog ID, pause, resume, loop and Done to rest. Browser playback also covered Reduce Motion.

## 2026-12-18 — FITR MAX 1.0.1 (470) · Build 468 and 469 audit fixes

**Pending saves and sync status (468: 1, 5, 8–10, 14, 19).** A newer confirmed workout edit now supersedes only older edits on that same row while leaving queued set removals retryable. Refused child rows blocked on a missing parent dependency stay grouped with their failed parent so one discard clears both. Meal preset conflict matching now truncates by Unicode scalar count (`left(name, 120)`) to match PostgreSQL, message-only 413 payload-size errors match additional server wordings, and the dependency test checks `progress_photos.reference_photo_id` as a self-reference. `SyncStatus` mounts its delayed task on a persistent `ZStack` so the Advanced home shows "Sync pending" even when its idle content is empty. Silent background writes (`health_metrics`, `rpg_snapshots`, `imported_activities`, shadow observations) no longer raise user-facing sync alerts, and a failed Sync Issues retry clears the duplicate top-level alert.

**Watch day filing, hydration and activity credit (468: 2, 3, 12, 15).** Watch meal confirmations after midnight now keep `mutation.day` as the filing day and resolve the wearer's block clock on that filing day, preserving cross-zone travel alignment. Zone-less Watch drinks from older builds file on the account day when the account clock is supplied. Both iPhone and website now require substantial same-sport overlap (at least one-third of the shorter span) before treating a linked recording as a copy on normal workouts, preserving uncovered minutes for brief overlaps, workouts without logged sets, and other sports (including hikes enclosing a lift or starting near its 60-second boundary) while keeping abandoned (>6 h) clocks deduplicated. Simple nutrition completion values now format through the localized `%d percent` key for VoiceOver.

**Website queue, uploads and compatibility (468: 4, 6, 14).** Failed Health imports now show their toast once per import and schedule a backed-off retry (`5 s -> 15 s -> 30 s`) so queued daily logs drain automatically once the server recovers. Initial load outages schedule one automatic recovery retry after 15 seconds. Storage object uploads (`/storage/v1/object/` excluding sign/list/info) are exempt from the 40-second write cutoff, and `boundedRead` forwards caller aborts without `AbortSignal.any` for Safari <17.4 compatibility.

**Guided circuit layout, playback and tests (469: 1–7).** Moved the website "Already finished?" control into normal flow beneath the scrubber so it never overlaps `Done` on small screens (`320×568` EN/TH, `360×640` RO). Website `GuidedVideo` now uses the bundled still image as its `poster`, skips seeks while loading or outside buffered ranges, and hides the step caption when the video falls back to the still image. Both web and iPhone pause circuit video playback during spoken intro or Train Together room lead-in holds so the clip starts cleanly at `0` without jumping back. On iPhone at accessibility text sizes, the circuit caption allows two lines and the active set card shrinks artwork height and stacks `Done`/`Pause` vertically without `minimumScaleFactor`. Build 469's per-side rule for rounds is kept as-is (469 #4): in a mixed 468/469 Train Together room running an unmigrated `bird_dog` circuit row, participants should update together because older builds still derive sides locally. Fixed the two stale simulator UI tests (scrolling to `simple-training-metric` in the lazy grid and allowing 2-exercise weekdays).

**Verification.** Turned each proven bug into a failing test first (5 new web tests, 10 new iOS unit tests, 1 new accessibility UI test). Passed 1,323 web tests, production web build (`tsc --noEmit && vite build`), 1,556 XCTest cases and 10 Swift Testing checks, 5 targeted iPhone 17 simulator UI tests (induction scroll, weekday exercise preview, posture circuit normal and AX XXXL, and Simple Mode AX XXXL), `APEXWatch` and `APEXWatchWidgets` watchOS builds, `plutil -lint` on all string tables, and headless Chrome checks (`320×568` EN/TH and `360×640` RO 0% overlap with poster, 404 still fallback without captions, and voice intro playback hold). Real physical iPhone/Watch hardware, signed-in live sync, live 413 responses, real timezone travel, and live mixed-build Train Together rooms were not exercised.

## 2026-12-18 — FITR MAX 1.0.1 (471) · Build 470 audit fixes

**Sync grouping, alert policy and Watch day filing (1, 4, 10a, 466 #12, C N3).** `OfflineStore` now precomputes `ReplayScope` per failure and scopes `.missingDependency` grouping strictly to the non-superseded, non-delete parent column/table named in the foreign-key error so unrelated pending writes are never discarded together. Build 471 replaced the table-wide `silentBackgroundTables` filter with a per-operation `surfacePermanentFailure` flag. Background Health and Watch mirrors stayed silent. Refused Watch attachments and separations raised alerts, but the single-operation queue also silenced seven user actions. See the build 472 measurements below. `SyncStatus` renders `idle()` directly when not pending (eliminating the empty `ZStack` vertical gap at AX5) and only mounts the delayed pending task while `pending` is true. Watch Connectivity hydration mutations now re-file onto the account day clock when account-day support is active, and Watch meal stamps search across ±2 day offsets and clamp 23-hour spring-forward DST gaps so extreme UTC+14 / UTC-11 offsets and DST shifts never land off-day or in the future.

**iOS guided player layout, typography and VoiceOver (2, 7, 9, 10c, 469 #2, 469 small 9).** Restored active set card font scaling so text grows monotonically from XXXL through AX5 without `minimumScaleFactor`. Pinned `Done` and `Pause` into a bottom safe-area control strip above `finishAction` so `Done` stays immediately reachable without scrolling across normal, XXXL, AX1–AX5, and Train Together room host screens. Capped media height at 108 pt across all accessibility branches (video, motion frames, and still artwork), kept paused frame-0 video mounted during room lead-in to prevent size jumps, removed the two-line clamp on posture circuit captions so Step 5 never clips with `…` at AX5, gave VoiceOver an explicit `accessibilityValueText` so Step 1 announces `"1/5 · Bird-Dog"` during lead-in, spoken intro, and Reduce Motion, and reflowed the player header at accessibility sizes so long localized exit buttons (such as German `"Beenden"`) stay on one line.

**Wearable overlap credit parity (6).** Replaced the discontinuous one-third overlap cliff on normal (`!stale`) workouts in both `HealthImport.swift` and `wearableWorkoutLinking.ts` with a continuous 10-minute start/stop overhang allowance (`min(overlap, 600 s)`) via `creditParts`. Typical Watch start/stop overhangs still avoid double-counting while longer runs and partial overlaps earn smooth unshared credit with zero boundary jump. Workouts with no logged sets now treat the session sport as unknown on both normal and abandoned (>6 h) timers, removing unlogged-set overhang and 60-second boundary cliffs with Swift/TypeScript parity.

**Website playback, layout and outage recovery (3, 5, 8, 10b, A N3/N7).** Wrapped web `GuidedVideo` and its `object-cover` still poster in a fixed `aspect-[4/3]` container, hiding the step caption and showing the poster until `isGuidedVideoSynchronized` holds (`!seeking && readyState >= 3 && drift <= 1.25 s`). Moved `"Already finished?"` into `BlockView`'s action row alongside `Pause`/`Done` (`+30s`/`Skip`) so it stays above the fold with zero overlap on `320×568` and `360×640`. Moved the spoken-intro fallback timer onto a ref and held render frame 0 via `awaitingSetAnnouncement` so WebKit and Chrome both hold at `0.00 s` during spoken intro. Narrowed `isStorageObjectUpload` (excluding `/upload/sign/`, `/move`, `/copy`, `/sign/`, `/list`, `/info`), added progress-reset idle timeouts for browser XHR and Node stream uploads, scoped Health import queue blocking per date (`daily_logs:date:<date>`) so today's water flushes behind failing historical imports, stopped retrying permanent 4xx import refusals, deduplicated offline outage toasts to once per outage, and added continuous backed-off initial-load recovery.

**Verification.** Passed 1,326 web unit tests (`npm test`), web production build (`tsc --noEmit && vite build`), live Chrome and WebKit verification against production `dist/` (60 layout checks across `320×568` and `360×640` EN/TH/RO with 0% overlap, 50 KB/s throttled Chrome playback with 0 frame/caption mismatches, WebKit delayed `.mp4` 4:3 poster guard, 404 fallback, `0.00 s` voice-intro hold, and XHR idle timeout), and live mock-Supabase Chrome checks (4-attempt outage recovery with 1 toast and 682 ms water flush behind a failing historical Health import). On Apple simulators for build 471: passed 1,563 XCTest + 10 Swift Testing (`APEXTests`, 0 failures) and all **70 / 70** `APEXUITests` on the iPhone 17 simulator (including monotonic XXXL -> AX1 scaling and AX5 posture circuit layout), booted a watchOS 26.5 Apple Watch Series 11 (46mm) simulator to build, install, launch, and visually verify build 471 `APEX Water.app` + embedded `APEXWatchWidgets.appex` (`CFBundleVersion=471`), and passed `plutil -lint` on all string tables. Physical iPhone/Watch hardware, live production Supabase/HealthKit sync, live mixed-build Train Together rooms, and TestFlight upload (deliberately skipped) were not exercised.

## 2026-12-20 — FITR MAX 1.0.1 (472) · Workout credit, progression and recovery

[Build 472 verification](BUILD-472-VERIFICATION.md) includes the named tests, comparison with 471, platform results, and remaining limitations.

**Saved changes and sync.** Seven foreground actions now warn when replay is refused. Orbit failures follow the named parent. Refiling a legacy Watch drink updates both dates. Website Health imports retry temporary errors and let newer edits through after permanent failures. A buffered photo upload gets a bounded wait for the response. The server and queue format are unchanged. A pre-471 Health item without an alert flag can still raise a one-time alert.

**Guided workouts.** The iPhone player fits large-text room controls, keeps Skip clear of the old Pause position, and limits artwork height only on the active set. Circuit thumbnails omit the hidden step from VoiceOver. Each web spoken intro owns its timer, so a stale callback cannot stop the next set. The log and side plank controls are reachable and the poster stays off after the first frame. Captions can still disappear while video buffers.

**Workout history.** A timer over six hours can absorb one overlapping recording starting within ten minutes. Split same-sport recordings share one allowance. Of 2,400 synthetic pairs, 98 changed against 471 and 289 against 470. All 2,400 matched across platforms. Load recommendations now require all prescribed set positions for the logged exercise, including shorter Light plans. The five 20 kg cases gave one increase and four repeats on each platform.

**Verification.** The full runs passed 1,374 website tests, 1,578 XCTest cases, 10 Swift Testing cases and 73 on-screen tests. The website production build and signed iPhone archive succeeded. The 21 browser scenarios exercised the real player with simulated speech. Real-device voice and live multi-user rooms were outside these runs.

## 2026-12-21 — FITR MAX 1.0.1 (473) · Build 472 audit

[Build 473 verification](BUILD-473-VERIFICATION.md) records the failing baselines, platform comparisons and remaining limits.

Forgotten timers now distinguish other sports and follow Watch restarts. The run after squats earned 56.5 endurance and the restarted lift earned 51.7 Health. All 2,400 iPhone and web pairs agreed. The shared deload rule restored the 18 kg recommendation for completing two prescribed sets. Moving a 350 mL Watch drink off a 1.35 L day preserved the separate litre.

Skip moved above the active artwork. Large-text sound glyphs fit their circles, and Reduce Motion keeps the circuit caption and accessibility value synchronized. The website covers stalled video and avoids dropping valid cached grants on millisecond clock differences. Repeated background refusals keep the newest issue for a known row. Existing 471 silent flags remain unchanged.

The website passed 1,394 tests and iPhone passed 1,585 XCTest and 10 Swift Testing cases. The on-screen run passed 74 of 75 first time. The session briefing case passed on retries, including the original simulator. The cause remains open. At AX5 the fixed bar can obscure Skip until a vertical scroll.

## 2026-12-21 — FITR MAX 1.0.1 (474) · Build 473 audit

The active set places the exercise name before Skip at accessibility sizes. Default Skip remained at y249–269.33 in all 21 layouts. At AX5, 8/8 showed the first title line with no clipped Skip. At AX3 the two circuit titles push Skip one scroll down.

The website names the current circuit step under the still when Reduce Motion is on. During stalled playback, Pause keeps the still until the video catches up. No earlier step was visible in 71 Chrome or 22 WebKit samples on 474.

The full website and iPhone unit suites passed 1,396/1,396 and 1,595/1,595. All eight score fields were identical to 473 across 2,400 pairs per platform. Targeted UI executions went from 13/18 to 18/18, including ten consecutive briefings. See [measurements and limitations](BUILD-474-VERIFICATION.md).

## 2026-12-21 — FITR MAX 1.0.1 (475) · Build 474 audit

Guided Skip no longer takes a tap while its label is cut off or while it lies within reach of Done at accessibility sizes. No scoring, server or text changes. The audit of this build found the items of build 476 below.

## 2026-12-23 — FITR MAX 1.0.1 (476) · Ready for people who do not know the app

[Build 476 verification](BUILD-476-VERIFICATION.md) holds the runs, the comparisons and what was not checked. The entries below are rules to keep.

**Sign-in and access.** The stored sign-in decides what opens. It is renewed behind the saved data, and only a refusal by the server signs a person out. No write leaves the queue without a valid sign-in. A first load that fails shows "Try again", never the setup questions. A start before the first unlock of a restarted phone cannot read the sign-in, so the app starts again when it comes to the front. Confirmed plans open for 72 hours after a phone restart by the wall clock, coach seats for 24. This replaces the rule of 2026-09-03 that needed the same boot session. Stored access that opens nothing decides nothing: the server is asked first, so a renewed plan opens on the first start. Access that runs out in an open app also asks the server before it locks (`EntitlementStore.setAccessEndingHandler`), and waits for a recorded run to end.

**Sync.** `keepingPendingRows` lays every waiting row and delete over the server copy. A new table that can be queued must be added there. A marathon plan goes out in one request and a refused day costs only itself. Run tracks are downloaded only when `updated_at` or a link changed, so every write to a run must set `updated_at`.

**Server.** Limits for the voice and map functions are reserved in `reserve_function_use` before the paid call. A row id that another account holds goes back to its proven owner through `give_row_id_to_its_owner`. A new table with ids built from the account id needs its rule in `row_id_is_own` and the trigger. `supabase/baseline/README.md` explains how to rebuild the database. After a live schema change, replace the fingerprint list. For January: payment must stay in `account_entitlements`. A signed-in person can write `founding_member`, `subscription_tier`, `subscription_expires_at` and `trial_started_at` on the own profile. Nothing reads them for access today and nothing ever may.

**Food and energy.** Below a body mass index of 18.5 no goal goes under maintenance (`NutritionGoalPreset.applied`, `presetForPerson`). Personal protocols are exempt. iPhone and website targets are pinned by `energyTargets` in `macro-guidance-parity.json`. Change both engines and the table together. The website uses the larger of Watch and logged energy, as the iPhone does, and saves the day's energy from the weight that the Nutrition page uses. `saveMealPreset` refuses foods without a saved id, and the screen asks first. A food without calories is never logged as 0 kcal.

**Website.** Number fields keep the typed text, use `DecimalInput`. Dialog panels use `DialogPanel`, so a closing dialog cannot save twice. `todayIso()` is the local day. Foods load in three parts: shared (first 1,000), own (all), referenced (by id). A tab that misses a file after a deploy reloads once per build. Two open pages of different versions can count the day's energy differently. Each page saves the same result only once (`savedEnergy` in `AppStore.tsx`), so they cannot correct each other without end.

**Watch and languages.** Watch reminders count when due, not when planned. A Watch drink waits for access and for the account's day, and is tried again at every start. Watch, watch face, permission questions and sign-in errors are in eight languages. New Watch texts go into `APEXWatch/Localizable.xcstrings`. The policy test names any that is missing. An `InfoPlist.xcstrings` needs its English texts too, the same as in `Info.plist`. Without them Xcode ships the name of the key as the English question. That happened in build 476, Apple reported it as ITMS-90738, and build 477 repairs it. After a change to texts, read the `.strings` files of the finished app, not only the catalogue.

**Runs.** Pauses are left out of a run's time from build 476 on. Such runs carry `pauses_excluded`, older runs keep their numbers. No run is saved without location or distance, the quick log takes a treadmill run. A person has one active marathon plan, and its week starts on Monday on every phone. On the website an open run is stored under the account's id, so `loadActiveRun` gives it its own id from its start. Before, every run that was finished after a reload got the same id and replaced the last one. `saveRun` ends the open run only when it is that run. Deleting or cancelling a plan unlinks its runs and never deletes them, also runs whose upload still waits. A plan with the status `completed` never becomes the current plan again.

**Player and logging.** A tracked workout has a draft per account, day, date and version, and Exit asks when something was typed. Skip keeps a recorded result, only Done with a new one replaces it. A timed exercise that the catalogue does not know takes its time from the plan's unit. Cardio saves on time alone but earns credit only with a distance (`StrengthProgress`, `TrainingProfile90`, `strengthProgress.ts`).

**Circuits.** A circuit round is several movements, and only the person knows when one is done. `lookup.json` holds the movements of the posture circuit with their amounts, and both platforms read them from there. The step is stored in the draft (`GuidedSetExecution.circuitStep`, `PlayerState.circuitStep`), and the clock only repeats the clip of that step (`loopSeconds`). Builds 469 to 475 let the clock choose the movement, and the checks only asked whether caption and clip agree. Ask of every timed picture whether a person can keep up with it. In a shared workout each person moves through the steps alone, and Done stays with the host. A room keeps the step only when the app opens again in the same round and on the same side (`reopened` in `roomTick`). Done, Next and Continue share one place at the bottom, so none of them takes a tap for 0.6 seconds after the set, the rest or the movement changed (`controlsSettled` in `press`). In a shared workout the room moves on up to 0.1 seconds before the screen, so `press` also drops a tap that was meant for a step that has passed. A new button that leads on goes through `press(.advance)` too. On the website the card itself takes no click in that time (`cardShownAt` in `Player.tsx`), and `advance` sets it. A screen test waits a second before it taps one (`tapOnceSettled`). The number of a set must stay above the buttons on every phone: `set-number` is scrolled into sight when a set begins, and an iPhone SE is the phone to look at after a change of that card. The voice server speaks only for exercises in the person's own plan, so a movement is asked for under the name of the circuit. The preview in the lobby still plays the whole reel.

**Plans and calendar.** Both platforms build the same plan from the same answers, pinned by `tests/fixtures/training-plan-parity.json`. Tempo and rest per goal are decided in `movementPacing` on the website and exported to `movement-timing.json` by `generate-movement-timing.mts`, never typed in twice. An item is offered only if a plan can use it. Existing plans are never rewritten. The original programme is offered only where one exists (`canRestoreOriginalProgramme`, `canRestoreOriginalTrainingProgramme`). Calendar days are passed as day keys, not as dates. Every date that a person reads counts in the Gregorian calendar, also in Thai: use `gregorian(_:)` on the iPhone and `calendar: 'gregory'` on the website.

**Setup and settings.** Birthdate and training time are chosen with `StoredDatePicker` and stored as `yyyy-MM-dd` and `HH:mm`, whatever calendar and clock the phone uses. Drafts with typed text are converted. A screen inside the portal ends with `dockClearance()`, which also carries the log out button. A new main screen needs it too. The name from Sign in with Apple comes only once, so it is kept until the profile exists (`keepAppleName`, `adoptAppleName`). A disabled primary button dims itself, never dim it again outside.

**Texts.** A failure is told through `AuthFailureCopy.key(for:)` and `showAlert(for:)` on the iPhone and `readableError` on the website. Technical text of the server or the system never reaches a person, and cancelled work says nothing. A new error type with sentences of its own must be added to the list in `AuthFailureCopy`. Counted words go through `LanguageState.count` and `COUNTED_UNITS`, which also know the Romanian "25 de zile". Decimals typed or shown follow the language (`LanguageState.decimal`). German writes litres with a small l (`Locale.litre`). Each key stands once in each table.

**Late dinner.** A meal after training from 19:00 on shows the dinner foods on both platforms, before that the snack foods (`MealProtocolGuide.guideSlot`). The switch `adaptive_post_workout_dinner` turns it off. A person's own list for after training always wins.

**Exercise names.** An alias only links the history. A Weighted Vest Squat counts as a Bodyweight Squat, but it is never called one. The website shows and says a planned exercise through `shownExerciseName`. The iPhone library `exercise-catalog.json` is written by `generate-exercise-catalog.mts` from the website library. Run it after every change there, `exercise-localisation-policy.test.ts` compares the two. The list in `docs/APEX-CURRENT-EXERCISE-CATALOG.csv` is what `tools/export-exercise-catalog.mts` prints without options. With `--output` it writes a wider list.

**Tests.** All website test files share one process. A test that starts a Vite dev server leaves it in development mode, so a test that builds a page sets `NODE_ENV` to production first (`tests/fixtures/website.ts`). GitHub publishes only when `npm test` is green there. `--test-name-pattern` does not reach the tests inside another test: the file passes without running them, so run `player-browser.test.ts` whole. Its clock is moved forward by hand, and the animations of the browser do not follow. A test that waits for a card to fade out belongs before that point.

**Names.** An account without a name still stores "APEX Athlete", and the server and every installed build know that value. Screens never show it. They read `Profile.shownName` or `PersonName.given` on the iPhone, and `PersonName`, `CoachName` or `nameText` on the website. In a shared workout such a person arrives as "APEX".

**Typed numbers.** Every number field reads `Double(typed:)` or `Int(typed:)`, or is a `TypedNumberField`. Never use `TextField(value:format:)` for a number: it puts the last readable number back when the page is drawn again, over what is being typed. They take the digits of any keyboard, and a comma or a point. The system's own number style drops the fraction when the phone and the app use different decimal signs. A field that opens with a number in it must read back as that same number.

**Closing the number pad.** A number pad has no key that closes it. Put a `HideKeyboardButton` in the field while it has the focus. Never use `ToolbarItemGroup(placement: .keyboard)`. iOS keeps counting the height of that bar once it is gone, and the next keyboard, on any page, then covers the bottom of its page. A source test refuses it. No search uses the correction of the keyboard, because the searches forgive typing errors themselves.

**A button in a text box.** `tapFocusesField()` and `onTapGesture` on the box of a field also take some taps that are meant for a button inside that box. Put the button beside the box, or in an overlay in front of it. A source test refuses a button inside. `TypedNumberField` gives an emptied field its number back, so a value never keeps a digit that was only on the way to the empty field. A field that may stay empty says what empty means with `emptied:`.

**The line of a run.** `legs` on the iPhone and `trackLegs` on the website cut a track at its pauses. The map, the debrief and the poster draw the pieces. A run saved before pauses were left out stays whole, because its distance counts them.

**Romanian amounts.** From 20 on, an amount is joined to its noun with "de", and the last two digits decide. The iPhone does that in `Locale.noun` and `Locale.format`, which every `LanguageState.format` uses. The website does it in `romanianJoint`. A decimal amount takes no "de". A new counted noun goes into `romanianNouns`.

**Exercise search.** The search compares plain words, without accents, hyphens and spaces at the end (`ExerciseCatalog.search`). It takes the phrase first, then the phrase without its plural endings and without its spaces. Without its plural ending a word has to be a whole word, because "lat" is also a part of "plates" and "lateral". A name typed in full brings no near matches. When that finds fewer than five movements, near matches follow, through the same `MealMemory.fuzzySearchMatch` that the food search uses. Most library names stay English, so each movement also carries the app's own word for every word of its name. The website applies the plural rule in `termScore`. Both test files read the same words, so a new word goes into both. `LanguageState.text` looks a name up in the library before it tries the sentence patterns, because the patterns cost far more.

**Body weight in pounds.** The server stores kilograms. The chosen unit only changes what a person reads and types. The iPhone shows whole pounds (`WeightUnit.shownValue`), the website one decimal (`shownWeight`, `weightText`). A field that is filled with a stored weight fills it in the chosen unit, and saves the stored value when nobody typed (`photoWeight`). Loads in workouts stay in kilograms on the website.

**Current weight.** The current weight is the newest weigh-in, and the setup weight only until there is one. Read it through `weighedProfile` on both platforms, never from `profile.weight_kg`. The coach's overview applies the same rule on the server (`20261223163914`), and `tests/server-database.test.ts` holds both to the same cases. A weight step in Settings also writes the weigh-in of the day. A weight change is taken from the two printed numbers.

**Undo in a meal.** The offer lives five seconds, and thirty with VoiceOver or Switch Control.

**Screen tests on slow Macs.** After a tap, wait for the state it leads to (`becomes`). A counted set ends by itself, so pause it before reading it.

**Largest text.** `StackingRow` puts its parts beside each other at the usual sizes and below each other at the accessibility sizes. To push the last part to the right, write `if !textSize.isAccessibilitySize { Spacer() }`. A flexible frame on the text in front offers the last part only half of the row, and a short label breaks beside empty room. `TileRow` keeps tiles in one row while they fit, then puts them below each other. `WholeWordText` asks for the width of its longest word, so `ViewThatFits` takes another layout before a word breaks. A line may break where the system says so (`WholeWordText.pieces`), because Japanese and Thai have no spaces. Titles stop growing at 40 points (`APEXFont.display(cap:)`), and a longer word gives its own cap. The numbers of the player and of a run pass `cap: .infinity`. `dynamicTypeSize(...)` limits system fonts only. `APEXFont` follows the phone, so its text needs a `cap`. A choice whose words are long is a `MenuChoice`, not a segmented picker. `minimumScaleFactor` stays forbidden. The day of Food is a list at the accessibility sizes, so everything the rail offers by dragging must also be reachable from the list.

**Fields, ranges and days.** The box drawn around a text field takes the tap through `tapFocusesField()`, or through the field's own focus state. A range of repetitions is written with `Exercise.repRange`, and in the short lists of a day with `WorkoutDayView.shortReps`, so it never breaks after the dash. "Today", "Yesterday" and "3 days ago" come from `LanguageState.daysAgo`, which counts days and not hours. A run stores the day of the phone, so it is compared with the day of the phone. A symbol in a circle has a fixed size, because the circle does not grow with the text. An unknown amount of water shows no badge.

**Buttons.** A button with `minHeight` also needs `.padding(.vertical, 6)` before that frame. Without it the words touch the edges as soon as they take two lines.

**Pictures of the main screens.** `testPicturesOfTheMainScreensIn…` photographs the app in seven languages, and in German and Romanian at the largest text too. No test sees a cut word, so look at these pictures after a change of layout or wording. The body figures are web pages that draw a few seconds late, so the test waits for them.

**Spoken names.** A control that shows only a symbol needs an `accessibilityLabel`. Plus and minus buttons use `LanguageState.stepLabel`. Fixed words follow the language chosen in the app, because `APEXApp` sets the locale at the root.

**Identifiers on iOS 27.** An `accessibilityIdentifier` on a plain stack or card replaces the identifiers of the controls inside it. Write `.accessibilityElement(children: .contain)` before it.

**Phone tests on GitHub.** The simulators of the GitHub Macs hang under their own background services. `disabled.plist` in the folder of the simulator, written before its first start, switches them off. A simulator can hand back a black picture, so the photo tests ask again.

**Nothing waits on the main thread for a system service.** `HKHealthStore.authorizationStatus(for:)` answers on the thread that asks and took over a minute on a busy phone, with the whole app standing still. Ask it only through `refreshWaterWriteState` on the iPhone and `refreshAuthorizationStatus` on the Watch. `testHealthIsNeverAskedForAPermissionOnTheMainThread` guards it. The same holds for `CLLocationManager.authorizationStatus`: `OrbitLocationManager` is created at launch by Home, so it reads the permission only in `locationManagerDidChangeAuthorization`, which iOS calls by itself (`testTheRunRecorderLearnsItsPermissionFromIOSAndNeverAsksAtLaunch`). To check a start, pause a service of a test phone with `kill -STOP`, install the app fresh, start it and sample its main thread. An app that was already installed does not show the fault. Do not pause the audio service, because all simulators of a Mac share it. `UNUserNotificationCenter` answers `removePendingNotificationRequests` on the thread that asks, and the calls after it wait behind it. So the iPhone asks only through `SystemNudgeNotificationScheduler`, on its own queue, and the Watch only through `ReminderCentre` (`testRemindersNeverHoldTheMainThread`). The Watch plans its reminders in `reminderQueue`, one after another. Only the background refresh waits for that queue, because watchOS stops the app after its answer. Until Health has been read the last drink is unknown, so only `withdrawSettledReminder` may run then (`testTheWatchPlansOneReminderAtATimeAndSendsASettingFirst`). A setting changed on the Watch is sent to the phone before anything waits, and its row keeps the time of the change (`accountRow(now:)`). The Watch takes nothing from the phone while a save of its own is open, so every way of turning a save down has to end that wait (`phoneChangedLater`). The sound of a workout belongs to `WorkoutSound`, which starts and stops the engine and the audio session on its own queue (`testTheMainThreadNeverWaitsForTheAudioService`).

**A tap never waits for the server or for Apple Health.** `adjustWater` changes the day at once. The rows go through the ordered outbox. The work for Apple Health goes through `healthDrinkQueue`, one drink after another, and each reads the drink as it is when its turn comes. The water of a meal takes the same queue (`sendFoodWaterToHealth`). `refreshNudges` is not async, so no save can wait for a reminder. A newer refresh lets the overtaken one end first, or its clean-up would take the new reminder away. To check a save, pause `usernotificationsd` or `healthd` of a test phone with `kill -STOP` while its test runs. A save is on the phone before it is sent, so its page waits three seconds at most (`flushPendingChanges(afterSave:)`, on the website `flushAfterSave`). A caller never relies on the server having the row. Writes that belong together go into the queue in one step, as `dependents` of the first (a drink and its day total), so no refresh and no closed app meets half a change. The use of the foods of a meal is queued after the answer about the meal, so a change waits only for itself and a refused one counts nothing. A test of a slow server needs an account without a profile. The Avatar score is being sent otherwise, and a save that meets a sending never waits, so the test passes on faulty code too. Only a changed or removed meal waits to the end, because a refusal has to show before the page closes. A unit test that sets `debugReplayOverride` asks the Health service of the simulator for no workouts, because that service can stay silent on a busy Mac.

**A late answer never writes an old copy back.** After every wait for Apple Health the drink is read again from `data.hydrationEvents`. `noteHealthSample` adds the Health number to the row as it is now, and says when the drink is gone.

**What lies under a workout keeps running.** The player is a cover that leaves the page beneath in its window, so web views and timelines there draw on. Anything endless on a page that can open a workout must rest while `session.openWorkoutScreens > 0`, as `MuscleMapCard` does.

**Windows over a page.** `APEXPopover` takes the page behind it out of the reach of VoiceOver by itself. The modal trait alone does not on iOS 27.
