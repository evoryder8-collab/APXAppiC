import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import type { Cooking } from '../src/lib/cookbook/cookSteps.ts'
import { answered, listStart, minutesOf, tended, withPot } from '../src/lib/cookbook/flow.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { brokenWeek } from '../src/lib/cookbook/limits.ts'
import { mergePlan, sameJSON } from '../src/lib/cookbook/mergePlan.ts'
import { addDays, daysBetween } from '../src/lib/cookbook/numbers.ts'
import { changePlan, NO_PLAN } from '../src/lib/cookbook/planStore.ts'
import { ate, batchOf, cooked, eatenOn, evening, keeps, moved, next, notFor, pot, potMinutes, prepDays, putBack, state, withBoxes, type PrepMeal } from '../src/lib/cookbook/prep.ts'
import { shoppingList } from '../src/lib/cookbook/shopping.ts'
import type { Cookbook, MealPlan } from '../src/lib/cookbook/types.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'
import { CALLS, run, write } from '../tools/cookbook/prep-cases.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const text = readFileSync(new URL('../shared/cookbook/prep-cases.json', import.meta.url), 'utf8'), { books, cases } = JSON.parse(text)
const cooking: Cooking = read('cooking')
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions'), keeping: books.boxes.keeping, simple: read('simple') }
const find = (id: string) => book.dishes.find((dish) => dish.id === id)!
const sunday = '2027-01-03', on = (by: number) => addDays(sunday, by)
const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' })
const facts = (over: Partial<PlanFacts> = {}): PlanFacts => ({ goal, lowest, meals: mealsOf(), ...over })
const guest = { id: 'g1', name: '', sex: 'female', kg: 60, goal: 'maintain', level: 'light' } as const
const start = (over = {}): MealPlan => newPlan(goal, { kitchens: ['italian', 'british'], stop: 2, ...over })

function stands(dish: string, meal: PrepMeal, count: number, plan = start(), today = sunday): MealPlan {
  const made = pot(find(dish), meal, count, { plan, facts: facts(), book }, cooking)
  return cooked({ ...plan, batches: [...plan.batches ?? [], batchOf(`${dish}-${meal}`, made, meal, today, count)] }, `${dish}-${meal}`, today, facts(), book)
}

test('prep-cases.json is what the engine gives today', () => {
  for (const each of cases) assert.deepEqual(run(each, books) ?? null, each.out, `${each.name}. Run: node tools/cookbook/prep-cases.mjs`)
  assert.equal(text, write(), 'Run: node tools/cookbook/prep-cases.mjs')
  assert.deepEqual(Object.keys(CALLS).filter((call) => !cases.some((each: { call: string }) => each.call === call)), [], 'a function without a case')
})

test('nobody eats a box after its time, whatever is in it and however often it is somebody else\'s turn to cook', () => {
  for (const dish of ['IT20', 'GB168', 'CN156', 'AR164']) for (const meal of ['lunch', 'dinner'] as const) for (const skipped of [[], [1], [1, 2], [2, 3, 4]]) {
    let plan = stands(dish, meal, dish === 'AR164' ? 2 : 6)
    const { days } = keeps(find(dish), book), count = plan.batches![0].boxes.length
    let eaten = 0
    for (let i = 0; i < 20; i++) {
      const today = on(i), box = withBoxes(plan, today, facts(), book).days[today]?.[meal]?.box
      if (box && !skipped.includes(i)) {
        const batch = plan.batches![0], one = batch.boxes.find(({ id }) => id === box.id)!
        assert.ok(one.place === 'fridge' && (one.thawed ? daysBetween(one.thawed, today) <= 1 : daysBetween(batch.day, today) <= days), `${dish} for ${meal}, day ${i}: ${JSON.stringify(one)}`)
        plan = ate(plan, box, { day: today, meal })
        eaten++
      }
      const { thaw, freeze } = evening(plan, today, facts({ now: '22:00' }), book)
      plan = moved(moved(plan, thaw, 'fridge', today), freeze, 'freezer', today)
    }
    if (!skipped.length) assert.equal(eaten, count, `${dish} for ${meal}`)
  }
})

