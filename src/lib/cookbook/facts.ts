import { activityCatalogMap, activityLogsForOwnerDate, blockFromActivityLog, estimateActivityDay, isGrowing, resolveActivityAdjustedTargets } from '../activity.ts'
import type { CoachClientPolicy } from '../coachPlatform.ts'
import type { FoodPreference, LoggedFoodEntry, LoggedMeal } from '../food.ts'
import type { IntroLanguage } from '../introLanguage.ts'
import { loggedKind, mealMomentIdFromIdempotencyKey, normalizeMealBlockSettings } from '../mealBlocks.ts'
import { timeZoneFromSettings, zonedClock } from '../mealTiming.ts'
import { goalPresetForPlan, type Targets } from '../nutrition.ts'
import { publishableNutritionPrescription } from '../nutritionTargetPresentation.ts'
import { personalTargetFor } from '../personalProtocol.ts'
import { guidedProgramForDate, simpleWorkoutPlans } from '../plan.ts'
import { todaysNutrition } from '../todaysNutrition.ts'
import type { AppData, Goal as ProfileGoal } from '../types.ts'
import type { EatenMeal, PlanFacts } from './goal.ts'
import { addDays } from './numbers.ts'
import type { Cookbook, Goal, MealPlan } from './types.ts'

/** What the app knows about a person, in the form the plan needs. It never asks for any of it. */

/** As far ahead as a plan is written, and as far back as one is kept (planStore.ts). */
const DAYS_AHEAD = 14, DAYS_BACK = 56

export type FactSources = {
  data: AppData
  meals: readonly LoggedMeal[]
  entries: readonly LoggedFoodEntry[]
  preferences: readonly FoodPreference[]
  foods: Cookbook['foods']
  policy: Pick<CoachClientPolicy, 'can_follow_coach_plan' | 'can_create_custom_workouts'>
  sponsored: boolean
  now: Date
}
/** `wants` is what the target does with energy, for "Your goal from your profile". */
export type KnownFacts = { today: string; wants: ProfileGoal; facts: PlanFacts }

const goalFrom = (targets: Targets | null): Goal | null => {
  const day = targets && publishableNutritionPrescription(targets)
  return day && { kcal: day.kcal, protein: day.protein_g, carbs: day.carbs_g, fat: day.fat_g }
}

const mealTimes = (settings: AppData['settings']): PlanFacts['meals'] =>
  normalizeMealBlockSettings(settings?.addons.meal_blocks).blocks.filter((block) => block.enabled).map(({ kind, time }) => ({ meal: kind, time }))
/** A moment of the person's own is none of the plan's meals. */
const mealOf = (meal: LoggedMeal): EatenMeal['meal'] => mealMomentIdFromIdempotencyKey(meal.client_idempotency_key ?? '')?.startsWith('custom:') ? null : loggedKind(meal)

/** Only what the days of the boxes ask for (prep.ts): the meals, the time and what is eaten today. For the places outside the plan. */
export function boxFacts({ profile, settings }: Pick<AppData, 'profile' | 'settings'>, meals: readonly LoggedMeal[], now: Date): Omit<KnownFacts, 'wants'> {
  const { date: today, time } = zonedClock(now, timeZoneFromSettings(settings)), goal: Goal = { kcal: 0, protein: 0, carbs: 0, fat: 0 }
  return { today, facts: { goal, lowest: 0, meals: mealTimes(settings), now: time,
    eaten: meals.filter((meal) => meal.user_id === profile?.user_id && meal.local_date === today).map((meal) => ({ day: today, meal: mealOf(meal), ...goal, foods: [] })) } }
}

/** Null while the app shows no daily target, because then there is nothing a plate could be fitted to. */
export function planFacts({ data, meals, entries, preferences, foods, policy, sponsored, now }: FactSources): KnownFacts | null {
  const { profile, settings } = data
  if (!profile || isGrowing(profile.birthdate, now)) return null
  const clock = zonedClock(now, timeZoneFromSettings(settings)), today = clock.date, owner = profile.user_id
  const nutrition = todaysNutrition(data, today), goal = goalFrom(nutrition?.targets ?? null)
  if (!nutrition || !goal) return null

  // The nutrition page moves today's number with what was done today. The plate must show the same one.
  const catalog = activityCatalogMap(data.activity_types)
  const watch = (settings?.addons.watch_activity_history ?? []).filter((each) => each.date === today).at(-1)
  const done = estimateActivityDay(nutrition.profile, activityLogsForOwnerDate(data.activity_logs, owner, today).map((log) => blockFromActivityLog(log, catalog)),
    catalog, goalPresetForPlan(nutrition.profile.goal, nutrition.plan).factor, watch?.active_calories)
  const todays = goalFrom(resolveActivityAdjustedTargets(nutrition.targets, done, Boolean(personalTargetFor(profile)))) ?? goal

  const training: Record<string, string> = {}
  for (let i = 0; i < DAYS_AHEAD && profile.training_time; i++) {
    const day = addDays(today, i), program = guidedProgramForDate(data, day, policy.can_follow_coach_plan, sponsored)
    if (simpleWorkoutPlans(data, program, day, false, policy.can_create_custom_workouts).some((plan) => plan.exercises.length > 0)) training[day] = profile.training_time
  }
  return {
    today, wants: nutrition.energyGoal,
    facts: {
      goal, goals: { [today]: todays }, lowest: profile.sex === 'female' ? 1200 : 1500, training, now: clock.time,
      meals: mealTimes(settings),
      hidden: preferences.filter((each) => each.user_id === owner && each.hidden).map((each) => each.food_id),
      eaten: eatenMeals(meals.filter((meal) => meal.user_id === owner && meal.local_date <= today && meal.local_date >= addDays(today, -DAYS_BACK)), entries, foods),
    },
  }
}

function eatenMeals(meals: readonly LoggedMeal[], entries: readonly LoggedFoodEntry[], foods: Cookbook['foods']): EatenMeal[] {
  const keyOf = new Map(Object.entries(foods).map(([key, food]) => [food.id, key]))
  const eaten = new Map(meals.map((meal): [string, EatenMeal['foods']] => [meal.id, []]))
  for (const entry of entries) {
    const row = entry.food_id ?? entry.snapshot_name
    eaten.get(entry.meal_id)?.push([keyOf.get(row) ?? row, entry.equivalent_amount])
  }
  return meals.map((meal) => ({
    day: meal.local_date, meal: mealOf(meal),
    kcal: meal.total_kcal, protein: meal.total_protein_g, carbs: meal.total_carbs_g, fat: meal.total_fat_g, foods: eaten.get(meal.id)!,
  }))
}

/** A guess to start from, one tap away from any other. */
const HOME: Partial<Record<IntroLanguage, string>> = { ro: 'romanian', th: 'thai' }

/** A plan nobody has saved yet, with what most people would answer. `seed` is any whole number. */
export const draftPlan = (goal: Goal, language: IntroLanguage, seed: number): MealPlan => ({
  v: 1, madeFor: goal, seed, days: {}, swaps: [], recipes: [], bought: {},
  answers: {
    diet: 'everything', leaveOut: [], stop: 0, kitchens: [HOME[language] ?? 'mediterranean'], way: 'tailored',
    appliances: ['kettle', 'microwave', 'hob', 'oven', 'blender'], guests: [],
  },
})
