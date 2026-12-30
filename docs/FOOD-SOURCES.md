# Where the values of the cookbook foods come from

The cookbook holds 902 foods in `shared/cookbook/foods.json`. Each one names its source in the field `source`, with the
number of the row in that table. All values are per 100 g. `carbs` never include fibre, and `salt` is sodium times 2.5.

`tests/cookbook-data.test.ts` fails when a food names no source, or one that is not in this list.

## Tables

The app must show the attribution lines of this list. Licences without a note come from
`tools/food_corpus/sources.json`, which also holds the links to them.

| Table | Foods | Licence | Attribution line |
| --- | ---: | --- | --- |
| Swiss Food Composition Database 7.1, FSVO | 286 | FSVO attribution terms | Swiss Food Composition Database, FSVO, version 7.1. |
| Canadian Nutrient File, Health Canada | 235 | Open Government Licence, Canada 2.0 | Canadian Nutrient File, Health Canada. |
| Standard Tables of Food Composition in Japan 2020, MEXT | 92 | Japan Government Standard Terms of Use 2.0 | Standard Tables of Food Composition in Japan, MEXT. |
| FoodData Central, USDA | 81 | CC0 1.0 | U.S. Department of Agriculture, Agricultural Research Service, FoodData Central, 2026. |
| Bundeslebensmittelschlüssel (BLS) 4.0, Max Rubner-Institut | 52 | Not confirmed, see below | Bundeslebensmittelschlüssel (BLS) 4.0, Max Rubner-Institut. |
| Norwegian Food Composition Table 2024 | 43 | NLOD 2.0 | Norwegian Food Composition Table 2024. The Norwegian Food Safety Authority. www.matvaretabellen.no |
| CoFID 2021, UK | 29 | OGL 3.0 | Contains public sector information licensed under the Open Government Licence v3.0. |
| Swedish Food Composition Database | 18 | Swedish Food Agency open-data terms | Swedish Food Composition Database, Swedish Food Agency. |
| Fineli, Release 20, Finland | 8 | CC BY 4.0 | Fineli, Finnish Institute for Health and Welfare, Release 20. |
| Frida 6.1, Denmark | 3 | CC BY 4.0 | Marija Langwagen, Jette Jakobsen and Anders Poulsen: The Danish Food Composition Database, version 6.1, May 2026, National Food Institute, Technical University of Denmark. |
| New Zealand Food Composition Database, Concise Tables, 14th edition | 2 | Concise Tables attribution terms | New Zealand Food Composition Database Concise Tables, 14th edition. |
| Australian Food Composition Database, Release 3 | 2 | CC BY 4.0 | Australian Food Composition Database, Food Standards Australia New Zealand, Release 3. |
| ÍSGEM 5.0, Matís, Iceland | 1 | Not confirmed, see below | ÍSGEM, the Icelandic Food Composition Database, Matís ohf. |
| TACO, 4th edition, Brazil | 1 | Reproduction allowed when the source is named | Tabela Brasileira de Composição de Alimentos (TACO), 4ª edição. NEPA, UNICAMP, 2011. |

Three foods are pure fat and one is salt. Their values follow from what they are. The other 45 are estimates.

CC BY asks us to say that values were changed. We round them, and we take fibre out of the carbohydrate where a table
counts it in. One sentence below the list in the app covers this.

### Not confirmed