test('a box with something the person leaves out by now is never offered, and the app knows why', () => {
  const plan = stands('IT20', 'lunch', 4), all = { today: sunday, facts: facts() }
  assert.equal(next(plan, on(1), book)?.box.id, 'me-1')
  const strict = answered(plan, { leaveOut: ['milk'] }, all.today, all.facts, book)
  assert.deepEqual(notFor(strict.batches![0], strict, book), ['milk'])
  assert.equal(next(strict, on(1), book), undefined)
  assert.deepEqual(prepDays(strict, sunday, facts(), book), [])
  assert.ok(strict.days[on(1)].lunch, 'the plan has another lunch by now')
  assert.equal(strict.batches![0].boxes.some(({ gone }) => gone), false, 'the boxes are still there, for somebody else')
  assert.equal(next(answered(strict, { leaveOut: [] }, all.today, all.facts, book), on(1), book)?.box.id, 'me-1')
})

/** A week with a pot that waits. */
function waits(dish: string, meal: PrepMeal, count: number, day = sunday, plan = tended(start(), sunday, facts(), book).plan): MealPlan {
  return withPot(plan, batchOf('pot', pot(find(dish), meal, count, { plan, facts: facts(), book }, cooking), meal, day, count), sunday, facts(), book)
}

test('a pot with something the person leaves out by now is not bought or cooked, whichever device they said it on', () => {
  const plan = waits('IT20', 'lunch', 5, on(1)), milk = (list: MealPlan) => shoppingList(list, sunday, 7, book).filter(({ food }) => book.foods[food].tags.includes('milk'))
  assert.ok(milk(plan).length > 0)
  const isClean = (now: MealPlan, name: string) => {
    assert.deepEqual([now.batches, milk(now)], [[], []], name)
    for (let i = 0; i < 7; i++) assert.ok(now.days[on(i)].lunch, `${name}: lunch on day ${i}`)
    assert.deepEqual(tended(now, sunday, facts(), book).plan, now, `${name}: a second look changes nothing`)
  }
  const mine = answered(plan, { leaveOut: ['milk'] }, sunday, facts(), book)
  isClean(mine, 'here')
  isClean(tended({ ...plan, answers: { ...plan.answers, leaveOut: ['milk'] } }, sunday, facts(), book).plan, 'an older app sent only the answer')

  const theirs = { ...plan, batches: plan.batches!.map((batch) => ({ ...batch, day: on(2) })) }, done = cooked(plan, 'pot', sunday, facts(), book)
  for (const [one, other] of [[mine, theirs], [theirs, mine]]) {
    const merged = mergePlan(plan, one, other, book), clean = tended(merged, sunday, facts(), book).plan
    assert.equal(merged.batches!.length, 1, 'the other device moved the pot, so the merge has it again')
    isClean(clean, 'after the merge')
    assert.ok(sameJSON(mergePlan(merged, clean, merged, book), clean) && sameJSON(mergePlan(merged, merged, clean, book), clean), 'and it does not come back')
  }
  for (const merged of [mergePlan(plan, mine, done, book), mergePlan(plan, done, mine, book)]) {
    const now = tended(merged, sunday, facts(), book).plan
    assert.deepEqual([now.batches![0].boxes.length, prepDays(now, sunday, facts(), book)], [5, []], 'cooked on the other device: the boxes are there and are not offered')
  }
})

