import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { CALLS, run, write } from '../tools/cookbook/cases.mjs'

const text = readFileSync(new URL('../shared/cookbook/cases.json', import.meta.url), 'utf8')

test('cases.json is what the engine gives today', () => {
  const { books, cases } = JSON.parse(text)
  for (const each of cases) assert.deepEqual(run(each, books) ?? null, each.out, `${each.name}. Run: node tools/cookbook/cases.mjs`)
  assert.equal(text, write(), 'Run: node tools/cookbook/cases.mjs')
  assert.deepEqual(Object.keys(CALLS).filter((call) => !cases.some((each: { call: string }) => each.call === call)), [], 'a function without a case')
})
