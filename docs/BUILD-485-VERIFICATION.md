# FITR MAX 1.0.1 (485) verification

Base build 484, commit `9097ed1e`. An iPhone that stays open shows what the website or a second phone saved, without being left and opened again.

## What was wrong

The iPhone asked the server for 37 tables by name in one channel. The server refuses all of them while one is not published, and eight were not. So no build so far has heard a single change while it was open. Each return to the app read everything, so nothing was ever lost.

Tried on the live server on 31 December 2026, without an account and without writing anything:

| How the phone asks | What the server says |
|---|---|
| Tables by name, one of them not published (builds 402 to 484) | "Unable to subscribe to changes with given parameters" |
| The whole schema (build 485) | "Subscribed to PostgreSQL" |

## What is new

- The phone asks for the whole schema and sorts out what it needs. Rows of other people and its own saves cause no read.
- Many changes in one moment make one read. Nothing is read during a workout, during a run or while a new training plan is saved.
- When the channel is refused or ends, the phone tries again after 30 seconds, one minute and then every five minutes, only while the app is on screen.
- A read that began before a save ended can no longer come last.
- A meal plan that another device just brought up to date is left alone for ten minutes, on the iPhone and on the website.
- Drinks, bottles, the drink goal and fitness results are published too (`20261231235256_live_drinks_and_fitness.sql`, applied to the live server before the publication).

## Old builds

Builds 402 to 484 stay as they are. The tables `orbit_shoes`, `orbit_segments`, `orbit_posters` and `orbit_inductions` must not be published while those builds are in use: they would all begin to listen at once, with code that has never run. `tests/live-tables.test.ts` fails if somebody publishes one.

## Checks

| Check | Where | Result |
|---|---|---|
| All unit tests | iPhone simulator, iOS 26.5, this Mac, before the repair of the reminder switch | 2,225 of 2,225 |
| All unit tests | iPhone simulator, iOS 27.0, GitHub, with that repair | 2,236 of 2,236. One of them compared the wording of the repaired lines, was corrected and ran again |
| Reminder switch allowed and refused, a dinner cooked to the end, the tapped call, all big moments | iPhone 17 Pro and iPhone SE, iOS 27.0, GitHub, with that repair | all as expected |
| All tests of `npm test` with the browser tests, types and production build | GitHub's Linux machine | 2,009 of 2,009 |
| Release build for real devices with that repair, all texts of the finished app | iPhone app, its widgets, Watch app and watch face | build 485 in all four parts, 59,397 texts in nine languages, none missing or wrong, all 99 permission texts, 547 MB |
| The live website after the publication | https://evoryder8-collab.github.io/APXAppiC/ | the page, its 16 files and all 3,501 photo files answer with their full size |
| The live server after the database change | the public key, nothing written | 33 tables are published, each with its owner rule. The old way of asking is still refused, the new one accepted |
| The guard against an old read that comes last | the same simulator | taken out on purpose, the test fails; put back, it passes |
| Four gaps of the last review (below) | iPhone simulator and Chrome | each test was seen failing before the repair and passing after it |
| Two reviews of the change, bugs and structure | the code | nothing found that loses or doubles something saved. Four small gaps closed, the coach's plan stays open (below) |

## Found by the last review and repaired

- An open website showed a day twice when the phone had saved it under two ids. It was one day on the server all along.
- News whose read had failed waited for the channel, even while the server refused the channel. Reading does not need it.
- A planned meal the server refuses for good stayed on the page with its calories until the next read.
- A look of the phone that changed nothing counted as its own change, and it could correct a plan the website had just brought up to date.

## The silent reminder switch

Once, on the small test phone with iOS 27, a tap on "Meal and supplement reminders" did nothing for more than 97 seconds. No question from iOS came up, and the page did not say that it was waiting.

The question about the permission stood in one line behind every other call about notifications. iOS answers a removal on the thread that asks, and on a busy phone that can take a minute. The question goes beside that line now, for the reminders and for the stove, and a small wheel turns until iOS has answered.

| Measured on the iPhone simulator, iOS 26.5 | Before | Now |
|---|---|---|
| A call ahead of the question has no answer yet | no answer in 30 seconds, the new test fails | answered at once, the test passes |
| A removal that takes 3.3 seconds, 132 questions beside it | each would wait for its end | 1 ms in the middle, the slowest 2 seconds |

The silence itself did not come back in six more tries on iOS 27, so this is the one cause the code shows, not a cause seen at work. When iOS itself is busy, its answer still takes as long as it takes.

## Not live yet

A coach's new plan arrives with the next full read, as in build 484: at the start, on the return to the app, or after another change. The clients of a coach have no right to read the table a plan is written to, so it needs its own way.

## Not checked

- The orders in Apple's Shortcuts app on iOS 27. They work on iOS 26.5. On the test machines with iOS 27 the Shortcuts app showed no action at all, not even Apple's own, on both phone sizes. It stayed like that when the background services it may need were switched on, so the cause is unknown. Try them once on a real iPhone.
- Two real devices signed in to the same account. That is the first thing to try: open the app on the iPhone, log a meal on the website, and watch the iPhone.
- How much battery and data an hour of live updates takes on a real iPhone.
