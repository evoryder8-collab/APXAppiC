import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { cookPage, learnMore, tapsOf, type CookCard, type CookPage } from '../src/lib/cookbook/cook.ts'
import { inKitchen } from '../src/lib/cookbook/tools.ts'
import type { CookbookDish, CookbookStep } from '../src/lib/cookbook/types.ts'
import { book, cooking, KITCHENS, write } from '../tools/cookbook/cook-cases.mjs'

const { foods } = book, kindOf = (action: string) => cooking.actions[action].kind
const isHeat = (action: string) => !['board', 'bowl', 'stand', 'plate'].includes(kindOf(action))
const isAnimal = (food: string) => foods[food].state === 'raw' && ['meat', 'fish', 'crustacean', 'mollusc'].some((tag) => foods[food].tags.includes(tag)) && !foods[food].tags.includes('egg')
/** Not safe while it is still pink inside: poultry, everything minced, pork. */
const isPink = (food: string) => isAnimal(food) && foods[food].tags.includes('meat')
  && (!foods[food].tags.includes('red') || /mince|sausage|chorizo|merguez/.test(food) || (foods[food].tags.includes('pork') && !foods[food].tags.includes('processed')))

const page = (dish: CookbookDish, learned = {}) => cookPage(dish, dish, book, cooking, learned)
const dish = (id: string) => book.dishes.find((each) => each.id === id)!
const parts = ({ cards }: CookPage) => cards.flatMap((card, at) => card.parts.map((part) => ({ ...part, card, at })))
const at = ({ cards }: CookPage, action: string, food?: string) => cards.findIndex((card) => card.parts.some((part) => part.action === action && (!food || part.foods.some(([each]) => each === food))))

const made = Object.entries(KITCHENS).flatMap(([kitchen, appliances]) => book.dishes.map((each) => {
  const own = inKitchen(each, { appliances }, book)
  return { name: `${each.id}, ${kitchen}`, dish: own, recipe: (own.steps ?? book.steps[each.id]) as CookbookStep[], page: page(own) }
}))

test('every food keeps the order of its recipe, in every kitchen', () => {
  for (const { name, recipe, page } of made) {
    const shown = parts(page)
    for (const food of new Set(recipe.flatMap(([, named]) => named))) {
      const inRecipe = recipe.filter(([action, named]) => action !== 'add_water' && named.includes(food)).map(([action]) => action)
      // The page also names what lies in a pot that only simmers on, and serves what the recipe leaves on the board.
      const onPage = shown.filter(({ action, foods }) => action !== 'add_water' && foods.some(([each]) => each === food) && recipe.some(([each, named]) => each === action && (action === 'side' ? named.includes(food) : foods.every(([own]) => named.includes(own))))).map(({ action }) => action)
      assert.deepEqual(onPage, inRecipe, `${name}: ${food}`)
    }
  }
})

test('every gram stands once, on the card where the food comes up first', () => {
  for (const { name, dish, page } of made) {
    const weighed = parts(page).flatMap(({ foods }) => foods.filter(([, grams]) => grams !== undefined)), seen = new Set<string>()
    assert.deepEqual([...weighed].sort(), [...dish.foods].sort(), name)
    for (const { action, foods } of parts(page)) for (const [food, grams] of action.endsWith('_on') ? [] : foods) {
      assert.equal(grams !== undefined, !seen.has(food), `${name}: ${food} in ${action}`)
      seen.add(food)
    }
  }
})

test('no clock is shorter than the recipe, and a stove that is slow makes it longer', () => {
  for (const { name, recipe, page } of made) {
    const longest = Math.max(0, ...recipe.map(([action, , minutes]) => action === 'add_water' || !isHeat(action) ? 0 : minutes ?? 0))
    assert.ok(Math.max(0, ...page.cards.map(({ start }) => start?.minutes ?? 0)) >= longest, name)
    for (const { card, minutes, action } of parts(page)) if (card.start && minutes && isHeat(action)) assert.ok(card.start.minutes >= minutes, name)
  }
  const fried = dish('TX145'), { start } = page(fried).cards.find(({ start }) => start?.look === 'no_pink')!
  const later = page(fried, learnMore({}, start!)).cards.find(({ start }) => start?.look === 'no_pink')!.start!
  assert.deepEqual([start!.minutes, later.minutes, later.calls.at(-1)!.after], [10, 12, 12])
  const often = page(fried, { [start!.key]: 500 }).cards.find(({ start }) => start?.look === 'no_pink')!.start!
  assert.equal(often.minutes, 15, 'at most half as long again')
})

