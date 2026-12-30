import { inOrder, minuteOfDay } from './numbers.ts'
import type { Goal, PlanMeal } from './types'

/** The weights of `guideShare` in mealBlocks.ts. */
const WEIGHT: Record<PlanMeal, number> = { breakfast: 0.25, lunch: 0.3, dinner: 0.3, snack: 0.1, post_workout: 0.15 }

const weight = (meal: PlanMeal, enabled: readonly PlanMeal[]): number =>
  meal === 'post_workout' && !enabled.includes('dinner') ? WEIGHT.dinner : WEIGHT[meal]

/** One meal's part of the day. Without a dinner the evening block is the dinner. No plate carries more than half a day:
 * someone who only plans dinner gets half, and the screen says that the rest of the day is theirs. */
export const mealShare = (meal: PlanMeal, enabled: readonly PlanMeal[]): number =>
  Math.min(0.5, weight(meal, enabled) / enabled.reduce((total, each) => total + weight(each, enabled), 0))

export const scaled = (goal: Goal, by: number): Goal =>
  ({ kcal: goal.kcal * by, protein: goal.protein * by, carbs: goal.carbs * by, fat: goal.fat * by })

export const mealGoal = (day: Goal, meal: PlanMeal, enabled: readonly PlanMeal[]): Goal => scaled(day, mealShare(meal, enabled))

/** Something the person logged. Foods of the cookbook carry its keys, others any key of their own. */
export type EatenMeal = Goal & { day: string; meal: PlanMeal | null; foods: [food: string, grams: number][] }

/** What the app knows and the engine must not ask. */
export type PlanFacts = {
  goal: Goal
  /** Days with a target of their own. */
  goals?: Record<string, Goal>
  /** No day is planned under it: 1,200 kcal for women, 1,500 for everyone else. */
  lowest: number
  /** The meals that are switched on, with their time as HH:MM. */
  meals: { meal: PlanMeal; time: string }[]
  /** Day to the time a workout starts. */
  training?: Record<string, string>
  /** The time now, when the first planned day is today. */
  now?: string
  /** Foods the person hid, by key or by their row on the server. */
  hidden?: readonly string[]
  /** What was logged, in any order. */
  eaten?: readonly EatenMeal[]
}

export const inTime = (facts: Pick<PlanFacts, 'meals'>): { meal: PlanMeal; time: string }[] =>
  [...facts.meals].sort((a, b) => minuteOfDay(a.time) - minuteOfDay(b.time) || inOrder(a.meal, b.meal))

/** The last meal in the four hours before a workout and the first one in the four hours after it. */
export function aroundTraining(day: string, facts: PlanFacts): { before?: PlanMeal; after?: PlanMeal } {
  const clock = facts.training?.[day]
  if (!clock) return {}
  const start = minuteOfDay(clock), meals = inTime(facts)
  return {
    before: meals.filter(({ time }) => minuteOfDay(time) <= start && minuteOfDay(time) >= start - 240).at(-1)?.meal,
    after: meals.find(({ time }) => minuteOfDay(time) > start && minuteOfDay(time) <= start + 240)?.meal,
  }
}

export const dayGoal = (day: string, facts: PlanFacts): Goal => facts.goals?.[day] ?? facts.goal

/** The goal of one meal on one day. Around a workout the carbs move to the meal before and the protein to the meal after,
 * and fat, which sits heavy, leaves the meal before. The day stays the same. */
export function goalOf(day: string, meal: PlanMeal, facts: PlanFacts): Goal {
  const enabled = facts.meals.map((each) => each.meal), goal = mealGoal(dayGoal(day, facts), meal, enabled)
  const { before, after } = aroundTraining(day, facts)
  if (!before || !after || (meal !== before && meal !== after)) return goal
  const first = mealGoal(dayGoal(day, facts), before, enabled), sign = meal === before ? 1 : -1
  const carbs = goal.carbs + sign * first.carbs * 0.25
  const protein = goal.protein - sign * first.protein * 0.2
  const fat = goal.fat - sign * first.fat * 0.3
  return { kcal: goal.kcal + 4 * (carbs - goal.carbs) + 4 * (protein - goal.protein) + 9 * (fat - goal.fat), protein, carbs, fat }
}

/** On the first day a meal is over when it was logged or when its time passed more than two hours ago. */
export function stillToCome(day: string, meal: PlanMeal, facts: PlanFacts): boolean {
  if (facts.eaten?.some((each) => each.day === day && each.meal === meal)) return false
  const time = facts.meals.find((each) => each.meal === meal)?.time
  return !facts.now || !time || minuteOfDay(time) >= minuteOfDay(facts.now) - 120
}
