import type { KnownFacts } from '../../lib/cookbook/facts.ts'
import { cooling, type BoxRef } from '../../lib/cookbook/prep.ts'
import type { Batch, Cookbook, MealPlan, PlanMeal } from '../../lib/cookbook/types.ts'
import { saveClock } from './boxClock.ts'
import { openBell } from './cookBell.ts'
import { boxEaten, isWaiting } from './prepView.ts'

/** The boxes of this pot are filled. From now on they have so long to get into the cold. */
export const startClock = (owner: string, batch: Batch, book: Cookbook) =>
  saveClock(owner, batch.id, { ends: Date.now() + cooling(batch, book) * 60_000, day: batch.day })

/** A meal out of a box is logged. Out of a pot nobody called cooked, the other boxes stand open by now, so their clock starts, unless
 * the day of the meal is over. Call this inside the tap, or the clock could not ring, and what it answers once the meal is saved. */
export function takeBox(plan: MealPlan, box: BoxRef, to: { day: string; meal: PlanMeal }, owner: string | undefined, { today, facts }: Pick<KnownFacts, 'today' | 'facts'>, book: Cookbook) {
  const pot = to.day < today ? undefined : plan.batches?.find((batch) => batch.id === box.batch && isWaiting(batch))
  if (pot) void openBell()
  return (change: (edit: (plan: MealPlan) => MealPlan) => void) => {
    change((now) => boxEaten(now, box, to, today, facts, book))
    if (pot && owner) startClock(owner, pot, book)
  }
}
