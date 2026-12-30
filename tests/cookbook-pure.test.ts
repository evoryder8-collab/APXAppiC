import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import type { CookbookDish, CookbookFood, Mood } from '../src/lib/cookbook/types.ts'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const foods = read('foods') as Record<string, CookbookFood>
const kitchens = read('kitchens') as { id: string; sides: string[] }[]
const names = read('names/en') as { dishes: Record<string, string>; how: Record<string, string>; tips: Record<string, string[]> }
const dishes = (read('dishes') as CookbookDish[]).filter(({ kitchen }) => kitchen === 'pure')
const mains = dishes.filter(({ meal }) => meal === 'lunch' || meal === 'dinner')

const has = (dish: CookbookDish, fits: (key: string, food: CookbookFood) => boolean) => dish.foods.some(([key]) => fits(key, foods[key]))
const total = (dish: CookbookDish, value: 'kcal' | 'protein' | 'salt') => dish.foods.reduce((sum, [key, grams]) => sum + foods[key][value] * grams / 100, 0)
const ids = (list: CookbookDish[]) => list.map(({ id }) => id)

test('what is never pure stays off the list', () => {
  const never = /smok|liver|tuna|swordfish|shark|marlin|sausage|bacon|(^|_)ham(_|$)|feta|mozzarella|brie|camembert|gorgonzola|ricotta|roquefort|goat_cheese|halloumi|burrata|cottage|cream|margarine|nitrit|stock_cube|berbere|soba|somen|ramen/
  const listed = Object.entries(foods).filter(([, { pure }]) => pure)
  assert.ok(listed.length > 400)
  assert.deepEqual(listed.filter(([key, { state, tags }]) => never.test(key) || (/sprouts/.test(key) && !/brussels/.test(key) && state === 'raw')
    || tags.some((tag) => ['ultra', 'processed', 'alcohol'].includes(tag))).map(([key]) => key), [])
  assert.ok(!foods.chicken_breast_cooked.pure && foods.five_spice.pure)
})

test('a Pure dish and what lies next to it hold only pure foods', () => {
  assert.deepEqual(dishes.flatMap(({ id, foods: on }) => on.filter(([key]) => !foods[key].pure).map(([key]) => `${id} ${key}`)), [])
  assert.deepEqual(kitchens.find(({ id }) => id === 'pure')!.sides.filter((key) => !foods[key].pure), [])
})

test('a main fills you up, with vegetables, a herb or spice and little salt', () => {
  const green = (dish: CookbookDish) => dish.foods.reduce((sum, [key, grams]) =>
    sum + (foods[key].kind === 'pulse' || foods[key].tags.some((tag) => tag === 'veg' || tag === 'fruit') ? grams : 0), 0)
  const spice = (key: string, { kind, state }: CookbookFood) => kind === 'taste' && state !== 'ready'
    && !['garlic', 'lemon_juice', 'lime_juice', 'pepper_black', 'cocoa_natural'].includes(key)
  const within = (list: CookbookDish[], [least, most]: number[], protein: number, salt: number) => ids(list.filter((dish) =>
    total(dish, 'kcal') < least || total(dish, 'kcal') > most || total(dish, 'protein') < protein || total(dish, 'salt') > salt))
  assert.deepEqual(within(mains, [380, 720], 25, 1.8), [])
  assert.deepEqual(within(dishes.filter(({ meal }) => meal === 'breakfast'), [250, 620], 15, 1.5), [])
  assert.deepEqual(within(dishes.filter(({ meal }) => meal === 'snack'), [80, 350], 0, 1.5), [])
  assert.deepEqual(ids(mains.filter((dish) => green(dish) < 150)), [])
  assert.deepEqual(ids(mains.filter((dish) => !has(dish, spice))), [])
})

test('there is enough to choose from at every stop, in every mood and at every meal', () => {
  const count = (list: CookbookDish[], mood: Mood) => list.filter((dish) => dish.mood === mood).length
  for (const stop of [0, 1, 2, 3]) {
    const here = mains.filter((dish) => dish.stop === stop)
    assert.ok(here.length >= 24, `stop ${stop} has ${here.length} mains`)
    // Nothing at the lowest stop needs a pan, so nothing there comes from a grill.
    for (const mood of ['soup', 'fresh', 'grill', 'hearty'] as const) assert.ok(count(here, mood) >= (stop === 0 && mood === 'grill' ? 0 : 5), `stop ${stop} ${mood}`)
  }
  for (const meal of ['breakfast', 'snack']) {
    const here = dishes.filter((dish) => dish.meal === meal)
    assert.ok(here.length >= 30 && count(here, 'sweet') >= 5 && count(here, 'savoury') >= 5, meal)
  }
  const vegan = mains.filter(({ diet }) => diet === 'vegan')
  assert.ok(mains.filter((dish) => !has(dish, (_, { tags }) => tags.includes('meat'))).length * 2 >= mains.length, 'half of the mains hold no meat')
  assert.ok(vegan.length >= 40 && vegan.some((dish) => total(dish, 'protein') >= 30))
})

test('no word promises health or calls other food dirty', () => {
  const tips = names.tips.pure
  assert.equal(tips.length, 12)
  assert.deepEqual([...tips.filter((tip) => tip.length > 90), ...dishes.map(({ id }) => names.dishes[id]).filter((name) => name.length > 70)], [])
  const words = [...tips, ...dishes.flatMap(({ id, note }) => [names.dishes[id], names.how[id] ?? '', note ?? ''])]
  assert.deepEqual(words.filter((text) => /[\u2013\u2014]|\b(heal(s|ing|th|thy|thier)?|cures?|protects?|prevents?|detox\w*|boosts?|superfood\w*|clean)\b/i.test(text)), [])
})
