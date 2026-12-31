import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { batchOf, cooling, pot, withBoxes } from '../src/lib/cookbook/prep.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import type { Cookbook, MealPlan } from '../src/lib/cookbook/types.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const kept = new Map<string, string>(), heard: string[] = [], page = new EventTarget()
Object.assign(globalThis, {
  localStorage: { getItem: (key: string) => kept.get(key) ?? null, setItem: (key: string, value: string) => { kept.set(key, value) }, removeItem: (key: string) => { kept.delete(key) } },
  window: page,
  StorageEvent: class extends Event { key: string | null; constructor(type: string, init: { key?: string }) { super(type); this.key = init.key ?? null } },
})
const { clockFace, hearClocks, readClocks, saveClock } = await import('../src/components/plan/boxClock.ts')
const { takeBox } = await import('../src/components/plan/takeBox.ts')
const HOUR = 60 * 60_000

test('each pot has its own clock for its own person, and putting its boxes away stops only that one', () => {
  const stop = hearClocks('me', () => heard.push('heard')), soon = Date.now() + HOUR
  saveClock('me', 'chili', { ends: soon, day: '2027-01-03' })
  saveClock('me', 'oats', { ends: soon + HOUR, day: '2027-01-03', weighed: 900 })
  assert.deepEqual(Object.keys(readClocks('me')), ['chili', 'oats'])
  assert.deepEqual(readClocks('somebody else'), {})
  assert.deepEqual(readClocks(undefined), {})
  saveClock('me', 'chili', null)
  assert.deepEqual(readClocks('me'), { oats: { ends: soon + HOUR, day: '2027-01-03', weighed: 900 } })
  assert.equal(heard.length, 3, 'this page hears of each change')
  saveClock('somebody else', 'soup', { ends: soon, day: '2027-01-03' })
  assert.equal(heard.length, 3)
  stop()
})

test('nobody is called for boxes of yesterday, and a broken store calls nobody', () => {
  saveClock('late', 'chili', { ends: Date.now() - HOUR, day: '2027-01-03' })
  assert.equal(Object.keys(readClocks('late')).length, 1, 'an hour late still counts')
  assert.deepEqual(readClocks('late', Date.now() + 12 * HOUR), {})
  for (const broken of ['{', '[]', '{"chili":{"ends":"soon"}}', '{"chili":null}']) {
    localStorage.setItem('fitrmax.cook-along.cooling.late', broken)
    assert.deepEqual(readClocks('late'), {}, broken)
  }
})

test('the clock counts down to nothing and not below', () => {
  assert.deepEqual([90 * 60_000, 48 * 60_000 + 12_000, 59_001, 1, 0, -5000].map(clockFace), ['90:00', '48:12', '1:00', '0:01', '0:00', '0:00'])
})

test('a meal out of a pot nobody called cooked cooks it on that day, and starts the clock of the other boxes unless the day is over', () => {
  const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
  const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions'), simple: read('simple'), keeping: read('keeping') }
  const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' }), facts: PlanFacts = { goal, lowest, meals: mealsOf(), now: '20:00' }
  const sunday = '2027-01-10', plan = newPlan(goal, { kitchens: ['italian', 'mexican'], stop: 2 }), dish = setTable(plan, facts, book).offered.find(({ id, meal }) => meal === 'dinner' && book.keeping!.dishes[id])!
  const waits = (day: string): MealPlan => ({ ...plan, batches: [batchOf('pot', pot(dish, 'dinner', 4, { plan, facts, book }, read('cooking')), 'dinner', day, 4)] })
  const ate = (before: MealPlan, day: string, today: string) => {
    let after = before
    const box = withBoxes(before, today, facts, book).days[day]?.dinner?.box ?? { batch: 'pot', id: before.batches![0].boxes[0].id }
    localStorage.removeItem('fitrmax.cook-along.cooling.eater')
    const take = takeBox(before, box, { day, meal: 'dinner' }, 'eater', { today, facts }, book)
    assert.deepEqual(readClocks('eater'), {}, 'not before the meal is saved')
    take((edit) => { after = edit(after) })
    const [batch] = after.batches!
    assert.equal(batch.boxes.filter(({ gone }) => gone?.day === day).length, 1)
    assert.ok(batch.boxes.every(({ place }) => place !== 'pot'))
    return { after, batch, clock: readClocks('eater').pot }
  }
  const { after, batch, clock } = ate(waits(sunday), sunday, sunday)
  assert.equal(clock.day, sunday)
  assert.ok(Math.abs(clock.ends - Date.now() - cooling(batch, book) * 60_000) < 5000)
  assert.equal(ate(after, addDays(sunday, 1), addDays(sunday, 1)).clock, undefined, 'the pot was cooked before')
  const early = ate(waits(addDays(sunday, 1)), sunday, sunday)
  assert.deepEqual([early.batch.day, early.clock.day], [sunday, addDays(sunday, 1)], 'cooked today, and "Not cooked yet" knows its old day')
  const late = ate(waits(sunday), sunday, addDays(sunday, 1))
  assert.deepEqual([late.batch.day, late.clock], [sunday, undefined], 'yesterday the pot was cooked, and nobody is called for it today')
})