test('the list always holds the foods of the pot that waits', () => {
  const week = tended(start(), sunday, facts(), book).plan, need = (plan: MealPlan, from: string) => new Map(shoppingList(plan, from, 7, book).map((item) => [item.food, item.need]))
  const ticked: MealPlan = { ...week, bought: { [sunday]: Object.keys(book.foods) } }, plan = waits('GB168', 'dinner', 4, on(2), ticked), keys = (all: MealPlan) => Object.values(all.batches![0].portions).flat().map(([food]) => book.foods[food].buyAs ?? food)
  assert.deepEqual(plan.bought[sunday].filter((food) => keys(plan).includes(food)), [], 'crossed off before the pot was planned')
  assert.deepEqual([listStart(waits('GB168', 'dinner', 4, on(7), ticked), on(1)), listStart(plan, on(1))], [sunday, sunday])
  const made = plan.batches![0], late = withPot(ticked, { ...made, day: on(8) }, on(4), facts(), book)
  assert.deepEqual([late.bought, listStart(late, on(4))], [{}, on(4)], 'a pot after the end of the list')

  const empty = { ...waits('GB168', 'dinner', 4), days: {} }
  for (let i = 0; i <= 7; i++) assert.deepEqual(need(empty, on(i)), need(empty, sunday), `not cooked for ${i} days`)
  assert.equal(need(cooked(empty, 'pot', sunday, facts(), book), on(1)).size, 0, 'cooked, so nothing more to buy')
})

test('the count is true when a dinner box is eaten for lunch, or only marked the day after', () => {
  const plan = stands('GB168', 'dinner', 3, start({ guests: [guest] })), ref = { batch: 'GB168-dinner', id: 'me-1' }, gone = (now: MealPlan) => now.batches![0].boxes.filter(({ gone }) => gone).map(({ id }) => id)
  assert.deepEqual(gone(ate(plan, ref, { day: on(1), meal: 'lunch' })), ['me-1'], 'the other one still has their box')
  // One box of the guest is left for good. It must not keep the batch in the plan for ever.
  const all = [1, 2, 3].reduce((now, at) => ate(now, { ...ref, id: `me-${at}` }, { day: on(at), meal: at === 1 ? 'lunch' : 'dinner' }), plan)
  const kept = (today: string) => changePlan({ ...NO_PLAN, row: { id: 'p', revision: 1, plan: all } }, (now) => ({ ...now! }), today).unsent!.plan.batches!.length
  assert.deepEqual([gone(all).length, kept(on(30)), kept(on(40))], [5, 1, 0])

  const afternoon = facts({ now: '16:00' }), day = eatenOn(plan.batches![0], on(1), afternoon), marked = ate(plan, ref, { day, meal: 'dinner' })
  assert.deepEqual([day, prepDays(marked, on(1), afternoon, book).map(({ day, box }) => `${day} ${box.id}`)], [sunday, [`${on(1)} me-2`, `${on(2)} me-3`]], 'tonight still has its box')
})

test('the day a pot is cooked counts the minutes of the whole pot', () => {
  const plan = waits('GB168', 'dinner', 5), on = withBoxes(plan, sunday, facts(), book), whole = pot(find('GB168'), 'dinner', 5, { plan, facts: facts(), book }, cooking).dish.work
  const minutes = (day: string, all = on, ...tables: [Cooking?]) => minutesOf(all.days[day].dinner!, all, book, ...tables), ready = withBoxes(cooked(plan, 'pot', sunday, facts(), book), sunday, facts(), book)
  assert.ok(whole > find('GB168').work)
  assert.deepEqual([minutes(sunday, on, cooking), minutes(sunday), minutes(addDays(sunday, 1), on, cooking), minutes(sunday, ready, cooking)], [whole, find('GB168').work, 2, 2])
})

test('eaten and taken back leaves the plan as it was, with the box of the guest', () => {
  const plan = stands('GB168', 'dinner', 3, start({ guests: [guest] })), ref = { batch: 'GB168-dinner', id: 'me-1' }, after = ate(plan, ref, { day: sunday, meal: 'dinner' })
  assert.deepEqual(after.batches![0].boxes.filter(({ gone }) => gone).map(({ id }) => id), ['me-1', 'g1-1'])
  assert.deepEqual(putBack(after, ref), plan)
})

