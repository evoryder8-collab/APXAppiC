# Meal plan builder

One person says how simple cooking should be and what food they love. The app puts real dishes in front of
them, weighs every ingredient for their body and their goal, and logs all of them with one tap.

This is the reference for the iPhone app and the website. Both read the same files and must give the same grams.

## Rules that decide everything else

1. **Never ask what the app knows.** Goal, weight, target, meal times and training days come from the account.
2. **Nothing clever happens silently.** Every automatic act carries a `PlanReason`. One plain line on the spot
   says why, and a tap on it opens the matching guide page. A test fails when a reason has no page.
3. **Real dishes, real photographs.** No invented mixes. Every dish of the app has a photo, and so has every simple plate:
   a test fails when one is missing. Only a person's own recipe has none, and it shows none, never a drawing.
   The plate shows the first of these the person may eat: the main dinner of the place (`photo` is `<kitchen>-<stop>`), its
   second one (`<kitchen>-<stop>v`), any other dish with a photo (`photo` is the dish id in small letters), any dish.
4. **What the person set by hand stands.** The app moves the other foods, never that one.
5. **An unknown allergen counts as "contains".** So a food nobody knows, a scanned one for example, stays in a planned meal
   only while nothing is left out and the diet is everything. The same goes for a line of an own recipe that nobody found a food
   for. A food without a salt value cannot be in a plan.
6. **No blame.** No red number, no "you went over", no praise for eating less, no streak.
7. **The plan proposes, the log is the truth.** A plan never writes into `logged_meals` by itself.
8. **A tapped kitchen shows its own dishes only.** Somebody in Thai never gets Tandoori Chicken, whatever tool, diet or allergy
   stands in the way. See "The dish on the slider".
9. **Much to choose from, and one button that chooses.** A stop on the slider is never one dish. The others of that stop stand right
   under it, and one tap leads to all dishes of the cookbook.

## Files

| File | What |
|---|---|
| `shared/cookbook/foods.json` | food key to values per 100 g, unit, tags, caution, pack, source (type `CookbookFood`) |
| `shared/cookbook/dishes.json` | dishes with foods in grams for one portion and their allergens (`CookbookDish`) |
| `shared/cookbook/steps.json` | dish id to its cooking steps (`CookbookStep[]`). A dish's `needs` follows from them |
| `shared/cookbook/kitchens.json` | thirty kitchens and Pure, their region, light and what lies next to a dish |
| `shared/cookbook/actions.json` | cooking actions: id to the appliance they need, whether they cook food through, and which other appliance can do the same (`instead`) |
| `shared/cookbook/names/<lang>.json` | names of foods, dishes, kitchens, regions, actions, units, `how`, tips, `cautions`, and under `recipe` how people write a recipe |
| `shared/cookbook/recipe-lines.json` | lines of real recipes and the foods each may become, checked on both platforms |
| `shared/cookbook/cases.json` | inputs and expected results, written by the TypeScript engine, checked by Swift |
| `shared/guide/topics.json`, `shared/guide/<lang>.json` | the guide: order, chapter, reasons, then the words |
| `public/meal-photos/` | dinners (`<kitchen>-<stop>.avif`, and `<kitchen>-<stop>v.avif` for whoever cannot eat the first), the plate, the appliances (`tool-<appliance>.avif`) |
| `src/lib/cookbook/` | types and engine of the website |
| `ios/APEXNative/APEX/Core/Engine/MealPlan.swift`, `Cookbook.swift`, `Plan*.swift` | types and engine of the iPhone |

A rule both sides have carries the same name on both, and `tools/cookbook/cases.mjs` asks it in `CALLS`. A new rule gets a question there.

App languages: en, de, de-CH, es, it, ja, pt, ro, th. The website has en, ro, th. `de-CH` is `de` with "ss" for
"ß" and Swiss words where they differ. Portuguese is European.

## Tags of a food

