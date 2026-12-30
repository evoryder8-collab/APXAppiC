import { composerItemFromSelection, type ComposerFoodItem, type FoodRecord } from '../food.ts'
import { mayEat, sidesFor } from './eater.ts'
import { goalOf, type PlanFacts } from './goal.ts'
import { guestDay } from './guest.ts'
import { inOrder } from './numbers.ts'
import { miss, replaceFood, servePlate, sharePlate, totals, verdict, type Amount, type OtherFood } from './plate.ts'
import { chickenWhy, intoPlan, kindOf, kitchensAround, putInstead, setTable, suits, takeOff, weighAgain, type Table } from './table.ts'
import { lacks } from './tools.ts'
import type { Cookbook, CookbookDish, CookbookFood, Goal, Guest, Hit, PlanMeal, PlannedDish, PlanReason, Stop, Way } from './types.ts'

/** What stands on the plate, for whom it is weighed, and what a hand may change on it. */

/** Someone else in the form the engine knows. The training, the meals eaten and the target of this person are not theirs. */
export const guestFacts = (guest: Guest, { meals, hidden, now }: PlanFacts): PlanFacts => ({
  goal: guestDay(guest), lowest: guest.sex === 'female' ? 1200 : 1500, meals, now, hidden,
})

const listedAt = (table: Table, meal: PlanMeal, stop: Stop): CookbookDish[] => {
  const kind = kindOf(meal, table.facts.meals.map((each) => each.meal))
  return table.listed.filter((dish) => dish.stop === stop && suits(dish, kind))
}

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

/** The dish of this stop: the highest rank this person may eat in this kitchen, then the next kitchens. One that lacks a tool comes
 * only when nobody has one that can be cooked. */
export function dishAt(table: Table, day: string, meal: PlanMeal, stop: Stop): Shown | null {
  const goal = goalOf(day, meal, table.facts), all = listedAt(table, meal, stop), [chosen, region, others] = kitchensAround(table.plan.answers, table.book)
  for (const missing of [...new Set(all.map(lacks))].sort((a, b) => a - b)) {
    const here = all.filter((dish) => lacks(dish) === missing)
    for (const kitchens of [...chosen.map((kitchen) => [kitchen]), region, others]) {
      const found = here.filter((dish) => kitchens.some((kitchen) => table.isOf(dish, kitchen))), highest = Math.min(...found.map((dish) => rankOf(dish, kitchens)))
      const first = found.filter((dish) => rankOf(dish, kitchens) === highest), dish = first.length === 1 ? first[0] : bestOf(first, goal, table)
      if (dish) return kitchens[0] === chosen[0] ? { dish } : { dish, from: dish.kitchen }
    }
  }
  return null
}

/** Every other dish of the chosen kitchens at this stop, with the meal it is for. What the tools at home can cook comes first. */
export function moreAt(table: Table, stop: Stop, not: string): { dish: CookbookDish; meal: 'breakfast' | 'main' | 'snack' }[] {
  const [chosen] = kitchensAround(table.plan.answers, table.book), on = table.facts.meals.map((each) => each.meal)
  const place = (dish: CookbookDish) => chosen.findIndex((kitchen) => table.isOf(dish, kitchen))
  return table.listed.filter((dish) => dish.stop === stop && dish.id !== not && dish.kitchen !== 'own' && place(dish) >= 0
    && (dish.meal === 'lunch' || dish.meal === 'dinner' || on.includes(dish.meal)))
    .sort((a, b) => lacks(a) - lacks(b) || place(a) - place(b) || b.score - a.score || inOrder(a.id, b.id))
    .map((dish) => ({ dish, meal: dish.meal === 'breakfast' || dish.meal === 'snack' ? dish.meal : 'main' }))
}

export type Serving = {
  dish: CookbookDish
  /** The cookbook, and the foods a search or a scan added to it. */
  book: Cookbook
  goal: Goal
  way: Way
  foods: Amount[]
  sides: string[]
  totals: Goal
  hit: Hit
  /** Foods whose grams the person set. One that is missing from `foods` was taken off. */
  hand: string[]
  /** Old food to new food, for the steps too. */
  instead: Record<string, string>
  /** What the app did to the plate, in reasons of the plan: the person's usual amounts, less of a salty sauce, plain chicken. */
  why: PlanReason[]
  /** Foods that follow the person's usual amount. */
  learned: string[]
  /** One pot for two: `foods` is the whole pot, and `goal`, `totals` belong to the first one. */
  pot?: { mine: Amount[]; theirs: Amount[] }
}

