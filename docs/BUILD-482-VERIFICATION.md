# FITR MAX 1.0.1 (482) verification

Base build 481, commit `b6618a0a`. Build 482 is about logging without opening the app. The app suggests the next step, the person says yes with one tap or one sentence, wherever they are. No server change. Builds from 402 on keep working with the same data. The scoring rules are unchanged.

**New for the signing:** the app carries one more program, the extension `ch.apexperformance.APEX.widgets`, and it shares the App Group `group.ch.apexperformance.APEX` with the app. The steps stand in `docs/SIGNING-WIDGETS.md`. The way to build without it stands there too.

## What is new

| For the person | How it works |
|---|---|
| Siri, the Shortcuts app and the Action button | "Log my usual meal", "Log water", "Take my supplements", "Log the next step" and "Start my workout", in nine languages. The first four save without opening the app and say what was saved, or that nothing was and why. |
| The Next card on the Watch | When a step is due, it is the first thing on the Watch app. One tap says yes. Without the phone the yes waits on the Watch and is saved once when the phone is back. |
| Widgets on the home screen | "Next step" in two sizes with the yes on it, and water with one glass. After a tap the widget shows a receipt with Undo. |
| Widgets on the lock screen | The water ring, and the next step without names of foods. |
| The running workout on the lock screen and in the Dynamic Island | Exercise, set, and the rest as a countdown that runs on while the app sleeps. A tap opens the workout where it was. |

Every yes goes through one door and one queue. It saves exactly what was offered or nothing. A second tap adds nothing. What could not be saved is never shown as saved.

## Checks

| Check | Where | Result |
|---|---|---|
| Unit tests | iPhone 17 Pro, iOS 26.5 | 1,958 of 1,958 pass |
| The same with the clock of New Zealand, Kiribati and Samoa | iPhone 17 Pro, iOS 26.5 | 5,870 of 5,874 pass. The four failures were two tests, not the app. One counted on breakfast being less than three hours ago, the other mixed the day of the phone with the day of the account. Both are repaired and pass in all four time zones |
| Widgets, running workout and the five orders as iOS carries them out | iPhone 17 Pro and iPhone SE, iOS 26.5 | 4 of 4 pass on both |
| All other screen tests | iPhone 17 Pro, 402 x 874, iOS 26.5 | 202 of 202 pass |
| All other screen tests | iPhone SE, 375 x 667, iOS 26.5 | 193 of 193 pass |
| Release build for real devices, all texts of the finished app | iPhone app, its widgets, Watch app and watch face | all four say 482, 54,760 texts without a fault, all 90 permission texts are sentences, no switch of the tests is inside |
| Picture tours of the main screens in German, Thai, Romanian, Spanish, Portuguese, Italian and Japanese, and in German and Romanian at the largest text size | iPhone 17 Pro, iOS 26.5 | 485 pictures, looked at one by one. No text is cut or lies over another |
| Pictures of the widgets, the lock screen, the island and the Next card on the Watch | both phone sizes, two Watch sizes | looked at by eye |
| All tests of `npm test`, with the browser tests, and the production build | this Mac | 674, 837 and 48 pass, none fail |

All tests of the app ran on `8bc5b654`, except the Release builds and the source checks, which ran on `c6f6377c`. Between the two only tests, a document and a tool changed, so the app is the same.

Three independent reviews read the whole change: one for saving and accounts, one for everything outside the app, one for its structure. A fourth read the repairs made after them. Every point was checked against the code. Each repair has a test that fails without it, where a test can show it.

## Found and repaired before the release

- Undo of a planned meal took away what the person had added to it later. Undo now leaves a changed meal alone and says so.
- A yes on the Watch was lost when foods for the same meal followed it. The foods now wait for the yes, on a slow line too.
- A yes from the Watch that could no longer be saved ended without a word. The phone now posts a note, if notifications are allowed.
- A glass that a full phone could not take back was shown as gone and came back at the next start. It now stays and says so.
- After a start without a sign-in the widget kept the day of the person before.
- An order given after the first unlock of the day could hear "You are signed out" although the person was signed in.
- "Open FITR MAX to finish" stayed on the widget although the app had been opened.
- Any link from outside was taken for the return from a sign-in and put the account off the screen. Now only that return is.

## What changes for people who already use the app

- When a step is due, the Watch app opens on the Next card. Otherwise it opens on the water page as before, and the card is the page before it.
- Under the first workout on the lock screen iOS asks whether FITR MAX may show live activities. After "Don't Allow" the workout runs in the app as before, without the card.

## Not checked

- Nothing was tried on a real iPhone or Watch: the signing with the new App Group, Siri by voice, the Action button, a yes on a locked phone, a yes from the Watch while the phone app is closed, the always-on screen, StandBy.
- Apple allows an app in the background only a limited time. How long a real, older iPhone needs for a yes from a closed app is not measured.
- iOS 17, 18 and 27. The simulators here have iOS 26.5, so only the compiler covers iOS 17. Before iOS 18.2 "Log the next step" and "Log my usual meal" cannot open the app by themselves when a step needs it. The place waits until the person opens the app.
- If iOS ends the sleeping app during a rest, "Rest over" can stand on the lock screen for hours until iOS removes it.
- Locking the phone in the middle of a set shows "Paused", because the player has always paused then.
- When a widget changes after a yes from Siri or the Watch, it does so a moment later, not at once.
