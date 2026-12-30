import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import * as flow from '../src/lib/cookbook/flow.ts'
import { goalOf, type EatenMeal, type PlanFacts } from '../src/lib/cookbook/goal.ts'
import { learnSwaps } from '../src/lib/cookbook/learn.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { shoppingList } from '../src/lib/cookbook/shopping.ts'
import type { Cookbook, MealPlan, PlanAnswers, PlannedDish } from '../src/lib/cookbook/types.ts'
import type { FoodRecord } from '../src/lib/food.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps') }
const today = '2027-01-04'
const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' })
const facts: PlanFacts = { goal, lowest, meals: mealsOf(), now: '17:05' }
const made = (answers: Partial<PlanAnswers> = {}, known = facts) => flow.tended(newPlan(goal, { stop: 1, ...answers }) as MealPlan, today, known, book).plan
const plan = made()
const eaten = (day: string, meal: EatenMeal['meal'], foods: EatenMeal['foods'], by = 1): EatenMeal => {
  const { kcal, protein, carbs, fat } = goalOf(day, meal!, facts)
  return { day, meal, foods, kcal: kcal * by, protein: protein * by, carbs: carbs * by, fat: fat * by }
}

test('a new plan starts with the next meal and has seven days, and tending it again changes nothing', () => {
  assert.deepEqual(flow.daysAhead(plan, today), Array.from({ length: 7 }, (_, i) => addDays(today, i)))
  assert.deepEqual(Object.keys(plan.days[today]).sort(), ['dinner', 'snack'])
  assert.deepEqual(flow.tended(plan, today, facts, book), { plan, gaveWay: [] })
  assert.deepEqual(flow.nextMeal(plan, today, facts, true), { day: today, meal: 'dinner' }, 'start with dinner at five')
  assert.deepEqual(flow.nextMeal(plan, today, { ...facts, now: '23:30' }), { day: addDays(today, 1), meal: 'breakfast' })
  assert.deepEqual(flow.nextMeal(plan, today, { ...facts, eaten: [eaten(today, 'dinner', [])] }, true), { day: addDays(today, 1), meal: 'breakfast' })
})

test('with fewer than three days left the plan goes on by itself, and the days that stand stay as they are', () => {
  for (const [later, goesOn] of [[3, false], [4, true], [9, true]] as const) {
    const day = addDays(today, later), next = flow.tended(plan, day, { ...facts, now: '06:00' }, book).plan
    assert.equal(flow.daysAhead(next, day).length, goesOn ? 7 : 4, `after ${later} days`)
    for (const old of flow.daysAhead(plan, day)) assert.deepEqual(Object.values(next.days[old]).map(({ dish }) => dish), Object.values(plan.days[old]).map(({ dish }) => dish))
  }
})

test('a plan with a food only another device knows is left alone', () => {
  const recipe = { id: 'a', name: 'Moussaka', serves: 2, meal: 'dinner' as const, foods: [['00000000-0000-4000-8000-0000000000aa', 300]] as [string, number][] }
  const strange = { ...plan, recipes: [recipe] }
  assert.equal(flow.tended(strange, addDays(today, 9), facts, book).plan, strange)
  const row = { id: recipe.foods[0][0].toUpperCase(), name: 'Lamb mince', names_i18n: {}, nutrition_basis: 'per_100g', kcal_100: 250, protein_100: 18, carbs_100: 0, fat_100: 20, source: 'user' } as unknown as FoodRecord
  const kit = flow.knowing({ book, names: read('names/en'), language: 'en' as const }, strange, [row])
  assert.equal(kit.names.foods[recipe.foods[0][0]], 'Lamb mince')
  assert.ok(flow.daysAhead(flow.tended(strange, addDays(today, 9), facts, kit.book).plan, addDays(today, 9)).length === 7)
})

test('new answers fill the days again, but not what was chosen or is over, and one more person changes no dish', () => {
  const day = addDays(today, 1), mine: MealPlan = flow.swapped(plan, { day, meal: 'dinner' }, { ...plan.days[day].dinner!, mine: true })
  const night = { ...facts, now: '23:00' }, over = flow.tended(flow.answered(mine, { stop: 0 }, today, night, book), today, night, book).plan
  assert.deepEqual(over.days[today], mine.days[today], 'today is over')
  const vegan = flow.tended(flow.answered(mine, { diet: 'vegan' }, today, facts, book), today, facts, book).plan
  for (const later of flow.daysAhead(vegan, day)) for (const { dish } of Object.values(vegan.days[later])) assert.equal(book.dishes.find(({ id }) => id === dish)!.diet, 'vegan')
  const quick = flow.answered(mine, { stop: 0 }, today, facts, book)
  assert.deepEqual(quick.days[day], { dinner: mine.days[day].dinner })
  const guest = { id: 'g', name: '', sex: 'female' as const, kg: 60, goal: 'maintain' as const, level: 'light' }
  assert.deepEqual(flow.answered(mine, { guests: [guest] }, today, facts, book).days, mine.days)
  const original = flow.answered(mine, { way: 'original' }, today, facts, book)
  for (const later of flow.daysAhead(mine, day)) assert.deepEqual(Object.values(original.days[later]).map(({ dish, way }) => [dish, way]), Object.values(mine.days[later]).map(({ dish }) => [dish, 'original']))
})

