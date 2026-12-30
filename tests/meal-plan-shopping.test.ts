import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { openPacks, shoppingList } from '../src/lib/cookbook/shopping.ts'
import { ALLERGENS, type Cookbook, type CookbookFood, type MealPlan, type PlannedDish } from '../src/lib/cookbook/types.ts'
import { newPlan } from '../tools/cookbook/people.mjs'

const real = JSON.parse(readFileSync(new URL('../shared/cookbook/foods.json', import.meta.url), 'utf8')) as Cookbook['foods']
const book = { foods: { ...real, chickpeas_tin: { ...real.chickpeas_tin, pack: { grams: 240, days: 3 } }, greek2: { ...real.greek2, pack: { grams: 500, days: 5 } } } }
const dish = (foods: PlannedDish['foods'], from?: string): PlannedDish => ({ dish: 'x', foods, way: 'tailored', ...(from && { from }) })
const plan = (days: MealPlan['days']): MealPlan => ({ ...newPlan({ kcal: 2000, protein: 120, carbs: 220, fat: 65 }), days })

test('half a tin is there while it keeps', () => {
  const half = plan({ '2027-01-04': { lunch: dish([['chickpeas_tin', 120]]) } })
  assert.deepEqual(openPacks(half, '2027-01-05', book), [{ food: 'chickpeas_tin', grams: 120, day: '2027-01-04' }])
  assert.equal(openPacks(half, '2027-01-07', book).length, 1)
  assert.equal(openPacks(half, '2027-01-08', book).length, 0)
  assert.equal(openPacks(half, '2027-01-04', book).length, 0)
})

test('the open tin goes first, and a scrap is not worth a word', () => {
  const days = { '2027-01-04': { lunch: dish([['chickpeas_tin', 120]]) }, '2027-01-05': { dinner: dish([['chickpeas_tin', 100]]) } }
  assert.deepEqual(openPacks(plan(days), '2027-01-06', book), [])
  assert.deepEqual(openPacks(plan({ ...days, '2027-01-06': { dinner: dish([['chickpeas_tin', 100]]) } }), '2027-01-07', book), [{ food: 'chickpeas_tin', grams: 160, day: '2027-01-06' }])
})

test('every food once, summed, in whole packs and pieces, and what is open at home is not bought again', () => {
  const week = plan({
    '2027-01-03': { dinner: dish([['chickpeas_tin', 120]]) },
    '2027-01-04': { breakfast: dish([['greek2', 280]]), lunch: dish([['chickpeas_tin', 150], ['tomato', 130], ['garlic', 4]]), dinner: dish([['salmon_raw', 140], ['scan:761', 45]]) },
    '2027-01-05': { breakfast: dish([['greek2', 280], ['egg', 110]]), lunch: dish([['salmon_raw', 150]], '2027-01-04') },
    '2027-01-11': { lunch: dish([['banana', 120]]) },
  })
  const list = shoppingList(week, '2027-01-04', 7, book), by = Object.fromEntries(list.map((each) => [each.food, each]))
  assert.equal(list.length, new Set(list.map(({ food }) => food)).size)
  assert.deepEqual(by.chickpeas_tin, { food: 'chickpeas_tin', aisle: 'dry_tins', need: 150, buy: 240, packs: 1 })
  assert.deepEqual(by.greek2, { food: 'greek2', aisle: 'dairy_eggs', need: 560, buy: 1000, packs: 2 })
  assert.deepEqual([by.tomato.buy, by.garlic.buy, by.salmon_raw.buy, by.salmon_raw.aisle], [130, 4, 290, 'meat_fish'])
  assert.equal(by.egg.buy % (real.egg.unitGrams ?? 1), 0)
  assert.equal(by['scan:761'].need, 45)
  assert.equal(by.banana, undefined)
  const aisles = list.map(({ aisle }) => aisle)
  assert.deepEqual(aisles.filter((aisle, i) => aisle !== aisles[i - 1]).length, new Set(aisles).size, 'one aisle after the other')
})

test('what is boiled at home is bought raw, and oil and spices only once a month', () => {
  for (const [key, food] of Object.entries(real)) if (food.buyAs) assert.deepEqual([real[food.buyAs]?.buyAs, real[food.buyAs]?.tags, real[food.buyAs]?.pure], [undefined, food.tags, food.pure], key)
  const day = { lunch: dish([['egg_boiled', 110], ['potato_skin', 200], ['olive_oil', 10]]), dinner: dish([['egg', 55], ['potato_raw', 120], ['paprika', 2]]) }
  const weeks = plan({ '2027-01-04': day, '2027-01-11': day }), bought = (from: string) => shoppingList(weeks, from, 7, book).filter((each) => each.buy > 0)
  assert.deepEqual(bought('2027-01-04').map(({ food, need }) => [food, need]), [['potato_raw', 320], ['egg', 165], ['olive_oil', 10], ['paprika', 2]])
  assert.deepEqual(bought('2027-01-11').map(({ food }) => food), ['potato_raw', 'egg'])
  weeks.days['2027-01-05'] = { dinner: dish([['olive_oil', 440]]) }
  assert.deepEqual(bought('2027-01-11').map(({ food }) => food), ['potato_raw', 'egg', 'olive_oil'], 'the bottle is empty')
})

test('a scanned food lies where the food it stands for lies', () => {
  const scanned = (kind: CookbookFood['kind']) => ({ ...real.pasta_dry, state: 'ready' as const, kind, tags: [...ALLERGENS] })
  const list = shoppingList(plan({ '2027-01-04': { lunch: dish([['noodles', 80], ['peas', 100], ['tuna', 100]]) } }), '2027-01-04', 1, { foods: { noodles: scanned('starch'), peas: scanned('veg'), tuna: scanned('protein') } })
  assert.deepEqual(Object.fromEntries(list.map(({ food, aisle }) => [food, aisle])), { noodles: 'dry_tins', peas: 'produce', tuna: 'meat_fish' })
})

test('granola and crackers do not lie with the yoghurt, although they hold milk', () => {
  for (const key of ['granola', 'saltine', 'naan', 'ravioli_ricotta']) assert.ok(real[key].tags.includes('milk'), key)
  const list = shoppingList(plan({ '2027-01-04': { breakfast: dish([['greek2', 280], ['egg', 55], ['granola', 40], ['saltine', 20], ['naan', 90], ['ravioli_ricotta', 125]]) } }), '2027-01-04', 1, book)
  assert.deepEqual(Object.fromEntries(list.map(({ food, aisle }) => [food, aisle])),
    { egg: 'dairy_eggs', greek2: 'dairy_eggs', ravioli_ricotta: 'dairy_eggs', naan: 'bread', granola: 'dry_tins', saltine: 'dry_tins' })
})
