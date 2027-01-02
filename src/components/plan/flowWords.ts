import type { IntroLanguage } from '../../lib/introLanguage.ts'
import type { GaveWay, Help, Limit } from '../../lib/cookbook/limits.ts'
import type { Aisle } from '../../lib/cookbook/shopping.ts'
import type { Allergen, Diet, PlanMeal } from '../../lib/cookbook/types.ts'
import { romanianJoint } from '../../lib/translations.ts'

/** The words around the plate: the questions, the week, the shopping list and the person's own recipes. A language with a missing
 * one does not compile. The plate's own words stand in words.ts. */

export const SAFETY = ['pregnant', 'eating', 'insulin', 'kidney', 'doctor'] as const
type Safety = typeof SAFETY[number]
type OfADay = Exclude<Limit, 'no_dish' | 'variety' | 'same_dish' | 'salt_week' | 'processed_meat' | 'red_meat' | 'saturated' | 'kcal'>

export type FlowWords = {
  back: string; next: string; step: (now: number, all: number) => string; close: string; today: string; tomorrow: string; toMyDay: string
  meal: Record<PlanMeal, string>; join: string; and: string; saved: string; wait: string
  ask: { title: string; one: string; oneHint: string; week: string; weekHint: string; which: string; show: string }; meals: string; everyKitchen: string
  usualTools: string; toolsBefore: string; myKitchen: string; askedOnce: string
  eat: string; diets: Record<Diet, string>; leave: string; nothing: string; choose: string; hides: Record<Allergen, [name: string, where: string]>; label: string; everything: string
  safety: string; notSaved: string; groups: Record<Safety, [name: string, answer: string]>; none: string; notHere: string; notMe: string
  who: string; justMe: string; someone: string; someoneHint: string; adults: string
  make: string; making: string
  ready: string; days: (count: number) => string; start: Record<PlanMeal, string>; how: string; toWeek: string
  essentials: string; five: string; todaysMeals: string; mealsOf: (day: string) => string; nextTip: string; openPlan: string; slide: (now: number, all: number) => string; more: string
  week: string; plan: string; pause: (day: string) => string; goOn: string; wentOn: (day: string) => string; until: (day: string) => string
  soak: (foods: string) => string; marinate: (foods: string) => string; startTonight: (dish: string) => string
  list: string; listHint: string; listFrom: (day: string) => string; open: (pack: string) => string
  cooking: (time: string, kcal: string) => string; toCome: (time: string, kcal: string) => string; allDone: string; eaten: string
  swap: string; log: string; undo: string; pot: (day: string, meal: string) => string; half: (meal: string) => string; closed: string
  another: string; insteadOf: (dish: string) => string; noOther: string; off: string; forMe: string; looking: string; simpler: string
  settings: { cook: string; eat: string; who: string; recipes: string; recipesHint: string; guide: string; cards: string; away: string; bring: string; pause: string; pauseHint: string; three: string; week: string; noWeek: string; noWeekHint: string; onlyMine: string; end: string; endAsk: string; endText: string; keep: string; someone: string; leavesOut: string }
  shop: { reach: string; fresh: string; both: string; aisles: Record<Aisle, string>; home: (foods: string) => string; cupboard: (foods: string) => string; always: (foods: string) => string; left: (count: number) => string; done: string; share: string; copied: string; empty: string }
  recipe: {
    title: string; hint: string; add: string; one: string; name: string; people: (count: number) => string; fewer: string; morePeople: string; foods: string; foodsHint: string; foodCount: (count: number) => string
    find: string; paste: string; pasteHint: string; pasteLabel: string; read: string; unknown: (line: string) => string; nobodyKnows: (line: string) => string; findIt: string; skip: string; guess: (line: string) => string; unsure: (line: string) => string; right: string; grams: (food: string) => string; takeOut: (food: string) => string
    notAdded: string; noLabel: string; save: string; serve: string; served: (day: string, meal: string) => string; cannot: string; remove: string; removeAsk: string; removeText: string; /** Without a week. */ removeMine: string
  }
  limits: {
    noDish: (day: string, meal: string) => string; moreKcal: (day: string) => string; lessKcal: (day: string) => string
    week: Record<'variety' | 'same_dish' | 'salt_week' | 'processed_meat' | 'red_meat' | 'saturated', string>; day: Record<OfADay, (day: string) => string>; help: Record<Help, string>
  }
  follows: string
  young: string; newerApp: string; newerAppText: string; newerDish: string; newerDishText: string; newerFoods: string; broken: string; brokenText: string; notYet: string; notYetText: string
}

