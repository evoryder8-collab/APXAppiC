# FITR MAX 1.0.1 (481) verification

Base build 480, commit `462e3026`. Build 481 is about four rare achievements. Each opens one big moment with a solid object, the person's own number, a real sound and a picture to share. It comes at most once a day and never stands in the way. No server change. Builds from 402 on keep working with the same data. The scoring rules are unchanged.

## What is new

| For the person | How it works |
|---|---|
| First workout, new rank, medal chapter complete, full week | A dark page with the object in 3D: the app's mark, the shield of the rank, the gold medal, the ring of the week with the trained days lit. It turns in once and stands still after about a second. A finger can turn it. |
| Once a day | The second rare thing of a day is the card that build 480 has. The day is used up when the big moment was really on the screen. |
| A way out from the first frame | A tap anywhere but on Share ends it. The page under it is complete. A result that comes late does not open over a receipt that somebody already uses. |
| Sound | One real recording per moment, when the object lands. The silent switch counts, and music goes on. The sources stand in `docs/moment-sounds.md`. |
| Share | A picture of 1080 x 1920 with the object, the number, the day and the app's name. No name of the person, no body weight. |

## Checks

| Check | Where | Result |
|---|---|---|
| Unit tests | iPhone 17 Pro, iOS 26.5 | 1,897 of 1,897 |
| The same with the clock of New Zealand, Kiribati and Samoa | iPhone 17 Pro, iOS 26.5 | 1,897 of 1,897 each |
| All screen tests | iPhone 17 Pro, 402 x 874, iOS 26.5 | 192 of 193 passed at once. The other one typed 19 repetitions and wanted them gone after Delete. On a Tuesday the plan itself suggests 19 there. It types 37 now and passes. |
| All screen tests | iPhone SE, 375 x 667, iOS 26.5 | 191 of 193 passed at once. One was the same test as on the large phone. In the other iOS left out its menu with "Select All", so the test typed a name behind the old one, and the app was right to refuse 50 letters. It asks for the menu again now. Both pass. |
| Release build for real devices, all texts of the finished app | iPhone app, Watch app and watch face | all three say 481, 54,366 texts without a fault, all 90 permission texts are sentences, the four sounds are inside, no switch of the tests is |
| Picture tours of the main screens in German, Thai, Romanian, Spanish, Portuguese, Italian and Japanese, and in German and Romanian at the largest text size | iPhone 17 Pro, iOS 26.5 | nine of nine finished, 490 pictures. The receipt and the avatar page were looked at by eye in each, the day, the water and the meal page in German at both sizes, Thai, Romanian and Japanese. Nothing is cut or covered that was not before. |
| Pictures of the four big moments and of the share picture | both sizes, light, dark, largest text, Reduce Motion | looked at by eye |
| All tests of `npm test`, with the browser tests, and the production build | this Mac | 1,556 of 1,557 at once. The map library drew once more after its page was closed, which leaves an error in the background and nothing on the screen. That file of tests passed in a second run, 30 of 30, with nothing changed. The website's code is the one of build 480. |

The full screen round, the picture tours, the Release build and the website tests ran on `0f9de1d3`. After it one comment in the code and three files of tests changed, so the app is the same. The unit tests ran on `63618909`, the two corrected screen tests on `f6029fef`.

The first publication stopped on GitHub's machine at one browser test, the double tap on Skip in the player. The player ignores a second tap for 0.6 seconds. The busy machine needed longer than that to draw the next set, so the test tapped too late. With a browser slowed down on purpose the same error came here too. The test now gives the second tap its time, 0.3 seconds after the first, and passes at both speeds. With 0.7 seconds it still fails, as it should. The website itself did not change.

Two independent reviews read the whole change, one for errors and one for its structure. Neither found anything that has to be repaired before a release. A third read the repairs made after them. It found one unit test that still looked for a line of source that had moved. The test is corrected, and two new ones check what it stood for: a receipt opens with its result, never opens again once closed, and never opens for another account. Every point was checked against the code. The ones worth it are repaired, with a test where a test can show them.

## Found and repaired before the release

- With VoiceOver a moment that was ready in time could still come as the card. The receipt now opens with its result.
- "Session complete" was spoken at the save. It now waits for the result and leaves the word to the sound of a big moment.
- After a phone call in the middle of a sentence of the coach the sound could have stayed away.
- The first workout was blue on the big page and teal on the card. Both are blue.

One precaution is not a proven repair. Done stands where Continue stood, so the page under a big moment takes no tap in the first 0.35 seconds after it. A double tap in the simulator did no harm on either phone size without this guard, so its test does not show that the guard is needed.

## What changes for people who already use the app

- "Session complete" comes a moment later, when the receipt opens.
- Someone who reaches one of the four after the update sees the big page once a day. Nothing that build 480 has already shown comes again.

## Not checked

- VoiceOver was not heard. The simulator did not start it. Tests cover the labels and that the page under a big moment is hidden from it.
- The second medal chapter was tested in the code only, the first with a real saved quest in the app. The full week goes from the plan to the big page in a test, but no screen test saves one.
- Nothing was tried on a real iPhone: how fast the object appears on the oldest one, warmth and memory, the tap in the hand, the silent switch, Bluetooth.
- How the sounds feel on a phone. They were measured, and the owner chose them by ear from the files. The test shows that the sound starts with the landing and is let go when the page closes, not that its fade is smooth.
- iOS 17 and iOS 27. The simulators here have iOS 26.5, so only the compiler covers iOS 17.
- When a rare result needs longer than 0.4 seconds and the person already uses the receipt, it comes as the card and without a word of the coach.
- The new share picture was read by eye in English only. Its words are the ones of the card.
