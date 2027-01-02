import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { amount, describe, facts as factsLine, stepLine, verdictLine } from '../src/components/plan/say.ts'
import type { FoodRecord } from '../src/lib/food.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { changedDish } from '../src/lib/cookbook/plate.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import type { Cookbook, CookbookDish, CookbookWords, PlanAnswers, PlanMeal, PlannedDish, Stop } from '../src/lib/cookbook/types.ts'
import { allFor, dishAt, fitAgain, foodRow, forTonight, guestFacts, leaveOut, leftRaw, mayHold, mealItems, otherFood, serve, servePlanned, setByHand, standIns, takeInstead } from '../src/lib/cookbook/serving.ts'
import { reasonLine } from '../src/lib/cookbook/reasons.ts'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
const words: CookbookWords = read('names/en'), guide = JSON.parse(readFileSync(new URL('../shared/guide/en.json', import.meta.url), 'utf8'))
const DAY = '2026-12-30', APPLIANCES = ['kettle', 'microwave', 'hob', 'oven', 'blender']

const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 180, age: 32, level: 'moderate', goal: 'stay' })
const facts: PlanFacts = { goal, lowest, meals: mealsOf('breakfast', 'lunch', 'dinner', 'snack') }
const tableOf = (answers: Partial<PlanAnswers> = {}) => setTable(newPlan(goal, { appliances: APPLIANCES, kitchens: ['mediterranean'], ...answers }), facts, book)
const table = tableOf(), dinner = (stop: Stop = 0) => dishAt(table, DAY, 'dinner', stop)!.dish, near = (is: number, aim: number, by: number) => Math.abs(is - aim) <= by

test('a pinch is shown in tenths, so no food of a dish has 0 g', () => {
  for (const { id, foods } of book.dishes) for (const [key, grams] of foods) assert.notEqual(amount(grams, 'en'), '0', `${id} ${key}`)
  assert.deepEqual([0.1, 0.25, 0.4, 0.5, 2.5, 9.6, 12.4].map((grams) => amount(grams, 'en')), ['0.1', '0.3', '0.4', '0.5', '2.5', '9.5', '12'])
})

test('every kitchen shows its own photographed dinner at every stop', () => {
  for (const { id } of book.kitchens) for (const stop of [0, 1, 2, 3] as const) {
    const shown = dishAt(tableOf({ kitchens: [id] }), DAY, 'dinner', stop)
    assert.equal(shown?.dish.photo, `${id}-${stop}`)
    assert.equal(shown?.from, undefined)
  }
})

test('the second photographed dinner of a place is only for whoever cannot eat the first', () => {
  const first = dinner(), second = { ...first, id: '!', photo: `${first.photo}v`, contains: [] } // sorts first and fits as well
  const shown = (dishes: typeof book.dishes) => dishAt(setTable(newPlan(goal, { appliances: APPLIANCES, kitchens: ['mediterranean'] }), facts, { ...book, dishes }), DAY, 'dinner', 0)!.dish.id
  assert.equal(shown([second, ...book.dishes]), first.id)
  assert.equal(shown([second, ...book.dishes.filter(({ id }) => id !== first.id)]), '!')
})

test('a dish with a photo of its own comes before one without, but never before the two dinners of the place', () => {
  const shown = (dishes: CookbookDish[], meal: PlanMeal) => dishAt(setTable(newPlan(goal, { appliances: APPLIANCES, kitchens: ['mediterranean'] }), facts, { ...book, dishes }), DAY, meal, 0)!.dish.id
  const main = dinner(), second = { ...main, id: '#', photo: `${main.photo}v` }, other = { ...main, id: '!', photo: '!' } // fits as well, and sorts first
  const bare = book.dishes.map(({ photo: _, ...dish }): CookbookDish => dish), rest = bare.filter(({ id }) => id !== main.id)
  assert.equal(shown([other, second, main, ...rest], 'dinner'), main.id)
  assert.equal(shown([other, second, ...rest], 'dinner'), '#')
  assert.equal(shown([other, ...rest], 'dinner'), '!')
  const usual = shown(bare, 'breakfast'), late = allFor(table, 'breakfast').findLast(({ id, stop }) => stop === 0 && id !== usual)!
  assert.equal(shown(bare.map((dish) => dish.id === late.id ? { ...dish, photo: late.id.toLowerCase() } : dish), 'breakfast'), late.id)
})

