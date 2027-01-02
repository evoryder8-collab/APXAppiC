import type { IntroLanguage } from '../../lib/introLanguage.ts'
import type { Appliance, Goal, Guest, Mood, PlanMeal, Stop, Way } from '../../lib/cookbook/types.ts'
import { romanianJoint } from '../../lib/translations.ts'

/** The plate's own words. A language with a missing one does not compile. Names of foods and dishes come from the cookbook. */

export type Eats = 'self' | 'guest' | 'both'
type Four = readonly [string, string, string, string]
type Nutrient = 'protein' | 'carbs' | 'fat'
type PerMeal = Record<PlanMeal, string>

export type PlateWords = {
  setting: string; failed: string; again: string
  noGoal: string; noGoalText: string; openSettings: string
  plate: string
  simple: string; stops: Four; than: Four; aDay: string; score: string
  /** Before, who, after. */
  eats: Record<Eats, [string, string, string]>
  ways: Record<Way, string>; waysLabel: string
  work: (minutes: string, serves: number) => string; ready: (time: string) => string; time: (minutes: number) => string
  protein: (grams: number) => string; kcal: (count: number) => string; gram: string
  ingredients: string; recommend: string; more: (count: number, stop: Stop) => string
  regions: string; kitchens: string; addKitchen: string; adding: string; done: string; firstCounts: (names: string[]) => string
  nextTip: string; advantage: string; how: string; get: string; stronger: string; careful: string; another: string; toPlate: string; close: string
  equipment: (names: string[]) => string; equipmentTitle: string; equipmentText: string; appliances: Record<Appliance, string>
  /** A dish that lacks a tool, and one that another tool cooks. */
  needs: (tools: Appliance[]) => string; madeWith: (tool: Appliance, gone: Appliance[]) => string; sorted: string
  lacking: (tools: Appliance[]) => string; lackingText: string; anyway: string; haveNow: (count: number) => string
  allDishes: string; chooseFrom: (count: number) => string; whichDay: string; nothingHere: string; moreChoices: string; built: string
  feel: string; moods: Record<Mood | 'any', string>; otherStop: (from: string, to: string) => string; noneLeft: string
  meals: PerMeal; yours: PerMeal; inYours: PerMeal; guests: PerMeal; ours: PerMeal
  add: (count: number, meal: PlanMeal) => string; addShare: (meal: PlanMeal) => string; takeOut: PerMeal; tonight: string; takeIt: string; notSaved: string
  goals: Record<keyof Goal, string>; goalIs: (amount: string) => string
  right: Record<Eats, string>; close1: string; far: string; fitsToo: Record<Eats, string>; asItIs: string
  apart: (grams: number, what: Nutrient, more: boolean) => string
  still: Record<Eats, string>; short: string; tooMuch: string; tooLittle: string
  fit: string; fitted: string; closest: string
  beside: string; brings: Record<Nutrient, string>; taste: string
  less: (food: string) => string; plus: (food: string) => string; about: (count: string) => string; cooked: (grams: number) => string; raw: string
  missing: string; missingHint: string; leaveOut: string; takeThese: string; search: string; scan: string; searching: string; nothing: string; unknownCode: string; onlyDay: string
  cooking: string; degrees: (count: number) => string; source: (host: string) => string; eatenRaw: string; ahead: string; leftRaw: (foods: string[]) => string
  forWhom: string; who: Record<Eats, string>; yourGoal: string; wants: Record<Guest['goal'], string>; yourMeal: string; theirMeal: string
  numbers: (goal: { kcal: number; protein: number; carbs: number; fat: number }) => string[]
  change: string; sex: Record<Guest['sex'], string>; weight: string; kg: string; theyWant: string; theyMove: string
  goalOf: Record<Guest['goal'], string>; moves: Record<'sedentary' | 'light' | 'moderate', string>; remembered: string
  shares: (mine: number, theirs: number) => string; pot: string
}

const list = (names: string[], and: string) => names.length < 2 ? names.join('') : `${names.slice(0, -1).join(', ')}${and}${names.at(-1)}`
/** Minutes as people say them: a pot of four hours is not 251 minutes. */
const clock = (minutes: number, unit: { min: string; hour: string; day: (count: number) => string }): string => {
  if (minutes < 60) return `${minutes} ${unit.min}`
  if (minutes >= 20 * 60) return unit.day(Math.max(1, Math.round(minutes / 1440)))
  const step = minutes < 180 ? 5 : 30, rounded = Math.ceil(minutes / step) * step, rest = rounded % 60
  return `${Math.floor(rounded / 60)} ${unit.hour}${rest ? ` ${rest} ${unit.min}` : ''}`
}

