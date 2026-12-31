import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { boxCards } from '../src/components/plan/prepView.ts'
import { dishFor } from '../src/lib/cookbook/eater.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { along, ate, batchOf, cooked, eatenAs, evening, moved, next, pot, putAway, putBack, type PrepMeal } from '../src/lib/cookbook/prep.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import type { Cookbook, MealPlan } from '../src/lib/cookbook/types.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8')), cooking = read('cooking')
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions'), simple: read('simple'), keeping: read('keeping') }
const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' }), at = (now: string, over = {}): PlanFacts => ({ goal, lowest, meals: mealsOf(), now, ...over })
const sunday = '2027-01-10', monday = addDays(sunday, 1), morning = at('09:30'), ana = { id: 'g1', name: 'Ana', sex: 'female', kg: 60, goal: 'maintain', level: 'light' } as const
/** Six dinners that keep three days in the fridge and go in the freezer, cooked on this Sunday. */
const id = 'smoky-chili' in book.keeping!.dishes ? 'smoky-chili' : book.dishes.find((dish) => dish.meal === 'dinner' && ['italian', 'mexican'].includes(dish.kitchen) && book.keeping!.dishes[dish.id] && dish.contains.length > 0
  && boxesOf(newPlan(goal, { kitchens: ['italian', 'mexican'], stop: 2 }), dish.id).every(({ marks }) => marks.length === 6 && marks.some(({ is }) => is === 'freezer') && marks.some(({ is }) => is === 'fridge')))!.id
function fresh(plan: MealPlan, dish: string, meal: PrepMeal = 'dinner', count = 6): MealPlan {
  const made = pot(setTable(plan, morning, book).dish(dish)!, meal, count, { plan, facts: morning, book }, cooking)
  return cooked({ ...plan, batches: [...(plan.batches ?? []), batchOf(`${meal} pot`, made, meal, sunday, count)] }, `${meal} pot`, sunday, morning, book)
}
function boxesOf(plan: MealPlan, dish: string) { return boxCards(fresh(plan, dish), sunday, morning, book) }
const start = (over = {}) => fresh(newPlan(goal, { kitchens: ['italian', 'mexican'], stop: 2, ...over }), id)
const says = (plan: MealPlan, day: string, facts = morning) => boxCards(plan, day, facts, book).map(({ marks, fridge, freezer, until }) => ({ marks: marks.map(({ is, day }) => `${day ?? '?'} ${is}`), fridge, freezer, until }))[0]

test('the card counts the boxes, gives each its day, and says how long they last', () => {
  const plan = start(), [card] = boxCards(plan, sunday, morning, book)
  assert.equal(card.fridge + card.freezer, 6)
  assert.deepEqual(card.marks.map(({ day }) => day), Array.from({ length: 6 }, (_, on) => addDays(sunday, on)))
  assert.equal(card.until, addDays(sunday, 5))
  assert.deepEqual([card.old, card.notFor], [[], []])
  assert.equal(card.next!.box.id, card.marks[0].box.id)
  assert.deepEqual(boxCards({ ...plan, batches: [] }, sunday, morning, book), [])
})

test('eating one takes it off, undo and a tap on its mark put it back, for the guest too', () => {
  const plan = start({ guests: [ana] }), before = says(plan, sunday), { batch, box } = next(plan, sunday, book, 'dinner')!, ref = { batch: batch.id, id: box.id }
  const after = ate(plan, ref, { day: sunday, meal: 'dinner' }), card = says(after, sunday)
  assert.equal(card.fridge + card.freezer, 5)
  assert.equal(card.marks[0], `${sunday} eaten`)
  assert.equal(after.batches![0].boxes.filter(({ gone }) => gone).length, 2, 'the box of the guest goes with it')
  assert.deepEqual(says(putBack(after, ref), sunday), before)
  const away = putAway(plan, along({ batch, box }), sunday)
  assert.equal(says(away, sunday).marks[0], `${sunday} away`)
  assert.equal(away.batches![0].boxes.filter(({ gone }) => gone?.how === 'away').length, 2)
})

test('the card stays for the day of the last box, so that it can be taken back, and is gone the day after', () => {
  let plan = start()
  for (let on = 0; on < 6; on++) {
    const day = addDays(sunday, on), { batch, box } = next(plan, day, book, 'dinner')!
    plan = ate(plan, { batch: batch.id, id: box.id }, { day, meal: 'dinner' })
  }
  const last = addDays(sunday, 5)
  assert.deepEqual([says(plan, last).fridge, says(plan, last).freezer, next(plan, last, book, 'dinner')], [0, 0, undefined])
  assert.deepEqual(boxCards(plan, addDays(last, 1), morning, book), [])
})

test('a box that is too old is not counted and not offered, and neither is one with something the person leaves out by now', () => {
  const plan = start(), late = addDays(sunday, 5), [card] = boxCards(plan, late, morning, book)
  assert.ok(card.old.length > 0 && card.old.length === card.marks.filter(({ is }) => is === 'old').length)
  assert.equal(card.fridge + card.freezer + card.old.length, 6)
  assert.equal(card.next!.box.place, 'freezer')
  const [allergen] = dishFor(setTable(plan, morning, book).dish(id)!, plan.answers, book).contains, [now] = boxCards({ ...plan, answers: { ...plan.answers, leaveOut: [allergen] } }, sunday, morning, book)
  assert.deepEqual([now.notFor, now.fridge, now.freezer, now.next, now.marks.length], [[allergen], 0, 0, undefined, 6])
})

test('the thing to do tonight is done with one tap', () => {
  const plan = start({ guests: [ana] }), [card] = boxCards(plan, sunday, morning, book), first = card.marks.find(({ is }) => is === 'freezer')!, day = addDays(first.day!, -1)
  const eaten = card.marks.filter((mark) => mark.day! <= day).reduce((now, { batch, box, day: on }) => ate(now, { batch: batch.id, id: box.id }, { day: on!, meal: 'dinner' }), plan)
  const night = at('19:30', { eaten: [{ day, meal: 'dinner', sum: goal, foods: [] }] }), { thaw } = evening(eaten, day, night, book), after = moved(eaten, thaw, 'fridge', day)
  assert.equal(thaw.length, 2, 'one for each of them')
  assert.deepEqual(evening(after, day, night, book).thaw, [])
  assert.equal(says(after, addDays(day, 1)).fridge, 1)
})

test('a dinner box at the time of lunch is lunch, once', () => {
  const plan = start(), box = next(plan, monday, book, 'dinner')!, as = (facts: PlanFacts) => eatenAs(box, plan, monday, facts, book), { time: noon } = morning.meals.find(({ meal }) => meal === 'lunch')!
  const lunch = { day: monday, meal: 'lunch' as const, sum: goal, foods: [] }
  assert.equal(as(at(noon)), 'lunch')
  assert.equal(as(at(noon, { eaten: [lunch] })), 'dinner', 'lunch is logged already')
  assert.equal(as(at('09:30')), 'dinner')
  assert.equal(as(at('23:50')), 'dinner', 'late in the evening it is still dinner')
  const breakfast = book.dishes.find((dish) => dish.meal === 'breakfast' && book.keeping!.dishes[dish.id])!.id, oats = fresh(newPlan(goal, { kitchens: ['british'], stop: 2 }), breakfast, 'breakfast', 2)
  assert.equal(eatenAs(next(oats, monday, book, 'breakfast')!, oats, monday, at(noon), book), 'breakfast')
})