- **BLS 4.0.** The database has been free of charge since December 2025, as [heise](https://heise.de/-11123877) reports.
  The first version of our data noted CC BY 4.0. The page with the terms, blsdb.de, refused to open, so nobody has
  checked that note. Read the terms there before the release. If they forbid the use, these 52 foods need another row:
  skyr, harzer, herring_tom, krabben, klosse, gouda_light, gouda, rote_gruetze, pumpernickel, tripe_cooked,
  lentil_sprouts, seafood_mix, ricotta, tortilla_chips, gruenkern_dry, tortellini_meat_dry, chickpea_flour, quince_raw,
  mackerel_smoked, ghee, ayran, flatbread_wheat, fig_fresh, saithe_raw, plaice_raw, venison_raw, krautsalat, brathering,
  cherries_jar, kasseler, goose_leg, mash, remoulade_light, quark_remoulade, semmelknoedel, red_cabbage_c,
  red_cabbage_jar, linseed_ground, chives, dickmilch, tilsiter, carp_raw, pikeperch_raw, turkey_leg_raw, vendace_raw,
  plum_butter, boletus_raw, boletus_dry, pumpkin_seed_oil, haddock_smoked, maultaschen, wine_vinegar.
- **ÍSGEM.** One food, hangikjot. Matís publishes the tables openly, but no licence text was found.
- **TACO.** One food, acai_pulp. The permission stands in copies of the book on university sites. The page of the
  publisher was not read.

## Sources we do not use

The FAO/INFOODS sets and Open Food Facts are on hold in `tools/food_corpus/sources.json`. The Indian Food Composition
Tables forbid electronic reuse. 115 foods rested on one of them:

- 72 now take a row of a national table.
- 43 are estimates and say so.

## Estimates

45 foods stand in no table that we may use. Their `source` starts with "Estimate". The website shows that text in the
details of the food.

- **From package labels, read on Open Food Facts (31).** Only a middle value of the labels stands in our file. Whether
  that is allowed under its licence, ODbL, needs the same look as the licences above. acorn_jelly, aubergine_jar, bakso,
  baozi_frozen, barberries, barbunya_tin, cha_lua, cig_kofte, duck_smoked, dumplings_frozen, dumplings_frozen_veg,
  ghormeh_tin, gim_seasoned, kajmak, kammerjunker, kashk, labneh, leipajuusto, lutenica, makhana, misua_label,
  mladi_sir, nam_prik_pao, nurungji_dry, pastirma, pindjur, sucuk, trahana_dry, tteok, ymerdrys, zacusca.
- **From labels in the branded foods of the USDA (8).** cassava_leaves_c, chilli_crisp, gochujang, jackfruit_young,
  pressed_tofu, preserved_lemon, ssamjang, tom_yum_paste.
- **Worked out from other rows (6).** attieke, branza_vaci, injera, kecap_manis, kenkey, soumbala. The field `source`
  says how.

Soumbala is the weakest value. It is worked out from natto, because no table that we may use holds fermented locust
beans.

Some foods take the row of a close relative, and `source` names it. Cheese pie from the bakery, for example, uses the
row of a baked cheese and spinach pastry. A few rows from a table hold an estimated salt value, which `source` names
too.

## Choices

- **Rice.** `rice_dry` and `rice_cooked` hold no added salt. A dish that salts its rice lists that salt as a line of its
  own, so nobody is charged for salt they did not add. `rice_pouch` is the plain pouch from the shop. Its salt is the
  middle of 12 labels, 0.13 g. They run from 0 to 0.43 g.
- **Bought ready to eat.** Roast chicken, cold roast beef, roast pork, roast veal, sliced turkey, tinned beans, cured
  meat, cheese and stock hold the salt they are sold with. Raw meat holds only its own.
- **Brânză de vaci** is the fresh cheese sold in Romania without salt, with 4 % fat.
- **Carbohydrates of the UK table.** It gives starch as the weight of sugar it turns into. We convert it: carbohydrate
  without sugar, divided by 1.1, plus sugar.

## Does the energy add up?

The test adds 4 kcal per gram of protein and carbohydrate, 9 for fat and 2 for fibre. For 877 foods the sum is within 10
kcal or 10 % of the value in the table. The other 25 have a reason:

| Reason | Foods |
| --- | --- |
| Alcohol brings energy too | wine_red, wine_white, beer, cider, sake, mirin, fondue_mix |
| So do acids | vinegar, rice_vinegar, wine_vinegar, lemon_juice, lime_juice |
| The table uses its own factors for this food | mung_cooked, black_beans_tin, pinto_tin, papad, moringa, pepper_black, nettle_blanched, yellowtail_raw |
| The table gives no fibre | lemongrass, methi_leaves |
| Rounded values on a label or in a recipe | roasted_pepper_jar, curry_paste_vegan, bean_paste |

## Packs

`pack` says how many grams a usual European pack holds, and how many days the food keeps once it is open and in the
fridge. 203 foods have one. The grams are ordinary shop sizes, set by judgement. Where bodies differ, the lower number
of days counts.

| Days | Foods |
| ---: | --- |
| 1 | Cooked rice, kefir, liver pâté |
| 3 | Tinned vegetables, pulses, fish and coconut milk, sliced ham and turkey, bought roast chicken, cream, hummus, pesto, cut lettuce, spinach, mushrooms, broccoli |
| 4 | Smoked fish, cut melon and pineapple |
| 5 | Tomatoes, fruit and vegetables in vinegar from tins and jars |
| 7 | Milk, yoghurt, quark, soft cheese, tofu, bacon, sausages, herbs, cabbage, celery, orange juice |
| 10 | Radish, daikon |
| 14 | Olives, cream cheese, salami |
| 21 | Hard cheese |

Sources:

- USDA Food Safety and Inspection Service, Cornell University and FMI: The FoodKeeper.
- Voedingscentrum, the Netherlands: factsheet "Bewaren van voedsel", May 2016.
- New Mexico State University: guide E-118, for vegetables and tins.
- Food Standards Agency, UK: [cooked rice within 24
  hours](https://www.food.gov.uk/safety-hygiene/home-food-fact-checker).

No pack was set for foods that are used by the spoon and keep for weeks, such as mustard, capers and tomato paste. The
plan would otherwise avoid them. Kale and sprouts have none because no source gave a number.

## Rows on the server

`node tools/cookbook/foods-sql.mjs` writes `supabase/migrations/20261230130000_cookbook_foods.sql` from `foods.json` and all files
in `shared/cookbook/names/`. Run it after every change to a value or a name. The test fails until you do.

Once that migration is live, a change needs a file with a new date. Change `target` in the script then. The rows update
in place, because their ids stay the same.
