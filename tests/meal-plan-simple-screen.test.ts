import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { dishName } from '../src/components/plan/dayWords.ts'
import { FLOW_WORDS } from '../src/components/plan/flowWords.ts'
import { dishTitle, partName, simpleLines } from '../src/components/plan/say.ts'
import { keep, partsFrom, partsOf, seasoning } from '../src/components/plan/simpleParts.ts'
import { simpleParts, simplePlate } from '../src/lib/cookbook/day.ts'
import type { PlanFacts } from '../src/lib/cookbook/goal.ts'
import { simpleId } from '../src/lib/cookbook/simple.ts'
import type { Cookbook, CookbookWords, MealPlan } from '../src/lib/cookbook/types.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions'), simple: read('simple') }
const words = (language: string): CookbookWords => ({ ...read(`names/${language}`), simple: book.simple!.words[language] })
const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' }), facts: PlanFacts = { goal, lowest, meals: mealsOf() }

test('the name of a simple plate splits into what is on it and how it is seasoned, in every kitchen and language', () => {
  for (const language of ['en', 'ro', 'th'] as const) for (const kitchen of Object.keys(book.simple!.kitchens)) {
    const id = simpleId({ protein: 'chicken', side: 'rice', green: 'salad', kitchen, stop: 2 }), names = words(language), [plate, style] = simpleLines(id, names, language)!
    assert.doesNotMatch(plate, /[\s,]$/)
    assert.equal(style.toLocaleLowerCase(language), names.simple!.styles[kitchen].toLocaleLowerCase(language))
    assert.ok(dishTitle({ id }, names).startsWith(plate) && dishTitle({ id }, names).endsWith(names.simple!.styles[kitchen]))
    assert.equal(dishName(id, { recipes: [] } as unknown as MealPlan, names, FLOW_WORDS[language]), dishTitle({ id }, names))
  }
  assert.deepEqual(simpleLines('simple:chicken:rice:salad:thai:2', words('en'), 'en'), ['Chicken, rice and salad', 'Seasoned the Thai way'])
  assert.equal(simpleLines('thai-green-curry', words('en'), 'en'), null)
  assert.equal(partName('roast', 0, words('en')), 'roast peppers')
})

test('what someone picked once follows them, and gives way only where they cannot have it', () => {
  const plan = newPlan(goal, { kitchens: ['thai'] }) as MealPlan, picked = partsFrom('salmon:potato:peas:'), can = simpleParts(plan, { kitchen: 'thai', stop: 2 }, facts, book)
  assert.deepEqual(partsOf(picked, can), { protein: 'salmon', side: 'potato', green: 'peas', isPlain: false })
  const vegan = { ...plan, answers: { ...plan.answers, diet: 'vegan' as const } }
  assert.equal(partsOf(picked, simpleParts(vegan, { kitchen: 'thai', stop: 2 }, facts, book))!.protein, 'tofu')
  assert.equal(partsOf(partsFrom(null), can)!.protein, 'chicken', 'without a pick the first one stands there')
  assert.equal(partsOf(picked, { ...can, sides: [] }), null)
  assert.deepEqual(partsFrom(keep({ protein: 'tofu', side: 'rice', green: 'peas', kitchen: 'plain' })), { protein: 'tofu', side: 'rice', green: 'peas', isPlain: true })
  assert.deepEqual([seasoning({ isPlain: true }, 'thai'), seasoning({ isPlain: false }, 'thai'), seasoning({ isPlain: true }, 'pure')], ['plain', 'thai', 'pure'])
})

test('there is a simple plate for everyone in every kitchen at every stop, only Pure has none without meat and fish', () => {
  const none = new Set<string>()
  for (const diet of ['everything', 'pescatarian', 'vegetarian', 'vegan'] as const) for (const { id: kitchen } of book.kitchens) for (const stop of [0, 1, 2, 3] as const) {
    const plan = newPlan(goal, { kitchens: [kitchen], diet, stop }) as MealPlan, parts = partsOf(partsFrom(null), simpleParts(plan, { kitchen, stop }, facts, book))
    if (!parts || !simplePlate(plan, '2027-01-04', 'dinner', { ...parts, kitchen, stop }, facts, book)) none.add(`${diet} ${kitchen}`)
  }
  assert.deepEqual([...none].sort(), ['vegan pure', 'vegetarian pure'])
})
