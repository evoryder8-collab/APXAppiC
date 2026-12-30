import { activityBmr, usualBurn } from './activity.ts'
import { computeTargets, energyGoalOf, goalPresetForPlan, goalPresetsForPlan, nutritionPlanContext, presetForPerson } from './nutrition.ts'
import { weighedProfile } from './strengthProgress.ts'
import type { AppData } from './types.ts'

/** Use the same weight as the Avatar. A historical view can then apply the goals saved for that day. */
export function todaysNutrition(data: AppData, today: string) {
  const profile = weighedProfile(data, today)
  if (!profile) return null
  const addons = data.settings?.user_id === profile.user_id ? data.settings.addons : undefined
  const plan = nutritionPlanContext(addons?.training_induction ?? addons?.training_induction_baseline)
  const asOf = new Date(today + 'T12:00:00Z')
  const targets = computeTargets(profile, plan, { asOf, restingEnergy: activityBmr(profile, asOf) })
  const burn = usualBurn(profile, asOf)
  const presets = goalPresetsForPlan(plan).map((preset) => presetForPerson(preset, profile, burn))
  const energyGoal = energyGoalOf(presetForPerson(goalPresetForPlan(profile.goal, plan), profile, burn))
  return { profile, plan, targets, presets, energyGoal }
}