test('poultry, minced meat and pork are looked at inside, never only timed', () => {
  for (const { name, dish, page } of made) {
    if (dish.raw || !dish.foods.some(([food]) => isPink(food))) continue
    const checks = page.cards.filter(({ start }) => start?.look === 'no_pink')
    assert.ok(checks.length, name)
    for (const { start } of checks) assert.equal(start!.calls.filter((call) => call.do === 'check' && call.after === start!.minutes).length, 1, name)
  }
})

test('nothing raw is left uncooked, and a swap that leaves something raw is named', () => {
  assert.deepEqual(made.filter(({ page }) => page.uncooked.length).map(({ name }) => name), [])
  const salad = book.dishes.find(({ foods: own, needs }) => !needs && own.some(([food]) => food === 'rot_breast'))!
  const swapped = { ...salad, instead: { rot_breast: 'chicken_breast_raw' }, foods: salad.foods.map(([food, grams]): [string, number] => [food === 'rot_breast' ? 'chicken_breast_raw' : food, grams]) }
  assert.deepEqual(page(swapped).uncooked, ['chicken_breast_raw'])
  // Raw chicken in the place of something cooked is looked at, or named. A pot that only gets warm does neither by itself.
  for (const each of book.dishes) for (const [old] of each.raw || each.foods.some(([food]) => food === 'chicken_breast_raw') ? [] : each.foods) {
    if (foods[old].kind !== 'protein') continue
    const own = { foods: each.foods.map(([food, grams]): [string, number] => [food === old ? 'chicken_breast_raw' : food, grams]), instead: { [old]: 'chicken_breast_raw' } }
    const { cards, uncooked } = cookPage(each, own, book, cooking)
    assert.ok(uncooked.includes('chicken_breast_raw') || cards.some(({ start }) => start?.look === 'no_pink'), `${each.id}: ${old}`)
  }
})

test('what is eaten as it is comes onto the board before raw meat and fish, and the hands are washed after them', () => {
  for (const { name, page } of made) {
    const shown = parts(page), today = shown.filter(({ card }) => !card.ahead)
    // Meat that came out of the pot is no longer raw.
    const isCooked = (food: string, by: number) => shown.slice(0, shown.indexOf(today[by])).some(({ action, foods }) => isHeat(action) && foods.some(([each]) => each === food))
    const first = today.findIndex(({ action, foods }, by) => kindOf(action) === 'board' && foods.some(([food]) => isAnimal(food) && !isCooked(food, by)))
    if (first < 0) continue
    const isHeated = (food: string, from: number) => today.slice(from).some(({ action, foods }) => isHeat(action) && foods.some(([each]) => each === food))
    for (const [each, { action, foods }] of today.entries()) {
      if (each <= first || kindOf(action) !== 'board') continue
      for (const [food, grams] of foods) if (grams !== undefined && !isAnimal(food)) assert.ok(isHeated(food, each) || today.slice(0, each).some(({ action }) => isHeat(action)), `${name}: ${food} after raw meat`)
    }
    assert.ok(page.cards.slice(today[first].at).some(({ wash }) => wash), `${name} says wash`)
  }
})

test('while something can burn nothing is cut, and the oven has one temperature at a time', () => {
  for (const { name, page } of made) {
    let on: number | undefined
    for (const { action, degrees, card } of parts(page)) {
      if (action === 'oven_on') on = degrees
      else if (degrees !== undefined && card.start?.place === 'oven') assert.equal(degrees, on, `${name}: ${action}`)
    }
  }
  // Pepper and onion wait in the bowl before the pan gets hot.
  const pan = page(dish('MX124'))
  assert.ok(Math.max(...parts(pan).filter(({ action }) => kindOf(action) === 'board').map(({ at }) => at)) < pan.cards.findIndex(({ start }) => start?.place === 'pan'))
})

test('the day before stands at the top', () => {
  for (const { name, page } of made) {
    const ahead = page.cards.map((card) => card.ahead === true)
    assert.deepEqual(ahead, [...ahead].sort((a, b) => Number(b) - Number(a)), name)
    for (const { action, card } of parts(page)) if (action.endsWith('_overnight')) assert.ok(card.ahead, name)
  }
})

