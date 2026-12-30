# Meal prep and the simple plate

Both live inside the meal plan and use its engine, foods, limits and words (`docs/MEAL-PLAN.md`). This file only holds what is new.

## Meal prep: cook once, eat for days

The owner's idea, line by line: cook in bulk for up to 7 days, for breakfast, lunch or dinner. The choice still follows a
kitchen. Only dishes that suit a big pot and boxes. Fridge or freezer with honest limits. A tracker on the Simple page, on by
default, that knows how many boxes are left. A word in time to cook again. Made so that someone with ADHD has nothing to remember.

### What a person does

1. **Choose.** One slider, 2 to 7 meals. Chips for breakfast, lunch and dinner. One dish on the plate, with the minutes once and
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
  day: string                        // cooked on
  instead?: Record<string, string>   // as in PlannedDish
  portions: Record<string, [food: string, grams: number][]>   // one box of each eater: "me" or a guest's id
  boxes: Box[]
}
type Box = {
  id: string
  of: string                         // "me" or a guest's id
  place: 'fridge' | 'freezer'
  thawed?: string                    // the day it moved from the freezer to the fridge
  gone?: { day: string; how: 'eaten' | 'away' }
}
```

- Every number on a screen is counted from the boxes. No counter is stored, so two numbers can never disagree.
- Two devices: a batch only one side knows is kept. For a box, the side that changed it wins. If both did, `gone` wins.
- A batch leaves the plan 30 days after its last box is gone. The plan row holds at most 256 KB.

### Rules, one function each, the same in TypeScript and Swift, cases in `shared/cookbook/prep-cases.json`

- `keeps(dish, book)`: days in the fridge, whether it freezes, and which foods are added fresh. The strictest food decides.
  Planned for 2 days in the fridge, never more than 3. **Cooked rice: 1 day, or into the freezer within an hour.** The freezer is good for 3
  months. Raw salad, herbs, yoghurt on top, crisp things and boiled pasta are never frozen: they are added fresh or rule the dish out.
- `split(count, keeps, day)`: the boxes eaten while the fridge is safe go into the fridge, the others into the freezer.
- `pot(dish, eaters, count)`: raw amounts, minutes and packs for the whole pot. `fill(pot, weighed)`: grams in each box.
- `cooling(dish)`: 60 minutes with rice, 90 without. The words say: several shallow boxes, lids on when cool.
- `next(batches, day)`: the box to eat now. Fridge before freezer, the oldest first.
- `state(box, day)`: good, last day, too old. A box that is too old is never offered. The card says "Throw this one away" and the tap
  records `away` without logging a meal.
- `prepDays(batches, day)`: the coming days these boxes cover. `fillPlan` leaves those meals empty, as it does for a habit meal, and the
  screens show the box there. A skipped day moves everything by itself.
- `runsLow(batches, day)`: 3 or fewer left and no more than half of the pot. It names the day to cook: the weekday of the last batch if the boxes last
  that long, otherwise the day before they run out.
- Heating: until it steams all through, 70 °C for 2 minutes, only once. From frozen is fine and takes about twice as long.

### The card on the Simple page

It appears with the first batch, not before, and goes when the last box is gone and nobody wants to cook again. It shows the photo, "4 left", one mark per box in
its place, and one button, "I ate one". Tapping a mark corrects it. At the end it asks "Cook again on Sunday?" with "Same again" and "Something new",
and the shopping list is ready. Settings has a switch, on by default.

**One reminder an evening at most**, at the time of the person's last reminder: move tomorrow's box into the fridge, or cook again. If both are
due, it is one message. A forgotten box is no problem, and the card says so: "Heat it from frozen."

The same step also stands on the Next card, in the widget, on the Watch and with Siri, through the planned meal.

### Which dishes

A dish gets `prep: true` after someone has read its foods and steps. The rough filter finds about 550 lunches and dinners. Every kitchen needs at least eight where
its cooking allows it. Breakfasts that keep are few, so about two for each kitchen are written new: baked oats, egg muffins, filled wraps, bean pots.

### Guide

Pages `meal_prep`, `fridge_or_freezer`, `boxes_left`, `cook_again`, in all languages, each with an example with numbers. Safety words are read
by a professional before strangers use them.

## The simple plate

For people who want chicken, rice and salad, in every kitchen, without looking for it.

- A switch under the kitchen's name: "Thai dishes | Simple plate". Protein (chicken breast, salmon, beef steak, tofu), side (rice, potatoes, sweet
  potato, couscous) and green (salad, peas, broccoli, roast vegetables) are chosen once and stay when the kitchen changes. Only the seasoning
  changes. "Only salt and pepper" is always there.
- It is never called a traditional dish. The words are "seasoned the Thai way".
- The slider sets the work, from ready-cooked chicken with pouch rice and washed salad to marinated and grilled.
- `simpleDish(id)` builds the dish. The id says everything: `simple:chicken:rice:salad:thai:1`. The plan stores that id like any other dish. An app
  that does not know it leaves the meal as it is.
- The amounts come from the same engine: the person's goal, their limits and their allergies. A seasoning that holds something they leave out falls
  back to salt, pepper and lemon, and says so.
- The first suggestion is what the person logs most.
- "Something plain" stands in "Recommend me". The search over all dishes finds "chicken rice" in every kitchen.
- Photos: chicken, rice and salad has one for each kitchen, every other mix has one without seasoning. Always one whole photo.
- Guide page `simple_plate`.
