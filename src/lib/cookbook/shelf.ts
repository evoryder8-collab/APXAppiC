import type { Goal, CookbookDish, PlanMeal, Stop } from './types'
import { isForFew } from './eater.ts'
import { countPlate, type Count } from './limits.ts'
import { addDays, inOrder } from './numbers.ts'
import { lessSalt, miss, servePlate, type Plate } from './plate.ts'
import { cupboard, lasts, MEALS } from './shopping.ts'
import { kitchensAround, simpler, suits, type Kind, type Table } from './table.ts'

/** The plates a week can choose from, each one weighed for its meal. */

/** One plate that could stand in a slot. */
export type Option = {
  dish: CookbookDish; plate: Plate & { learned: string[] }; count: Count; less: boolean
  /** Zero for a kitchen the person chose, more for one the plan had to borrow from. */
  far: number
  /** Which of the chosen kitchens it belongs to. */
  home: readonly boolean[]
  cost: number; packs: { food: number; grams: number }[]; hero: string; no: number
  /** Every food on it, by its number in `trouble`. */
  basket: number[]
}
export type Slot = {
  day: string; meal: PlanMeal; goal: Goal; share: number; main: boolean; light: boolean
  /** Empty for a meal that was there before. */
  options: readonly Option[]
  kept?: Option
  /** The slot whose pot may be eaten again here. */
  pot?: number
  wanted: number
}

/** An empty meal, and the stops it may be cooked at. */
export type Want = { slot: Slot; kind: Kind; stops: Stop[] }

export const goalKey = (goal: Goal) => `${goal.kcal}|${goal.protein}|${goal.carbs}|${goal.fat}`

/** The dishes worth weighing: the person's kitchens at this stop, and only when they are too few the region, simpler dishes
 * and the other kitchens. The plain recipe already tells which ones are promising. */
function* promising(kind: Kind, stops: readonly Stop[], goal: Goal, table: Table): Generator<{ far: number; dishes: CookbookDish[] }> {
  const [chosen, region, others] = kitchensAround(table.plan.answers, table.book), below = simpler(stops[0])
  const best = (kitchens: readonly string[], at: readonly Stop[], most: number) => table.offered
    .filter((dish) => suits(dish, kind) && at.includes(dish.stop) && kitchens.some((kitchen) => table.isOf(dish, kitchen)))
    .map((dish) => ({ dish, away: miss(servePlate(dish, goal, { way: 'original', sides: [], book: table.book }).totals, goal) }))
    .sort((a, b) => a.away - b.away || inOrder(a.dish.id, b.dish.id)).slice(0, most).map(({ dish }) => dish)
  const each = (at: readonly Stop[], first: number, rest: number) => chosen.flatMap((kitchen, i) => best([kitchen], at, i ? rest : first))
  yield { far: 0, dishes: each(stops, 28, 14) }
  yield { far: 0.6, dishes: best(region, stops, 16) }
  yield { far: 0.7, dishes: each(below, 12, 8) }
  yield { far: 1.3, dishes: best(region, below, 12) }
  yield { far: 1.8, dishes: best(others, stops, 24) }
  yield { far: 2.2, dishes: best(others, below, 16) }
}