const en: PlateWords = {
  setting: 'Setting the table', failed: 'The kitchen did not open. Check your connection and try again.', again: 'Try again',
  noGoal: 'Your plate needs your daily target first', noGoalText: 'Every gram here is worked out from it.', openSettings: 'Open Settings',
  plate: 'Dinner plate',
  simple: 'How simple should cooking be?', stops: ['Almost none', 'Quick', 'Normal', 'I like cooking'],
  than: ['2 to 3 h a week less than Normal', '1 to 2 h a week less than Normal', 'fresh dinner, lunch most days', 'time to enjoy the kitchen'],
  aDay: ' min a day', score: 'time saving score',
  eats: { self: ['For ', 'you', ''], guest: ['For ', 'someone else', ''], both: ['For ', 'both of you', ''] },
  ways: { original: 'Original recipe', tailored: 'Goal tailored' }, waysLabel: 'How the amounts are worked out',
  work: (minutes, serves) => serves > 1 ? `${minutes} for ${serves} portions` : `${minutes} of work`, ready: (time) => `ready in ${time}`,
  time: (minutes) => clock(minutes, { min: 'min', hour: 'h', day: (count) => count === 1 ? 'a day' : `${count} days` }),
  protein: (grams) => `${grams}\u00a0g protein`, kcal: (count) => `${count}\u00a0kcal`, gram: 'g',
  ingredients: 'Ingredients', recommend: 'Recommend me',
  more: (count, stop) => `${count} more ${['this simple', 'this quick', 'like this', 'to enjoy cooking'][stop]}`,
  regions: 'Part of the world', kitchens: 'Kitchen', addKitchen: 'Add another kitchen', adding: 'Tap all you like. The first one counts most.', done: 'Done',
  firstCounts: (names) => `Mostly ${names[0]}, then ${list(names.slice(1), ' and ')}`,
  nextTip: 'Next tip', advantage: 'Unfair advantage', how: 'How', get: 'What you get', stronger: 'Make it stronger', careful: 'Good to know', another: 'Another one', toPlate: 'Back to the plate', close: 'Close',
  equipment: (names) => `Your kitchen has ${list(names, ' and ').toLowerCase()}`, equipmentTitle: "What's in your kitchen?", equipmentText: 'Dishes you can cook with these come first. The others stay further down, with a small yellow sign.',
  appliances: { kettle: 'Kettle', microwave: 'Microwave', hob: 'Stove', oven: 'Oven', grill: 'Grill', air_fryer: 'Air fryer', rice_cooker: 'Rice cooker', blender: 'Blender' },
  needs: (tools) => `Needs ${list(tools.map((tool) => `${/^[ao]/.test(tool) ? 'an' : 'a'} ${en.appliances[tool].toLowerCase()}`), ' and ')}`,
  madeWith: (tool, gone) => `${tool === 'hob' || tool === 'grill' ? 'On' : 'In'} your ${en.appliances[tool].toLowerCase()}, no ${list(gone.map((each) => en.appliances[each].toLowerCase()), ' or ')} needed`,
  sorted: 'What you can cook with your tools comes first.',
  lacking: (tools) => `You said you have no ${list(tools.map((tool) => en.appliances[tool].toLowerCase()), ' or ')}`,
  lackingText: 'So this dish never lands in your week by itself. You can still pick it.', anyway: 'Pick it anyway', haveNow: (count) => count > 1 ? 'I have them now' : 'I have one now',
  allDishes: 'All dishes', chooseFrom: (count) => `Choose from ${count} dishes`, whichDay: 'Which day?', moreChoices: 'Tap for more choices',
  nothingHere: 'Nothing in this kitchen fits what you eat. Another kitchen has more.', built: 'Your week is built around what you chose.',
  feel: 'What do you feel like?', moods: { any: 'Surprise me', soup: 'Soup', fresh: 'Something fresh', grill: 'From the grill', hearty: 'Something hearty', sweet: 'Something sweet', savoury: 'Something savoury' },
  otherStop: (from, to) => `Nothing else fits at "${from}", so this one is from "${to}".`, noneLeft: 'That was the last one that fits. Another kitchen has more.',
  meals: { breakfast: 'breakfast', lunch: 'lunch', dinner: 'dinner', snack: 'your snack', post_workout: 'the meal after training' },
  yours: { breakfast: 'Your breakfast', lunch: 'Your lunch', dinner: 'Your dinner', snack: 'Your snack', post_workout: 'Your meal after training' },
  inYours: { breakfast: 'In your breakfast', lunch: 'In your lunch', dinner: 'In your dinner', snack: 'In your snack', post_workout: 'In your meal after training' },
  guests: { breakfast: 'Breakfast for someone else', lunch: 'Lunch for someone else', dinner: 'Dinner for someone else', snack: 'A snack for someone else', post_workout: 'A meal for someone else' },
  ours: { breakfast: 'Breakfast for both of you', lunch: 'Lunch for both of you', dinner: 'Dinner for both of you', snack: 'A snack for both of you', post_workout: 'A meal for both of you' },
  add: (count, meal) => `Add all ${count} foods to ${en.meals[meal]}`, addShare: (meal) => `Add your part to ${en.meals[meal]}`,
  takeOut: { breakfast: 'Take it out of breakfast again', lunch: 'Take it out of lunch again', dinner: 'Take it out of dinner again', snack: 'Take it out of your snack again', post_workout: 'Take it out again' },
  tonight: 'Take this one tonight', takeIt: 'Take this one', notSaved: 'This did not save. Try again.',
  goals: { protein: 'Protein', carbs: 'Carbs', fat: 'Fat', kcal: 'Calories' }, goalIs: (amount) => `goal ${amount}`,
  right: { self: 'Right on your goal.', guest: 'Right on their goal.', both: 'Right on your goal, both of you.' },
  close1: 'As close as this dish gets.', far: 'This dish cannot quite match your goal. Balance it later today, or take another one.',
  fitsToo: { self: 'It fits your goal too.', guest: 'It fits their goal too.', both: 'It fits both goals too.' }, asItIs: 'The recipe as it is, in the right size.',
  apart: (grams, what, more) => `${grams}\u00a0g ${more ? 'more' : 'less'} ${what} than the goal.`,
  still: { self: 'Still on your goal.', guest: 'Still on their goal.', both: 'Still on the goal.' }, short: 'Now it is short on protein.', tooMuch: 'Now it is more than this meal needs.', tooLittle: 'Now it is less than this meal needs.',
  fit: 'Fit the rest', fitted: 'Back on the goal. What you set stayed.', closest: 'As close as it gets with what you set.',
  beside: 'Next to it', brings: { protein: 'Brings the protein that is still missing.', carbs: 'Brings the carbs that are still missing.', fat: 'Brings the healthy fat that is still missing.' }, taste: 'For the taste',
  less: (food) => `Less: ${food}`, plus: (food) => `More: ${food}`, about: (count) => `about ${count}`, cooked: (grams) => `${grams}\u00a0g cooked`, raw: 'weighed raw',
  missing: 'I don’t have this', missingHint: 'Tap a food you don’t have, and something else takes its place.', leaveOut: 'Leave it out', takeThese: 'Does the same job', search: 'Search another food', scan: 'Scan barcode',
  searching: 'Searching', nothing: 'Nothing found. Try a shorter word.', unknownCode: 'This product is not known yet. Search for it by name.',
  onlyDay: 'The plan does not know this food, so it only goes into your day.',
  cooking: 'How to cook it', degrees: (count) => `${count} °C`, source: (host) => `Recipe from ${host}`, eatenRaw: 'This one is eaten raw. Buy it very fresh, and made for that.', ahead: 'Something soaks or rests overnight. Start the evening before.',
  leftRaw: (foods) => `These steps do not cook this through: ${list(foods, ' and ')}. Unless it is already cooked, cook it through first.`,
  forWhom: 'Who is this for?', who: { self: 'Myself', guest: 'Someone else', both: 'Both of us' },
  yourGoal: 'Your goal from your profile', wants: { recomp: 'lose fat', maintain: 'keep your weight', bulk: 'build muscle' }, yourMeal: 'This meal', theirMeal: 'Their meal',
  numbers: ({ kcal, protein, carbs, fat }) => [`${kcal}\u00a0kcal,`, `${protein}\u00a0g protein,`, `${carbs}\u00a0g carbs,`, `${fat}\u00a0g fat`],
  change: 'Change your goal in Settings and every plate changes with it.', sex: { female: 'Woman', male: 'Man' }, weight: 'Body weight', kg: 'kg', theyWant: 'What do they want?', theyMove: 'How much do they move?',
  goalOf: { recomp: 'Lose fat', maintain: 'Keep weight', bulk: 'Build muscle' }, moves: { sedentary: 'Little', light: 'Some', moderate: 'A lot' },
  remembered: 'You set this once. Their food does not go into your own day.',
  shares: (mine, theirs) => `One pot. ${mine} % of it is yours, ${theirs} % is for the other one.`, pot: 'In the pot',
}

