import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { homeOf, inPlan, isWaiting, mineOf, placesNow, placesOf, potDishes, prepMeals, reach, uncooked } from '../src/components/plan/prepView.ts'
import { cookView } from '../src/components/plan/cookView.ts'
import type { Cooking } from '../src/lib/cookbook/cookSteps.ts'
import { mayEat } from '../src/lib/cookbook/eater.ts'
import { withPot } from '../src/lib/cookbook/flow.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { batchOf, cooked, onStove, pot, prepDays, type PrepMeal } from '../src/lib/cookbook/prep.ts'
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
  const plan = start(), table = setTable(plan, facts, book), ends = new Set<string>()
  for (const { id, meal } of book.dishes) {
    if (!book.keeping!.dishes[id] || meal === 'snack') continue
    const { most, why } = reach(table.dish(id)!, meal === 'breakfast' ? 'breakfast' : 'dinner', table)
    assert.ok(most === 0 || (most >= 2 && most <= 7), `${id}: ${most}`)
    assert.equal(why === undefined, most === 7 || most === 0, `${id} says why it ends at ${most}`)
    if (why) ends.add(why.endsWith('_meat') ? 'meat' : 'freezer')
  }
  assert.deepEqual([...ends].sort(), ['freezer', 'meat'])
  assert.equal(reach(book.dishes.find(({ meal }) => meal === 'breakfast')!, 'dinner', table).most, 0, 'a breakfast is no dinner')
})

test('a page opens with the kitchen of its dish, for a simple plate the one it is seasoned with', () => {
  const plan = start({ kitchens: ['italian', 'greek'] }), home = (id?: string) => homeOf(plan, id, facts, book)
  assert.deepEqual([home(), home('simple:chicken:rice:salad:plain:1'), home('simple:chicken:rice:salad:thai:1')], [plan.answers.kitchens, plan.answers.kitchens, ['thai']])
})

test('a dish with something the person leaves out is nothing for boxes, however it was asked for', () => {
  const plan = start(), open = setTable(plan, facts, book), prepared = book.dishes.filter(({ id, meal }) => book.keeping!.dishes[id] && meal !== 'snack'), asked = new Set<string>()
  for (const answers of [{ leaveOut: ['peanut'] }, { leaveOut: ['milk'] }, { diet: 'vegan' }] as const) {
    const now = { ...plan, answers: { ...plan.answers, ...answers } } as MealPlan, table = setTable(now, facts, book)
    for (const { id, meal: own } of prepared) {
      const dish = table.dish(id)!, meal = own === 'breakfast' ? 'breakfast' : 'dinner'
      if (mayEat(dish, now.answers, new Set(), book)) continue
      assert.equal(reach(dish, meal, table).most, 0, `${id} for ${JSON.stringify(answers)}`)
      if (reach(open.dish(id)!, meal, open).most) asked.add(JSON.stringify(answers))
    }
  }
  assert.equal(asked.size, 3, 'each of them closes dishes that others may cook')
  const some = prepared.map(({ id }) => open.dish(id)!).find((dish) => dish.meal === 'dinner' && reach(dish, 'dinner', open).most)!, [food] = some.foods.find(([key]) => book.foods[key].kind !== 'taste')!
  assert.equal(reach(some, 'dinner', setTable(plan, { ...facts, hidden: [food] }, book)).most, 0, 'nor with a food they hid')
})

test('the app finds a dish that lasts, another one after that, and one for fewer days before it finds none', () => {
  const plan = start(), table = setTable(plan, facts, book), first = potDishes(plan, sunday, 'dinner', 6, [], facts, book), second = potDishes(plan, sunday, 'dinner', 6, [first.pick!], facts, book)
  assert.ok(first.pick && second.pick && first.pick !== second.pick)
  for (const id of first.dishes) assert.ok(reach(table.dish(id)!, 'dinner', table).most >= 6, id)
  const short = book.dishes.filter(({ id, meal }) => book.keeping!.dishes[id] && meal === 'dinner' && reach(table.dish(id)!, 'dinner', table).most === 3)
  const few = potDishes({ ...plan, answers: { ...plan.answers, kitchens: [...new Set(short.map(({ kitchen }) => kitchen))] } }, sunday, 'dinner', 6, [], facts, { ...book, dishes: short })
  assert.ok(few.pick && !few.dishes.length)
  assert.deepEqual(potDishes(plan, sunday, 'dinner', 6, [], facts, { ...book, dishes: [] }), { pick: null, dishes: [] })
})

