import { composerItemFromSelection, type ComposerFoodItem, type FoodRecord } from '../food.ts'
import { mayEat, sidesFor } from './eater.ts'
import { goalOf, type PlanFacts } from './goal.ts'
import { guestDay } from './guest.ts'
import { inOrder } from './numbers.ts'
import { miss, replaceFood, servePlate, sharePlate, totals, verdict, type Amount, type OtherFood } from './plate.ts'
import { intoPlan, kindOf, kitchensAround, putInstead, setTable, suits, takeOff, weighAgain, type Table } from './table.ts'
import { heatOf, lacks } from './tools.ts'
import { ANYTHING, type Cookbook, type CookbookDish, type CookbookFood, type Goal, type Guest, type Hit, type PlanMeal, type PlannedDish, type PlanReason, type Stop, type Way } from './types.ts'

/** What stands on the plate, for whom it is weighed, and what a hand may change on it. */

/** Someone else in the form the engine knows. The training, the meals eaten and the target of this person are not theirs. */
export const guestFacts = (guest: Guest, { meals, hidden, now }: PlanFacts): PlanFacts => ({
  goal: guestDay(guest), lowest: guest.sex === 'female' ? 1200 : 1500, meals, now, hidden,
})

/** The best fit of a few likely ones. Weighing takes some milliseconds a dish, so the plain recipe sorts them first. */
function bestOf(dishes: readonly CookbookDish[], goal: Goal, table: Table): CookbookDish | undefined {
  const near = dishes.map((dish) => ({ dish, away: miss(servePlate(dish, goal, { way: 'original', sides: [], book: table.book }).totals, goal) }))
    .sort((a, b) => a.away - b.away || inOrder(a.dish.id, b.dish.id)).slice(0, 6)
  let best: CookbookDish | undefined, hit = 3
  for (const { dish } of near) {
    const now = table.serve(dish, goal).hit
    if (now < hit) { best = dish; hit = now }
    if (!hit) break
  }
  return best
}

export type Shown = { dish: CookbookDish; /** Not from the first kitchen, because that one has nothing here. */ from?: string }

/** The main dinner of a place (`thai-1`), the second one for whoever cannot eat it (`thai-1v`), any other dish with a photo, the
 * rest. Dishes of other kitchens are Pure as well, but Pure has dinners of its own. */
const rankOf = ({ kitchen, stop, photo }: CookbookDish, kitchens: readonly string[]): number => {
  const place = kitchens.includes(kitchen) ? [`${kitchen}-${stop}`, `${kitchen}-${stop}v`].indexOf(photo ?? '') : -1
  return place >= 0 ? place : photo ? 2 : 3
}

/** What keeps someone from cooking it now: a missing tool, or else hours of waiting. Only a breakfast may stand overnight. */
const hurdle = (dish: CookbookDish): number => lacks(dish) + (dish.wait >= 300 && dish.meal !== 'breakfast' ? 0.5 : 0)

/** The dish of this stop, and a kitchen keeps to its own: what the tools at home can cook, then what lacks one, then the nearest
 * stop with a dish for this person. Only when the chosen kitchens have nothing at all for them does another one stand in. */
export function dishAt(table: Table, day: string, meal: PlanMeal, stop: Stop): Shown | null {
  const goal = goalOf(day, meal, table.facts), kind = kindOf(meal, table.facts.meals.map((each) => each.meal)), all = table.listed.filter((dish) => suits(dish, kind))
  const [chosen, region, others] = kitchensAround(table.plan.answers, table.book), stops = ([0, 1, 2, 3] as Stop[]).sort((a, b) => Math.abs(a - stop) - Math.abs(b - stop) || a - b)
  for (const near of [chosen.map((kitchen) => [kitchen]), [region], [others]]) for (const at of stops) for (const kitchens of near) {
    const here = all.filter((dish) => dish.stop === at && kitchens.some((kitchen) => table.isOf(dish, kitchen))), fewest = Math.min(...here.map(hurdle))
    const found = here.filter((dish) => hurdle(dish) === fewest), highest = Math.min(...found.map((dish) => rankOf(dish, kitchens)))
    const first = found.filter((dish) => rankOf(dish, kitchens) === highest), dish = first.length === 1 ? first[0] : bestOf(first, goal, table)
    if (dish) return kitchens[0] === chosen[0] ? { dish } : { dish, from: dish.kitchen }
  }
  return null
}

/** The library: every dish of the chosen kitchens for this meal, the simplest stop first. Inside a stop what the tools at home can
 * cook comes first, then what is made for this very meal, because lunch and dinner share their dishes. */
