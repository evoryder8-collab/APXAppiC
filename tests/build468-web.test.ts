import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import test from 'node:test'
import { createClient } from '@supabase/supabase-js'
import { boundedRead } from '../src/lib/boundedRead.ts'
import {
  isRetryableSyncError,
  nextPendingSyncOperation,
  syncBackoffDelayMs,
  syncHealthDays,
  syncOperationKeys,
} from '../src/lib/sync.ts'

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

test('active streaming storage uploads finish past 2 * timeoutMs while signed URLs and DB writes stay bounded', async t => {
  t.mock.method(globalThis, 'fetch', async (_: RequestInfo | URL, init?: RequestInit) => {
    const signal = init?.signal
    if (init?.body instanceof ReadableStream) {
      const reader = init.body.getReader()
      while (true) {
        const { done } = await reader.read()
        if (done) break
      }
      return new Response('{"Key":"apex-progress/x/photo.webp"}', { status: 200 })
    }
    return new Promise<Response>((resolve, reject) => {
      const timer = setTimeout(() => resolve(new Response('{}', { status: 200 })), 45)
      signal?.addEventListener('abort', () => { clearTimeout(timer); reject(signal.reason) }, { once: true })
    })
  })
  const slowStream = new ReadableStream<Uint8Array>({
    start(controller) {
      let chunks = 0
      const timer = setInterval(() => {
        controller.enqueue(new Uint8Array(16))
        if (++chunks === 5) {
          clearInterval(timer)
          controller.close()
        }
      }, 12)
    },
  })
  const uploaded = await boundedRead('https://example.test/storage/v1/object/apex-progress/x/photo.webp', {
    method: 'POST', body: slowStream,
  }, 15)
  assert.equal(uploaded.status, 200, 'an actively streaming storage upload finishes past 2 * timeoutMs')
  await assert.rejects(
    boundedRead('https://example.test/storage/v1/object/sign/apex-progress/x/photo.webp', { method: 'POST' }, 15),
    { name: 'AbortError' },
    'signed URL creation stays bounded',
  )
  await assert.rejects(
    boundedRead('https://example.test/rest/v1/daily_logs', { method: 'POST' }, 15),
    { name: 'AbortError' },
    'database writes stay bounded',
  )
})

test('boundedRead composes caller aborts without AbortSignal.any (Safari < 17.4 compatibility)', async t => {
  const originalAny = AbortSignal.any
  Object.defineProperty(AbortSignal, 'any', { value: undefined, configurable: true })
  try {
    t.mock.method(globalThis, 'fetch', async (_: RequestInfo | URL, init?: RequestInit) => {
      const signal = init?.signal
      return new Response(new ReadableStream({
        start(controller) {
          signal?.addEventListener('abort', () => controller.error(signal.reason), { once: true })
          controller.enqueue(new Uint8Array([91]))
        },
      }))
    })
    const caller = new AbortController()
    const response = await boundedRead('https://example.test/rest/v1/daily_logs', { signal: caller.signal }, 500)
    setTimeout(() => caller.abort(new DOMException('Caller aborted', 'AbortError')), 15)
    await assert.rejects(response.text(), { name: 'AbortError' })
  } finally {
    Object.defineProperty(AbortSignal, 'any', { value: originalAny, configurable: true })
  }
})

