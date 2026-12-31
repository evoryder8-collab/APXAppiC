import assert from 'node:assert/strict'
import { test } from 'node:test'

const kept = new Map<string, string>(), heard: string[] = [], page = new EventTarget()
Object.assign(globalThis, {
  localStorage: { getItem: (key: string) => kept.get(key) ?? null, setItem: (key: string, value: string) => { kept.set(key, value) }, removeItem: (key: string) => { kept.delete(key) } },
  window: page,
  StorageEvent: class extends Event { key: string | null; constructor(type: string, init: { key?: string }) { super(type); this.key = init.key ?? null } },
})
const { clockFace, hearClocks, readClocks, saveClock } = await import('../src/components/plan/boxClock.ts')
const HOUR = 60 * 60_000

test('each pot has its own clock for its own person, and putting its boxes away stops only that one', () => {
  const stop = hearClocks('me', () => heard.push('heard')), soon = Date.now() + HOUR
  saveClock('me', 'chili', { ends: soon, day: '2027-01-03' })
  saveClock('me', 'oats', { ends: soon + HOUR, day: '2027-01-03', weighed: 900 })
  assert.deepEqual(Object.keys(readClocks('me')), ['chili', 'oats'])
  assert.deepEqual(readClocks('somebody else'), {})
  assert.deepEqual(readClocks(undefined), {})
  saveClock('me', 'chili', null)
  assert.deepEqual(readClocks('me'), { oats: { ends: soon + HOUR, day: '2027-01-03', weighed: 900 } })
  assert.equal(heard.length, 3, 'this page hears of each change')
  saveClock('somebody else', 'soup', { ends: soon, day: '2027-01-03' })
  assert.equal(heard.length, 3)
  stop()
})

test('nobody is called for boxes of yesterday, and a broken store calls nobody', () => {
  saveClock('late', 'chili', { ends: Date.now() - HOUR, day: '2027-01-03' })
  assert.equal(Object.keys(readClocks('late')).length, 1, 'an hour late still counts')
  assert.deepEqual(readClocks('late', Date.now() + 12 * HOUR), {})
  for (const broken of ['{', '[]', '{"chili":{"ends":"soon"}}', '{"chili":null}']) {
    localStorage.setItem('fitrmax.cook-along.cooling.late', broken)
    assert.deepEqual(readClocks('late'), {}, broken)
  }
})

test('the clock counts down to nothing and not below', () => {
  assert.deepEqual([90 * 60_000, 48 * 60_000 + 12_000, 59_001, 1, 0, -5000].map(clockFace), ['90:00', '48:12', '1:00', '0:01', '0:00', '0:00'])
})
