import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import test from 'node:test'
import { COOK_WORDS } from '../src/components/plan/cookWords.ts'
import { DOOR } from '../src/components/plan/doorWords.ts'
import { FLOW_WORDS } from '../src/components/plan/flowWords.ts'
import { GUIDE_FRAME } from '../src/components/plan/guideWords.ts'
import { PREP_WORDS } from '../src/components/plan/prepWords.ts'
import { SIMPLE_WORDS } from '../src/components/plan/simpleWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { draftPlan } from '../src/lib/cookbook/facts.ts'
import { filled, guideTopics, newTopics, searchGuide, type GuideTopic } from '../src/lib/cookbook/guide.ts'
import type { Kitchen } from '../src/lib/cookbook/types.ts'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/${name}.json`, import.meta.url), 'utf8'))
type Leaf = string | ((...args: never[]) => unknown)
/** Every text with the way to it, so a missing or untranslated one says where it stands. */
const leaves = (value: unknown, path = ''): [string, Leaf][] => typeof value === 'object' && value
  ? Object.entries(value).flatMap(([key, each]) => leaves(each, `${path}.${key}`)) : [[path, value as Leaf]]

test('every text of the plan is there in all three languages, translated', () => {
  // Units, and words that Romanian writes as English does.
  const same = /^(\W|\d|g|kg|kcal|min|h|ml|l)*$|^(normal|vegetarian|vegan|gluten|lupin|blender)$/i
  for (const [name, table] of Object.entries({ COOK_WORDS, DOOR, FLOW_WORDS, GUIDE_FRAME, PLATE_WORDS, PREP_WORDS, SIMPLE_WORDS })) {
    const english = new Map(leaves(table.en))
    for (const language of ['ro', 'th'] as const) {
      const own = new Map(leaves(table[language]))
      assert.deepEqual([...own.keys()].sort(), [...english.keys()].sort(), `${name} ${language}`)
      const left = [...own].filter(([, text]) => typeof text === 'string').filter(([path, text]) => text === english.get(path) && !same.test(text as string))
      assert.deepEqual(left, [], `${name} ${language}`)
    }
    for (const [path, text] of [...leaves(table.en), ...leaves(table.ro), ...leaves(table.th)]) assert.doesNotMatch(String(text), /[\u2013\u2014]/, `${name}${path}`)
  }
})

test('a counted word in Romanian takes "de" from twenty on', () => {
  const { days } = FLOW_WORDS.ro
  assert.match(days(7), /^7 zile/)
  assert.match(days(20), /^20 de zile/)
  assert.match(days(101), /^101 zile/)
  assert.match(COOK_WORDS.ro.taught(20), /20 de minute/)
})

test('the door shows the kitchen and the light a new plan starts with', () => {
  const kitchens: Kitchen[] = read('cookbook/kitchens')
  for (const [language, { kitchen, light }] of Object.entries(DOOR)) {
    const [first] = draftPlan({ kcal: 2000, protein: 120, carbs: 220, fat: 60 }, language as keyof typeof DOOR, 7).answers.kitchens
    assert.equal(kitchen, first)
    assert.deepEqual(light, kitchens.find(({ id }) => id === kitchen)!.light)
    assert.ok(existsSync(new URL(`../public/meal-photos/door-${kitchen}.webp`, import.meta.url)))
  }
})

test('the guide leaves out what only the iPhone does, finds without accents, and marks new pages once', () => {
  const pages = guideTopics(read('guide/en')), ids = pages.map(({ id }) => id), only = (read('guide/topics') as { id: string; only?: string }[]).filter((each) => each.only === 'iphone')
  assert.ok(only.length > 0 && only.every(({ id }) => !ids.includes(id)))
  const found = searchGuide('RICE', pages, []).topics.map(({ id }) => id)
  assert.ok(found.length > 0 && found.length < pages.length)
  const own = guideTopics(read('guide/ro')), word = (page: GuideTopic) => /[a-z]*[ășțîâ][a-zășțîâ]*/i.exec(page.title)?.[0], page = own.find(word)!
  const plain = word(page)!.normalize('NFD').replace(/\p{M}/gu, '')
  assert.ok(searchGuide(plain, own, []).topics.some(({ id }) => id === page.id), plain)
  assert.equal(newTopics(null, pages).size, 0, 'on the first visit nothing is new')
  assert.deepEqual([...newTopics(ids.slice(1).join(' '), pages)], [ids[0]])
})

test('an example with a number the app does not know is left out', () => {
  assert.equal(filled('Your day is {kcal} kcal.', { kcal: '2,184' }), 'Your day is 2,184 kcal.')
  assert.equal(filled('Your day is {kcal} kcal.', {}), null)
})