test('a pot offers every dish of the chosen kitchens that lasts, and none of another kitchen', () => {
  for (const kitchen of ['thai', 'japanese', 'italian', 'west-african']) for (const diet of ['everything', 'vegan'] as const) {
    const now = start(), plan = { ...now, answers: { ...now.answers, kitchens: [kitchen], diet } } as MealPlan, table = setTable(plan, facts, book)
    for (const meal of ['breakfast', 'lunch', 'dinner'] as const) for (const count of [3, 6]) {
      const { pick, dishes } = potDishes(plan, sunday, meal, count, [], facts, book), all = [...dishes, ...pick ? [pick] : []]
      assert.deepEqual(all.filter((id) => table.dish(id)!.kitchen !== kitchen), [], `${kitchen} ${diet} ${meal}`)
      if (meal === 'dinner' && diet === 'everything') assert.ok(dishes.length >= 5, `${kitchen}: ${dishes.length}`)
    }
  }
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
  const next = withPot(plan, batch, wednesday, facts, book), made = pot(dishOf(plan, id), 'dinner', 6, { plan, facts, book }, cooking)
  const list = new Map(shoppingList(next, sunday, 1, book).map((item) => [item.food, item.need]))
  for (const [food, grams] of made.foods) assert.ok((list.get(book.foods[food].buyAs ?? food) ?? 0) > 0 || book.foods[food].kind === 'taste', `${food} ${grams}`)
  assert.deepEqual(prepDays(next, wednesday, facts, book).map(({ day }) => day), Array.from({ length: 6 }, (_, at) => addDays(sunday, at)))
  const { dish } = onStove(batch, next, book, cooking)!
  assert.deepEqual([dish.work, dish.wait], [made.dish.work, made.dish.wait], 'the pot page counts the same minutes')
})

test('only the meals of the person are offered, and never a snack', () => {
  assert.deepEqual(prepMeals(facts), ['breakfast', 'lunch', 'dinner'])
  assert.deepEqual(prepMeals({ ...facts, meals: mealsOf('dinner', 'snack') }), ['dinner'])
})

test('"Not cooked yet" takes everything back, and a box is the meal it will be', () => {
  const plan = start({ guests: [ana] }), id = potDishes(plan, sunday, 'dinner', 6, [], facts, book).pick!, waits = { ...plan, batches: [potOf(plan, id, 'dinner', 6, addDays(sunday, 1))] }
  const done = cooked(waits, id, sunday, facts, book), [batch] = done.batches!, { fridge, freezer } = placesNow(batch)
  assert.ok(isWaiting(waits.batches[0]) && !isWaiting(batch))
  assert.equal(fridge + freezer, 12, 'the boxes of both')
  assert.deepEqual(uncooked(done, id, addDays(sunday, 1)), waits)
  const planned = inPlan(done, { batch, box: batch.boxes[0] }, wednesday, 'lunch').days[wednesday].lunch!
  assert.deepEqual([planned.dish, planned.foods, planned.from, planned.box], [id, batch.portions.me, sunday, { batch: id, id: 'me-1' }])
})

test('Cook along opens for the whole pot, with its minutes, and says nothing of what is added on the day', () => {
  const plan = start({ kitchens: ['british', 'italian'] }), photos = read('cook-photos'), names = read('names/en'), all = book.dishes.filter(({ id, meal }) => book.keeping!.dishes[id] && meal !== 'snack').slice(0, 120)
  let guided = 0
  for (const { id, meal } of all) {
    const batch = potOf(plan, id, meal === 'breakfast' ? 'breakfast' : 'dinner', 6, sunday), { dish, foods, fresh } = onStove(batch, plan, book, cooking)!
    const meals = { pot: { dish: id, foods, way: plan.answers.way }, appliances: plan.answers.appliances, others: {}, learned: {} }
    const one = cookView(meals, { book, names }, { cooking, photos }), whole = cookView({ ...meals, batch: id }, { book, names }, { cooking, photos })
    if (!whole) continue
    guided++
    assert.ok(whole.page.minutes >= one!.page.minutes, `${id} takes at least as long for six`)
    assert.ok(dish.work >= one!.dish.work, id)
    for (const food of whole.page.cards.flatMap(({ parts }) => parts.flatMap(({ foods: shown }) => shown))) assert.ok(!fresh.includes(food), `${id}: ${food} is not cooked`)
  }
  assert.ok(guided > 100, `${guided} of ${all.length}`)
})