const en: FlowWords = {
  back: 'Back', next: 'Continue', step: (now, all) => `Step ${now} of ${all}`, close: 'Close', today: 'Today', tomorrow: 'Tomorrow', toMyDay: 'Back to my day',
  meal: { breakfast: 'Breakfast', lunch: 'Lunch', dinner: 'Dinner', snack: 'Snack', post_workout: 'After training' }, join: ', ', and: ' and ', saved: 'Logged', wait: 'One moment',
  ask: {
    title: 'What would you like to cook?', one: 'One meal', oneHint: 'Pick one dish and cook it once',
    week: 'My whole week', weekHint: 'Every meal planned, and it goes on by itself', which: 'Which meal?', show: 'Show me the dishes',
  },
  meals: 'Your meals', everyKitchen: 'Every kitchen, for breakfast, lunch, dinner or a snack',
  usualTools: 'The usual things are ticked. Tap to change.', toolsBefore: 'This is what you told us last time. Tap to change.', myKitchen: "That's my kitchen", askedOnce: 'Asked once. You can change it under the plate.',
  eat: 'What do you eat?', diets: { everything: 'Everything', no_pork: 'No pork', pescatarian: 'Fish, but no meat', vegetarian: 'Vegetarian', vegan: 'Vegan' },
  leave: 'Is there anything you leave out?', nothing: 'Nothing', choose: 'Let me choose',
  hides: {
    gluten: ['Gluten', 'Wheat, rye, barley and oats, also in couscous and soy sauce'], milk: ['Milk and lactose', 'From cow, goat or sheep, also in whey, ghee and lactose-free milk'],
    egg: ['Eggs', 'Also in pasta and mayonnaise'], nuts: ['Nuts', 'Almonds, hazelnuts, walnuts, cashews, also in pesto and marzipan'], peanut: ['Peanuts', 'Also in satay sauce'],
    fish: ['Fish', 'Also in fish sauce and Worcestershire sauce'], crustacean: ['Prawns and crab', 'Also in curry paste with shrimp'], mollusc: ['Mussels and squid', 'Also in oyster sauce'],
    soy: ['Soy', 'Tofu, also in soy sauce'], sesame: ['Sesame', 'Also in hummus and tahini'], celery: ['Celery', 'Also in stock'], mustard: ['Mustard', 'Also in dressings and curry powder'],
    sulphite: ['Sulphites', 'In dried fruit and wine'], lupin: ['Lupin', 'In some breads'],
  },
  label: 'We check the ingredients we know. Products change. If a food can make you seriously ill, read the label every time.', everything: 'I eat everything',
  safety: 'Does any of this apply to you?', notSaved: 'We ask once and do not save your answer.',
  groups: {
    pregnant: ['I am pregnant or breastfeeding', 'Your needs change month by month right now, so we do not build a meal plan for you. Your midwife, doctor or a dietitian can. Logging and recipes stay open.'],
    eating: ['I have, or had, an eating disorder', 'Thank you for telling us. We will not build a plan with numbers for you. If food feels hard at the moment, a doctor or an eating disorder service can help.'],
    insulin: ['I use insulin', 'A new way of eating can change how much insulin you need. Please plan this with your diabetes team first. Until then we keep to ideas and logging.'],
    kidney: ['I have kidney disease', 'The protein targets in this app are not made for kidney disease. Your kidney team or a dietitian can give you your own number.'],
    doctor: ['My doctor gave me a diet', "Your doctor's plan comes first. We do not build a second one next to it."],
  },
  none: 'None of these', notHere: 'This is not for an app to plan', notMe: 'That does not apply to me',
  who: 'Who else eats dinner?', justMe: 'Just me', someone: 'Someone eats with me', someoneHint: 'One dish, and each of you gets the right amount', adults: 'Only for adults. This stays in your plan and nowhere else.',
  make: 'Make my week', making: 'Making your week',
  ready: 'Your plan is ready', days: (count) => `${count === 1 ? 'One day' : `${count} days`}, and it goes on by itself.`,
  start: { breakfast: 'Start with breakfast', lunch: 'Start with lunch', dinner: 'Start with dinner', snack: 'Start with your snack', post_workout: 'Start with the meal after training' },
  how: 'Show me how it works', toWeek: 'Go to my week',
  essentials: 'Plan essentials', five: 'Five quick cards before you begin', todaysMeals: "Today's meals", mealsOf: (day) => `Your meals, ${day}`, nextTip: 'Next tip', openPlan: 'Open my plan', slide: (now, all) => `Slide ${now} of ${all}`,
  more: 'Read more any time in Settings, under How FITR MAX works.',
  week: 'Your week', plan: 'Your plan', pause: (day) => `Your plan takes a break. It goes on by itself: ${day}.`, goOn: 'Go on now',
  wentOn: (day) => `The plan went on by itself, until ${day}.`, until: (day) => `Planned until ${day}. The next days come by themselves.`,
  soak: (foods) => `For tomorrow, put this into water tonight: ${foods}.`, marinate: (foods) => `For tomorrow, marinate this tonight: ${foods}.`, startTonight: (dish) => `Start this tonight, it needs the night: ${dish}.`,
  list: 'Shopping list', listHint: 'Everything for the days you choose', listFrom: (day) => `The list from ${day}`, open: (pack) => `Still open: ${pack}`,
  cooking: (time, kcal) => `${time} of cooking, ${kcal}\u00a0kcal`, toCome: (time, kcal) => `Still to come: ${time} of cooking, ${kcal}\u00a0kcal`, allDone: 'All done for today.', eaten: 'Eaten',
  swap: 'Swap', log: 'Log it', undo: 'Undo', pot: (day, meal) => `One pot, two meals. The other half is for ${day}: ${meal}.`, half: (meal) => `${meal} is half your day. The rest is yours.`,
  closed: 'The other days are part of the paid plan.',
  another: 'Take another dish', insteadOf: (dish) => `In place of ${dish}`, noOther: 'No other dish fits everything you told us. A second kitchen or a hidden food would open more.', off: 'A little off your numbers', forMe: 'Choose for me', looking: 'Looking for dishes that fit',
  simpler: 'Simpler, or more to cook? Only for this meal',
  settings: {
    cook: 'How you cook', eat: 'What you eat', who: 'Who else eats dinner?', recipes: 'Your own recipes', recipesHint: 'Fitted to you like every other dish', guide: 'How the plan works', cards: 'The five quick cards',
    away: 'You swapped these away twice, so they stay away.', bring: 'Bring it back', pause: 'Take a break', pauseHint: 'Holidays, a wedding, a full fridge. The plan goes on by itself afterwards.', three: '3 days', week: '1 week',
    noWeek: 'No full week?', noWeekHint: 'Then the app stops filling your days. What you chose yourself and your boxes stay.', onlyMine: 'Only what I choose',
    end: 'End this plan', endAsk: 'End this plan?', endText: 'Your answers, the coming days and your own recipes go with it. What you logged stays.', keep: 'Keep it', someone: 'Someone eats with me', leavesOut: 'without',
  },
  shop: {
    reach: 'How far should it reach?', fresh: 'New list from today', both: 'Dinner is counted for both of you.',
    aisles: { produce: 'Fruit and vegetables', meat_fish: 'Meat and fish', dairy_eggs: 'Milk, cheese and eggs', bread: 'Bread', dry_tins: 'Dry goods and tins', sauces_spices: 'Oil, spices and sauces' },
    home: (foods) => `Enough at home: ${foods}`, cupboard: (foods) => `Should still be in your cupboard: ${foods}`, always: (foods) => `Not on this list, because you always eat it: ${foods}`, left: (count) => count === 1 ? 'One food still to get' : `${count} foods still to get`, done: 'Everything is in the basket.', share: 'Share the list', copied: 'Copied. Paste it wherever you like.', empty: 'Nothing to buy for these days.',
  },
  recipe: {
    title: 'Your own recipes', hint: 'The plan fits the amounts to you and offers them when you swap.', add: 'Add a recipe', one: 'Your recipe', name: 'What is it called?', people: (count) => count === 1 ? 'For one person' : `For ${count} people`, fewer: 'One person less', morePeople: 'One person more',
    foods: 'What goes in', foodsHint: 'The amounts for the whole recipe, weighed raw.', foodCount: (count) => count === 1 ? 'one food' : `${count} foods`, find: 'Add a food', paste: 'Paste a recipe', pasteHint: 'One food on each line, like "200 g rice". It is read on this device.', pasteLabel: 'Recipe', read: 'Read it',
    unknown: (line) => `Not found: ${line}`, nobodyKnows: (line) => `We do not know what is in “${line}”. Find the food, or leave the line out if it is fine for you.`, findIt: 'Find the food', skip: 'Leave it out',
    guess: (line) => `We guessed the amount for "${line}". Change it if you know better.`, right: "That's right", unsure: (line) => `You wrote “${line}”. Check the food and the amount.`, grams: (food) => `Grams of ${food}`, takeOut: (food) => `Take out ${food}`,
    notAdded: 'This food could not be added. Check your connection and try again.', noLabel: 'This label is not complete, so the plan cannot weigh it.', save: 'Save', serve: 'Put it on the table', served: (day, meal) => `On the table: ${day}, ${meal}.`,
    cannot: 'This does not fit into the plan now. It holds something you leave out, a food nobody has checked for allergens, or no meal of its kind is left this week.', remove: 'Delete', removeAsk: 'Delete this recipe?', removeText: 'Another dish takes its place in your week.', removeMine: 'It leaves your meals too.',
  },
  limits: {
    noDish: (day, meal) => `${day}, ${meal}: no dish fits everything you told us.`, moreKcal: (day) => `${day}: a little more than your calories.`, lessKcal: (day) => `${day}: a little under your calories.`,
    week: { variety: 'This kitchen has few dishes this simple, so one comes back.', same_dish: 'One dish comes more often than we would like.', salt_week: 'This week has a little more salt than we aim for.', processed_meat: 'This week has more ham and sausage than we aim for.', red_meat: 'This week has more red meat than we aim for.', saturated: 'This week has more saturated fat than we aim for.' },
    day: { lowest: (day) => `${day}: less energy than you need. Eat something more that day.`, protein: (day) => `${day}: a little short on protein.`, meal_protein: (day) => `${day}: one meal has little protein.`, fibre: (day) => `${day}: less fibre than we aim for.`, greens: (day) => `${day}: fewer vegetables than we aim for.`, salt_day: (day) => `${day}: more salt than we aim for.`, free_sugar: (day) => `${day}: more sugar than we aim for.` },
    help: { goal_tailored: 'Amounts fitted to your goal would help.', another_meal: 'One more meal in your day would help.', protein_powder: 'A scoop of protein powder would help.', another_kitchen: 'A second kitchen would help.', cook_more: 'One step more cooking would help.', more_appliances: 'One more thing to cook with would help.', unhide: 'Showing a hidden food again would help.' },
  },
  follows: 'What you change here changes your week too.',
  young: 'You are still growing, so we do not set food targets. Eat regular meals, and talk to a parent or your doctor if you have questions about food.',
  newerApp: 'This plan needs a newer app', newerAppText: 'It was changed with a newer version of FITR MAX. Reload this page and it is here again. Nothing is lost.',
  newerDish: 'A dish from a newer app', newerDishText: 'This page does not know everything in here yet. The dish stays as it is.',
  newerFoods: 'This page does not know every food of these days yet, so the list may miss one.',
  broken: 'This plan cannot be opened', brokenText: 'A part of it is missing. End it and make a new one. What you logged stays.',
  notYet: 'We could not look yet', notYetText: 'You may already have a plan from another device. With a connection it opens here by itself.',
}

