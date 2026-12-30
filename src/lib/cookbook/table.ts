import { dishFor, isPure, mayEat, plainChicken, sidesFor } from './eater.ts'
import type { PlanFacts } from './goal.ts'
import { isMain } from './limits.ts'
import { learnHand, learnSwaps } from './learn.ts'
import { inOrder, round } from './numbers.ts'
import { changedDish, lessSalt, servePlate, takenOff, type Amount, type Fixed, type Plate } from './plate.ts'
import { inKitchen, lacks } from './tools.ts'
import type { Cookbook, CookbookDish, Goal, MealPlan, PlanMeal, PlannedDish, PlanReason, Stop, Way } from './types'
import { CAUTIONS, type Caution } from './types.ts'

/** Everything about one person's table that the functions of a plan share. Made anew for every call and never kept. */
export type Table = {
  plan: MealPlan
  facts: PlanFacts
  book: Cookbook
  /** The dishes this person may eat and can cook with the tools at home, as they get them. The app chooses from these. */
  offered: CookbookDish[]
  /** Those and the dishes that lack a tool, for a list the person looks through. */
  listed: CookbookDish[]
  /** Foods that stopped coming because they were swapped away. */
  away: string[]
  /** Those and the foods the person hid. */
  hidden: ReadonlySet<string>
  dish: (id: string) => CookbookDish | undefined
  /** The warnings of what lies on the plate now, each once and always in the same order. */
  cautions: (foods: PlannedDish['foods']) => Caution[]
  /** Pure offers its own dishes and every pure one of the others. */
  isOf: (dish: CookbookDish, kitchen: string) => boolean
  /** Weighs a dish with the hand the plan has learned, and with everything the person changed on it (`own`). */
  serve: (dish: CookbookDish, goal: Goal, own?: Omit<PlannedDish, 'dish'>) => Plate & { learned: string[] }
}

export function ownDish(recipe: MealPlan['recipes'][number]): CookbookDish {
  return {
    id: recipe.id.startsWith('own:') ? recipe.id : `own:${recipe.id}`, kitchen: 'own', stop: 0, score: 0, work: 0, wait: 0, serves: recipe.serves,
    meal: recipe.meal, foods: recipe.foods.map(([food, grams]) => [food, grams / Math.max(1, recipe.serves)]), contains: [],
    ...(recipe.unknown?.length && { unknown: true }),
  }
}