test('a swap is remembered, a food that was taken off counts by itself, and both can come back', () => {
  const spot = { day: today, meal: 'dinner' as const }, old = plan.days[today].dinner!, food = old.foods[0][0]
  const without: PlannedDish = { ...old, foods: old.foods.slice(1) }
  let next = flow.swapped(plan, spot, { ...old, dish: 'mediterranean-0', mine: true })
  assert.deepEqual(next.swaps, [{ day: today, meal: 'dinner', dish: old.dish }])
  next = flow.swapped(flow.swapped(flow.swapped(next, spot, old), spot, without), spot, old)
  next = flow.swapped(next, spot, without)
  assert.deepEqual(learnSwaps(next).foods, [food])
  assert.deepEqual(learnSwaps(flow.broughtBack(next, { food })).foods, [])
  const twice = flow.swapped(flow.swapped(next, spot, { ...old, dish: 'x' }), spot, old)
  assert.ok(learnSwaps({ ...twice, swaps: [...twice.swaps, { day: today, meal: 'dinner', dish: old.dish }] }).dishes.includes(old.dish))
  assert.deepEqual(learnSwaps(flow.broughtBack(twice, { dish: old.dish })).foods, [food], 'bringing back a dish leaves the foods')
})

test('a break has no meals until its last day, and the plan does not fill it', () => {
  const rest = flow.paused(plan, today, 5, facts, book), back = addDays(today, 5)
  assert.equal(flow.startsAgain(rest, today), back)
  assert.deepEqual(flow.daysAhead(rest, today), Array.from({ length: 7 }, (_, i) => addDays(back, i)))
  assert.equal(flow.startsAgain(flow.tended(rest, addDays(today, 2), facts, book).plan, addDays(today, 2)), back)
  assert.equal(flow.startsAgain(plan, today), null)
})

test('the list stays the same list for a week, and what was eaten instead opened no pack', () => {
  const list = flow.crossed(flow.crossed(plan, 'egg', today), 'milk', today)
  assert.deepEqual(list.bought, { [today]: ['egg', 'milk'] })
  assert.equal(flow.listStart(list, addDays(today, 2)), today)
  assert.equal(flow.listStart(list, addDays(today, 7)), addDays(today, 7))
  assert.deepEqual(flow.crossed(flow.crossed(list, 'egg', today), 'milk', today).bought, {})
  const day = addDays(today, 1), [food, grams] = plan.days[day].dinner!.foods[0]
  const need = (from: MealPlan) => shoppingList(from, day, 1, book).find((each) => each.food === food)?.need ?? 0
  const pizza: PlanFacts = { ...facts, eaten: [eaten(day, 'dinner', [['pizza', 400]])] }
  assert.ok(need(plan) - need(flow.forTheShop(plan, pizza)) >= grams - 1e-6)
  const guest = { id: 'g', name: '', sex: 'male' as const, kg: 80, goal: 'maintain' as const, level: 'light' }
  assert.ok(need(flow.forTheShop({ ...plan, answers: { ...plan.answers, guests: [guest] } }, facts)) > need(plan) + grams * .6)
})

test('a pot names the meal that finishes it, and an overnight dish asks for something tonight', () => {
  const cooked: PlannedDish = { dish: 'stew', foods: [['beans', 100]], way: 'tailored' }, day = addDays(today, 1)
  const pot = { ...plan, days: { [today]: { dinner: cooked }, [day]: { lunch: { ...cooked, from: today } } } }
  assert.deepEqual(flow.againOn(pot, { day: today, meal: 'dinner' }), { day, meal: 'lunch' })
  assert.equal(flow.againOn(pot, { day, meal: 'lunch' }), null)
  assert.equal(flow.minutesOf(pot.days[day].lunch!, book), 2)
  const soaks = book.dishes.find((dish) => dish.ahead && book.steps[dish.id]?.some(([action, foods]) => action === 'soak_overnight' && foods.length))!
  const tonight = flow.aheadOf({ ...plan, days: { [day]: { dinner: { ...cooked, dish: soaks.id } } } }, today, facts, book)
  assert.deepEqual([tonight[0].what, tonight[0].dish, tonight[0].foods.length > 0], ['soak', soaks.id, true])
  assert.deepEqual(flow.aheadOf({ ...plan, days: { [day]: { dinner: { ...cooked, dish: soaks.id, from: today } } } }, today, facts, book), [])
})

test('someone who only plans dinner hears that it is half the day', () => {
  assert.equal(flow.halfADay({ ...facts, meals: mealsOf('dinner') }), 'dinner')
  assert.equal(flow.halfADay({ ...facts, meals: mealsOf('dinner', 'snack') }), 'dinner')
  assert.equal(flow.halfADay({ ...facts, meals: mealsOf('lunch', 'dinner') }), undefined)
  assert.equal(flow.halfADay(facts), undefined)
})