Allergens: `gluten crustacean egg fish peanut soy milk nuts celery mustard sesame sulphite lupin mollusc`. What it is:
`meat beef pork fish veg fruit honey alcohol rennet`. For the limits: `red` (beef, pork, lamb, goat, veal), `processed`
(ham, sausage, salami, dried meat, sliced turkey), `whole` (whole grain), `oily` (oily fish), `sweet` (its sugar is added or free
sugar), `ultra` (highly processed). `veg` and `fruit` count towards the 400 g; potatoes, pulses and juice do not.

A shop food carries every allergen, and pork or beef, that about one product in ten of its kind holds; for peanut and nuts
fewer are enough. Where the safe kind is easy to buy, the name asks for that kind instead: vegetarian refried beans, wheat
tortilla and shortcrust pastry without lard, corn tortilla, only corn. Everyday bread counts as flour, water, yeast and salt.
Some loaves also hold milk, soy or sesame, so the guide page `allergies` names bread when it says to read the label. The same
page says that cheese in a vegetarian dish may be made with calf rennet; the tag `rennet` takes no dish away from anyone.

The name of a dish is true for everyone who gets it. A dish with roast chicken never says that the chicken is bought, because
some people get plain cooked breast in it, with the reason `plain_chicken`.

`caution` on a food is a warning that no answer filters out. Its sentence stands under `cautions` in the names files.
`broad_beans` (favism), `blood_thinners` (natto), `grapefruit` (also pomelo), `iodine` (kombu, wakame, hijiki and dashi, because
100 g of the stock hold more iodine than a day needs; a sheet of nori does not count), `vitamin_a` (liver and what is made of it)
and `choking` (whole nuts, popcorn, sticky rice cakes). `table.cautions(foods)` and `book.cautions(of:)` give those of the foods
that lie on the plate now, after every swap and with everything that lies next to it, each once and always in the same order. The
screens show them all. An English `note` never repeats one, because only English readers would see it.

`pack`: grams the shop sells and the days it keeps once open, only for foods bought in a pack that is often left half full:
tins, yoghurt, cheese, cream, coconut milk, fresh herbs, a cabbage. Not for rice, oil, spices.

## Pure

A thirty-first kitchen, `pure`, in a region of its own that stands first. "Whole food, nothing added." For people who want
nothing processed and no additives. It is called Pure and never "clean" or "healthy", because that calls the other food dirty.

A food is `pure` when it is one thing: fresh, frozen, dried, plainly cooked, pressed (olive oil) or cultured (plain yoghurt).
A tin or jar is pure only when nothing but the food, water, olive oil or salt is in it. Never pure: smoked, cured and sliced
meat or fish, bought roast chicken, stock cubes, ready sauces, bought bread, sweetened or light products, refined seed oils.
A dish is pure when all its foods are. The kitchen offers its own dishes and every dish of the other thirty that passes; there
olive oil takes the place of other oils. Herbs, spices and lemon carry the taste and are part of the dish, with their grams.
`docs/PURE-FOODS.md` says which borderline foods are in, which are out, and why.

Pure also leaves out what official advice for pregnancy leaves out: raw or smoked fish, raw egg, raw sprouts, soft cheese,
liver, swordfish and other large predatory fish. The app never says that Pure is for pregnant women or patients.
No text claims that additives cause cancer or that Pure prevents anything.

Grill: over medium heat, turned often, nothing black on the plate, marinated in lemon, garlic and herbs.

## Recommend me

One button under the plate, in every kitchen. It asks one question, "What do you feel like?", with at most five answers. Then it
shows one dish, already weighed, and "Another one".

Every dish has one `mood`. Lunch and dinner: `soup`, `fresh`, `grill`, `hearty`. Breakfast and snack: `sweet`, `savoury`. The first
answer is always "Surprise me". An answer without a dish that fits this person is not shown.

`recommend(plan, day, meal, mood?, seen, facts, book)`: the best fit for this meal at this stop and kitchen: open packs first, then what
was not eaten for the longest time. When nothing is left at this stop, the next simpler or harder one, and the app says so.

