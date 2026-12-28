import { addDays, differenceInCalendarDays, format, parseISO } from 'date-fns'
import {
  calculatePortion, foodFromLoggedEntry, isPlannedPrescriptionFood, mealTotals,
  type ComposerFoodItem, type FoodPreference, type FoodRecord, type LoggedFoodEntry, type LoggedMeal,
} from './food.ts'
import { loggedKind, type MealBlockKind } from './mealBlocks.ts'
import { repeatedItem } from './mealYesterday.ts'

// What a person usually eats in one block of the day, as in the iPhone's UsualMeal.swift.
// Meals are told apart by the foods in them: most are simply named after their block.

const MEMORY_DAYS = 28
/** A single meal is only worth repeating while the person still remembers it. */
export const LAST_MEAL_DAYS = 7
/** Days until a meal counts half, so a new breakfast replaces an old habit within a week. */
const HALF_LIFE = 5

export interface UsualMeal {
  /** The logged meal the foods and amounts come from. */
  mealId: string
  name: string
  items: ComposerFoodItem[]
  kcal: number
  /** On how many days of the last four weeks these foods were eaten together in this block. */
  days: number
  /** The newest of those days. */
  day: string
}

function isPlannedPrescription(entry: LoggedFoodEntry, food: FoodRecord | undefined): boolean {
  return entry.snapshot_brand === 'APEX plan'
    || entry.snapshot_name.toLowerCase().includes('planned prescription')
    || (food != null && isPlannedPrescriptionFood(food))
}

const newestFirst = (left: LoggedMeal, right: LoggedMeal): number =>
  right.local_date.localeCompare(left.local_date) || right.logged_at.localeCompare(left.logged_at) || right.id.localeCompare(left.id)

/** The meals worth offering for a block on `date`, the most likely first. A meal that repeats always comes
 * before one that was eaten once, and a food without calories is never offered. */
export function usualMeals({ kind, date, owner, meals, entries, foods, preferences, weekly = false, limit = 3 }: {
  kind: MealBlockKind
  date: string
  owner: string | null
  meals: LoggedMeal[]
  entries: LoggedFoodEntry[]
  foods: ReadonlyMap<string, FoodRecord>
  preferences: FoodPreference[]
  weekly?: boolean
  limit?: number
}): UsualMeal[] {
  if (!owner) return []
  const today = parseISO(date)
  const age = (day: string): number => differenceInCalendarDays(today, parseISO(day))
  const from = format(addDays(today, -MEMORY_DAYS), 'yyyy-MM-dd')
  let history = meals.filter((meal) => meal.user_id === owner && meal.local_date >= from && meal.local_date < date && loggedKind(meal) === kind)
  if (weekly) {
    const sameWeekday = history.filter((meal) => age(meal.local_date) % 7 === 0)
    if (sameWeekday.length) history = sameWeekday
  }

  const mealIds = new Set(history.map((meal) => meal.id))
  const deleted = new Set(preferences.filter((value) => value.user_id === owner && value.hidden).map((value) => value.food_id))
  const entriesByMeal = new Map<string, LoggedFoodEntry[]>()
  for (const entry of entries) {
    if (entry.user_id === owner && mealIds.has(entry.meal_id)) entriesByMeal.set(entry.meal_id, [...entriesByMeal.get(entry.meal_id) ?? [], entry])
  }

  const habits = new Map<string, { newest: LoggedMeal; days: Set<string>; weight: number }>()
  for (const meal of history.sort(newestFirst)) {
    const rows = entriesByMeal.get(meal.id)
    if (!rows || rows.some((entry) => entry.food_id != null
      ? deleted.has(entry.food_id) || isPlannedPrescription(entry, foods.get(entry.food_id))
      : isPlannedPrescription(entry, undefined))) continue
    // A food only this history knows is told apart by its saved name and numbers.
    const key = [...new Set(rows.map((entry) => foodFromLoggedEntry(entry).id))].sort().join('|')
    const habit = habits.get(key) ?? { newest: meal, days: new Set<string>(), weight: 0 }
    if (!habit.days.has(meal.local_date)) habit.weight += 0.5 ** (age(meal.local_date) / HALF_LIFE)
    habit.days.add(meal.local_date)
    habits.set(key, habit)
  }

  return [...habits.values()]
    .filter((habit) => habit.days.size > 1 || age(habit.newest.local_date) <= LAST_MEAL_DAYS)
    .sort((left, right) => Number(right.days.size > 1) - Number(left.days.size > 1)
      || right.weight - left.weight || newestFirst(left.newest, right.newest))
    .flatMap(({ newest, days }) => {
      const items = entriesByMeal.get(newest.id)!
        .sort((left, right) => left.sort_order - right.sort_order)
        .map((entry, index) => repeatedItem(entry, index, foods))
      const { kcal } = mealTotals(items)
      const loggable = items.every((item) => calculatePortion(item.food, item.quantity, item.unit))
      return loggable && kcal > 0 ? [{ mealId: newest.id, name: newest.display_name, items, kcal, days: days.size, day: newest.local_date }] : []
    })
    .slice(0, limit)
}

/** Why a meal is offered on `date`, in the iPhone's words. */
export function usualReason(meal: UsualMeal, date: string, locale: string, t: (value: string) => string): string {
  if (meal.days > 1) return t('Your usual')
  if (differenceInCalendarDays(parseISO(date), parseISO(meal.day)) === 1) return t('Same as yesterday')
  return t('Last time, {day}').replace('{day}', new Intl.DateTimeFormat(locale, { weekday: 'long' }).format(parseISO(meal.day)))
}

export const sameFoods = (left: ComposerFoodItem[], right: ComposerFoodItem[]): boolean => {
  const foods = (items: ComposerFoodItem[]): string => [...new Set(items.map((item) => item.food.id))].sort().join('|')
  return foods(left) === foods(right)
}
