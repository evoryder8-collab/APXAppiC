import { alternatives } from '../../lib/cookbook/day.ts'
import { answered, paused, resumed, tended, withPot } from '../../lib/cookbook/flow.ts'
import type { PlanFacts } from '../../lib/cookbook/goal.ts'
import type { Cookbook, MealPlan, PlanMeal } from '../../lib/cookbook/types.ts'
import { potDishes } from './prepView.ts'

/** The work that takes long on a slow phone. Putting a week together away from the page keeps the page moving. */
export const JOBS = {
  tended, answered, paused, resumed, withPot, potDishes,
  alternatives: (plan: MealPlan, day: string, meal: PlanMeal, facts: PlanFacts, book: Cookbook) => alternatives(plan, day, meal, facts, book),
}

let book: Cookbook | undefined
// The page imports the jobs from here too, for browsers that cannot start this file, and must not answer itself.
if (typeof window === 'undefined' && typeof self !== 'undefined') {
  self.onmessage = ({ data }: MessageEvent) => {
    if (data.book) { book = data.book; return }
    const job = JOBS[data.job as keyof typeof JOBS] as (...args: unknown[]) => unknown
    self.postMessage({ id: data.id, answer: job(...data.args, book) })
  }
}
