import { alternatives, recommend } from '../../lib/cookbook/day.ts'
import type { PlanFacts } from '../../lib/cookbook/goal.ts'
import { asMeal, cooked, forBoxes, keeps, PREP_MEALS, stopsAt, type BoxAt, type PrepMeal } from '../../lib/cookbook/prep.ts'
import type { Batch, Box, Cookbook, CookbookDish, MealPlan, PlanMeal } from '../../lib/cookbook/types.ts'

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
  /** What ends it before 7: a key of keeping.json with its food, or the meat a week may have. */
  why?: string; food?: string
}
/** How many of these meals one pot of this dish is good for. */
export function reach(dish: CookbookDish, meal: PrepMeal, plan: MealPlan, facts: PlanFacts, book: Cookbook): Reach {
  if (!forBoxes(meal, FEWEST, plan, facts, { ...book, dishes: [dish] }).dishes.length) return { most: 0 }
  const { count, why } = stopsAt(dish, meal, plan, facts, book), { by } = keeps(dish, book)
  return { most: count, ...(why && { why }), ...(why && why === by?.why && by.food && { food: by.food }) }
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

export const mineOf = ({ boxes }: Pick<Batch, 'boxes'>): Box[] => boxes.filter(({ of }) => of === ME)

/** How many meals of this pot the fridge gets and how many the freezer, once it is cooked on its day. */
export function placesOf(batch: Batch, plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): { fridge: number; freezer: number } {
  const then = batch.day === today ? facts : { ...facts, now: undefined }
  const done = cooked({ ...plan, batches: [...(plan.batches ?? []).filter(({ id }) => id !== batch.id), batch] }, batch.id, batch.day, then, book)
  const boxes = mineOf(done.batches!.find(({ id }) => id === batch.id)!), fridge = boxes.filter(({ place }) => place === 'fridge').length
  return { fridge, freezer: boxes.length - fridge }
}

export const isWaiting = ({ boxes }: Pick<Batch, 'boxes'>): boolean => boxes.some(({ place, gone }) => place === 'pot' && !gone)

/** Where the boxes of everybody stand now. */
export const placesNow = ({ boxes }: Pick<Batch, 'boxes'>): { fridge: number; freezer: number } => {
  const here = boxes.filter(({ gone }) => !gone), fridge = here.filter(({ place }) => place === 'fridge').length
  return { fridge, freezer: here.length - fridge }
}

/** "Not cooked yet": the boxes wait for the pot again, on the day it was planned for. */
export const uncooked = (plan: MealPlan, id: string, day: string): MealPlan =>
  ({ ...plan, batches: plan.batches?.map((batch) => batch.id === id ? { ...batch, day, boxes: batch.boxes.map(({ thawed: _thawed, ...box }) => ({ ...box, place: 'pot' })) } : batch) })

/** The plan with nothing but this box, as the meal it would be. */
export const inPlan = (plan: MealPlan, at: BoxAt, day: string, meal: PlanMeal): MealPlan => ({ ...plan, days: { [day]: { [meal]: asMeal(at, plan) } } })