test('a diet the photos do not suit gets a dish of the same kitchen, from the nearest stop when this one has none', () => {
  for (const { id } of book.kitchens) for (const stop of [0, 1, 2, 3] as const) {
    const table = tableOf({ kitchens: [id], diet: 'vegan' }), shown = dishAt(table, DAY, 'dinner', stop)!
    assert.equal(shown.dish.diet, 'vegan')
    assert.ok(!shown.from && table.isOf(shown.dish, id), `${id} ${stop}: ${shown.dish.id}`)
    const away = allFor(table, 'dinner').map((each) => Math.abs(each.stop - stop))
    assert.equal(Math.abs(shown.dish.stop - stop), Math.min(...away), `${id} ${stop} has a nearer one`)
  }
})

test('a kitchen that has nothing at all for someone asks another one, and says so', () => {
  const japanese = tableOf({ kitchens: ['japanese'], leaveOut: ['soy'] }), shown = dishAt(japanese, DAY, 'dinner', 2)!
  assert.equal(allFor(japanese, 'dinner').length, 0)
  assert.equal(shown.from, shown.dish.kitchen)
  assert.ok(dishAt(tableOf({ kitchens: ['japanese', 'thai'], leaveOut: ['soy'] }), DAY, 'dinner', 2)!.dish.kitchen === 'thai', 'the second chosen kitchen comes first')
})

test('a lunch or dinner that stands for hours comes after those that can still be cooked today', () => {
  const isLong = ({ wait }: CookbookDish) => wait >= 300
  for (const { id } of book.kitchens) {
    const table = tableOf({ kitchens: [id] })
    for (const meal of ['lunch', 'dinner'] as const) for (const stop of [0, 1, 2, 3] as const) {
      const here = allFor(table, meal).filter((dish) => dish.stop === stop), first = here.findIndex(isLong)
      assert.ok(first < 0 || here.slice(first).every(isLong), `${id} ${stop} ${meal}`)
      assert.ok(here.every(isLong) || !isLong(dishAt(table, DAY, meal, stop)!.dish), `${id} ${stop} ${meal} on the slider`)
    }
  }
  assert.ok(book.dishes.some((dish) => isLong(dish) && dish.meal === 'lunch'))
})

test('the library has every dish of the chosen kitchens for a meal once, the simplest first', () => {
  const dinners = allFor(table, 'dinner'), ids = dinners.map(({ id }) => id)
  assert.equal(new Set(ids).size, ids.length)
  assert.deepEqual([...ids].sort(), book.dishes.filter(({ kitchen, meal }) => kitchen === 'mediterranean' && (meal === 'dinner' || meal === 'lunch')).map(({ id }) => id).sort())
  assert.deepEqual(dinners.map(({ stop }) => stop), dinners.map(({ stop }) => stop).sort())
  const lunches = allFor(table, 'lunch')
  assert.deepEqual(lunches.map(({ id }) => id).sort(), [...ids].sort(), 'lunch and dinner share their dishes')
  for (const [meal, all] of [['dinner', dinners], ['lunch', lunches]] as const) assert.equal(all[0].meal, meal)
  assert.ok(allFor(table, 'breakfast').every(({ meal }) => meal === 'breakfast') && allFor(table, 'snack').every(({ meal }) => meal === 'snack'))
  assert.equal(allFor(tableOf({ kitchens: ['mediterranean', 'thai'] }), 'dinner').length, ids.length + allFor(tableOf({ kitchens: ['thai'] }), 'dinner').length)
})

test('a gram moved by hand moves nothing else until the rest is fitted, and then it stays', () => {
  const start = serve(table, dinner(), DAY, 'dinner'), [key] = start.planned.foods[0]
  let now = start
  for (let i = 0; i < 5; i++) now = setByHand(now, key, 1)!
  const grams = now.planned.foods[0][1]
  assert.ok(grams > start.planned.foods[0][1])
  assert.deepEqual(now.planned.foods.slice(1), start.planned.foods.slice(1))
  assert.deepEqual(now.planned.hand, [key])
  assert.ok(now.totals.kcal > start.totals.kcal)
  const fitted = fitAgain(now, table)
  assert.equal(fitted.planned.foods.find(([each]) => each === key)![1], grams)
  assert.ok(Math.abs(fitted.totals.kcal - start.goal.kcal) < Math.abs(now.totals.kcal - start.goal.kcal))
})

test('a food can not be stepped below its first step or above its limit', () => {
  let now = serve(table, dinner(), DAY, 'dinner'), steps = 0
  const [key] = now.planned.foods[0]
  for (let next = setByHand(now, key, -1); next; next = setByHand(now, key, -1)) { now = next; assert.ok(++steps < 500) }
  assert.ok(now.planned.foods[0][1] > 0)
  for (let next = setByHand(now, key, 1); next; next = setByHand(now, key, 1)) { now = next; assert.ok(++steps < 500) }
  assert.ok(now.planned.foods[0][1] <= book.foods[key].max)
})

