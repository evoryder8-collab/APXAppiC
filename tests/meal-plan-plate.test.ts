import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { canCook, dishFor, mayEat, sidesFor } from '../src/lib/cookbook/eater.ts'
import { mealGoal } from '../src/lib/cookbook/goal.ts'
import { measure, replaceFood, servePlate, sharePlate, totals } from '../src/lib/cookbook/plate.ts'
import { setTable, takeOff, weighAgain } from '../src/lib/cookbook/table.ts'
import type { Cookbook, CookbookDish, PlanAnswers, PlanMeal, PlannedDish } from '../src/lib/cookbook/types.ts'
import { DEFAULT_MEAL_BLOCKS, guideShare } from '../src/lib/mealBlocks.ts'
import { mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: {} }
const dish = (id: string) => book.dishes.find((each) => each.id === id) as CookbookDish
const grams = (foods: readonly [string, number][], key: string) => foods.find(([each]) => each === key)?.[1]
const answers = (over: Partial<PlanAnswers> = {}): PlanAnswers =>
  ({ diet: 'everything', leaveOut: [], stop: 0, kitchens: ['mediterranean'], way: 'tailored', appliances: ['kettle', 'microwave'], guests: [], ...over })
const none = new Set<string>()

const day = { kcal: 2134, protein: 156, carbs: 245, fat: 59 }
const all: PlanMeal[] = ['breakfast', 'lunch', 'dinner', 'snack']
const couscous = dish('ME06') // couscous with sardines, chickpeas, tomatoes and pepper
const sides = sidesFor(couscous, answers(), none, book)

test('a meal gets the share the guide shows, and never more than half a day', () => {
  for (let mask = 1; mask < 32; mask++) {
    const blocks = DEFAULT_MEAL_BLOCKS.map((block, i) => ({ ...block, enabled: Boolean(mask & 1 << i) }))
    const enabled = blocks.filter((block) => block.enabled).map((block) => block.kind)
    for (const meal of enabled) assert.ok(Math.abs(mealGoal(day, meal, enabled).kcal - day.kcal * Math.min(0.5, guideShare(meal, blocks))) < 1e-6)
  }
  assert.ok(Math.abs(mealGoal(day, 'post_workout', ['lunch', 'post_workout']).kcal - day.kcal / 2) < 1e-6)
})

test('the same dish lands on the goal of three different people', () => {
  for (const goal of [{ kcal: 503, protein: 37, carbs: 57, fat: 14 }, { kcal: 674, protein: 49, carbs: 77, fat: 19 }, { kcal: 924, protein: 45, carbs: 122, fat: 29 }]) {
    const plate = servePlate(couscous, goal, { way: 'tailored', sides, book })
    assert.equal(plate.hit, 0)
    assert.ok(Math.abs(plate.totals.kcal - goal.kcal) < goal.kcal * 0.07)
    assert.deepEqual(plate.totals, totals(plate.foods, book), 'the numbers belong to the grams on the plate')
  }
})

test('the original recipe keeps its proportions and only changes its size', () => {
  const plate = servePlate(couscous, { kcal: 674, protein: 49, carbs: 77, fat: 19 }, { way: 'original', sides, book })
  const size = plate.foods.map(([key, now]) => now / grams(couscous.foods, key)!)
  assert.deepEqual(plate.sides, [])
  for (const [i, [key, base]] of couscous.foods.entries()) if (base >= 60) assert.ok(Math.abs(size[i] - size[0]) < 0.12, key)
})

test('what the person set by hand stays, and the rest moves', () => {
  const goal = mealGoal(day, 'dinner', all), table = setTable(newPlan(day, answers()), { goal: day, lowest: 1500, meals: mealsOf(...all) }, book)
  const planned: PlannedDish = {
    dish: couscous.id, way: 'tailored', hand: ['couscous_dry'],
    foods: table.serve(couscous, goal).foods.map(([key, now]) => [key, key === 'couscous_dry' ? 40 : now]),
  }
  const after = weighAgain(planned, goal, null, table)
  assert.equal(grams(after.foods, 'couscous_dry'), 40)
  assert.notDeepEqual(after.foods, planned.foods)
  assert.ok(Math.abs(totals(after.foods, book).kcal - goal.kcal) < Math.abs(totals(planned.foods, book).kcal - goal.kcal))
  const without = weighAgain(takeOff(planned, 'couscous_dry', goal, table), goal, null, table)
  assert.equal(grams(without.foods, 'couscous_dry'), undefined, 'a food taken off the plate stays off')
})

