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
- "Still pale" is remembered for this stove and kind of food and offered next time. Never shorter than the recipe for meat, fish and egg.

## What the iPhone allows

- iOS 26 and later: AlarmKit. Rings through silent mode and Focus, the second button can be ours, the system forwards the alert to a paired Watch. Needs its own permission, asked at the first "It's in the pan", with one sentence why.
- iOS 17 to 25: a notification with the same buttons (`NudgeCenter` has the pattern). On silent it only vibrates. Say so once.
- A Live Activity shows the running clocks on the lock screen (`WorkoutActivity` has the pattern).
- An ordinary notification appears on the Watch only while the phone is locked or its screen is off. With the phone open on the counter the Watch app itself has to tap the wrist.
- The screen stays on while cooking (`isIdleTimerDisabled`, as in the workout player).
- To check on real devices: the buttons of a forwarded alarm on the Watch, double tap as an answer.

## Data

Steps come from `shared/cookbook/steps.json`. Lunches and dinners have 7 steps and 2 moments of three minutes or more on the heat in the middle case, 6 at most; 754 of 2,262 have something to turn or check. Photos of how food should look when it is turned or checked: 40 cover 61 % of those moments, 100 cover 80 %.
