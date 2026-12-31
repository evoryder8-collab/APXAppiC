import { loadCooking } from '../../lib/cookbook/load'
import { ate, batchOf, cooked, cooling, pot, putBack, type BoxAt, type Pot, type PrepMeal, type RunsLow } from '../../lib/cookbook/prep'
import { setTable } from '../../lib/cookbook/table'
import type { Batch, MealPlan, PlanMeal } from '../../lib/cookbook/types'
import { saveClock } from './boxClock'
import { openBell } from './cookBell'
import { plannedMeal, type ShownMeal } from './plannedMeal'
import { inPlan, mineOf, prepPage, reach } from './prepView'
import type { PlanDesk } from './usePlan'

/** "It's cooked": every box gets its place, and the clock until they go into the cold starts. Only inside a tap, or it could not ring. */
export function takeOff({ kit, known, owner, change }: PlanDesk, batch: Batch) {
  void openBell()
  change((plan) => cooked(plan, batch.id, known!.today, known!.facts, kit!.book))
  saveClock(owner!, batch.id, { ends: Date.now() + cooling(batch, kit!.book) * 60_000, day: batch.day })
}

/** One box as a meal to show and to log. */
export const shownBox = ({ kit, food }: PlanDesk, plan: MealPlan, at: BoxAt, day = at.batch.day, meal: PlanMeal = at.batch.meal) =>
  plannedMeal(kit!, inPlan(plan, at, day, meal), day, meal, food.foods)

/** Logs a meal of the plan, and how it goes back. One out of a box takes its box along, and undo puts both back. Whoever logs a meal of
 * a pot nobody called cooked has cooked it. */
export const logMeal = (desk: PlanDesk, { day, meal, planned: { box }, logged }: ShownMeal): [() => Promise<string>, () => void] => {
  const { kit, known } = desk, isPot = (plan: MealPlan) => plan.batches?.some(({ id, boxes }) => id === box!.batch && boxes.some((each) => each.id === box!.id && each.place === 'pot'))
  return [
    async () => {
      const id = await desk.log(logged, day)
      if (box) desk.change((plan) => ate(isPot(plan) ? cooked(plan, box.batch, known!.today, known!.facts, kit!.book) : plan, box, { day, meal }))
      return id
    },
    () => { if (box) desk.change((plan) => putBack(plan, box)) },
  ]
}

/** A new pot joins the plan. Answers with its page. */
export async function startPot(desk: PlanDesk, made: Pot, meal: PrepMeal, day: string, count: number): Promise<string> {
  const batch = batchOf(crypto.randomUUID(), made, meal, day, count)
  await desk.addPot(batch)
  return prepPage({ batch: batch.id })
}

/** "Same again": the last pot once more, on the shopping list with one tap. When the dish no longer fits, the page to choose opens. */
export async function sameAgain(desk: PlanDesk, plan: MealPlan, { batch, meal, cook }: RunsLow): Promise<string> {
  const { book } = desk.kit!, { facts } = desk.known!, dish = setTable(plan, facts, book).dish(batch.dish), size = mineOf(batch).length
  const tables = dish && reach(dish, meal, plan, facts, book).most >= size ? await loadCooking().catch(() => null) : null
  return tables ? startPot(desk, pot(dish!, meal, size, { plan, facts, book }, tables.cooking), meal, cook, size) : prepPage({ again: batch.id })
}