const roCount = (count: number, one: string, many: string) => `${count}${count === 1 ? ` ${one}` : `${romanianJoint(count)} ${many}`}`
const roWith: Record<Appliance, string> = {
  microwave: 'La microunde', hob: 'Pe plită', oven: 'La cuptor', air_fryer: 'La friteuza cu aer', kettle: 'Cu fierbătorul', blender: 'La blender', grill: 'Pe grătar', rice_cooker: 'La aparatul de orez',
}
const ro: PlateWords = {
  setting: 'Punem masa', failed: 'Bucătăria nu s-a deschis. Verifică conexiunea și încearcă din nou.', again: 'Încearcă din nou',
  noGoal: 'Farfuria are nevoie mai întâi de obiectivul tău zilnic', noGoalText: 'Fiecare gram de aici se calculează din el.', openSettings: 'Deschide Setările',
  plate: 'Farfurie cu mâncare',
  simple: 'Cât de simplu vrei să gătești?', stops: ['Mai deloc', 'Rapid', 'Normal', 'Cu plăcere'],
  than: ['cu 2-3 h mai puțin pe săptămână', 'cu 1-2 h mai puțin pe săptămână', 'cină proaspătă, adesea și prânz', 'timp să te bucuri de gătit'],
  aDay: ' min pe zi', score: 'timp câștigat',
  eats: { self: ['Pentru ', 'tine', ''], guest: ['Pentru ', 'altcineva', ''], both: ['Pentru ', 'amândoi', ''] },
  ways: { original: 'Rețeta originală', tailored: 'Pe obiectiv' }, waysLabel: 'Cum se calculează cantitățile',
  work: (minutes, serves) => serves > 1 ? `${minutes} pentru ${roCount(serves, 'porție', 'porții')}` : `${minutes} de lucru`, ready: (time) => `gata în ${time}`,
  time: (minutes) => clock(minutes, { min: 'min', hour: 'h', day: (count) => count === 1 ? 'o zi' : `${count} zile` }),
  protein: (grams) => `${grams}\u00a0g proteine`, kcal: (count) => `${count}\u00a0kcal`, gram: 'g',
  ingredients: 'Ingrediente', recommend: 'Recomandă-mi',
  more: (count, stop) => `Încă ${count} ${['la fel de simple', 'la fel de rapide', 'ca acesta', 'de gătit cu plăcere'][stop]}`,
  regions: 'Partea lumii', kitchens: 'Bucătăria', addKitchen: 'Adaugă altă bucătărie', adding: 'Atinge tot ce îți place. Prima contează cel mai mult.', done: 'Gata',
  firstCounts: (names) => `Mai ales ${names[0]}, apoi ${list(names.slice(1), ' și ')}`,
  nextTip: 'Alt sfat', advantage: 'Avantaj nedrept', how: 'Cum', get: 'Ce câștigi', stronger: 'Fă-l mai puternic', careful: 'Bine de știut', another: 'Altul', toPlate: 'Înapoi la farfurie', close: 'Închide',
  equipment: (names) => `Bucătăria ta are ${list(names, ' și ').toLocaleLowerCase('ro')}`, equipmentTitle: 'Ce ai în bucătărie?', equipmentText: 'Mâncărurile pe care le poți găti cu ele vin primele. Celelalte rămân mai jos, cu un mic semn galben.',
  appliances: { kettle: 'Fierbător', microwave: 'Microunde', hob: 'Plită', oven: 'Cuptor', grill: 'Grătar', air_fryer: 'Friteuză cu aer', rice_cooker: 'Aparat de orez', blender: 'Blender' },
  needs: (tools) => `Are nevoie de ${list(tools.map((tool) => ro.appliances[tool].toLocaleLowerCase('ro')), ' și ')}`,
  madeWith: (tool, gone) => `${roWith[tool]}, nu ai nevoie de ${list(gone.map((each) => ro.appliances[each].toLocaleLowerCase('ro')), ' sau ')}`,
  sorted: 'Ce poți găti cu ce ai vine primul.',
  lacking: (tools) => `Ai spus că nu ai ${list(tools.map((tool) => ro.appliances[tool].toLocaleLowerCase('ro')), ' sau ')}`,
  lackingText: 'De aceea mâncarea asta nu ajunge singură în săptămâna ta. O poți alege oricum.', anyway: 'O aleg oricum', haveNow: () => 'Acum am',
  allDishes: 'Toate felurile', chooseFrom: (count) => `Feluri din care poți alege: ${count}`, whichDay: 'În ce zi?', moreChoices: 'Atinge pentru mai multe opțiuni',
  nothingHere: 'Nimic din bucătăria asta nu se potrivește cu ce mănânci. Altă bucătărie are mai multe.', built: 'Săptămâna ta se construiește în jurul a ce ai ales.',
  feel: 'De ce ai poftă?', moods: { any: 'Surprinde-mă', soup: 'Supă', fresh: 'Ceva proaspăt', grill: 'De la grătar', hearty: 'Ceva sățios', sweet: 'Ceva dulce', savoury: 'Ceva sărat' },
  otherStop: (from, to) => `La „${from}” nu mai este nimic potrivit, așa că acesta este de la „${to}”.`, noneLeft: 'Acesta a fost ultimul potrivit. Altă bucătărie are mai multe.',
  meals: { breakfast: 'micul dejun', lunch: 'prânz', dinner: 'cină', snack: 'gustare', post_workout: 'masa de după antrenament' },
  yours: { breakfast: 'Micul tău dejun', lunch: 'Prânzul tău', dinner: 'Cina ta', snack: 'Gustarea ta', post_workout: 'Masa ta de după antrenament' },
  inYours: { breakfast: 'La micul tău dejun', lunch: 'La prânzul tău', dinner: 'La cina ta', snack: 'La gustarea ta', post_workout: 'La masa ta de după antrenament' },
  guests: { breakfast: 'Mic dejun pentru altcineva', lunch: 'Prânz pentru altcineva', dinner: 'Cină pentru altcineva', snack: 'Gustare pentru altcineva', post_workout: 'Masă pentru altcineva' },
  ours: { breakfast: 'Mic dejun pentru amândoi', lunch: 'Prânz pentru amândoi', dinner: 'Cină pentru amândoi', snack: 'Gustare pentru amândoi', post_workout: 'Masă pentru amândoi' },
  add: (count, meal) => `Adaugă cele ${roCount(count, 'aliment', 'alimente')} la ${ro.meals[meal]}`, addShare: (meal) => `Adaugă partea ta la ${ro.meals[meal]}`,
  takeOut: { breakfast: 'Scoate din micul dejun', lunch: 'Scoate din prânz', dinner: 'Scoate din cină', snack: 'Scoate din gustare', post_workout: 'Scoate din masă' },
  tonight: 'Asta mănânc diseară', takeIt: 'O iau pe asta', notSaved: 'Nu s-a salvat. Încearcă din nou.',
  goals: { protein: 'Proteine', carbs: 'Carbohidrați', fat: 'Grăsimi', kcal: 'Calorii' }, goalIs: (amount) => `din ${amount}`,
  right: { self: 'Exact pe obiectivul tău.', guest: 'Exact pe obiectivul lor.', both: 'Exact pe obiectivele voastre.' },
  close1: 'Mai aproape de atât nu ajunge mâncarea asta.', far: 'Mâncarea asta nu se potrivește chiar cu obiectivul. Echilibrează mai târziu azi sau alege alta.',
  fitsToo: { self: 'Se potrivește și cu obiectivul tău.', guest: 'Se potrivește și cu obiectivul lor.', both: 'Se potrivește și cu obiectivele voastre.' }, asItIs: 'Rețeta așa cum este, în mărimea potrivită.',
  apart: (grams, what, more) => `Cu ${grams}\u00a0g ${{ protein: ['mai puține proteine', 'mai multe proteine'], carbs: ['mai puțini carbohidrați', 'mai mulți carbohidrați'], fat: ['mai puține grăsimi', 'mai multe grăsimi'] }[what][more ? 1 : 0]} decât obiectivul.`,
  still: { self: 'Tot pe obiectivul tău.', guest: 'Tot pe obiectivul lor.', both: 'Tot pe obiectiv.' }, short: 'Acum are prea puține proteine.', tooMuch: 'Acum este mai mult decât cere masa asta.', tooLittle: 'Acum este mai puțin decât cere masa asta.',
  fit: 'Potrivește restul', fitted: 'Din nou pe obiectiv. Ce ai ales tu a rămas.', closest: 'Mai aproape de atât nu se poate cu ce ai ales.',
  beside: 'Alături', brings: { protein: 'Aduce proteinele care mai lipsesc.', carbs: 'Aduce carbohidrații care mai lipsesc.', fat: 'Aduce grăsimile bune care mai lipsesc.' }, taste: 'Pentru gust',
  less: (food) => `Mai puțin: ${food}`, plus: (food) => `Mai mult: ${food}`, about: (count) => `cam ${count}`, cooked: (grams) => `${grams}\u00a0g după gătire`, raw: 'cântărit crud',
  missing: 'Nu am asta', missingHint: 'Atinge un aliment pe care nu îl ai și altceva îi ia locul.', leaveOut: 'Fără el', takeThese: 'Fac aceeași treabă', search: 'Caută alt aliment', scan: 'Scanează codul de bare',
  searching: 'Căutăm', nothing: 'Nu am găsit nimic. Încearcă un cuvânt mai scurt.', unknownCode: 'Produsul nu este cunoscut încă. Caută-l după nume.',
  onlyDay: 'Planul nu cunoaște acest aliment, așa că intră doar în ziua ta.',
  cooking: 'Cum se gătește', degrees: (count) => `${count} °C`, source: (host) => `Rețetă de la ${host}`, eatenRaw: 'Se mănâncă crud. Cumpără foarte proaspăt și potrivit pentru asta.', ahead: 'Ceva stă la înmuiat sau la odihnit peste noapte. Începe cu o seară înainte.',
  leftRaw: (foods) => `Pașii aceștia nu gătesc asta până la mijloc: ${list(foods, ' și ')}. Dacă nu e deja gătit, gătește-l bine mai întâi.`,
  forWhom: 'Pentru cine este?', who: { self: 'Pentru mine', guest: 'Altcineva', both: 'Amândoi' },
  yourGoal: 'Obiectivul tău din profil', wants: { recomp: 'să slăbești', maintain: 'să îți păstrezi greutatea', bulk: 'să pui masă musculară' }, yourMeal: 'Masa asta', theirMeal: 'Masa lor',
  numbers: ({ kcal, protein, carbs, fat }) => [`${kcal}\u00a0kcal,`, `${protein}\u00a0g proteine,`, `${carbs}\u00a0g carbohidrați,`, `${fat}\u00a0g grăsimi`],
  change: 'Schimbă obiectivul în Setări și fiecare farfurie se schimbă odată cu el.', sex: { female: 'Femeie', male: 'Bărbat' }, weight: 'Greutate', kg: 'kg', theyWant: 'Ce își doresc?', theyMove: 'Cât de mult se mișcă?',
  goalOf: { recomp: 'Să slăbească', maintain: 'Să se mențină', bulk: 'Mușchi' }, moves: { sedentary: 'Puțin', light: 'Destul', moderate: 'Mult' },
  remembered: 'Alegi o singură dată. Mâncarea lor nu intră în ziua ta.',
  shares: (mine, theirs) => `O singură oală. ${mine} % este partea ta, ${theirs} % a celeilalte persoane.`, pot: 'În oală',
}