/** Romanian puts "de" between a number from 20 on and its noun. */
export const roCount = (count: number, one: string, many: string): string => count === 1 ? one : `${count}${romanianJoint(count)} ${many}`

const ro: FlowWords = {
  back: 'Înapoi', next: 'Continuă', step: (now, all) => `Pasul ${now} din ${all}`, close: 'Închide', today: 'Azi', tomorrow: 'Mâine', toMyDay: 'Înapoi la ziua mea',
  meal: { breakfast: 'Mic dejun', lunch: 'Prânz', dinner: 'Cină', snack: 'Gustare', post_workout: 'După antrenament' }, join: ', ', and: ' și ', saved: 'Notat', wait: 'O clipă',
  ask: {
    title: 'Ce ai vrea să gătești?', one: 'O singură masă', oneHint: 'Alegi un fel și îl gătești o dată',
    week: 'Toată săptămâna mea', weekHint: 'Fiecare masă e planificată și merge mai departe singură', which: 'Care masă?', show: 'Arată-mi felurile',
  },
  meals: 'Mesele tale', everyKitchen: 'Fiecare bucătărie, pentru mic dejun, prânz, cină sau gustare',
  usualTools: 'Cele obișnuite sunt bifate. Atinge ca să schimbi.', toolsBefore: 'Asta ne-ai spus data trecută. Atinge ca să schimbi.', myKitchen: 'Asta e bucătăria mea', askedOnce: 'Te întrebăm o dată. Poți schimba sub farfurie.',
  eat: 'Ce mănânci?', diets: { everything: 'Orice', no_pork: 'Fără porc', pescatarian: 'Pește, dar fără carne', vegetarian: 'Vegetarian', vegan: 'Vegan' },
  leave: 'Lași ceva deoparte?', nothing: 'Nimic', choose: 'Vreau să aleg',
  hides: {
    gluten: ['Gluten', 'Grâu, secară, orz și ovăz, și în cuscus și sos de soia'], milk: ['Lapte și lactoză', 'De vacă, capră sau oaie, și în zer, ghee și lapte fără lactoză'],
    egg: ['Ouă', 'Și în paste și maioneză'], nuts: ['Nuci', 'Migdale, alune de pădure, nuci, caju, și în pesto și marțipan'], peanut: ['Arahide', 'Și în sosul satay'],
    fish: ['Pește', 'Și în sosul de pește și sosul Worcestershire'], crustacean: ['Creveți și crab', 'Și în pasta de curry cu creveți'], mollusc: ['Midii și calmar', 'Și în sosul de stridii'],
    soy: ['Soia', 'Tofu, și în sosul de soia'], sesame: ['Susan', 'Și în humus și tahini'], celery: ['Țelină', 'Și în supa concentrată'], mustard: ['Muștar', 'Și în dressinguri și praful de curry'],
    sulphite: ['Sulfiți', 'În fructe uscate și vin'], lupin: ['Lupin', 'În unele feluri de pâine'],
  },
  label: 'Verificăm ingredientele pe care le știm. Produsele se schimbă. Dacă un aliment te poate îmbolnăvi grav, citește eticheta de fiecare dată.', everything: 'Mănânc orice',
  safety: 'Ți se potrivește ceva de aici?', notSaved: 'Întrebăm o dată și nu salvăm răspunsul.',
  groups: {
    pregnant: ['Sunt însărcinată sau alăptez', 'Nevoile tale se schimbă acum de la o lună la alta, așa că nu îți facem un plan de mese. Moașa, medicul sau un dietetician pot. Jurnalul și rețetele rămân deschise.'],
    eating: ['Am sau am avut o tulburare de alimentație', 'Îți mulțumim că ne-ai spus. Nu îți facem un plan cu cifre. Dacă îți e greu acum cu mâncarea, te poate ajuta un medic sau un serviciu pentru tulburări de alimentație.'],
    insulin: ['Folosesc insulină', 'Un alt fel de a mânca poate schimba cantitatea de insulină de care ai nevoie. Stabilește mai întâi planul cu echipa ta de diabet. Până atunci rămânem la idei și la jurnal.'],
    kidney: ['Am o boală de rinichi', 'Obiectivele de proteine din aplicație nu sunt făcute pentru boli de rinichi. Medicul tău nefrolog sau un dietetician îți poate da cifra ta.'],
    doctor: ['Medicul mi-a dat o dietă', 'Planul medicului tău are prioritate. Nu facem altul pe lângă el.'],
  },
  none: 'Nimic din acestea', notHere: 'Asta nu e treaba unei aplicații', notMe: 'Nu mi se potrivește',
  who: 'Cine mai mănâncă la cină?', justMe: 'Doar eu', someone: 'Mai mănâncă cineva cu mine', someoneHint: 'O singură mâncare, iar fiecare primește cantitatea potrivită', adults: 'Doar pentru adulți. Rămâne în planul tău și nicăieri altundeva.',
  make: 'Fă-mi săptămâna', making: 'Îți facem săptămâna',
  ready: 'Planul tău e gata', days: (count) => `${roCount(count, 'O zi', 'zile')}, apoi merge singur mai departe.`,
  start: { breakfast: 'Începe cu micul dejun', lunch: 'Începe cu prânzul', dinner: 'Începe cu cina', snack: 'Începe cu gustarea', post_workout: 'Începe cu masa de după antrenament' },
  how: 'Arată-mi cum merge', toWeek: 'La săptămâna mea',
  essentials: 'Pe scurt despre plan', five: 'Cinci cartonașe scurte înainte să începi', todaysMeals: 'Mesele de azi', mealsOf: (day) => `Mesele tale, ${day}`, nextTip: 'Mai departe', openPlan: 'Deschide planul', slide: (now, all) => `Cartonașul ${now} din ${all}`,
  more: 'Găsești totul oricând în Setări, la Cum funcționează FITR MAX.',
  week: 'Săptămâna ta', plan: 'Planul tău', pause: (day) => `Planul tău ia o pauză. Continuă singur: ${day}.`, goOn: 'Continuă acum',
  wentOn: (day) => `Planul a mers singur mai departe, până ${day}.`, until: (day) => `Planificat până ${day}. Zilele următoare vin singure.`,
  soak: (foods) => `Pentru mâine, pune diseară la înmuiat: ${foods}.`, marinate: (foods) => `Pentru mâine, pune diseară la marinat: ${foods}.`, startTonight: (dish) => `Începe diseară, are nevoie de o noapte: ${dish}.`,
  list: 'Listă de cumpărături', listHint: 'Tot ce trebuie pentru zilele pe care le alegi', listFrom: (day) => `Lista de ${day}`, open: (pack) => `Mai ai deschis: ${pack}`,
  cooking: (time, kcal) => `${time} de gătit, ${kcal}\u00a0kcal`, toCome: (time, kcal) => `Mai urmează: ${time} de gătit, ${kcal}\u00a0kcal`, allDone: 'Gata pentru azi.', eaten: 'Mâncat',
  swap: 'Schimbă', log: 'Notează', undo: 'Anulează', pot: (day, meal) => `O oală, două mese. Cealaltă jumătate e pentru ${day}: ${meal}.`, half: (meal) => `${meal} e jumătate din ziua ta. Restul e al tău.`,
  closed: 'Celelalte zile fac parte din planul plătit.',
  another: 'Ia altă mâncare', insteadOf: (dish) => `În loc de: ${dish}`, noOther: 'Nicio altă mâncare nu se potrivește cu tot ce ne-ai spus. O a doua bucătărie sau un aliment ascuns ar deschide mai multe.', off: 'Puțin pe lângă cifrele tale', forMe: 'Alege tu pentru mine', looking: 'Căutăm mâncăruri potrivite',
  simpler: 'Mai simplu sau mai mult de gătit? Doar pentru masa asta',
  settings: {
    cook: 'Cum gătești', eat: 'Ce mănânci', who: 'Cine mai mănâncă la cină?', recipes: 'Rețetele tale', recipesHint: 'Potrivite pentru tine ca orice altă mâncare', guide: 'Cum funcționează planul', cards: 'Cele cinci cartonașe',
    away: 'Le-ai schimbat de două ori, așa că nu mai apar.', bring: 'Adu înapoi', pause: 'Ia o pauză', pauseHint: 'Vacanță, o nuntă, frigiderul plin. După aceea planul merge singur mai departe.', three: '3 zile', week: 'O săptămână',
    noWeek: 'Fără toată săptămâna?', noWeekHint: 'Atunci aplicația nu îți mai umple zilele. Ce ai ales tu și cutiile tale rămân.', onlyMine: 'Doar ce aleg eu',
    end: 'Încheie planul', endAsk: 'Închei planul?', endText: 'Răspunsurile tale, zilele care vin și rețetele tale dispar odată cu el. Ce ai notat rămâne.', keep: 'Îl păstrez', someone: 'Mai mănâncă cineva cu mine', leavesOut: 'fără',
  },
  shop: {
    reach: 'Până când să ajungă?', fresh: 'Listă nouă de azi', both: 'Cina e socotită pentru amândoi.',
    aisles: { produce: 'Fructe și legume', meat_fish: 'Carne și pește', dairy_eggs: 'Lapte, brânză și ouă', bread: 'Pâine', dry_tins: 'Alimente uscate și conserve', sauces_spices: 'Ulei, condimente și sosuri' },
    home: (foods) => `Ai destul acasă: ${foods}`, cupboard: (foods) => `Ar trebui să mai fie în dulap: ${foods}`, always: (foods) => `Nu e pe această listă, pentru că mănânci mereu asta: ${foods}`, left: (count) => count === 1 ? 'Mai ai de luat un aliment' : `Mai ai de luat ${roCount(count, '', 'alimente')}`, done: 'Totul e în coș.', share: 'Trimite lista', copied: 'Copiat. Lipește lista unde vrei.', empty: 'Nimic de cumpărat pentru zilele acestea.',
  },
  recipe: {
    title: 'Rețetele tale', hint: 'Planul potrivește cantitățile pentru tine și le propune când schimbi o masă.', add: 'Adaugă o rețetă', one: 'Rețeta ta', name: 'Cum se numește?', people: (count) => count === 1 ? 'Pentru o persoană' : `Pentru ${roCount(count, '', 'persoane')}`, fewer: 'O persoană mai puțin', morePeople: 'O persoană în plus',
    foods: 'Ce intră în ea', foodsHint: 'Cantitățile pentru toată rețeta, cântărite crude.', foodCount: (count) => roCount(count, 'un aliment', 'alimente'), find: 'Adaugă un aliment', paste: 'Lipește o rețetă', pasteHint: 'Câte un aliment pe rând, de exemplu „200 g orez”. E citită pe acest dispozitiv.', pasteLabel: 'Rețetă', read: 'Citește',
    unknown: (line) => `Negăsit: ${line}`, nobodyKnows: (line) => `Nu știm ce conține „${line}”. Caută alimentul sau scoate rândul, dacă pentru tine e în regulă.`, findIt: 'Caută alimentul', skip: 'Fără el',
    guess: (line) => `Am ghicit cantitatea pentru „${line}”. Schimb-o dacă știi mai bine.`, right: 'Așa e', unsure: (line) => `Ai scris „${line}”. Verifică alimentul și cantitatea.`, grams: (food) => `Grame de ${food}`, takeOut: (food) => `Scoate ${food}`,
    notAdded: 'Alimentul nu a putut fi adăugat. Verifică conexiunea și încearcă din nou.', noLabel: 'Eticheta nu este completă, așa că planul nu îl poate cântări.', save: 'Salvează', serve: 'Pune-o pe masă', served: (day, meal) => `Pe masă: ${day}, ${meal}.`,
    cannot: 'Nu se potrivește acum în plan. Conține ceva ce lași deoparte, un aliment neverificat pentru alergeni, sau săptămâna asta nu mai e o masă de felul ei.', remove: 'Șterge', removeAsk: 'Ștergi rețeta?', removeText: 'Altă mâncare îi ia locul în săptămâna ta.', removeMine: 'Dispare și din mesele tale.',
  },
  limits: {
    noDish: (day, meal) => `${day}, ${meal}: nicio mâncare nu se potrivește cu tot ce ne-ai spus.`, moreKcal: (day) => `${day}: puțin peste caloriile tale.`, lessKcal: (day) => `${day}: puțin sub caloriile tale.`,
    week: { variety: 'Bucătăria asta are puține mâncăruri atât de simple, așa că una revine.', same_dish: 'O mâncare apare mai des decât ne-am dori.', salt_week: 'Săptămâna asta are puțin mai multă sare decât ne propunem.', processed_meat: 'Săptămâna asta are mai multă șuncă și cârnați decât ne propunem.', red_meat: 'Săptămâna asta are mai multă carne roșie decât ne propunem.', saturated: 'Săptămâna asta are mai multe grăsimi saturate decât ne propunem.' },
    day: { lowest: (day) => `${day}: mai puțină energie decât ai nevoie. Mănâncă ceva în plus în ziua aceea.`, protein: (day) => `${day}: puține proteine.`, meal_protein: (day) => `${day}: o masă are puține proteine.`, fibre: (day) => `${day}: mai puține fibre decât ne propunem.`, greens: (day) => `${day}: mai puține legume decât ne propunem.`, salt_day: (day) => `${day}: mai multă sare decât ne propunem.`, free_sugar: (day) => `${day}: mai mult zahăr decât ne propunem.` },
    help: { goal_tailored: 'Ar ajuta cantitățile potrivite pe obiectiv.', another_meal: 'Ar ajuta încă o masă pe zi.', protein_powder: 'Ar ajuta o măsură de pudră proteică.', another_kitchen: 'Ar ajuta o a doua bucătărie.', cook_more: 'Ar ajuta o treaptă în plus la gătit.', more_appliances: 'Ar ajuta încă un aparat în bucătărie.', unhide: 'Ar ajuta să arăți din nou un aliment ascuns.' },
  },
  follows: 'Ce schimbi aici îți schimbă și săptămâna.',
  young: 'Încă mai crești, așa că nu îți punem ținte la mâncare. Mănâncă regulat și vorbește cu un părinte sau cu medicul tău dacă ai întrebări despre mâncare.',
  newerApp: 'Planul are nevoie de o aplicație mai nouă', newerAppText: 'A fost schimbat cu o versiune mai nouă a FITR MAX. Reîncarcă pagina și îl ai din nou. Nu s-a pierdut nimic.',
  newerDish: 'Un fel dintr-o aplicație mai nouă', newerDishText: 'Pagina aceasta nu cunoaște încă tot ce e aici. Felul rămâne așa cum e.',
  newerFoods: 'Pagina aceasta nu cunoaște încă toate alimentele din aceste zile, așa că din listă poate lipsi ceva.',
  broken: 'Planul acesta nu se poate deschide', brokenText: 'Îi lipsește o parte. Încheie-l și fă unul nou. Ce ai notat rămâne.',
  notYet: 'Încă nu am putut verifica', notYetText: 'Poate ai deja un plan de pe alt dispozitiv. Cu o conexiune, se deschide aici singur.',
}