export function setTable(plan: MealPlan, facts: PlanFacts, book: Cookbook): Table {
  const { answers } = plan, swaps = learnSwaps(plan), hands = learnHand(facts.eaten ?? [], plan)
  const hidden = new Set([...facts.hidden ?? [], ...swaps.foods])
  const mine = new Map<string, CookbookDish>()
  for (const dish of book.dishes) mine.set(dish.id, inKitchen(dishFor(dish, answers, book), answers, book))
  for (const recipe of plan.recipes) mine.set(ownDish(recipe).id, ownDish(recipe))
  const pure = new Set(answers.kitchens.includes('pure') ? [...mine.values()].filter((dish) => isPure(dish, book)).map(({ id }) => id) : [])
  const listed = [...mine.values()].filter((dish) => !swaps.dishes.includes(dish.id) && mayEat(dish, answers, hidden, book))
  return {
    plan, facts, book, away: swaps.foods, hidden, listed, offered: listed.filter((dish) => !lacks(dish)),
    dish: (id) => mine.get(id),
    cautions: (foods) => CAUTIONS.filter((caution) => foods.some(([key]) => book.foods[key]?.caution === caution)),
    isOf: (dish, kitchen) => dish.kitchen === kitchen || (kitchen === 'pure' && pure.has(dish.id)),
    serve(dish, goal, own) {
      const mine = own ? changedDish(dish, own, book) : dish, way = own?.way ?? answers.way
      const beside = Object.entries(own?.instead ?? {}).flatMap(([old, now]) => own?.sides?.includes(now) && !dish.foods.some(([key]) => key === old) ? [now] : [])
      const order = { way, sides: sidesFor(mine, answers, hidden, book), beside, book }
      const fixed: Record<string, number> = {}
      for (const [key, grams] of own?.foods ?? []) if (own?.hand?.includes(key)) fixed[key] = grams
      const plate = servePlate(mine, goal, { ...order, fixed })
      if (way === 'original' || !hands.size) return { ...plate, learned: [] }
      const learned: string[] = [], set: Record<string, number> = { ...fixed }
      for (const [key, grams] of plate.foods) {
        const takes = hands.get(key), food = book.foods[key]
        if (!takes || !food || food.kind === 'taste' || fixed[key] !== undefined) continue
        const step = food.whole && food.unitGrams ? food.unitGrams : food.step
        set[key] = Math.max(step, round(grams * takes / step) * step)
        if (set[key] !== grams) learned.push(key)
      }
      return learned.length ? { ...servePlate(mine, goal, { ...order, fixed: set as Fixed }), learned } : { ...plate, learned }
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

/** A plate with a dish or a food this version does not know stays as it is. */
const isKnown = (planned: PlannedDish, table: Table) => !!table.dish(planned.dish) && planned.foods.every(([key]) => table.book.foods[key])

/** The same dish for another goal, with the reason why, or without one for "Fit the rest". What the person set by hand stays, and
 * so does half the salty sauce. */
export function weighAgain(planned: PlannedDish, goal: Goal, reason: PlanReason | null, table: Table): PlannedDish {
  if (!isKnown(planned, table)) return planned
  const dish = table.dish(planned.dish)!, plate = table.serve(dish, goal, planned), isOn = (food: string) => plate.foods.some(([key]) => key === food)
  const lighter = planned.why?.some((why) => why.kind === 'less_salt') ? lessSalt(plate, goal, table.book, planned.hand) : null
  const why: PlanReason[] = [
    ...(planned.why ?? []).filter((why) => !OF_THE_SCALE.includes(why.kind)
      && ((why.kind !== 'leftover' && why.kind !== 'plain_chicken') || isOn(why.food))),
    ...(reason ? [reason] : []),
    ...plate.learned.map((food): PlanReason => ({ kind: 'your_hand', food })), ...(lighter ? [{ kind: 'less_salt' } as const] : []),
  ]
  // Olive oil the app put there since, for Pure, belongs to the steps as well.
  const instead = { ...Object.fromEntries(Object.entries(dish.instead ?? {}).filter(([, now]) => isOn(now))), ...planned.instead }
  const { sides: _sides, why: _why, ...rest } = planned
  return {
    ...rest, foods: (lighter ?? plate).foods, ...(plate.sides.length && { sides: plate.sides }), ...(Object.keys(instead).length && { instead }),
    ...(why.length && { why }),
  }
}

/** Why there is plain chicken on this plate and not the one from the shop. */
export function chickenWhy(id: string, foods: readonly Amount[], table: Table): PlanReason[] {
  const food = plainChicken(table.dish(id))
  return food && foods.some(([key]) => key === food) ? [{ kind: 'plain_chicken', food }] : []
}

/** A weighed dish the way it goes into a plan. */
export function intoPlan(dish: CookbookDish, { foods, sides }: Plate, way: Way, reasons: PlanReason[], table: Table): PlannedDish {
  const why = [...chickenWhy(dish.id, foods, table), ...reasons]
  return {
    dish: dish.id, foods, ...(sides.length && { sides }), way, ...(dish.off && { hand: dish.off }), ...(dish.instead && { instead: dish.instead }),
    ...(why.length && { why }),
  }
}

/** "I don't have sardines." From now on the other food is part of this planned dish, and the dish is weighed again. */
export function putInstead(planned: PlannedDish, food: string, other: string, goal: Goal, table: Table): PlannedDish {
  if (food === other || !table.book.foods[other] || !isKnown(planned, table)) return planned
  const { instead: before = {}, hand: set = [], ...rest } = planned, instead: Record<string, string> = {}
  for (const [old, now] of Object.entries(before)) {
    const next = now === food ? other : now
    if (next !== old) instead[old] = next
  }
  const inRecipe = table.dish(planned.dish)!.foods.some(([key]) => key === food)
  if (!(food in before) && (inRecipe || !Object.values(before).includes(food))) instead[food] = other
  const hand = set.filter((key) => key !== food && (key !== other || planned.foods.some(([each]) => each === other)))
  return weighAgain({
    ...rest, foods: planned.foods.filter(([key]) => key !== food), sides: planned.sides?.map((key) => key === food ? other : key),
    ...(hand.length && { hand }), ...(Object.keys(instead).length && { instead }), mine: true,
  }, goal, null, table)
}

/** "I don't have this", and nothing takes its place. */
export function takeOff(planned: PlannedDish, food: string, goal: Goal, table: Table): PlannedDish {
  if (!isKnown(planned, table)) return planned
  const without = { ...planned, foods: planned.foods.filter(([key]) => key !== food), sides: planned.sides?.filter((key) => key !== food) }
  return weighAgain({ ...without, hand: [...(planned.hand ?? []).filter((key) => key !== food), food], mine: true }, goal, null, table)
}

/** What belongs into `plan.swaps` when the person changed this meal to `now`: the foods they replaced or took off, once a meal.
 * What "Fit the rest" lets go does not, and neither does what the app itself replaced. */
export function swappedAway({ plan, dish }: Table, day: string, meal: PlanMeal, now: PlannedDish): MealPlan['swaps'] {
  const given = (planned: PlannedDish) => [...Object.keys(planned.instead ?? {}), ...takenOff(planned)]
  const before = plan.days[day]?.[meal], known = [...Object.keys(dish(now.dish)?.instead ?? {}), ...(before?.dish === now.dish ? given(before) : [])]
  const isTold = (food: string) => plan.swaps.some((swap) => swap.day === day && swap.meal === meal && swap.food === food)
  return [...new Set(given(now))].filter((food) => !known.includes(food) && !isTold(food)).sort(inOrder).map((food) => ({ day, meal, dish: now.dish, food }))
}