test('the rice of a dish gives way to nuts next to it, down to the recipe, but never to other bread', () => {
  const salad = dish('TH12'), rice = (foods: readonly [string, number][]) => grams(foods, 'rice_cooked')!
  const plate = (kcal: number, sides: string[]) => servePlate(salad, { kcal, protein: kcal * 0.073, carbs: kcal * 0.115, fat: kcal * 0.028 }, { way: 'tailored', sides, book })
  const alone = plate(596, []), nuts = plate(596, ['walnut'])
  assert.deepEqual(nuts.sides, ['walnut'])
  assert.ok(Math.abs(nuts.totals.kcal - 596) < 596 * 0.03, `${nuts.totals.kcal} kcal`)
  assert.ok(rice(nuts.foods) < rice(alone.foods) && rice(nuts.foods) >= rice(salad.foods))
  const bread = plate(1100, ['bread'])
  assert.deepEqual(bread.sides, ['bread'])
  assert.equal(rice(bread.foods), rice(plate(1100, []).foods))
})

test('one pot for two gives everyone a share of everything', () => {
  const goals = [mealGoal(day, 'dinner', all), { kcal: 503, protein: 37, carbs: 57, fat: 14 }]
  const pot = sharePlate(couscous, goals, { way: 'tailored', sides, book })
  assert.ok(Math.abs(pot.shares[0].part + pot.shares[1].part - 1) < 1e-9)
  for (const [i, [key, whole]] of pot.foods.entries()) {
    assert.ok(Math.abs(pot.shares.reduce((sum, share) => sum + share.foods[i][1], 0) - whole) < 1e-9, key)
  }
})

test('tuna takes the place of sardines with as much protein, and a scanned food brings its own values', () => {
  const goal = mealGoal(day, 'dinner', all), sardines = couscous.foods[1][0]
  const swapped = replaceFood(couscous, sardines, 'tuna', book)
  assert.equal(grams(swapped.dish.foods, sardines), undefined)
  const protein = (key: string, foods: readonly [string, number][]) => book.foods[key].protein * grams(foods, key)! / 100
  assert.ok(Math.abs(protein('tuna', swapped.dish.foods) - protein(sardines, couscous.foods)) < 2)

  const label = { id: 'scan', kcal: 160, protein: 26, carbs: 0, fat: 6, salt: 0.9, fibre: 0, source: 'label' }
  const scanned = replaceFood(couscous, sardines, { key: 'food:scan', food: label }, book)
  const plate = servePlate(scanned.dish, goal, { way: 'tailored', sides, book: scanned })
  assert.ok(grams(plate.foods, 'food:scan')! > 0)
  assert.ok(plate.hit < 2)
  assert.equal(mayEat(scanned.dish, answers({ leaveOut: ['lupin'] }), none, { ...book, foods: scanned.foods }), false, 'nobody knows its allergens')
  const blind = servePlate(scanned.dish, goal, { way: 'tailored', sides, book })
  assert.equal(grams(blind.foods, 'food:scan'), grams(scanned.dish.foods, 'food:scan'), 'without its values it keeps its grams')
})

test('amounts have a kitchen measure', () => {
  assert.deepEqual(measure(book.foods.egg, 110), { count: 2, unit: 'egg' })
  assert.deepEqual(measure(book.foods.chickpeas_tin, 120), { count: 0.5, unit: 'tin' })
  assert.deepEqual(measure(book.foods.chickpeas_tin, 355), { count: 1.5, unit: 'tin' })
  assert.equal(measure(book.foods.chickpeas_tin, 5), null)
  assert.equal(measure(book.foods.couscous_dry, 60), null)
})

