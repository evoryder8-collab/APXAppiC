import { dayGoal, mealShare, type PlanFacts } from './goal.ts'
import { addDays } from './numbers.ts'
import { MEALS } from './shopping.ts'
import type { Cookbook, Goal, MealPlan, PlanMeal } from './types'

/** The health limits of a plan, see "Engine" in docs/MEAL-PLAN.md. */

export const LIMITS = {
  kcalOff: 0.05, fibre: 25, greens: 400, saltDay: 6, saltWeek: 5, freeSugar: 0.1, mealProtein: 20,
  saturated: 0.1, redMeat: 350, processedMeat: 100, sameDish: 3, sameBreakfast: 4,
} as const

/** What one plate adds to the limits. `greens` are vegetables and fruit, `red` is the cooked weight. */
export type Count = {
  kcal: number; protein: number; fibre: number; salt: number; saturated: number; freeSugar: number; greens: number
  red: number; processed: number; whole: number; refined: number; oily: number; ultra: number
}
type Foods = Pick<Cookbook, 'foods'>

export const nothing = (): Count => ({
  kcal: 0, protein: 0, fibre: 0, salt: 0, saturated: 0, freeSugar: 0, greens: 0, red: 0, processed: 0, whole: 0, refined: 0, oily: 0, ultra: 0,
})

export function countPlate(foods: readonly [food: string, grams: number][], book: Foods): Count {
  const sum = nothing()
  for (const [key, grams] of foods) {
    const food = book.foods[key]
    if (!food) continue
    const has = (tag: string) => food.tags.includes(tag), kcal = food.kcal * grams / 100
    sum.kcal += kcal
    sum.protein += food.protein * grams / 100
    sum.fibre += food.fibre * grams / 100
    sum.salt += food.salt * grams / 100
    sum.saturated += (food.saturated ?? food.fat / 2) * grams / 100
    if (has('sweet')) sum.freeSugar += (food.sugar ?? food.carbs) * grams / 100
    if (has('veg') || has('fruit')) sum.greens += grams
    if (has('red')) sum.red += food.state === 'raw' ? grams * (food.cooked ?? 0.7) : grams
    if (has('processed')) sum.processed += grams
    if (has('whole')) sum.whole += kcal
    else if (food.kind === 'starch' && (has('gluten') || food.family === 'rice' || food.family === 'bread')) sum.refined += kcal
    if (has('oily')) sum.oily += grams
    if (has('ultra')) sum.ultra += kcal
  }
  return sum
}

export type Limit =
  | 'kcal' | 'lowest' | 'protein' | 'fibre' | 'greens' | 'salt_day' | 'free_sugar' | 'meal_protein'
  | 'salt_week' | 'saturated' | 'red_meat' | 'processed_meat' | 'same_dish' | 'no_dish' | 'variety'
/** What would make it work again, the most likely thing first. Leaving out less is never one of them. */
export type Help = 'goal_tailored' | 'another_meal' | 'protein_powder' | 'another_kitchen' | 'cook_more' | 'more_appliances' | 'unhide'
/** A limit the plan could not keep. `variety` is not a health limit: the kitchen has too few dishes, so one comes back. */
export type GaveWay = { limit: Limit; day?: string; meal?: PlanMeal; is: number; aim: number; helps: Help[] }

/** Main meals carry at least 20 g protein. Without a dinner the evening block is one. */
export const isMain = (meal: PlanMeal, enabled: readonly PlanMeal[]): boolean =>
  meal !== 'snack' && (meal !== 'post_workout' || !enabled.includes('dinner'))

export type DayCount = { day: string; /** The part of the day the plan covers. */ share: number; goal: Goal; sum: Count; meals: { meal: PlanMeal; protein: number }[] }

export function countDay(plan: MealPlan, day: string, facts: PlanFacts, book: Foods): DayCount {
  const enabled = facts.meals.map((each) => each.meal), sum = nothing(), meals: DayCount['meals'] = []
  let share = 0
  for (const meal of MEALS) {
    const planned = plan.days[day]?.[meal]
    if (!planned || !enabled.includes(meal)) continue
    const count = countPlate(planned.foods, book)
    for (const key of Object.keys(sum) as (keyof Count)[]) sum[key] += count[key]
    share += mealShare(meal, enabled)
    meals.push({ meal, protein: count.protein })
  }
  return { day, share, goal: dayGoal(day, facts), sum, meals }
}

type Broken = Omit<GaveWay, 'helps'>