export type Shelf = ReturnType<typeof openShelf>
export function openShelf(table: Table, first: string, roll: (sides: number) => number) {
  const { plan, book } = table, { answers } = plan, [chosen] = kitchensAround(answers, book)
  const numbers = new Map<string, number>(), numberOf = (id: string) => numbers.get(id) ?? numbers.set(id, numbers.size).size - 1
  const packed: { food: string; grams: number; days: number }[] = [], packAt = new Map<string, number>()
  const packOf = (food: string): number | undefined => {
    const pack = book.foods[food]?.pack
    if (!pack) return undefined
    if (!packAt.has(food)) { packAt.set(food, packed.length); packed.push({ food, ...pack }) }
    return packAt.get(food)
  }
  // What a food costs the first time a week needs it. What lasts is bought once, and what stands in the kitchen is not bought.
  const trouble: number[] = [], troubleAt = new Map<string, number>(), stands = cupboard(plan, first, book)
  const troubleOf = (food: string): number => {
    if (!troubleAt.has(food)) { troubleAt.set(food, trouble.length); trouble.push(stands.has(food) ? 0 : lasts(book.foods[food]) ? 0.5 : 1) }
    return troubleAt.get(food)!
  }
  const recent = new Map<string, number>() // what the two weeks before had costs more, and last week costs most
  for (let i = 14; i >= 1; i--) for (const meal of MEALS) {
    const dish = plan.days[addDays(first, -i)]?.[meal]?.dish
    if (dish) recent.set(dish, i > 7 ? 0.3 : 0.8)
  }
  const option = (dish: CookbookDish, plate: Option['plate'], goal: Goal, far: number, less: boolean): Option => {
    let hero = '', most = 0
    for (const [key, grams] of plate.foods) {
      const protein = (book.foods[key]?.protein ?? 0) * grams
      if (protein > most) { hero = key; most = protein }
    }
    const swappedOnce = plan.swaps.some((swap) => !swap.food && swap.dish === dish.id)
    return {
      dish, plate, less, far, hero, basket: plate.foods.map(([key]) => troubleOf(book.foods[key]?.buyAs ?? key)), count: countPlate(plate.foods, book), no: numberOf(dish.id),
      home: chosen.map((kitchen) => table.isOf(dish, kitchen)),
      packs: plate.foods.flatMap(([key, grams]) => { const food = packOf(key); return food === undefined ? [] : [{ food, grams }] }),
      cost: 0.5 * Math.min(1, miss(plate.totals, goal)) + [0, 0.12, 1][plate.hit] + far + (less ? 0.12 : 0) - (dish.photo ? 0.05 : 0)
        + (recent.get(dish.id) ?? 0) + (swappedOnce ? 0.6 : 0) + (isForFew(dish, book) ? 0.6 : 0) + (answers.stop < 2 ? 0.02 * dish.work : 0),
    }
  }

  const weighed = new Map<string, Option['plate']>()
  const weigh = (dish: CookbookDish, goal: Goal) => {
    const key = `${dish.id}|${dish.instead || dish.off ? dish.foods.join() : ''}|${goalKey(goal)}` // a pot the person changed is another dish
    if (!weighed.has(key)) weighed.set(key, table.serve(dish, goal))
    return weighed.get(key)!
  }

  /** Puts the plates in place that each empty meal can choose from. True when the person's own kitchens were too thin. */
  function stock(wants: readonly Want[], days: number, wide: boolean): boolean {
    let thin = false
    const pools = new Map<string, Option[]>()
    for (const { slot, kind, stops } of wants) {
      const same = `${kind}|${stops.join()}`, key = `${same}|${goalKey(slot.goal)}`
      if (!pools.has(key)) {
        const need = kind === 'main' ? wants.filter((each) => `${each.kind}|${each.stops.join()}` === same).length : Math.min(3, days)
        const pool: Option[] = []
        let fitting = 0
        for (const { far, dishes } of promising(kind, stops, slot.goal, table)) {
          if (far && fitting >= need && !wide) break
          if (far) thin ||= kind === 'main' && fitting < need
          for (const dish of dishes) {
            if (pool.some((each) => each.dish === dish)) continue
            const plate = weigh(dish, slot.goal), one = option(dish, plate, slot.goal, far, false)
            one.cost += roll(1000) / 4000 + (kind === 'main' && (dish.meal === 'lunch') !== (slot.meal === 'lunch') ? 0.08 : 0)
            pool.push(one)
            if (plate.hit < 2) fitting++
            const less = lessSalt(plate, slot.goal, book)
            if (less) pool.push({ ...option(dish, { ...less, learned: plate.learned }, slot.goal, far, true), cost: one.cost + 0.12 })
          }
        }
        pools.set(key, pool)
      }
      slot.options = pools.get(key)!
    }
    return thin
  }
  return { option, weigh, stock, packed, packAt, packOf, trouble }
}