## Cooking steps

`[action, foods, minutes?, degrees?][]` for every dish, in cooking order, at most eight. An action is one of
`actions.json`; its words are translated once, so the steps work in every language. Shown as "Couscous, dry: cover
with boiling water, lid on, 5 min". A dish's `needs` follows from its actions. A step without foods means everything
so far.

`add_water` is the one action whose number is millilitres, not minutes: `["add_water", [], 600]` is "Pour in water,
600 ml" into the pot, `["add_water", ["flour"], 40]` is "Wheat flour: pour in water, 40 ml". It belongs to the grams of the
dish as it stands here, so it grows and shrinks with them, and it is left out of every sum of minutes. Water that is
poured away afterwards (pasta, potatoes, dumplings) has no such step, nor has `cook_rice`, which says how much itself.

`soak_overnight` and `marinate_overnight` have no minutes, and `wait` leaves the night out. A dish with one of them, or
with any step of five hours and more, carries `ahead: true`, so the evening before can say so.

`stepsFor(dish, planned, book)` (`tools.ts`, `PlanTools.swift`) gives the steps of one plate, and every page takes them from there.
The food that stands in `instead` is named, a step goes when all its foods are gone, and one without foods stays. Water is the recipe's
times the grams on the plate, without what lies next to it, over the grams of the recipe: rounded to 10 ml, never 0. For two plates out of
one pot it counts both. A food in the place of a dry one is only soaked when it is dry too, so nobody soaks a tin.
What is cooked already gets five minutes in the pot, unless something dry or raw cooks with it. Whether a meal needs the
evening before (`isOvernight`, `aheadOf`) follows from these steps, not from `ahead`.

Every raw animal food must be in a step that cooks it through. The few dishes eaten raw carry `raw: true`, and the
app says so. Foods that only need opening have no step of their own.

## The tools at home

Asked once, first thing in the setup (`answers.appliances`), and changed later under the plate. `inKitchen(dish, answers, book)` in
`tools.ts` and `PlanTools.swift` turns every dish into the way this kitchen cooks it:
- Another appliance does the work where `instead` names one: the step gets another action, minutes and degrees, and `madeWith`
  says which stands in for which. The minutes on a card, `work` and `wait`, are always those of this way.
- What no rule can know stands at the dish: `airFryer` for the oven dishes that fit into one basket, `stove` for a dish of the
  microwave that needs other minutes in a pot.
- A tool nothing stands in for lands in `missing`. Blenders have no stand-in. Meat, fish and egg are cooked through either way.

A list the person looks through (`table.listed`) shows what can be cooked first, then what lacks one tool, then two; inside a group the
order stays, and nothing is hidden. What the app chooses by itself (`table.offered`: the week, "Recommend me", cooking twice) never
lacks a tool. A dish the person picked stands. On the screen a dish with `missing` has a yellow triangle on its photo and "Needs an oven" in words, and
opens with "You said you have no oven". English says "Stove", the id is `hob`.

## Engine

The names are the same in both languages; Swift puts them into enums `PlanPlate`, `PlanEater`, `PlanWeek`, `PlanDay`,
`PlanShopping`, `PlanTools`. All functions are pure: they get the cookbook, the plan and facts as arguments and read no clock.

**Plate** (`plate.ts`)
- `totals(foods, book)`: kcal, protein, carbs, fat, salt, fibre, saturated, sugar.
- `verdict(totals, goal): Hit`.
- `servePlate(dish, goal, { way, sides, fixed, book }): { foods, sides, totals, hit }`. `tailored` moves each food by
  itself and may add two things next to the dish; `original` keeps the proportions. What lies next to a dish never pushes its
  own fish, meat, bread or rice below the recipe, and never its beans below what they have grown to.