const th: FlowWords = {
  back: 'ย้อนกลับ', next: 'ต่อไป', step: (now, all) => `ขั้นที่ ${now} จาก ${all}`, close: 'ปิด', today: 'วันนี้', tomorrow: 'พรุ่งนี้', toMyDay: 'กลับไปที่วันของฉัน',
  meal: { breakfast: 'มื้อเช้า', lunch: 'มื้อกลางวัน', dinner: 'มื้อเย็น', snack: 'ของว่าง', post_workout: 'มื้อหลังฝึก' }, join: ', ', and: ' และ', saved: 'บันทึกแล้ว', wait: 'สักครู่',
  ask: {
    title: 'อยากทำอะไรกิน?', one: 'มื้อเดียว', oneHint: 'เลือกหนึ่งเมนูแล้วทำครั้งเดียว',
    week: 'ทั้งสัปดาห์ของฉัน', weekHint: 'วางแผนทุกมื้อ และต่อเนื่องไปเองโดยอัตโนมัติ', which: 'มื้อไหน?', show: 'ดูเมนูอาหาร',
  },
  meals: 'มื้ออาหารของคุณ', everyKitchen: 'ทุกครัว ทั้งมื้อเช้า กลางวัน เย็น และของว่าง',
  usualTools: 'เลือกของที่มักมีกันไว้ให้แล้ว แตะเพื่อเปลี่ยน', toolsBefore: 'นี่คือสิ่งที่คุณบอกเราครั้งก่อน แตะเพื่อเปลี่ยน', myKitchen: 'นี่คือครัวของฉัน', askedOnce: 'ถามครั้งเดียว เปลี่ยนได้ที่ใต้จาน',
  eat: 'คุณกินอะไรบ้าง', diets: { everything: 'กินได้ทุกอย่าง', no_pork: 'ไม่กินหมู', pescatarian: 'กินปลา ไม่กินเนื้อ', vegetarian: 'มังสวิรัติ', vegan: 'วีแกน' },
  leave: 'มีอะไรที่คุณไม่กินไหม', nothing: 'ไม่มี', choose: 'ขอเลือกเอง',
  hides: {
    gluten: ['กลูเตน', 'ข้าวสาลี ไรย์ บาร์เลย์ โอ๊ต มีในคูสคูสและซีอิ๊วด้วย'], milk: ['นมและแลคโตส', 'นมวัว แพะ แกะ มีในเวย์ กี และนมปราศจากแลคโตสด้วย'],
    egg: ['ไข่', 'มีในพาสต้าและมายองเนสด้วย'], nuts: ['ถั่วเปลือกแข็ง', 'อัลมอนด์ เฮเซลนัท วอลนัท เม็ดมะม่วงหิมพานต์ มีในเพสโต้และมาร์ซิแพนด้วย'], peanut: ['ถั่วลิสง', 'มีในน้ำจิ้มสะเต๊ะด้วย'],
    fish: ['ปลา', 'มีในน้ำปลาและซอสวูสเตอร์ด้วย'], crustacean: ['กุ้งและปู', 'มีในพริกแกงที่ใส่กะปิด้วย'], mollusc: ['หอยและปลาหมึก', 'มีในซอสหอยนางรมด้วย'],
    soy: ['ถั่วเหลือง', 'เต้าหู้ มีในซีอิ๊วด้วย'], sesame: ['งา', 'มีในฮัมมูสและทาฮินีด้วย'], celery: ['เซเลอรี', 'มีในน้ำสต๊อกด้วย'], mustard: ['มัสตาร์ด', 'มีในน้ำสลัดและผงกะหรี่ด้วย'],
    sulphite: ['ซัลไฟต์', 'ในผลไม้แห้งและไวน์'], lupin: ['ลูพิน', 'ในขนมปังบางชนิด'],
  },
  label: 'เราตรวจส่วนผสมที่เรารู้จัก แต่สินค้าเปลี่ยนได้ ถ้าอาหารชนิดไหนทำให้คุณป่วยหนักได้ ให้อ่านฉลากทุกครั้ง', everything: 'ฉันกินได้ทุกอย่าง',
  safety: 'มีข้อไหนตรงกับคุณไหม', notSaved: 'เราถามครั้งเดียวและไม่บันทึกคำตอบ',
  groups: {
    pregnant: ['ฉันตั้งครรภ์หรือให้นมลูก', 'ช่วงนี้ร่างกายคุณต้องการไม่เท่ากันในแต่ละเดือน เราจึงไม่สร้างแผนอาหารให้ พยาบาลผดุงครรภ์ แพทย์ หรือนักกำหนดอาหารช่วยได้ การบันทึกและสูตรอาหารยังเปิดใช้ได้'],
    eating: ['ฉันมีหรือเคยมีความผิดปกติในการกิน', 'ขอบคุณที่บอกเรา เราจะไม่สร้างแผนที่มีตัวเลขให้คุณ ถ้าช่วงนี้เรื่องกินเป็นเรื่องยาก แพทย์หรือหน่วยงานด้านความผิดปกติในการกินช่วยได้'],
    insulin: ['ฉันใช้อินซูลิน', 'การกินแบบใหม่อาจเปลี่ยนปริมาณอินซูลินที่คุณต้องใช้ วางแผนกับทีมเบาหวานของคุณก่อน ระหว่างนี้ใช้ไอเดียและการบันทึกไปก่อน'],
    kidney: ['ฉันเป็นโรคไต', 'เป้าโปรตีนในแอปนี้ไม่ได้ทำมาสำหรับโรคไต ทีมแพทย์โรคไตหรือนักกำหนดอาหารบอกตัวเลขของคุณได้'],
    doctor: ['แพทย์กำหนดอาหารให้ฉัน', 'แผนของแพทย์มาก่อน เราจะไม่สร้างแผนที่สองขึ้นมาซ้อน'],
  },
  none: 'ไม่มีข้อไหนตรง', notHere: 'เรื่องนี้ไม่ควรให้แอปวางแผน', notMe: 'ข้อนี้ไม่ตรงกับฉัน',
  who: 'มีใครกินมื้อเย็นด้วยไหม', justMe: 'ฉันคนเดียว', someone: 'มีคนกินกับฉัน', someoneHint: 'จานเดียวกัน แต่ละคนได้ปริมาณที่พอดี', adults: 'สำหรับผู้ใหญ่เท่านั้น ข้อมูลนี้อยู่ในแผนของคุณที่เดียว',
  make: 'จัดสัปดาห์ให้ฉัน', making: 'กำลังจัดสัปดาห์ของคุณ',
  ready: 'แผนของคุณพร้อมแล้ว', days: (count) => `${count} วัน แล้วแผนจะต่อเองเรื่อย ๆ`,
  start: { breakfast: 'เริ่มที่มื้อเช้า', lunch: 'เริ่มที่มื้อกลางวัน', dinner: 'เริ่มที่มื้อเย็น', snack: 'เริ่มที่ของว่าง', post_workout: 'เริ่มที่มื้อหลังฝึก' },
  how: 'ดูว่าใช้งานอย่างไร', toWeek: 'ไปที่สัปดาห์ของฉัน',
  essentials: 'เรื่องสำคัญของแผน', five: 'การ์ดสั้น ๆ ห้าใบก่อนเริ่ม', todaysMeals: 'มื้อของวันนี้', mealsOf: (day) => `มื้อของคุณ ${day}`, nextTip: 'การ์ดถัดไป', openPlan: 'เปิดแผนของฉัน', slide: (now, all) => `การ์ดที่ ${now} จาก ${all}`,
  more: 'อ่านเพิ่มได้ทุกเมื่อในการตั้งค่า ที่ FITR MAX ทำงานอย่างไร',
  week: 'สัปดาห์ของคุณ', plan: 'แผนของคุณ', pause: (day) => `แผนของคุณพักอยู่ และจะต่อเอง: ${day}`, goOn: 'ต่อเลยตอนนี้',
  wentOn: (day) => `แผนต่อเองแล้ว จนถึง${day}`, until: (day) => `วางแผนไว้ถึง${day} วันต่อไปจะมาเอง`,
  soak: (foods) => `สำหรับพรุ่งนี้ คืนนี้แช่น้ำไว้: ${foods}`, marinate: (foods) => `สำหรับพรุ่งนี้ คืนนี้หมักไว้: ${foods}`, startTonight: (dish) => `เริ่มคืนนี้ เพราะต้องทิ้งไว้ข้ามคืน: ${dish}`,
  list: 'รายการซื้อของ', listHint: 'ทุกอย่างสำหรับวันที่คุณเลือก', listFrom: (day) => `รายการตั้งแต่${day}`, open: (pack) => `ยังเปิดค้างอยู่: ${pack}`,
  cooking: (time, kcal) => `ทำอาหาร ${time}, ${kcal}\u00a0แคลอรี`, toCome: (time, kcal) => `ที่เหลือวันนี้: ทำอาหาร ${time}, ${kcal}\u00a0แคลอรี`, allDone: 'วันนี้ครบแล้ว', eaten: 'กินแล้ว',
  swap: 'เปลี่ยน', log: 'บันทึก', undo: 'เลิกทำ', pot: (day, meal) => `หม้อเดียว สองมื้อ อีกครึ่งไว้สำหรับ${day}: ${meal}`, half: (meal) => `${meal}คือครึ่งหนึ่งของวัน ที่เหลือคุณเลือกเอง`,
  closed: 'วันอื่น ๆ อยู่ในแผนแบบชำระเงิน',
  another: 'เลือกจานอื่น', insteadOf: (dish) => `แทน ${dish}`, noOther: 'ไม่มีจานอื่นที่ตรงกับทุกอย่างที่คุณบอกไว้ ถ้าเพิ่มครัวที่สองหรือเปิดอาหารที่ซ่อนไว้ จะมีให้เลือกมากขึ้น', off: 'คลาดจากตัวเลขของคุณเล็กน้อย', forMe: 'เลือกให้ฉัน', looking: 'กำลังหาจานที่เหมาะ',
  simpler: 'อยากทำง่ายกว่านี้ หรือทำครัวนานขึ้น เฉพาะมื้อนี้',
  settings: {
    cook: 'วิธีที่คุณทำอาหาร', eat: 'สิ่งที่คุณกิน', who: 'มีใครกินมื้อเย็นด้วยไหม', recipes: 'สูตรของคุณเอง', recipesHint: 'ปรับให้พอดีกับคุณเหมือนจานอื่น', guide: 'แผนทำงานอย่างไร', cards: 'การ์ดสั้น ๆ ห้าใบ',
    away: 'คุณเปลี่ยนสิ่งเหล่านี้ออกสองครั้ง จึงไม่มาอีก', bring: 'เอากลับมา', pause: 'พักก่อน', pauseHint: 'ไปเที่ยว งานแต่ง หรือของเต็มตู้เย็น หลังจากนั้นแผนจะต่อเอง', three: '3 วัน', week: '1 สัปดาห์',
    noWeek: 'ไม่เอาทั้งสัปดาห์?', noWeekHint: 'แอปจะหยุดเติมมื้ออาหารให้ เมนูที่คุณเลือกเองและกล่องอาหารจะยังอยู่', onlyMine: 'เฉพาะที่ฉันเลือก',
    end: 'จบแผนนี้', endAsk: 'จบแผนนี้ไหม', endText: 'คำตอบของคุณ วันข้างหน้า และสูตรของคุณจะหายไปด้วย สิ่งที่บันทึกไว้แล้วยังอยู่', keep: 'เก็บไว้', someone: 'มีคนกินกับฉัน', leavesOut: 'ไม่ใส่',
  },
  shop: {
    reach: 'อยากให้พอถึงวันไหน', fresh: 'รายการใหม่ตั้งแต่วันนี้', both: 'มื้อเย็นคิดไว้สำหรับคุณทั้งสองคน',
    aisles: { produce: 'ผักและผลไม้', meat_fish: 'เนื้อและปลา', dairy_eggs: 'นม ชีส และไข่', bread: 'ขนมปัง', dry_tins: 'ของแห้งและของกระป๋อง', sauces_spices: 'น้ำมัน เครื่องเทศ และซอส' },
    home: (foods) => `ที่บ้านมีพอแล้ว: ${foods}`, cupboard: (foods) => `น่าจะยังมีอยู่ในตู้: ${foods}`, always: (foods) => `ไม่อยู่ในรายการนี้ เพราะคุณกินเป็นประจำ: ${foods}`, left: (count) => `ยังต้องซื้ออีก ${count} อย่าง`, done: 'ทุกอย่างอยู่ในตะกร้าแล้ว', share: 'ส่งรายการ', copied: 'คัดลอกแล้ว วางที่ไหนก็ได้', empty: 'วันเหล่านี้ไม่ต้องซื้ออะไร',
  },
  recipe: {
    title: 'สูตรของคุณเอง', hint: 'แผนจะปรับปริมาณให้พอดีกับคุณ และเสนอให้เมื่อคุณเปลี่ยนมื้อ', add: 'เพิ่มสูตร', one: 'สูตรของคุณ', name: 'จานนี้ชื่ออะไร', people: (count) => `สำหรับ ${count} คน`, fewer: 'ลดหนึ่งคน', morePeople: 'เพิ่มหนึ่งคน',
    foods: 'ใส่อะไรบ้าง', foodsHint: 'ปริมาณของทั้งสูตร ชั่งตอนดิบ', foodCount: (count) => `${count} อย่าง`, find: 'เพิ่มอาหาร', paste: 'วางสูตร', pasteHint: 'หนึ่งอย่างต่อหนึ่งบรรทัด เช่น “ข้าว 200 กรัม” อ่านบนเครื่องนี้เท่านั้น', pasteLabel: 'สูตร', read: 'อ่านสูตร',
    unknown: (line) => `ไม่พบ: ${line}`, nobodyKnows: (line) => `เราไม่รู้ว่าใน “${line}” มีอะไรบ้าง ค้นหาอาหารนี้ หรือเอาบรรทัดนี้ออกถ้าคุณกินได้`, findIt: 'ค้นหาอาหารนี้', skip: 'ไม่ใส่',
    guess: (line) => `เราเดาปริมาณของ “${line}” แก้ได้ถ้าคุณรู้ดีกว่า`, right: 'ถูกต้องแล้ว', unsure: (line) => `คุณเขียนว่า “${line}” ตรวจดูอาหารและปริมาณอีกครั้ง`, grams: (food) => `${food} กี่กรัม`, takeOut: (food) => `เอา${food}ออก`,
    notAdded: 'เพิ่มอาหารนี้ไม่ได้ ตรวจการเชื่อมต่อแล้วลองอีกครั้ง', noLabel: 'ฉลากนี้ข้อมูลไม่ครบ แผนจึงคำนวณปริมาณไม่ได้', save: 'บันทึก', serve: 'ใส่ในสัปดาห์นี้', served: (day, meal) => `อยู่ในแผนแล้ว: ${day}, ${meal}`,
    cannot: 'ตอนนี้ใส่ในแผนไม่ได้ อาจมีสิ่งที่คุณไม่กิน มีอาหารที่ยังไม่มีใครตรวจสารก่อภูมิแพ้ หรือสัปดาห์นี้ไม่มีมื้อแบบนี้เหลือแล้ว', remove: 'ลบ', removeAsk: 'ลบสูตรนี้ไหม', removeText: 'จานอื่นจะมาแทนในสัปดาห์ของคุณ', removeMine: 'และจะหายไปจากมื้ออาหารของคุณด้วย',
  },
  limits: {
    noDish: (day, meal) => `${day}, ${meal}: ไม่มีจานที่ตรงกับทุกอย่างที่คุณบอกไว้`, moreKcal: (day) => `${day}: มากกว่าแคลอรีของคุณเล็กน้อย`, lessKcal: (day) => `${day}: น้อยกว่าแคลอรีของคุณเล็กน้อย`,
    week: { variety: 'ครัวนี้มีจานที่ง่ายเท่านี้ไม่มาก จานหนึ่งจึงกลับมาอีก', same_dish: 'มีจานหนึ่งมาบ่อยกว่าที่เราอยากให้เป็น', salt_week: 'สัปดาห์นี้เกลือมากกว่าที่ตั้งใจเล็กน้อย', processed_meat: 'สัปดาห์นี้แฮมและไส้กรอกมากกว่าที่ตั้งใจ', red_meat: 'สัปดาห์นี้เนื้อแดงมากกว่าที่ตั้งใจ', saturated: 'สัปดาห์นี้ไขมันอิ่มตัวมากกว่าที่ตั้งใจ' },
    day: { lowest: (day) => `${day}: พลังงานน้อยกว่าที่คุณต้องการ วันนั้นกินอะไรเพิ่มอีกหน่อย`, protein: (day) => `${day}: โปรตีนน้อยไปนิด`, meal_protein: (day) => `${day}: มีมื้อหนึ่งที่โปรตีนน้อย`, fibre: (day) => `${day}: ใยอาหารน้อยกว่าที่ตั้งใจ`, greens: (day) => `${day}: ผักน้อยกว่าที่ตั้งใจ`, salt_day: (day) => `${day}: เกลือมากกว่าที่ตั้งใจ`, free_sugar: (day) => `${day}: น้ำตาลมากกว่าที่ตั้งใจ` },
    help: { goal_tailored: 'ปรับปริมาณตามเป้าหมายจะช่วยได้', another_meal: 'เพิ่มอีกหนึ่งมื้อในวันจะช่วยได้', protein_powder: 'ผงโปรตีนหนึ่งช้อนจะช่วยได้', another_kitchen: 'เพิ่มครัวที่สองจะช่วยได้', cook_more: 'ทำอาหารเพิ่มอีกหนึ่งขั้นจะช่วยได้', more_appliances: 'มีเครื่องครัวเพิ่มอีกอย่างจะช่วยได้', unhide: 'เปิดอาหารที่ซ่อนไว้จะช่วยได้' },
  },
  follows: 'สิ่งที่เปลี่ยนตรงนี้ สัปดาห์ของคุณจะเปลี่ยนตามด้วย',
  young: 'คุณยังอยู่ในวัยเติบโต เราจึงไม่ตั้งเป้าเรื่องอาหารให้ กินให้ครบมื้อ และคุยกับพ่อแม่หรือแพทย์ถ้ามีคำถามเรื่องอาหาร',
  newerApp: 'แผนนี้ต้องใช้แอปเวอร์ชันใหม่กว่า', newerAppText: 'แผนถูกแก้ด้วย FITR MAX เวอร์ชันใหม่กว่า โหลดหน้านี้ใหม่แล้วแผนจะกลับมา ไม่มีอะไรหาย',
  newerDish: 'จานจากแอปรุ่นใหม่กว่า', newerDishText: 'หน้านี้ยังไม่รู้จักทุกอย่างในจานนี้ จานจะอยู่เหมือนเดิม',
  newerFoods: 'หน้านี้ยังไม่รู้จักอาหารทุกอย่างของวันเหล่านี้ รายการจึงอาจขาดบางอย่าง',
  broken: 'เปิดแผนนี้ไม่ได้', brokenText: 'แผนขาดไปบางส่วน จบแผนนี้แล้วทำแผนใหม่ได้ สิ่งที่บันทึกไว้แล้วยังอยู่',
  notYet: 'เรายังตรวจดูไม่ได้', notYetText: 'คุณอาจมีแผนจากอุปกรณ์เครื่องอื่นอยู่แล้ว เมื่อมีอินเทอร์เน็ต แผนจะเปิดที่นี่เอง',
}

