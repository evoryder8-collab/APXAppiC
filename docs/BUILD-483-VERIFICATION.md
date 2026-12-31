# FITR MAX 1.0.1 (483) verification

Base build 482, commit `ef83e530`. Build 483 is the meal plan builder: thirty kitchens and one for whole food, 3,006 dishes, one slider for how simple cooking should be, and every gram fitted to the person. The app and the website have the same rules and the same plan. Builds from 402 on keep working with the same data. The scoring rules are unchanged.

## What is new

| For the person | How it works |
|---|---|
| Five short questions, six taps | The tools in the kitchen, the diet, a safety question, who else eats, and then the plate. Nothing the app knows is asked again. |
| The plate | One slider with four stops and the kitchens. Each stop brings another dish, with a score made of the minutes and the friction. |
| Every gram | Each dish is weighed for this person's goal and this meal. "Original recipe" keeps the proportions. Any amount can be changed, and "Fit the rest" moves the others. |
| The week | A plan that keeps the limits for salt, sugar, fibre, protein and calories, uses up open tins, cooks once for two days where the food allows it, and bends when a meal was bigger or smaller. |
| "Recommend me", "I don't have this", own recipes | One button that chooses, one that replaces a food, and a page that reads a pasted recipe line by line. |
| The shopping list | Every food once, added up, in packs a shop sells. |
| Log it anywhere | The planned meal stands on the Next card, in the reminder, in the widget, on the Watch, with Siri and at the top of the Predefined List. |
| A guide | One page for everything the plan does by itself. A test fails when a page is missing. |
| A floor for the daily target | It never goes below 1,200 kcal for women and 1,500 kcal for everyone else, with a meal plan or without. |

## The server

Three migrations, additive only.

- `20261231101859_meal_plans.sql`: the table `meal_plans`, read by its owner only and written only through `save_meal_plan` and `end_meal_plan`.
- `20261231101912_search_leaves_out_kitchen_rows.sql`: the food search leaves the new rows out, so it finds what it found before.
- `20261231102000_cookbook_foods.sql`: the 968 foods of the cookbook as shared rows. It changes no row that is not its own.

The search goes first, so that nobody sees a food twice in between.

All three ran on the live server on 31 December 2026 at 11:18 to 11:20, in this order. The catalogue grew from 1,672 to 2,640 foods, 968 of them from the cookbook, each with its name in nine languages. The same 24 searches in several languages return exactly the same rows in the same order as before. None of the new rows is among the 250 newest foods that every app loads at its start. `meal_plans` can be read by the owner of a plan only, and nobody can write into it directly.

## Checks

| Check | Where | Result |
|---|---|---|
| Unit tests | iPhone 17 Pro, iOS 26.5 | all 2,109 pass on the final version |
| The same with the clock of New Zealand, Kiribati and Samoa | iPhone 17 Pro, iOS 26.5 | 6,323 of 6,324 pass. The one failure was a test that mixed the weekday of the phone with the weekday of the account. It is repaired and passes in Samoa and in Zurich |
| Widgets, running workout and the five orders as iOS carries them out | iPhone 17 Pro and iPhone SE, iOS 26.5 | 4 of 4 pass on both |
| All other screen tests | iPhone 17 Pro, 402 x 874, iOS 26.5 | 205 of 205 pass. One had failed in the big round, on an overloaded Mac, and passes when it runs alone |
| All other screen tests | iPhone SE, 375 x 667, iOS 26.5 | 205 of 205 pass. Six had failed in the big round: one because of a real fault that is repaired, one because the test tapped too early, four because the phone gave no answer on an overloaded Mac. All six pass when they run alone |
| Picture tours of the main screens in seven more languages, and in German and Romanian at the largest text size | iPhone 17 Pro, iOS 26.5 | all 9 tours pass. The pictures of the two largest-text tours were looked at on the final version: nothing new is cut off |
| Release build for real devices, all texts of the finished app | iPhone app, its widgets, Watch app and watch face | builds for arm64, 435 MB. 58,008 texts read in nine languages, none missing or wrong, and all 90 permission texts are there |
| All tests of `npm test`, with the browser tests, and the production build | GitHub's Linux machine | 1,833 of 1,833 pass, 126 of them in a browser. Types and build are clean |
| The meal plan's browser tests in Safari's engine | this Mac | 41 of 42 pass. The one failure is the test's own page reload, which this engine reports as a failed request |
| Weeks for 288 made-up people | the engine, this Mac | the limits hold in 98 %, calories are 1.3 % off the target, protein is at 101 %, salt at 4.6 g a day |
| The same questions asked to the iPhone's and the website's engine | both | the same answers |

Ten independent reviews read the work in parts: the rules and the plan's behaviour, the screens on both platforms, the planned meal outside its own pages, the structure, and at the end the repairs themselves. Every point was checked against the code. Each repair has a test that fails without it, where a test can show it.

## Found and repaired before the release

- A line of a pasted recipe could vanish together with the peanuts in it. Now every line stays, and a dish with a line nobody understands is not planned for someone who leaves something out.
- "1.000 g Mehl" was read as 1 g, and half a Japanese spoon as a whole one.
- In two browser tabs one tab could wipe out an allergy that was ticked in the other. An allergy ticked and left with the browser's Back was lost.
- Two quick taps could skip the allergy question.
- A dish chosen by hand was thrown away after a tool had been switched off, and a dinner chosen on the website was replaced when the iPhone weighed a meal by itself. What a person chose now always wins.
- The food log got the name of the planned dish when another dish was logged.
- Two devices that changed one recipe kept only the later change.
- Stand-ins were offered that the dish would have left raw, or beans that nobody told the person to soak.
- Someone who put raw chicken in the place of roast chicken, or a scanned pack that may be raw, only read "microwave, 2 minutes": now one line above the steps names the food they do not cook through.
- The preview of the founders' accounts drew itself again and again.
- The website wrote its warnings about raw food, liver and the like as plain text. They have the same warning sign as on the iPhone now.
- In Thai, on the narrowest phones, two names under the slider of the website could overlap.
- Whoever pressed "Log it" with the keyboard right after the website had drawn itself found the keyboard at the top of the page and not on "Undo".
- The hint about favourites came back every day on a small iPhone, because its new line to the guide pushed its middle behind the search field.
- With the food photos the website would have been larger than the 1 GB its host allows. Its 550 exercise pictures were 1.5 MB each and are shown at most 240 points high. They are now made smaller while the website is published. The originals stay as they are.

## What changes for people who already use the app

- A daily target under 1,200 kcal for women or 1,500 kcal for everyone else goes up to that number.
- There is a new door to the meal plan on the Simple page and in Nutrition. Without a plan everything else is as before.
- The app is larger, because it brings 1,302 photos of dishes.

## Not checked

- Nothing was tried on a real iPhone or Watch, and nobody has cooked with it yet.
- The dishes, the limits, the warnings and the words about allergies were not read by a dietitian or a doctor. The kitchens and languages were not read by natives. That has to happen before strangers get a plan.
- 45 foods have estimated values, and the terms of some food tables were not read by a lawyer. See `docs/FOOD-SOURCES.md`.
- iOS 17, 18 and 27. The simulators here have iOS 26.5, so only the compiler covers iOS 17.
- An open iPhone does not hear what another device changed until it is opened again. That is so in every build up to this one and gets its own repair.
