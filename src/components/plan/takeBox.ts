import type { KnownFacts } from '../../lib/cookbook/facts.ts'
import { totals } from '../../lib/cookbook/plate.ts'
import { cooling, putBack, type BoxRef } from '../../lib/cookbook/prep.ts'
import type { Batch, Cookbook, MealPlan, PlanMeal } from '../../lib/cookbook/types.ts'
import type { LoggedMeal } from '../../lib/food.ts'
import { loggedKind, mealMomentIdFromIdempotencyKey } from '../../lib/mealBlocks.ts'
import { saveClock } from './boxClock.ts'
import { openBell } from './cookBell.ts'
import { boxEaten, isWaiting, mineOf } from './prepView.ts'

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

/** A moment of the person's own is none of the plan's meals. */
const mealOf = (meal: LoggedMeal) => mealMomentIdFromIdempotencyKey(meal.client_idempotency_key ?? '')?.startsWith('custom:') ? null : loggedKind(meal)

/** This meal is out of the log, `left` are the others, and the box it came from is there again. Something else next to the box is told
 * by its calories, a third more or less, because an amount may have been changed. The same as in AppSession+MealPrep.swift. */
export function boxBack(plan: MealPlan, meal: LoggedMeal, left: readonly LoggedMeal[], book: Cookbook): MealPlan {
  const isSame = (each: LoggedMeal) => each.user_id === meal.user_id && each.local_date === meal.local_date && mealOf(each) === mealOf(meal)
  const eaten = (plan.batches ?? []).flatMap((batch) => mineOf(batch).filter(({ gone }) => gone?.how === 'eaten' && gone.day === meal.local_date && (gone.meal ?? batch.meal) === mealOf(meal)).map(({ id }) => {
    const { kcal } = totals(batch.portions.me, book)
    return { ref: { batch: batch.id, id }, kcal, off: Math.abs(kcal - meal.total_kcal) }
  })).sort((a, b) => a.off - b.off), [box] = eaten
  return box && (box.off < 2 || (left.filter(isSame).length < eaten.length && box.off <= box.kcal / 3)) ? putBack(plan, box.ref) : plan
}
