import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { alternatives, bend, recommend, tonight } from '../src/lib/cookbook/day.ts'
import { isForFew } from '../src/lib/cookbook/eater.ts'
import { goalOf, type EatenMeal, type PlanFacts } from '../src/lib/cookbook/goal.ts'
import { habit, learnHand, learnSwaps } from '../src/lib/cookbook/learn.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { totals } from '../src/lib/cookbook/plate.ts'
import type { Cookbook, MealPlan, PlanAnswers, PlanMeal, PlannedDish } from '../src/lib/cookbook/types.ts'
import { fillPlan } from '../src/lib/cookbook/week.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
const first = '2027-01-04', day = '2027-01-06'
const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' })
const facts: PlanFacts = { goal, lowest, meals: mealsOf(), now: '14:00' }
const week = (answers: Partial<PlanAnswers> = {}, seed = 7): MealPlan => fillPlan(newPlan(goal, { stop: 1, kitchens: ['italian'], ...answers }, seed), first, 7, { ...facts, now: undefined }, book).plan
const plan = week()
const dish = (id: string) => book.dishes.find((each) => each.id === id)!
const lunch = (by: number, foods: EatenMeal['foods'] = []): EatenMeal => {
  const { kcal, protein, carbs, fat } = goalOf(day, 'lunch', facts)
  return { day, meal: 'lunch', kcal: kcal * by, protein: protein * by, carbs: carbs * by, fat: fat * by, foods }
}
const of = (from: MealPlan, meal: PlanMeal) => totals(from.days[day][meal]!.foods, book)
const kinds = (planned: PlannedDish | undefined) => (planned?.why ?? []).map(({ kind }) => kind)

test('after a bigger lunch the later meals get smaller: protein stays, starch goes, and nothing falls under its floor', () => {
  const bent = bend(plan, day, [lunch(1.5)], facts, book)
  assert.deepEqual(bent.days[day].breakfast, plan.days[day].breakfast)
  assert.deepEqual({ ...bent.days, [day]: null }, { ...plan.days, [day]: null })
  for (const meal of ['snack', 'dinner'] as const) {
    assert.ok(kinds(bent.days[day][meal]).includes('bigger_earlier'))
    assert.ok(of(bent, meal).kcal >= goalOf(day, meal, facts).kcal * 0.6 && of(bent, meal).kcal < of(plan, meal).kcal)
  }
  const left = (key: 'protein' | 'carbs') => of(bent, 'dinner')[key] / of(plan, 'dinner')[key]
  assert.ok(left('carbs') < left('protein') && left('carbs') < 0.75)
  assert.ok(lunch(1.5).protein + of(bent, 'breakfast').protein + of(bent, 'snack').protein + of(bent, 'dinner').protein >= goal.protein)
  assert.deepEqual(bend(bent, day, [lunch(1.5)], facts, book), bent, 'asking again changes nothing')
  assert.deepEqual(bend(bent, day, [lunch(1.5)], { ...facts, eaten: [lunch(1.5)] }, book), bent, 'and it does not matter in which list the meal stands')
})

test('after a bigger lunch the day never falls under the lowest energy, also when the plates come out a little small', () => {
  const small: PlanFacts = { ...facts, lowest: goal.kcal, meals: mealsOf('breakfast', 'lunch', 'dinner') }
  const { plan } = fillPlan(newPlan(goal, { stop: 1, way: 'original' }), first, 7, { ...small, now: undefined }, book), days = Object.keys(plan.days)
  assert.equal(days.length, 7)
  for (const day of days) for (const by of [1.2, 1.3]) {
    const [breakfast, big] = (['breakfast', 'lunch'] as const).map((meal) => goalOf(day, meal, small)), eaten = { ...lunch(1), day, kcal: big.kcal * by, protein: big.protein * by }
    const dinner = totals(bend(plan, day, [eaten], small, book).days[day].dinner!.foods, book).kcal
    assert.ok(breakfast.kcal + eaten.kcal + dinner >= goal.kcal - 1e-6, `${day}, lunch times ${by}`)
  }
})

test('after a smaller lunch the rest grows, a small difference moves nothing, and a corrected entry brings the plates back', () => {
  const bent = bend(plan, day, [lunch(0.4)], facts, book)
  assert.ok(kinds(bent.days[day].dinner).includes('smaller_earlier') && of(bent, 'dinner').kcal > of(plan, 'dinner').kcal * 1.1)
  assert.deepEqual(bend(plan, day, [lunch(1.1)], facts, book), plan)
  const back = bend(bent, day, [lunch(1)], facts, book)
  assert.ok(!kinds(back.days[day].dinner).includes('smaller_earlier'))
  assert.ok(Math.abs(of(back, 'dinner').kcal / goalOf(day, 'dinner', facts).kcal - 1) < 0.1)
})

