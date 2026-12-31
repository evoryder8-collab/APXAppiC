import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import test from 'node:test'
import { cookPage, type CookPage } from '../src/lib/cookbook/cook.ts'
import { cookPhotos } from '../src/lib/cookbook/cookPhotos.ts'
import { inKitchen } from '../src/lib/cookbook/tools.ts'
import type { CookbookDish } from '../src/lib/cookbook/types.ts'
import { book, cooking, KITCHENS, photos as table } from '../tools/cookbook/cook-cases.mjs'

const pageOf = (dish: CookbookDish) => cookPage(dish, dish, book, cooking)
const photosOf = (dish: CookbookDish, page = pageOf(dish)) => cookPhotos(page, dish, book, table)
const made = [...Object.values(KITCHENS), ['kettle', 'microwave', 'rice_cooker']].flatMap((appliances) => book.dishes.map((each) => {
  const dish = inKitchen(each, { appliances }, book), page = pageOf(dish)
  return { dish, page, photos: photosOf(dish, page) }
}))
const names = (photos: ReturnType<typeof photosOf>) => photos.flatMap(({ card, done }) => [...card, ...(done ? [done] : [])]).filter((each) => each.startsWith('cook-photos/')).map((each) => each.slice(12))
const heated = ({ cards }: CookPage, food: string, before: number) => cards.slice(0, before).some(({ parts, start }) =>
  start && start.place !== 'stand' && parts.some(({ action, foods }) => !action.endsWith('_on') && foods.some(([each]) => each === food)))

test('every card of every dish has a photo that exists, and every photo has a card', () => {
  const used = new Set<string>()
  for (const { dish, page, photos } of made) {
    assert.equal(photos.length, page.cards.length, dish.id)
    for (const { card, done } of photos) {
      assert.ok(card.length >= 1 && card.length <= 3, dish.id)
      for (const photo of [...card, ...(done ? [done] : [])]) used.add(photo)
    }
  }
  for (const photo of used) assert.ok(existsSync(new URL(`../public/${photo}.avif`, import.meta.url)), photo)
  assert.deepEqual(readdirSync(new URL('../public/cook-photos/', import.meta.url)).filter((file) => !used.has(`cook-photos/${file.slice(0, -5)}`)), [])
})

test('a photo fills its card: all are as wide as the card, only the finished dish stands there as a whole plate', () => {
  for (const file of readdirSync(new URL('../public/cook-photos/', import.meta.url))) {
    const bytes = readFileSync(new URL(`../public/cook-photos/${file}`, import.meta.url)), size = bytes.indexOf('ispe') + 8
    assert.deepEqual([bytes.readUInt32BE(size), bytes.readUInt32BE(size + 4)], [1000, 667], file)
  }
  for (const { dish, photos } of made) for (const { card, done } of photos) for (const photo of [...card, ...(done ? [done] : [])]) {
    if (!photo.startsWith('cook-photos/')) assert.equal(photo, `meal-photos/${dish.photo}`, dish.id)
  }
})

// Written down by looking at the photos, not taken from the table.
const MEAT = /chicken|beef|pork|mince|patties|sausage|bacon|steak|turkey|stew/, FISH = /fish|salmon|trout|prawns|tuna|mackerel|sardines/
const EGG_AND_MILK = /egg(?!plant)|check-bake|mozzarella|halloumi|quark|milk/, PORK = /pork|bacon|sausage/

test('nobody sees an animal that is not on the plate', () => {
  for (const { dish, photos } of made) for (const name of names(photos)) {
    if (name === 'soy-mince-ready') continue
    const has = (...tags: string[]) => dish.foods.some(([food]) => tags.some((tag) => book.foods[food].tags.includes(tag)))
    if (MEAT.test(name)) assert.ok(has('meat') && !dish.diet, `${dish.id}: ${name}`)
    if (FISH.test(name)) assert.ok(has('fish', 'crustacean') && !dish.diet, `${dish.id}: ${name}`)
    if (PORK.test(name)) assert.ok(has('pork'), `${dish.id}: ${name}`)
    if (EGG_AND_MILK.test(name) && !/egg-noodles/.test(name)) assert.ok(dish.diet !== 'vegan' || dish.foods.some(([food]) => food.startsWith('soy_drink')), `${dish.id}: ${name}`)
  }
})

test('nothing raw is shown cooked, and nothing cooked raw', () => {
  const raw = /^(cut-(chicken|beef|pork)|slice-(chicken|steak)|shape-mince|coat-(chicken|fish)|cut-potato|slice-potato)$/, cooked = /^(shred-chicken|cut-chicken-cooked|mash-potato|mash-peas|shape-potato|peel-egg|cut-egg|slice-egg)$/
  const ready = (food: string) => ['ready', 'cooked', 'canned'].includes(book.foods[food].state)
  const foodsOf = (photo: string) => table.photos[photo].map((key) => key.split('/')[1].split(':')[0])
  for (const { dish, page, photos } of made) photos.forEach(({ card }, at) => {
    for (const photo of card.map((each) => each.split('/')[1])) {
      if (!raw.test(photo) && !cooked.test(photo)) continue
      const own = page.cards[at].parts.flatMap(({ foods }) => foods.map(([food]) => food)).filter((food) => foodsOf(photo).includes(food))
      assert.ok(own.length, `${dish.id}: ${photo}`)
      if (raw.test(photo)) assert.ok(own.some((food) => !heated(page, food, at)), `${dish.id}: ${photo} is no longer raw`)
      else assert.ok(own.some((food) => ready(food) || heated(page, food, at)), `${dish.id}: ${photo} is still raw`)
    }
  })
})

test('the look inside shows the meat that is on the heat', () => {
  for (const { dish, page, photos } of made) page.cards.forEach(({ start }, at) => {
    const { done } = photos[at]
    if (start?.look === 'no_pink' && done) assert.match(done, MEAT, dish.id)
  })
  const chicken = book.dishes.find(({ id }) => id === 'US148')!, at = pageOf(chicken).cards.findIndex(({ start }) => start?.look === 'no_pink')
  assert.equal(photosOf(chicken)[at].done, 'cook-photos/check-chicken-breast')
})

test('after a swap neither the finished dish nor the old food is shown', () => {
  const dish = book.dishes.find(({ id }) => id === 'US148')!, last = (of: CookbookDish) => photosOf(of).at(-1)!.card
  assert.ok(dish.photo)
  assert.deepEqual(last(dish), [`meal-photos/${dish.photo}`])
  const vegan = { ...dish, instead: { chicken_breast_raw: 'tofu' }, foods: dish.foods.map(([food, grams]): [string, number] => [food === 'chicken_breast_raw' ? 'tofu' : food, grams]) }
  assert.ok(!photosOf(vegan).some(({ card, done }) => [...card, done ?? ''].some((photo) => MEAT.test(photo) || photo.endsWith(dish.photo!))))
})
