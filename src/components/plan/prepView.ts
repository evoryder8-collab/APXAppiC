import { recommend } from '../../lib/cookbook/day.ts'
import { mayEat } from '../../lib/cookbook/eater.ts'
import type { PlanFacts } from '../../lib/cookbook/goal.ts'
import { inOrder } from '../../lib/cookbook/numbers.ts'
import { asMeal, ate, cooked, forBoxes, keeps, next, notFor, PREP_MEALS, prepDays, state, stopsAt, type BoxAt, type BoxRef, type PrepMeal } from '../../lib/cookbook/prep.ts'
import { allFor } from '../../lib/cookbook/serving.ts'
import { simpleChoice } from '../../lib/cookbook/simple.ts'
import { setTable, type Table } from '../../lib/cookbook/table.ts'
import type { Batch, Box, Cookbook, CookbookDish, MealPlan, PlannedDish, PlanMeal } from '../../lib/cookbook/types.ts'
import { PLAIN } from './simpleParts.ts'

/** What the screens of meal prep ask the rules in prep.ts, put together for one look at a page. */

export const PREP_PAGE = '/meal-plan/prep'
export const prepPage = (to: { meal?: PrepMeal; dish?: string; again?: string; batch?: string }): string => `${PREP_PAGE}?${new URLSearchParams(to)}`

export const FEWEST = 2
export const ME = 'me'

/** The meals of this person that boxes can be for. */
export const prepMeals = ({ meals }: PlanFacts): PrepMeal[] => PREP_MEALS.filter((meal) => meals.some((each) => each.meal === meal))

/** A page that opens on a dish opens with the kitchen it is from. Otherwise a tap on the slider would lead away from it. */
export function homeOf(plan: MealPlan, id: string | null | undefined, facts: PlanFacts, book: Cookbook): string[] {
  const { kitchens } = plan.answers, seasoned = id ? simpleChoice(id)?.kitchen : undefined
  if (seasoned) return seasoned === PLAIN ? kitchens : [seasoned]
  const table = setTable(plan, facts, book), dish = id ? table.dish(id) : undefined
  return !dish || dish.kitchen === 'own' || kitchens.some((each) => table.isOf(dish, each)) ? kitchens : [dish.kitchen]
}

export type Reach = {
  /** 0 when the dish is nothing for boxes, or holds something the person leaves out. */
  most: number
  /** What ends it before 7: a key of keeping.json with its food, or the meat a week may have. */
  why?: string; food?: string
}
/** How many of these meals one pot of this dish is good for. */
export function reach(dish: CookbookDish, meal: PrepMeal, { plan, facts, book, hidden }: Table): Reach {
  if (!mayEat(dish, plan.answers, hidden, book) || !forBoxes(meal, FEWEST, plan, facts, { ...book, dishes: [dish] }).dishes.length) return { most: 0 }
  const { count, why } = stopsAt(dish, meal, plan, facts, book), { by } = keeps(dish, book)
  return { most: count, ...(why && { why }), ...(why && why === by?.why && by.food && { food: by.food }) }
}

/** The dishes of the chosen kitchens so many boxes can be made of, those near the slider's stop first, and the one the app takes: when
 * nothing keeps for so many days, one for fewer. `seen` are those it took before. A job of the worker, because it weighs them all.
 * The iPhone has the same in PrepModel.swift. */