/** The limits of one day, in proportion when the plan only covers a part of it. */
export function brokenDay({ day, share, goal, sum, meals }: DayCount, facts: PlanFacts): Broken[] {
  const broken: Broken[] = [], enabled = facts.meals.map((each) => each.meal)
  const add = (limit: Limit, is: number, aim: number, meal?: PlanMeal) => broken.push({ limit, day, ...(meal && { meal }), is, aim })
  if (!meals.length) return broken
  const kcal = goal.kcal * share, lowest = Math.min(facts.lowest, goal.kcal) * share
  if (sum.kcal < lowest - 1e-6) add('lowest', sum.kcal, lowest)
  else if (Math.abs(sum.kcal - kcal) > kcal * LIMITS.kcalOff + 1e-6) add('kcal', sum.kcal, kcal)
  if (sum.protein < goal.protein * share - 1e-6) add('protein', sum.protein, goal.protein * share)
  for (const { meal, protein } of meals) if (isMain(meal, enabled) && protein < LIMITS.mealProtein - 1e-6) add('meal_protein', protein, LIMITS.mealProtein, meal)
  if (sum.freeSugar * 4 > sum.kcal * LIMITS.freeSugar + 1e-6) add('free_sugar', sum.freeSugar, sum.kcal * LIMITS.freeSugar / 4)
  if (share < 0.5) return broken // one meal of a day says nothing about its fibre or salt
  if (sum.fibre < LIMITS.fibre * share - 1e-6) add('fibre', sum.fibre, LIMITS.fibre * share)
  if (sum.greens < LIMITS.greens * share - 1e-6) add('greens', sum.greens, LIMITS.greens * share)
  if (sum.salt > LIMITS.saltDay * share + 1e-6) add('salt_day', sum.salt, LIMITS.saltDay * share)
  return broken
}

/** What the person could change so that a limit holds again. */
export function helpsFor(limit: Limit, { answers }: MealPlan, facts: PlanFacts): Help[] {
  const helps: Help[] = [], energy = limit === 'kcal' || limit === 'lowest', protein = limit === 'protein' || limit === 'meal_protein'
  if (answers.way === 'original' && (energy || protein || limit === 'fibre')) helps.push('goal_tailored')
  if (energy && facts.meals.length < 4) helps.push('another_meal')
  if (protein) helps.push('protein_powder')
  if (answers.kitchens.length < 3 || answers.kitchens[0] === 'pure') helps.push('another_kitchen')
  if (answers.stop < 3) helps.push('cook_more')
  if (answers.appliances.length < 4) helps.push('more_appliances')
  if (facts.hidden?.length) helps.push('unhide')
  return helps
}

/** Every limit that does not hold in the seven days up to and including the last one. */
export function brokenWeek(plan: MealPlan, last: string, facts: PlanFacts, book: Foods): GaveWay[] {
  const days: DayCount[] = [], uses = new Map<string, { times: number; light: boolean }>()
  for (let i = 6; i >= 0; i--) {
    const day = addDays(last, -i), count = countDay(plan, day, facts, book)
    if (!count.meals.length) continue
    days.push(count)
    for (const { meal } of count.meals) {
      const { dish, box } = plan.days[day][meal]!
      if (box) continue // five days from one pot are what the person wanted
      const light = meal === 'breakfast' || !isMain(meal, facts.meals.map((each) => each.meal))
      const seen = uses.get(dish) ?? { times: 0, light: true }
      uses.set(dish, { times: seen.times + 1, light: seen.light && light })
    }
  }
  const broken = days.flatMap((day) => brokenDay(day, facts))
  const total = (key: keyof Count) => days.reduce((sum, day) => sum + day.sum[key], 0)
  const share = days.reduce((sum, day) => sum + day.share, 0)
  const over = (limit: Limit, is: number, aim: number) => { if (is > aim + 1e-6) broken.push({ limit, is, aim }) }
  if (share >= 2) over('salt_week', total('salt') / share, LIMITS.saltWeek)
  if (share >= 2) over('saturated', total('saturated') * 9 / total('kcal'), LIMITS.saturated)
  over('red_meat', total('red'), LIMITS.redMeat)
  over('processed_meat', total('processed'), LIMITS.processedMeat)
  for (const { times, light } of uses.values()) over('same_dish', times, light ? LIMITS.sameBreakfast : LIMITS.sameDish)
  return broken.map((each) => ({ ...each, helps: helpsFor(each.limit, plan, facts) }))
}
