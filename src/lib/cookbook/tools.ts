import { findDish } from './dish.ts'
import { round } from './numbers.ts'
import type { Appliance, Cookbook, CookbookDish, CookbookStep, MealPlan, PlanAnswers, PlannedDish, StandIn, StoveWay } from './types'

/** What the tools of a kitchen can do. Another tool may do the work of one that is missing: `instead` in actions.json says which,
 * and a mark on the dish says what no rule can know. The iPhone does the same in PlanTools.swift. */

const CUTS = ['cut', 'halve', 'slice', 'hollow', 'shred', 'chop', 'grate', 'mash', 'crush', 'blend']

/** The steps on the stove that do what one step in the microwave does. Peas get a pot of their own next to the potatoes. */
function onStove(ways: readonly StoveWay[], foods: string[], cut: ReadonlySet<string>): CookbookStep[] {
  const takes = (food: string) => {
    const [whole, small = whole] = ways.find(([, minutes]) => minutes[food])?.[1][food] ?? []
    return (cut.has(food) ? small : whole) ?? 0
  }
  const way = ways.find(([, minutes]) => foods.some((food) => minutes[food]))
  if (!way) {
    const [action, { '': [minutes] }] = ways.find(([, each]) => each[''])!
    return [[action, foods, minutes]]
  }
  const rest = way[2] ? foods.filter((food) => !way[1][food]) : []
  if (!rest.some((food) => takes(food))) return [[way[0], foods, Math.max(...foods.map(takes))]]
  const mine = foods.filter((food) => way[1][food])
  return [[way[0], mine, Math.max(...mine.map(takes))], ...onStove(ways, rest, cut)]
}

/** The dish the way this kitchen cooks it: `missing` holds the tools nothing here stands in for, `madeWith` who stands in for whom,
 * and the steps and minutes are those of the tools at home. With every tool at home it is the dish itself. */
export function inKitchen(dish: CookbookDish, { appliances }: Pick<PlanAnswers, 'appliances'>, book: Pick<Cookbook, 'actions' | 'steps'>): CookbookDish {
  const gone = (dish.needs ?? []).filter((each) => !appliances.includes(each))
  if (!gone.length) return dish
  const lost = new Map<Appliance, StandIn[]>(), madeWith: Partial<Record<Appliance, Appliance>> = {}
  const soFar = new Set<string>(), cut = new Set<string>(), boiled = new Set<string>()
  let work = 0, wait = 0
  const steps = (book.steps[dish.id] ?? []).flatMap((step): CookbookStep[] => {
    const [action, foods, minutes, degrees] = step, { needs, instead = [] } = book.actions[action] ?? {}
    for (const food of foods) soFar.add(food)
    if (CUTS.includes(action)) for (const food of foods) cut.add(food)
    if (!needs || appliances.includes(needs)) return [step]
    const other = instead.find(({ tool }) => appliances.includes(tool) && (tool !== 'air_fryer' || dish.airFryer))
    if (!other) { lost.set(needs, instead); return [step] }
    madeWith[needs] = other.tool
    work += other.work ?? 0
    if (other.ways) {
      const pots = onStove([...dish.stove ?? [], ...other.ways], foods.length ? foods : [...soFar], cut)
      for (const [way, list] of pots) if (way === 'boil') for (const food of list) boiled.add(food)
      wait += Math.max(...pots.map(([, , takes]) => takes!)) - (minutes ?? 0)
      return pots.length > 1 ? pots : [[pots[0][0], foods, pots[0][2]]]
    }
    const takes = minutes == null ? undefined : round(minutes * (other.times ?? 1) + (other.more ?? 0)), heat = other.degrees ?? (degrees && degrees + (other.warmer ?? 0))
    wait += (takes ?? 0) - (minutes ?? 0) + (other.wait ?? 0)
    return [[other.action!, foods, ...(takes ? [takes] : []), ...(heat ? [heat] : [])] as unknown as CookbookStep]
  }).filter(([action, foods]) => action !== 'prick' || !foods.every((food) => boiled.has(food))) // only the microwave needs the holes
  for (const tool of gone) if (!madeWith[tool] && !lost.has(tool)) lost.set(tool, [])
  // Whoever gets the stove this dish needs has no use for a kettle any more.
  const missing = gone.filter((tool) => lost.has(tool) && !lost.get(tool)!.some((other) => lost.has(other.tool)))
  const longest = Math.max(0, ...steps.map(([action, , minutes]) => action === 'add_water' ? 0 : minutes ?? 0))
  return {
    ...dish, ...(missing.length && { missing }), ...(Object.keys(madeWith).length && { madeWith }), steps,
    work: dish.work + work, wait: Math.max(dish.wait + wait, dish.work + work, longest),
  }
}