test('nobody is offered what they do not eat', () => {
  for (const each of book.dishes) {
    for (const leaveOut of [['milk'], ['gluten', 'soy'], ['nuts', 'egg', 'fish']] as const) {
      const who = answers({ leaveOut: [...leaveOut] }), mine = dishFor(each, who, book)
      if (!mayEat(mine, who, none, book)) continue
      for (const [key] of mine.foods) for (const allergen of leaveOut) assert.ok(!book.foods[key].tags.includes(allergen), `${each.id} ${key}`)
    }
    if (mayEat(each, answers({ diet: 'vegan' }), none, book)) assert.ok(each.foods.every(([key]) => !book.foods[key].animal), each.id)
    if (mayEat(each, answers({ diet: 'no_pork' }), none, book)) assert.ok(each.foods.every(([key]) => !book.foods[key].tags.includes('pork')), each.id)
  }
  assert.equal(mayEat(couscous, answers(), new Set(['chickpeas_tin']), book), false)
  assert.equal(mayEat(couscous, answers(), new Set([book.foods.chickpeas_tin.id]), book), false, 'hidden by its row on the server')
  assert.equal(mayEat({ ...couscous, foods: [['nobody_knows', 50]] }, answers(), none, book), false)
  const noPeanut = answers({ leaveOut: ['peanut'] }), recipe = (food: string) => ({ ...couscous, id: 'own:1', contains: [], foods: [[food, 50]] as [string, number][] })
  assert.ok(book.dishes.every((each) => !each.contains.includes('lupin') || !mayEat(each, noPeanut, none, book)), 'who reacts to peanut may react to lupin')
  assert.deepEqual(['lupin', 'lupini', 'chickpeas_tin'].map((food) => mayEat(recipe(food), noPeanut, none, book)), [false, false, true])
  assert.equal(mayEat(recipe('peanut'), answers({ leaveOut: ['lupin'] }), none, book), true, 'but not the other way round')
  assert.ok(!sidesFor(couscous, answers({ leaveOut: ['milk'] }), none, book).includes('greek2'))
  assert.ok(!sidesFor({ ...couscous, meal: 'breakfast' }, answers(), none, book).includes('rice_pouch'))
  assert.ok(!sidesFor({ ...couscous, mood: 'sweet' }, answers(), none, book).includes('bread'))
  assert.ok(sidesFor(couscous, answers({ diet: 'vegan' }), none, book).every((key) => !book.foods[key].animal))
})

test('bought roast chicken gives way to plain breast, but a sauce with the same allergen does not', () => {
  const who = answers({ leaveOut: ['celery'] })
  const plain = dishFor(dish('JP11'), who, book), bought = dish('JP11').foods.find(([key]) => !plain.foods.some(([each]) => each === key))![0]
  assert.deepEqual(plain.instead, { [bought]: 'chicken_breast_cooked' }, 'the steps name what is on the plate')
  assert.ok(plain.foods.every(([key]) => !book.foods[key].tags.includes('celery')))
  assert.equal(mayEat(plain, who, none, book), true)
  assert.equal(dishFor(dish('JP11'), answers(), book), dish('JP11'), 'everyone else keeps the dish as it is')
  for (const id of ['peruvian-0', 'WA132']) assert.equal(mayEat(dishFor(dish(id), who, book), who, none, book), false, id)
})

test('a dish needs only what the person has', () => {
  assert.equal(canCook({ ...couscous, needs: ['oven'] }, answers()), false)
  assert.equal(canCook({ ...couscous, needs: ['kettle'] }, answers()), true)
  assert.equal(canCook({ ...couscous, needs: undefined }, answers({ appliances: [] })), true, 'nothing noted, nothing needed')
})

test('Pure takes any dish of pure foods, cooks it in olive oil, and puts only pure things next to it', () => {
  const pure = new Set(['lentils_cooked', 'potato', 'olive_oil', 'banana', 'walnut'])
  const foods = Object.fromEntries(Object.entries(book.foods).map(([key, food]) => [key, { ...food, pure: pure.has(key) }]))
  const shelf: Cookbook = { ...book, foods, kitchens: [...book.kitchens, { id: 'pure', region: 'pure', light: ['', ''], sides: ['bread', 'banana', 'walnut'] }] }
  const who = answers({ kitchens: ['pure'] })
  const potato = { ...couscous, id: 'x', foods: [['potato', 200], ['oil', 5], ['olive_oil', 5]] as [string, number][] }
  assert.deepEqual(dishFor(potato, who, shelf).foods, [['potato', 200], ['olive_oil', 10]])
  assert.deepEqual(dishFor({ ...potato, foods: [['potato', 200], ['oil', 5], ['ham', 20]] }, who, shelf).foods[1], ['oil', 5])
  assert.deepEqual(sidesFor(dishFor(potato, who, shelf), who, none, shelf), ['banana', 'walnut'])
})