test('a food someone does not have is left out or replaced, and the dish is weighed again', () => {
  const dish = book.dishes.find((each) => each.photo === 'mediterranean-0')!, start = serve(table, dish, DAY, 'dinner')
  const fish = dish.foods.map(([key]) => key).find((key) => book.foods[key].tags.includes('fish'))!
  const without = leaveOut(start, fish, table)
  assert.ok(!without.planned.foods.some(([key]) => key === fish))
  assert.ok(without.planned.hand!.includes(fish), 'fitting again must not bring it back')
  assert.ok(!fitAgain(without, table).planned.foods.some(([key]) => key === fish))

  const others = standIns(start, fish, table)
  assert.equal(others.length, 5)
  assert.ok(others.every((key) => book.foods[key].kind === 'protein' && !start.planned.foods.some(([on]) => on === key)))
  const instead = takeInstead(start, fish, others[0], table)
  assert.ok(instead.planned.foods.some(([key]) => key === others[0]) && !instead.planned.foods.some(([key]) => key === fish))
  assert.ok(near(instead.totals.protein, start.totals.protein, start.goal.protein * .2))
  assert.equal(instead.planned.instead![fish], others[0], 'the steps name the new food')
  for (const later of [fitAgain(instead, table), fitAgain(instead, table, 'original'), leaveOut(instead, dish.foods.find(([key]) => key !== fish)![0], table)]) {
    assert.ok(later.planned.foods.some(([key]) => key === others[0]) && !later.planned.foods.some(([key]) => key === fish), 'the old food never returns')
  }
  assert.deepEqual(forTonight(instead).instead, { [fish]: others[0] })
  assert.deepEqual(standIns(serve(tableOf({ diet: 'vegan' }), dinner(), DAY, 'dinner'), fish, tableOf({ diet: 'vegan' })).filter((key) => book.foods[key].animal), [])
})

test('nobody is offered a food the dish would leave raw', () => {
  const on = (id: string) => serve(table, book.dishes.find((dish) => dish.id === id)!, DAY, 'dinner')
  const offers = (id: string, key: string) => { const all = standIns(on(id), key, table); assert.equal(all.length, 5, id); return all }
  const isDry = (key: string) => book.foods[key].state === 'dry' && !book.foods[key].tags.includes('flour'), beans = ['white_beans_dry', 'kidney_dry', 'pinto_dry', 'borlotti_dry', 'black_beans_dry', 'chickpea_dry', 'blackeye_dry', 'brown_beans_dry']
  assert.deepEqual(offers('GB172', 'red_lentils_dry').filter((key) => beans.includes(key)), [], 'a soup of 25 minutes soaks no beans')
  assert.deepEqual(offers('AR153', 'soy_mince_dry').filter(isDry), [], 'ten minutes in hot water cook no lentils')
  assert.deepEqual(offers('FR172', 'egg').filter((key) => book.foods[key].state === 'raw'), [], 'the egg is whisked in raw, so no mince')
  const soup = on('IT142'), other = offers('IT142', 'white_beans_dry').find((key) => beans.includes(key))!
  assert.ok(other, 'a dish that soaks its beans may have other dry ones')
  assert.ok(standIns(takeInstead(soup, 'white_beans_dry', other, table), other, table).some((key) => beans.includes(key)), 'also when a food was replaced before')
})

test('the page says what its steps leave raw', () => {
  const on = (id: string, ...swaps: [string, string | FoodRecord][]) => leftRaw(swaps.reduce((now, [old, other]) =>
    takeInstead(now, old, typeof other === 'string' ? other : otherFood(other)!, table), serve(table, table.dish(id)!, DAY, 'dinner')), table)
  const scanned = { ...foodRow('x', book.foods.rot_breast, 'From the shelf'), id: 'scanned' } as FoodRecord
  assert.deepEqual(on('US101'), [], 'as it is written nothing stays raw')
  assert.deepEqual(on('US101', ['rot_breast', 'chicken_breast_raw']), ['chicken_breast_raw'], 'two minutes in the microwave cook no raw chicken')
  assert.deepEqual(on('US111', ['rot_breast', 'chicken_breast_raw'], ['rot_thigh', 'chicken_breast_raw']), ['chicken_breast_raw'], 'named once')
  assert.deepEqual(on('PH118', ['chicken_breast_raw', 'shrimp_raw']), [], 'a pan that fries raw chicken fries raw prawns')
  assert.deepEqual(on('PH118', ['chicken_breast_raw', 'chicken_leg_skin_raw']), ['chicken_leg_skin_raw'], 'but not a whole leg, which no dish of the book uses')
  assert.deepEqual([on('ME06', ['sardine_oil', 'tuna_raw']), on('JP102', ['salmon_raw', 'tuna_raw'])], [['tuna_raw'], []], 'raw tuna belongs only into a dish that is eaten raw')
  assert.deepEqual([on('US101', ['rot_breast', scanned]), on('PH118', ['chicken_breast_raw', scanned])], [['scanned'], []], 'nobody knows whether a pack from a scan is cooked')
  assert.deepEqual(on('US101', ['cabbage', 'cauliflower'], ['carrot', 'mushroom']), [], 'vegetables may stay raw')
})

