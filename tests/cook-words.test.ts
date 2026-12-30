import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { cookPage, type CookCall } from '../src/lib/cookbook/cook.ts'
import { inKitchen } from '../src/lib/cookbook/tools.ts'
import type { CookbookWords } from '../src/lib/cookbook/types.ts'
import { book, cooking, KITCHENS } from '../tools/cookbook/cook-cases.mjs'

const LANGUAGES = ['en', 'de', 'de-CH', 'es', 'it', 'ja', 'pt', 'ro', 'th']
const words = new Map(LANGUAGES.map((language) => [language, JSON.parse(readFileSync(new URL(`../shared/cookbook/names/${language}.json`, import.meta.url), 'utf8')) as CookbookWords]))
const english = words.get('en')!

test('Cook along speaks all nine languages, and every gap is the same', () => {
  const gaps = (text: string) => (text.match(/\{\w+\}/g) ?? []).sort()
  for (const [language, { cook, actions }] of words) {
    assert.deepEqual(Object.keys(cook), Object.keys(english.cook), language)
    assert.deepEqual(Object.keys(actions), Object.keys(english.actions), language)
    for (const [key, text] of [...Object.entries(cook), ...Object.entries(actions)]) {
      assert.ok(text.trim(), `${language} ${key}`)
      // Swiss German writes no ß, and nobody gets a long dash.
      assert.doesNotMatch(text, language === 'de-CH' ? /[ß\u2013\u2014]/ : /[\u2013\u2014]/, `${language} ${key}`)
      assert.deepEqual(gaps(text), gaps((english.cook[key] ?? english.actions[key])), `${language} ${key}`)
    }
    if (language !== 'en') assert.deepEqual(Object.keys(cook).filter((key) => cook[key] === english.cook[key]), [], language)
  }
})

test('whatever a page can say has its words, in every kitchen', () => {
  const said = new Set<string>(), does = new Set<string>()
  const calls: CookCall['do'][] = ['turn', 'next', 'check', 'off', 'out']
  for (const appliances of Object.values(KITCHENS)) for (const each of book.dishes) {
    const dish = inKitchen(each, { appliances }, book)
    for (const { parts, start } of cookPage(dish, [dish.foods], book, cooking).cards) {
      for (const { action } of parts) does.add(action)
      if (!start) continue
      if (start.look) said.add(`look_${start.look}`)
      if (start.calls.length) said.add(`tap_${start.bubbles ? 'bubbles' : start.place}`)
      for (const call of start.calls) said.add(`call_${call.do}`).add(`yes_${call.do}`).add(`late_${call.do}`).add(call.do === 'next' ? 'call_next' : `no_${call.do}`)
    }
  }
  // A swap can put meat into anything that heats.
  for (const { place } of Object.values(cooking.actions)) if (place) said.add(`tap_${place}`)
  assert.deepEqual([...said].filter((key) => !english.cook[key]), [])
  assert.deepEqual([...does].filter((action) => !english.actions[action]), [])
  assert.deepEqual(calls.filter((call) => !said.has(`call_${call}`)), [], 'every call comes up somewhere')
  assert.deepEqual(Object.keys(english.cook).filter((key) => /^(look|tap|call|yes|no|late)_/.test(key) && !said.has(key)), [], 'no words for what never happens')
})

test('nobody is told to taste, and nothing before the check calls the meat done', () => {
  // Soft carrots may share the pot with chicken that is still raw inside.
  const looks = Object.entries(english.cook).filter(([key]) => key.startsWith('look_') && key !== 'look_no_pink')
  assert.ok(looks.length > 10)
  assert.deepEqual(looks.filter(([, text]) => /\b(taste|try|bite|eat|done|cooked|ready)\b/i.test(text)), [])
})