/** A dish of a plan, as it stands on the plate. */
function onPlate(planned: PlannedDish, dish: CookbookDish, goal: Goal, book: Cookbook): Serving {
  const { foods, sides = [], way, hand = [], instead = {}, why = [] } = planned, sum = totals(foods, book)
  const learned = why.flatMap((each) => each.kind === 'your_hand' ? [each.food] : [])
  return { dish, book, goal, way, foods, sides, totals: sum, hit: verdict(sum, goal), hand, instead, why, learned }
}

const planned = ({ dish, foods, sides, way, hand, instead, why }: Serving): PlannedDish => ({
  dish: dish.id, foods, ...(sides.length && { sides }), way, ...(hand.length && { hand }), ...(Object.keys(instead).length && { instead }), ...(why.length && { why }),
})

/** Weighs a dish for whoever `table` is set for, or for that person and `guest` from one pot. */
export function serve(table: Table, dish: CookbookDish, day: string, meal: PlanMeal, guest?: PlanFacts): Serving {
  const { book, plan: { answers: { way } }, facts } = table, goal = goalOf(day, meal, facts)
  if (!guest) {
    const plate = table.serve(dish, goal)
    return onPlate(intoPlan(dish, plate, way, plate.learned.map((food) => ({ kind: 'your_hand', food })), table), dish, goal, book)
  }
  const { shares, foods, sides } = sharePlate(dish, [goal, goalOf(day, meal, guest)], { way, sides: besides(table, dish), book })
  const hit = Math.max(...shares.map((share) => share.hit)) as Hit
  return {
    dish, book, goal, way, foods, sides, totals: shares[0].totals, hit, hand: [], instead: dish.instead ?? {}, why: chickenWhy(dish.id, foods, table), learned: [],
    pot: { mine: shares[0].foods, theirs: shares[1].foods },
  }
}

/** A dish of the plan with the grams it has there. For someone else `serve` weighs its `changedDish`. */
export function servePlanned(table: Table, dish: CookbookDish, planned: PlannedDish, day: string, meal: PlanMeal): Serving {
  return onPlate(planned, dish, goalOf(day, meal, table.facts), table.book)
}

const OF_THE_PLATE: readonly PlanReason['kind'][] = ['plain_chicken', 'your_hand', 'less_salt']
/** For this one meal of the plan. "Only for tonight" would be wrong under Thursday's lunch. */
export const forTonight = (serving: Serving, isTonight = true): PlannedDish => {
  const why = serving.why.filter(({ kind }) => OF_THE_PLATE.includes(kind))
  return { ...planned({ ...serving, why: isTonight ? [{ kind: 'tonight_only' }, ...why] : why }), mine: true }
}

export const besides = (table: Table, dish: CookbookDish): string[] =>
  sidesFor(dish, table.plan.answers, new Set([...table.facts.hidden ?? [], ...table.away]), table.book)

const stepOf = (food: CookbookFood, grams: number) => food.whole && food.unitGrams && grams >= food.unitGrams * 0.7 ? food.unitGrams : food.step

/** One step more or less of one food. Nothing else moves until "Fit the rest". Null when there is no step left. */
export function setByHand(serving: Serving, key: string, direction: 1 | -1): Serving | null {
  const food = serving.book.foods[key], was = serving.foods.find(([each]) => each === key)?.[1] ?? 0, step = stepOf(food, was)
  const grams = Math.min(food.max, Math.max(step, Math.round(was / step + direction) * step))
  if (grams === was) return null
  return changed({
    ...serving, foods: serving.foods.map(([each, now]): Amount => [each, each === key ? grams : now]), hand: [...new Set([...serving.hand, key])],
    why: serving.why.filter((why) => why.kind !== 'your_hand' || why.food !== key),
  })
}

const changed = (serving: Serving, now = planned(serving)): Serving => onPlate(now, serving.dish, serving.goal, serving.book)
/** A scanned food is not in the cookbook the table was set with. */
const tableFor = ({ book }: Serving, table: Table): Table => book === table.book ? table : setTable(table.plan, table.facts, book)

/** "Fit the rest", and the same dish worked out the other way. What the person set stays. */
export const fitAgain = (serving: Serving, table: Table, way: Way = 'tailored'): Serving =>
  changed(serving, weighAgain({ ...planned(serving), way }, serving.goal, null, tableFor(serving, table)))

