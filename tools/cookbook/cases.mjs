/** Writes shared/cookbook/cases.json: what every public function of the engine gives for the shared cookbook. The iPhone must
 * give the same. Run it again whenever the engine or the cookbook changes.
 *
 *   node tools/cookbook/cases.mjs */
import { readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { alternatives, bend, recommend, tonight } from '../../src/lib/cookbook/day.ts'
import { ownDish } from '../../src/lib/cookbook/dish.ts'
import { dishFor, isPure, keeps, mayEat, sidesFor } from '../../src/lib/cookbook/eater.ts'
import { foodFinder } from '../../src/lib/cookbook/finder.ts'
import { aheadOf, answered, daysAhead, forTheShop, halfADay, isUnknown, knowing, lineInTheWay, nextMain, nextTime, paused, placeFor, resumed, startsAgain, tended, wentOn, withoutRecipe, withRecipe } from '../../src/lib/cookbook/flow.ts'
import { goalOf, mealGoal, stillToCome } from '../../src/lib/cookbook/goal.ts'
import { eatAlong } from '../../src/lib/cookbook/guest.ts'
import { habit, learnHand, learnSwaps } from '../../src/lib/cookbook/learn.ts'
import { brokenWeek, countPlate, helpsFor } from '../../src/lib/cookbook/limits.ts'
import { sameJSON } from '../../src/lib/cookbook/mergePlan.ts'
import { addDays, daysBetween, dice, inOrder, round } from '../../src/lib/cookbook/numbers.ts'
import { measure, replaceFood, servePlate, sharePlate, totals, verdict } from '../../src/lib/cookbook/plate.ts'
import { allFor, dishAt, fitAgain, forTonight, guestFacts, leaveOut, leftRaw, mayHold, otherFood, serve, servePlanned, setByHand, standIns, takeInstead } from '../../src/lib/cookbook/serving.ts'
import { openPacks, shoppingList } from '../../src/lib/cookbook/shopping.ts'
import { putInstead, setTable, swappedAway, takeOff, weighAgain } from '../../src/lib/cookbook/table.ts'
import { inKitchen, isOvernight, keepsDishes, lacks, stepsFor } from '../../src/lib/cookbook/tools.ts'
import { ALLERGENS } from '../../src/lib/cookbook/types.ts'
import { clearPlan, dayMinutes, fillPlan } from '../../src/lib/cookbook/week.ts'
import { mealsOf, newPlan } from './people.mjs'

const file = new URL('../../shared/cookbook/cases.json', import.meta.url)
const read = (name) => JSON.parse(readFileSync(new URL(`../../shared/cookbook/${name}.json`, import.meta.url)))
const shared = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }

/** A book of a case is the shared cookbook with a few things set. `only` keeps nothing but these dishes. */
export function bookOf({ foods = {}, dishes = {}, kitchens = [], only } = {}) {
  return {
    foods: { ...shared.foods, ...Object.fromEntries(Object.entries(foods).map(([key, set]) => [key, { ...shared.foods[key], ...set }])) },
    dishes: shared.dishes.filter(({ id }) => !only || only.includes(id)).map((dish) => ({ ...dish, ...dishes[dish.id] })),
    kitchens: [...kitchens, ...shared.kitchens.filter(({ id }) => !kitchens.some((each) => each.id === id))], steps: shared.steps, actions: shared.actions,
  }
}

const finders = {}
const finder = (language) => finders[language] ??= foodFinder(shared, read(`names/${language}`), language)

