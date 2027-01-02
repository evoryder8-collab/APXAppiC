# Meal prep and the simple plate

Both live inside the meal plan and use its engine, foods, limits and words (`docs/MEAL-PLAN.md`). This file only holds what is new.

## Meal prep: cook once, eat for days

The owner's idea, line by line: cook in bulk for up to 7 days, for breakfast, lunch or dinner. The choice still follows a
kitchen. Only dishes that suit a big pot and boxes. Fridge or freezer with honest limits. A tracker on the Simple page, on by
default, that knows how many boxes are left. A word in time to cook again. Made so that someone with ADHD has nothing to remember.

### What a person does

1. **Choose.** One slider, 2 to 7 meals. Chips for breakfast, lunch and dinner. The kitchens, for this pot. Only a plan without a week keeps them. One dish on the plate, with the minutes once and
   the minutes per meal. "Another one" and "Recommend me" work as on the plate. A dish that cannot be frozen stops the slider at its days in
   the fridge and says why.
2. **Cook.** The shopping list and the steps for the whole pot.
3. **Fill the boxes.** The pot goes on the scale, the person types its weight, and the app says how many grams go into each box, for every eater their own
   amount. Without a scale it says it in shares: "a sixth each".
4. **Cool.** "It's cooked" starts the timer. The app says which boxes go into the fridge and which into the freezer. Nobody decides that.
5. **Eat.** "I ate one" logs the meal with every gram and takes the box off the count. Undo puts both back.

### Data

`MealPlan` gets one optional field. It must be in the first build that knows meal plans, because an app that does not know it would
drop it on the next save.

```ts
batches?: Batch[]
type Batch = {
  id: string                         // uuid
  dish: string
  meal: 'breakfast' | 'lunch' | 'dinner'
  day: string                        // cooked on, or to be cooked on
  instead?: Record<string, string>   // as in PlannedDish
  portions: Record<string, [food: string, grams: number][]>   // one box of each eater: "me" or a guest's id
  boxes: Box[]
}
type Box = {
  id: string
  of: string                         // "me" or a guest's id
  place: 'pot' | 'fridge' | 'freezer'   // pot until it is cooked
  thawed?: string                    // the day it moved from the freezer to the fridge
  gone?: { day: string; how: 'eaten' | 'away'; meal?: PlanMeal }   // meal when it was eaten in another one
}
```

- Every number on a screen is counted from the boxes. No counter is stored, so two numbers can never disagree.
- Two devices: a batch only one side knows is kept. For a box, the side that changed it wins. If both did, `gone` wins.
- A batch leaves the plan 30 days after its last box is gone. The plan row holds at most 256 KB.

### Rules, one function each

`src/lib/cookbook/prep.ts` and `Core/Engine/MealPrep.swift` hold the same functions. `shared/cookbook/prep-cases.json` asks both for the same
answers (`node tools/cookbook/prep-cases.mjs` writes it).

**How long it keeps**

- `keeps(dish, book)`: days in the fridge, whether it freezes, which foods are added fresh, and what decides (`by`). The strictest food decides, and
  `shared/cookbook/keeping.json` names every food and dish that differs from the rule. The rule is **2 days in the fridge**. The FSA says 48 hours,
  the BfR 2 to 3 days, and the stricter one counts. **Cooked rice has 1 day, or goes into the freezer within the hour** (FSA). The freezer is good
  for 90 days, the shortest time the BfR gives, the one for poultry. A thawed box is eaten on the next day at the latest (FSA: within 24 hours).
- `suitsBoxes(dish, book)`: somebody read the dish and put it into `keeping.json`. Without the file no dish is offered. `forBoxes(meal, count, …)` is the cookbook with
  the dishes so many boxes can be made of, and `recommend(…, count)` picks from it.
- `mostBoxes(keeps, meal)`: where the slider stops. Dinner starts on the day it is cooked, lunch and breakfast on the next.
- `stopsAt(dish, meal, …)`: how many boxes of this dish this person can have, and what ends it: the key of a reason in `keeping.json`, or the red or processed meat of a week.
- `goodUntil(box, batch)`: the last day a box is good for where it stands now.
- `split(days, cooked, keeps)`: a box eaten while the fridge is safe goes there, every other one into the freezer.
- `cooling(batch)`: 60 minutes with rice, 90 without. The words say: several shallow boxes, lids on when cool.
- `state(box, batch, day)`: good, last day, too old. A box that is too old is never offered. The card says "Throw this one away", and `putAway` records it without
  a meal.
- Heating: until it steams all through, 70 °C for 2 minutes, only once. From frozen is fine and takes about twice as long.

**The pot**

- `pot(dish, meal, count, …)`: raw amounts for everyone who eats along, one box of each, and the dish with the minutes of the whole pot.
  `batchOf` makes the pot that waits, `withPot` puts it into the plan, `cooked` gives every box its place. `fill(batch, book, weighed)`: grams or a share for each box.
