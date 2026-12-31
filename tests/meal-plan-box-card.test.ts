import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { eveningSays } from '../src/components/plan/eveningSays.ts'
import { boxCards, boxEaten, boxOf } from '../src/components/plan/prepView.ts'
import { boxBack } from '../src/components/plan/takeBox.ts'
import { dishFor } from '../src/lib/cookbook/eater.ts'
import { boxFacts } from '../src/lib/cookbook/facts.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { foodsIn } from '../src/lib/cookbook/planStore.ts'
import { along, ate, batchOf, boxDays, cooked, eatenAs, evening, moved, next, pot, putAway, putBack, runsLow, withBoxes, type PrepMeal } from '../src/lib/cookbook/prep.ts'
import { totals } from '../src/lib/cookbook/plate.ts'
import { forTonight } from '../src/lib/cookbook/serving.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import type { Cookbook, MealPlan } from '../src/lib/cookbook/types.ts'
import type { LoggedMeal } from '../src/lib/food.ts'
import { mealBlockIdempotencyKey } from '../src/lib/mealBlocks.ts'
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
  const night = at('19:30', { eaten: [{ ...goal, day, meal: 'dinner', foods: [] }] }), { thaw } = evening(eaten, day, night, book), after = moved(eaten, thaw, 'fridge', day)
  assert.equal(thaw.length, 2, 'one for each of them')
  assert.deepEqual(evening(after, day, night, book).thaw, [])
  assert.equal(says(after, addDays(day, 1)).fridge, 1)
})

test('a dinner box at the time of lunch is lunch, once', () => {
  const plan = start(), box = next(plan, monday, book, 'dinner')!, as = (facts: PlanFacts) => eatenAs(box, plan, monday, facts, book), { time: noon } = morning.meals.find(({ meal }) => meal === 'lunch')!
  const lunch = { ...goal, day: monday, meal: 'lunch' as const, foods: [] }
  assert.equal(as(at(noon)), 'lunch')
  assert.equal(as(at(noon, { eaten: [lunch] })), 'dinner', 'lunch is logged already')
  assert.equal(as(at('09:30')), 'dinner')
  assert.equal(as(at('23:50')), 'dinner', 'late in the evening it is still dinner')
  const breakfast = book.dishes.find((dish) => dish.meal === 'breakfast' && book.keeping!.dishes[dish.id])!.id, oats = fresh(newPlan(goal, { kitchens: ['british'], stop: 2 }), breakfast, 'breakfast', 2)
  assert.equal(eatenAs(next(oats, monday, book, 'breakfast')!, oats, monday, at(noon), book), 'breakfast')
})

/** Eats the box of each day from Sunday on, and says what the person logged on the last of them. */
const eatUntil = (plan: MealPlan, last: string) => {
  let now = plan, day = sunday
  for (; day <= last; day = addDays(day, 1)) {
    const { batch, box } = next(now, day, book, 'dinner')!
    now = ate(now, { batch: batch.id, id: box.id }, { day, meal: 'dinner' })
  }
  return { plan: now, facts: at('19:30', { eaten: [{ ...goal, day: last, meal: 'dinner', foods: [] }] }) }
}

test('one message an evening: the box for tomorrow, and cooking again only on the evening before', () => {
  const words = { book, names: read('names/en') }, plan = start(), said: Record<string, string> = {}
  for (let on = 0; on < 6; on++) {
    const day = addDays(sunday, on), { plan: now, facts } = eatUntil(plan, day), says = eveningSays(now, day, facts, words, 'en')
    if (says) said[on] = `${says.title} | ${says.text}`
    for (const language of ['ro', 'th'] as const) assert.equal(!!eveningSays(now, day, facts, { book, names: read(`names/${language}`) }, language), !!says)
  }
  const thaw = Object.values(said).filter((each) => each.startsWith("Take tomorrow's box out: ")), again = Object.values(said).filter((each) => each.includes('Cook again tomorrow?'))
  assert.equal(thaw.length, plan.batches![0].boxes.filter(({ place }) => place === 'freezer').length, JSON.stringify(said))
  assert.equal(again.length, 1, JSON.stringify(said))
  const { plan: end, facts } = eatUntil(plan, addDays(sunday, Number(Object.entries(said).find(([, each]) => each.includes('Cook again tomorrow?'))![0]))), day = facts.eaten![0].day
  assert.ok(!JSON.stringify(eveningSays(end, day, facts, words, 'en', [end.batches![0].id])).includes('Cook again'), 'not for a pot they do not want again')
  assert.equal(eveningSays({ ...plan, batches: [] }, sunday, morning, words, 'en'), null)
})

