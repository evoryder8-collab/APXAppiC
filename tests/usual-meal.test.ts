import assert from 'node:assert/strict'
import test from 'node:test'
import { aroundThePlan, sameFoods, usualMeals, usualReason } from '../src/lib/usualMeal.ts'
import type { FoodPreference, FoodRecord, LoggedFoodEntry, LoggedMeal } from '../src/lib/food.ts'
import type { MealBlockKind } from '../src/lib/mealBlocks.ts'

// The numbers are those of the iPhone's UsualMealTests.swift.
const OWNER = 'owner', TODAY = '2026-12-28' // a Monday
const day = (ago: number) => new Date(Date.parse(`${TODAY}T12:00:00Z`) - ago * 86_400_000).toISOString().slice(0, 10)

function diary() {
  const meals: LoggedMeal[] = [], entries: LoggedFoodEntry[] = []
  const add = (foods: [string, number][], ago: number, { slot = 'breakfast', kcal = 100, owner = OWNER, brand = null as string | null, name = '', key = '' } = {}) => {
    const id = `meal-${meals.length}`
    meals.push({ id, user_id: owner, local_date: day(ago), meal_slot: slot, display_name: name || slot, logged_at: `${day(ago)}T07:10:00Z`,
      client_idempotency_key: key || `ios-meal-op-${id}` } as LoggedMeal)
    foods.forEach(([food_id, quantity], sort_order) => entries.push({
      id: `${id}-${sort_order}`, meal_id: id, user_id: owner, food_id, sort_order, snapshot_name: 'Food', snapshot_brand: brand,
      snapshot_preparation_state: 'as_sold', snapshot_nutrition_basis: 'per_100g', snapshot_kcal_100: kcal, snapshot_protein_100: 10,
      snapshot_carbs_100: 10, snapshot_fat_100: 2, quantity, unit: 'g', equivalent_amount: quantity, created_at: `${day(ago)}T07:10:00Z`,
    } as LoggedFoodEntry))
  }
  const offered = (kind: MealBlockKind = 'breakfast', extra: { weekly?: boolean; foods?: FoodRecord[]; preferences?: FoodPreference[] } = {}) => usualMeals({
    kind, date: TODAY, owner: OWNER, meals, entries, weekly: extra.weekly, preferences: extra.preferences ?? [],
    foods: new Map((extra.foods ?? []).map(food => [food.id, food])),
  })
  const around = (began: string) => {
    const { before, after } = aroundThePlan(began, { kind: 'breakfast', date: TODAY, owner: OWNER, meals, entries, preferences: [], foods: new Map() })
    return [firstFoods(before), firstFoods(after)]
  }
  return { add, offered, around }
}
const firstFoods = (list: ReturnType<typeof usualMeals>) => list.map(meal => meal.items[0].food.id)

test('the meal that repeats is offered with the amounts of the last time', () => {
  const { add, offered } = diary()
  for (const ago of [2, 3, 4, 5, 6]) add([['skyr', 200], ['oats', 50]], ago)
  add([['oats', 60], ['skyr', 250]], 1) // the same foods in another order
  add([['eggs', 120]], 1, { slot: 'lunch' })
  const [first] = offered()
  assert.equal(first.days, 6)
  assert.deepEqual(first.items.map(item => [item.food.id, item.quantity]), [['oats', 60], ['skyr', 250]])
  assert.equal(first.kcal, 310)
  assert.deepEqual(offered('lunch').map(meal => [meal.days, meal.day]), [[1, '2026-12-27']])
  assert.deepEqual(offered('dinner'), [])
})

test('three days with the same foods since the plan began come before the plan, older habits after it', () => {
  const { add, around } = diary()
  for (const ago of [8, 9, 10, 11, 12]) add([['toast', 80]], ago)
  add([['skyr', 200]], 2); add([['skyr', 200]], 1)
  assert.deepEqual(around(day(7)), [[], ['skyr', 'toast']])
  add([['skyr', 250]], 3)
  assert.deepEqual(around(day(7)), [['skyr'], ['toast']])
  assert.deepEqual(around(day(1)), [[], ['skyr', 'toast']])
  assert.deepEqual(around('9999'), [[], ['skyr', 'toast']])
})