test('a snack out of the plan counts too, a huge one stops at 60 %, and what the person set by hand stays', () => {
  const extra: EatenMeal = { day, meal: null, kcal: 1500, protein: 20, carbs: 200, fat: 70, foods: [] }
  const hand = plan.days[day].dinner!.foods[0], mine: MealPlan = { ...plan, days: { ...plan.days, [day]: { ...plan.days[day], dinner: { ...plan.days[day].dinner!, hand: [hand[0]] } } } }
  const bent = bend(mine, day, [extra], facts, book)
  assert.ok(of(bent, 'dinner').kcal >= goalOf(day, 'dinner', facts).kcal * 0.6)
  assert.deepEqual(bent.days[day].dinner!.foods.find(([key]) => key === hand[0]), hand)
  const scanned: MealPlan = { ...plan, days: { ...plan.days, [day]: { ...plan.days[day], dinner: { ...plan.days[day].dinner!, foods: [['scan:761', 100]] } } } }
  assert.deepEqual(bend(scanned, day, [extra], facts, book).days[day].dinner!.foods, [['scan:761', 100]])
  assert.equal(bend(plan, '2028-01-01', [{ ...extra, day: '2028-01-01' }], facts, book), plan, 'a day without a plan')
})

test('tonight only: another stop, the same kitchen, and the same main food when there is one', () => {
  for (const stop of [0, 2, 3] as const) {
    const near = tonight(plan, day, 'dinner', stop, facts, book)!
    assert.equal(dish(near.planned.dish).stop, stop)
    assert.equal(near.stop, stop)
    assert.equal(dish(near.planned.dish).kitchen, 'italian')
    assert.deepEqual(near.planned.why?.[0], { kind: 'tonight_only' })
    assert.ok(near.hit < 2)
  }
  assert.deepEqual(tonight(plan, day, 'dinner', 0, facts, book, { kind: 'short_night', minutes: 40 })!.planned.why?.[0], { kind: 'short_night', minutes: 40 })
  assert.equal(tonight(plan, day, 'dinner', 0, { ...facts, hidden: Object.keys(book.foods) }, book), null)
})

test('the slider of one meal goes back to the chosen kitchens, even from a dish of another one', () => {
  const thai = { ...plan, answers: { ...plan.answers, kitchens: ['thai'] }, days: { [day]: { dinner: { dish: 'IN145', foods: dish('IN145').foods, way: 'tailored' as const } } } }
  for (const stop of [0, 1, 3] as const) assert.equal(dish(tonight(thai, day, 'dinner', stop, facts, book)!.planned.dish).kitchen, 'thai', `stop ${stop}`)
})

test('dishes to swap to: the best fit first, never the one on the plate, and own recipes among them', () => {
  const own = { id: 'own:1', name: 'x', serves: 2, meal: 'dinner' as const, foods: [['chicken_breast_raw', 400], ['pasta_dry', 160], ['olive_oil', 16], ['tomato', 400]] as [string, number][] }
  const offers = alternatives({ ...plan, recipes: [own] }, day, 'dinner', facts, book)
  assert.ok(offers.length >= 5)
  assert.ok(offers.every(({ planned }) => planned.dish !== plan.days[day].dinner!.dish && planned.mine))
  assert.deepEqual(offers.map(({ hit }) => hit), offers.map(({ hit }) => hit).sort())
  assert.ok(offers.some(({ planned }) => planned.dish === 'own:1'))
  assert.ok(alternatives(plan, day, 'breakfast', facts, book).every(({ planned }) => dish(planned.dish).meal === 'breakfast'))
})

test('Recommend me: answers that have a dish, another one each time, and an open pack first', () => {
  const { moods, pick } = recommend(plan, day, 'dinner', undefined, [], facts, book)
  assert.ok(pick && pick.hit < 2 && pick.planned.dish !== plan.days[day].dinner!.dish)
  assert.ok(moods.length > 0 && moods.every((mood) => ['soup', 'fresh', 'grill', 'hearty'].includes(mood)))
  for (const mood of moods) assert.equal(dish(recommend(plan, day, 'dinner', mood, [], facts, book).pick!.planned.dish).mood, mood)
  assert.ok(recommend(plan, day, 'breakfast', undefined, [], facts, book).moods.every((mood) => mood === 'sweet' || mood === 'savoury'))

  const seen: string[] = [], stops: number[] = []
  for (let next = recommend(plan, day, 'dinner', undefined, seen, facts, book).pick; next; next = recommend(plan, day, 'dinner', undefined, seen, facts, book).pick) {
    assert.ok(!seen.includes(next.planned.dish))
    assert.equal(dish(next.planned.dish).kitchen, 'italian')
    seen.push(next.planned.dish)
    stops.push(next.stop)
  }
  assert.ok(seen.length > 20)
  assert.deepEqual([...new Set(stops)], [1, 0, 2, 3], 'this stop, then the simpler one, then the harder ones')
  assert.ok(dish(seen[0]).photo, 'the first idea has a picture')
  const quick = seen.filter((id) => dish(id).stop === 1), liver = quick.map((id) => isForFew(dish(id), book))
  assert.ok(liver.includes(true) && !liver.slice(0, liver.indexOf(true)).includes(true) && liver.slice(liver.indexOf(true)).every(Boolean), 'liver comes last')

  // Half a tin of chickpeas from yesterday comes before a better fit.
  const open: MealPlan = { ...plan, days: { [addDays(day, -1)]: { dinner: { dish: 'ME06', foods: [['chickpeas_tin', 120]], way: 'tailored' } } } }
  const why = recommend({ ...open, answers: { ...open.answers, stop: 0, kitchens: ['mediterranean'] } }, day, 'dinner', undefined, [], facts, book).pick!.planned.why
  assert.deepEqual(why?.[0], { kind: 'leftover', food: 'chickpeas_tin', grams: 120, day: addDays(day, -1) })
})

