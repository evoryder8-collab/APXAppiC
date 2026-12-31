import type { LoggedFoodEntry, LoggedMeal, NutritionBasis } from './food'
import { loggedKind, type MealBlockKind } from './mealBlocks.ts'

/** How long a meal took. The person types the finish; the start is worked out from it, shown with "about" and never
    stored. EatingTime.swift is the same rule, and tests/fixtures/eating-time.json holds both to the same answers. */

export type EatenMeal = { kind: MealBlockKind; kcal: number; drink: boolean }

/** A start the person typed, by meal id in the settings add-ons: how long the meal took, the average minutes it was
    measured against (0 teaches nothing), and when it was typed, on the person's own clock. No minutes: taken back. */
export type EatingTime = { at: string; base: number; minutes: number }
export type EatingTimes = Record<string, EatingTime>

export const EATING_TIMES = 'eating_times'
/** Minutes. */
export const LONGEST_MEAL = 240
const WITHOUT_KCAL: Record<MealBlockKind, number> = { breakfast: 10, lunch: 15, dinner: 25, snack: 5, post_workout: 5 }

const clamp = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value))

/** The minutes an average eater takes. */
export function eatingBase({ kind, kcal, drink }: EatenMeal): number {
  if (drink) return 5
  return kcal > 0 ? (5 + kcal / 60) * (kind === 'dinner' ? 1.25 : 1) : WITHOUT_KCAL[kind]
}

/** The minutes a person with this pace takes. */
export const eatingMinutes = (meal: EatenMeal, pace: number): number =>
  meal.drink ? 5 : Math.round(clamp(eatingBase(meal) * pace, 5, 60))

/** 1 is average, 2 takes twice as long. The first typed starts teach the most, and one odd meal cannot take over. */
export const learnedPace = (typed: readonly Pick<EatingTime, 'base' | 'minutes'>[]): number =>
  typed.reduce((pace, { base, minutes }, count) => pace + (clamp(minutes / base, 0.5, 2.5) - pace) / Math.min(count + 2, 5), 1)

const inOrder = (times: EatingTimes) => Object.entries(times)
  .sort(([left, a], [right, b]) => a.at < b.at || (a.at === b.at && left < right) ? -1 : 1)

const teaching = (times: EatingTimes) => inOrder(times).flatMap(([, time]) => time.base > 0 && time.minutes > 0 ? [time] : [])
/** Rounded as it is stored. */
const typedBase = (meal: EatenMeal) => meal.drink ? 0 : Math.round(eatingBase(meal) * 10) / 10

/** The pace known on this day. What is learned later never moves the scores of the days before. */
export const paceOn = (times: EatingTimes, day: string): number =>
  learnedPace(teaching(times).filter(({ at }) => at.slice(0, 10) <= day))

/** The minutes the app expects for such a meal once this typed start is saved. */
export const nextMinutes = (times: EatingTimes, meal: EatenMeal, minutes: number): number =>
  eatingMinutes(meal, learnedPace([...teaching(times), { base: typedBase(meal), minutes }]))

/** Only things to drink. A powder with this much protein is stirred into one. */
export const isDrink = (foods: readonly { basis: NutritionBasis; protein: number | null }[]): boolean =>
  foods.length > 0 && foods.every(({ basis, protein }) => basis === 'per_100ml' || (protein ?? 0) >= 60)

const eaten = (meal: LoggedMeal, entries: readonly LoggedFoodEntry[]): EatenMeal => ({
  kind: loggedKind(meal), kcal: meal.total_kcal,
  drink: isDrink(entries.filter((entry) => entry.meal_id === meal.id)
    .map((entry) => ({ basis: entry.snapshot_nutrition_basis, protein: entry.snapshot_protein_100 }))),
})

/** How long this meal took: what the person typed, or else the guess. */
export const mealMinutes = (meal: LoggedMeal, entries: readonly LoggedFoodEntry[], times: EatingTimes): number =>
  times[meal.id]?.minutes || eatingMinutes(eaten(meal, entries), paceOn(times, meal.local_date))

export function readEatingTimes(stored: unknown): EatingTimes {
  if (!stored || typeof stored !== 'object' || Array.isArray(stored)) return {}
  return Object.fromEntries(Object.entries(stored as Record<string, Partial<EatingTime> | null>).flatMap(([id, time]) =>
    typeof time?.at === 'string' && /^\d{4}-\d\d-\d\dT/.test(time.at) && typeof time.base === 'number' && time.base >= 0
      && Number.isInteger(time.minutes) && time.minutes! >= 0 && time.minutes! <= LONGEST_MEAL
      ? [[id.toLowerCase(), { at: time.at, base: time.base, minutes: time.minutes! }]] : []))
}

// shortcut: the newest 200, so the settings row stays small; the days before the oldest one count with the average pace.
const newest = (times: EatingTimes): EatingTimes => Object.fromEntries(inOrder(times).slice(-200))

/** Two devices' typed starts. Of one meal the later one stands. */
export function joinEatingTimes(one: unknown, other: unknown): EatingTimes {
  const joined = readEatingTimes(one)
  for (const [id, time] of Object.entries(readEatingTimes(other))) if (!joined[id] || time.at > joined[id].at) joined[id] = time
  return newest(joined)
}

/** The server's add-ons with the typed starts this device holds and the server lacks: an iPhone writes the whole
    settings row, so a copy it loaded earlier can go over a start typed here. */
export function keepingEatingTimes<T extends Record<string, unknown>>(server: T, held: Record<string, unknown> | undefined): T {
  const [stored, joined] = [readEatingTimes(server[EATING_TIMES]), joinEatingTimes(server[EATING_TIMES], held?.[EATING_TIMES])]
  return Object.entries(joined).some(([id, { at }]) => stored[id]?.at !== at) ? { ...server, [EATING_TIMES]: joined } : server
}

/** The typed starts after a meal is saved. The website saves an edited meal under a new id, so its start goes along.
    `minutes`: what was typed, null when a typed start no longer fits, undefined to leave it as it was. */
export function savingEatingTime(times: EatingTimes, meal: LoggedMeal, entries: readonly LoggedFoodEntry[],
  { at, previousId, minutes }: { at: string; previousId?: string | null; minutes?: number | null }): EatingTimes {
  const previous = previousId ? times[previousId] : undefined
  const length = minutes === undefined ? previous?.minutes ?? 0 : minutes ?? 0
  if (!length && !previous?.minutes) return times
  return newest({
    ...times,
    ...(previousId && previous && { [previousId]: { at, base: 0, minutes: 0 } }),
    ...(length && { [meal.id]: { at: length === previous?.minutes ? previous.at : at, base: typedBase(eaten(meal, entries)), minutes: length } }),
  })
}