test('nobody is offered a food the plan would take out again', () => {
  const holds = (answers: Partial<PlanAnswers>, key: string) => mayHold(key, tableOf(answers))
  assert.deepEqual(['turkey_breast_raw', 'chickpeas_tin', 'milk'].map((key) => [holds({}, key), holds({ diet: 'vegan' }, key), holds({ leaveOut: ['milk'] }, key)]),
    [[true, false, true], [true, true, true], [true, false, false]])
  assert.equal(mayHold('milk', table, new Set(['milk'])), false)
})

test('a scanned food takes the place of another one and is logged with its own row', () => {
  const start = serve(table, dinner(), DAY, 'dinner'), [key] = start.planned.foods[0]
  const scanned = { ...foodRow('x', book.foods[key], 'From the shelf'), id: 'SCANNED', kcal_100: 350, protein_100: 12, carbs_100: 70, fat_100: 2 } as FoodRecord
  const other = otherFood(scanned)!, now = takeInstead(start, key, other, table)
  assert.equal(other.key, 'scanned')
  assert.ok(now.planned.foods.some(([each]) => each === other.key))
  assert.equal(otherFood({ ...scanned, fat_100: null }), null)
  assert.equal(otherFood({ ...scanned, nutrition_basis: 'per_100ml' }), null)
  const items = mealItems(now.planned.foods, (each) => each === other.key ? scanned : foodRow(each, book.foods[each], words.foods[each]))
  assert.equal(items.length, now.planned.foods.length)
  assert.ok(items.some((item) => item.food.id === 'SCANNED'))
  const sum = items.reduce((all, { food, quantity }) => all + food.kcal_100! * quantity / 100, 0)
  assert.ok(near(sum, now.totals.kcal, 1), 'what is logged is what the screen says')
})

test('someone who leaves out milk hears why the chicken is a plain one, also when two eat from the pot', () => {
  const noMilk = tableOf({ leaveOut: ['milk'] }), dish = noMilk.dish('RO103')!, guest = guestFacts({ id: 'g', name: '', sex: 'female', kg: 60, goal: 'maintain', level: 'light' }, facts)
  for (const now of [serve(noMilk, dish, DAY, 'dinner'), serve(noMilk, dish, DAY, 'dinner', guest)]) {
    assert.deepEqual(now.planned.why, [{ kind: 'plain_chicken', food: 'chicken_breast_cooked' }])
    assert.equal(now.planned.instead!.rotisserie_all, 'chicken_breast_cooked', 'the steps name what is on the plate')
  }
  const now = serve(noMilk, dish, DAY, 'dinner')
  assert.deepEqual(forTonight(now).why, [{ kind: 'tonight_only' }, ...now.planned.why!])
  assert.deepEqual(takeInstead(now, 'chicken_breast_cooked', 'tofu', noMilk).planned.why, undefined, 'and nothing when it is gone')
  assert.deepEqual(serve(table, table.dish('RO103')!, DAY, 'dinner').planned.why, undefined)
})

test('one pot for two: the shares add up to the pot, and each one gets their own goal', () => {
  const guest = guestFacts({ id: 'g', name: '', sex: 'female', kg: 60, goal: 'maintain', level: 'light' }, facts), now = serve(table, dinner(), DAY, 'dinner', guest)
  for (const [key, grams] of now.planned.foods) {
    const of = (part: typeof now.planned.foods) => part.find(([each]) => each === key)![1]
    assert.ok(near(of(now.pot!.mine) + of(now.pot!.theirs), grams, 1e-6))
  }
  assert.ok(near(now.totals.kcal, now.goal.kcal, now.goal.kcal * .12))
  assert.ok(now.pot!.mine[0][1] > now.pot!.theirs[0][1])
})

