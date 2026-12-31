import { addDays, daysBetween, inOrder } from './numbers.ts'
import { ALLERGENS, type Batch, type Cookbook, type CookbookFood, type MealPlan, type PlanMeal } from './types.ts'

/** Meals in the order of a day, for sums that must not depend on the order of keys. */
export const MEALS: readonly PlanMeal[] = ['breakfast', 'lunch', 'snack', 'dinner', 'post_workout']

export type OpenPack = { food: string; grams: number; day: string }
/** Food by food what is left in the packs that were opened. */
export type Stock = Map<string, OpenPack>
type Foods = Pick<Cookbook, 'foods'>

/** Takes grams out of the open pack first and opens new ones for the rest. Returns what came out of the older pack. */
export function takeFrom(stock: Stock, food: string, grams: number, day: string, pack: NonNullable<CookbookFood['pack']>): OpenPack | null {
  const old = stock.get(food)
  const open = old && daysBetween(old.day, day) <= pack.days ? old : null
  const used = open ? Math.min(open.grams, grams) : 0, rest = grams - used
  if (rest > 0) stock.set(food, { food, grams: Math.ceil(rest / pack.grams) * pack.grams - rest, day })
  else if (open) stock.set(food, { ...open, grams: open.grams - used })
  return open && used > 0 && open.day !== day ? { food, grams: used, day: open.day } : null
}

/** The day a pot takes its foods. One that still waits after its day takes them today. */
const takenOn = ({ day, boxes }: Batch, today: string): string => day < today && boxes.some(({ place }) => place === 'pot') ? today : day

/** What the pots of a day take, box by box. */
export const potted = ({ batches = [] }: MealPlan, day: string, today = ''): [food: string, grams: number][] =>
  batches.filter((batch) => takenOn(batch, today) === day).flatMap(({ boxes, portions }) => boxes.flatMap(({ of }) => portions[of] ?? []))

/** Every food that is taken out of a cupboard, in the order it happens. A pot that is eaten twice is cooked once. */
function* used(plan: MealPlan, from: string, before: string, today: string): Generator<{ day: string; food: string; grams: number }> {
  for (const day of [...new Set([...Object.keys(plan.days), ...(plan.batches ?? []).map((batch) => takenOn(batch, today))])].sort(inOrder)) {
    if (day < from || day >= before) continue
    const cooked = MEALS.flatMap((meal) => plan.days[day]?.[meal]?.from ? [] : plan.days[day]?.[meal] ?? [])
    for (const later of [day, addDays(day, 1), addDays(day, 2)]) for (const meal of MEALS) {
      const again = plan.days[later]?.[meal]
      if (again?.from === day && !again.box) cooked.push(again)
    }
    for (const [food, grams] of [...cooked.flatMap(({ foods }) => foods), ...potted(plan, day, today)]) yield { day, food, grams }
  }
}

/** What is left of the packs opened before this day, while it keeps. "Half a tin of chickpeas." */
export function openPacks(plan: MealPlan, day: string, book: Foods): OpenPack[] {
  const stock: Stock = new Map()
  for (const { day: on, food, grams } of used(plan, addDays(day, -30), day, day)) {
    const pack = book.foods[food]?.pack
    if (pack) takeFrom(stock, food, grams, on, pack)
  }
  return [...stock.values()].filter(({ food, grams, day: opened }) => {
    const pack = book.foods[food].pack!
    return grams >= pack.grams * 0.1 && daysBetween(opened, day) <= pack.days
  }).sort((a, b) => inOrder(a.food, b.food))
}

/** Oil, spices and sauces: bought once, they last for months. */
export const lasts = (food: CookbookFood | undefined): boolean =>
  !!food && ((food.kind === 'taste' && food.state !== 'raw') || (food.kind === 'fat' && food.fat >= 90))

/** Those of them that should still stand in the kitchen: the month before this day used some, but not a whole bottle or jar. */
export function cupboard(plan: MealPlan, day: string, book: Foods): Set<string> {
  const gone = new Map<string, number>()
  for (const { food, grams } of used(plan, addDays(day, -30), day, day)) if (lasts(book.foods[food])) gone.set(food, (gone.get(food) ?? 0) + grams)
  return new Set([...gone].flatMap(([key, grams]) => {
    const { kind, state } = book.foods[key]
    return grams < (kind === 'fat' ? 450 : state === 'dry' ? 30 : 200) ? [key] : []
  }))
}

export type Aisle = 'produce' | 'meat_fish' | 'dairy_eggs' | 'bread' | 'dry_tins' | 'sauces_spices'
const AISLES: readonly Aisle[] = ['produce', 'meat_fish', 'dairy_eggs', 'bread', 'dry_tins', 'sauces_spices']
/** `need` is what the plan uses, `buy` what goes into the basket, in `packs` when the shop sells the food in packs. */
export type ShoppingItem = { food: string; aisle: Aisle; need: number; buy: number; packs?: number }

function aisleOf(food: CookbookFood | undefined): Aisle {
  if (!food) return 'dry_tins'
  if (lasts(food)) return 'sauces_spices'
  // A scanned food counts as every allergen, which says nothing about its shelf.
  if (ALLERGENS.every((tag) => food.tags.includes(tag))) return food.kind === 'veg' ? 'produce' : food.kind === 'protein' ? 'meat_fish' : 'dry_tins'
  const has = (...tags: string[]) => tags.some((tag) => food.tags.includes(tag))
  if (food.unit === 'tin' || food.state === 'dry') return 'dry_tins'
  if (food.kind === 'taste') return 'produce'
  if (has('meat', 'fish', 'crustacean', 'mollusc')) return 'meat_fish'
  // Milk or egg baked into granola, crackers or toast does not put them next to the yoghurt.
  if (has('milk', 'egg') && !(food.kind === 'starch' && food.state === 'ready')) return 'dairy_eggs'
  if (food.family === 'bread') return 'bread'
  return has('veg', 'fruit') || food.state === 'raw' ? 'produce' : 'dry_tins'
}

/** Every food once, summed, by aisle. What is still open at home is not bought again. */
export function shoppingList(plan: MealPlan, from: string, days: number, book: Foods): ShoppingItem[] {
  const need = new Map<string, number>()
  for (const { food, grams } of used(plan, from, addDays(from, days), from)) {
    const key = book.foods[food]?.buyAs ?? food
    need.set(key, (need.get(key) ?? 0) + grams)
  }
  const home = new Map(openPacks(plan, from, book).map((each) => [each.food, each.grams]))
  for (const food of cupboard(plan, from, book)) home.set(food, Infinity)
  return [...need].map(([key, grams]): ShoppingItem => {
    const food = book.foods[key], short = Math.max(0, grams - (home.get(key) ?? 0)), aisle = aisleOf(food)
    if (food?.pack) {
      const packs = Math.ceil(short / food.pack.grams)
      return { food: key, aisle, need: grams, buy: packs * food.pack.grams, packs }
    }
    const step = food?.whole && food.unitGrams ? food.unitGrams : grams < 20 ? 1 : 10
    return { food: key, aisle, need: grams, buy: Math.ceil(short / step - 1e-9) * step }
  }).sort((a, b) => AISLES.indexOf(a.aisle) - AISLES.indexOf(b.aisle) || inOrder(a.food, b.food))
}
