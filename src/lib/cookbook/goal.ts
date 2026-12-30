import type { Goal, PlanMeal } from './types'

/** The weights of `guideShare` in mealBlocks.ts. */
const WEIGHT: Record<PlanMeal, number> = { breakfast: 0.25, lunch: 0.3, dinner: 0.3, snack: 0.1, post_workout: 0.15 }

const weight = (meal: PlanMeal, enabled: readonly PlanMeal[]): number =>
  meal === 'post_workout' && !enabled.includes('dinner') ? WEIGHT.dinner : WEIGHT[meal]

/** One meal's part of the day. Without a dinner the evening block is the dinner. */
export const mealShare = (meal: PlanMeal, enabled: readonly PlanMeal[]): number =>
  weight(meal, enabled) / enabled.reduce((total, each) => total + weight(each, enabled), 0)

export const scaled = (goal: Goal, by: number): Goal =>
  ({ kcal: goal.kcal * by, protein: goal.protein * by, carbs: goal.carbs * by, fat: goal.fat * by })

export const mealGoal = (day: Goal, meal: PlanMeal, enabled: readonly PlanMeal[]): Goal => scaled(day, mealShare(meal, enabled))