test('the look belongs to the food: noodles with egg are no eggs, and a pie brushed with egg is no cake', () => {
  const looks = (id: string, action: string) => parts(page(dish(id))).filter((part) => part.action === action).map(({ card }) => card.start?.look)
  assert.deepEqual(looks('AR124', 'boil'), ['bite'], 'ravioli')
  assert.deepEqual(looks('GB199', 'bake'), ['golden'], 'beef in ale under pastry')
  assert.deepEqual(looks('IT129', 'bake'), ['golden'], 'gnocchi')
  assert.deepEqual(looks('CH151', 'bake'), ['clean'], 'cheese tart')
  assert.deepEqual(['BA142', 'FR152', 'GB195'].flatMap((id) => looks(id, 'bake')), ['flakes', 'flakes', 'flakes'], 'fish the last step does not name')
  assert.deepEqual(looks('TH119', 'steam'), ['firm'], 'prawns the last step does not name')
  const peeled = made.flatMap(({ name, page }) => parts(page).filter(({ card, foods }) => card.start?.look === 'peel' && !foods.some(([food]) => food.endsWith('egg'))).map(() => name))
  assert.deepEqual(peeled, [])
})

test('nothing stays on: what is hot comes off in the end, and not while it still goes on', () => {
  const byHand = ['pan', 'pot', 'grill', 'oven']
  for (const { name, page } of made) {
    const starts = page.cards.flatMap(({ start }) => start ?? []).filter(({ place }) => byHand.includes(place))
    for (const { calls, over } of starts) if (calls.some((call) => call.do === 'off' || call.do === 'out')) assert.ok(over, name)
    if (starts.length) assert.ok(starts.at(-1)!.over, name)
  }
  // Onion, mince and sauce share one pan.
  const over = parts(page(dish('US138'))).flatMap(({ action, card }) => card.start ? [[action, card.start.over === true]] : [])
  assert.deepEqual(over, [['soften', false], ['fry_through', false], ['add_simmer', true], ['microwave', false]])
})

test('every call opens a card that comes later, and calls stand in the order of the clock', () => {
  const isOrdered = ({ start }: CookCard) => (start?.calls ?? []).every((call, each, all) => !each || all[each - 1].after <= call.after)
  for (const { name, page } of made) page.cards.forEach((card, each) => {
    assert.ok(isOrdered(card), name)
    if (card.waits !== undefined) assert.ok(card.waits < each && page.cards[card.waits].start!.calls.length, name)
    for (const call of card.start?.calls ?? []) if (call.do === 'next') assert.ok(call.card! > each, name)
  })
})

test('few taps: two in the middle, seven at most for all but a few big dinners', () => {
  const taps = book.dishes.map((each) => tapsOf(page(each))).sort((a, b) => a - b)
  assert.equal(taps[Math.floor(taps.length / 2)], 2)
  assert.ok(taps.filter((each) => each > 7).length <= 13)
  assert.ok(taps.at(-1)! <= 9)
})

test('a pot for two weighs both plates and takes twice the water', () => {
  const soup = dish('ET116'), one = page(soup), two = cookPage(soup, { foods: soup.foods.map(([food, grams]) => [food, grams * 2]) }, book, cooking)
  assert.deepEqual(parts(two).map(({ water }) => water).filter(Boolean), parts(one).map(({ water }) => water && water * 2).filter(Boolean))
  assert.deepEqual(parts(two)[0].foods, parts(one)[0].foods.map(([food, grams]) => [food, grams! * 2]))
})

test('jerk chicken in the order of the page someone tried', () => {
  const jerk = page(book.dishes.find(({ id }) => id === 'PU072')!)
  const order = [at(jerk, 'blend'), at(jerk, 'marinate'), at(jerk, 'roast'), at(jerk, 'mix'), at(jerk, 'grill'), at(jerk, 'side')]
  assert.deepEqual(order, [...order].sort((a, b) => a - b))
  assert.deepEqual(jerk.cards[at(jerk, 'grill')].start!.calls.map((call) => call.do), ['turn', 'check'])
})

test('cook-cases.json is what the engine gives today', () => {
  assert.equal(readFileSync(new URL('../shared/cookbook/cook-cases.json', import.meta.url), 'utf8'), write(), 'Run: node tools/cookbook/cook-cases.mjs')
})
