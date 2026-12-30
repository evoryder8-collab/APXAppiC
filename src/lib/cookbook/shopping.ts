import { addDays, daysBetween, inOrder } from './numbers.ts'
import type { Cookbook, CookbookFood, MealPlan, PlanMeal } from './types'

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

/** Every food that is taken out of a cupboard, in the order it happens. A pot that is eaten twice is cooked once. */
function* used(plan: MealPlan, from: string, before: string): Generator<{ day: string; food: string; grams: number }> {
  for (const day of Object.keys(plan.days).sort(inOrder)) {
    if (day < from || day >= before) continue
    const cooked = MEALS.flatMap((meal) => plan.days[day][meal]?.from ? [] : plan.days[day][meal] ?? [])
    for (const later of [day, addDays(day, 1), addDays(day, 2)]) {
      for (const meal of MEALS) if (plan.days[later]?.[meal]?.from === day) cooked.push(plan.days[later][meal]!)
    }
    for (const { foods } of cooked) for (const [food, grams] of foods) yield { day, food, grams }
  }
}

/** What is left of the packs opened before this day, while it keeps. "Half a tin of chickpeas." */
export function openPacks(plan: MealPlan, day: string, book: Foods): OpenPack[] {
  const stock: Stock = new Map()
  for (const { day: on, food, grams } of used(plan, addDays(day, -30), day)) {
    const pack = book.foods[food]?.pack
    if (pack) takeFrom(stock, food, grams, on, pack)
  }
  return [...stock.values()].filter(({ food, grams, day: opened }) => {
    const pack = book.foods[food].pack!
    return grams >= pack.grams * 0.1 && daysBetween(opened, day) <= pack.days
  }).sort((a, b) => inOrder(a.food, b.food))
}

export type Aisle = 'produce' | 'meat_fish' | 'dairy_eggs' | 'bread' | 'dry_tins' | 'sauces_spices'
const AISLES: readonly Aisle[] = ['produce', 'meat_fish', 'dairy_eggs', 'bread', 'dry_tins', 'sauces_spices']
/** `need` is what the plan uses, `buy` what goes into the basket, in `packs` when the shop sells the food in packs. */
export type ShoppingItem = { food: string; aisle: Aisle; need: number; buy: number; packs?: number }

function aisleOf(food: CookbookFood | undefined): Aisle {
  if (!food) return 'dry_tins'
  const has = (...tags: string[]) => tags.some((tag) => food.tags.includes(tag))
  if (food.unit === 'tin' || food.state === 'dry') return 'dry_tins'
  if (food.kind === 'taste') return food.state === 'raw' ? 'produce' : 'sauces_spices'
  if (has('meat', 'fish', 'crustacean', 'mollusc')) return 'meat_fish'
  // Milk or egg baked into granola, crackers or toast does not put them next to the yoghurt.
  if (has('milk', 'egg') && !(food.kind === 'starch' && food.state === 'ready')) return 'dairy_eggs'
  if (food.family === 'bread') return 'bread'
  return has('veg', 'fruit') || food.state === 'raw' ? 'produce' : 'dry_tins'
}

/** Every food once, summed, by aisle. What is still open at home is not bought again. */
export function shoppingList(plan: MealPlan, from: string, days: number, book: Foods): ShoppingItem[] {
  const need = new Map<string, number>()
  for (const { food, grams } of used(plan, from, addDays(from, days))) need.set(food, (need.get(food) ?? 0) + grams)
  const home = new Map(openPacks(plan, from, book).map((each) => [each.food, each.grams]))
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
