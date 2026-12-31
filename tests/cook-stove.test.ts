import assert from 'node:assert/strict'
import test, { beforeEach } from 'node:test'
import { isSameMeal, readStove, saveStove, saveTold, wasTold, type CookingMeal } from '../src/components/plan/cookStove.ts'
import { cookView, goesOnAt, isWaiting, wholePot } from '../src/components/plan/cookView.ts'
import { answer, openCalls, startClock, type CookRun } from '../src/lib/cookbook/cookRun.ts'
import { APPLIANCES, type CookbookWords, type MealPlan } from '../src/lib/cookbook/types.ts'
import { book, cooking, photos } from '../tools/cookbook/cook-cases.mjs'
import { read } from './fixtures/mealPlan.ts'

const names: CookbookWords = read('names/en'), kit = { book, names }, tables = { cooking, photos }, NOON = Date.UTC(2026, 11, 14, 12), HOUR = 3_600_000
const mealOf = (dish: string, change: Partial<CookingMeal> = {}): CookingMeal => ({
  day: '2026-12-14', meal: 'dinner', name: dish, pot: { dish, foods: book.dishes.find(({ id }) => id === dish)!.foods, way: 'tailored' },
  appliances: [...APPLIANCES], others: {}, logged: null, learned: {}, run: {}, touched: NOON, ...change,
})

const kept = new Map<string, string>()
beforeEach(() => {
  kept.clear()
  globalThis.localStorage = { getItem: (key: string) => kept.get(key) ?? null, setItem: (key: string, value: string) => { kept.set(key, value) }, removeItem: (key: string) => { kept.delete(key) } } as Storage
})

test('what is on survives a reload, for this account and for half a day', () => {
  const meal = mealOf('PU072', { run: startClock({}, 1, NOON) })
  saveStove('me', { cooking: meal, learned: { 'grill no_pink': 2 } })
  assert.deepEqual(readStove('me', NOON + HOUR), { cooking: meal, learned: { 'grill no_pink': 2 } })
  assert.deepEqual(readStove('someone', NOON + HOUR), { cooking: null, learned: {} })
  assert.deepEqual(readStove(undefined), { cooking: null, learned: {} })
  assert.deepEqual(readStove('me', NOON + 13 * HOUR), { cooking: null, learned: { 'grill no_pink': 2 } }, 'nobody is called for yesterday, and what the stove taught stays')
  saveStove('me', { cooking: null, learned: {} })
  assert.equal(readStove('me', NOON).cooking, null)
  assert.ok(isSameMeal(meal, mealOf('PU072')) && !isSameMeal(meal, mealOf('BR151')) && !isSameMeal(meal, { ...meal, day: '2026-12-15' }))
})

test('a broken note, or a browser that keeps nothing, is an empty stove', () => {
  for (const broken of ['{', '"text"', '[]', '{"pot":{"dish":"PU072"}}']) {
    kept.set('fitrmax.cook-along.cooking.me', broken)
    assert.equal(readStove('me', NOON).cooking, null, broken)
  }
  assert.equal(wasTold('me'), false)
  saveTold('me')
  assert.equal(wasTold('me'), true)
  globalThis.localStorage = { getItem() { throw new Error('blocked') }, setItem() { throw new Error('full') } } as unknown as Storage
  saveStove('me', { cooking: mealOf('PU072'), learned: {} })
  assert.deepEqual(readStove('me', NOON), { cooking: null, learned: {} })
})

test('after every tap the page knows where the hands go on', () => {
  // 0 blend, 1 marinate, 2 oven on, 3 cut, 4 potatoes in the oven, 5 salad, 6 chicken on the grill after the marinade, 7 potatoes onto the plate
  const { page } = cookView(mealOf('PU072'), kit, tables)!, at = (minutes: number) => NOON + minutes * 60_000
  let run: CookRun = startClock({}, 1, at(0))
  assert.equal(goesOnAt(page, run, 2), 2)
  run = startClock(run, 4, at(5))
  assert.equal(goesOnAt(page, run, 5), 5)
  assert.ok(isWaiting(page, run, 6) && isWaiting(page, run, 7))
  assert.equal(goesOnAt(page, run, 6), null, 'only the stove works now')
  run = startClock(run, 6, at(20))
  assert.equal(goesOnAt(page, run, 7), null)
  run = answer(page, run, { card: 4, call: 0 }, true, at(35))
  assert.equal(goesOnAt(page, run, 6), 7, 'the potatoes are out')
  run = { ...run, 7: { from: 0, shift: 0, answered: [] } } // passed
  for (const call of [0, 1]) run = answer(page, run, { card: 6, call }, true, at(45))
  assert.deepEqual(openCalls(page, run), [])
  assert.equal(goesOnAt(page, run, 8), 8, 'then you eat')
})

test('a dish the plan warms up again is cooked once, with everything in the pot', () => {
  const pot = mealOf('BR151').pot, plan = { days: { '2026-12-14': { dinner: pot }, '2026-12-15': { lunch: { ...pot, from: '2026-12-14', foods: [...pot.foods.map(([food, grams]) => [food, grams * 2]), ['lemon_juice', 9]] } } } } as unknown as MealPlan
  const whole = wholePot(mealOf('BR151'), plan), grams = new Map(whole.pot.foods)
  assert.deepEqual(whole.again, { day: '2026-12-15', meal: 'lunch', today: pot })
  for (const [food, one] of pot.foods) assert.equal(grams.get(food), one * 3, food)
  assert.equal(grams.get('lemon_juice'), 9)
  const alone = mealOf('BR151')
  assert.equal(wholePot(alone, null), alone)
  assert.equal(wholePot(mealOf('PU072'), plan).again, undefined, 'another dish than the plan has there')
})

test('a food from a scan has its name and its grams on the page, and a dish that is gone opens nothing', () => {
  const pot = mealOf('PU072').pot, scanned = 'a0000000-0000-4000-8000-000000000001'
  const view = cookView(mealOf('PU072', {
    pot: { ...pot, foods: pot.foods.map(([food, grams]) => [food === 'greek2' ? scanned : food, grams]), instead: { greek2: scanned } },
    others: { [scanned]: { food: { ...book.foods.greek2, id: scanned }, name: 'Village yoghurt' } },
  }), kit, tables)!
  assert.equal(view.names.foods[scanned], 'Village yoghurt')
  assert.ok(view.page.cards.some(({ parts }) => parts.some(({ foods }) => foods.some(([food, grams]) => food === scanned && grams))))
  assert.equal(names.foods[scanned], undefined, 'the cookbook itself stays as it is')
  assert.equal(cookView(mealOf('PU072', { pot: { ...pot, dish: 'gone' } }), kit, tables), null)
})
