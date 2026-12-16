import assert from 'node:assert/strict'
import test from 'node:test'
import { buildImportRows, createHealthParser } from '../src/lib/healthImport.ts'
import { loadQueue } from '../src/lib/local.ts'
import { replayPendingList } from '../src/lib/sync.ts'
import { EMPTY_DATA } from '../src/lib/types.ts'
import { seedProfile } from '../src/data/seed.ts'

const user = '7b0c3f1e-5a4e-4c7f-9b1a-2f6f0a9d1c11'
const date = '2026-12-15'
const identity = { id: 'day', user_id: user, date }
const estimates = { estimated_tdee: 2091, computed_pal: 1.55, activity_mode: 'quick' as const }
const empty = { ...identity, ...estimates, kcal: null, protein_g: null, fat_g: null, carbs_g: null, water_l: 0, weight_kg: null }

test('old automatic estimates cannot clear a phone day during replay or upload', t => {
  const rows = [empty, { ...identity, water_l: 0 }, { ...empty, weight_kg: 61 }, { ...empty, manual_kcal: null }]
  const queue = rows.map((payload, i) => ({ id: String(i), table: 'daily_logs', type: 'upsert', ts: i, payload }))
  const prior = Object.getOwnPropertyDescriptor(globalThis, 'localStorage')
  Object.defineProperty(globalThis, 'localStorage', { configurable: true, value: {
    getItem: (key: string) => key === 'apex.queue.v2.' + user ? JSON.stringify(queue) : null,
  } })
  t.after(() => prior ? Object.defineProperty(globalThis, 'localStorage', prior) : Reflect.deleteProperty(globalThis, 'localStorage'))
  const ops = loadQueue(user)
  assert.deepEqual(ops.map(op => op.payload), [{ ...identity, ...estimates }, ...rows.slice(1)])
  const current = { ...empty, weight_kg: 62.4, kcal: 540, water_l: 0.75, estimated_tdee: 2100 }
  assert.deepEqual(replayPendingList('daily_logs', [current], ops.slice(0, 1)), [{ ...current, ...estimates }])
})

test('Health water and food import keep manual values and omit unrelated columns', () => {
  const next = '2026-12-16'
  const parsed = { nutrition: new Map([[date, { kcal: 555, protein: 30, fat: 15, carbs: 75 }]]),
    water: new Map([[next, 1.5]]), weight: new Map(), vo2max: new Map(), restingHr: new Map(), workouts: [], linesScanned: 2 }
  const data = { ...EMPTY_DATA, profile: seedProfile(user), daily_logs: [{ ...empty, protein_g: 55, weight_kg: 61 }] }
  const [food, water] = buildImportRows(data, parsed).dailyLogs
  assert.deepEqual(food, { ...identity, kcal: 555, fat_g: 15, carbs_g: 75 })
  assert.deepEqual(water, { ...identity, id: water.id, date: next, water_l: 1.5 })
})

test('a calorie-only Health export leaves absent nutrients alone and keeps an explicit zero', () => {
  const parser = createHealthParser()
  parser.feed(`<Record type="HKQuantityTypeIdentifierDietaryEnergyConsumed" startDate="${date}" value="422"/>
<Record type="HKQuantityTypeIdentifierDietaryFatTotal" startDate="${date}" value="0"/>`)
  const [row] = buildImportRows({ ...EMPTY_DATA, profile: seedProfile(user) }, parser.finish()).dailyLogs
  assert.deepEqual(row, { ...identity, id: row.id, kcal: 422, fat_g: 0 })
})