/** Whether every dish of the week stays with these answers: a tool more, someone else at dinner and the other way to weigh take none
 * away. The same as `keepsDishes` in PlanTools.swift. */
export const keepsDishes = (old: PlanAnswers, next: PlanAnswers): boolean => (Object.keys(next) as (keyof PlanAnswers)[]).every((key) =>
  key === 'guests' || key === 'way' || (key === 'appliances' ? old.appliances.every((tool) => next.appliances.includes(tool)) : JSON.stringify(old[key]) === JSON.stringify(next[key])))

const stepsOf = (dish: CookbookDish, book: Pick<Cookbook, 'steps'>): CookbookStep[] => dish.steps ?? book.steps[dish.id] ?? []

const BOILS = ['boil', 'simmer', 'add_simmer', 'cook_rice']
/** The steps of this plate: what is on it now, and the water for its grams. `dish` is the recipe, the rest is a dish of the plan or
 * an open plate. A step whose foods are all gone goes with them. */
export function stepsFor(dish: CookbookDish, { foods, sides = [], instead = {} }: Pick<PlannedDish, 'foods' | 'sides' | 'instead'>, book: Pick<Cookbook, 'foods' | 'steps'>): CookbookStep[] {
  const total = (all: [string, number][]) => all.reduce((sum, [, grams]) => sum + grams, 0), isDry = (key: string) => book.foods[key]?.state === 'dry'
  const size = total(foods.filter(([key]) => !sides.includes(key))) / Math.max(1, total(dish.foods))
  return stepsOf(dish, book).flatMap((step): CookbookStep[] => {
    const [action, named, amount] = step, next: CookbookStep = [...step]
    next[1] = [...new Set(named.flatMap((key) => {
      const now = instead[key] ?? key, isOn = foods.some(([food]) => food === now)
      // Beans from a tin in the place of dry ones need no water. Bread in the place of bread does.
      const isSoaked = now === key || isDry(now) || (action !== 'soak_overnight' && (action !== 'soak' || !isDry(key)))
      return isOn && isSoaked ? [now] : []
    }))]
    if (named.length && !next[1].length) return []
    // What comes out of a tin is cooked, so it only gets warm.
    if (amount && named.length && BOILS.includes(action) && named.every((key) => isDry(key) && ['drained', 'cooked'].includes(book.foods[instead[key]]?.state))) next[2] = Math.min(amount, 5)
    if (action === 'add_water' && amount) next[2] = Math.max(10, round(amount * size / 10) * 10) // millilitres, not minutes
    return [next]
  })
}

/** How long these steps cook a food through, and whether it lies in water overnight before. "Bake 40 min" without a food means all of it. */
export function heatOf(key: string, steps: CookbookStep[], { actions }: Pick<Cookbook, 'actions'>): { minutes: number; isSoaked: boolean } {
  const from = steps.findIndex(([, named]) => named.includes(key))
  const cooked = steps.filter(([action, named], at) => actions[action]?.cooks && (named.includes(key) || (!named.length && from >= 0 && at > from)))
  return { minutes: cooked.reduce((sum, [, , minutes]) => sum + (minutes ?? 0), 0), isSoaked: steps.some(([action, named]) => action === 'soak_overnight' && named.includes(key)) }
}

/** Whether one of these steps takes the night: something soaks, rests or cooks for five hours or more. */
export const isOvernight = (steps: CookbookStep[]): boolean =>
  steps.some(([action, , minutes]) => action.endsWith('_overnight') || (action !== 'add_water' && (minutes ?? 0) >= 300))

/** A dish of the plan the way this kitchen cooks it. Undefined for a recipe of the person. */
export function cookedAt(id: string, { answers }: Pick<MealPlan, 'answers'>, book: Cookbook): CookbookDish | undefined {
  const dish = findDish(id, [], book)
  return dish && inKitchen(dish, answers, book)
}

/** Dishes that lack fewer tools come first. */
export const lacks = (dish: CookbookDish): number => dish.missing?.length ?? 0