/** A dish or a food is given by its key. */
export const CALLS = {
  dice: ({ seed, sides, times }) => { const roll = dice(seed); return Array.from({ length: times }, () => roll(sides)) },
  addDays: ({ day, by }) => by.map((each) => addDays(day, each)),
  daysBetween: ({ from, to }) => to.map((each) => daysBetween(from, each)),
  round: ({ values }) => values.map(round),
  mealGoal: ({ day, meal, enabled }) => mealGoal(day, meal, enabled),
  goalOf: ({ day, meal, facts }) => goalOf(day, meal, facts),
  stillToCome: ({ day, facts }) => facts.meals.filter(({ meal }) => stillToCome(day, meal, facts)).map(({ meal }) => meal),
  totals: ({ foods }, { book }) => totals(foods, book),
  verdict: ({ goal, plates }) => plates.map((each) => verdict(each, goal)),
  servePlate: ({ dish, goal, ...how }, { book, find }) => servePlate(find(dish), goal, { ...how, book }),
  sharePlate: ({ dish, goals, ...how }, { book, find }) => sharePlate(find(dish), goals, { ...how, book }),
  replaceFood: ({ dish, food, other }, { book, find }) => { const { dish: { foods, contains, instead } } = replaceFood(find(dish), food, other.food ? other : { key: other.key, food: book.foods[other.key] }, book); return { foods, contains, instead } },
  measure: ({ amounts }, { book }) => amounts.map(([food, grams]) => measure(book.foods[food], grams)),
  dishFor: ({ dish, answers }, { book, find }) => { const { foods, contains, instead } = dishFor(find(dish), answers, book); return { foods, contains, instead } },
  isPure: ({ dishes }, { book, find }) => dishes.map((id) => isPure(find(id), book)),
  mayEat: ({ dishes, answers, hidden }, { book, find }) => dishes.map((id) => mayEat(dishFor(find(id), answers, book), answers, new Set(hidden), book)),
  inKitchen: ({ dishes, answers }, { book, find }) => dishes.map((id) => {
    const { missing, madeWith, steps, work, wait } = inKitchen(find(id), answers, book)
    return { missing, madeWith, steps, work, wait }
  }),
  /** The whole cookbook in one kitchen, so that no dish can differ on the iPhone. */
  allInKitchen: ({ appliances }, { book }) => {
    const all = book.dishes.map((dish) => inKitchen(dish, { appliances }, book)), sum = (of) => all.reduce((total, dish) => total + of(dish), 0), actions = {}
    for (const [action] of all.flatMap(({ steps = [] }) => steps)) actions[action] = (actions[action] ?? 0) + 1
    return {
      canCook: all.filter((dish) => !lacks(dish)).length, missing: sum(lacks), work: sum((dish) => dish.work), wait: sum((dish) => dish.wait), actions,
      minutes: sum(({ steps = [] }) => steps.reduce((total, [, , minutes, degrees]) => total + (minutes ?? 0) + (degrees ?? 0), 0)),
    }
  },
  stepsFor: ({ dish, plates }, { book, find }) => plates.map((planned) => stepsFor(find(dish), planned, book)),
  /** The steps of the whole cookbook with every plate `by` times the recipe and some foods replaced. */
  allSteps: ({ by, instead }, { book }) => {
    const all = book.dishes.map((dish) => stepsFor(dish, { foods: dish.foods.map(([food, grams]) => [instead[food] ?? food, grams * by]), instead }, book)), lines = all.flat(), actions = {}
    for (const [action] of lines) actions[action] = (actions[action] ?? 0) + 1
    return { actions, foods: lines.reduce((sum, [, foods]) => sum + foods.length, 0), water: lines.reduce((sum, [action, , ml]) => sum + (action === 'add_water' ? ml : 0), 0), nights: all.filter(isOvernight).length }
  },
  aheadOf: ({ plan, today, facts }, { book }) => aheadOf(plan, today, facts, book),
  keepsDishes: ({ before, after }) => after.map((each) => keepsDishes(before, each)),
  eatAlong: ({ guests }) => eatAlong(guests).map(({ name }) => name),
  sidesFor: ({ dish, answers, hidden }, { book, find }) => sidesFor(dishFor(find(dish), answers, book), answers, new Set(hidden), book),
  /** The warnings of a dish, and again after every swap. */
  cautions: ({ dish, swaps }, { book, find }) => {
    const table = setTable(newPlan(MAN), facts(MAN), book), plates = [find(dish)]
    for (const [food, other] of swaps) plates.push(replaceFood(plates.at(-1), food, other, book).dish)
    return plates.map(({ foods }) => table.cautions(foods))
  },
  /** A person changes one meal step by step: another food, a food taken off, another goal, the other way. */
  change: ({ plan, day, meal, steps, facts }, { book }) => {
    const table = setTable(plan, facts, book), aim = goalOf(day, meal, facts)
    let now = plan.days[day][meal]
    return steps.map(({ instead, off, goal, way }) => {
      now = instead ? putInstead(now, ...instead, aim, table) : off ? takeOff(now, off, aim, table)
        : weighAgain({ ...now, ...(way && { way }) }, goal ?? aim, goal ? { kind: 'goal_moved' } : null, table)
      return { now, swaps: swappedAway(table, day, meal, now) }
    })
  },
  countPlate: ({ foods }, { book }) => countPlate(foods, book),
  brokenWeek: ({ plan, last, facts }, { book }) => brokenWeek(plan, last, facts, book),
  helpsFor: ({ limits, plan, facts }) => limits.map((limit) => helpsFor(limit, plan, facts)),
  learnHand: ({ history, plan }) => Object.fromEntries([...learnHand(history, plan)].sort((a, b) => inOrder(a[0], b[0]))),
  learnSwaps: ({ plan }) => learnSwaps(plan),
  habit: ({ history, meal }) => habit(history, meal),
  openPacks: ({ plan, day }, { book }) => openPacks(plan, day, book),
  shoppingList: ({ plan, from, days }, { book }) => shoppingList(plan, from, days, book),
  keeps: ({ dishes }, { find }) => dishes.map((id) => keeps(find(id))),
  dayMinutes: ({ plan, days }, { book }) => days.map((day) => dayMinutes(plan, day, book)),
  clearPlan: ({ plan, from }) => clearPlan(plan, from).days,
  fillPlan: ({ plan, from, days, facts }, { book }) => { const { plan: { days: filled, madeFor }, gaveWay } = fillPlan(plan, from, days, facts, book); return { madeFor, days: filled, gaveWay } },
  bend: ({ plan, day, eaten, facts }, { book }) => bend(plan, day, eaten, facts, book).days[day],
  tonight: ({ plan, day, meal, stop, facts, because }, { book }) => tonight(plan, day, meal, stop, facts, book, because),
  alternatives: ({ plan, day, meal, facts, first }, { book }) => alternatives(plan, day, meal, facts, book).slice(0, first),
  recommend: ({ plan, day, meal, mood, seen, facts }, { book }) => recommend(plan, day, meal, mood, seen, facts, book),
  /** Who may have this recipe, and which of its lines alone is in the way. `scanned` are foods of a label, which nobody knows. */
  ownRecipeFor: ({ recipe, scanned = [], people }, { book }) => {
    const label = { nutrition_basis: 'per_100g', name: 'Scanned', names_i18n: {}, kcal_100: 200, protein_100: 10, carbs_100: 20, fat_100: 8, salt_100: 1 }
    const known = knowing({ book, names: { foods: {} }, language: 'en' }, { ...newPlan(MAN), recipes: [recipe] }, scanned.map((id) => ({ id, ...label }))).book
    return people.map((each) => ({ may: mayEat(ownDish(recipe), who(each), new Set(), known), line: lineInTheWay(recipe, who(each), known) }))
  },
  withRecipe: ({ plan, recipe, today, facts }, { book }) => withRecipe(plan, recipe, today, facts, book).days,
  withoutRecipe: ({ plan, recipe }) => { const next = withoutRecipe(plan, recipe); return { days: next.days, recipes: next.recipes.map(({ id }) => id) } },
  placeFor: ({ plan, recipes, today, facts }) => recipes.map((recipe) => placeFor(recipe, plan, today, facts)),
  isUnknown: ({ plan, meals }, { book }) => meals.map((planned) => isUnknown(planned, plan, book)),
  /** What 100 g of a scanned food are, once the plan brought it in. */
  knowing: ({ plan, rows }, { book }) => { const mine = knowing({ book, names: { foods: {} }, language: 'en' }, plan, rows).book; return rows.map(({ id }) => mine.foods[id.toLowerCase()] ? totals([[id.toLowerCase(), 100]], mine) : null) },
  /** The plan of a morning, and whether the next morning leaves it as it is. */
  tended: ({ plan, today, facts }, { book }) => {
    const { plan: next, gaveWay } = tended(plan, today, facts, book), again = tended(next, today, facts, book).plan
    return { days: next.days, gaveWay, goesOnUntil: wentOn(plan, next, today) ? daysAhead(next, today).at(-1) : null, isSettled: sameJSON(again, next) }
  },
  answered: ({ plan, answers, today, facts }, { book }) => answered(plan, answers, today, facts, book).days,
  paused: ({ plan, today, days, facts }, { book }) => paused(plan, today, days, facts, book).days,
  resumed: ({ plan, today, facts }, { book }) => resumed(plan, today, facts, book).days,
  nextMeals: ({ today, facts }) => [nextMain(today, facts), ...facts.meals.map(({ meal }) => nextTime(meal, today, facts))],
  startsAgain: ({ plans, today, facts }) => plans.map((plan) => startsAgain(plan, today, facts)),
  halfADay: ({ meals }) => meals.map((each) => halfADay({ goal: MAN, lowest: 1500, meals: mealsOf(...each) }) ?? null),
  /** What the shop is asked for, and what the cupboard then holds. */
  forTheShop: ({ plan, facts, list, day }, { book }) => { const shop = forTheShop(plan, facts, book, list); return { list: shoppingList(shop, list ?? D[0], 7, book), open: openPacks(shop, day, book) } },
  dishAt: ({ plan, facts, day, meal, kitchens }, { book }) => (kitchens ?? [plan.answers.kitchens]).map((mine) => {
    const table = setTable({ ...plan, answers: { ...plan.answers, kitchens: mine } }, facts, book)
    return [0, 1, 2, 3].map((stop) => { const shown = dishAt(table, day, meal, stop); return shown && shown.dish.id + (shown.from ? ` from ${shown.from}` : '') })
  }),
  allFor: ({ plan, facts, meal }, { book }) => allFor(setTable(plan, facts, book), meal).map(({ id }) => id),
  /** One plate, step by step: weighed or as planned, then what a hand does to it, and the way it goes into the plan in the end. */
  serve: ({ plan, facts, day, meal, dish, guest, steps = [] }, { book }) => {
    const table = setTable(plan, facts, book), planned = plan.days[day]?.[meal], say = ({ planned, totals, hit, pot }) => ({ planned, kcal: totals.kcal, salt: totals.salt, hit, pot })
    let now = planned && !dish ? servePlanned(table, table.dish(planned.dish), planned, day, meal) : serve(table, table.dish(dish), day, meal, guest && guestFacts(guest, facts))
    const all = [now, ...steps.map(({ hand, instead, off, way }) => {
      const next = hand ? setByHand(now, ...hand) : instead ? takeInstead(now, instead[0], typeof instead[1] === 'string' ? instead[1] : otherFood(instead[1]), table)
        : off ? leaveOut(now, off, table) : fitAgain(now, table, way)
      now = next ?? now
      return next
    })]
    return { goal: now.goal, plates: all.map((each) => each && say(each)), taken: [forTonight(now), forTonight(now, false)] }
  },
  /** One step more and one less of every food of the cookbook, from each of these grams. */
  allByHand: ({ grams }, { book }) => {
    const table = setTable(newPlan(MAN), facts(MAN), book), dish = table.dish('ME06')
    return grams.map((each) => [1, -1].map((by) => Object.keys(book.foods).reduce(({ sum, none }, key) => {
      const now = setByHand(servePlanned(table, dish, plate('ME06', [[key, each]]), D[0], 'dinner'), key, by)
      return now ? { sum: sum + now.planned.foods[0][1], none } : { sum, none: none + 1 }
    }, { sum: 0, none: 0 })))
  },
  standIns: ({ plan, facts, dish, swap, foods }, { book }) => { const table = setTable(plan, facts, book), first = serve(table, table.dish(dish), D[0], 'dinner'), now = swap ? takeInstead(first, ...swap, table) : first; return foods.map((key) => standIns(now, key, table)) },
  leftRaw: ({ plan, facts, plates }, { book }) => {
    const table = setTable(plan, facts, book)
    return plates.map(({ dish, swaps }) => leftRaw(swaps.reduce((now, [old, other]) => takeInstead(now, old, typeof other === 'string' ? other : otherFood(other), table), serve(table, table.dish(dish), D[0], 'dinner')), table))
  },
  /** How many foods of the cookbook a person may have on the plate, and which of these. */
  mayHold: ({ people, hidden, foods }, { book }) => people.map((each) => {
    const table = setTable({ ...newPlan(MAN), answers: { ...newPlan(MAN).answers, ...each } }, facts(MAN), book), may = (key) => mayHold(key, table, new Set(hidden))
    return { all: Object.keys(book.foods).filter(may).length, these: foods.filter(may) }
  }),
  readRecipe: ({ language, text, serves }) => finder(language).read(text, serves),
  reopenRecipe: ({ language, foods, unknown, serves }) => ({ ...finder(language).reopen({ foods, unknown, serves }), search: unknown.map(finder(language).wordOf) }),
  /** What every line of recipe-lines.json is read as, with a question mark where a person has to look. */
  readLines: ({ language }) => read('recipe-lines')[language].map(([line]) => finder(language).read(line, 2).lines.map(({ food = '', isUnsure }) => food + (isUnsure ? '?' : '')).join(' + ')),
}

export const short = (value) => typeof value === 'number' ? Number(value.toFixed(4)) + 0 : Array.isArray(value) ? value.map(short)
  : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).filter(([, each]) => each !== undefined).map(([key, each]) => [key, short(each)])) : value
export function run({ call, book = 'shared', in: given }, books) {
  const mine = bookOf(books[book])
  return short(CALLS[call](given, { book: mine, find: (id) => mine.dishes.find((dish) => dish.id === id) }))
}

const MAN = { kcal: 2134, protein: 156, carbs: 245, fat: 59 }, WOMAN = { kcal: 1200, protein: 88, carbs: 137, fat: 33 }, BUILDER = { kcal: 3740, protein: 200, carbs: 473, fat: 116 }
const DINNER = { kcal: 674, protein: 49, carbs: 77, fat: 19 }, SMALL = { kcal: 379, protein: 28, carbs: 43, fat: 10 }, BIG = { kcal: 1181, protein: 63, carbs: 149, fat: 37 }
const D = ['2027-01-04', '2027-01-05', '2027-01-06', '2027-01-07'], FOUR = ['breakfast', 'lunch', 'snack', 'dinner']
const facts = (goal, over = {}) => ({ goal, lowest: goal === WOMAN ? 1200 : 1500, meals: mealsOf(), ...over })
const who = (over = {}) => ({ diet: 'everything', leaveOut: [], kitchens: ['mediterranean'], ...over })
const plate = (dish, foods, over = {}) => ({ dish, foods, way: 'tailored', ...over })
const ate = (day, meal, foods, sums = {}) => ({ day, meal, kcal: 0, protein: 0, carbs: 0, fat: 0, ...sums, foods })
const COUSCOUS = [['couscous_dry', 75], ['sardine_oil', 110], ['chickpeas_tin', 100], ['tomato', 130], ['pepper', 100]]

