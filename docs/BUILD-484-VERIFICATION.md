# FITR MAX 1.0.1 (484) verification

Base build 483, commit `d7c862e7`. Build 484 is about the kitchen itself: the app leads through the cooking, cooks ahead for a week, and puts one plain plate under every kitchen. It also learns how fast someone eats. The app and the website have the same rules. The server needs nothing new, and builds from 402 on keep working with the same data. The scoring rules are unchanged; only the time a meal counts from can move.

## What is new

| For the person | How it works |
|---|---|
| Cook along | One page to scroll, with a photo of how each step should look, in the order a calm cook would work. A tap is asked for only when something goes on the heat. |
| The stove calls | That tap starts the clock. The iPhone, the Watch and the website say when to turn it, and the answer can be given on the call. A mistaken tap can go back. |
| Cook once, eat for days | One pot for up to seven days, for breakfast, lunch or dinner. The app says which boxes go into the fridge and which into the freezer, and when they have to be cold. |
| The boxes on the Simple page | How many are left, which one is next, what to take out of the freezer tonight, and when to cook again. |
| Simple plate | Under every kitchen: one protein, one side, one green. They stay the same from kitchen to kitchen and only the seasoning changes. |
| When a meal started | Food after training counts from about when the meal started, not from when it was logged. The app learns the pace, and the time can always be corrected. |
| A photo for everything | All 3,033 dishes and every simple plate have a photo of the whole plate. 1,804 of them are new. A test fails when one is missing. |
| The guide | Every one of these has its own page. A test fails when a page is missing. |

## The rules for the boxes

- Two days in the fridge, one for rice, everything else into the freezer. See `docs/MEAL-PREP.md` for the sources.
- Raw toppings, pickles and sprinkles stay out of the box.
- A pot with something the person leaves out is never offered. If it is left out later, the pot goes, the days are filled again and one line says so.

## Checks

| Check | Where | Result |
|---|---|---|
| Unit tests | iPhone 17 Pro, iOS 27.0, on GitHub | 2,209 of 2,209 with the clock of Zurich and of Pago Pago. 2,204 of 2,209 in Auckland and Kiritimati, where 1 January had begun. The five are test mistakes, corrected since (below) |
| Screen tests of the new pages and of the meal plan | iPhone 17 Pro and iPhone SE, iOS 27.0, on GitHub | 50 of 56 at the first try, 28 tests on each phone. The six others: three ran late in the evening, when today's meals are over and the week opens tomorrow by itself. One drag landed on the bar at the bottom of the page. One phone of the test machine did not start the app. One, six dinners cooked ahead on the small phone, failed once without a cause I could find. All six pass since, on the same iOS |
| All other screen tests | iPhone 17 Pro and iPhone SE, iOS 27.0, on GitHub | 372 of 384 at the first try, 192 tests on each phone, one skipped as planned. Ten of the eleven failures were mistakes of the tests or of the test machine (below). The eleventh, a silent reminder switch, is repaired in build 485 |
| Lock screen, running clocks, alarm and notification of the stove | iPhone simulator, iOS 26.5 | Looked at in English, German and Portuguese: clocks of 1 minute and of 4 hours, the first and the late alarm, the notification for someone who refuses alarms, and the answer on the lock screen |
| A pot planned for Sunday, then milk left out, by hand | iPhone simulator, iOS 26.5 | The page says "The pot for Sunday is gone. It holds milk and lactose.", and tonight's dinner is one without milk |
| The live website after the publication | https://evoryder8-collab.github.io/APXAppiC/ | 600 MB, all 3,501 photo files answer with their full size |
| Pictures of every page of the cooking call on the Watch | smallest and largest Watch, watchOS 26.5 | 36 pictures, 18 states on each size, in English, German, Romanian, Portuguese, Thai and Japanese, at normal and largest text, and three states with the wrist down. All looked at. No finger or crown was used |
| Release build for real devices, all texts of the finished app | iPhone app, its widgets, Watch app and watch face | build 484 in all four parts, 59,397 texts in nine languages, none missing or wrong, all 99 permission texts. 547 MB, build 483 had 435 MB. The photos are 103 MB of the difference |
| All tests of `npm test`, with the browser tests, and the production build | GitHub's Linux machine, right before the publication, and here with the date of 1 January | 2,003 of 2,003, both times |
| The new browser tests in Safari's engine | GitHub's Linux machine | 77 of 78. The one failure came from the test itself, whose own reload cut off its requests. It is corrected and passes in both engines. In the older tests of the whole website the three known ones still fail there: the reminder switch, an open run, and one letter of a coach |
| Sixteen made-up people who cook ahead for four weeks | the engine, this Mac | 286 boxes, 282 eaten, 5 thrown away, no rice after the first day. The day's limits hold in 29 of 64 weeks, without boxes in 21 |
| A pot with something the person leaves out | the engine, this Mac, 180 runs | never offered, never kept |
| The same questions asked to the iPhone's and the website's engine | both | the same answers: 231 on the plan, 22 cooking pages, 110 on the boxes |

