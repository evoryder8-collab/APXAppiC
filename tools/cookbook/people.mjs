/** Made-up people for the simulation and the cases. The day's goal is worked out as in EnergyEngine.swift, with the floors of
 * docs/MEAL-PLAN.md: 1,200 or 1,500 kcal, protein at most 35 % of the kcal. */
const PAL = { sedentary: 1.2, light: 1.375, moderate: 1.55, very: 1.725 }, PROTEIN = { sedentary: 1.6, light: 1.75, moderate: 1.9, very: 2 }
const GOAL = { lose: { by: 0.88, protein: 0.2, fat: 0.25, floor: 0.7 }, stay: { by: 1, protein: 0, fat: 0.275, floor: 0.8 }, build: { by: 1.07, protein: -0.1, fat: 0.28, floor: 0.8 } }

export function dayOf({ sex, kg, cm, age, level, goal }) {
  const aim = GOAL[goal], rest = 10 * kg + 6.25 * cm - 5 * age + (sex === 'man' ? 5 : -161), lowest = sex === 'man' ? 1500 : 1200
  const kcal = Math.max(lowest, Math.round(rest * PAL[level] * aim.by))
  const protein = Math.round(Math.min(kcal * 0.35 / 4, kg * Math.min(2.4, Math.max(1.6, PROTEIN[level] + aim.protein))))
  const fat = Math.round(Math.max(kg * aim.floor, kcal * aim.fat / 9))
  return { goal: { kcal, protein, fat, carbs: Math.max(0, Math.floor((kcal - protein * 4 - fat * 9) / 4)) }, lowest }
}

const TIME = { breakfast: '07:00', lunch: '13:00', snack: '16:00', dinner: '19:00', post_workout: '21:00' }
export const mealsOf = (...meals) => (meals.length ? meals : ['breakfast', 'lunch', 'snack', 'dinner']).map((meal) => ({ meal, time: TIME[meal] }))
export const EVERYTHING = ['kettle', 'microwave', 'hob', 'oven', 'grill', 'air_fryer', 'rice_cooker', 'blender']

export const newPlan = (goal, answers = {}, seed = 7) => ({
  v: 1, answers: { diet: 'everything', leaveOut: [], stop: 1, kitchens: ['mediterranean'], way: 'tailored', appliances: EVERYTHING, guests: [], ...answers },
  madeFor: goal, seed, days: {}, swaps: [], recipes: [], bought: {},
})
