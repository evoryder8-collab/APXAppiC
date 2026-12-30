import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { newAccount, NOW, TODAY } from './fixtures/website.ts'
import { EMPTY_DATA, type AppData } from '../src/lib/types.ts'
import type { FoodPreference, LoggedFoodEntry, LoggedMeal } from '../src/lib/food.ts'
import { todaysNutrition } from '../src/lib/todaysNutrition.ts'
import { mealBlockIdempotencyKey } from '../src/lib/mealBlocks.ts'
import { draftPlan, planFacts } from '../src/lib/cookbook/facts.ts'
import { guestDay } from '../src/lib/cookbook/guest.ts'
import { fillGaps, hasEveryName } from '../src/lib/cookbook/load.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import type { Cookbook, CookbookWords } from '../src/lib/cookbook/types.ts'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
const words: CookbookWords = read('names/en')

function person(changes: Parameters<typeof newAccount>[1] = {}) {
  const { rows } = newAccount('me', changes)
  const data = { ...EMPTY_DATA, profile: rows.profile[0], settings: { ...rows.settings[0], addons: { ...rows.settings[0].addons as object, timezone: 'UTC' } },
    programs: rows.programs, program_days: rows.program_days, exercises: rows.exercises } as unknown as AppData
  const know = (more: Partial<Parameters<typeof planFacts>[0]> = {}) => planFacts({ data, meals: [], entries: [], preferences: [], foods: book.foods,
    policy: { can_follow_coach_plan: false, can_create_custom_workouts: true }, sponsored: false, now: new Date(NOW), ...more })
  return { data, know }
}
const meal = (id: string, more: Partial<LoggedMeal> = {}) => ({ id, user_id: 'me', local_date: TODAY, meal_slot: 'lunch', display_name: 'Lunch',
  total_kcal: 500, total_protein_g: 30, total_carbs_g: 50, total_fat_g: 15, client_idempotency_key: id, ...more }) as LoggedMeal
const entry = (meal_id: string, food_id: string | null, grams: number) => ({ meal_id, food_id, snapshot_name: 'Something', equivalent_amount: grams }) as LoggedFoodEntry

test('the plate is fitted to the same daily number the nutrition page shows', () => {
  const { data, know } = person(), { facts, today, wants } = know()!, { targets } = todaysNutrition(data, TODAY)!
  assert.equal(today, TODAY)
  assert.equal(wants, 'maintain')
  assert.deepEqual(facts.goal, { kcal: targets.kcal, protein: targets.protein_g, carbs: targets.carbs_g, fat: targets.fat_g })
  assert.ok(Math.abs(facts.goals![TODAY].kcal - targets.kcal) < 30)
  assert.equal(facts.lowest, 1200)
  assert.equal(person({ profile: { sex: 'male' } }).know()!.facts.lowest, 1500)
})

test('nothing is worked out before there is a profile', () => {
  const { data, know } = person()
  assert.equal(know({ data: { ...data, profile: null } }), null)
})

test('the meals that are switched on come with their times, and training days with theirs', () => {
  const { facts } = person({ addons: { meal_blocks: { blocks: [{ id: 'breakfast', kind: 'breakfast', enabled: false, time: '08:00' }, { id: 'dinner', kind: 'dinner', enabled: true, time: '20:15' }] } } }).know()!
  assert.equal(facts.meals.some((each) => each.meal === 'breakfast'), false)
  assert.equal(facts.meals.find((each) => each.meal === 'dinner')?.time, '20:15')
  const days = Object.entries(facts.training!)
  assert.ok(days.length >= 5 && days.length <= 7, `${days.length} training days in two weeks of three a week`)
  assert.ok(days.every(([day, time]) => time === '08:00' && day >= TODAY && day <= addDays(TODAY, 13)))
})

test('what was eaten is told in the foods of the cookbook, and only what is this person\'s own', () => {
  const oats = Object.keys(book.foods)[0], { id } = book.foods[oats], { know } = person()
  const { facts } = know({
    meals: [meal('a'), meal('b', { client_idempotency_key: mealBlockIdempotencyKey('b', 'dinner') }), meal('c', { client_idempotency_key: mealBlockIdempotencyKey('c', 'custom:night-shift') }),
      meal('theirs', { user_id: 'other' }), meal('old', { local_date: addDays(TODAY, -57) }), meal('tomorrow', { local_date: addDays(TODAY, 1) })],
    entries: [entry('a', id, 60), entry('a', null, 20), entry('theirs', id, 999)],
    preferences: [{ user_id: 'me', food_id: 'gone', hidden: true }, { user_id: 'other', food_id: 'not-mine', hidden: true }, { user_id: 'me', food_id: 'kept', hidden: false }] as FoodPreference[],
  })!
  assert.deepEqual(facts.eaten!.map((each) => each.meal), ['lunch', 'dinner', null])
  assert.deepEqual(facts.eaten![0], { day: TODAY, meal: 'lunch', kcal: 500, protein: 30, carbs: 50, fat: 15, foods: [[oats, 60], ['Something', 20]] })
  assert.deepEqual(facts.hidden, ['gone'])
})

test('a first plan starts in a kitchen of the person\'s language', () => {
  const goal = { kcal: 2000, protein: 120, carbs: 200, fat: 60 }
  for (const [language, kitchen] of [['en', 'mediterranean'], ['ro', 'romanian'], ['th', 'thai']] as const) {
    const { answers } = draftPlan(goal, language, 1)
    assert.deepEqual(answers.kitchens, [kitchen])
    assert.ok(book.kitchens.some(({ id }) => id === kitchen))
  }
})

test('the day of someone else follows weight, goal and movement and never drops under the lowest energy', () => {
  const light = guestDay({ sex: 'female', kg: 60, goal: 'maintain', level: 'light' }), more = guestDay({ sex: 'female', kg: 60, goal: 'maintain', level: 'moderate' })
  assert.ok(more.kcal > light.kcal && guestDay({ sex: 'female', kg: 60, goal: 'recomp', level: 'light' }).kcal < light.kcal)
  assert.ok(guestDay({ sex: 'female', kg: 60, goal: 'bulk', level: 'light' }).kcal > light.kcal)
  assert.ok(guestDay({ sex: 'female', kg: 45, goal: 'recomp', level: 'sedentary' }).kcal >= 1200)
  assert.ok(guestDay({ sex: 'male', kg: 45, goal: 'recomp', level: 'sedentary' }).kcal >= 1500)
  assert.deepEqual(guestDay({ sex: 'female', kg: 60, goal: 'maintain', level: 'a word from a newer app' }), light)
  assert.ok(Math.abs(light.protein * 4 + light.carbs * 4 + light.fat * 9 - light.kcal) < 12)
})

test('English stands in for every name a language does not have yet', () => {
  const [food, other] = Object.keys(words.foods)
  const own = { foods: { [food]: 'Own word' }, tips: {} }, whole = fillGaps(own, words)
  assert.equal(whole.foods[food], 'Own word')
  assert.equal(whole.foods[other], words.foods[other])
  assert.deepEqual(whole.kitchens, words.kitchens)
  assert.equal(hasEveryName(words, book), true)
  assert.equal(hasEveryName(own as CookbookWords, book), false)
  assert.equal(hasEveryName(whole, book), true)
})