test('two phones: what one ate and the other moved are both true', () => {
  const plan = stands('IT20', 'lunch', 5), one = ate(plan, { batch: 'IT20-lunch', id: 'me-1' }, { day: on(1), meal: 'lunch' })
  const other = moved(ate(plan, { batch: 'IT20-lunch', id: 'me-2' }, { day: on(1), meal: 'dinner' }), plan.batches!.flatMap((batch) => batch.boxes.slice(2, 3).map((box) => ({ batch, box }))), 'fridge', on(1))
  for (const merged of [mergePlan(plan, one, other, book), mergePlan(plan, other, one, book)]) {
    assert.deepEqual(merged.batches![0].boxes.map(({ place, thawed, gone }) => [place, thawed, gone?.how, gone?.meal]),
      [['fridge', undefined, 'eaten', undefined], ['fridge', undefined, 'eaten', 'dinner'], ['fridge', on(1), undefined, undefined], ['freezer', undefined, undefined, undefined], ['freezer', undefined, undefined, undefined]])
  }
})

test('the whole pot is bought once, on the day it is cooked', () => {
  const made = pot(find('GB168'), 'dinner', 4, { plan: start({ guests: [guest] }), facts: facts(), book }, cooking), plan = { ...start({ guests: [guest] }), batches: [batchOf('b', made, 'dinner', on(1), 4)] }
  const need = (from: string, days: number, now = plan) => Object.fromEntries(shoppingList(withBoxes(now, sunday, facts(), book), from, days, book).map(({ food, need }) => [food, need]))
  for (const [food, grams] of made.foods) if (food !== 'salt') assert.ok(Math.abs(need(sunday, 7)[food] - grams) <= 5, `${food}: ${need(sunday, 7)[food]} for ${grams}`)
  assert.deepEqual(need(on(2), 5, cooked(plan, 'b', on(1), facts(), book)), {}, 'nothing more on the days that only take a box')
})

test('a big pot takes longer to cut and no longer to simmer', () => {
  const minutes = (id: string, plates: number) => potMinutes(find(id), find(id).foods.map(([food, grams]) => [food, grams * plates]), book, cooking)
  for (const dish of book.dishes) {
    const own = minutes(dish.id, dish.serves), seven = minutes(dish.id, 7), fourteen = minutes(dish.id, 14)
    assert.deepEqual([own.work, own.wait], [dish.work, Math.max(dish.wait, dish.work)], `${dish.id}: a recipe takes what it says`)
    assert.ok(dish.work <= seven.work && seven.work <= fourteen.work && own.wait <= seven.wait && seven.wait <= fourteen.wait, dish.id)
    assert.ok(fourteen.work < dish.work * Math.max(1, 14 / dish.serves) + 1, `${dish.id}: one big pot is never slower than many small ones`)
  }
  // Two hours on the stove stay two hours. Only the knife works longer.
  assert.equal(minutes('AR164', 16).wait - minutes('AR164', 8).wait, minutes('AR164', 16).work - minutes('AR164', 8).work)
})

test('the week around the boxes holds its limits, and a second look changes nothing', () => {
  const plan = tended(start(), sunday, facts(), book).plan, made = pot(find('GB168'), 'lunch', 5, { plan, facts: facts(), book }, cooking)
  const now = cooked(withPot(plan, batchOf('b', made, 'lunch', sunday, 5), sunday, facts(), book), 'b', sunday, facts(), book), all = withBoxes(now, sunday, facts(), book)
  assert.deepEqual(brokenWeek(all, on(6), facts(), book), [])
  for (let i = 1; i <= 5; i++) assert.deepEqual([now.days[on(i)].lunch, all.days[on(i)].lunch?.dish], [undefined, 'GB168'])
  assert.deepEqual(tended(now, sunday, facts(), book).plan, now)
})
