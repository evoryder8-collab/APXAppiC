import assert from 'node:assert/strict'
import test from 'node:test'
import { loadQueue } from '../src/lib/local.ts'
import { replayPendingList, syncHealthDays } from '../src/lib/sync.ts'
import { boundedRead } from '../src/lib/boundedRead.ts'

const day = { id: 'phone', user_id: 'user', date: '2026-12-10', water_l: 2, weight_kg: 62.4, kcal: 540 }
test('a 464 drink does not clear weight or food from the phone', t => {
  const payload = { ...day, weight_kg: null, kcal: null, protein_g: null, fat_g: null, carbs_g: null,
    water_l: 1, estimated_tdee: 2091, computed_pal: 1.55, activity_mode: 'quick' }
  const prior = Object.getOwnPropertyDescriptor(globalThis, 'localStorage')
  Object.defineProperty(globalThis, 'localStorage', { configurable: true, value: {
    getItem: (key: string) => key === 'apex.queue.v2.user' ? JSON.stringify([{ id: 'op', table: 'daily_logs', type: 'upsert', payload }]) : null,
  } })
  t.after(() => prior ? Object.defineProperty(globalThis, 'localStorage', prior) : Reflect.deleteProperty(globalThis, 'localStorage'))
  const [result] = replayPendingList('daily_logs', [day], loadQueue('user'))
  assert.equal(result.weight_kg, 62.4)
  assert.equal(result.kcal, 540)
  assert.equal(result.water_l, 1)
})

test('queued Health batches preserve higher server water and manual nutrition on replay', () => {
  const imported = { id: 'browser', user_id: 'user', date: day.date, water_l: 1.5, kcal: 322 }
  const replay = (payload: object) => replayPendingList('daily_logs', [day], [
    { table: 'daily_logs', type: 'upsert', payload: [{ ...payload }] },
  ])
  assert.deepEqual(replay(imported), [day])
  assert.deepEqual(replay({ ...imported, water_l: 3 }), [{ ...day, water_l: 3 }])
  assert.deepEqual(replayPendingList('daily_logs', [day], [
    { table: 'daily_logs', type: 'upsert', payload: { ...day, water_l: 0 } },
  ]), [{ ...day, water_l: 0 }])
})

test('a stalled read retries once, a write and cancelled read are never retried', async t => {
  let attempts = 0
  t.mock.method(globalThis, 'fetch', async (_url: string, init: RequestInit) => {
    attempts++
    if (attempts === 2) return new Response('ok')
    return new Promise((_, reject) => {
      const timer = setTimeout(() => reject(new Error('timed out')), 200)
      const abort = () => { clearTimeout(timer); reject(init.signal?.reason) }
      if (init.signal?.aborted) abort()
      else init.signal?.addEventListener('abort', abort, { once: true })
    })
  })
  assert.equal(await (await boundedRead('https://example.test', {}, 8)).text(), 'ok')
  assert.equal(attempts, 2)
  await assert.rejects(boundedRead('https://example.test', { signal: AbortSignal.abort() }, 8))
  await assert.rejects(boundedRead('https://example.test', { method: 'POST', signal: AbortSignal.abort() }, 8))
  assert.equal(attempts, 4)
})

test('a queued Health batch from another account is refused before any read or write', async () => {
  const client = { from() { assert.fail('unexpected database access') } }
  const result = await syncHealthDays(client as never, 'different-owner', [day])
  assert.ok(result.error)
})

test('a Health import conditions water updates on the value at write time and returns insert conflicts for retry', async () => {
  const next = { id: 'new', user_id: day.user_id, date: '2026-12-11', water_l: 2, kcal: 540 }
  const conflict = { code: '23505', message: 'Phone inserted this day first' }
  const calls: unknown[] = []
  const query = {
    select() { return this },
    eq(key: string, value: string) { assert.deepEqual([key, value], ['user_id', day.user_id]); return this },
    in(_: string, dates: string[]) { calls.push(dates); return this },
    data: [day], error: null,
    update(patch: object) { calls.push(patch); return this },
    lt(key: string, limit: number) { calls.push([key, limit]); return { error: null } },
    insert(rows: object[]) { calls.push(rows); return { error: conflict } },
  }
  const result = await syncHealthDays({ from: () => query } as never, day.user_id, [{ ...day, water_l: 3 }, next])
  assert.equal(result.error, conflict)
  assert.deepEqual(calls, [[day.date, next.date], { water_l: 3 }, [day.date], ['water_l', 3], [next]])
})
