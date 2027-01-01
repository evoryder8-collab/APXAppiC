# FITR MAX 1.0.1 (486) verification

Base build 485, commit `5a45925f`. A change made on one device no longer undoes a change made on another.

## What was wrong

The profile, the settings and the water settings are one row each per account. The website and the iPhone sent the whole row at every save, with everything they knew at that moment. An example:

1. The iPhone has no signal. Its copy says: goal "maintain", activity level "light".
2. On the website the goal is changed to "bulk".
3. On the iPhone the activity level is changed to "very active". When the signal returns, the iPhone sends its whole row, and the goal is "maintain" again.

Meals, drinks, weights and workouts were never affected. They are a row each.

## What is new

- A save names what it changed, and only that is sent. In the example the server now has "bulk" and "very active".
- The add-ons inside the settings travel one by one. Nine of them are lists (recovery by day, activity by day, sleep, joint checks, meal times and more) and travel entry by entry, so the dinner time from the phone and the lunch time from the website both stay.
- A number travels with what it means: body fat with its source and date, resting energy with its source, the water goal with "automatic" or "own goal".
- A change that still waits for a signal is laid over what was just read in the same way, so the screen shows both.
- The water settings page on the Watch tells the iPhone what it showed when it was opened. The iPhone takes over only the difference, also when the change arrives late. Until now a late change from the Watch was dropped.
- A setting from the Watch never overtakes an older one that still waits in the queue of the Watch.
- Two open tabs of the website no longer take each other's waiting change back.
- A day of activity or recovery that is written anew leaves the other days as they are stored.
- A value that was emptied on the iPhone is emptied on the server too.

Nothing changed on the server.

## The waiting list of the website

A browser can hold a tab with build 485 and one with build 486, and both share one waiting list. Each save therefore keeps the field build 485 reads (`addon_keys`) and adds what 486 reads (`columns`, `addon_entries`, `listed_at`). When build 485 joins a save of its own into one of 486, the times differ, and 486 sends the whole row as 485 would. The same holds after a return to build 485.

## Limits

- Builds 402 to 485 still send the whole row until they are replaced. A change made with one of them can still undo a change made elsewhere.
- The add-ons are read and written in two requests. Two devices that change different add-ons within the same split second can still lose one. A function on the server would close that.
- A training plan is one thing. When two devices build one each, the later one counts.
- A water setting that was changed on the phone and changed back before a late change from the Watch arrives counts as untouched, so the change from the Watch counts.
- A save the server refused, and that somebody sends again by hand in the settings, still brings its value back over a later one of the same field. Build 485 does the same.

## Checks

| Check | Where | Result |
|---|---|---|
| All unit tests | iPhone simulator, iOS 27.0, GitHub, with all repairs | 2,248 of 2,249. The one that failed compared the wording of a renamed line. It was corrected and has passed on iOS 26.5 since |
| All unit tests | iPhone simulator, iOS 26.5, this Mac, before the last four small repairs | 2,248 of 2,249, the same wording |
| The tests around these saves, water, Health and meals | the same simulator, final version | 145 of 145 |
| All website tests with the browser tests, types and production build | GitHub's Linux machine | 2,017 of 2,017 |
| The same pages in Safari's engine | GitHub's Linux machine | 108 of 111. The three are known from earlier builds: the reminder switch, an open run after a reload, a letter on the exercise page |
| Partial saves against the real database rules | a local throwaway database with all migrations | passes, for the owner only |
| The same 14 cases on the website and the iPhone | one shared file of cases | the same result on both |
| The repairs taken out on purpose | iPhone simulator and website | with whole rows sent again the goal is "maintain" instead of "bulk". Each of four website and five iPhone repairs taken out alone makes its own test fail |
| Release build for real devices, all texts of the finished app | iPhone app, its widgets, Watch app and watch face | build 486 in all four parts, 59,397 texts in nine languages, none missing or wrong, all 99 permission texts, 547 MB |
| Two reviews of the change and a third of the corrections | the code | below |

## Found by the reviews and repaired

- After a change from the Watch was joined with a newer one from the phone, the Watch would have ignored every later change from the phone. This fault was new and never published.
- Two open tabs of the website could take each other's waiting change back. Build 485 has this fault.
- A late, older setting from the Watch could overtake a newer one and undo it. This fault was new and never published.
- A change that another tab joined into a save while that save was being sent was taken off the waiting list with it.
- A day that was stored twice made the whole history travel with each save.

## Not checked

- Two real devices signed in to the same account. Try this first: switch the iPhone to airplane mode, change the activity level there, change the goal on the website, switch airplane mode off. Both changes must stay.
- A real Watch. The order of its waiting settings follows Apple's description of the queue, and the simulator does not support that queue.
