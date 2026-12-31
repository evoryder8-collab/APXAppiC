import { loadCooking } from '../../lib/cookbook/load'
import { batchOf, cooked, cooling, pot, putBack, type BoxAt, type Pot, type PrepMeal, type RunsLow } from '../../lib/cookbook/prep'
import { setTable } from '../../lib/cookbook/table'
import type { Batch, MealPlan, PlanMeal } from '../../lib/cookbook/types'
import { saveClock } from './boxClock'
import { openBell } from './cookBell'
import { plannedMeal, type ShownMeal } from './plannedMeal'
import { boxEaten, inPlan, mineOf, prepPage, reach } from './prepView'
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

/** Logs a meal of the plan, and how it goes back. One out of a box takes its box along, and undo puts both back. */
export const logMeal = ({ kit, known, log, change }: PlanDesk, { day, meal, planned: { box }, logged }: ShownMeal, dish = logged): [log: () => Promise<string>, back: () => void] => [
  async () => {
    const id = await log(dish, day)
    if (box) change((plan) => boxEaten(plan, box, { day, meal }, known!.today, known!.facts, kit!.book))
    return id
  },
  () => { if (box) change((plan) => putBack(plan, box)) },
]

/** A new pot joins the plan. Answers with its page. */
export async function startPot(desk: PlanDesk, made: Pot, meal: PrepMeal, day: string, count: number): Promise<string> {
  const batch = batchOf(crypto.randomUUID(), made, meal, day, count)
  await desk.addPot(batch)
  return prepPage({ batch: batch.id })
}

/** "Same again": the last pot once more, on the shopping list with one tap. When the dish no longer fits, the page to choose opens. */
export async function sameAgain(desk: PlanDesk, plan: MealPlan, { batch, meal, cook }: RunsLow): Promise<string> {
  const { book } = desk.kit!, { facts } = desk.known!, table = setTable(plan, facts, book), dish = table.dish(batch.dish), size = mineOf(batch).length
  const tables = dish && reach(dish, meal, table).most >= size ? await loadCooking().catch(() => null) : null
  return tables ? startPot(desk, pot(dish!, meal, size, { plan, facts, book }, tables.cooking), meal, cook, size) : prepPage({ again: batch.id })
}
