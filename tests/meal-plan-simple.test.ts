import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { test } from 'node:test'
import { simpleParts, simplePlate, tonight } from '../src/lib/cookbook/day.ts'
import { mayEat } from '../src/lib/cookbook/eater.ts'
import { isUnknown, tended } from '../src/lib/cookbook/flow.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { keeps, mostBoxes, suitsBoxes } from '../src/lib/cookbook/prep.ts'
import { simpleChoice, simpleDish, simpleId, simpleName, type SimpleChoice } from '../src/lib/cookbook/simple.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import { inKitchen } from '../src/lib/cookbook/tools.ts'
import { ALLERGENS, APPLIANCES, type Appliance, type Cookbook, type CookbookDish, type CookbookStep, type MealPlan, type PlannedDish, type SimplePart, type Stop } from '../src/lib/cookbook/types.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const prep = read('prep-cases').books.boxes
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions'), simple: read('simple'), keeping: prep.keeping }
const { foods, actions } = book, simple = book.simple!, STOPS = [0, 1, 2, 3] as const, KITCHENS = Object.keys(simple.kitchens)
const today = '2027-01-04', { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' })
const facts = (over: Partial<PlanFacts> = {}): PlanFacts => ({ goal, lowest, meals: mealsOf(), ...over })
const thai: SimpleChoice = { protein: 'chicken', side: 'rice', green: 'salad', kitchen: 'thai', stop: 1 }

const plates = Object.keys(simple.proteins).flatMap((protein) => Object.keys(simple.sides).flatMap((side) => Object.keys(simple.greens).flatMap((green) =>
  KITCHENS.flatMap((kitchen) => STOPS.map((stop) => simpleDish(simpleId({ protein, side, green, kitchen, stop }), book)!)))))
const CUTS = ['cut', 'halve', 'slice', 'chop', 'grate', 'crush']
const isAnimal = (food: string) => ['meat', 'fish'].some((tag) => foods[food].tags.includes(tag))
const cookedIn = (steps: CookbookStep[]) => new Set(steps.flatMap(([action, list, minutes]) => actions[action].cooks && minutes ? list : []))
const minutesOf = (steps: CookbookStep[]) => steps.map(([, , minutes]) => minutes ?? 0)

test('every kitchen has a seasoning, and every plate obeys the rules of the cookbook', () => {
  assert.deepEqual(KITCHENS.filter((id) => id !== 'plain').sort(), book.kitchens.map(({ id }) => id).sort())
  assert.equal(plates.length, 4 * 4 * 4 * 32 * 4)
  assert.deepEqual(simple.order, [simple.proteins, simple.sides, simple.greens].flatMap((parts) => Object.keys(parts)))
  for (const { id, stop, steps: made, ...dish } of plates) {
    const steps = made!, on = dish.foods.map(([food]) => food), tags = new Set(on.flatMap((food) => foods[food].tags)), done = cookedIn(steps), named = new Set(steps.flatMap(([, list]) => list))
    assert.equal(new Set(on).size, on.length, `${id} has a food twice`)
    for (const [food, grams] of dish.foods) assert.ok(grams > 0 && grams <= foods[food].max, `${id}: ${grams} g of ${food}`)
    assert.deepEqual([...named].filter((food) => !on.includes(food)), [], id)
    assert.deepEqual(on.filter((food) => !named.has(food)), [], `${id} never says what to do with it`)
    assert.deepEqual(on.filter((food) => ['raw', 'dry'].includes(foods[food].state) && (isAnimal(food) || foods[food].family === 'rice' || /potato/.test(food)) && !done.has(food)), [], `${id} leaves raw`)
    assert.deepEqual(dish.contains, ALLERGENS.filter((each) => tags.has(each)), id)
    assert.equal(dish.diet, on.some(isAnimal) ? undefined : on.some((food) => foods[food].animal || foods[food].tags.includes('milk')) ? 'vegetarian' : 'vegan', id)
    assert.deepEqual([!!dish.alcohol, tags.has('rennet')], [tags.has('alcohol'), false], id)
    assert.deepEqual(dish.needs, [...new Set(steps.flatMap(([action]) => actions[action].needs ?? []))].sort(), id)
    assert.ok(steps.length <= (stop === 3 ? 11 : 9), `${id} has ${steps.length} steps`)
    for (const [action, list, minutes, degrees] of steps) {
      assert.ok(actions[action] && list.length && new Set(list).size === list.length, `${id}: ${action} ${list}`)
      assert.equal(degrees != null, actions[action].needs === 'oven', `${id}: ${action} and its degrees`)
      if (actions[action].cooks || action === 'marinate') assert.ok(minutes, `${id}: ${action} for how long`)
    }
    const minutes = minutesOf(steps), sum = minutes.reduce((all, one) => all + one, 0)
    assert.ok(Math.max(...minutes) <= dish.wait && dish.work <= dish.wait, id)
    if (dish.wait - dish.work >= 5) assert.ok(sum >= (dish.wait - dish.work) / 2, `${id} waits ${dish.wait} min, its steps say ${sum}`)
    if (dish.airFryer) for (const [, list] of steps.filter(([action]) => action === 'roast')) {
      assert.ok(dish.foods.reduce((all, [food, grams]) => all + (list.includes(food) ? grams : 0), 0) * dish.serves <= 800, `${id} does not fit one basket`)
    }
  }
})

test('the score is counted from the steps, and each stop keeps its limit', () => {
  // docs/MEAL-PLAN.md: one for each food that is cut, three for a pan or a tray, three for standing next to it, two for raw flesh.
  const head = ({ steps, foods: own }: SimplePart) => steps.reduce((sum, [action, list]) => sum
    + (['cut', 'halve', 'slice'].includes(action) && !steps.slice(0, steps.findIndex((step) => step[1] === list)).some(([each]) => actions[each].cooks) ? list.filter((food) => !isAnimal(food)).length : 0)
    + (['fry_through', 'fry_fish', 'fry_golden', 'grill'].includes(action) ? 6 : ['cook_rice', 'roast'].includes(action) ? 3 : 0), 0)
    + (own.some(([food]) => foods[food].state === 'raw' && isAnimal(food)) ? 2 : 0)
  for (const parts of [simple.proteins, simple.sides, simple.greens]) for (const [part, ways] of Object.entries(parts)) {
    assert.equal(ways.length, 4, part)
    for (const [stop, way] of ways.entries()) assert.equal(way.head, head(way), `${part} at ${stop}`)
  }
  for (const { id, score, stop, wait, work, steps } of plates) {
    const effort = -40 * Math.log2(score / 100)
    assert.ok(effort <= [15.5, 35.5, 58, Infinity][stop], `${id}: ${effort}`)
    assert.ok(wait <= [20, 35, Infinity, Infinity][stop], id)
    if (stop < 1) assert.ok(work <= 15 && !steps!.some(([action]) => ['hob', 'oven', 'grill'].includes(actions[action].needs ?? '')), id)
  }
})

test('with other tools at home everything is still cooked', () => {
  const homes: Appliance[][] = [...APPLIANCES.map((gone) => APPLIANCES.filter((each) => each !== gone)), ['air_fryer', 'microwave'], ['oven', 'microwave'], ['hob'], ['microwave', 'kettle']]
  let whole = 0
  for (const appliances of homes) for (const dish of plates.filter(({ kitchen }) => ['thai', 'indian'].includes(kitchen))) {
    const made = inKitchen(dish, { appliances }, book)
    if (made.missing) continue
    whole++
    const now = new Set(made.steps!.flatMap(([action, list, minutes]) => actions[action].cooks && minutes ? list : [])), before = cookedIn(dish.steps!)
    assert.deepEqual([...before].filter((food) => ['raw', 'dry'].includes(foods[food].state) && !['taste', 'fat'].includes(foods[food].kind) && !now.has(food)), [], `${dish.id} with ${appliances}`)
    assert.ok(Math.max(...minutesOf(made.steps!)) <= made.wait, `${dish.id} with ${appliances}`)
    for (const [action] of made.steps!) assert.ok(!actions[action].needs || appliances.includes(actions[action].needs!) || (actions[action].needs === 'grill' && appliances.includes('hob')), `${dish.id}: ${action} with ${appliances}`)
  }
  assert.ok(whole > 4000, `${whole}`)
})

test('an id nobody can read is no dish, and an older cookbook leaves the meal alone', () => {
  for (const id of ['simple:chicken:rice:salad:thai:4', 'simple:chicken:rice:salad:thai:01', 'simple:chicken:rice:salad:thai:', 'simple:chicken:rice:salad:thai:1:1', 'simple:chicken:rice:salad:atlantis:1',
    'simple:chicken:rice:salad:constructor:1', 'simple:toString:rice:salad:thai:1', 'simple:rice:chicken:salad:thai:1', 'simple', 'TH08', 'own:simple']) assert.equal(simpleDish(id, book), undefined, id)
  assert.equal(simpleChoice('own:1:2:3:4:1'), undefined)
  const planned = { dish: simpleId(thai), foods: [['rice_pouch', 180]], way: 'tailored', mine: true } as PlannedDish, plan: MealPlan = { ...newPlan(goal), days: { [today]: { dinner: planned } } }
  assert.equal(isUnknown(planned, plan, book), false)
  assert.equal(isUnknown(planned, plan, { ...book, simple: undefined }), true)
  assert.deepEqual(tended(plan, today, facts(), { ...book, simple: undefined }).plan.days[today].dinner, planned)
})

test('a photo shows what is on the plate, and 183 of them are enough', () => {
  const photos = new Set(plates.map(({ photo }) => photo))
  assert.equal(photos.size, 4 * 4 * 4 + 88 + 31)
  for (const photo of photos) assert.ok(existsSync(new URL(`../public/meal-photos/${photo}.avif`, import.meta.url)), photo)
  for (const { id, photo, foods: own } of plates) {
    const { protein, side, green, kitchen, stop } = simpleChoice(id)!, looks = [[simple.proteins, protein], [simple.sides, side], [simple.greens, green]].map(([ways, name]) => (ways as typeof simple.sides)[name as string][stop].look ?? name)
    if (photo === `simple-${kitchen}`) assert.deepEqual([[protein, side, green], simple.kitchens[kitchen].foods.filter(([food]) => !own.some(([each]) => each === food))], [['chicken', 'rice', 'salad'], []], id)
    else assert.equal(photo, ['simple', ...looks].join('-'), id)
  }
})

test('every name reads well in every language of the two apps', () => {
  assert.deepEqual(Object.keys(simple.words).sort(), ['de', 'de-CH', 'en', 'es', 'it', 'ja', 'pt', 'ro', 'th'])
  for (const [language, words] of Object.entries(simple.words)) {
    assert.deepEqual(Object.keys(words.styles).sort(), [...KITCHENS].sort(), language)
    assert.equal(new Set(Object.values(words.styles)).size, KITCHENS.length, `${language}: two kitchens share a seasoning`)
    for (const { id } of plates) {
      const name = simpleName(id, { simple: words })
      assert.ok(name && !/[{}—–]|undefined/.test(name) && name.length <= 95, `${language}: ${name}`)
      if (language === 'de-CH') assert.ok(!name.includes('ß'), name)
    }
  }
  assert.equal(simpleName(simpleId(thai), { simple: simple.words.en }), 'Chicken, rice and salad, seasoned the Thai way')
  assert.equal(simpleName('simple:steak:potato:roast:plain:0', { simple: simple.words['de-CH'] }), 'Roastbeef, Kartoffeln und geröstete Peperoni, mit Salz, Pfeffer und Zitrone')
  assert.equal(simpleName('TH08', { simple: simple.words.en }), undefined)
})

test('a seasoning with something the person leaves out becomes salt, pepper and lemon, and the app can say why', () => {
  const ask = (over: object, choice: Partial<SimpleChoice> = {}, given = facts()) => simplePlate(newPlan(goal, { kitchens: ['thai'], ...over }), today, 'dinner', { ...thai, ...choice }, given, book)
  assert.deepEqual([ask({})?.planned.dish, ask({})?.without, ask({})?.planned.mine], [simpleId(thai), undefined, true])
  const noFish = ask({ leaveOut: ['fish'] })!
  assert.deepEqual([noFish.planned.dish, noFish.without], ['simple:chicken:rice:salad:plain:1', ['fish_sauce']])
  assert.deepEqual(ask({}, {}, facts({ hidden: ['coriander'] }))?.without, ['coriander'])
  assert.equal(ask({ diet: 'vegan' }), null, 'no seasoning makes chicken vegan')
  assert.deepEqual(ask({ diet: 'vegan' }, { protein: 'tofu', kitchen: 'indian' })?.without, ['yog'])
  assert.equal(ask({ diet: 'vegan' }, { protein: 'tofu', kitchen: 'japanese' })?.without, undefined)
  const plain = ask({ leaveOut: ['gluten'] }, { stop: 0 })!
  assert.deepEqual([plain.planned.instead, plain.planned.why?.[0]?.kind, plain.without], [{ rot_breast: 'chicken_breast_cooked' }, 'plain_chicken', undefined], 'bought chicken has a marinade')
  assert.deepEqual(ask({ appliances: ['microwave', 'kettle'] })?.missing, ['hob'])
})

test('only what the person can have is offered, and what they eat most comes first', () => {
  const parts = (over: object, choice: Partial<SimpleChoice> = {}, given = facts()) => simpleParts(newPlan(goal, over), { kitchen: 'thai', stop: 1, ...choice }, given, book)
  assert.deepEqual(parts({}), { proteins: ['chicken', 'salmon', 'steak', 'tofu'], sides: ['rice', 'potato', 'sweet', 'couscous'], greens: ['salad', 'peas', 'broccoli', 'roast'] })
  assert.deepEqual(parts({ diet: 'vegetarian', leaveOut: ['gluten'] }), { proteins: ['tofu'], sides: ['rice', 'potato', 'sweet'], greens: ['salad', 'peas', 'broccoli', 'roast'] })
  assert.deepEqual(parts({ kitchens: ['pure'] }, { kitchen: 'pure', stop: 0 }), { proteins: ['salmon'], sides: ['rice', 'potato', 'sweet', 'couscous'], greens: ['salad', 'peas', 'broccoli'] })
  const meal = (...on: string[]) => ({ day: addDays(today, -1), meal: 'dinner' as const, kcal: 600, protein: 40, carbs: 60, fat: 15, foods: on.map((food): [string, number] => [food, 150]) })
  const eaten = [meal('salmon_cooked', 'potato_raw', 'olive_oil'), meal('salmon_raw', 'broccoli', 'potato_raw'), meal('rot_breast', 'rice_cooked', 'olive_oil', 'lemon_juice')]
  assert.deepEqual(parts({}, {}, facts({ eaten })), { proteins: ['salmon', 'chicken', 'steak', 'tofu'], sides: ['potato', 'rice', 'sweet', 'couscous'], greens: ['broccoli', 'salad', 'peas', 'roast'] })
})

test('everything offered can be had, for people of every kind, and fits their goal like a dish of the book', () => {
  const people = [{}, { diet: 'vegan' }, { diet: 'pescatarian', leaveOut: ['milk'] }, { leaveOut: ['soy', 'mustard', 'gluten'] }, { diet: 'no_pork', leaveOut: ['fish', 'sesame'] }] as const
  for (const answers of people) for (const stop of STOPS) {
    const kitchens = ['korean', 'german'], plan = newPlan(goal, { ...answers, kitchens }), table = setTable(plan, facts(), book), hits = [0, 0, 0], others = [0, 0, 0]
    const serve = (dish: CookbookDish) => table.serve(dish, { kcal: 640, protein: 47, carbs: 73, fat: 18 }).hit, misses = ([on, near, off]: number[]) => off / (on + near + off)
    for (const dish of table.offered) if (dish.stop === stop && ['lunch', 'dinner'].includes(dish.meal)) others[serve(dish)]++
    for (const kitchen of [...kitchens, 'plain']) {
      const { proteins, sides, greens } = simpleParts(plan, { kitchen, stop }, facts(), book)
      assert.ok(proteins.length && sides.length && greens.length, JSON.stringify([answers, stop, kitchen]))
      for (const protein of proteins) for (const side of sides) for (const green of greens) {
        const dish = table.dish(simpleId({ protein, side, green, kitchen, stop }))!, plain = table.dish(simpleId({ protein, side, green, kitchen: 'plain', stop }))!, fits = (each: CookbookDish) => mayEat(each, plan.answers, table.hidden, book)
        assert.ok(fits(plain), plain.id)
        if (fits(dish)) hits[serve(dish)]++
      }
    }
    // Salmon and tofu by themselves hardly bring 47 g of protein in 640 kcal. The plate says so with its `hit`, like any dish.
    const most = simpleParts(plan, { kitchen: 'plain', stop }, facts(), book).proteins.includes('chicken') ? misses(others) + 0.05 : 0.5
    assert.ok(misses(hits) <= most, `${JSON.stringify(answers)} at ${stop}: ${hits}, the book ${others}`)
  }
})

test('tonight simpler is the same plate, and the plan around it stands', () => {
  const plan = newPlan(goal, { kitchens: ['thai'], stop: 2 }), { planned } = simplePlate(plan, today, 'dinner', { ...thai, stop: 2 }, facts(), book)!
  const week = tended({ ...plan, days: { [today]: { dinner: planned } } }, today, facts(), book).plan, simpler = (stop: Stop, over = {}) => tonight({ ...week, answers: { ...week.answers, ...over } }, today, 'dinner', stop, facts(), book)
  assert.deepEqual(week.days[today].dinner, planned)
  assert.deepEqual([simpler(0)?.planned.dish, simpler(0)?.planned.why], ['simple:chicken:rice:salad:thai:0', [{ kind: 'tonight_only' }]])
  assert.notEqual(simpler(2)?.planned.dish, planned.dish)
  assert.ok(!simpler(1, { appliances: ['microwave'] })?.planned.dish.startsWith('simple:'), 'without a stove another dish has to do')
  // A cookbook this small has fewer dishes than the week has simple plates.
  const small = { ...book, dishes: book.dishes.filter(({ id }) => ['TH08', 'IT20'].includes(id)) }
  const days = Object.fromEntries(KITCHENS.slice(0, 7).map((kitchen, at) => [addDays(today, at), { dinner: { ...planned, dish: simpleId({ ...thai, kitchen }) } }]))
  assert.equal(Object.keys(tended({ ...plan, days }, today, facts({ meals: mealsOf('lunch', 'dinner') }), small).plan.days).length >= 7, true)
})

test('in a box goes what was cooked, and the salad and the sauce wait', () => {
  const at = (id: string) => simpleDish(id, book)!, box = (id: string) => keeps(at(id), book)
  assert.deepEqual(box(simpleId(thai)).fresh.sort(), ['chile', 'coriander', 'cucumber', 'fish_sauce', 'garlic', 'lemon_juice', 'lettuce', 'lime_juice', 'tomato'])
  assert.deepEqual([box('simple:chicken:rice:peas:indian:2')], [{ days: 1, freezes: true, fresh: ['yog', 'coriander', 'onion'], by: { food: 'rice_dry', why: 'bacillus' } }])
  assert.deepEqual(box('simple:salmon:potato:broccoli:plain:1'), { days: 2, freezes: false, fresh: ['lemon_juice'], by: { why: 'mushy' } })
  assert.deepEqual([mostBoxes(box('simple:chicken:rice:peas:indian:2'), 'lunch'), mostBoxes(box('simple:salmon:potato:broccoli:plain:1'), 'lunch')], [7, 2])
  assert.deepEqual([0, 1, 2, 3].map((stop) => suitsBoxes(at(simpleId({ ...thai, stop: stop as Stop })), book)), [false, true, true, true])
  assert.equal(suitsBoxes(at(simpleId(thai)), { ...book, keeping: undefined }), false)
  // Nothing that is only stirred together or laid on top is ever heated again or frozen.
  for (const dish of plates.filter(({ stop }) => stop)) {
    const { fresh } = keeps(dish, book), hot = cookedIn(dish.steps!)
    assert.deepEqual(dish.steps!.filter(([action]) => ['dress', 'top'].includes(action)).flatMap(([, list]) => list).filter((food) => !fresh.includes(food) && !hot.has(food) && food !== 'olive_oil'
      && !dish.steps!.some(([action, list]) => (CUTS.includes(action) ? false : action === 'marinate' || action === 'fry_golden') && list.includes(food))), [], dish.id)
  }
})