const books = {
  packs: { foods: { chickpeas_tin: { pack: { grams: 240, days: 3 } }, greek2: { pack: { grams: 500, days: 5 } }, coconut_milk_light: { pack: { grams: 400, days: 3 } } } },
  // A few real dishes, one of them with a food that is not pure, and what the tags will say about them.
  pure: {
    foods: Object.fromEntries(['cod_raw', 'courgette', 'carrot', 'tomato', 'potato', 'potato_skin', 'olive_oil', 'lemon_juice', 'salt', 'trout_raw', 'cabbage', 'garlic', 'parsley', 'couscous_dry', 'chickpeas_tin', 'pumpkin_seeds',
      'cucumber', 'sardine_oil', 'rice_cooked', 'greek0', 'greek2', 'mint', 'egg_boiled', 'onion', 'egg', 'mozzarella', 'basil', 'lettuce', 'oats', 'milk', 'banana', 'brazil_nut', 'apple', 'almond', 'fig', 'walnut', 'corn', 'butter',
      'orange', 'edamame', 'blackeye', 'flocao', 'coriander', 'lime_juice'].map((key) => [key, { pure: true }])),
    dishes: { FR18: { mood: 'hearty' }, BA121: { mood: 'grill' }, AR122: { mood: 'fresh' }, VB05: { mood: 'fresh' }, IN112: { mood: 'soup' }, BR101: { mood: 'hearty' }, DE135: { mood: 'fresh' }, AR178: { mood: 'sweet' }, BR169: { mood: 'sweet' }, BA28: { mood: 'sweet' }, BR184: { mood: 'savoury' } },
    kitchens: [{ id: 'pure', region: 'pure', light: ['#e9f7c8', '#7fd18b'], sides: ['potato', 'rice_cooked', 'banana', 'apple', 'orange', 'greek2', 'walnut', 'almond', 'edamame', 'bread'] }],
    only: ['FR18', 'BA121', 'AR122', 'VB05', 'IN112', 'BR101', 'DE135', 'AR178', 'BR169', 'BA28', 'BR184'],
  },
}

