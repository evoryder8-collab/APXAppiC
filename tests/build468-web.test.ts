import assert from 'node:assert/strict'
import test from 'node:test'
import { createClient } from '@supabase/supabase-js'
import { boundedRead } from '../src/lib/boundedRead.ts'
import { syncHealthDays } from '../src/lib/sync.ts'

function afterSignal(signal: AbortSignal): Promise<never> {
  return new Promise((_, reject) => {
    signal.addEventListener('abort', () => reject(signal.reason), { once: true })
  })
}

test('a slow response can finish even when downloading takes several header deadlines', async t => {
  t.mock.method(globalThis, 'fetch', async (_: string, { signal }: { signal: AbortSignal }) =>
    new Response(new ReadableStream({
      start(controller) {
        signal.addEventListener('abort', () => controller.error(signal.reason), { once: true })
        let sent = 0
        const timer = setInterval(() => {
          if (!signal.aborted) controller.enqueue(new Uint8Array([65]))
          if (++sent === 7 || signal.aborted) {
            clearInterval(timer)
            if (!signal.aborted) controller.close()
          }
        }, 15)
      },
    })))
  assert.equal(await (await boundedRead('https://example.test', {}, 30)).text(), 'AAAAAAA')
})

test('one slow first byte gets a longer second chance, Supabase never multiplies a stalled read', async t => {
  let calls = 0
  t.mock.method(globalThis, 'fetch', async (_: string, { signal }: { signal: AbortSignal }) => {
    calls++
    if (calls > 2) return afterSignal(signal)
    return Promise.race([afterSignal(signal), new Promise<Response>(resolve => setTimeout(() => resolve(new Response('[]')), 80))])
  })
  const client = createClient('https://example.test', 'anon', {
    accessToken: async () => 'synthetic', global: { fetch: (url, init) => boundedRead(url, init, 60) },
  })
  assert.deepEqual((await client.from('meals').select()).data, [])
  assert.equal(calls, 2)
  assert.ok((await client.from('meals').select()).error)
  assert.equal(calls, 4)
})

test('an unanswered write releases the queue without resending the request', async t => {
  let calls = 0
  t.mock.method(globalThis, 'fetch', async (_: string, { signal }: { signal: AbortSignal }) => {
    calls++
    return signal ? afterSignal(signal) : new Response('late')
  })
  await assert.rejects(boundedRead('https://example.test', { method: 'POST' }, 10), { name: 'AbortError' })
  assert.equal(calls, 1)
})

test('an empty Chromium stream on a successful bodyless write is acknowledged', async t => {
  const response = new Response('')
  Object.defineProperty(response, 'status', { value: 204 })
  t.mock.method(globalThis, 'fetch', async () => response)
  assert.equal(await boundedRead('https://example.test', { method: 'PATCH' }), response)
})

test('identical Health values share one guarded write per value and account', async () => {
  const days = Array.from({ length: 28 }, (_, i) => ({
    user_id: 'user', date: '2026-12-' + String(i + 1).padStart(2, '0'), kcal: 1700 + i % 7, protein_g: 90,
  }))
  const writes: number[] = []
  const guard: string[] = []
  const query = {
    select() { return this },
    eq(key: string, value: string) { assert.deepEqual([key, value], ['user_id', 'user']); return this },
    in(_: string, dates: string[]) { writes.push(dates.length); return this },
    data: days.map(day => ({ date: day.date })), error: null,
    update() { return this },
    is(key: string, value: unknown) { assert.equal(value, null); guard.push(key); return this },
  }
  const result = await syncHealthDays({ from: () => query } as never, 'user', days)
  assert.equal(result.error, null)
  assert.deepEqual(writes, [28, ...Array(7).fill(4)])
  assert.deepEqual(guard, Array(7).fill(['kcal', 'protein_g']).flat())
})
