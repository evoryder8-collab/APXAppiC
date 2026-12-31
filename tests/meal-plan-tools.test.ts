import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { alternatives, recommend, tonight } from '../src/lib/cookbook/day.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { dishAt, moreAt } from '../src/lib/cookbook/serving.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import { inKitchen, isOvernight, lacks, stepsFor } from '../src/lib/cookbook/tools.ts'
import { MOODS, type Appliance, type Cookbook, type CookbookStep, type PlanAnswers, type Stop } from '../src/lib/cookbook/types.ts'
import { fillPlan } from '../src/lib/cookbook/week.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
const first = '2027-01-04', { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'stay' })
const facts: PlanFacts = { goal, lowest, meals: mealsOf(), now: '06:00' }
const USUAL: Appliance[] = ['kettle', 'microwave', 'hob', 'oven', 'blender'], less = (...gone: Appliance[]) => USUAL.filter((each) => !gone.includes(each))
const planFor = (answers: Partial<PlanAnswers>) => newPlan(goal, { stop: 1, kitchens: ['italian'], ...answers }, 7)
const dish = (id: string) => book.dishes.find((each) => each.id === id)!
const cookable = (tools: Appliance[]) => book.dishes.filter((each) => !lacks(inKitchen(each, { appliances: tools }, book))).length

test('the usual five tools cook every dish, and a home without one of them loses only what nothing else can do', () => {
  assert.equal(cookable(USUAL), book.dishes.length)
  assert.equal(cookable(less('microwave')), book.dishes.length)
  assert.equal(cookable(less('kettle')), book.dishes.length)
  const oven = book.dishes.filter(({ needs }) => needs?.includes('oven')).length, basket = book.dishes.filter(({ airFryer }) => airFryer).length
  assert.equal(cookable(less('oven')), book.dishes.length - oven)
  assert.equal(cookable([...less('oven'), 'air_fryer']), book.dishes.length - oven + basket)
})

test('a dish with every tool at home is the dish itself', () => {
  assert.equal(inKitchen(dish('US205'), { appliances: USUAL }, book), dish('US205'))
  assert.equal(inKitchen({ ...dish('US205'), needs: undefined }, { appliances: [] }, book).missing, undefined, 'nothing noted, nothing needed')
})

test('the minutes a card shows are those of the way it is cooked', () => {
  const potato = dish('US107'), pot = inKitchen(potato, { appliances: ['hob'] }, book)
  assert.deepEqual(pot.madeWith, { microwave: 'hob' })
  assert.ok(pot.wait > potato.wait + 15 && pot.work > potato.work, 'a whole sweet potato boils far longer than it stands in the microwave')
  const chicken = dish('US205'), basket = inKitchen(chicken, { appliances: ['hob', 'air_fryer'] }, book)
  assert.deepEqual(basket.steps!.find(([action]) => action === 'air_fry')!.slice(2), [32, 180])
  assert.equal(basket.wait, chicken.wait - 8)
})

test('the example in the guide is true', () => {
  const bass = inKitchen(dish('TR131'), { appliances: ['hob', 'microwave', 'air_fryer'] }, book)
  assert.deepEqual([bass.steps!.find(([action]) => action === 'air_fry')!.slice(2), book.steps.TR131.find(([action]) => action === 'bake')!.slice(2)], [[13, 180], [16, 200]])
  assert.match(read('../guide/en').topics.your_tools.example, /Sea bass then takes 13 minutes at 180 degrees, not 16 at 200/)
})

test('a list shows first what can be cooked, then what lacks one tool, then two, and hides nothing', () => {
  for (const stop of [0, 1, 2, 3] as Stop[]) for (const kitchen of ['italian', 'british', 'indian']) {
    const all = moreAt(setTable(planFor({ kitchens: [kitchen] }), facts, book), stop, ''), some = moreAt(setTable(planFor({ kitchens: [kitchen], appliances: ['hob', 'kettle'] }), facts, book), stop, '')
    assert.deepEqual(some.map((each) => each.dish.id).sort(), all.map((each) => each.dish.id).sort(), `${kitchen} ${stop} hides something`)
    const missing = some.map((each) => lacks(each.dish))
    assert.deepEqual(missing, [...missing].sort((a, b) => a - b), `${kitchen} ${stop}`)
    const order = all.map((each) => each.dish.id), can = some.filter((each) => !lacks(each.dish)).map((each) => each.dish.id)
    assert.deepEqual(can, order.filter((id) => can.includes(id)), 'inside a group the order stays')
  }
})

test('the slider stops at a dish that can be cooked, and only shows another when nobody has one', () => {
  for (const stop of [0, 1, 2, 3] as Stop[]) for (const { id } of book.kitchens) {
    const shown = dishAt(setTable(planFor({ kitchens: [id], appliances: less('oven') }), facts, book), first, 'dinner', stop)
    assert.equal(lacks(shown!.dish), 0, `${id} ${stop}`)
  }
  const oven = { ...book, dishes: book.dishes.filter(({ needs }) => needs?.includes('oven')) }
  const table = setTable(planFor({ appliances: ['kettle'] }), facts, oven), shown = dishAt(table, first, 'dinner', 1)!
  assert.ok(lacks(shown.dish) > 0)
  assert.equal(lacks(shown.dish), Math.min(...table.listed.filter(({ stop, meal }) => stop === 1 && (meal === 'dinner' || meal === 'lunch')).map(lacks)), 'the fewest missing')
})