- `onStove(batch, …)`: what Cook along gets for a pot of the plan, with the minutes of all of it and without what is added fresh.
- **Minutes.** The minutes of a recipe are for the plates it makes (`serves`). For more plates cutting and shaping by hand takes longer in step with the
  amount, and what is turned in a pan needs one more round for every four plates. What simmers, boils or bakes takes as long as before. Over 653 dishes a pot of
  seven takes 4 minutes more work at the median and under 14 more for nine in ten. Filling the boxes is not counted, because nobody has measured it.
- A pot nobody cooked for a week leaves the plan (`tidied`).

**The plan around the boxes**

- `prepDays` gives the coming meals their boxes: fridge before freezer, the fewest days left first. What the person chose goes first, and the box waits
  for the next day. On its last day it goes to the next lunch or dinner instead, so that nobody has to throw it away.
- `withBoxes(plan, today, facts, book)` is the plan with those boxes in their meals, each with `box`. **Whoever shows, counts or logs a day asks it. Nobody saves
  what it gives.** `fillPlan` leaves these meals alone and counts them for the limits of the week.
- `ate(plan, box, { day, meal })` and `putBack` belong next to logging and undo. A box is never taken off the count by guessing from the log.
- `eatenAs(box, plan, today, …)`: the meal a box is logged as. A dinner box within an hour of lunch is lunch, as long as nobody logged one.
- A box that was eaten today was that meal, also when somebody only marked it: the next one waits for tomorrow.
- `evening`: the box for tomorrow moves into the fridge, and a box nobody will eat in time goes into the freezer. Never rice, and never twice. `again` is what to cook
  tomorrow, so the word about it comes on one evening only.
- `runsLow`: three or fewer left and no more than half of the pot. It names the day to cook: the same weekday as last time when the boxes last until then or
  when that was the weekday twice, otherwise the last day that leaves no gap.
- `cookDay(plan, meal, …)`: the day a new pot is suggested for, which is the one of `runsLow`, or else the coming Sunday.
- `notFor`: what the person leaves out by now and the box holds. Such a box is not offered, and the card can say why.
- `withoutWrongPots`: a pot that still waits and holds something they leave out by now goes, its days are filled again, and one line says so. Boxes that are
  cooked stay. A pot whose dish only a newer app knows stays too, as long as its foods are known and hold nothing of it.
- `eatenOn`: the day a box counts for when it is only marked. Before today's mealtime it is yesterday's.
- The boxes of the guests go along at dinner only. At lunch the person eats alone.
- A pot that still waits after its day is bought and cooked today, and its foods are not taken as used up. A new pot opens its foods on the shopping list
  again, because what is crossed off there was bought before anyone thought of it.
- `besideBoxes`: the log without the boxes. Five days from one pot are no habit.

**Tried on sixteen people for four weeks** (`node tools/cookbook/simulate-prep.mjs`), who cook on Sundays:

| | They eat what is planned | Every tenth meal is something else |
|---|---|---|
| Boxes for the person, eaten | 289, 288 | 286, 282 |
| Thrown away | 0 | 5, each one thawed and then missed on its last day |
| Rice from the fridge on the second day | 0 | 0 |
| Oldest box from the fridge | 2 days | 2 days |
| Weeks in which every limit holds, with boxes and without | 58 and 43 of 64 | 29 and 21 of 64 |

One of the sixteen, who eats Peruvian and Argentinian by the original recipe and only plans lunch and dinner, found no dish for boxes.

### The card on the Simple page

It appears with the first batch, not before, and goes when the last box is gone and nobody wants to cook again. It shows the photo, "4 left", one mark per box in
its place, and one button, "I ate one". Tapping a mark corrects it. At the end it asks "Cook again on Sunday?" with "Same again" and "Something new",
and the shopping list is ready. Settings has a switch, on by default.

**One reminder an evening at most**, at the time of the person's last reminder (19:30 when there is none after 17:00): move tomorrow's box into the fridge, or cook again. If both are
due, it is one message. A forgotten box is no problem, and the card says so: "Heat it from frozen."

The same step also stands on the Next card, in the widget, on the Watch and with Siri, through the planned meal.

### Which dishes

A dish gets a line in `keeping.json` after someone has read its foods and steps. The rough filter finds about 550 lunches and dinners. Every kitchen needs at least eight where
its cooking allows it. Breakfasts that keep are few, so about two for each kitchen are written new: baked oats, egg muffins, filled wraps, bean pots.

### Guide

Pages `meal_prep`, `fridge_or_freezer`, `boxes_left`, `cook_again` and `simple_plate`, in all languages, each with an example whose numbers
come from the rules (`tests/meal-plan-guide.test.ts`). Safety words are read
by a professional before strangers use them.

## The simple plate

For people who want chicken, rice and salad, in every kitchen, without looking for it.