test('the places outside the plan find the same boxes with the little they know', () => {
  const { plan } = eatUntil(start(), monday), now = new Date(`${addDays(monday, 1)}T09:30:00Z`), settings = { addons: { time_zone: 'UTC' } } as unknown as Parameters<typeof boxFacts>[0]['settings']
  const { today, facts } = boxFacts({ profile: { user_id: 'sam' } as Parameters<typeof boxFacts>[0]['profile'], settings }, [], now), tuesday = addDays(monday, 1)
  assert.equal(today, tuesday)
  const theirs = boxDays(plan, tuesday, facts, book), ours = boxDays(plan, tuesday, morning, book)
  assert.deepEqual(Object.keys(theirs), Object.keys(ours))
  assert.deepEqual(Object.values(theirs).map((day) => day!.dinner?.box), Object.values(ours).map((day) => day!.dinner?.box))
  assert.ok(runsLow(plan, tuesday, facts, book).length === runsLow(plan, tuesday, morning, book).length)
  for (const [food] of plan.batches![0].portions.me) assert.ok(foodsIn(plan).includes(food), food)
})

test('what is saved for a day never names a box', () => {
  const planned = withBoxes(start(), sunday, morning, book).days[sunday].dinner!
  assert.ok(planned.box && planned.from)
  const saved = forTonight({ planned } as Parameters<typeof forTonight>[0])
  assert.ok(!('box' in saved) && !('from' in saved), JSON.stringify(saved))
  assert.equal(saved.dish, planned.dish)
})

test('a meal from a box says where it comes from, and logging one of a pot nobody called cooked cooks it', () => {
  const plan = start(), dinner = withBoxes(plan, sunday, morning, book).days[sunday].dinner!
  assert.equal(boxOf(dinner, plan)!.box.place, 'fridge')
  assert.equal(boxOf({}, plan), undefined)
  const waits: MealPlan = { ...plan, batches: plan.batches!.map((batch) => ({ ...batch, boxes: batch.boxes.map((box) => ({ ...box, place: 'pot' })) })) }
  assert.equal(boxOf(dinner, waits), undefined, 'it has to be cooked first')
  const eaten = boxEaten(waits, dinner.box!, { day: sunday, meal: 'dinner' }, sunday, morning, book).batches![0].boxes
  assert.equal(eaten.filter(({ gone }) => gone).length, 1)
  assert.ok(eaten.every(({ place }) => place !== 'pot'))
})

test('a meal taken out of the log gives its box back, and something else next to the box does not', () => {
  const plan = start(), box = totals(plan.batches![0].portions.me, book).kcal
  const logged = (id: string, kcal: number, meal: 'lunch' | 'dinner' = 'dinner', day = sunday) =>
    ({ id, user_id: 'sam', local_date: day, meal_slot: meal, display_name: id, client_idempotency_key: mealBlockIdempotencyKey(id, meal), total_kcal: kcal }) as LoggedMeal
  const eat = (now: MealPlan, meal: 'lunch' | 'dinner' = 'dinner') => { const { batch, box: at } = next(now, sunday, book, 'dinner')!; return ate(now, { batch: batch.id, id: at.id }, { day: sunday, meal }) }
  const eaten = (now: MealPlan) => now.batches![0].boxes.filter(({ gone }) => gone).length, one = eat(plan), dinner = logged('chili', box)
  const after = (now: MealPlan, meal: LoggedMeal, left: LoggedMeal[] = []) => eaten(boxBack(now, meal, left, book))
  assert.equal(after(one, dinner), 0)
  assert.equal(after(one, logged('less rice', box * 0.75)), 0, 'an amount was changed before logging')
  assert.equal(after(one, logged('a snack', box / 2)), 1, 'the box was only marked, and this is no box')
  assert.equal(after(one, logged('pizza', box * 1.1), [dinner]), 1, 'the box is still in the log')
  assert.equal(after(one, dinner, [logged('pizza', box * 1.1)]), 0)
  assert.equal(after(one, logged('lunch', box, 'lunch')), 1, 'another meal')
  assert.equal(after(one, logged('later', box, 'dinner', monday)), 1, 'another day')
  assert.equal(after(eat(plan, 'lunch'), logged('at noon', box, 'lunch')), 0, 'a dinner box eaten as lunch')
  assert.equal(after(one, { ...dinner, client_idempotency_key: mealBlockIdempotencyKey('mine', 'custom:late-supper') }), 1, 'a moment of their own')
  assert.equal(after(eat(one), dinner, [logged('second', box)]), 1, 'of two boxes one comes back')
  assert.equal(after(plan, dinner), 0)
  assert.equal(boxBack({ ...plan, batches: undefined }, dinner, [], book).batches, undefined)
  const guests = start({ guests: [ana] }), both = eat(guests)
  assert.deepEqual([eaten(both), after(both, dinner)], [2, 0], 'and the box of the guest')
})
