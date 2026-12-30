import { canCook, dishFor, isPure, mayEat, sidesFor } from './eater.ts'
import type { PlanFacts } from './goal.ts'
import { isMain } from './limits.ts'
import { learnHand, learnSwaps } from './learn.ts'
import { round } from './numbers.ts'
import { lessSalt, servePlate, type Amount, type Fixed, type Plate } from './plate.ts'
import type { Cookbook, CookbookDish, Goal, MealPlan, PlanMeal, PlannedDish, PlanReason, Stop } from './types'

/** Everything about one person's table that the functions of a plan share. Made anew for every call and never kept. */
export type Table = {
  plan: MealPlan
  facts: PlanFacts
  book: Cookbook
  /** The dishes this person may be offered, as they get them. */
  offered: CookbookDish[]
  /** Foods that stopped coming because they were swapped away. */
  away: string[]
  /** Those and the foods the person hid. */
  hidden: ReadonlySet<string>
  dish: (id: string) => CookbookDish | undefined
  /** Pure offers its own dishes and every pure one of the others. */
  isOf: (dish: CookbookDish, kitchen: string) => boolean
  /** Weighs a dish with the hand the plan has learned. */
  serve: (dish: CookbookDish, goal: Goal, own?: Pick<PlannedDish, 'foods' | 'hand' | 'way'>) => Plate & { learned: string[] }
  /** What to say about the foods on a plate because nobody asked: keys of `cautions` in the names. */
  cautions: (foods: readonly Amount[]) => string[]
}

export function ownDish(recipe: MealPlan['recipes'][number]): CookbookDish {
  return {
    id: recipe.id.startsWith('own:') ? recipe.id : `own:${recipe.id}`, kitchen: 'own', stop: 0, score: 0, work: 0, wait: 0, serves: recipe.serves,
    meal: recipe.meal, foods: recipe.foods.map(([food, grams]) => [food, grams / Math.max(1, recipe.serves)]), contains: [],
  }
}

export function setTable(plan: MealPlan, facts: PlanFacts, book: Cookbook): Table {
  const { answers } = plan, swaps = learnSwaps(plan), hands = learnHand(facts.eaten ?? [], plan)
  const hidden = new Set([...facts.hidden ?? [], ...swaps.foods])
  const mine = new Map<string, CookbookDish>()
  for (const dish of book.dishes) mine.set(dish.id, dishFor(dish, answers, book))
  for (const recipe of plan.recipes) mine.set(ownDish(recipe).id, ownDish(recipe))
  const pure = new Set(answers.kitchens.includes('pure') ? [...mine.values()].filter((dish) => isPure(dish, book)).map(({ id }) => id) : [])
  return {
    plan, facts, book, away: swaps.foods, hidden,
    offered: [...mine.values()].filter((dish) =>
      !swaps.dishes.includes(dish.id) && canCook(dish, answers) && mayEat(dish, answers, hidden, book)),
    dish: (id) => mine.get(id),
    isOf: (dish, kitchen) => dish.kitchen === kitchen || (kitchen === 'pure' && pure.has(dish.id)),
    cautions: (foods) => foods.some(([key]) => book.foods[key]?.tags.includes('favism')) ? ['broad_beans'] : [],
    serve(dish, goal, own) {
      const way = own?.way ?? answers.way, order = { way, sides: sidesFor(dish, answers, hidden, book), book }
      const fixed: Record<string, number> = {}
      for (const key of own?.hand ?? []) fixed[key] = own?.foods.find(([each]) => each === key)?.[1] ?? 0
      const plate = servePlate(dish, goal, { ...order, fixed })
      if (way === 'original' || !hands.size) return { ...plate, learned: [] }
      const learned: string[] = [], set: Record<string, number> = { ...fixed }
      for (const [key, grams] of plate.foods) {
        const takes = hands.get(key), food = book.foods[key]
        if (!takes || !food || food.kind === 'taste' || fixed[key] !== undefined) continue
        const step = food.whole && food.unitGrams ? food.unitGrams : food.step
        set[key] = Math.max(step, round(grams * takes / step) * step)
        if (set[key] !== grams) learned.push(key)
      }
      return learned.length ? { ...servePlate(dish, goal, { ...order, fixed: set as Fixed }), learned } : { ...plate, learned }
    },
  }
}

/** The kitchens to look in: the ones the person chose, their regions, then all others. Pure never leaves Pure. */
export function kitchensAround(answers: MealPlan['answers'], book: Cookbook): [chosen: string[], region: string[], others: string[]] {
  const chosen = answers.kitchens[0] === 'pure' ? ['pure'] : [...answers.kitchens]
  if (chosen[0] === 'pure') return [chosen, [], []]
  const regions = new Set(book.kitchens.filter(({ id }) => chosen.includes(id)).map(({ region }) => region))
  const rest = book.kitchens.filter(({ id }) => id !== 'pure' && !chosen.includes(id))
  return [chosen, rest.filter(({ region }) => regions.has(region)).map(({ id }) => id), rest.filter(({ region }) => !regions.has(region)).map(({ id }) => id)]
}

export const simpler = (stop: Stop): Stop[] => ([2, 1, 0] as Stop[]).filter((each) => each < stop)

/** Lunch and dinner share their dishes, and so do a snack and the evening block. */
export type Kind = 'breakfast' | 'main' | 'snack'
export const kindOf = (meal: PlanMeal, enabled: readonly PlanMeal[]): Kind =>
  meal === 'breakfast' ? 'breakfast' : isMain(meal, enabled) ? 'main' : 'snack'
export const suits = (dish: CookbookDish, kind: Kind): boolean =>
  kind === 'main' ? dish.meal === 'lunch' || dish.meal === 'dinner' : dish.meal === kind

/** These say how a plate was weighed, so they go when it is weighed again. */
const OF_THE_SCALE: readonly PlanReason['kind'][] = ['goal_moved', 'your_hand', 'less_salt', 'bigger_earlier', 'smaller_earlier']

/** The same dish for another goal, with the reason why. What the person set by hand stays, and so does half the salty sauce. A
 * plate with a food nobody knows stays as it is. */
export function weighAgain(planned: PlannedDish, goal: Goal, reason: PlanReason | null, table: Table): PlannedDish {
  const dish = table.dish(planned.dish)
  if (!dish || planned.foods.some(([key]) => !table.book.foods[key])) return planned
  const plate = table.serve(dish, goal, planned)
  const lighter = planned.why?.some((why) => why.kind === 'less_salt') ? lessSalt(plate, goal, table.book) : null
  const why: PlanReason[] = [
    ...(planned.why ?? []).filter(({ kind }) => !OF_THE_SCALE.includes(kind)), ...(reason ? [reason] : []),
    ...plate.learned.map((food): PlanReason => ({ kind: 'your_hand', food })), ...(lighter ? [{ kind: 'less_salt' } as const] : []),
  ]
  const { sides: _sides, why: _why, ...rest } = planned
  return { ...rest, foods: (lighter ?? plate).foods, ...(plate.sides.length && { sides: plate.sides }), ...(why.length && { why }) }
}