test('what the app chooses by itself can always be cooked, and a dish the person picked stands', () => {
  for (const appliances of [less('oven'), less('hob'), ['microwave', 'kettle'] as Appliance[]]) {
    const plan = planFor({ appliances }), can = (id: string) => lacks(inKitchen(dish(id), { appliances }, book)) === 0
    const week = fillPlan(plan, first, 7, facts, book).plan
    for (const day of Object.values(week.days)) for (const planned of Object.values(day)) assert.ok(can(planned!.dish), `${appliances}: ${planned!.dish} in the week`)
    const offers = alternatives(week, first, 'dinner', facts, book)
    for (const stop of [0, 1, 2, 3] as Stop[]) {
      const other = tonight(week, first, 'dinner', stop, facts, book)
      if (other) assert.ok(can(other.planned.dish) && !other.missing, `tonight ${stop}`)
    }
    for (const mood of [undefined, ...MOODS.main]) {
      const { pick, moods } = recommend(week, first, 'dinner', mood, [], facts, book)
      assert.ok(pick ? can(pick.planned.dish) && !pick.missing : mood && !moods.includes(mood), `recommend ${mood}`)
    }
    assert.deepEqual(offers.map((each) => each.missing?.length ?? 0), offers.map((each) => each.missing?.length ?? 0).sort((a, b) => a - b))
  }
  const picked = { dish: 'IT20', foods: dish('IT20').foods, mine: true as const }
  const plan = { ...planFor({ appliances: less('oven') }), days: { [first]: { dinner: picked } } }
  assert.equal(fillPlan(plan, first, 1, facts, book).plan.days[first].dinner!.dish, 'IT20')
})

test('the steps are those of this plate: its foods, its water, and nothing soaks that need not', () => {
  const stew = { ...book.dishes[0], id: 'stew', foods: [['chickpea_dry', 60], ['chicken_breast_raw', 140]] as [string, number][] }
  const steps: CookbookStep[] = [['soak_overnight', ['chickpea_dry']], ['fry', ['chicken_breast_raw'], 8], ['add_water', [], 200], ['simmer', ['chickpea_dry', 'chicken_breast_raw'], 60], ['rest', [], 5]]
  const { foods } = stew, on = (planned: Parameters<typeof stepsFor>[1]) => stepsFor(stew, planned, { foods: book.foods, steps: { stew: steps } })
  assert.deepEqual(on({ foods }), steps)
  assert.deepEqual(on({ foods: [['chickpea_dry', 90], ['chicken_breast_raw', 210], ['apple', 150]], sides: ['apple'] })[2], ['add_water', [], 300], 'half as much again on the plate, and the apple next to it takes no water')
  assert.deepEqual(on({ foods: [['chickpea_dry', 1]] }).find(([action]) => action === 'add_water'), ['add_water', [], 10], 'never nothing')
  const tin = on({ foods: [['chickpeas_tin', 150], foods[1]], instead: { chickpea_dry: 'chickpeas_tin' } })
  assert.deepEqual(tin.map(([action, named]) => [action, named]), [['fry', ['chicken_breast_raw']], ['add_water', []], ['simmer', ['chickpeas_tin', 'chicken_breast_raw']], ['rest', []]], 'nobody soaks a tin')
  const other = on({ foods: [['black_beans_dry', 60], foods[1]], instead: { chickpea_dry: 'black_beans_dry' } })
  assert.deepEqual(other[0], ['soak_overnight', ['black_beans_dry']], 'other dry beans need the water too')
  assert.deepEqual(on({ foods: [foods[1]] }).map(([action]) => action), ['fry', 'add_water', 'simmer', 'rest'], 'a step goes with its food, and one that names no food stays')
  assert.deepEqual([on({ foods }), other, tin, on({ foods: [foods[1]] })].map(isOvernight), [true, true, false, false])
  const pot: CookbookStep[] = [['boil', ['chickpea_dry'], 50]], boiled = (now: string) => stepsFor(stew, { foods: [[now, 150]], instead: { chickpea_dry: now } }, { foods: book.foods, steps: { stew: pot } })
  assert.deepEqual([boiled('chickpeas_tin'), boiled('black_beans_dry')], [[['boil', ['chickpeas_tin'], 5]], [['boil', ['black_beans_dry'], 50]]], 'a tin gets warm, and other dry beans cook')
  assert.deepEqual(stepsFor(stew, { foods }, { foods: book.foods, steps: { stew: [['boil', [], 20]] } }), [['boil', [], 20]], 'a pot that names no food keeps its time')
  assert.deepEqual(on({ foods: [['tofu', 200]], instead: { chickpea_dry: 'tofu', chicken_breast_raw: 'tofu' } }).at(-2), ['simmer', ['tofu'], 60], 'one food in the place of two is named once')
})

test('a dish says that it needs the night when its steps do', () => {
  for (const each of book.dishes) assert.equal(isOvernight(stepsFor(each, each, book)), !!each.ahead, each.id)
})
