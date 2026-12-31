import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import test from 'node:test'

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

test('a button of the cooking page is quoted the way it is written there', () => {
  for (const file of languages) {
    const { topics: pages } = JSON.parse(read(`shared/guide/${file}`)) as typeof english, cook = Object.values(JSON.parse(read(`shared/cookbook/names/${file}`)).cook as Record<string, string>)
    const quoted = ['cook_along', 'stove_calls', 'stove_learns'].flatMap((id) => [...`${pages[id].text} ${pages[id].example}`.matchAll(/["„“«「]([^"“”»」]+)["“”»」]/g)].map((match) => match[1]))
    assert.equal(quoted.length, 5, file)
    for (const words of quoted) assert.ok(cook.includes(words), `${file}: ${words}`)
  }
})
