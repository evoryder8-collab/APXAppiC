import { alternatives, recommend } from '../../lib/cookbook/day.ts'
import type { PlanFacts } from '../../lib/cookbook/goal.ts'
import { addDays } from '../../lib/cookbook/numbers.ts'
import type { Amount } from '../../lib/cookbook/plate.ts'
import { cooked, forBoxes, keeps, MOST_BOXES, mostBoxes, PREP_MEALS, runsLow, type PrepMeal } from '../../lib/cookbook/prep.ts'
import type { Batch, Box, Cookbook, CookbookDish, MealPlan } from '../../lib/cookbook/types.ts'

/** What the screens of meal prep ask the rules in prep.ts, put together for one look at a page. */

export const PREP_PAGE = '/meal-plan/prep'
export const prepPage = (to: { meal?: PrepMeal; dish?: string; again?: string; batch?: string }): string => `${PREP_PAGE}?${new URLSearchParams(to)}`

export const FEWEST = 2
export const ME = 'me'

/** The meals of this person that boxes can be for. */
export const prepMeals = ({ meals }: PlanFacts): PrepMeal[] => PREP_MEALS.filter((meal) => meals.some((each) => each.meal === meal))

export type Reach = {
  /** 0 when the dish is nothing for boxes. */
  most: number
  /** Why it ends before 7: the freezer, or the meat a week may have. */
  by?: 'meat' | { food?: string; why?: string }
}
/** How many of these meals one pot of this dish is good for. */
export function reach(dish: CookbookDish, meal: PrepMeal, plan: MealPlan, facts: PlanFacts, book: Cookbook): Reach {
  const only = { ...book, dishes: [dish] }, kept = keeps(dish, book)
  let most = MOST_BOXES
  while (most >= FEWEST && !forBoxes(meal, most, plan, facts, only).dishes.length) most--
  if (most < FEWEST) return { most: 0 }
  return { most, ...(most < MOST_BOXES && { by: most < mostBoxes(kept, meal) ? 'meat' : kept.by ?? {} }) }
}

/** The dishes so many boxes can be made of, and the one the app takes: when nothing keeps for so many days, one for fewer. `seen` are
 * those it took before. A job of the worker, because it weighs them all. */
export function potDishes(plan: MealPlan, day: string, meal: PrepMeal, count: number, seen: readonly string[], facts: PlanFacts, book: Cookbook): { pick: string | null; dishes: string[] } {
  const free = { ...plan, days: { ...plan.days, [day]: {} } } // what stands there now is offered like the others
  const found = (boxes: number) => {
    const fits = forBoxes(meal, boxes, plan, facts, book), dishes = alternatives(free, day, meal, facts, fits).filter(({ missing }) => !missing).map(({ planned }) => planned.dish)
    return { dishes, pick: recommend(free, day, meal, undefined, seen, facts, fits, boxes).pick?.planned.dish ?? dishes.find((id) => !seen.includes(id)) ?? null }
  }
  const { dishes, pick } = found(count)
  for (let boxes = count - 1, next = pick; ; boxes--) {
    if (next || boxes < FEWEST) return { dishes, pick: next }
    next = found(boxes).pick
  }
}

/** The day to cook, before the person taps another one: when the boxes run out, or else the next Sunday. */
export function cookDay(plan: MealPlan, meal: PrepMeal, today: string, facts: PlanFacts, book: Cookbook): string {
  const low = runsLow(plan, today, facts, book).find((each) => each.meal === meal)
  return low?.cook ?? addDays(today, (7 - new Date(`${today}T00:00:00Z`).getUTCDay()) % 7)
}

export const mineOf = ({ boxes }: Pick<Batch, 'boxes'>): Box[] => boxes.filter(({ of }) => of === ME)

/** How many meals of this pot the fridge gets and how many the freezer, once it is cooked on its day. */
export function placesOf(batch: Batch, plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): { fridge: number; freezer: number } {
  const then = batch.day === today ? facts : { ...facts, now: undefined }
  const done = cooked({ ...plan, batches: [...(plan.batches ?? []).filter(({ id }) => id !== batch.id), batch] }, batch.id, batch.day, then, book)
  const boxes = mineOf(done.batches!.find(({ id }) => id === batch.id)!), fridge = boxes.filter(({ place }) => place === 'fridge').length
  return { fridge, freezer: boxes.length - fridge }
}

/** Everything in the pot, for all its boxes. */
export function wholePot({ portions, boxes }: Pick<Batch, 'portions' | 'boxes'>): Amount[] {
  const all = new Map<string, number>()
  for (const { of } of boxes) for (const [food, grams] of portions[of] ?? []) all.set(food, (all.get(food) ?? 0) + grams)
  return [...all]
}

export const isWaiting = ({ boxes }: Pick<Batch, 'boxes'>): boolean => boxes.some(({ place, gone }) => place === 'pot' && !gone)