- A switch under the kitchen's name: "Thai dishes | Simple plate". Protein (chicken breast, salmon, beef steak, tofu), side (rice, potatoes, sweet
  potato, couscous) and green (salad, peas, broccoli, roast vegetables) are chosen once and stay when the kitchen changes. Only the seasoning
  changes. "Only salt and pepper" is always there.
- It is never called a traditional dish. The words are "seasoned the Thai way".
- The slider sets the work, from ready-cooked chicken with pouch rice and washed salad to marinated and grilled.
- `simpleDish(id)` builds the dish from `shared/cookbook/simple.json`. The id says everything: `simple:chicken:rice:salad:thai:1`, and `plain` in the place of a
  kitchen is salt, pepper and lemon. The plan stores that id like any other dish. An app that does not know it leaves the meal as it is.
- The amounts come from the same engine: the person's goal, their limits and their allergies. A seasoning that holds something they leave out falls
  back to salt, pepper and lemon, and says so.
- The first suggestion is what the person logs most.
- "Something plain" stands in "Recommend me". The search over all dishes finds "chicken rice" in every kitchen.
- Photos: chicken, rice and salad has one for each kitchen, every other mix has one without seasoning. Always one whole photo.
- Guide page `simple_plate`.

### How it is made (`simple.ts`, `SimplePlate.swift`)

`findDish` answers to these ids, so the week, the limits, the shopping list, the steps, another tool in the kitchen, the merge of two devices and the
boxes treat a simple plate like every other dish. It stands in no list of dishes, and the plan never picks one by itself.

| Stop | Chicken, salmon, steak, tofu | Rice, potatoes, sweet potato, couscous | Salad, peas, broccoli, roast vegetables | Seasoning |
|---|---|---|---|---|
| 0 | bought cooked, tinned, cold roast beef, warmed tofu | pouch, microwave, hot water | the same at every stop, peppers from a jar | only what needs no knife |
| 1 | fried | pouch, microwave, hot water | peppers from a jar | the whole seasoning |
| 2 | grilled, tofu fried | boiled, roasted, roasted, hot water | roasted | the whole seasoning |
| 3 | marinated for 20 or 30 minutes, then as before | as before | roasted | part of it is the marinade |

- **Score and minutes** come out of the steps with the formula of the book. Chicken, rice and salad the Thai way has 81, 60, 53 and 46. The plate is simple by
  nature, so it scores higher at the last stop than most dishes there.
- `simpleParts(plan, { kitchen, stop }, …)`: what this person can choose, the parts they log most first. The first of each list is the first suggestion.
- `simplePlate(plan, day, meal, choice, …)`: the plate, weighed, as an `Offer`. `without` names the foods of the seasoning they leave out. Then the plate has
  salt, pepper and lemon, and the app says why. Null means they cannot have one of the three parts.
- `tonight` keeps the plate and only changes the work.
- `simpleName(id, words)`: "Chicken, rice and salad, seasoned the Thai way". The words of all nine languages stand in `simple.json`, and `loadWords` and
  `Cookbook.words` put them into `words.simple`. **A screen that reads `names.dishes[id]` has to ask this function for a simple plate.**
- **Boxes.** From stop 1 on every simple plate suits a pot. The salad, the sauce and what lies on top are added fresh, a pouch of rice is opened on the day, and
  potatoes are not frozen because they turn mushy.
- **How well it fits.** For the sixteen people of the simulation, with every part they may have, 98 or 99 % of the plates land on their goal or close to it at
  every stop. In the book it is 96 to 98 %. Salmon is too fat for a lean goal such as 47 g of protein in 640 kcal, and the plate says so like any other.
- Most seasonings only take foods the dishes of that kitchen use as well. Ten foods are on the approved photos and not in those dishes: sambal and
  coriander (Indonesian), low-salt soy sauce (Japanese), vegan kimchi (Korean), tarragon (French), chilli (Romanian), thyme (British), chilli flakes (Argentinian and
  Turkish), pickled turnip (Lebanese and Syrian).

### Photos of the simple plate

`photo` is a file stem, as for every dish. 183 are needed, and all of them are taken and stand in `public/meal-photos/`. A simple plate always has a photo.

| Stem | Photo |
|---|---|
| `simple-<kitchen>`, 31 | `<kitchen>-1`. Three have a short name: `indo` is Indonesian, `leb` Lebanese and Syrian, `med` Mediterranean. `persian-2` is the newer one, and `plain` shows lemon and parsley, so it is `simple-mixed` |
| `simple-<protein>-<side>-<green>`, 64 | `<protein>_<side>_<green>-1` |

- The photo of a kitchen stands for chicken, rice and salad when all of that seasoning is on the plate. Every other mix has the one without a seasoning.
- A part that looks different at a stop has its own word there, `look` in `simple.json`, and 88 photos carry one: `tinned_salmon`, `cold_beef`, `soft_tofu` (only
  warmed), `jacket_potato` and `jacket_sweet` (from the microwave), `jar_peppers`. So the photo of tinned salmon with rice and salad is
  `simple-tinned_salmon-rice-salad`.