export function allFor(table: Table, meal: PlanMeal): CookbookDish[] {
  const [chosen] = kitchensAround(table.plan.answers, table.book), kind = kindOf(meal, table.facts.meals.map((each) => each.meal))
  const other = (dish: CookbookDish) => Number(dish.meal !== meal)
  return table.listed.filter((dish) => dish.kitchen !== 'own' && suits(dish, kind) && chosen.some((kitchen) => table.isOf(dish, kitchen)))
    .sort((a, b) => a.stop - b.stop || hurdle(a) - hurdle(b) || other(a) - other(b) || b.score - a.score || inOrder(a.id, b.id))
}

export type Serving = {
  dish: CookbookDish
  /** The cookbook, and the foods a search or a scan added to it. */
  book: Cookbook
  goal: Goal
  /** The way it goes into a plan, with everything a hand and the app changed on it. The whole pot when it is for two: `goal` and
   * `totals` then belong to the person themselves. */
  planned: PlannedDish
  totals: Goal
  hit: Hit
  /** One pot for two, in the shares they take from it. */
  pot?: { mine: Amount[]; theirs: Amount[] }
}

function onPlate(planned: PlannedDish, { dish, book, goal }: Pick<Serving, 'dish' | 'book' | 'goal'>): Serving {
  const sum = totals(planned.foods, book)
  return { dish, book, goal, planned, totals: sum, hit: verdict(sum, goal) }
}

/** Weighs a dish for whoever `table` is set for, or for that person and `guest` from one pot. */
export function serve(table: Table, dish: CookbookDish, day: string, meal: PlanMeal, guest?: PlanFacts): Serving {
  const { book, plan: { answers: { way } }, facts } = table, goal = goalOf(day, meal, facts)
  if (!guest) {
    const plate = table.serve(dish, goal)
    return onPlate(intoPlan(dish, plate, way, plate.learned.map((food) => ({ kind: 'your_hand', food })), table), { dish, goal, book })
  }
  const pot = sharePlate(dish, [goal, goalOf(day, meal, guest)], { way, sides: besides(table, dish), book }), [mine, theirs] = pot.shares
  return {
    dish, book, goal, planned: intoPlan(dish, pot, way, [], table), totals: mine.totals, hit: Math.max(mine.hit, theirs.hit) as Hit,
    pot: { mine: mine.foods, theirs: theirs.foods },
  }
}

/** A dish of the plan with the grams it has there. For someone else `serve` weighs its `changedDish`. */
export function servePlanned(table: Table, dish: CookbookDish, planned: PlannedDish, day: string, meal: PlanMeal): Serving {
  return onPlate(planned, { dish, goal: goalOf(day, meal, table.facts), book: table.book })
}

const OF_THE_PLATE: readonly PlanReason['kind'][] = ['plain_chicken', 'your_hand', 'less_salt']
/** For this one meal of the plan. "Only for tonight" would be wrong under Thursday's lunch. */
export const forTonight = ({ planned: { from: _, box: _box, why = [], ...planned } }: Serving, isTonight = true): PlannedDish => {
  const now: PlanReason[] = [...(isTonight ? [{ kind: 'tonight_only' } as const] : []), ...why.filter(({ kind }) => OF_THE_PLATE.includes(kind))]
  return { ...planned, mine: true, ...(now.length && { why: now }) }
}

export const besides = (table: Table, dish: CookbookDish): string[] =>
  sidesFor(dish, table.plan.answers, new Set([...table.facts.hidden ?? [], ...table.away]), table.book)

const stepOf = (food: CookbookFood, grams: number) => food.whole && food.unitGrams && grams >= food.unitGrams * 0.7 ? food.unitGrams : food.step

/** One step more or less of one food. Nothing else moves until "Fit the rest". Null when there is no step left. */
export function setByHand(serving: Serving, key: string, direction: 1 | -1): Serving | null {
  const { planned: { foods, hand = [], why = [], ...planned }, book } = serving, food = book.foods[key], was = foods.find(([each]) => each === key)?.[1]
  if (!food || was === undefined) return null
  const step = stepOf(food, was), grams = Math.min(food.max, Math.max(step, Math.round(was / step + direction) * step))
  if (grams === was) return null
  const still = why.filter((each) => each.kind !== 'your_hand' || each.food !== key)
  return onPlate({
    ...planned, foods: foods.map(([each, now]) => [each, each === key ? grams : now]), hand: [...new Set([...hand, key])], ...(still.length && { why: still }),
  }, serving)
}

