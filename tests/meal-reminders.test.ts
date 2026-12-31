import assert from 'node:assert/strict'
import test from 'node:test'
import type { LoggedFoodEntry, LoggedMeal } from '../src/lib/food.ts'
import { openReminders, type ReminderFoods } from '../src/lib/mealReminders.ts'
import { EMPTY_DATA, type AppData, type Meal, type Supplement } from '../src/lib/types.ts'
import { reminderDelivery } from '../src/lib/notify.ts'

const DAY = '2026-12-14'
const logged = (meal_slot: string, local_date = DAY) => ({
  id: `${meal_slot}-${local_date}`, meal_slot, local_date, display_name: meal_slot, client_idempotency_key: '',
}) as LoggedMeal
const dose = (id: string, change: Partial<Supplement> = {}): Supplement => ({
  id, user_id: 'sam', name: id, dose: '', timing: 'training', clock_time: null, offset_min: 0, group_label: 'Morning', training_days_only: false, sort_order: 1, ...change,
})
const open = (data: Partial<AppData> = {}, meals: LoggedMeal[] = [], day = DAY) => openReminders(
  { ...EMPTY_DATA, profile: { user_id: 'sam', training_time: '18:00' } as AppData['profile'], ...data },
  { entries: [], foods: [], preferences: [], meals } as ReminderFoods, day, 'en', (text) => text,
).map(({ key, minute, body }) => `${key} ${minute} ${body()}`)

test('every open main meal is asked at its own time, a logged or ticked one is not', () => {
  assert.deepEqual(open(), ['meal-breakfast 420 What are you having?', 'meal-lunch 780 What are you having?', 'meal-dinner 1140 What are you having?'])
  assert.deepEqual(open({}, [logged('breakfast'), logged('lunch', '2026-12-13')]).map((text) => text.split(' ')[0]), ['meal-lunch', 'meal-dinner'])
  const planned = [{ id: 'plan', user_id: 'sam', name: 'Lunch', time: '12:30', foods: 'Rice and eggs' } as Meal]
  assert.equal(open({ meals: planned })[1], 'meal-lunch 780 Planned meal · Rice and eggs')
  const ticks = [{ id: 'tick', user_id: 'sam', date: DAY, meal_id: 'plan', checked_at: '' }]
  assert.deepEqual(open({ meals: planned, meal_logs: ticks }).map((text) => text.split(' ')[0]), ['meal-breakfast', 'meal-dinner'])
})

test('a snack is only asked of a person who ate one lately', () => {
  assert.ok(open({}, [logged('snack', '2026-12-08')]).some((text) => text.startsWith('meal-snack 960')))
  assert.ok(!open({}, [logged('snack', '2026-12-01')]).some((text) => text.startsWith('meal-snack')))
})

test('supplements that are still open ring together at the time the iPhone uses', () => {
  const supplements = [
    dose('Zinc', { group_label: 'Evening' }), dose('Vitamin D3', { sort_order: 2 }), dose('Creatine'), dose('Old', { archived: true }),
    dose('Caffeine', { group_label: 'T-60', offset_min: -60 }), dose('Omega 3', { group_label: 'Lunch', clock_time: '12:15' }),
  ]
  const asked = (taken: string[] = []) => open({
    supplements, supplement_logs: taken.map((supplement_id) => ({ id: supplement_id, user_id: 'sam', date: DAY, supplement_id, checked_at: '' })),
  }).filter((text) => text.startsWith('supplements'))
  assert.deepEqual(asked(), ['supplements-480 480 Creatine, Vitamin D3', 'supplements-735 735 Omega 3', 'supplements-1020 1020 Caffeine', 'supplements-1230 1230 Zinc'])
  assert.deepEqual(asked(['Creatine', 'Vitamin D3', 'Zinc']), ['supplements-735 735 Omega 3', 'supplements-1020 1020 Caffeine'])
})

