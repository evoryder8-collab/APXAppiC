# Cook along

The page someone cooks from, on the phone, the lock screen and the Watch. Built after the meal plan and before meal prep, which uses the same page. The version to try is `Cook along, try it.html` (owner's research folder).

## What a person sees

- **One page to scroll.** Every step is one card with a photo, a short title and this person's grams. No page behind a page. Small photos of all steps stay at the top: done, now, cooking, next. A tap on one goes there.
- **A tap only when something goes on the heat or comes off it.** Cutting, mixing and washing need none: scrolling is enough. A dinner like jerk chicken takes six taps.
- **The hands have no clock.** Only the stove, the oven and what stands by itself have one. It starts when the person says "It's in the pan".
- **A bar at the bottom** shows what is cooking, the soonest first. When something needs the person, the bar turns into the call.
- **A call is one thing to do, a photo of how it should look, and two answers.** "Turn the chicken" with "Turned it" and "Still pale". The second answer adds two minutes and calls again.
- **The clock calls, the food decides.** Poultry, minced meat and pork end with a check, never with a minute: cut the thickest piece, steaming hot, no pink, clear juice (gov.uk, "Cooking your food").
- **"Let's eat" logs the meal** and is the reminder that the stove is off.

## Order

Everything is cut before anything that can burn is started. Salad comes before raw meat touches the board. One pair of hands, one microwave, one oven, one kettle. Patient things (rice with a lid, marinade, oven) run alongside.

## Rules for calls

- One call at a time. What can burn comes first, what keeps warm waits.
- No answer after a minute: ring once more, and the words change to what saves the food ("Turn the heat down first").
- A clock is stored as its end time, so it survives a closed app, a restart and a dead battery.
- Answering in one place clears the call everywhere: page, lock screen, Watch.
- One tap too many is better than a call nobody hears. A late answer to a call that is answered already changes nothing.
- "Still pale" is remembered for this stove and kind of food and offered next time. Never shorter than the recipe for meat, fish and egg.

## What the iPhone allows

- iOS 26 and later: AlarmKit. Rings through silent mode and Focus, also after a restart and when the app is closed. Needs its own permission, asked at the first "It's in the pan", with one sentence why.
- **An alarm has one button of ours, the yes.** The other one is the Stop of iOS. The side button and a swipe press it too, so it only makes quiet: the call stays open, and it rings once more after a minute. "Still pale" is on the lock screen, on the page and on the Watch. An alarm shows one line and no photo.
- iOS 17 to 25, where alarms are refused, and when iOS has no room for one more: a notification with both answers, the photo and how the food should look. On silent it only vibrates. The page says so once.
- A yes to the notifications of the stove is no yes to reminders. Those still ask for themselves.
- A Live Activity shows the running clocks, the soonest first, three at most. When the first one calls, iOS draws it again by itself with the two answers on it. It can do that once while the app sleeps, so the next change waits for a tap.
- The notifications of iOS 17 to 25 are `.timeSensitive`. To pass a Focus they also need the entitlement
  `com.apple.developer.usernotifications.time-sensitive`, and that needs a new signing profile. Until then the hint on the page names the Focus.
- An ordinary notification appears on the Watch only while the phone is locked or its screen is off, and never when the phone is dead. So the Watch
  app plans its own for every call it knows, whatever the phone does. It takes a call away as soon as the two hear each other.
- The Watch app can ask for its permission only while it is open. It asks the first time it is opened with something on the stove.
- A tapped call opens the cooking page over whatever sheet is open (`openStovePage`).
- The screen stays on while cooking (`isIdleTimerDisabled`, as in the workout player).
- To check on real devices: the buttons of a forwarded alarm on the Watch, double tap as an answer, the new drawing of a locked screen at the second of the call.

## Data

`cookPage` (`src/lib/cookbook/cook.ts`, `CookPage.swift`) makes the page: a planned dish in, the cards out. `cookPhotos` adds the photos. It reads no clock and stores nothing. `shared/cookbook/cook-cases.json` holds both platforms to the same page; after a change to the rules or the recipes run `node tools/cookbook/cook-cases.mjs`.

- What must come before what is proven from the foods a step names and the pan they lie in (`cookSteps.ts`). Where that proves nothing, the recipe's order stands and the page says `unsure`.
- The words are in `names/<language>.json`: titles in `actions`, all else in `cook`. After a German change run `node tools/cookbook/swiss-words.mjs`.
- On a card: `heat`, then `bubbles`, `stay` or `leave`, then the button `tap_<place>` (`tap_bubbles` where the clock starts with the bubbles). With no calls there is no button, and `look_<look>` says when it is time to go on. At the end `drains`, or `over` (in the oven `over_oven`).
- A call: `call_<do>`, `look_<look>` (`turn_look` for a turn), then `yes_<do>` and `no_<do>`. "Not yet" adds `more` minutes (`again`). After a minute without an answer `late_<do>`. `next` has one answer.
- `oven_on` without minutes means the oven is hot already: `oven_change`. `uncooked` must be shown: after a swap no step cooks that food.
- A food counts as cooked only once a step whose action `cooks` has had it. Marinating or cutting raw chicken is not enough.
- A food from a scan or the search that stands in for a raw one takes over its `state`, `kind` and `tags` (`bookOf`, `standingIn`), so it is
  cooked, looked at and called like it. In the place of a ready or dry food nobody can know whether it is raw.
- What "not yet" taught goes in as `learned` and comes out of `learnMore`.
- `cookPage` takes its steps from `stepsFor`, like every page. `pot` is a planned dish with everything that is cooked at once.

Steps come from `shared/cookbook/steps.json`. Lunches and dinners have 7 steps and 2 moments of three minutes or more on the heat in the middle case, 6 at most; 754 of 2,262 have something to turn or check. Photos of how food should look when it is turned or checked: 40 cover 61 % of those moments, 100 cover 80 %.

## While someone cooks

One rule, `cookRun.ts` and `CookRun.swift`: `startClock` / `start`, `answer`, `openCalls`, `callNow`, `isOff`. A run holds only what
was tapped, so everything else follows from the page and the run. Twelve recorded evenings in `cook-cases.json` hold both sides together.

- **Turned late:** the other side still gets its whole time. **"Not yet"** counts from the answer, not from the call.
- **Two calls at once:** what can burn first (pan, grill, oven, air fryer, toaster, pot), what only waits last.
- **Starting the card a call opens** is the answer to that call. **An answer before the call** counts, for whoever sees it earlier.
- `sayCall` / `CookSign.Call` put a call into words: food, title, look, late, yes, no, photo. Nobody else puts call words together.

**On the iPhone** `CookStove.shared` is the only place that knows what is on. The page, the alarms, the lock screen and the Watch read it
and answer through it. `CookSign` is what goes out to places without a cookbook, with its words ready: each of them counts by itself.
After every change it tells everybody anew (`renew`): `CookRing.plan` makes at most two rings of each call, at least twenty seconds apart,
`CookCalls` takes away what is not in that plan and sets what is missing, and the lock screen gets the same sign. An answer from outside
(`answer(_:of:isDone:at:)`) names its call and the moment of the tap. It is kept before anything else happens, so a closed app loses none.
A first ring never waits for another call's second one. `isPageOpen` belongs to the page: while someone looks at it a bell rings there,
and only once that is heard is the alarm taken away. With the phone locked the alarm rings, page or not.
The lock screen has 160 points. There the photo steps aside before the words do, and the last clock before the first.
**A mistaken tap** goes back with `takeBack`, one tap and no more: "It's in the pan" and both answers, wherever they were given. The call
rings again at its old time, at once if that has passed, and what "Not yet" taught is forgotten. Only the page offers it.
One dish at a time: before a second one takes the stove, the page asks whether the clocks of the first may stop.
A stove nobody touched for twelve hours is forgotten. It is kept per account, on this device only.

An answer from a locked phone is written down under its owner before anything else looks at it.

**On the website** the same lives in this browser (`useStove.ts`). `StoveCall` stands beside every page of the site, so the call shows and
rings wherever the person is, each minute until somebody answers. The bell is the one of the iPhone (`cookBell.ts`). A browser is silent
until somebody has tapped, so "It's in the pan" opens it. Where that fails, no word on the page promises a call. A closed tab calls nobody,
and the page says so once. A tap on a clock answers its call early. "Undo" stands there for one minute. Two open tabs both ring, and one
answer makes both quiet.

## Where it opens

- The dish page: "Cook it now" above the steps, for every dish with steps, also before the dish is in a day.
- The next-step card on the Simple page: while something is on the stove it is the cooking card (what, how long, the call with its two
  answers), and a tap leads back to the page. That goes before every other next step.
- With nothing on a clock the cooking card stands above the next step instead of taking its place.
- Own recipes have no steps, so they have no button.

"Let's eat" logs the meal through the same way as the dish page, with the person's own share of the pot. A meal of a later day that is eaten
now counts for today. If it is logged already, it only says that everything is off. The page stays at its end after that. The guide has the pages `cook_along`, `stove_calls` and `stove_learns`.