/** A scanned food is not in the cookbook the table was set with. */
const tableFor = ({ book }: Serving, table: Table): Table => book === table.book ? table : setTable(table.plan, table.facts, book)

/** "Fit the rest", and the same dish worked out the other way. What the person set stays. */
export const fitAgain = (serving: Serving, table: Table, way: Way = 'tailored'): Serving =>
  onPlate(weighAgain({ ...serving.planned, way }, serving.goal, null, tableFor(serving, table)), serving)

/** "I don't have this" and nothing takes its place. */
export const leaveOut = (serving: Serving, key: string, table: Table): Serving =>
  onPlate(takeOff(serving.planned, key, serving.goal, tableFor(serving, table)), serving)

/** "I don't have this" and another food takes its place, one of the cookbook or one from the search or a scan. */
export function takeInstead(serving: Serving, key: string, other: string | OtherFood, table: Table): Serving {
  const { foods } = replaceFood(serving.dish, key, other, serving.book)
  const next = foods === serving.book.foods ? serving : { ...serving, book: { ...serving.book, foods } }
  return onPlate(putInstead(next.planned, key, typeof other === 'string' ? other : other.key, next.goal, tableFor(next, table)), next)
}

const SORTS = ['fish', 'crustacean', 'mollusc', 'beef', 'pork', 'meat', 'egg', 'milk', 'soy', 'nuts', 'fruit', 'flour']
const sortOf = (food: CookbookFood) => SORTS.find((tag) => food.tags.includes(tag))

/** Whether this person eats a food. A meal with another one in it is taken out of the plan again. */
export const mayHold = (key: string, { plan, book }: Table, hidden: ReadonlySet<string> = new Set()): boolean =>
  mayEat({ id: 'own:', kitchen: 'own', stop: 0, score: 0, work: 0, wait: 0, serves: 1, meal: 'dinner', foods: [[key, 1]], contains: [] }, plan.answers, hidden, book)

/** Foods that do the same work, the ones most dishes use first: fish for fish, rice for rice, and a ready one where nothing is cooked.
 * Never one the dish would leave raw: rice needs more than the hot water of couscous, and dry beans a night in water. */
export function standIns({ dish, book, planned: { foods, instead = {} } }: Serving, key: string, table: Table): string[] {
  const old = book.foods[key]
  if (!old) return []
  const light = (each: CookbookDish) => each.meal === 'breakfast' || each.meal === 'snack'
  const used = new Map<string, { often: number; grams: number; dishes: number }>()
  for (const each of table.book.dishes) if (light(each) === light(dish)) for (const [food, grams] of each.foods) {
    const seen = used.get(food) ?? { often: 0, grams: 0, dishes: 0 }
    used.set(food, { often: seen.often + (each.kitchen === dish.kitchen ? 6 : 1), grams: seen.grams + grams, dishes: seen.dishes + 1 })
  }
  const named = Object.keys(instead).find((each) => instead[each] === key) ?? key
  const portion = (food: string) => { const seen = used.get(food); return seen ? seen.grams / seen.dishes : old.max / 2 }
  const cold = (food: CookbookFood) => food.state !== 'raw' && food.state !== 'dry', worth = (food: CookbookFood) => old.kind === 'protein' ? food.protein : food.kcal
  const apart = (a: number, b: number) => Math.abs(Math.log((a + 1) / (b + 1)))
  const away = (each: string, food: CookbookFood) => (food.family && food.family === old.family ? 0 : sortOf(food) === sortOf(old) ? 1 : 3)
    + (food.state === old.state ? 0 : cold(old) && !cold(food) ? 4 : 1) + apart(worth(food), worth(old)) + 1.5 * apart(portion(each), portion(key))
    - Math.min(1.5, used.get(each)!.often / 40)
  const on = new Set(foods.map(([each]) => each)), hidden = new Set([...table.facts.hidden ?? [], ...table.away])
  const offers: string[] = [], nearest = Object.entries(table.book.foods)
    .filter(([each, food]) => each !== key && !on.has(each) && food.kind === old.kind && used.has(each) && mayHold(each, table, hidden))
    .map(([each, food]) => ({ each, away: away(each, food) })).sort((a, b) => a.away - b.away || inOrder(a.each, b.each))
  for (const { each } of nearest) if (offers.length < 5 && isDone(each, named, dish, book, table)) offers.push(each)
  return offers
}