const th: PlateWords = {
  setting: 'กำลังจัดโต๊ะ', failed: 'เปิดครัวไม่สำเร็จ ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้ง', again: 'ลองอีกครั้ง',
  noGoal: 'จานนี้ต้องใช้เป้าหมายรายวันของคุณก่อน', noGoalText: 'ทุกกรัมในหน้านี้คำนวณจากเป้าหมายนั้น', openSettings: 'เปิดการตั้งค่า',
  plate: 'จานอาหาร',
  simple: 'อยากทำอาหารง่ายแค่ไหน', stops: ['แทบไม่ทำ', 'เร็ว ๆ', 'ปกติ', 'ชอบทำอาหาร'],
  than: ['น้อยกว่าแบบปกติสัปดาห์ละ 2-3 ชม.', 'น้อยกว่าแบบปกติสัปดาห์ละ 1-2 ชม.', 'มื้อเย็นทำสด มื้อกลางวันเกือบทุกวัน', 'มีเวลาสนุกกับการทำครัว'],
  aDay: ' นาทีต่อวัน', score: 'คะแนนประหยัดเวลา',
  eats: { self: ['สำหรับ', 'คุณ', ''], guest: ['สำหรับ', 'คนอื่น', ''], both: ['สำหรับ', 'คุณทั้งสองคน', ''] },
  ways: { original: 'สูตรต้นตำรับ', tailored: 'ปรับตามเป้าหมาย' }, waysLabel: 'วิธีคิดปริมาณ',
  work: (minutes, serves) => serves > 1 ? `ลงมือ ${minutes} ได้ ${serves} ที่` : `ลงมือ ${minutes}`, ready: (time) => `เสร็จ\u2060ใน ${time}`,
  time: (minutes) => clock(minutes, { min: 'นาที', hour: 'ชม.', day: (count) => `${count} วัน` }),
  protein: (grams) => `โปรตีน ${grams} ก.`, kcal: (count) => `${count}\u00a0แคลอรี`, gram: 'ก.',
  ingredients: 'ส่วนผสม', recommend: 'แนะนำให้หน่อย',
  more: (count, stop) => `อีก ${count} จาน${['ที่ง่ายเท่านี้', 'ที่เร็วเท่านี้', 'แบบนี้', 'สำหรับคนชอบทำครัว'][stop]}`,
  regions: 'ภูมิภาค', kitchens: 'ครัว', addKitchen: 'เพิ่มครัวอื่น', adding: 'แตะทุกครัวที่ชอบ ครัวแรกสำคัญที่สุด', done: 'เสร็จ',
  firstCounts: (names) => `เน้น${names[0]} ตามด้วย${list(names.slice(1), ' และ')}`,
  nextTip: 'เคล็ดลับถัดไป', advantage: 'แต้มต่อที่น้อยคนรู้', how: 'วิธีทำ', get: 'สิ่งที่ได้', stronger: 'ทำให้ได้ผลกว่าเดิม', careful: 'ควรรู้', another: 'ขออีกอัน', toPlate: 'กลับไปที่จาน', close: 'ปิด',
  equipment: (names) => `ครัวของคุณมี${list(names, ' และ')}`, equipmentTitle: 'ในครัวของคุณมีอะไรบ้าง', equipmentText: 'เมนูที่ทำได้ด้วยของเหล่านี้จะขึ้นก่อน เมนูอื่นอยู่ถัดลงไป พร้อมเครื่องหมายเล็ก ๆ สีเหลือง',
  appliances: { kettle: 'กาต้มน้ำ', microwave: 'ไมโครเวฟ', hob: 'เตา', oven: 'เตาอบ', grill: 'เตาย่าง', air_fryer: 'หม้อทอดไร้น้ำมัน', rice_cooker: 'หม้อหุงข้าว', blender: 'เครื่องปั่น' },
  needs: (tools) => `ต้องใช้${list(tools.map((tool) => th.appliances[tool]), 'และ')}`,
  madeWith: (tool, gone) => `ใช้${th.appliances[tool]}แทนได้ ไม่ต้องมี${list(gone.map((each) => th.appliances[each]), 'หรือ')}`,
  sorted: 'เมนูที่ทำได้ด้วยของที่คุณมีจะขึ้นก่อน',
  lacking: (tools) => `คุณบอกว่าไม่มี${list(tools.map((tool) => th.appliances[tool]), 'หรือ')}`,
  lackingText: 'จานนี้จึงไม่เข้ามาในสัปดาห์ของคุณเอง แต่คุณยังเลือกได้', anyway: 'เลือกจานนี้อยู่ดี', haveNow: () => 'ตอนนี้มีแล้ว',
  allDishes: 'เมนูทั้งหมด', chooseFrom: (count) => `เลือกจาก ${count} เมนู`, whichDay: 'วันไหน?', moreChoices: 'แตะเพื่อดูตัวเลือกเพิ่ม',
  nothingHere: 'ครัวนี้ไม่มีเมนูที่เข้ากับสิ่งที่คุณกิน ลองดูครัวอื่น', built: 'สัปดาห์ของคุณจะจัดรอบเมนูที่คุณเลือกไว้',
  feel: 'วันนี้อยากกินอะไร', moods: { any: 'เลือกให้เลย', soup: 'ซุป', fresh: 'อะไรสดชื่น', grill: 'ของย่าง', hearty: 'อะไรอิ่ม ๆ', sweet: 'ของหวาน', savoury: 'ของคาว' },
  otherStop: (from, to) => `แบบ “${from}” ไม่มีจานที่เหมาะเหลือแล้ว จานนี้จึงมาจาก “${to}”`, noneLeft: 'จานนี้เป็นจานสุดท้ายที่เหมาะ ครัวอื่นยังมีอีก',
  meals: { breakfast: 'มื้อเช้า', lunch: 'มื้อกลางวัน', dinner: 'มื้อเย็น', snack: 'ของว่าง', post_workout: 'มื้อหลังฝึก' },
  yours: { breakfast: 'มื้อเช้าของคุณ', lunch: 'มื้อกลางวันของคุณ', dinner: 'มื้อเย็นของคุณ', snack: 'ของว่างของคุณ', post_workout: 'มื้อหลังฝึกของคุณ' },
  inYours: { breakfast: 'อยู่ในมื้อเช้าของคุณแล้ว', lunch: 'อยู่ในมื้อกลางวันของคุณแล้ว', dinner: 'อยู่ในมื้อเย็นของคุณแล้ว', snack: 'อยู่ในของว่างของคุณแล้ว', post_workout: 'อยู่ในมื้อหลังฝึกของคุณแล้ว' },
  guests: { breakfast: 'มื้อเช้าสำหรับคนอื่น', lunch: 'มื้อกลางวันสำหรับคนอื่น', dinner: 'มื้อเย็นสำหรับคนอื่น', snack: 'ของว่างสำหรับคนอื่น', post_workout: 'มื้อสำหรับคนอื่น' },
  ours: { breakfast: 'มื้อเช้าสำหรับคุณทั้งสองคน', lunch: 'มื้อกลางวันสำหรับคุณทั้งสองคน', dinner: 'มื้อเย็นสำหรับคุณทั้งสองคน', snack: 'ของว่างสำหรับคุณทั้งสองคน', post_workout: 'มื้อสำหรับคุณทั้งสองคน' },
  add: (count, meal) => `เพิ่มอาหารทั้ง ${count} อย่างลงใน${th.meals[meal]}`, addShare: (meal) => `เพิ่มส่วนของคุณลงใน${th.meals[meal]}`,
  takeOut: { breakfast: 'เอาออกจากมื้อเช้า', lunch: 'เอาออกจากมื้อกลางวัน', dinner: 'เอาออกจากมื้อเย็น', snack: 'เอาออกจากของว่าง', post_workout: 'เอาออกจากมื้อนี้' },
  tonight: 'คืนนี้กินจานนี้', takeIt: 'เอาจานนี้', notSaved: 'บันทึกไม่สำเร็จ ลองอีกครั้ง',
  goals: { protein: 'โปรตีน', carbs: 'คาร์บ', fat: 'ไขมัน', kcal: 'แคลอรี' }, goalIs: (amount) => `เป้า ${amount}`,
  right: { self: 'ตรงเป้าหมายของคุณพอดี', guest: 'ตรงเป้าหมายของเขาพอดี', both: 'ตรงเป้าหมายของทั้งสองคนพอดี' },
  close1: 'ใกล้ที่สุดเท่าที่จานนี้ทำได้', far: 'จานนี้ปรับให้ตรงเป้าพอดีไม่ได้ ค่อยปรับในมื้อต่อไปวันนี้ หรือเลือกจานอื่น',
  fitsToo: { self: 'และตรงเป้าหมายของคุณด้วย', guest: 'และตรงเป้าหมายของเขาด้วย', both: 'และตรงเป้าหมายของทั้งสองคนด้วย' }, asItIs: 'สูตรเดิม ในขนาดที่พอดี',
  apart: (grams, what, more) => `${th.goals[what]}${more ? 'มากกว่า' : 'น้อยกว่า'}เป้า ${grams} ก.`,
  still: { self: 'ยังตรงเป้าหมายของคุณ', guest: 'ยังตรงเป้าหมายของเขา', both: 'ยังตรงเป้าหมาย' }, short: 'ตอนนี้โปรตีนน้อยไป', tooMuch: 'ตอนนี้มากกว่าที่มื้อนี้ต้องการ', tooLittle: 'ตอนนี้น้อยกว่าที่มื้อนี้ต้องการ',
  fit: 'ปรับส่วนที่เหลือ', fitted: 'กลับมาตรงเป้าแล้ว ส่วนที่คุณตั้งไว้ยังเท่าเดิม', closest: 'ใกล้ที่สุดเท่าที่ทำได้กับส่วนที่คุณตั้งไว้',
  beside: 'กินคู่กัน', brings: { protein: 'เติมโปรตีนที่ยังขาด', carbs: 'เติมคาร์บที่ยังขาด', fat: 'เติมไขมันดีที่ยังขาด' }, taste: 'เครื่องปรุง',
  less: (food) => `ลด ${food}`, plus: (food) => `เพิ่ม ${food}`, about: (count) => `ประมาณ ${count} ชิ้น`, cooked: (grams) => `สุกแล้ว ${grams} ก.`, raw: 'ชั่งตอนดิบ',
  missing: 'ไม่มีสิ่งนี้', missingHint: 'แตะอาหารที่ไม่มี แล้วอย่างอื่นจะมาแทน', leaveOut: 'ไม่ใส่', takeThese: 'ใช้แทนกันได้', search: 'ค้นหาอาหารอื่น', scan: 'สแกนบาร์โค้ด',
  searching: 'กำลังค้นหา', nothing: 'ไม่พบ ลองใช้คำที่สั้นกว่านี้', unknownCode: 'ยังไม่รู้จักสินค้านี้ ค้นหาด้วยชื่อได้',
  onlyDay: 'แผนไม่รู้จักอาหารนี้ จึงเข้าไปในวันของคุณเท่านั้น',
  cooking: 'วิธีทำ', degrees: (count) => `${count} °C`, source: (host) => `สูตรจาก ${host}`, eatenRaw: 'จานนี้กินดิบ เลือกของสดมากที่ขายสำหรับกินดิบ', ahead: 'มีบางอย่างต้องแช่หรือพักข้ามคืน เริ่มตั้งแต่เย็นวันก่อน',
  leftRaw: (foods) => `ขั้นตอนเหล่านี้ทำให้สิ่งนี้สุกไม่ถึงข้างใน: ${list(foods, ' และ ')} ถ้ายังไม่สุก ให้ทำให้สุกถึงข้างในก่อน`,
  forWhom: 'จานนี้สำหรับใคร', who: { self: 'ตัวฉัน', guest: 'คนอื่น', both: 'เราสองคน' },
  yourGoal: 'เป้าหมายจากโปรไฟล์ของคุณ', wants: { recomp: 'ลดไขมัน', maintain: 'รักษาน้ำหนัก', bulk: 'สร้างกล้ามเนื้อ' }, yourMeal: 'มื้อนี้', theirMeal: 'มื้อของเขา',
  numbers: ({ kcal, protein, carbs, fat }) => [`${kcal}\u00a0แคลอรี`, `โปรตีน ${protein} ก.`, `คาร์บ ${carbs} ก.`, `ไขมัน ${fat} ก.`],
  change: 'เปลี่ยนเป้าหมายในการตั้งค่า แล้วทุกจานจะเปลี่ยนตาม', sex: { female: 'ผู้หญิง', male: 'ผู้ชาย' }, weight: 'น้ำหนักตัว', kg: 'กก.', theyWant: 'เขาต้องการอะไร', theyMove: 'เขาขยับตัวแค่ไหน',
  goalOf: { recomp: 'ลดไขมัน', maintain: 'รักษาน้ำหนัก', bulk: 'สร้างกล้าม' }, moves: { sedentary: 'น้อย', light: 'ปานกลาง', moderate: 'มาก' },
  remembered: 'ตั้งครั้งเดียวพอ อาหารของเขาไม่เข้าไปในวันของคุณ',
  shares: (mine, theirs) => `ทำหม้อเดียว ของคุณ ${mine}% อีกคน ${theirs}%`, pot: 'ในหม้อ',
}

export const PLATE_WORDS: Record<IntroLanguage, PlateWords> = { en, ro, th }