export function potDishes(plan: MealPlan, day: string, meal: PrepMeal, count: number, seen: readonly string[], facts: PlanFacts, book: Cookbook): { pick: string | null; dishes: string[] } {
  const { kitchens, stop } = plan.answers, free = { ...plan, days: { ...plan.days, [day]: {} } } // what stands there now is offered like the others
  // Weighing only the dishes of these kitchens finds the same ones many times faster. Pure takes its dishes from everywhere.
  const near = kitchens.includes('pure') ? book : { ...book, dishes: book.dishes.filter(({ kitchen }) => kitchens.includes(kitchen)) }
  const fits = (boxes: number) => forBoxes(meal, boxes, plan, facts, near), best = (boxes: number) => recommend(free, day, meal, undefined, seen, facts, fits(boxes), boxes).pick?.planned.dish
  const dishes = allFor(setTable(plan, facts, fits(count)), meal).filter(({ missing }) => !missing).sort((a, b) => Math.abs(a.stop - stop) - Math.abs(b.stop - stop)).map(({ id }) => id)
  let pick = best(count) ?? dishes.find((id) => !seen.includes(id))
  for (let boxes = count - 1; !pick && boxes >= FEWEST; boxes--) pick = best(boxes)
  return { pick: pick ?? null, dishes }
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

/** The box a meal comes out of. Without one it is cooked, and that is also so for a pot that is still to be cooked. */
export const boxOf = ({ box: ref }: Pick<PlannedDish, 'box'>, plan: Pick<MealPlan, 'batches'>): (BoxAt & { box: { place: 'fridge' | 'freezer' } }) | undefined => {
  const batch = plan.batches?.find(({ id }) => id === ref?.batch), box = batch?.boxes.find(({ id }) => id === ref!.id)
  return batch && box && box.place !== 'pot' ? { batch, box: { ...box, place: box.place } } : undefined
}

/** The meal of this box was logged. Whoever logs a meal of a pot nobody called cooked has cooked it, on the day of that meal at the latest. */
export const boxEaten = (plan: MealPlan, ref: BoxRef, to: { day: string; meal: PlanMeal }, today: string, facts: PlanFacts, book: Cookbook): MealPlan =>
  ate(boxOf({ box: ref }, plan) ? plan : to.day < today ? cooked(plan, ref.batch, to.day, { ...facts, now: undefined }, book) : cooked(plan, ref.batch, today, facts, book), ref, to)

/** One box on the card: where it is, or what became of it, and the day it is for or was eaten. */
export type BoxMark = BoxAt & { is: 'fridge' | 'freezer' | 'eaten' | 'away' | 'old'; day?: string }
export type BoxCard = {
  meal: PrepMeal; marks: BoxMark[]
  /** The boxes that can still be eaten. */
  fridge: number; freezer: number
  /** The last day that has one. */
  until?: string; next?: BoxAt; old: BoxAt[]
  /** What the person leaves out by now and boxes here hold. */
  notFor: string[]
}

/** The boxes of each meal, from the first cooked pot on. A meal whose last box is gone stays for that day, for whoever wants to undo it. */
export function boxCards(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): BoxCard[] {
  const coming = prepDays(plan, today, facts, book)
  return PREP_MEALS.flatMap((meal): BoxCard[] => {
    const pots = (plan.batches ?? []).filter((batch) => batch.meal === meal && !isWaiting(batch) && mineOf(batch).some(({ gone }) => !gone || gone.day === today))
    if (!pots.length) return []
    const not = new Map(pots.map((batch) => [batch, mineOf(batch).some(({ gone }) => !gone) ? notFor(batch, plan, book) : []]))
    const marks = pots.flatMap((batch) => mineOf(batch).map((box): BoxMark => ({
      batch, box, is: box.gone?.how ?? (state(box, batch, today, book) === 'old' ? 'old' : box.place === 'freezer' ? 'freezer' : 'fridge'),
      day: box.gone?.day ?? coming.find((each) => each.box === box)?.day,
    })))
    const good = marks.filter(({ batch, is }) => (is === 'fridge' || is === 'freezer') && !not.get(batch)!.length), order = ({ box, is, day }: BoxMark) => `${box.gone ? 0 : is === 'old' ? 2 : 1}${day ?? '9'}`
    return [{
      meal, marks: marks.sort((a, b) => inOrder(order(a), order(b))), fridge: good.filter(({ is }) => is === 'fridge').length, freezer: good.filter(({ is }) => is === 'freezer').length,
      until: good.flatMap(({ day }) => day ?? []).sort().at(-1), next: next(plan, today, book, meal), old: marks.filter(({ is }) => is === 'old'), notFor: [...new Set([...not.values()].flat())],
    }]
  })
}