/** Whether the dish cooks a food in the place of `named` as long as most dishes that use it. One that no dish uses needs as long as
 * half of its sort. Raw fish that is eaten raw elsewhere still needs heat in a dish that is not. */
function isDone(food: string, named: string, dish: CookbookDish, book: Cookbook, table: Table): boolean {
  const steps = dish.steps ?? book.steps[dish.id], { state, kind } = book.foods[food], sort = sortOf(book.foods[food])
  if (!steps || !['raw', 'dry'].includes(state)) return true
  const heatsOf = (isLike: (key: string, food?: CookbookFood) => boolean) => table.book.dishes.flatMap((each) =>
    each.foods.filter(([key]) => isLike(key, book.foods[key])).map(([key]) => heatOf(key, book.steps[each.id] ?? [], book)))
  const own = heatsOf((key) => key === food), heats = own.length ? own : heatsOf((_, other) => other?.state === state && other.kind === kind && sortOf(other) === sort)
  const usual = heats.map(({ minutes }) => minutes).sort((a, b) => a - b)[heats.length >> (own.length ? 2 : 1)] ?? 1
  const least = state === 'raw' && kind === 'protein' && !dish.raw ? Math.max(1, usual) : usual, gets = heatOf(named, steps, book)
  return gets.minutes >= least && (gets.isSoaked || heats.filter(({ isSoaked }) => isSoaked).length * 2 <= heats.length)
}

/** What a person put into the dish by hand although its steps would leave it raw. Vegetables may stay raw. A food nobody knows
 * counts where meat, fish or something like it is only warmed. */
export function leftRaw({ dish, book, planned: { foods, instead = {} } }: Serving, table: Table): string[] {
  const steps = dish.steps ?? book.steps[dish.id]
  return !steps ? [] : [...new Set(Object.entries(instead).filter(([named, food]) => {
    const { kind, tags } = book.foods[food] ?? {}, on = foods.some(([each]) => each === food)
    if (!on || !kind || kind === 'veg' || kind === 'taste') return false
    if (ANYTHING.every((tag) => tags.includes(tag))) return book.foods[named]?.kind === 'protein' && !heatOf(named, steps, book).minutes
    return !isDone(food, named, dish, book, table)
  }).map(([, food]) => food))].sort(inOrder)
}

/** The state a shop's food is weighed in, as in the rows of the cookbook on the server. */
const STATES = { raw: 'as_sold', ready: 'as_sold', dry: 'dry', cooked: 'cooked', drained: 'drained' } as const

/** The row of a cookbook food as the server holds it (supabase/migrations/20261231102000), so a dish is logged like any other. */
export function foodRow(key: string, food: CookbookFood, name: string): FoodRecord {
  return {
    id: food.id, owner_user_id: null, name, names_i18n: {}, brand: null, barcode: null, source: 'apex_cache', provider_product_id: `fitr-kitchen:${key}`,
    external_image_url: null, package_quantity: null, nutrition_basis: 'per_100g', preparation_state: STATES[food.state],
    kcal_100: food.kcal, protein_100: food.protein, carbs_100: food.carbs, fat_100: food.fat, fibre_100: food.fibre, sugar_100: food.sugar ?? null,
    saturated_fat_100: food.saturated ?? null, salt_100: food.salt, water_ml_100: null, serving_amount: null, serving_unit: null,
    serving_grams_or_ml: null, piece_grams_or_ml: null, provider_updated_at: null,
    confidence: food.source.startsWith('Estimate ') ? 'complete' : 'provider_verified', created_at: '2020-01-01T00:00:00Z', updated_at: '2020-01-01T00:00:00Z',
  }
}

/** A food from the search or a scan, as something a dish can be weighed with. Null when its label is not complete. */
export function otherFood(row: FoodRecord): OtherFood | null {
  const { kcal_100: kcal, protein_100: protein, carbs_100: carbs, fat_100: fat } = row
  if (row.nutrition_basis !== 'per_100g' || kcal == null || protein == null || carbs == null || fat == null) return null
  return { key: row.id.toLowerCase(), food: {
    id: row.id, kcal, protein, carbs, fat, salt: row.salt_100 ?? 0, fibre: row.fibre_100 ?? 0, sugar: row.sugar_100 ?? undefined, saturated: row.saturated_fat_100 ?? undefined, source: row.source,
  } }
}

export const mealItems = (foods: readonly Amount[], rowOf: (key: string) => FoodRecord): ComposerFoodItem[] =>
  foods.map(([key, grams], index) => composerItemFromSelection({ food: rowOf(key), quantity: grams, unit: 'g' }, index))