## Found and repaired before the release

- On the website a short step of the cooking page was marked as done too early, and the next one as "now".
- Whoever left a page of the website while its dinner or pot was still being saved was taken back to it.
- On a desk and on the narrowest phones the photos of the steps lay over the call to turn the food.
- Three left-over boxes all said "Wednesday", as if they were three dinners of one day. They say "eat by Wednesday" now, on the iPhone too.
- In a kitchen without a simple plate a button of the website did nothing. It leads back to the dishes of that kitchen.
- On the iPhone the cooking page jumped to its top after "Start the clock" and after a tap on a photo in the strip.
- Whoever logged a planned meal first and wanted to cook it then no longer found its recipe. The page stays open now, and an eaten meal keeps its "Ingredients".
- On the website the plan could stay empty, or change to "Access needs attention", when the computer's two clocks ran a few milliseconds apart. The website has had this fault since the access check exists.
- On the website the foods of an own recipe with six or more foods lay over the name above and the button below.
- On the website a line that appeared above the week pushed the days down, and a tap at that moment was lost.
- On the iPhone the steps with the blender, the kettle, the microwave, the oven, the rice cooker and the air fryer showed a square photo in a wide card, with bare strips at both sides. They have wide photos now, and a test fails when a cooking photo has another shape than its card. The round plate of the last step lost its empty frame.
- On the iPhone the cooking page started afresh as soon as it asked "Something is still cooking" or opened its page of the guide, and took the question with it. It keeps its place now, from the dish and from the plate. From the Simple page, the prep page and a tapped call the guide is tested, the question is not.
- The last photo of the cooking page could not be scrolled to the end, and the line "I will call again" closed the guide opened from it after six seconds.
- On the website a tap on the other dish was lost when the first dinner finished saving at that moment (4 to 5 of 60 before, 0 of 120 after).
- On the website the week or a dish could stay away: the access was refused when the browser's two clocks differed by 2 ms, and a lost answer was never asked for again (19 of 60 before, 0 of 40 after). The clocks may differ by five minutes now, as on the iPhone. The end of an access still counts.
- On the website the slider of the plate went back when somebody moved it the moment the page appeared (19 of 600 tries on GitHub's Linux machines). A test hits that moment now.
- On the website more foods from the server could push a found food away under the finger.
- On the iPhone a finger that rested on a food for a tenth of a second and then scrolled slowly also opened that food (4 of 4 before, 0 of 5 after, on four pages). Every sheet of the app takes such a press back now.
- On the iPhone the small calendar button beside "Cook this on Sunday" was a second wide orange button. It is small and quiet now, and a test measures it.
- On the iPhone SE the numbers under "How many dinners?" lay behind the buttons. The photo of the dish gives way there, and a test measures that too.
- On the iPhone the words of a food stood in the button "Leave it out" while the keyboard was up. The ground behind the buttons stays dark now. Build 483 has this fault.
- VoiceOver called every finished step of the cooking page "Selected". Only the step on the screen is selected now.
- On the smallest Watch the German call to check the meat read "Das dickste Stück", and the verb was cut off. The food name takes one line there now, the instruction is always whole, and the late warnings are shorter in English, German, Spanish, Italian and Portuguese.
- On the largest Watch long calls lost their photo, and every photo had a thin black strip at both sides. The photo stays behind the words now and reaches the edge.
- On the lock screen of the iPhone the small photo of every call was an empty corner of the picture, bare stone or wood. It shows the food now, and a test compares the small photo with the large one.
- At large text the answer "Sim, está cozinhado" was cut off on the lock screen. The answers take two lines there now.
- iOS cuts an alarm after two lines, so a late warning ended in "Off the heat first, then cut it o…". The alarm says the half that saves the food now, and leaves the name of the food out where both do not fit. A test measures every call of every dish in nine languages at the width of the narrowest iPhone.
- In the open Dynamic Island a clock of ten minutes and more broke over two lines. It stays on one, also with hours.
- In German 532 lines of the recipes wrote "füllung" and "wasser" with a small letter.

## Test mistakes that looked like faults

- "Share" on the big moment page counts as not pressable on iOS 27 for the test tool, in 6 of 6 rounds. The test that really taps it opens the share sheet on the same system. The page is judged by the position of the button now, and the tap test stays.
- "1 needs attention" did not open in one test because the test ran out of scroll steps.
- Two sign-in tests failed on this Mac while the Watch app was opened next to them for its pictures. A Watch that opens starts an app that has not started yet, and those tests build such an app. With the Watch off all 26 pass, with it opening three fail. A real app has started by then.
- Five unit tests failed on GitHub's phones in Auckland and Kiritimati, where 1 January had begun. In four the test person has their birthday that day and is suddenly a year older than on the past day they compare. The app keeps the past day's target, as it should. In the fifth the test person lives in Zurich and gets the date of a phone in Auckland. Both are corrected and pass with the date of 31 December and of 1 January.
- The picture tour of the cooking page tapped a photo that had left the row on the left.
- Three tests of the plan failed late in the evening. The week opens its first day by itself, which is tomorrow by then, and the test's tap closed it again.
- Four taps of the tests landed on a bar, behind the keyboard or outside the page instead of on the food, the knee, the search result or the delete button they meant. The tests bring these into the open first now, as a person does.
- The Shortcuts app of iOS 27 shows its own news page at the first start and has a new name for its search field. Two tests knew neither, on both phones. Both pass on iOS 26.5. For iOS 27 see the report of build 485.
- On iOS 27 the test tool calls "Continue" on a big moment not pressable in 15 of 20 cases, and a tap closes the page in 20 of 20. The tap decides now.
- Twice a phone of the test machine did not start the app at all. Both tests pass on the next phone.

## Not checked

- Nothing was tried on a real iPhone, Watch or stove, and nobody has cooked with it yet.
- The keeping times, the cooking checks and the words about food safety were not read by a professional. That has to happen before strangers cook with it.
- Every photo was looked at, most of them at the size of a stamp. A small mistake on a plate can have slipped through.
- The Romanian and Thai sentences were not read by natives.
- The yes button on the full-screen alarm could not be proven. The simulator refuses it because a test build has no team signature ("Unable to get teamId"). It has to be pressed once on a real iPhone. If it fails there, the alarm rings until it is slid away, and the same button on the lock screen takes the answer, which is tested.
- An answer from the notification was not pressed by hand, only by the automated tests.
- iOS redraws the card on the lock screen two minutes after the last change at the earliest. With a step of one minute (five dishes) the alarm rings on time and the card follows up to a minute later.
- When a planned pot would break a limit of the week, the meals still ahead are chosen again, today's too. That is the rule, but nobody has used it for weeks yet.
- About 22 dishes show a pot or a pan for "cut it open" and not the cut meat.
- A Focus can hold a call back until the app has Apple's permission for time-sensitive notifications.