test('Recommend me hides an answer nobody can cook for this person, and says nothing when nothing is left', () => {
  const noSoup = { ...book, dishes: book.dishes.filter(({ mood }) => mood !== 'soup') }
  assert.ok(!recommend(plan, day, 'dinner', undefined, [], facts, noSoup).moods.includes('soup'))
  assert.equal(recommend(plan, day, 'dinner', 'soup', [], facts, noSoup).pick, null)
  assert.deepEqual(recommend(plan, day, 'dinner', undefined, [], { ...facts, hidden: Object.keys(book.foods) }, book), { moods: [], pick: null })
})

test('in a Pure plan every offer is pure, down to what lies next to it', () => {
  const pure = week({ kitchens: ['pure'], stop: 1 })
  const all = ['2027-01-04', '2027-01-06', '2027-01-08'].flatMap((on) => (['lunch', 'dinner', 'snack'] as const).flatMap((meal) => [
    recommend(pure, on, meal, undefined, [], facts, book).pick, ...([0, 1, 2, 3] as const).map((stop) => tonight(pure, on, meal, stop, facts, book)), ...alternatives(pure, on, meal, facts, book),
  ])).filter((each) => each !== null)
  assert.ok(all.length > 100)
  for (const { planned } of all) for (const [key] of planned.foods) assert.ok(book.foods[key].pure, `${planned.dish} ${key}`)
})

test('the hand is learned after four times and not before, and a plan that knows it is not corrected twice', () => {
  const days: MealPlan['days'] = {}, eaten: EatenMeal[] = []
  const eat = (i: number, planned: number, ate: number, knows = false) => {
    days[addDays(first, i)] = { dinner: { dish: 'ME06', foods: [['rice_cooked', planned]], way: 'tailored', ...(knows && { why: [{ kind: 'your_hand', food: 'rice_cooked' }] }) } }
    eaten.push({ day: addDays(first, i), meal: 'dinner', kcal: 0, protein: 0, carbs: 0, fat: 0, foods: [['rice_cooked', ate]] })
  }
  const learned = () => learnHand([...eaten].reverse(), { ...plan, days }).get('rice_cooked')
  for (let i = 0; i < 3; i++) eat(i, 200, 140)
  assert.equal(learned(), undefined)
  eat(3, 200, 140)
  assert.ok(Math.abs(learned()! - 0.7) < 1e-9)
  for (let i = 4; i < 9; i++) eat(i, 140, 140, true)
  assert.ok(Math.abs(learned()! - 0.7) < 1e-9)
  for (let i = 9; i < 13; i++) eat(i, 140, 196, true)
  assert.ok(Math.abs(learned()! - 0.98) < 1e-9)
})

test('two swaps teach, one does not, and a habit needs five days in a row', () => {
  const swap = (dishId: string, food?: string) => ({ day, meal: 'dinner' as const, dish: dishId, ...(food && { food }) })
  assert.deepEqual(learnSwaps({ ...plan, swaps: [swap('a', 'okra'), swap('b', 'okra'), swap('c', 'kale'), swap('d'), swap('d'), swap('e')] }), { foods: ['okra'], dishes: ['d'] })
  const oats = (i: number, foods: EatenMeal['foods'] = [['oats', 60], ['milk15', 200 + i]]): EatenMeal => ({ day: addDays(first, i), meal: 'breakfast', kcal: 400, protein: 20, carbs: 60, fat: 9, foods })
  assert.equal(habit([0, 1, 2, 3].map((i) => oats(i)), 'breakfast'), null)
  assert.deepEqual(habit([4, 2, 0, 1, 3].map((i) => oats(i)), 'breakfast'), [['oats', 60], ['milk15', 204]])
  assert.equal(habit([0, 1, 2, 3, 5].map((i) => oats(i)), 'breakfast'), null)
  assert.equal(habit([0, 1, 2, 3, 4, 5].map((i) => oats(i, i === 3 ? [['bread', 80]] : undefined)), 'breakfast'), null)
})
