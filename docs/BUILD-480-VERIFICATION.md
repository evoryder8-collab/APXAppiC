# FITR MAX 1.0.1 (480) verification

Base build 479, commit `3d6ab5f8`. Build 480 is about the right moment. It rewards a person with their own true number, teaches one small shortcut on the day it helps, and never interrupts. No server change. Builds from 402 on keep working with the same data. The scoring rules are unchanged.

## What is new

| For the person | How it works |
|---|---|
| The plan right after the questions | Training days, minutes, last day, calories, protein, water and the Avatar's starting points, read from the saved plan. Then Apple Health, the only permission asked for at sign-up. |
| One card on top of the workout receipt | What this workout earned: a record, a rank, a medal, the first workout, a full week. The kilograms and the rest of the receipt follow at a touch or after 1.65 seconds. |
| "5 of 5, Routine complete" | The Next card counts the day once, for six seconds, when the last step is saved. |
| The first day | "Welcome. Start with this." with one glass of water. |
| Ticks that are drawn | A finished set, a drink, a supplement and a saved meal answer with a tick and one tap in the hand. The Watch celebrates the water goal once a day. |
| Tips | Save an amount you often type as a button, move breakfast to the hour you eat it, turn on reminders, make a meal a favourite, use the meal you built by hand last time. At most one a day, and a closed one stays closed. |
| Pop-ups one at a time | Nothing opens by itself over a workout, a run, an open page, the keyboard or the count of the day. |

## Checks

| Check | Where | Result |
|---|---|---|
| Unit tests | iPhone 17 Pro, iOS 26.5 | 1,877 of 1,877 |
| The same with the clock of New Zealand, Kiribati and Samoa | iPhone 17 Pro, iOS 26.5 | 1,877 of 1,877 each |
| All screen tests | iPhone 17 Pro, 402 x 874, iOS 26.5 | 176 of 177 passed at once. The other one waited for a question that iOS asks once per phone. The app did the right thing. The test was repaired and passes. |
| All screen tests | iPhone SE, 375 x 667, iOS 26.5 | 174 of 177 passed at once. One found the crash below. One was the same test as on the large phone. One pushed past a number that a person sees. All three pass now. |
| Everything around the quick log again after its repair, and the test that proves it | iPhone 17 Pro and iPhone SE, iOS 26.5 | 14 of 14 on each |
| The sign-up, cut off before every single write | iPhone 17 Pro, iOS 26.5 | 60 of 60 runs while the Mac was busy |
| Release build for real devices, all texts of the finished app | iPhone app, Watch app and watch face | all three say 480, 54,366 texts without a fault, all 90 permission texts are sentences |
| Picture tours of the main screens in German, Thai, Romanian, Spanish, Portuguese, Italian and Japanese, and in German and Romanian at the largest text size | iPhone 17 Pro, iOS 26.5 | nine of nine finished, 490 pictures. The day, the water page, the receipt and the meal page were looked at by eye in each, and the new plan page on both sizes. Nothing is cut or covered. |
| All tests of `npm test`, with the browser tests, and the production build | this Mac | 1,557 of 1,557 |

The full screen round and the picture tours ran on `e595f24d`. After it one file of the app changed, the quick log. The unit tests, the tests around the quick log and the Release build ran on `bf312f8e`.

Five independent reviews read the code: the workout card, the day with its tips and the Watch, the meals and texts, the sign-up with the pop-ups and all parts together, and last the structure with the repairs. Every finding was checked against the code. The real ones are repaired, with a test where a test can show them.

## Found by the tests

**A plan that could vanish. Nobody had this build yet.** The sign-up of 480 saves the typed numbers before the plan, so a lost connection never leaves a plan beside a body nobody described. That order opened a gap. As soon as the app knows the body, it keeps the daily goals in the settings and sent the whole settings row for them in the background. When this older copy arrived after the plan's row, or waited in the queue until the next start, it took the plan's marks away, and the plan was gone. One test that cuts the connection before every single write met it in several runs on a busy Mac. While a plan is being saved, no other copy of the settings is sent now. The same holds for a plan built later in the app, where the way of saving is older than 480.

**A crash that build 479 has too.** Removing an exercise with minutes and seconds, such as a walk, from the quick log closed the app. The time field stores its number when it goes, and looked for its set by the place in the list, which was gone. It now looks for the set itself. The workout page, the player and the receipt already did. Before the repair the new test closed the app, now the quick log stays open.

## What changes for people who already use the app

- The way into the app after the setup takes two taps instead of one, because the plan has its own page.
- Reminders are no longer asked for at sign-up. A tip offers them after a meal was logged at its hour on several days.
- A quick log that earned something opens its receipt, one tap more than before. A quick log that earned nothing closes as before.
- Praise is spoken after the workout is saved. Before that the page says "Check and save".
- A workout moved to another weekday counts for the full week. A rank or quest test is not counted as a training day.
- The count of the day belongs to the Simple page. Advanced does not show it.
- Access that ends during a run waits until the run is saved.
- The plan guide names the water of a day without training, on the website too, and says that it rises on training days. It named an average that no day asked for.

## Not checked

- Nothing was tried on a real iPhone or Watch: the taps in the hand, Apple's own Health sheet, VoiceOver by ear, one water goal on the wrist.
- The new order of saving at sign-up was cut off before every single write against a stand-in server, not against the real one.
- The new sentences by native speakers. Swiss German, Japanese and Thai deserve one look.
- With 600 logged workouts the sums for the card take 0.8 seconds on this busy Mac. The receipt does not wait for them, the card fades in later.
- iOS 27.
