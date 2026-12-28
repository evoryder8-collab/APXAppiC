# FITR MAX 1.0.1 (479) verification

Base build 478, commit `e30683c9`. Build 479 is about logging without work. The app offers the most likely entry with real numbers, one tap saves it, and every one-tap save can be undone. No server change. Builds from 402 on keep working with the same data. The scoring rules are unchanged. The website shows none of this yet, it got one repair.

## What is new

| For the person | How it works |
|---|---|
| The Next card on the Simple page | Names one thing to do now: a meal, a workout, supplements, water, the Morning check. One tap saves it, Undo stands beside the receipt. "Not now" lets it pass for the day. |
| The usual meal | A meal eaten on two earlier days is offered whole, in the card, on the meal page and in the reminder. A planned meal goes first. |
| Own foods | A food that no search finds is typed in once, per 100 g or per serving, and corrected or deleted later. |
| "Meal finished at" | Every meal says when it was eaten. |
| Sets start with last time's numbers | "Last time 60 kg × 10", then plus, minus or one tap for the whole set. |
| Time in minutes | "30 min" and "1:30 min" where it said 1,800 and 90 seconds. |
| Meal and supplement reminders | "Log it", "Taken", "Later" and "Undo" work on the lock screen. The switch in Settings did nothing before. |
| Weight from Apple Health | It is shown as measured and is not asked for again. A typed weight always wins. |
| New accounts start on the Simple page | Existing accounts stay where they are. |

## Checks

| Check | Where | Result |
|---|---|---|
| Unit tests | iPhone 17 Pro, iOS 26.5 | 1,809 of 1,809 |
| The same with the clock of New Zealand, Kiribati and Samoa | iPhone 17 Pro, iOS 26.5 | 1,809 of 1,809 each |
| All screen tests | iPhone 17 Pro, 402 x 874, iOS 26.5 | 132 of 132 |
| All screen tests, for the first time on this size | iPhone SE, 375 x 667, iOS 26.5 | 124 passed at once. Eight stopped because the test tapped what a small screen keeps under a bar or below the fold. The photos show that a person reaches it. The tests were repaired, and the eight pass on both sizes. |
| A reminder answered without opening the app, with real notifications of iOS | iPhone 17 Pro and iPhone SE, unlocked, each on a fresh phone | "Log it", "Change", "Taken", "Later" pass, the meal is there once |
| Release build for real devices, all texts of the finished app | iPhone app, Watch app and watch face | all three say 479, 54,102 texts without a fault, all 90 permission texts are sentences |
| Texts in nine languages | this Mac | 6,094 of 6,094 in each language |
| Picture tours of the main screens in German, Thai, Romanian, Spanish, Portuguese, Italian and Japanese, and in German and Romanian at the largest text size | iPhone 17 Pro, iOS 26.5 | nine of nine finished, 488 pictures. A third of them were looked at by eye, among them the Next card, the meal page with its finish time and the sets with last time's numbers. In these nothing is cut or covered. |
| All tests of `npm test`, with the browser tests, and the production build | this Mac | 1,508 of 1,508 |

Five independent reviews read the code, for food, training, structure, reminders, and structure once more. Every finding was checked against the code. The real ones are repaired with a test where a test can show them. The full screen round ran on `1b668364`. After it only the test file changed.

## A repair on the website

Somebody who opened a page and went on to the next one at once could stay on the first. The new page waited for the old one to fade out, and that end never came when the old page had only just appeared. It happened in 5 of 50 quick changes. Pages now open without waiting, 163 quick changes in a row work, and a test keeps it so. The iPhone app does not have this code.

## What changes for people who already use the app

- ADHD mode now hides the Morning check, as the sentence under its switch always said.
- "Undo" on a notification leaves a meal alone that was changed after it was logged. It opens the day instead.
- Reminders are set for the day the app is opened and the next one. Someone who does not open the app for two days hears nothing more. Settings says so.
- A snack or an evening meal is asked about only when the person plans one or ate one in the last seven days.

## Not checked

- Nothing was tried on a real iPhone or Watch. "Log it" from a locked iPhone needs one try before the release.
- An own food was not saved on the real server. Its rules were read there. One save with a test account is advised.
- A real camera scan, VoiceOver by ear, and the new sentences by native speakers.
- iOS 27.