/** The questions. What is right about the answers is checked in tests/meal-plan-*.test.ts; here they only have to stay the same. */
function questions() {
  const all = [], ask = (name, call, given, book) => all.push({ name, call, ...(book && { book }), in: given })
  const filled = (plan, from, days, given, book) => fillPlan(plan, from, days, given, bookOf(books[book])).plan

  ask('the number maker', 'dice', { seed: 7, sides: 1000, times: 8 })
  ask('the number maker with a seed past its range', 'dice', { seed: 4294967296, sides: 6, times: 8 })
  ask('days over the end of a year and a leap day', 'addDays', { day: '2027-12-30', by: [-1, 0, 2, 61, 791] })
  ask('days between two days, over the change of the clock', 'daysBetween', { from: '2027-03-27', to: ['2027-03-27', '2027-03-29', '2027-03-01', '2028-03-27'] })
  ask('a half goes up', 'round', { values: [0.5, 1.5, 2.5, 2.4999, 0] })

  ask('dinner of four meals', 'mealGoal', { day: MAN, meal: 'dinner', enabled: FOUR })
  ask('the evening block takes the place of a dinner that is off', 'mealGoal', { day: MAN, meal: 'post_workout', enabled: ['breakfast', 'lunch', 'post_workout'] })
  ask('one meal is the whole day', 'mealGoal', { day: MAN, meal: 'dinner', enabled: ['dinner'] })
  const trains = facts(MAN, { training: { [D[0]]: '17:30' } })
  ask('the meal before a workout', 'goalOf', { day: D[0], meal: 'snack', facts: trains })
  ask('the meal after a workout', 'goalOf', { day: D[0], meal: 'dinner', facts: trains })
  ask('a day with a goal of its own', 'goalOf', { day: D[1], meal: 'lunch', facts: facts(MAN, { goals: { [D[1]]: BUILDER } }) })
  ask('what is still to come at five', 'stillToCome', { day: D[0], facts: facts(MAN, { now: '17:00', eaten: [ate(D[0], 'snack', [['apple', 150]])] }) })

  ask('values of a plate, with a food nobody knows', 'totals', { foods: [...COUSCOUS, ['scan:1', 50]] })
  ask('on the goal, close, cannot', 'verdict', { goal: DINNER, plates: [DINNER, { kcal: 720, protein: 44, carbs: 87, fat: 22 }, { kcal: 750, protein: 42, carbs: 100, fat: 20 }, { kcal: 674, protein: 38, carbs: 77, fat: 19 }] })
  const sides = ['bread', 'pita', 'banana', 'apple', 'greek2', 'walnut'], tailored = { way: 'tailored', sides }
  ask('a dish for a man', 'servePlate', { dish: 'ME06', goal: DINNER, ...tailored })
  ask('the same dish for a small woman', 'servePlate', { dish: 'ME06', goal: SMALL, ...tailored })
  ask('the same dish for a large man, with something next to it', 'servePlate', { dish: 'ME06', goal: BIG, ...tailored })
  ask('the original recipe only changes its size', 'servePlate', { dish: 'ME06', goal: DINNER, way: 'original', sides })
  ask('a stir-fry with rice', 'servePlate', { dish: 'TH08', goal: DINNER, ...tailored })
  ask('rice gives way to the nuts next to it, down to the recipe', 'servePlate', { dish: 'TH12', goal: { kcal: 596, protein: 43.5, carbs: 68.4, fat: 16.5 }, ...tailored })
  ask('a pinch of saffron is a tenth of a gram', 'servePlate', { dish: 'FR163', goal: SMALL, ...tailored })
  ask('and in the original recipe too', 'servePlate', { dish: 'FR163', goal: SMALL, way: 'original', sides: [] })
  ask('whole eggs', 'servePlate', { dish: 'AR122', goal: DINNER, ...tailored })
  ask('150 g of chickpeas set by hand', 'servePlate', { dish: 'ME06', goal: DINNER, ...tailored, fixed: { chickpeas_tin: 150 } })
  ask('one pot for two', 'sharePlate', { dish: 'ME06', goals: [DINNER, SMALL], ...tailored })
  ask('no sardines: tuna', 'replaceFood', { dish: 'ME06', food: 'sardine_oil', other: { key: 'tuna' } })
  ask('no sardines: something scanned, which may hold anything', 'replaceFood', { dish: 'ME06', food: 'sardine_oil', other: { key: 'scan:1', food: { id: 'scan:1', kcal: 180, protein: 24, carbs: 2, fat: 8, salt: 1.1, fibre: 0, source: 'label' } } })
  ask('natto comes in with its caution and leaves with it', 'cautions', { dish: 'KR306', swaps: [['tofu', 'natto'], ['natto', 'egg']] })
  ask('orange for grapefruit, and the pecans still warn', 'cautions', { dish: 'TX114', swaps: [['grapefruit', 'orange']] })
  ask('nothing to warn of until liver comes in', 'cautions', { dish: 'ME06', swaps: [['sardine_oil', 'calf_liver']] })
  ask('kitchen measures', 'measure', { amounts: [['egg', 110], ['egg', 55], ['chickpeas_tin', 120], ['bread', 80], ['olive_oil', 7], ['tomato', 130], ['rice_cooked', 200]] })

  ask('bought chicken gives way to plain breast', 'dishFor', { dish: 'RO103', answers: who({ leaveOut: ['mustard'] }) })
  ask('and stays for everyone else', 'dishFor', { dish: 'RO103', answers: who() })
  const some = ['ME06', 'TH08', 'RO103', 'VB05', 'IT107', 'DE135', 'CN107', 'AR122']
  for (const diet of ['everything', 'no_pork', 'pescatarian', 'vegetarian', 'vegan']) ask(`who eats what: ${diet}`, 'mayEat', { dishes: some, answers: who({ diet }), hidden: [] })
  ask('several allergens left out at once', 'mayEat', { dishes: some, answers: who({ leaveOut: ['gluten', 'milk', 'soy', 'mustard'] }), hidden: [] })
  ask('no lupin for someone who leaves out peanut', 'mayEat', { dishes: ['PE186', 'PE105', 'LB20', 'ME06'], answers: who({ leaveOut: ['peanut'] }), hidden: [] })
  ask('a hidden food', 'mayEat', { dishes: some, answers: who(), hidden: ['tomato'] })
  const kitchen = (name, dishes, ...appliances) => ask(name, 'inKitchen', { dishes, answers: { appliances } })
  kitchen('every tool at home changes nothing', ['US136', 'PU072'], 'blender', 'grill', 'hob', 'microwave', 'oven')
  kitchen('no microwave: the stove, peas in a pot of their own', ['US136', 'FR16', 'KR182', 'PH306', 'GB120', 'RO28', 'PH104', 'US101'], 'hob', 'kettle')
  kitchen('no oven: the air fryer for pieces, not for a casserole', ['US205', 'IN145', 'PU149', 'IT20', 'MA156'], 'air_fryer', 'blender', 'hob', 'kettle', 'microwave')
  kitchen('no kettle: a pot, or the microwave', ['VB05', 'PU043'], 'grill', 'microwave')
  kitchen('no kettle: the pot comes first', ['VB05'], 'hob', 'microwave')
  kitchen('a hot pan does what a grill does, then the oven', ['PU043'], 'hob', 'kettle', 'microwave', 'oven')
  kitchen('the oven does it too, a microwave does not', ['PU043', 'PU042'], 'kettle', 'microwave', 'oven')
  kitchen('nothing hot enough to grill', ['PU043'], 'kettle', 'microwave')
  kitchen('no stove: rice from the rice cooker', ['PU038', 'KR151', 'TH01'], 'kettle', 'microwave', 'rice_cooker')
  kitchen('whoever lacks the stove is not told to get a kettle', ['JP01', 'PU072', 'IT20'])
  for (const [name, ...appliances] of [['no microwave', 'blender', 'hob', 'kettle', 'oven'], ['no oven', 'air_fryer', 'blender', 'hob', 'kettle', 'microwave'],
    ['no stove', 'grill', 'kettle', 'microwave', 'rice_cooker'], ['nothing but an oven', 'oven'], ['nothing at all']]) ask(`the whole cookbook with ${name}`, 'allInKitchen', { appliances })
  const foodsOf = (id) => shared.dishes.find((dish) => dish.id === id).foods, sized = (foods, by) => foods.map(([key, grams]) => [key, grams * by])
  /** The plate of a dish with other foods in the place of some, or with nothing there. */
  const other = (id, instead) => ({ foods: foodsOf(id).flatMap(([key, grams]) => instead[key] === null ? [] : [[instead[key] ?? key, grams]]), instead: Object.fromEntries(Object.entries(instead).filter(([, now]) => now)) })
  const plates = (name, dish, ...all) => ask(name, 'stepsFor', { dish, plates: all })
  plates('the water follows the plate, and an apple next to it takes none', 'US166', { foods: foodsOf('US166') }, { foods: sized(foodsOf('US166'), 0.45) }, { foods: [...sized(foodsOf('US166'), 2), ['apple', 150]] },
    { foods: [...foodsOf('US166').filter(([key]) => key !== 'apple'), ['banana', 120]], sides: ['banana'] }, { foods: [['white_beans_dry', 1]] })
  plates('no tin is soaked, other dry beans are, and none at all need no line', 'AR164', other('AR164', { chickpea_dry: 'chickpeas_tin' }), other('AR164', { chickpea_dry: 'black_beans_dry' }), other('AR164', { chickpea_dry: null }), other('AR164', { chickpea_dry: '00000000-0000-4000-8000-0000000000aa' }))
  plates('beans from a tin get warm, and dry ones cook', 'FR19', other('FR19', { chickpea_dry: 'chickpeas_tin' }), other('FR19', { chickpea_dry: 'black_beans_dry' }))
  plates('one kind from a tin does not cook the other', 'LB142', other('LB142', { chickpea_dry: 'chickpeas_tin' }), other('LB142', { white_beans_dry: 'chickpeas_tin', chickpea_dry: 'chickpeas_tin' }))
  plates('bread soaks in the place of bread, and one food in the place of two is named once', 'FR04', other('FR04', { bread: 'roll' }), other('FR04', { milk: 'coconut_milk', egg: 'coconut_milk' }), other('FR04', { bread: null, egg: null, milk: null }))
  plates('fresh mushrooms do not lie in water overnight', 'CN105', other('CN105', { wood_ear_c: 'mushroom' }), other('CN105', { yuba_dry: 'tofu' }), other('CN105', { yuba_dry: 'tofu', wood_ear_c: 'mushroom' }))
  ask('the steps of the whole cookbook', 'allSteps', { by: 1, instead: {} })
  ask('the steps of the whole cookbook for a small plate, with tins and other beans', 'allSteps', { by: 0.37, instead: { chickpea_dry: 'chickpeas_tin', white_beans_dry: 'black_beans_dry', bread: 'roll', rice_dry: 'rice_cooked', milk: 'coconut_milk' } })
  const evening = (name, dish, planned, over) => ask(name, 'aheadOf', { plan: { ...newPlan(MAN, over), days: { [D[1]]: { lunch: plate('ME06', COUSCOUS), dinner: plate(dish, foodsOf(dish), planned) } } }, today: D[0], facts: facts(MAN) })
  evening('beans go into water tonight', 'AR164')
  evening('a tin does not', 'AR164', other('AR164', { chickpea_dry: 'chickpeas_tin' }))
  evening('nor does the second half of a pot', 'AR164', { from: D[0] })
  evening('meat goes into its marinade, whatever meat it is', 'BA148', other('BA148', { beef_ragout_raw: 'pork_shoulder_raw' }))
  evening('six hours in the fridge start tonight', 'AR155')
  evening('and nothing does once the chicken is off the plate', 'AR155', other('AR155', { chicken_breast_raw: null }))
  const before = newPlan(MAN, { kitchens: ['italian'], appliances: ['microwave', 'hob'] }).answers
  ask('which answers leave the week as it is', 'keepsDishes', { before, after: [
    before, { ...before, appliances: ['oven', 'hob', 'microwave'] }, { ...before, way: 'original' }, { ...before, appliances: ['hob'] }, { ...before, appliances: ['hob', 'oven', 'air_fryer'] },
    { ...before, stop: 2 }, { ...before, diet: 'vegan' }, { ...before, leaveOut: ['milk'] }, { ...before, kitchens: ['italian', 'thai'] }, { ...before, appliances: ['microwave', 'hob', 'oven'], stop: 0 },
    { ...before, guests: [{ id: 'B6B1C1D0-0000-4000-8000-000000000001', name: '', sex: 'female', kg: 60, goal: 'maintain', level: 'light' }] },
  ] })
  const guest = { id: 'B6B1C1D0-0000-4000-8000-000000000001', name: 'Mia', sex: 'female', kg: 60, goal: 'maintain', level: 'light' }
  ask('who was only picked on a plate does not eat along every evening', 'eatAlong', { guests: [{ ...guest, onPlate: true }, { ...guest, id: 'B6B1C1D0-0000-4000-8000-000000000002', name: 'Leo' }] })
  ask('what lies next to a dish', 'sidesFor', { dish: 'ME06', answers: who(), hidden: ['banana'] })
  ask('what lies next to a breakfast for a vegan', 'sidesFor', { dish: 'AR178', answers: who({ diet: 'vegan' }), hidden: [] })

  ask('what a plate adds to the limits', 'countPlate', { foods: [['beef_mince_lean_raw', 150], ['oats', 50], ['salmon_raw', 100], ['apple', 150], ['honey', 10], ['bread', 60]] })
  const salty = newPlan(MAN)
  for (const day of D) salty.days[day] = { lunch: plate('ME06', [...COUSCOUS, ['soy_sauce', 40]]), dinner: plate('ME06', COUSCOUS) }
  ask('a week that breaks a lot', 'brokenWeek', { plan: salty, last: D[3], facts: facts(MAN) })
  ask('what would help', 'helpsFor', { limits: ['protein', 'kcal', 'variety', 'no_dish'], plan: newPlan(MAN, { stop: 0, kitchens: ['pure'], way: 'original', appliances: ['kettle'] }), facts: { goal: MAN, lowest: 1500, meals: mealsOf('dinner'), hidden: ['egg'] } })

  const rice = newPlan(MAN), log = []
  for (const day of D) { rice.days[day] = { dinner: plate('TH08', [['rice_cooked', 200], ['chicken_breast_raw', 150]]) }; log.push(ate(day, 'dinner', [['rice_cooked', 140], ['chicken_breast_raw', 150]])) }
  ask('four times less rice', 'learnHand', { history: log, plan: rice })
  ask('three times is not enough', 'learnHand', { history: log.slice(1), plan: rice })
  ask('swapped away twice', 'learnSwaps', { plan: { ...newPlan(MAN), swaps: [{ day: D[0], meal: 'dinner', dish: 'TH08', food: 'coriander' }, { day: D[1], meal: 'lunch', dish: 'ME06', food: 'coriander' }, { day: D[2], meal: 'dinner', dish: 'IT107' }, { day: D[3], meal: 'dinner', dish: 'IT107' }, { day: D[3], meal: 'lunch', dish: 'VB05' }] } })
  const oats = [0, 1, 2, 3, 4].map((i) => ate(addDays(D[0], i), 'breakfast', [['oats', 60], ['milk', 200 + i]]))
  ask('the same breakfast five days running', 'habit', { history: oats, meal: 'breakfast' })
  ask('four days are no habit', 'habit', { history: oats.slice(1), meal: 'breakfast' })

  const shop = newPlan(MAN)
  shop.days = { [D[0]]: { breakfast: plate('AR178', [['greek2', 280]]), dinner: plate('ME06', COUSCOUS) }, [D[1]]: { lunch: plate('ME06', COUSCOUS, { from: D[0] }), dinner: plate('AR122', [['egg', 165], ['tomato', 160], ['olive_oil', 6]]) }, [D[2]]: { dinner: plate('VB05', [['chickpeas_tin', 130], ['couscous_dry', 60]]) } }
  ask('half a tin and half a pot', 'openPacks', { plan: shop, day: D[2] }, 'packs')
  ask('too old to use', 'openPacks', { plan: shop, day: '2027-01-12' }, 'packs')
  ask('a shopping list', 'shoppingList', { plan: shop, from: D[0], days: 7 }, 'packs')
  const breakfast = { ...newPlan(MAN), days: { [D[0]]: { breakfast: plate('AR178', [['greek2', 280], ['granola', 40], ['saltine', 20], ['naan', 90], ['ravioli_ricotta', 125]]) } } }
  ask('granola and crackers with milk inside do not lie with the yoghurt', 'shoppingList', { plan: breakfast, from: D[0], days: 1 })

  const boiled = { ...newPlan(MAN), days: Object.fromEntries([D[0], addDays(D[0], 7)].map((day) => [day, { lunch: plate('AR178', [['egg_boiled', 110], ['potato_skin', 200], ['olive_oil', 10]]), dinner: plate('AR122', [['egg', 55], ['paprika', 2]]) }])) }
  ask('boiled at home and bought raw', 'shoppingList', { plan: boiled, from: D[0], days: 7 })
  ask('the oil still stands in the kitchen', 'shoppingList', { plan: boiled, from: addDays(D[0], 7), days: 7 })

  ask('good for tomorrow, or not', 'keeps', { dishes: ['ME06', 'TH08', 'RO103', 'IT145'] })
  ask('a pot counts once', 'dayMinutes', { plan: shop, days: D })
  ask('new answers from tomorrow', 'clearPlan', { plan: { ...shop, days: { ...shop.days, [D[2]]: { lunch: plate('IT107', [['tomato', 200]], { hand: ['tomato'] }), dinner: plate('VB05', [['chickpeas_tin', 130]], { mine: true }), snack: plate('BA28', [['fig', 40]]) } } }, from: D[1] })

  const fill = (name, plan, days, given, book, from = D[0]) => ask(name, 'fillPlan', { plan, from, days, facts: given }, book)
  fill('two days', newPlan(MAN, { stop: 1, kitchens: ['italian'] }), 2, facts(MAN), 'packs')
  fill('dinners of a week from two kitchens', newPlan(MAN, { stop: 2, kitchens: ['thai', 'italian'] }), 7, { ...facts(MAN), meals: mealsOf('dinner') })
  fill('a small woman, vegan', newPlan(WOMAN, { stop: 0, kitchens: ['indian'], diet: 'vegan' }), 2, facts(WOMAN))
  fill('a large man, gluten, milk and egg left out', newPlan(BUILDER, { stop: 2, kitchens: ['mexican'], leaveOut: ['gluten', 'milk', 'egg'] }), 2, facts(BUILDER))
  fill('three days, a pot eaten twice', newPlan(MAN, { stop: 2, kitchens: ['romanian'] }, 3), 3, facts(MAN), 'packs')
  fill('starting at five in the afternoon, with a workout the next day', newPlan(MAN, { stop: 0, kitchens: ['peruvian'] }), 2, facts(MAN, { now: '17:00', training: { [D[1]]: '17:30' } }))
  fill('everything hidden', newPlan(MAN), 1, facts(MAN, { hidden: Object.keys(books.pure.foods).slice(0, 3) }), 'three')
  books.three = { only: ['FR18'] }
  const kept = newPlan(MAN, { stop: 1, kitchens: ['italian'] })
  kept.days = { [D[0]]: { dinner: plate('no-longer-there', [['tomato', 200]], { mine: true }), lunch: plate('ME06', [...COUSCOUS, ['scan:1', 40]], { mine: true }) } }
  fill('a dish that is gone, and one with a scanned food', kept, 1, facts(MAN))
  fill('a scanned food, sesame left out', { ...kept, answers: { ...kept.answers, leaveOut: ['sesame'] } }, 1, facts(MAN))
  const small = filled(newPlan(MAN, { stop: 1, kitchens: ['italian'] }), D[0], 2, facts(MAN))
  books.pot = { only: ['ME116', 'ME145', 'ME05', 'ME28', 'PU033'] } // one dish that keeps, so everyone who may finishes its pot
  const cooked = (over) => ({ ...newPlan(MAN, { stop: 1, ...over }), days: { [D[0]]: { dinner: plate('ME116', shared.dishes.find(({ id }) => id === 'ME116').foods) } } })
  const next = (name, over, given) => fill(name, cooked(over), 3, facts(MAN, given), 'pot', D[1])
  next('yesterday\'s pot with tuna is eaten again', {})
  next('yesterday\'s pot with tuna, fish left out since today', { leaveOut: ['fish'] })
  next('yesterday\'s pot with tuna, vegetarian since today', { diet: 'vegetarian' })
  next('yesterday\'s pot with tuna, tuna hidden since today', {}, { hidden: ['tuna'] })
  fill('the goal moved', small, 1, facts(BUILDER), undefined, D[1])
  const withPot = (dinner, over) => ({ ...cooked(over), days: { ...cooked(over).days, [D[1]]: { lunch: plate('ME116', cooked().days[D[0]].dinner.foods, { from: D[0] }) }, [D[0]]: { dinner: { ...cooked().days[D[0]].dinner, ...dinner } } } })
  const noTuna = { foods: cooked().days[D[0]].dinner.foods.map(([key, grams]) => key === 'tuna' ? ['tofu', 150] : [key, grams]), instead: { tuna: 'tofu' }, mine: true }
  fill('the pot was changed before it is eaten again', { ...cooked(), days: { [D[0]]: { dinner: { ...cooked().days[D[0]].dinner, ...noTuna } } } }, 1, facts(MAN), 'pot', D[1])
  fill('the second half follows what was changed on the pot', withPot(noTuna), 2, facts(MAN), 'pot')
  fill('the second half without the egg', withPot({ foods: noTuna.foods.filter(([key]) => key !== 'egg'), hand: ['egg'], instead: { tuna: 'tofu' }, mine: true }), 2, facts(MAN), 'pot')
  books.roast = { only: ['RO103', 'ME06'] }
  fill('plain chicken in the plan, and why', newPlan(MAN, { stop: 1, kitchens: ['romanian'], leaveOut: ['milk'] }), 2, { ...facts(MAN), meals: mealsOf('dinner') }, 'roast')
  fill('Pure, with few dishes', newPlan(MAN, { stop: 1, kitchens: ['pure', 'italian'] }), 4, { ...facts(MAN), meals: mealsOf('lunch', 'dinner') }, 'pure')

  const people = [...['everything', 'no_pork', 'pescatarian', 'vegetarian', 'vegan'].map((diet) => ({ diet })), ...ALLERGENS.map((each) => ({ leaveOut: [each] }))]
  const SCAN = '00000000-0000-4000-8000-0000000000aa', own = (foods, over) => ({ id: 'r', name: 'Sunday lunch', serves: 2, meal: 'dinner', foods, ...over }), line = { unknown: ['6 tbsp satay sauce', '1 tsp secret'] }
  const beans = [['chickpeas_tin', 240], ['tomato', 300]], pasta = [['pasta_dry', 200], ['chicken_breast_raw', 300]]
  ask('an own recipe everyone may have', 'ownRecipeFor', { recipe: own(beans), people })
  ask('a scanned food may hold whatever a person does not eat', 'ownRecipeFor', { recipe: own([...beans, [SCAN, 100]]), scanned: [SCAN], people })
  ask('a line nobody found a food for may hold it too, and is named', 'ownRecipeFor', { recipe: own(beans, line), people })
  ask('the line is not named when a food is in the way as well', 'ownRecipeFor', { recipe: own(pasta, line), people })
  const table = (recipe, planned, over) => ({ ...newPlan(MAN, { stop: 1, kitchens: ['italian'], ...over }), recipes: [recipe], days: { [D[0]]: { dinner: plate('own:r', pasta, { mine: true, ...planned }) } } })
  fill('a line nobody found a food for stays on the table of whoever eats everything', table(own(pasta, line)), 1, { ...facts(MAN), meals: mealsOf('dinner') }, 'three')
  fill('and leaves it when milk is left out', table(own(pasta, line), {}, { leaveOut: ['milk'] }), 1, { ...facts(MAN), meals: mealsOf('dinner') }, 'three')
  const tofu = { foods: [['pasta_dry', 90], ['tofu', 180]], instead: { chicken_breast_raw: 'tofu' }, hand: ['pasta_dry', 'tofu'] }
  const cook = (name, foods, planned) => ask(name, 'withRecipe', { plan: table(own(pasta), planned), recipe: own(foods), today: D[0], facts: facts(MAN) })
  cook('the recipe gets tomatoes, and tofu still stands for its chicken', [...pasta, ['tomato', 300]], tofu)
  cook('the chicken leaves the recipe, and the tofu that stood for it goes too', [pasta[0], ...beans], tofu)
  cook('the recipe takes the tofu itself, so its grams stay', [pasta[0], ['tofu', 300]], tofu)
  const SCANNED = { id: SCAN, owner_user_id: null, name: 'Scanned', names_i18n: {}, source: 'open_food_facts', nutrition_basis: 'per_100g', preparation_state: 'as_sold', confidence: 'complete',
    kcal_100: 200, protein_100: 24, carbs_100: 8, fat_100: 8, fibre_100: 2, sugar_100: 6, saturated_fat_100: 3, salt_100: 1.2 }
  books.few = { only: [...books.pot.only, 'ME06', 'RO122'] }
  const DINNERS = { ...facts(MAN), meals: mealsOf('dinner') }, mealsAt = (at, over) => ({ ...newPlan(MAN, { stop: 1, ...over }), days: Object.fromEntries(at) })
  const pan = (over) => plate('ME06', COUSCOUS, over), wrap = (over) => plate('ME28', foodsOf('ME28'), over)
  const bean = own(beans), week = { ...mealsAt([[D[0], { lunch: pan(), dinner: plate('own:r', [['chickpeas_tin', 120], ['tomato', 150]]) }], [D[1], { dinner: plate('own:r', [['tomato', 150]], { mine: true }) }], [D[2], { lunch: plate('own:r', [['tomato', 150]]), dinner: pan() }]]), recipes: [bean, own(pasta, { id: 's' })] }
  ask('a deleted recipe leaves its days as they are', 'withoutRecipe', { plan: week, recipe: 'r' })
  ask('where a recipe goes: the next meal of its kind that is still to come', 'placeFor', { plan: week, recipes: [bean, own(beans, { meal: 'lunch' }), own(beans, { meal: 'breakfast' })], today: D[0], facts: facts(MAN, { now: '14:00' }) })
  ask('the dinner of today is over', 'placeFor', { plan: week, recipes: [bean], today: D[0], facts: facts(MAN, { now: '22:30' }) })
  ask('a dish or a food of a newer app, and a recipe that was deleted', 'isUnknown', { plan: week, meals: [pan(), plate('no-longer-there', COUSCOUS), plate('ME06', [[SCAN, 40]]), week.days[D[0]].dinner, plate('own:r', [[SCAN, 40]]), plate('own:gone', [[SCAN, 40]])] })
  ask('a scanned food keeps the sugar and the saturated fat of its label', 'knowing', { plan: { ...newPlan(MAN), recipes: [own([[SCAN, 100]])] }, rows: [SCANNED, { ...SCANNED, id: '00000000-0000-4000-8000-0000000000bb' }] })
  ask('nor is it known without its fat', 'knowing', { plan: { ...newPlan(MAN), recipes: [own([[SCAN, 100]])] }, rows: [{ ...SCANNED, fat_100: null }] })

  const tend = (name, plan, given, book, today = D[0]) => ask(name, 'tended', { plan, today, facts: given }, book)
  const days = (count, meals) => Array.from({ length: count }, (_, i) => [addDays(D[0], i), meals(i)])
  tend('few days are left, so the plan goes on', mealsAt(days(2, () => ({ dinner: wrap() }))), DINNERS, 'few')
  tend('four days are enough', mealsAt(days(5, () => ({ dinner: wrap() }))), DINNERS, 'few')
  tend('a day in the middle is filled, and nobody says that the plan went on', mealsAt(days(5, () => ({ dinner: wrap() })).filter((_, i) => i !== 1)), DINNERS, 'few')
  tend('a break ends on its own day', mealsAt(days(5, () => ({ dinner: wrap() })).slice(3)), DINNERS, 'few')
  tend('a day that only holds what the person chose ends no break', mealsAt(days(5, () => ({ dinner: wrap({ mine: true }) })).slice(3, 4)), DINNERS, 'few')
  const gone = mealsAt(days(5, (i) => ({ dinner: i < 2 ? plate('own:gone', [['tomato', 150]], { mine: true }) : wrap() })))
  tend('another dish takes the place of a deleted recipe, tonight too', gone, DINNERS, 'few')
  tend('not where it was eaten', gone, { ...DINNERS, now: '20:00', eaten: [ate(D[0], 'dinner', [['tomato', 150]], { kcal: 674, protein: 49, carbs: 77, fat: 19 })] }, 'few')
  const TWO = { ...facts(MAN), meals: mealsOf('lunch', 'dinner') }
  tend('a dinner this version does not know is never cooked twice', mealsAt([[D[0], { dinner: plate('no-longer-there', COUSCOUS, { mine: true }) }], [D[1], { dinner: plate('no-longer-there', COUSCOUS, { mine: true }) }]]), TWO, 'few')
  tend('a scanned food stays for whoever eats everything', mealsAt([[D[0], { dinner: pan({ foods: [...COUSCOUS, [SCAN, 40]] }) }], [D[1], { dinner: wrap() }]]), DINNERS, 'few')
  const yoghurt = (foods) => mealsAt([[D[0], { dinner: plate('RO122', [...foodsOf('RO122'), ['greek2', 150], ...foods], { mine: true, sides: ['greek2'] }) }], [D[1], { dinner: wrap() }]], { leaveOut: ['milk'] })
  tend('a chosen dish stays, only the yoghurt next to it goes with the milk', yoghurt([]), DINNERS, 'few')
  tend('it goes when there is milk in the dish itself', yoghurt([['milk', 100]]), DINNERS, 'few')
  tend('and goes when milk is left out', mealsAt([[D[0], { dinner: wrap({ foods: [...foodsOf('ME28'), [SCAN, 40]] }) }], [D[1], { dinner: wrap() }]], { leaveOut: ['milk'] }), DINNERS, 'few')
  const ate15 = (day, by, meal = 'lunch') => ate(day, meal, [], { kcal: 674 * by, protein: 49 * by, carbs: 77 * by, fat: 19 * by })
  const large = mealsAt(days(4, () => ({ lunch: pan({ foods: sized(COUSCOUS, 1.35), mine: true }), dinner: pan({ foods: sized(COUSCOUS, 1.35), mine: true }) })))
  tend('days with less than the goal', large, TWO, 'few')
  tend('dinner makes room for a big lunch, and nobody blames the plan for its calories', large, { ...TWO, now: '15:00', eaten: [ate15(D[0], 2.2)] }, 'few')

  const reply = (name, plan, change, given, book) => ask(name, 'answered', { plan, answers: { ...plan.answers, ...change }, today: D[0], facts: given }, book)
  const had = { ...TWO, now: '15:00', eaten: [ate15(D[0], 1)] }, mixed = mealsAt([[D[0], { lunch: pan(), dinner: wrap() }], [D[1], { lunch: pan({ hand: ['tomato'] }), dinner: plate('no-longer-there', COUSCOUS, { mine: true }) }], [D[2], { lunch: pan({ mine: true }), dinner: wrap() }]])
  reply('the other way to weigh keeps every dish, and what was eaten', mixed, { way: 'original' }, had, 'few')
  reply('someone else at dinner changes no dish', mixed, { guests: [guest] }, TWO, 'few')
  reply('no fish from now on: what was chosen goes too, what was eaten stays', mixed, { leaveOut: ['fish'] }, had, 'few')
  reply('another stop: what was chosen stays, and so does what this version does not know', mixed, { stop: 2 }, TWO, 'few')
  reply('no week from now on: what was chosen stays', mixed, { week: false }, TWO, 'few')
  const single = mealsAt([[D[0], { lunch: pan({ mine: true }) }], [D[2], { dinner: wrap({ mine: true }) }]], { week: false })
  tend('one chosen meal, and no week around it', single, TWO, 'few')
  tend('it makes room for a big lunch like every other', mealsAt([[D[0], { dinner: pan({ foods: sized(COUSCOUS, 1.35), mine: true }) }]], { week: false }), { ...TWO, now: '15:00', eaten: [ate15(D[0], 2.2)] }, 'few')
  reply('a week from now on, around what was chosen', single, { week: true }, TWO, 'few')
  reply('an answer during a break does not end it', mealsAt(days(5, () => ({ dinner: wrap() })).slice(3)), { stop: 2 }, DINNERS, 'few')

  const four = mealsAt(days(4, (i) => ({ lunch: pan(i === 3 ? { mine: true } : {}), dinner: wrap() })))
  ask('a break of three days', 'paused', { plan: four, today: D[0], days: 3, facts: { ...TWO, now: '15:00' } }, 'few')
  ask('the break ends today, and the days after it stay', 'resumed', { plan: { ...four, days: { [D[2]]: four.days[D[2]] } }, today: D[0], facts: { ...TWO, now: '15:00' } }, 'few')
  ask('no break, nothing to end', 'resumed', { plan: { ...four, days: { [D[0]]: four.days[D[0]] } }, today: D[0], facts: TWO }, 'few')
  const later = { ...four, days: { [D[2]]: four.days[D[2]] } }, rest = [later, four, { ...four, days: {} }, { ...four, days: { [D[0]]: {}, ...later.days } }]
  ask('when the plan starts again', 'startsAgain', { plans: rest, today: D[0], facts: TWO })
  const clock = (name, over) => ask(name, 'nextMeals', { today: D[0], facts: { ...TWO, ...over } })
  clock('the next meal at noon', { now: '12:10' })
  clock('the next meal when lunch is eaten already', { now: '12:10', eaten: [ate15(D[0], 1)] })
  clock('the next meal late in the evening', { now: '23:20' })
  clock('the next meal of someone who only plans breakfast and snacks', { meals: mealsOf('breakfast', 'snack'), now: '09:45' })
  ask('whoever plans no week has no break', 'startsAgain', { plans: rest.map((plan) => ({ ...plan, answers: { ...plan.answers, week: false } })), today: D[0], facts: TWO })
  ask('late in the evening there is nothing left to miss', 'startsAgain', { plans: rest, today: D[0], facts: { ...TWO, now: '23:30' } })
  ask('the same breakfast every day is no break', 'startsAgain', { plans: rest, today: addDays(D[0], 5), facts: { ...facts(MAN), meals: mealsOf('breakfast'), eaten: oats } })
  ask('a meal that is half the day or more', 'halfADay', { meals: [['dinner'], ['lunch', 'dinner'], ['breakfast', 'dinner'], ['breakfast', 'lunch'], ['snack', 'dinner'], ['breakfast', 'snack'], ['lunch', 'post_workout'], ['breakfast', 'post_workout'], ['post_workout'], ['breakfast', 'snack', 'post_workout'], FOUR, [...FOUR, 'post_workout']] })

  const shopped = (name, given, { over, list, day = D[2] } = {}) => ask(name, 'forTheShop', { plan: { ...shop, answers: { ...shop.answers, ...over } }, facts: facts(MAN, given), ...(list && { list }), day }, 'packs')
  const instead = [ate(D[0], 'dinner', [['chickpeas_tin', 30], ['banana', 100]]), ate(D[0], 'dinner', [['tomato', 80]]), ate(D[1], 'lunch', []), ate(D[1], null, [['greek2', 100]]), ate(D[1], 'snack', [['apple', 100]])]
  shopped('what was eaten in its place opened no tin', { eaten: instead })
  shopped('what nobody had planned is not bought afterwards', { eaten: instead }, { list: D[0] })
  shopped('a food nobody knows opens nothing', { eaten: [ate(D[0], 'breakfast', [[SCAN, 200]]), ate(D[0], 'dinner', [[SCAN, 200], ['chickpeas_tin', 100]])] })
  shopped('and stands on no list', { eaten: [ate(D[0], 'dinner', [[SCAN, 200], ['chickpeas_tin', 100]])] }, { list: D[0] })
  shopped('two eat dinner, a third was only here once', {}, { over: { guests: [guest, { ...guest, id: 'B6B1C1D0-0000-4000-8000-000000000002', name: 'Leo', onPlate: true }] } })
  shopped('two eat what was cooked in its place', { eaten: instead, training: { [D[0]]: '17:30' } }, { over: { guests: [guest] }, list: D[0] })

  const KITCHENS = shared.kitchens.map(({ id }) => [id]), shown = (name, given, meal, over, kitchens) => ask(name, 'dishAt', { plan: newPlan(MAN, over), facts: given, day: D[0], meal, ...(kitchens && { kitchens }) })
  shown('the dinner of every kitchen at every stop', facts(MAN), 'dinner', {}, KITCHENS)
  shown('for a vegan with a stove and a kettle', facts(MAN), 'dinner', { diet: 'vegan', appliances: ['hob', 'kettle'] }, KITCHENS)
  shown('without a stove every kitchen keeps to its own', facts(MAN), 'dinner', { appliances: ['kettle', 'microwave', 'oven', 'blender'] }, KITCHENS)
  shown('a kitchen with no dinner at all for someone asks another one', facts(MAN), 'dinner', { leaveOut: ['soy'] }, [['japanese'], ['japanese', 'thai'], ['thai']])
  shown('breakfast from two kitchens, without egg and milk', facts(WOMAN), 'breakfast', { kitchens: ['thai', 'british'], leaveOut: ['egg', 'milk'] })
  shown('a hidden food is on none of them', facts(MAN, { hidden: ['chicken_breast_raw', 'salmon_raw', 'egg'] }), 'lunch', { kitchens: ['japanese'] })
  const library = (name, meal, over) => ask(name, 'allFor', { plan: newPlan(MAN, over), facts: facts(MAN), meal })
  library('every dinner of two kitchens, with a stove only', 'dinner', { kitchens: ['thai', 'italian'], appliances: ['hob'] })
  library('every lunch of one kitchen', 'lunch', { kitchens: ['thai'] })
  library('every breakfast for a vegetarian', 'breakfast', { kitchens: ['british'], diet: 'vegetarian' })
  library('every snack that is pure', 'snack', { kitchens: ['pure'] })

  const handed = (name, given, steps, over, goals = facts(MAN)) => ask(name, 'serve', { plan: { ...newPlan(MAN, over), days: {} }, facts: goals, day: D[0], meal: 'dinner', ...given, steps })
  const onDay = (planned) => ({ plan: { ...newPlan(MAN), days: { [D[0]]: { dinner: planned } } } })
  handed('more couscous, the rest fitted, then the recipe as it stands', { dish: 'ME06' }, [{ hand: ['couscous_dry', 1] }, { hand: ['couscous_dry', 1] }, {}, { way: 'original' }, { hand: ['banana', 1] }])
  handed('no sardines: tuna, then none, and what is not there can not be moved', { dish: 'ME06' }, [{ instead: ['sardine_oil', 'tuna'] }, { off: 'tuna' }, { hand: ['tuna', 1] }, {}])
  handed('a scanned food with its label, and more of it', { dish: 'ME06' }, [{ instead: ['sardine_oil', SCANNED] }, { hand: [SCAN, 1] }, {}, { instead: [SCAN, 'tofu'] }])
  handed('a dish of the plan keeps its day and its reasons until it is taken for one meal', onDay(pan({ from: '2027-01-03', why: [{ kind: 'cook_twice', day: '2027-01-03' }, { kind: 'your_hand', food: 'tomato' }] })), [{ hand: ['tomato', 1] }, { hand: ['tomato', -1] }, {}])
  handed('a person\'s usual amount goes once they set it themselves', onDay(pan({ why: [{ kind: 'your_hand', food: 'tomato' }] })), [{ hand: ['tomato', -1] }])
  handed('plain chicken without milk, and its reason goes with it', { dish: 'RO103' }, [{ off: 'chicken_breast_cooked' }], { leaveOut: ['milk'] })
  handed('one pot for two', { dish: 'ME06', guest }, [])
  handed('one pot for two, plain chicken in it, with something next to it', { dish: 'RO103', guest: { ...guest, sex: 'male', kg: 95, goal: 'bulk', level: 'very' } }, [], { leaveOut: ['milk'], way: 'original' }, facts(BUILDER))
  ask('one step more and one less of every food', 'allByHand', { grams: [0.3, 7, 55, 130, 999] })
  const old = ['chickpeas_tin', 'sardine_oil', 'couscous_dry', 'tomato', 'olive_oil', 'nothing-known']
  ask('what stands in, for a dinner', 'standIns', { plan: newPlan(MAN), facts: facts(MAN), dish: 'ME06', foods: old })
  ask('for a vegan who hides tofu', 'standIns', { plan: newPlan(MAN, { diet: 'vegan', leaveOut: ['soy'] }), facts: facts(MAN, { hidden: ['tomato', 'lentils_tin'] }), dish: 'VB05', foods: ['chickpeas_tin', 'couscous_dry'] })
  ask('for a breakfast', 'standIns', { plan: newPlan(MAN), facts: facts(MAN), dish: 'AR178', foods: foodsOf('AR178').map(([key]) => key) })
  for (const [dish, key] of [['GB172', 'red_lentils_dry'], ['AR153', 'soy_mince_dry'], ['FR172', 'egg'], ['JP135', 'egg'], ['IT142', 'white_beans_dry'], ['BA139', 'white_beans_dry']]) ask(`nothing that stays raw in ${dish}`, 'standIns', { plan: newPlan(MAN), facts: facts(MAN), dish, foods: [key] })
  ask('beans for the beans that stand in for beans', 'standIns', { plan: newPlan(MAN), facts: facts(MAN), dish: 'IT142', swap: ['white_beans_dry', 'borlotti_dry'], foods: ['borlotti_dry', 'pasta_dry'] })
  const inThe = (...all) => all.map(([dish, ...swaps]) => ({ dish, swaps })), chicken = ['rot_breast', 'chicken_breast_raw']
  ask('what the steps leave raw', 'leftRaw', { plan: newPlan(MAN), facts: facts(MAN), plates: inThe(
    ['US101'], ['US101', chicken], ['US101', ['rot_breast', 'tofu']], ['US101', ['cabbage', 'cauliflower']], ['US101', ['rot_breast', SCANNED]], ['US101', ['rot_breast', SCANNED], [SCAN, 'chicken_breast_raw']],
    ['US111', chicken, ['rot_thigh', 'chicken_breast_raw']], ['US111', chicken, ['rot_thigh', 'chicken_leg_raw']],
    ...['shrimp_raw', 'chicken_leg_raw', 'chicken_leg_skin_raw', SCANNED].map((other) => ['PH118', ['chicken_breast_raw', other]]), ...['halibut_raw', 'pork_belly_raw', 'plant_mince'].map((other) => ['NO151', ['cod_raw', other]]),
    ...['tuna_raw', 'salmon_raw'].map((other) => ['ME06', ['sardine_oil', other]]), ['ME06', ['couscous_dry', 'rice_dry']], ...['tuna_raw', 'chicken_breast_raw'].map((other) => ['JP102', ['salmon_raw', other]]),
    ['GB172', ['red_lentils_dry', 'chickpea_dry']], ['IT142', ['white_beans_dry', 'borlotti_dry']]) })
  ask('what the steps leave raw with a stove only', 'leftRaw', { plan: newPlan(MAN, { appliances: ['hob'] }), facts: facts(MAN), plates: inThe(['US101', chicken], ['PH118', ['chicken_breast_raw', 'shrimp_raw']]) })
  ask('who may have which food on the plate', 'mayHold', { people: [...people, { kitchens: ['pure'] }], hidden: ['tomato'], foods: ['turkey_breast_raw', 'milk', 'tofu', 'lupin', 'tomato', 'egg', 'honey', 'tuna'] })
  const paste = (name, language, text) => ask(name, 'readRecipe', { language, text, serves: 2 })
  paste('a recipe in English', 'en', 'Satay noodles\n\nServes 2\nIngredients:\n- 200 g rice noodles\n- 6 tbsp satay sauce\n- 2 peppers, sliced\n1 tsp pepper\nSalt, pepper and paprika\n1 pinch of cinnamon\n200 ml water\n2 tbsp cashew butter\nSalt to taste\n\nMethod:\nBoil the noodles and mix everything well.')
  paste('a recipe in Romanian', 'ro', 'Supă de casă\n2 cepe\n1 lingură ulei\n500 g piept de pui\nsare după gust\n1 l apă\n3 linguri sos secret')
  paste('a recipe in Thai', 'th', 'ข้าวสาร 200 กรัม\nไข่ 2 ฟอง\nน้ำปลา 1 ช้อนโต๊ะ\nน้ำ 200 มล')
  for (const [language, page] of read('recipe-lines').pages) if (['en', 'ro', 'th'].includes(language)) paste(`a whole page: ${page.split('\n')[0]}`, language, page)
  paste('amounts', 'en', '1,000 g potatoes\n1.000 g carrots\n1 000 g flour\n1,5 kg onions\n2 x 200 g salmon fillets\n2 200 g cod fillets\n1 pack bacon\n1 loaf of bread\n1 jar olives\n1 pack butter (200 g)\nhandful of almonds\n10 cherry tomatoes\n240 g chickpeas, drained\n2 slices of bread\n2 or 3 leeks\n1 cup rice')
  paste('amounts in Romanian', 'ro', '1.000 g cartofi\n1 pachet unt (200 g)\n2 mâini de nuci\n1 legătură pătrunjel\n1,5 kg ceapă\n1 conservă de ton')
  const reopen = (name, language, foods, unknown) => ask(name, 'reopenRecipe', { language, foods, unknown, serves: 2 })
  reopen('a saved recipe keeps its lines at their foods', 'en', [['rice_dry', 200], ['egg', 110], ['bread', 100]], ['200 g rice with furikake', '6 tbsp satay sauce', 'buttered bread'])
  reopen('two lines of one food, one of them sure', 'en', [['olive_oil', 41]], ['1 tbsp olive oil or butter'])
  reopen('a saved recipe in Romanian', 'ro', [['butter', 50], ['walnut', 24]], ['50 g unt sau ulei', 'nuci tocate', '3 linguri sos secret'])
  reopen('a saved recipe in Thai', 'th', [['cashew', 20]], ['โรยด้วยเม็ดมะม่วงหิมพานต์'])
  // Not in Thai: the iPhone cuts three of its lines into other words than the browser does.
  for (const language of ['en', 'ro']) ask(`which food each line is, ${language}`, 'readLines', { language })

  const day = D[1], now = facts(MAN, { now: '14:00' }), lunch = (by) => ate(day, 'lunch', [], { kcal: 674 * by, protein: 49 * by, carbs: 77 * by, fat: 19 * by })
  ask('after a bigger lunch', 'bend', { plan: small, day, eaten: [lunch(1.5)], facts: now })
  ask('after a small lunch', 'bend', { plan: small, day, eaten: [lunch(0.4)], facts: now })
  ask('a little more moves nothing', 'bend', { plan: small, day, eaten: [lunch(1.1)], facts: now })
  const change = (name, planned, steps, given = {}, over = {}) => ask(name, 'change', { plan: { ...newPlan(MAN, over), days: { [day]: { dinner: planned } } }, day, meal: 'dinner', steps, facts: facts(MAN, given) })
  const couscous = plate('ME06', COUSCOUS)
  change('fit the rest', plate('ME06', [...COUSCOUS.slice(0, 1), ['sardine_oil', 60], ...COUSCOUS.slice(2)], { hand: ['sardine_oil'] }), [{}])
  change('no sardines: tuna, and it stays tuna', couscous, [{ instead: ['sardine_oil', 'tuna'] }, { goal: BIG }, { goal: SMALL }, { way: 'original' }, { way: 'tailored' }])
  change('tuna, then tofu, then sardines again', couscous, [{ instead: ['sardine_oil', 'tuna'] }, { instead: ['tuna', 'tofu'] }, { instead: ['pepper', 'tuna'] }, { instead: ['tofu', 'sardine_oil'] }])
  change('no chickpeas at all', couscous, [{ off: 'chickpeas_tin' }, { goal: BIG }, { way: 'original' }, { instead: ['tomato', 'chickpeas_tin'] }, { off: 'chickpeas_tin' }])
  change('something else next to it', plate('ME06', [...COUSCOUS, ['apple', 150]], { sides: ['apple'] }), [{ instead: ['apple', 'orange'] }, { goal: BIG }, { goal: SMALL }, { way: 'original' }, { off: 'orange' }])
  change('150 g of chickpeas set by hand, and no sardines', plate('ME06', COUSCOUS.map(([key, grams]) => [key, key === 'chickpeas_tin' ? 150 : grams]), { hand: ['chickpeas_tin'] }), [{ instead: ['sardine_oil', 'tuna'] }, { goal: SMALL }, {}])
  change('less salt, but not what was set by hand', plate('TH08', shared.dishes.find(({ id }) => id === 'TH08').foods, { hand: ['soy_sauce_low'], why: [{ kind: 'less_salt' }, { kind: 'leftover', food: 'cucumber', grams: 100, day: D[0] }] }), [{}, { goal: BIG }, { off: 'cucumber' }])
  const roast = plate('RO103', shared.dishes.find(({ id }) => id === 'RO103').foods), noMustard = { leaveOut: ['mustard'] }
  change('plain chicken for someone without mustard, then tuna', roast, [{}, { goal: BIG }, { instead: ['chicken_breast_cooked', 'tuna'] }, { goal: SMALL }], {}, noMustard)
  change('tuna for the bought chicken, and mustard left out since then', { ...roast, foods: roast.foods.map(([key, grams]) => key === 'rotisserie_all' ? ['tuna', 160] : [key, grams]), instead: { rotisserie_all: 'tuna' }, mine: true }, [{}, { goal: BIG }], {}, noMustard)
  ask('plain chicken tonight, and why', 'tonight', { plan: { ...newPlan(MAN, { stop: 1, kitchens: ['romanian'], ...noMustard }), days: { [day]: { dinner: plate('ME06', COUSCOUS) } } }, day, meal: 'dinner', stop: 0, facts: now }, 'roast')
  const swapped = { ...small, days: { ...small.days, [day]: { ...small.days[day], dinner: { ...couscous, foods: COUSCOUS.map(([key, grams]) => key === 'sardine_oil' ? ['tuna', 100] : [key, grams]), instead: { sardine_oil: 'tuna' }, mine: true } } } }
  ask('no sardines, then a bigger lunch', 'bend', { plan: swapped, day, eaten: [lunch(1.5)], facts: now })
  ask('almost no cooking tonight', 'tonight', { plan: small, day, meal: 'dinner', stop: 0, facts: now })
  const borrowed = { ...newPlan(MAN, { stop: 1, kitchens: ['thai', 'italian'] }), days: { [day]: { dinner: plate('IN145', foodsOf('IN145')) } } }
  for (const stop of [0, 2, 3]) ask(`from a dish of another kitchen back to the chosen ones, stop ${stop}`, 'tonight', { plan: borrowed, day, meal: 'dinner', stop, facts: now })
  ask('a short night', 'tonight', { plan: small, day, meal: 'dinner', stop: 0, facts: now, because: { kind: 'short_night', minutes: 40 } })
  ask('the best three to swap to', 'alternatives', { plan: small, day, meal: 'dinner', facts: now, first: 3 })
  ask('what lacks a tool comes after everything that can be cooked', 'alternatives', { plan: { ...small, answers: { ...small.answers, appliances: ['hob'] } }, day, meal: 'dinner', facts: now, first: 60 })

  const pure = newPlan(MAN, { stop: 1, kitchens: ['pure'] })
  ask('dishes that are pure', 'isPure', { dishes: ['FR18', 'VB05', 'DE135'] }, 'pure')
  ask('olive oil in a Pure kitchen', 'dishFor', { dish: 'TH08', answers: who({ kitchens: ['pure'] }) }, 'wok')
  books.wok = { foods: Object.fromEntries(shared.dishes.find(({ id }) => id === 'TH08').foods.map(([key]) => key).filter((key) => key !== 'oil').concat('olive_oil').map((key) => [key, { pure: true }])) }
  books.lupin = { kitchens: [{ ...shared.kitchens.find(({ id }) => id === 'mediterranean'), sides: ['lupin', 'apple'] }] }
  ask('no lupin next to a dish either', 'sidesFor', { dish: 'ME06', answers: who({ leaveOut: ['peanut'] }), hidden: [] }, 'lupin')
  ask('next to a Pure dish', 'sidesFor', { dish: 'FR18', answers: who({ kitchens: ['pure'] }), hidden: [] }, 'pure')
  ask('Recommend me: surprise me', 'recommend', { plan: pure, day, meal: 'dinner', seen: [], facts: now }, 'pure')
  ask('Recommend me: grill, and nothing after it', 'recommend', { plan: pure, day, meal: 'dinner', mood: 'grill', seen: ['BA121'], facts: now }, 'pure')
  ask('Recommend me: another one, from another stop', 'recommend', { plan: pure, day, meal: 'dinner', seen: ['FR18', 'BA121', 'AR122'], facts: now }, 'pure')
  ask('Recommend me: a snack', 'recommend', { plan: pure, day, meal: 'snack', mood: 'savoury', seen: [], facts: now }, 'pure')
  ask('Recommend me: half a tin first', 'recommend', { plan: { ...newPlan(MAN, { stop: 0 }), days: { [D[0]]: { dinner: plate('ME06', [['chickpeas_tin', 120]]) } } }, day, meal: 'dinner', seen: [], facts: now }, 'packs')
  return all
}

export function write() {
  const cases = questions().map((each) => ({ ...each, out: run(each, books) })), line = JSON.stringify
  const about = 'Written by tools/cookbook/cases.mjs, never by hand. Each case calls one function of the engine with the shared cookbook, or with one of the books here, which is the shared cookbook with a few things set. Numbers may differ by 0.001.'
  return `{\n"about": ${line(about)},\n"books": {\n${Object.entries(books).map(([name, book]) => `  ${line(name)}: ${line(book)}`).join(',\n')}\n},\n"cases": [\n${cases.map(({ name, call, book, in: given, out }) =>
    `{ "name": ${line(name)}, "call": ${line(call)},${book ? ` "book": ${line(book)},` : ''}\n  "in": ${line(given)},\n  "out": ${line(out ?? null)} }`).join(',\n')}\n]\n}\n`
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const text = write()
  writeFileSync(file, text)
  console.log(JSON.parse(text).cases.length, 'cases,', Math.round(text.length / 1024), 'KB')
}
