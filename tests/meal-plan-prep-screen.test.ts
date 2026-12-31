import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { cookDay, mineOf, placesOf, potDishes, prepMeals, reach, wholePot } from '../src/components/plan/prepView.ts'
import type { Cooking } from '../src/lib/cookbook/cookSteps.ts'
import { withPot } from '../src/lib/cookbook/flow.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { batchOf, cooked, potMinutes, pot, prepDays, runsLow, type PrepMeal } from '../src/lib/cookbook/prep.ts'
import { shoppingList } from '../src/lib/cookbook/shopping.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import type { Cookbook, MealPlan } from '../src/lib/cookbook/types.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8')), cooking: Cooking = read('cooking')
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions'), simple: read('simple'), keeping: read('keeping') }
const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' }), facts: PlanFacts = { goal, lowest, meals: mealsOf(), now: '10:00' }
const wednesday = '2027-01-06', sunday = '2027-01-10', ana = { id: 'g1', name: 'Ana', sex: 'female', kg: 60, goal: 'maintain', level: 'light' } as const
const start = (over = {}): MealPlan => newPlan(goal, { kitchens: ['italian'], stop: 2, ...over })
const dishOf = (plan: MealPlan, id: string) => setTable(plan, facts, book).dish(id)!
const potOf = (plan: MealPlan, id: string, meal: PrepMeal, count: number, day: string) => batchOf(id, pot(dishOf(plan, id), meal, count, { plan, facts, book }, cooking), meal, day, count)

test('the slider goes as far as the freezer, the fridge or a week of meat allow, and says which of them ends it', () => {
  const plan = start(), ends = new Set<string>()
  for (const { id, meal } of book.dishes) {
    if (!book.keeping!.dishes[id] || meal === 'snack') continue
    const { most, by } = reach(dishOf(plan, id), meal === 'breakfast' ? 'breakfast' : 'dinner', plan, facts, book)
    assert.ok(most === 0 || (most >= 2 && most <= 7), `${id}: ${most}`)
    assert.equal(by === undefined, most === 7 || most === 0, `${id} says why it ends at ${most}`)
    if (by) ends.add(by === 'meat' ? by : 'freezer')
  }
  assert.deepEqual([...ends].sort(), ['freezer', 'meat'])
  assert.equal(reach(book.dishes.find(({ meal }) => meal === 'breakfast')!, 'dinner', plan, facts, book).most, 0, 'a breakfast is no dinner')
})

test('the app finds a dish that lasts, another one after that, and one for fewer days before it finds none', () => {
  const plan = start(), first = potDishes(plan, sunday, 'dinner', 6, [], facts, book), second = potDishes(plan, sunday, 'dinner', 6, [first.pick!], facts, book)
  assert.ok(first.pick && second.pick && first.pick !== second.pick)
  for (const id of first.dishes) assert.ok(reach(dishOf(plan, id), 'dinner', plan, facts, book).most >= 6, id)
  const short = book.dishes.filter(({ id, meal }) => book.keeping!.dishes[id] && meal === 'dinner' && reach(dishOf(plan, id), 'dinner', plan, facts, book).most === 3)
  const few = potDishes({ ...plan, answers: { ...plan.answers, kitchens: [...new Set(short.map(({ kitchen }) => kitchen))] } }, sunday, 'dinner', 6, [], facts, { ...book, dishes: short })
  assert.ok(few.pick && !few.dishes.length)
  assert.deepEqual(potDishes(plan, sunday, 'dinner', 6, [], facts, { ...book, dishes: [] }), { pick: null, dishes: [] })
})

test('the pot is planned for the next Sunday, and later for the day the boxes run out', () => {
  const plan = start(), { pick } = potDishes(plan, sunday, 'dinner', 4, [], facts, book)
  assert.equal(cookDay(plan, 'dinner', wednesday, facts, book), sunday)
  assert.equal(cookDay(plan, 'dinner', sunday, facts, book), sunday, 'on a Sunday it is today')
  const batch = potOf(plan, pick!, 'dinner', 4, sunday), stands = cooked({ ...plan, batches: [batch] }, batch.id, sunday, facts, book)
  const today = addDays(sunday, 3), left = { ...stands, batches: stands.batches!.map((each) => ({ ...each, boxes: each.boxes.map((box, at) => at < 3 ? { ...box, gone: { day: sunday, how: 'eaten' as const } } : box) })) }
  assert.equal(cookDay(left, 'dinner', today, facts, book), runsLow(left, today, facts, book)[0].cook)
})

test('what the page says of fridge and freezer is what the boxes do once the pot is cooked', () => {
  for (const meal of ['lunch', 'dinner'] as const) for (const guests of [[], [ana]]) {
    const plan = start({ guests }), id = potDishes(plan, sunday, meal, 6, [], facts, book).pick!, batch = potOf(plan, id, meal, 6, sunday)
    const says = placesOf(batch, plan, wednesday, facts, book), then = cooked({ ...plan, batches: [batch] }, id, sunday, { ...facts, now: '12:00' }, book).batches![0]
    assert.deepEqual(says, { fridge: mineOf(then).filter(({ place }) => place === 'fridge').length, freezer: mineOf(then).filter(({ place }) => place === 'freezer').length })
    assert.equal(says.fridge + says.freezer, 6)
  }
})

test('a pot in the plan is on the shopping list with every box of everyone, and gives the coming dinners their boxes', () => {
  const plan = start({ guests: [ana] }), id = potDishes(plan, sunday, 'dinner', 6, [], facts, book).pick!, batch = potOf(plan, id, 'dinner', 6, sunday)
  assert.equal(batch.boxes.length, 12)
  const next = withPot(plan, batch, wednesday, facts, book), whole = new Map(wholePot(batch)), made = pot(dishOf(plan, id), 'dinner', 6, { plan, facts, book }, cooking)
  for (const [food, grams] of made.foods) assert.ok(Math.abs(whole.get(food)! - grams) < 1e-6, food)
  const list = new Map(shoppingList(next, sunday, 1, book).map((item) => [item.food, item.need]))
  for (const [food, grams] of whole) assert.ok((list.get(book.foods[food].buyAs ?? food) ?? 0) > 0 || book.foods[food].kind === 'taste', `${food} ${grams}`)
  assert.deepEqual(prepDays(next, wednesday, facts, book).map(({ day }) => day), Array.from({ length: 6 }, (_, at) => addDays(sunday, at)))
  assert.deepEqual(potMinutes(dishOf(plan, id), wholePot(batch), book, cooking), { work: made.dish.work, wait: made.dish.wait }, 'the pot page counts the same minutes')
})

test('only the meals of the person are offered, and never a snack', () => {
  assert.deepEqual(prepMeals(facts), ['breakfast', 'lunch', 'dinner'])
  assert.deepEqual(prepMeals({ ...facts, meals: mealsOf('dinner', 'snack') }), ['dinner'])
})
