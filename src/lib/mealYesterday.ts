import { composerItemFromSelection, foodFromLoggedEntry, isOwnFood, relabelledItem, type ComposerFoodItem, type FoodRecord, type LoggedMeal, type LoggedFoodEntry } from './food.ts'
import { loggedKind, type MealBlockKind } from './mealBlocks.ts'

/** A logged food to eat again, with the amount and the numbers it had. One of the person's own foods has the numbers
 * of its label as it was corrected since. */
export function repeatedItem(entry: LoggedFoodEntry, index: number, foods: ReadonlyMap<string, FoodRecord>): ComposerFoodItem {
  const known = entry.food_id ? foods.get(entry.food_id) : undefined
  const food = foodFromLoggedEntry(entry)
  // Preserve fractional servings and the recorded evidence, not today's provider data.
  const mass = entry.quantity > 0 ? entry.equivalent_amount / entry.quantity : null
  food.serving_grams_or_ml = entry.unit === 'serving' ? mass : food.serving_grams_or_ml
  food.piece_grams_or_ml = entry.unit === 'piece' ? mass : food.piece_grams_or_ml
  food.nutrient_evidence = entry.snapshot_nutrient_evidence ?? []
  food.names_i18n = known?.names_i18n ?? {}
  const item = composerItemFromSelection({ food, quantity: entry.quantity, unit: entry.unit }, index)
  return known && isOwnFood(known, entry.user_id) ? relabelledItem(item, known) : item
}

export function yesterdayMealItems(
  date: string, kind: MealBlockKind, owner: string | null, meals: LoggedMeal[], entries: LoggedFoodEntry[],
  foods: ReadonlyMap<string, FoodRecord> = new Map(),
): ComposerFoodItem[] {
  if (!owner || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return []
  const previous = new Date(`${date}T12:00:00Z`)
  if (!Number.isFinite(previous.getTime())) return []
  previous.setUTCDate(previous.getUTCDate() - 1)
  const key = previous.toISOString().slice(0, 10)
  const candidates = meals.filter(m => m.user_id === owner && m.local_date === key && loggedKind(m) === kind)
    .sort((a, b) => b.logged_at.localeCompare(a.logged_at) || b.id.localeCompare(a.id))
  for (const meal of candidates) {
    const rows = entries.filter(e => e.user_id === owner && e.meal_id === meal.id).sort((a, b) => a.sort_order - b.sort_order)
    if (rows.length) return rows.map((entry, index) => repeatedItem(entry, index, foods))
  }
  return []
}
