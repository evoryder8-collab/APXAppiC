import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import test from 'node:test'
import { simplePlate } from '../src/lib/cookbook/day.ts'
import { findDish } from '../src/lib/cookbook/dish.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { ate, batchOf, cooked, pot, prepDays, runsLow } from '../src/lib/cookbook/prep.ts'
import type { Cookbook } from '../src/lib/cookbook/types.ts'
import { mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (path: string) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8')
type Topic = { title: string; text: string; example: string; moments?: Record<string, string> }
const topics: { id: string; chapter: string; symbol: string; reasons?: string[]; only?: string }[] = JSON.parse(read('shared/guide/topics.json'))
const languages = readdirSync(new URL('../shared/guide/', import.meta.url)).filter((file) => /^[a-z]{2}(-[A-Z]{2})?\.json$/.test(file))
const english = JSON.parse(read('shared/guide/en.json')) as { chapters: Record<string, string>; topics: Record<string, Topic> }

test('everything the plan does by itself has a page in the guide', () => {
  const union = read('src/lib/cookbook/types.ts').split('export type PlanReason =')[1].split('\n\n')[0]
  const website = [...union.matchAll(/kind: '(\w+)'/g)].map((match) => match[1]).sort()
  const swift = read('ios/APEXNative/APEX/Core/Engine/MealPlan.swift').split('enum Kind:')[1].split('}')[0]
  const iPhone = [...swift.matchAll(/(\w+)(?: = "(\w+)")?(?=[,\n])/g)].map((match) => match[2] ?? match[1]).filter((name) => name !== 'case').sort()
  const explained = topics.flatMap((topic) => topic.reasons ?? []).sort()
  assert.ok(website.length > 10)
  assert.deepEqual(explained, website)
  assert.deepEqual(iPhone.filter((name) => website.includes(name)), website)
})

test('every page has all its words in every language', () => {
  const placeholders = (text: string) => (text.match(/\{\w+\}/g) ?? []).sort()
  for (const file of languages) {
    const words = JSON.parse(read(`shared/guide/${file}`)) as typeof english
    assert.deepEqual(Object.keys(words.chapters), Object.keys(english.chapters), file)
    assert.deepEqual(Object.keys(words.topics).sort(), topics.map((topic) => topic.id).sort(), file)
    for (const topic of topics) {
      const [page, original] = [words.topics[topic.id], english.topics[topic.id]]
      assert.ok(words.chapters[topic.chapter], `${file} ${topic.id}`)
      for (const part of ['title', 'text', 'example'] as const) {
        assert.ok(page[part]?.trim(), `${file} ${topic.id} ${part}`)
        assert.deepEqual(placeholders(page[part]), placeholders(original[part]), `${file} ${topic.id} ${part}`)
      }
      assert.deepEqual(Object.keys(page.moments ?? {}).sort(), Object.keys(original.moments ?? {}).sort(), `${file} ${topic.id}`)
      for (const [reason, sentence] of Object.entries(page.moments ?? {})) {
        assert.deepEqual(placeholders(sentence), placeholders(original.moments![reason]), `${file} ${topic.id} ${reason}`)
        assert.ok(topic.reasons?.includes(reason.split('.')[0]), `${file} ${topic.id} ${reason}`)
      }
    }
  }
})

test('the numbers in the examples are the ones of the cookbook', () => {
  const dishes = JSON.parse(read('shared/cookbook/dishes.json')) as { id: string; kitchen: string; stop: number; score: number; work: number; meal: string }[]
  const { slider, tonight_only, weigh_dry, kitchens } = english.topics, dish = (id: string) => dishes.find((each) => each.id === id)!
  const [couscous, pasta, stew, quick] = ['MA101', 'IT06', 'RO10', 'RO103'].map(dish)
  assert.equal(couscous.work, pasta.work)
  for (const number of [couscous.work, couscous.score, pasta.score]) assert.match(slider.example, new RegExp(`\\b${number}\\b`))
  assert.match(tonight_only.example, new RegExp(`${quick.work} minutes instead of ${stew.work}`))
  const couscousKcal = JSON.parse(read('shared/cookbook/foods.json')).couscous_dry.kcal
  assert.match(weigh_dry.example, new RegExp(`60 g of dry couscous are always ${Math.round(couscousKcal * 0.6)} kcal`))
  const mains = Map.groupBy(dishes.filter(({ meal }) => meal === 'lunch' || meal === 'dinner'), ({ kitchen }) => kitchen)
  assert.match(kitchens.text, /main meals at every stop/)
  for (const [kitchen, all] of mains) assert.equal(new Set(all.map(({ stop }) => stop)).size, 4, kitchen)
})

test('the pages of meal prep and of the simple plate say what the rules give', () => {
  const data = (name: string) => JSON.parse(read(`shared/cookbook/${name}.json`)), sunday = '2027-01-03'
  const book = Object.fromEntries(['foods', 'dishes', 'kitchens', 'steps', 'actions', 'keeping', 'simple'].map((name) => [name, data(name)])) as unknown as Cookbook, cooking = data('cooking')
  const goal = { kcal: 2134, protein: 156, carbs: 245, fat: 59 }, facts = { goal, lowest: 1500, meals: mealsOf() }, plan = newPlan(goal, { kitchens: ['tex-mex'] })
  const cook = (id: string, count: number) => pot(findDish(id, [], book)!, 'dinner', count, { plan, facts, book }, cooking), minutes = (count: number) => { const { dish } = cook('TX136', count); return dish.work + dish.wait }
  const boxes = (id: string) => cooked({ ...plan, batches: [batchOf('b', cook(id, 6), 'dinner', sunday, 6)] }, 'b', sunday, facts, book)
  const inFridge = (id: string) => boxes(id).batches![0].boxes.filter(({ place }) => place === 'fridge').length
  const eaten = (count: number) => Array.from({ length: count }, (_, at) => at).reduce((now, at) => ate(now, { batch: 'b', id: `me-${at + 1}` }, { day: addDays(sunday, at), meal: 'dinner' }), boxes('TX136'))
  const left = prepDays(eaten(4), addDays(sunday, 4), facts, book), again = runsLow(eaten(3), addDays(sunday, 2), facts, book)[0]
  const protein = ['mexican', 'thai'].map((kitchen) => Math.round(simplePlate(newPlan(goal, { kitchens: ['mexican', 'thai'] }), sunday, 'dinner', { protein: 'chicken', side: 'rice', green: 'salad', kitchen, stop: 1 }, facts, book).totals.protein))
  assert.deepEqual([inFridge('TX136'), inFridge('GB168')], [3, 2])
  assert.deepEqual([left.length, left.at(-1)!.day, again.left, again.cook], [2, '2027-01-08', 3, '2027-01-09'])
  assert.deepEqual(protein, [49, 49])
  assert.ok(minutes(6) / 6 < 12)
  const says = { meal_prep: [minutes(1), minutes(6), 12], fridge_or_freezer: [3, 2], boxes_left: [2], cook_again: [3], simple_plate: [49] }
  for (const file of languages) {
    const { topics: pages } = JSON.parse(read(`shared/guide/${file}`)) as typeof english
    for (const [id, numbers] of Object.entries(says)) for (const number of numbers) assert.match(pages[id].example, new RegExp(`(?<!\\d)${number}(?!\\d)`), `${file} ${id}`)
    for (const number of ['2', '90', '1', '70']) assert.match(pages.fridge_or_freezer.text, new RegExp(`(?<!\\d)${number}(?!\\d)`), file)
  }
})

test('the pages of meal prep promise only what happens: a browser rings while it is open, one reminder about boxes, no plain plate in Pure', () => {
  const box: Record<string, RegExp> = { de: /Boxen/, 'de-CH': /Boxen/, en: /boxes/, es: /cajas/, it: /scatole/, ja: /箱/, pt: /caixas/, ro: /cutiile/, th: /กล่อง/ }
  for (const file of languages) {
    const { topics: pages } = JSON.parse(read(`shared/guide/${file}`)) as typeof english, sentences = (text: string) => text.split(/(?<=[.。])\s*|\s(?=ส่วนเบราว์เซอร์)/)
    assert.ok(pages.fridge_or_freezer.text.includes(sentences(pages.stove_calls.text).filter((each) => each).at(-1)!), file)
    assert.match(pages.cook_again.text.split(/[:。]/)[0], box[file.slice(0, -5)], file)
    assert.ok(pages.simple_plate.text.includes(JSON.parse(read(`shared/cookbook/names/${file}`)).kitchens.pure), file)
  }
})

test('a button of the cooking page is quoted the way it is written there', () => {
  for (const file of languages) {
    const { topics: pages } = JSON.parse(read(`shared/guide/${file}`)) as typeof english, cook = Object.values(JSON.parse(read(`shared/cookbook/names/${file}`)).cook as Record<string, string>)
    const quoted = ['cook_along', 'stove_calls', 'stove_learns'].flatMap((id) => [...`${pages[id].text} ${pages[id].example}`.matchAll(/["„“«「]([^"“”»」]+)["“”»」]/g)].map((match) => match[1]))
    assert.equal(quoted.length, 5, file)
    for (const words of quoted) assert.ok(cook.includes(words), `${file}: ${words}`)
  }
})
