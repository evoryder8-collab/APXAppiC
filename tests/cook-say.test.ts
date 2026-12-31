import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { cookPage } from '../src/lib/cookbook/cook.ts'
import { cookPhotos } from '../src/lib/cookbook/cookPhotos.ts'
import { answer, openCalls, startClock, type CookRun } from '../src/lib/cookbook/cookRun.ts'
import { sayCall, shortName } from '../src/lib/cookbook/cookSay.ts'
import type { CookbookWords } from '../src/lib/cookbook/types.ts'
import { book, cooking, photos } from '../tools/cookbook/cook-cases.mjs'

test('every call of every dish says what it is about, how it looks and both answers, in nine languages', () => {
  for (const language of ['en', 'de', 'de-CH', 'es', 'it', 'ja', 'pt', 'ro', 'th']) {
    const words = JSON.parse(readFileSync(new URL(`../shared/cookbook/names/${language}.json`, import.meta.url), 'utf8')) as CookbookWords
    for (const dish of book.dishes) {
      const page = cookPage(dish, dish, book, cooking), shown = cookPhotos(page, dish, book, photos)
      let run: CookRun = {}
      page.cards.forEach((_, card) => {
        run = page.cards[card].start ? startClock({}, card, 0) : {}
        for (const call of openCalls(page, run)) {
          const said = sayCall(call, page, shown, dish, book, words), name = `${language} ${dish.id} ${call.what.do}`
          assert.ok(said.title && said.look && said.late && said.yes && said.photo, name)
          assert.equal(!said.no, call.what.do === 'next', name)
          if (call.what.do !== 'next') assert.ok(said.food, name)
          run = answer(page, run, call, true, call.at)
        }
      })
    }
  }
})

test('words about fish stand beside the fish, not beside the potato that is heavier', () => {
  const words = JSON.parse(readFileSync(new URL('../shared/cookbook/names/en.json', import.meta.url), 'utf8')) as CookbookWords
  const wrong: string[] = []
  for (const dish of book.dishes) {
    const page = cookPage(dish, dish, book, cooking), shown = cookPhotos(page, dish, book, photos)
    const fish = dish.foods.map(([food]) => food).filter((food) => book.foods[food]?.tags.includes('fish')).map((food) => shortName(words.foods[food]))
    page.cards.forEach((card, at) => {
      if (card.start?.look !== 'flakes') return
      for (const call of openCalls(page, startClock({}, at, 0)).filter(({ what }) => ['check', 'off', 'out'].includes(what.do))) {
        const { food } = sayCall(call, page, shown, dish, book, words)
        if (fish.length && !fish.includes(food)) wrong.push(`${dish.id} ${food}`)
      }
    })
  }
  assert.deepEqual(wrong, [])
})

test('the short name leaves out how it lay in the shop', () => {
  assert.deepEqual(['Rice, dry', 'Chicken leg, no skin', '鶏むね肉（皮なし）', 'Cod fillet'].map(shortName), ['Rice', 'Chicken leg', '鶏むね肉', 'Cod fillet'])
})
