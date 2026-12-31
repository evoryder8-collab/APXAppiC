import { cooked, cooling, type BoxAt } from '../../lib/cookbook/prep'
import type { Batch, MealPlan, PlanMeal } from '../../lib/cookbook/types'
import { saveClock } from './boxClock'
import { openBell } from './cookBell'
import { plannedMeal } from './plannedMeal'
import { inPlan } from './prepView'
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