test('a new habit replaces an old one within a week', () => {
  const now = diary(), earlier = diary()
  for (let ago = 1; ago <= 28; ago += 1) {
    now.add(ago <= 5 ? [['eggs', 120]] : [['skyr', 200]], ago)
    earlier.add(ago <= 2 ? [['eggs', 120]] : [['skyr', 200]], ago)
  }
  assert.deepEqual(firstFoods(now.offered()), ['eggs', 'skyr'])
  assert.equal(firstFoods(earlier.offered())[0], 'skyr', 'two days are not a new habit yet')
})

test('what repeats comes before what was eaten once, and old single meals are forgotten', () => {
  const { add, offered } = diary()
  add([['toast', 80]], 1)
  add([['skyr', 200]], 12)
  add([['skyr', 200]], 14)
  add([['eggs', 120]], 8)
  assert.deepEqual(offered().map(meal => [meal.days, meal.day]), [[2, day(12)], [1, day(1)]])
})

test('only the person’s own real meals with calories are offered', () => {
  const { add, offered } = diary()
  for (const ago of [1, 2, 3]) {
    add([['skyr', 200]], ago, { owner: 'other' })
    add([['oats', 50]], ago, { brand: 'APEX plan' })
    add([['eggs', 120]], ago, { kcal: 0 })
    add([['deleted', 120]], ago)
  }
  add([['toast', 80]], 0) // today's own meal is not a habit
  assert.deepEqual(offered('breakfast', { preferences: [{ user_id: OWNER, food_id: 'deleted', hidden: true } as FoodPreference] }), [])
})

test('snack and evening recovery stay apart', () => {
  const { add, offered } = diary()
  add([['skyr', 200]], 1, { slot: 'snack', key: 'op|apex-meal-block=post_workout' })
  assert.deepEqual(offered('snack'), [])
  assert.equal(offered('post_workout').length, 1)
})

test('weekly memory offers what this weekday usually holds', () => {
  const { add, offered } = diary()
  for (const ago of [1, 2, 3, 4, 5, 6]) add([['skyr', 200]], ago)
  for (const ago of [7, 14]) add([['eggs', 120]], ago)
  assert.equal(firstFoods(offered())[0], 'skyr')
  assert.deepEqual(firstFoods(offered('breakfast', { weekly: true })), ['eggs'])
})

test('a corrected label counts from the next time on, other foods keep the numbers they were saved with', () => {
  const { add, offered } = diary()
  add([['mine', 50], ['theirs', 50]], 1)
  const label = { name: 'Oats', brand: null, names_i18n: { ro: 'Ovăz' }, nutrition_basis: 'per_100g', kcal_100: 400, protein_100: 10, carbs_100: 60, fat_100: 8 }
  const [meal] = offered('breakfast', { foods: [
    { ...label, id: 'mine', source: 'private', owner_user_id: OWNER } as FoodRecord,
    { ...label, id: 'theirs', source: 'open_food_facts', owner_user_id: null } as FoodRecord,
  ] })
  assert.deepEqual(meal.items.map(item => item.food.kcal_100), [400, 100])
  assert.equal(meal.items[1].food.names_i18n.ro, 'Ovăz', 'a food is named in the person’s language')
  assert.equal(sameFoods(meal.items, [...meal.items].reverse()), true)
})

test('the reason names yesterday, a weekday or the habit', () => {
  const { add, offered } = diary()
  add([['toast', 80]], 1)
  add([['eggs', 80]], 3)
  for (const ago of [2, 4]) add([['skyr', 80]], ago)
  const reasons = offered().map(meal => usualReason(meal, TODAY, 'en', value => value))
  assert.deepEqual(reasons, ['Your usual', 'Same as yesterday', 'Last time, Friday'])
})
