import type { EatenMeal } from './goal.ts'
import { addDays, clamp, inOrder } from './numbers.ts'
import type { MealPlan, PlanMeal } from './types'

/** What the plan notices without asking. */

const ENOUGH = { hand: 4, swaps: 2, habit: 5 } as const

const latest = (a: EatenMeal, b: EatenMeal) => inOrder(a.day, b.day) || inOrder(a.meal ?? '', b.meal ?? '')

/** The same food four times below or above the plan becomes the new amount. Food to how much of the plan the person takes. */
export function learnHand(history: readonly EatenMeal[], plan: MealPlan): Map<string, number> {
  const takes = new Map<string, number>(), runs = new Map<string, number[]>()
  for (const { day, meal, foods } of [...history].sort(latest)) {
    const planned = meal && plan.days[day]?.[meal]
    if (!planned) continue
    for (const [food, grams] of planned.foods) {
      const eaten = foods.find(([key]) => key === food)?.[1]
      if (!eaten || !grams || planned.hand?.includes(food)) continue
      const ratio = eaten / grams, run = runs.get(food) ?? []
      const same = ratio <= 0.9 ? run.every((each) => each < 1) : ratio >= 1.1 && run.every((each) => each > 1)
      const next = same ? [...run, ratio] : ratio <= 0.9 || ratio >= 1.1 ? [ratio] : []
      if (next.length === ENOUGH.hand) {
        // The plan may already weigh with the hand it learned before.
        const learned = planned.why?.some((why) => why.kind === 'your_hand' && why.food === food) ? takes.get(food) ?? 1 : 1
        takes.set(food, clamp(learned * next.reduce((sum, each) => sum + each, 0) / next.length, 0.5, 1.6))
      }
      runs.set(food, next.length === ENOUGH.hand ? [] : next)
    }
  }
  return takes
}

function twice(names: readonly (string | undefined)[]): string[] {
  const count = new Map<string, number>()
  for (const name of names) if (name) count.set(name, (count.get(name) ?? 0) + 1)
  return [...count].filter(([, times]) => times >= ENOUGH.swaps).map(([name]) => name).sort(inOrder)
}

/** Foods that were swapped away twice, and dishes that were. They stop coming. */
export const learnSwaps = (plan: MealPlan): { foods: string[]; dishes: string[] } => ({
  foods: twice(plan.swaps.map((swap) => swap.food)),
  dishes: twice(plan.swaps.map((swap) => swap.food ? undefined : swap.dish)),
})

/** The same foods in this meal five days running: the foods as they were eaten last. The plan leaves that meal alone. */
export function habit(history: readonly EatenMeal[], meal: PlanMeal): EatenMeal['foods'] | null {
  const meals = history.filter((each) => each.meal === meal && each.foods.length).sort(latest)
  const last = meals.at(-1)
  if (!last || history.some(({ day }) => day > addDays(last.day, 1))) return null
  const foods = (each: EatenMeal) => [...new Set(each.foods.map(([food]) => food))].sort(inOrder).join(' ')
  for (let i = 1; i < ENOUGH.habit; i++) {
    const before = meals.filter(({ day }) => day === addDays(last.day, -i))
    if (!before.some((each) => foods(each) === foods(last))) return null
  }
  return last.foods
}
