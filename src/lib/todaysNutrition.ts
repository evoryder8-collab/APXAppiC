import { computeTargets, nutritionPlanContext } from './nutrition.ts'
import { weighedProfile } from './strengthProgress.ts'
import type { AppData } from './types.ts'

/** Use the same weight as the Avatar. A historical view can then apply the goals saved for that day. */
export function todaysNutrition(data: AppData, today: string) {
  const profile = weighedProfile(data, today)
  if (!profile) return null
  const addons = data.settings?.user_id === profile.user_id ? data.settings.addons : undefined
  const plan = nutritionPlanContext(addons?.training_induction ?? addons?.training_induction_baseline)
  const targets = computeTargets(profile, plan, { asOf: new Date(today + 'T12:00:00Z') })
  return { profile, plan, targets }
}