export const FLOW_WORDS: Record<IntroLanguage, FlowWords> = { en, ro, th }

/** What matters most to a person first. A dish that comes back is only a wish, so it comes last. */
const ORDER: Limit[] = ['no_dish', 'lowest', 'protein', 'kcal', 'meal_protein', 'salt_week', 'salt_day', 'processed_meat', 'red_meat', 'saturated', 'free_sugar', 'greens', 'fibre', 'same_dish', 'variety']

/** One honest sentence about the limit the week could not keep, and one about what would help. A day that is over needs none. */
export function limitLine(all: readonly GaveWay[], today: string, dayName: (day: string) => string, { limits, meal }: FlowWords): string | null {
  const [most] = all.filter(({ day }) => !day || day >= today).sort((a, b) => ORDER.indexOf(a.limit) - ORDER.indexOf(b.limit) || (a.day ?? '').localeCompare(b.day ?? ''))
  if (!most) return null
  const { limit, is, aim, helps } = most, day = dayName(most.day ?? today)
  const what = limit === 'no_dish' ? limits.noDish(day, most.meal ? meal[most.meal] : '') : limit === 'kcal' ? (is > aim ? limits.moreKcal : limits.lessKcal)(day)
    : limit in limits.week ? limits.week[limit as keyof typeof limits.week] : limits.day[limit as OfADay](day)
  return [what, helps[0] && limits.help[helps[0]]].filter(Boolean).join(' ')
}