test('hung storage uploads time out while active slow uploads finish, and non-upload storage RPCs stay bounded', async () => {
  const server = createServer((req, res) => {
    const url = req.url ?? ''
    if (url.includes('/hung-photo.webp')) {
      // Consume the upload body completely, then hang forever without answering.
      req.resume()
      return
    }
    if (url.includes('/slow-photo.webp')) {
      req.resume()
      req.on('end', () => {
        res.writeHead(200, { 'content-type': 'application/json' })
        res.end('{"Key":"apex-progress/x/slow-photo.webp"}')
      })
      return
    }
    // createSignedUploadUrl / move / copy hang to verify they stay bounded.
    req.resume()
  })
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  assert.ok(address && typeof address === 'object')
  const base = `http://127.0.0.1:${address.port}`
  try {
    // Slow streaming upload (bytes keep arriving past 2 * timeoutMs) must complete.
    const slowBody = new ReadableStream<Uint8Array>({
      start(controller) {
        let sent = 0
        const timer = setInterval(() => {
          controller.enqueue(new Uint8Array(1024).fill(7))
          if (++sent === 6) {
            clearInterval(timer)
            controller.close()
          }
        }, 45)
      },
    })
    const ok = await boundedRead(`${base}/storage/v1/object/apex-progress/x/slow-photo.webp`, {
      method: 'POST',
      body: slowBody,
      // @ts-expect-error Node fetch streaming request body requires duplex
      duplex: 'half',
    }, 100)
    assert.equal(ok.status, 200, 'active slow upload must finish past 2 * timeoutMs')

    // Hung upload (server stops answering after body) must abort cleanly instead of hanging forever.
    const started = Date.now()
    await assert.rejects(
      Promise.race([
        boundedRead(`${base}/storage/v1/object/apex-progress/x/hung-photo.webp`, {
          method: 'POST',
          body: new Uint8Array(64),
        }, 80),
        new Promise<never>((_, reject) => setTimeout(() => reject(new Error('TEST_HUNG_FOREVER')), 800)),
      ]),
      { name: 'AbortError' },
      'hung upload must abort with AbortError instead of hanging forever',
    )
    assert.ok(Date.now() - started < 700)

    // createSignedUploadUrl (POST /object/upload/sign/), move, and copy are small JSON calls and must stay bounded.
    for (const path of [
      '/storage/v1/object/upload/sign/apex-progress/x/photo.webp',
      '/storage/v1/object/move',
      '/storage/v1/object/copy',
    ]) {
      await assert.rejects(
        Promise.race([
          boundedRead(`${base}${path}`, { method: 'POST', body: '{}' }, 60),
          new Promise<never>((_, reject) => setTimeout(() => reject(new Error('TEST_HUNG_FOREVER')), 600)),
        ]),
        { name: 'AbortError' },
        `${path} must remain bounded`,
      )
    }
  } finally {
    server.closeAllConnections()
    await new Promise<void>(resolve => server.close(() => resolve()))
  }
})

test('a failing historical Health import blocks only its own dates so today water saves flush immediately', () => {
  const healthImport = {
    id: 'import-1',
    ts: 1,
    table: 'daily_logs',
    type: 'upsert' as const,
    payload: [
      { id: 'log-nov-1', user_id: 'u1', date: '2026-11-01', kcal: 1900 },
      { id: 'log-nov-2', user_id: 'u1', date: '2026-11-02', kcal: 2000 },
    ],
  }
  const sameDaySave = {
    id: 'water-nov-2',
    ts: 2,
    table: 'daily_logs',
    type: 'upsert' as const,
    payload: { id: 'other-id-same-date', user_id: 'u1', date: '2026-11-02', water_l: 1.5 },
  }
  const todayWaterSave = {
    id: 'water-today',
    ts: 3,
    table: 'daily_logs',
    type: 'upsert' as const,
    payload: { id: 'log-today', user_id: 'u1', date: '2026-12-18', water_l: 0.25 },
  }
  const blocked = new Set(syncOperationKeys(healthImport))
  assert.ok(blocked.has('daily_logs:date:2026-11-01'), 'daily_logs keys must include calendar dates')
  assert.ok(blocked.has('daily_logs:date:2026-11-02'))
  const next = nextPendingSyncOperation(
    [healthImport, sameDaySave, todayWaterSave],
    new Set([healthImport.id]),
    blocked,
    new Set(),
  )
  assert.equal(next?.id, 'water-today', 'unrelated date water save must not wait behind failing historical import')
})

test('outage backoff keeps retrying across long outages while permanent DB refusals stop retrying', () => {
  assert.deepEqual([1, 2, 3, 4, 8].map(syncBackoffDelayMs), [5_000, 15_000, 30_000, 30_000, 30_000])
  assert.equal(isRetryableSyncError({ code: '57014', message: 'statement timeout' }), true)
  assert.equal(isRetryableSyncError({ code: '08006', message: 'connection failure' }), true)
  assert.equal(isRetryableSyncError({ status: 503, message: 'Service Unavailable' }), true)
  assert.equal(isRetryableSyncError({ code: '23503', message: 'foreign key constraint' }), false)
  assert.equal(isRetryableSyncError({ code: '42501', message: 'row-level security policy' }), false)
  assert.equal(isRetryableSyncError({ status: 400, message: 'Bad Request' }), true)
  for (const code of ['PGRST000', 'PGRST001', 'PGRST002', 'PGRST301', 'PGRST303', 'PGRST204', 'PGRST205']) {
    assert.equal(isRetryableSyncError({ code }), true, code)
  }
  assert.equal(isRetryableSyncError({ code: '22P02' }), false)
})