- `sharePlate(dish, goals[], ...)`: one pot for several people, and who takes how much.
- `replaceFood(dish, food, other)`: "I don't have sardines". The other food may come from search or a scan.
- `changedDish(dish, planned, book)`: the recipe the way the person changed it. For someone else at the table weigh this one.
- `measure(food, grams)`: "2 eggs", "half a tin", so nobody needs a scale.

**Table** (`table.ts`): `setTable(plan, facts, book)` / `PlanTable(plan, facts, book)`, made anew for every change of the plan
- `serve(dish, goal, planned?)`: weighs a dish with the amounts the person usually takes, and with everything they changed on it.
- `putInstead(planned, food, other, goal, table)` and `takeOff(planned, food, goal, table)`: another food in a planned meal, or
  none in its place. Both weigh the meal again and set `mine`.
- `weighAgain(planned, goal, reason, table)`: the same meal for another goal or way. Without a reason it is "Fit the rest".
- `swappedAway(table, day, meal, now)`: what belongs into `plan.swaps` when the person saves a changed meal. The table is the one
  of the plan before the change.

**Goal** (`goal.ts`)
- `mealGoal(day, meal, enabled)`: the meal's share of the day in kcal, protein, carbs, fat. Same weights as
  `guideShare`. When dinner is switched off, the evening block takes dinner's weight.