test('the switch is on only where the browser lets the reminders through', (t) => {
  const before = Object.getOwnPropertyDescriptor(globalThis, 'window')
  t.after(() => { if (before) Object.defineProperty(globalThis, 'window', before); else delete (globalThis as { window?: unknown }).window })
  const browser = (permission?: string) => {
    const Notification = permission && { permission }
    Object.assign(globalThis, { window: permission ? { Notification } : {}, Notification })
  }
  browser()
  assert.equal(reminderDelivery(true), 'unsupported')
  for (const [permission, wanted, answer] of [['granted', true, 'on'], ['granted', false, 'off'], ['denied', true, 'refused'], ['default', true, 'askHere']] as const) {
    browser(permission)
    assert.equal(reminderDelivery(wanted), answer)
  }
  delete (globalThis as { Notification?: unknown }).Notification
})

test('a planned dish is named, and without one the reminder goes on to the usual meal', async () => {
  const dinners = ['2026-12-12', '2026-12-13'].map((day) => ({ ...logged('dinner', day), user_id: 'sam', logged_at: `${day}T19:00:00Z` }))
  const entries = dinners.map(({ id }) => ({
    id: `${id}-1`, meal_id: id, user_id: 'sam', food_id: 'soup', sort_order: 0, snapshot_name: 'Soup', snapshot_brand: null, snapshot_preparation_state: 'as_sold',
    snapshot_nutrition_basis: 'per_100g', snapshot_kcal_100: 100, snapshot_protein_100: 10, snapshot_carbs_100: 10, snapshot_fat_100: 2, quantity: 400, unit: 'g', equivalent_amount: 400,
  }) as LoggedFoodEntry)
  const body = (fromPlan: ReminderFoods['fromPlan'], meals: LoggedMeal[] = []) => openReminders(
    { ...EMPTY_DATA, profile: { user_id: 'sam', training_time: '18:00' } as AppData['profile'] },
    { entries, foods: [], preferences: [], meals, fromPlan }, DAY, 'en', (text) => text,
  ).find(({ key }) => key === 'meal-dinner')!.body()
  assert.equal(await body((day, meal) => Promise.resolve({ name: `${meal} of ${day}`, kcal: 610 }), dinners), 'From your plan: dinner of 2026-12-14, 610 kcal')
  // With boxes in the plan every meal is looked up, also one the plan knows nothing of.
  for (const none of [() => null, () => Promise.resolve(null), () => Promise.reject(new Error('offline'))]) {
    assert.equal(await body(none), 'What are you having?')
    assert.equal(await body(none, dinners), 'Your usual: Soup, 400 kcal')
  }
})

test('the boxes have one message an evening, with the last reminder of the day, answered or not', async () => {
  const says = { title: "Take tomorrow's box out: Chili", text: 'Freezer to fridge now.' }, evening = () => Promise.resolve(says)
  const boxes = (data: Partial<AppData> = {}, meals: LoggedMeal[] = [], wanted: ReminderFoods['evening'] = evening) => openReminders(
    { ...EMPTY_DATA, profile: { user_id: 'sam', training_time: '18:00' } as AppData['profile'], ...data },
    { entries: [], foods: [], preferences: [], meals, evening: wanted } as ReminderFoods, DAY, 'en', (text) => text,
  ).filter(({ key }) => key === 'boxes')
  const [one, ...more] = boxes()
  assert.equal(more.length, 0)
  assert.equal(one.minute, 1140, 'with dinner')
  assert.deepEqual(await one.body(), says)
  assert.equal(boxes({}, [logged('dinner')])[0].minute, 1140, 'a logged dinner does not move it')
  assert.equal(boxes({ supplements: [dose('Zinc', { group_label: 'Evening' })] })[0].minute, 1230)
  const blocks = { version: 1, blocks: [{ id: 'dinner', kind: 'dinner', time: '16:30', enabled: true }] }
  assert.ok(boxes({ settings: { user_id: 'sam', addons: { meal_blocks: blocks } } as unknown as AppData['settings'] })[0].minute === 1170, 'half past seven when nobody is reminded after five')
  assert.deepEqual(openReminders({ ...EMPTY_DATA }, { entries: [], foods: [], preferences: [], meals: [] } as ReminderFoods, DAY, 'en', (text) => text).filter(({ key }) => key === 'boxes'), [], 'without a pot nothing is said')
})
