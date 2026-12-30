import { ACTIVITY_MULTIPLIERS, allowedEnergy, computeMacroTargets, energyGoalOf } from '../nutrition.ts'
import type { ActivityLevel } from '../types.ts'
import type { Goal, Guest } from './types.ts'

/** Middle height and age. The app asks for neither, and together they move a dinner by less than one step of a food. */
const HEIGHT = { female: 166, male: 179 }, AGE = 32
const FACTOR: Record<Guest['goal'], number> = { recomp: 0.88, maintain: 1, bulk: 1.07 }

/** Who counts at every dinner: those named under "Who else eats dinner?", and nobody who was only picked on a plate. */
export const eatAlong = (guests: readonly Guest[]): Guest[] => guests.filter((guest) => !guest.onPlate)

/** The day of someone the app does not know, worked out by the rules of everyone's target, with the same lowest energy. */
export function guestDay({ sex, kg, goal, level }: Omit<Guest, 'id' | 'name'>): Goal {
  const height_cm = HEIGHT[sex], moves = level in ACTIVITY_MULTIPLIERS ? level as ActivityLevel : 'light'
  const rest = 10 * kg + 6.25 * height_cm - 5 * AGE + (sex === 'male' ? 5 : -161)
  const burn = rest * ACTIVITY_MULTIPLIERS[moves].factor
  const allowed = allowedEnergy(FACTOR[goal], { weight_kg: kg, height_cm, sex }, burn), kcal = Math.round(burn * allowed.factor)
  const { protein_g, carbs_g, fat_g } = computeMacroTargets(kg, moves, energyGoalOf(allowed), kcal)
  return { kcal, protein: protein_g, carbs: carbs_g, fat: fat_g }
}