/** "I don't have this" and nothing takes its place. */
export const leaveOut = (serving: Serving, key: string, table: Table): Serving =>
  changed(serving, takeOff(planned(serving), key, serving.goal, tableFor(serving, table)))

/** "I don't have this" and another food takes its place, one of the cookbook or one from the search or a scan. */
export function takeInstead(serving: Serving, key: string, other: string | OtherFood, table: Table): Serving {
  const { foods } = replaceFood(serving.dish, key, other, serving.book)
  const next = foods === serving.book.foods ? serving : { ...serving, book: { ...serving.book, foods } }
  return changed(next, putInstead(planned(next), key, typeof other === 'string' ? other : other.key, next.goal, tableFor(next, table)))
}

const SORTS = ['fish', 'crustacean', 'mollusc', 'beef', 'pork', 'meat', 'egg', 'milk', 'soy', 'nuts', 'fruit']
const sortOf = (food: CookbookFood) => SORTS.find((tag) => food.tags.includes(tag))

/** Whether this person eats a food. A meal with another one in it is taken out of the plan again. */
export const mayHold = (key: string, { plan, book }: Table, hidden: ReadonlySet<string> = new Set()): boolean =>
  mayEat({ id: 'own:', kitchen: 'own', stop: 0, score: 0, work: 0, wait: 0, serves: 1, meal: 'dinner', foods: [[key, 1]], contains: [] }, plan.answers, hidden, book)

/** Foods that do the same work, the ones most dishes use first: fish for fish, rice for rice, and a ready one where nothing is cooked. */
export function standIns({ dish, book, foods }: Pick<Serving, 'dish' | 'book' | 'foods'>, key: string, table: Table): string[] {
  const old = book.foods[key]
  if (!old) return []
  const light = (each: CookbookDish) => each.meal === 'breakfast' || each.meal === 'snack'
  const used = new Map<string, { often: number; grams: number; dishes: number }>()
  for (const each of table.book.dishes) if (light(each) === light(dish)) for (const [food, grams] of each.foods) {
    const seen = used.get(food) ?? { often: 0, grams: 0, dishes: 0 }
    used.set(food, { often: seen.often + (each.kitchen === dish.kitchen ? 6 : 1), grams: seen.grams + grams, dishes: seen.dishes + 1 })
  }
  const portion = (food: string) => { const seen = used.get(food); return seen ? seen.grams / seen.dishes : old.max / 2 }
  const cold = (food: CookbookFood) => food.state !== 'raw' && food.state !== 'dry', worth = (food: CookbookFood) => old.kind === 'protein' ? food.protein : food.kcal
  const apart = (a: number, b: number) => Math.abs(Math.log((a + 1) / (b + 1)))
  const away = (each: string, food: CookbookFood) => (food.family && food.family === old.family ? 0 : sortOf(food) === sortOf(old) ? 1 : 3)
    + (food.state === old.state ? 0 : cold(old) && !cold(food) ? 4 : 1) + apart(worth(food), worth(old)) + 1.5 * apart(portion(each), portion(key))
    - Math.min(1.5, used.get(each)!.often / 40)
  const on = new Set(foods.map(([each]) => each)), hidden = new Set([...table.facts.hidden ?? [], ...table.away])
  return Object.entries(table.book.foods)
    .filter(([each, food]) => each !== key && !on.has(each) && food.kind === old.kind && used.has(each) && mayHold(each, table, hidden))
    .map(([each, food]) => ({ each, away: away(each, food) })).sort((a, b) => a.away - b.away || inOrder(a.each, b.each)).slice(0, 5).map(({ each }) => each)
}

/** The state a shop's food is weighed in, as in the rows of the cookbook on the server. */
const STATES = { raw: 'as_sold', ready: 'as_sold', dry: 'dry', cooked: 'cooked', drained: 'drained' } as const

/** The row of a cookbook food as the server holds it (supabase/migrations/20261230130000), so a dish is logged like any other. */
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
  return { key: row.id.toLowerCase(), food: { id: row.id, kcal, protein, carbs, fat, salt: row.salt_100 ?? 0, fibre: row.fibre_100 ?? 0, source: row.source } }
}

export const mealItems = (foods: readonly Amount[], rowOf: (key: string) => FoodRecord): ComposerFoodItem[] =>
  foods.map(([key, grams], index) => composerItemFromSelection({ food: rowOf(key), quantity: grams, unit: 'g' }, index))