**Eater** (`eater.ts`)
- `isForFew(dish, book)`: a dish with a food tagged `offal`. It is never the first idea of "Recommend me", costs a week something, and stays in every list.
- `mayEat(dish, answers, hidden, book)`: diet, allergens (food tags and the dish's `contains`), foods the person hid.
  Whoever leaves out peanut gets no lupin either, because many react to both.
- `standIns(serving, key, table)`: five foods for "I don't have this". A raw or dry one is offered only when the dish cooks it as long
  as most dishes of the book do (`heatOf`), and dry beans only where the recipe soaks beans overnight.
- `leftRaw(serving, table)`: what a person put in by hand although the steps leave it raw, named in one line above the steps. A raw
  protein always needs heat unless the dish is marked `raw`. A scanned food nobody knows counts where the dish only warms its protein.
- `dishFor(dish, answers, book)`: bought roast chicken becomes plain cooked breast for anyone who leaves out gluten, milk, soy,
  mustard or celery (`plain_chicken`), and Pure cooks in olive oil. Both stand in `instead` of the planned meal, so the steps
  name the food that is on the plate.
- `sidesFor(dish, answers, hidden, book)`: what may lie next to a dish, under the same rules.

**Week** (`week.ts`)
- `fillPlan(plan, from, days, facts, book)`: fills the days that are empty, keeps everything the person touched. The same
  seed and facts give the same plan.
- The stop decides how the week is cooked. Almost none: everything put together cold or warm. Quick: a quick dinner,
  the rest almost none. Normal: a normal dinner, five quick lunches. I like cooking: a big dinner, six quick or
  normal lunches, three quick breakfasts.
- Kitchens: the first one counts most. When it is thin at this stop, or the limits do not hold with the chosen kitchens alone
  (mostly the salt of the week, then protein or fibre), the second fills up, then the same region, then the rest. The dish
  says so (`second_kitchen`). Only a week that fills itself borrows like this. For the slider see "The dish on the slider".
- `answers.week === false`: the person wants no full week. `fillPlan` adds nothing, `startsAgain` is never true, and what they chose
  themselves and their boxes stay. Without the field there is a week, so every older plan keeps its own. Builds 483 to 486 do
  not know the field: on a phone with one of them the empty days are filled again. Nothing a person chose is lost by that.
- Cook once, eat twice (`cook_twice`): a dish that serves two or more may return as tomorrow's lunch, never later. The
  minutes count once. Yesterday's pot only counts while the person may still eat all of it: today's answers and hidden foods
  are asked again, for the dish and for every food on that plate.
- Training day (`training_day`): carbs in the meal before, protein in the meal after, nothing heavy right before.
- Open packs (`leftover`): see Shopping.
- Limits per day: kcal within 5 % of the target, protein reaches the aim, 25 g fibre, 400 g vegetables and fruit, salt
  at most 6 g, free sugar at most 10 % of kcal, 20 g protein in each main meal.
- Limits per week: salt 5 g a day on average, saturated fat 10 % of kcal, 350 g cooked red meat, one portion (100 g) of
  processed meat, no dish more than three times, no breakfast or snack more than four times.
- Aims, given up in this order when a week cannot hold them all: photo first, variety, whole grain, oily fish once,
  400 g to 600 g vegetables. Limits are given up only for the person's own wish, and then the plan says which one and
  what would help. Allergens and the lowest energy are never given up.

**Day** (`day.ts`)
- `bend(plan, day, eaten, facts, book)`: after a bigger or smaller meal, the meals still to come share what is left. Protein
  stays, starch gives way first, no meal under 60 % of its goal, the day never under the lowest energy.
- `learnHand(history, plan)`: the same food four times below or above the plan becomes the new amount.
- `learnSwaps(plan)`: a food swapped away twice stops coming.
- `habit(history, meal)`: the same foods in this meal five days running, and the plan leaves that meal alone. The meal is
  empty in the plan; the screens show the person's usual there, with the line of `your_habit`.
- `tonight(plan, day, meal, stop, ...)`: the nearest dish at another stop: one of the chosen kitchens, same main protein if possible.
- `alternatives(plan, day, meal, ...)`: dishes to swap to, the best fit first, and those that lack a tool at the end.

**The dish on the slider** (`serving.ts`, `PlateServing.swift`)
- `dishAt(stop, day, meal)`: the dish for a stop, from the chosen kitchens as long as they have any dish for this meal this person
  may eat. First this stop, then the nearest one, and there the dish that lacks the fewest tools, with its yellow sign. A lunch or
  dinner that takes five hours or more comes after the others. Another kitchen comes only when the chosen ones have nothing at all,
  and the page says so (`second_kitchen`). That happens in one place: a Japanese dinner for whoever leaves out gluten or soy.
- On a meal that is planned already the slider asks `tonight` first, so the protein of the plan stays where it can. `tonight` may
  borrow, so what it finds counts only if it is of a chosen kitchen or an own recipe. Otherwise `dishAt` decides.
- `allFor(meal)`: every dish of the chosen kitchens for that meal this person may eat, the simplest
  stop first. Inside a stop the same order holds: what the tools at home can cook, then what takes hours. The row under the slider is
  the part of it with the stop of the dish on the plate, the library is all of it.

**What a person changes.** The same on both platforms, whatever the screen looks like:
- Slider, kitchens, diet, leave-outs, one appliance less: `clearPlan`, then `fillPlan`. `fillPlan` alone only fills empty meals.
- One appliance more, or someone else at dinner: the week stays as it is.
- "Take it out" (`takenOut`): only without a full week, where nothing comes back for it. In a week a swap does that job.
- Only the way, tailored or original: the same dishes, weighed again. No new week. Chosen on one meal of the week, it is for this
  meal only, and the meal stays as one the person chose (`mine`).
- Another food in a dish ("I don't have sardines"): the meal remembers it in `instead`, old food to new food. From then on the
  new food is part of the dish. A bigger lunch, a new target or the other way weigh it like any other; the old one never returns.
- Grams set by hand and foods taken off stand in `hand`. A key in `hand` that is missing from `foods` was taken off.
- Only a food the person replaced or took off, or a dish they swapped, goes into `swaps`. What "Fit the rest" lets go does not.
- An own recipe that was changed: its planned meals are weighed again. Grams set by hand and foods in `instead` stay, unless
  their food left the recipe.
- An own recipe that was deleted: the plan puts another dish in its place, tonight too. That is no break.
- The shopping list knows what was really eaten, and everyone who eats along (`eatAlong`). That is whoever was answered under "Who
  else eats dinner?", in the setup or the settings. Somebody picked on a plate as "Someone else" carries `onPlate`: the app remembers
  them, and nobody buys for them every evening. "Someone eats with me" takes the mark away. A plan from before has none, so its
  person counts.
- A plan with a dish or a food this version does not know stays as it is: not weighed, not replaced, not thrown away. Such a dinner
  is never cooked twice, so the lunch after it is a meal of its own.
- The plan says that it goes on when it got days after its last one, not when a day in the middle was filled. Once something was
  eaten today, it does not name today's calories any more, because `bend` has weighed the rest of the day.
- A food from the server's search or a scan goes into the meal that is logged, and into own recipes, as the lowercase `id` of its row in
  `foods`. A planned dish keeps to the foods of the cookbook, and the page says so when it cannot take a change over. Every device
  asks for the rows the plan names. On the plate a food without a salt value may be logged, where its salt stays unknown, and the
  plan never counts it.

**Read a recipe** (`finder.ts`, `MealPlanFoodFinder.swift`)
- A line becomes a food only by whole words. One word in one and many (`endings`) is the same word, similar spelling is not, so
  paste is no pasta. `also` holds what else a food is called.
- When the line says more than the name of the food, or the name more than the line, the row says so (`isUnsure`) and shows the
  line. When what it says more is a food itself, nothing is found: cashew butter is no butter. Until someone taps "That's right",
  such a line is saved as `unknown` too, because "rice with furikake" is rice, and holds sesame.
- Water, headings and the method are left out. Everything else nobody knows is shown, and saved in the recipe as `unknown`, a
  list of lines as they were typed. The field is only there when there are any. Such a recipe stays off the table of whoever
  leaves something out or does not eat everything, and `lineInTheWay` names the line. A food found for it takes its place.
- Nothing is dropped unread. `namesIn` looks for a food in every heading, step, title and part of a line that is left out. One that
  no line of the list tells of is asked about at the end. "The chicken" is told by chicken breast, and salt and pepper are never
  asked about. For "cheese" or "nuts" the cookbook has no food, so `kinds` says what they hold. `fakes` only sound like a food.
- "Or" is a choice, so the line is unsure and offers the first food. A pack, a bunch and a handful are never the weight of one piece:
  they weigh the `pack` of the food, 30 g, or the usual amount, and the row says that it is a guess.
- `reopen` reads the saved lines again: each one stands at its food in the list, and nothing more is stored for that.
- `recipe-lines.json` is the measure: no line may become the wrong food, or go missing, without a sign. `pages` are whole recipes,
  with the foods that are sure and those a person has to look at. A line that was read wrong goes in there first. After a change to the German words run `node tools/cookbook/swiss-words.mjs`.

**Shopping** (`shopping.ts`)
- `shoppingList(plan, from, days, book)`: every food once, summed, in packs the shop sells, by aisle. A food with `buyAs` is bought
  as that one, gram for gram (a boiled egg is an egg). What lasts (oil, spices, sauces) is bought once: `cupboard` says what should
  still stand in the kitchen after a month of this plan, and the list only asks to look.
- The week search counts every food the first time a week needs it (1, what lasts 0.5, what stands in the kitchen 0, times 0.3, or 0.5 at "Almost none"), so
  the dishes of a week share their foods: about 40 things to buy for three meals a day instead of 50. The same dish twice costs more than that saves.
- `openPacks(plan, day, book)`: what is left of a pack that was opened, while it keeps. "Half a tin of chickpeas".

## Lowest energy and protein

They belong to the daily target itself, so the plan and the target never disagree: at least 1,200 kcal for women and
1,500 for everyone else, protein at most 35 % of the kcal, deficit at most 20 % and 600 kcal. Under a body mass index
of 18.5 there is no deficit. The screen says why when one of them was used.

## Storage

Until the server has answered once on this device, nobody knows whether there is a plan (`isKnown`). The setup opens only when
it is known that there is none. Offline on a new device the screen says that it could not look yet.

Table `meal_plans`: `id`, `user_id`, `revision`, `plan` (at most 256 KB), `created_at`, `updated_at`, `ended_at`. The
newest row that has not ended is the plan. Clients read their own rows; writing goes through
`save_meal_plan(p_id, p_revision, p_plan)`, which refuses an old revision and returns the current row. The client then
merges three ways (`mergePlan(base, mine, theirs, book)`): each day and meal by itself, and whatever anyone left out stays left
out. So an old phone that was offline can never bring an allergy back onto the plate.
Where both changed the same meal, a dish or grams a person chose come first, then a meal they took away, then the week their new
answers brought. What a device only weighed or filled by itself never takes any of these away. Between equals the later save counts. A recipe both edited keeps the name,
the foods and the unclear lines of both.

`batches` holds the boxes of meal prep (`docs/MEAL-PREP.md`). No screen fills it yet, but every app keeps it: filling, clearing and
other answers leave it alone, and a batch goes 30 days after its last box. A field an app does not know, at the top of the
plan, in a planned dish or in a box, comes back out when that app saves.

`feature_access_policy` gets `meal_plan`, open during the beta. When it is closed, an account without paid access sees
its first day.

Answers to the safety question (pregnant or breastfeeding, insulin, kidney disease, eating disorder, medical diet) are
**never saved**, sent or logged. Any "yes" means: no plan, logging stays open, kind words that point to a professional.

## Screens

1. **Door.** A card on the Simple page and on the Advanced nutrition page. "Your day is 2,150 kcal with 150 g protein.
   Let's make it easy to eat." Under it: "One meal, one pot for days or your whole week", then "Part of the paid plan. Free during the beta."
   Then the first question, **"What would you like to cook?"** One meal, "Cook once, eat for days", or "My whole week". The first two
   ask for which meal right there, with the next one chosen. Whoever wants one meal or one pot answers the questions below and
   is at the dishes, without a week and without the page "Your plan is ready". They are asked who else eats only for a dinner.
2. **Your kitchen.** Eight appliances with a photo, the five usual ones ticked, or those of the plan before. One button: "That's my kitchen".
3. **What you eat.** Diet and what to leave out.
4. **Safety.** "Does any of this apply to you?" None is one tap.
5. **Who else eats?** "Just me" is chosen.
6. **The plate.** Slider with four stops, kitchens, one plate that changes, "Recommend me". Two lines: the score with the minutes, which
   moves; "For you, goal tailored", which does not. Ingredients, more dishes, tips, own kitchen equipment.
7. **Ready.** The next meal first, then the cards: each meal with its numbers, where to find it, the whole week, swap
   anything, and what the plan does by itself.
8. **The week.** All days, swap, shopping list, guide. Without a full week the page is called "Your meals", holds what the person chose,
   and asks "What would you like to cook?" again. "My whole week" there leads over the plate. Back from a week: settings, "No full
   week?", "Only what I choose".

**All dishes.** The library: kitchens on top, then breakfast, lunch, dinner or a snack, then the day, then every dish in the four
groups of the slider. It opens from the week, from the link beside the row under the slider, and with a tap on the big photo of every
plate. Until a phone or browser saw that tap once, the plate glows twice when it opens and a bubble says "Tap for more choices". The
kitchens chosen in the library are only for looking. They stay in the plan only for whoever plans no week, because nobody asked them.

From then on the plan is a third basis of the usual meal: Next card, meal page, reminder, widget, Watch and Siri log it
with one tap. At the top of the Predefined List stands "From your plan". A habit formed after the plan began comes
before the plan: the same foods in place of the planned meal on three days of the last week. Days of a break do not count.
A tapped reminder opens the meal as the plan has it now, and "Log it" on the note logs the dish it names. Where the plan's
card is not shown, no place offers the plan, and while the plan is closed for an account they stop at today.

`meal_plans` is a live table: an open app reads the plan again when another device saved it. Website and iPhone leave such a
plan as it is until ten minutes after they last brought it up to today themselves, or until they learn something new, like a
logged meal. Otherwise two devices that know different things would answer each other without end. What a person does goes out
at once. The iPhone listens to the whole schema on one channel, as the website does, and hears whatever the server publishes. So
the migration can run before or after the build that listens. An app that is open while it runs hears the plan from the next
time it joins. Builds up to 484 ask for their tables by name, are refused as a whole and hear nothing.

Look: dark frosted glass, luminous gradient in the light of the chosen kitchen, thin crisp edges, never flat, never
jelly. No halo rings. The light behind the plate gets warmer the more is cooked. Each stop gives one small tap in the hand.

A photo is only ever seen whole, never a cut piece of one, not even in motion. When the dinner changes, the new photo comes in
over the old one through one soft edge, 40 % of the plate wide, in 450 ms. It travels the way the slider moved, and to the right for another
kitchen or "Another one". Both photos show the same plate in the same place, so the plate stands still. Reduce Motion: a fade of 260 ms.
The last dinner asked for wins, nothing queues. A person's own recipe has no photo and shows its foods in large words.

A warning stands under the foods wherever a dish can be cooked from: the plate, the ready screen, the open meal of the week and the
ingredients. It follows the foods on the plate now (`cautions` of the table), so a swap brings it or takes it away. No tap hides it.

## Guide

`topics.json`: `[{ "id", "chapter", "symbol", "reasons"?, "only"? }]` in the order of the guide; `only: "iphone"` hides a page on the
website. `<lang>.json`: `chapters`, and per topic `title`, `text` (what it does and why), `example` (an everyday case) and
`moments` (the one line on the spot, by reason; a training day has `.before` and `.after`). The fifteen "unfair advantage"
tips stand in `shared/cookbook/advantage/<lang>.json`. Placeholders in braces: `{kcal}`, `{protein}`, `{mealKcal}`, `{mealProtein}`, `{food}`, `{amount}`, `{day}`, `{dish}`,
`{kitchen}`, `{hours}`, `{minutes}`. Plain words, like a friend who cooks. No selling.

Reached from Settings, from the plan, and from every line that explains something.

Six chapters: your meal plan, it thinks along, in the kitchen, what it never does, every day, training.

## How the iPhone screens fit together

Two people build them at the same time, so this is fixed.

```swift
/// Features/MealPlan/PlateView.swift. Values in, callbacks out: it never touches the session, the network or the server.
struct PlateView: View {
    enum Purpose: Equatable {
        case setUp                             // last screen before the first plan, the button says "Make my week"
        case change                            // the answers of a running plan
        case single(day: String, meal: String) // one meal of the plan, "Tonight only"
    }
    let purpose: Purpose
    let plan: MealPlan                         // a draft (`MealPlan.draft`) or the running one
    let facts: PlanFacts
    let book: Cookbook
    let words: Cookbook.Words
    let today: String                          // the day of the account
    let save: (MealPlan) -> Void               // after every choice of the person, the plan with the choice in it
    let log: Log                               // "Add all 9 foods to dinner": the foods, the meal and the name of the dish that was open.
                                               // It answers whether that worked, and only then the page says "Added"
    let done: () -> Void
}
```

- `PlateView` builds the dinner of today, `IngredientSheet` and the dish picture `DishPhoto(dish:book:size:)`. The week uses `DishPhoto` and `IngredientSheet` too, so both stay in files of their own.
- `save` knows the plan it was made on, so with every new `plan` the plate takes the new `save` as well.
- The flow owns `MealPlanHome`, the one door every other screen opens: it shows the setup without a plan and the week with one. `save` ends in `session.changeMealPlan`, `log` in the way a planned meal is logged today.
- After `save` in `setUp` or `change` the flow fills the week (`PlanWeek.fillPlan`) away from the main actor.