test('a dish for tonight comes back with exactly the grams it was given', () => {
  const [key] = serve(table, dinner(1), DAY, 'dinner').planned.foods[0], now = setByHand(serve(table, dinner(1), DAY, 'dinner'), key, 1)!, planned = forTonight(now)
  const back = servePlanned(table, now.dish, planned, DAY, 'dinner')
  assert.deepEqual([back.planned.foods, back.planned.sides, back.planned.hand, back.totals, back.hit], [now.planned.foods, now.planned.sides, now.planned.hand, now.totals, now.hit])
  assert.equal(planned.mine, true)
})

test('a hand on a planned dish loses nothing else that the plan knows of it', () => {
  const dish = dinner(), { foods } = serve(table, dish, DAY, 'dinner').planned, planned: PlannedDish = { dish: dish.id, foods, way: 'tailored', from: '2026-12-29', why: [{ kind: 'cook_twice', day: DAY }] }
  const now = setByHand(servePlanned(table, dish, planned, DAY, 'dinner'), foods[0][0], 1)!
  assert.deepEqual([now.planned.from, now.planned.why, now.planned.mine], [planned.from, planned.why, undefined])
  assert.deepEqual([forTonight(now).from, forTonight(now, false).why, forTonight(now).mine], [undefined, undefined, true], 'taken for one meal it is cooked for that meal')
  assert.equal(setByHand(now, 'white_beans_dry', 1), null, 'nobody can move what is not there')
})

test('what was taken off a dish is off the pot for two as well', () => {
  const dish = dinner(), off = dish.foods[1][0], guest = guestFacts({ id: 'g', name: '', sex: 'female', kg: 60, goal: 'maintain', level: 'light' }, facts)
  const now = serve(table, changedDish(dish, { foods: dish.foods.filter(([key]) => key !== off), hand: [off] }, book), DAY, 'dinner', guest)
  assert.ok(!now.planned.foods.some(([key]) => key === off))
  assert.deepEqual(now.planned.hand, [off])
})

test('the sentences keep their numbers together and tell the truth about the goal', () => {
  const dish = dinner(), now = serve(table, dish, DAY, 'dinner'), en = PLATE_WORDS.en
  assert.match(factsLine(dish, now.totals, en), /^\d+\u00a0min\u00a0of\u00a0work, \d+\u00a0g\u00a0protein, \d+\u00a0kcal$/)
  assert.equal(describe(book.foods.egg, 2 * book.foods.egg.unitGrams!, words, en).split(',')[0], '2\u00a0eggs')
  assert.equal(verdictLine(now, 'self', false, en), en.right.self)
  const heavy = [1, 2, 3, 4, 5, 6, 7, 8].reduce((each) => setByHand(each, now.planned.foods[0][0], 1) ?? each, now)
  assert.equal(verdictLine(heavy, 'self', false, en), en.tooMuch)
  assert.match(stepLine(['boil', ['egg'], 8], () => 'Eggs', words, en), /^Eggs: .+, 8 min$/)
  assert.match(stepLine(['add_water', ['grits_dry'], 240], () => 'Grits, dry', words, en), /, 240\u00a0ml$/, 'water is an amount, not minutes')
})

test('a reason is a whole sentence with a page of the guide behind it', () => {
  const other = reasonLine({ kind: 'second_kitchen', kitchen: 'thai' }, guide, words, 'en')!
  assert.ok(guide.topics[other.topic])
  assert.match(other.text, /Thai/)
  const left = reasonLine({ kind: 'leftover', food: 'chickpeas_tin', grams: 200, day: DAY }, guide, words, 'en')!
  assert.match(left.text, /200 g/)
  assert.doesNotMatch(left.text + other.text, /[{}]|undefined/)
  assert.equal(reasonLine({ kind: 'from_a_newer_app' } as never, guide, words, 'en'), null)
})

test('the plate speaks every language, plainly', () => {
  const say = (value: unknown): string[] => typeof value === 'string' ? [value] : typeof value === 'function' ? [] : Object.values(value as object).flatMap(say)
  for (const [language, table] of Object.entries(PLATE_WORDS)) {
    const all = say(table)
    assert.deepEqual(all.filter((text) => /[\u2013\u2014]|undefined|\{/.test(text)), [], language)
    if (language === 'th') assert.ok(all.filter((text) => /[ก-๙]/.test(text)).length > all.filter(Boolean).length * .95)
  }
  const { en, ro, th } = PLATE_WORDS, same = say(en).filter((text, index) => text.length > 9 && text === say(ro)[index])
  assert.deepEqual(same, [])
  assert.equal(say(en).length, say(th).length)
  assert.equal(ro.work('5 min', 2), '5 min pentru 2 porții')
})
