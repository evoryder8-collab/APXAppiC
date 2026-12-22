import assert from 'node:assert/strict'
import { registerHooks } from 'node:module'
import { after, before, beforeEach, describe, test } from 'node:test'
import { setTimeout as pause } from 'node:timers/promises'

/* Runs the shipped edge functions with Deno, the Supabase client and the network replaced. */
type Handler = (request: Request) => Promise<Response>
const person = 'a0000000-0000-4000-8000-00000000000a'

describe('edge functions that cost money or use a shared free service', () => {
  const globals = globalThis as unknown as Record<string, unknown>
  const original = { fetch: globals.fetch, Deno: globals.Deno, error: console.error }
  let voice: Handler
  let geo: Handler
  let uses: Set<number>
  let limit: number
  let limitError: object | null
  let reservations: Record<string, unknown>[]
  let calls: string[]
  let provider: () => Promise<Response>

  const client = () => ({
    auth: { getUser: async () => ({ data: { user: { id: person } }, error: null }) },
    storage: { from: () => ({ download: async () => ({ data: null }), upload: async () => ({}) }) },
    rpc: async (name: string, parameters: Record<string, unknown>) => {
      assert.equal(name, 'reserve_function_use')
      reservations.push(parameters)
      if (limitError) return { data: null, error: limitError }
      if (uses.size >= limit) return { data: null, error: null }
      uses.add(reservations.length)
      return { data: reservations.length, error: null }
    },
    from: (table: string) => ({
      select: () => ({ eq: () => ({ limit: async () => ({ data: [{ id: 1 }] }) }) }),
      insert: async () => ({}),
      delete: () => ({
        eq: async (_column: string, id: number) => {
          assert.equal(table, 'function_uses')
          uses.delete(id)
          return {}
        },
      }),
    }),
  })

  before(async () => {
    const hooks = registerHooks({
      resolve: (specifier, context, next) => specifier.startsWith('jsr:@supabase/supabase-js')
        ? { url: 'data:text/javascript,export const createClient = (...options) => globalThis.edgeTestClient(...options)', shortCircuit: true }
        : next(specifier, context),
    })
    const load = async (path: string) => {
      let handler: Handler | undefined
      globals.Deno = { env: { get: () => 'https://server.invalid' }, serve: (served: Handler) => { handler = served } }
      await import(path)
      return handler!
    }
    globals.edgeTestClient = client
    voice = await load('../supabase/functions/workout-voice/index.ts')
    geo = await load('../supabase/functions/orbit-geo/index.ts')
    hooks.deregister()
    globals.fetch = async (url: string) => {
      calls.push(new URL(url).hostname)
      return provider()
    }
    console.error = () => {}
  })
  after(() => {
    globals.fetch = original.fetch
    globals.Deno = original.Deno
    console.error = original.error
    delete globals.edgeTestClient
  })
  beforeEach(() => {
    uses = new Set()
    limit = 100
    limitError = null
    reservations = []
    calls = []
    provider = async () => new Response(new Uint8Array([1]))
  })

  const post = (handler: Handler, body: object) => handler(new Request('https://server.invalid/', {
    method: 'POST', headers: { Authorization: 'Bearer token' }, body: JSON.stringify(body),
  }))
  const speak = (index = 0) => post(voice, { name: 'Squat', spoken: `Squat ${index}`, language: 'en' })
  const search = (query = 'Zurich') => post(geo, { operation: 'geocode', payload: { query } })

  test('a thousand voice requests at once pay for the daily limit and no more', async () => {
    // Slow enough that every request is under way before the first voice is ready.
    provider = async () => { await pause(2_000); return new Response(new Uint8Array([1])) }
    const answers = await Promise.all(Array.from({ length: 1_000 }, (_, index) => speak(index)))
    assert.equal(calls.length, 100)
    assert.equal(answers.filter((answer) => answer.status === 200).length, 100)
    assert.equal(answers.filter((answer) => answer.status === 429).length, 900)
    assert.deepEqual(reservations[0], {
      p_user_id: person, p_feature: 'workout-voice', p_per_minute: null, p_per_day: 100, p_everyone_per_day: 400,
    })
  })

  test('a voice request costs nothing when the limit cannot be checked', async () => {
    limitError = { message: 'timeout' }
    assert.equal((await speak()).status, 503)
    assert.deepEqual(calls, [])
  })

  test('a failed voice call gives the use back', async () => {
    provider = async () => new Response('busy', { status: 500 })
    assert.equal((await speak()).status, 502)
    provider = async () => { throw new TypeError('no connection') }
    assert.equal((await speak()).status, 502)
    assert.equal(calls.length, 2)
    assert.equal(uses.size, 0)
  })

  test('the map search answers normally below the limit and says why above it', async () => {
    provider = async () => Response.json([{ display_name: 'Zurich' }])
    limit = 1
    const first = await search()
    assert.equal(first.status, 200)
    assert.deepEqual(await first.json(), [{ display_name: 'Zurich' }])
    const second = await search()
    assert.equal(second.status, 429)
    assert.equal(second.headers.get('access-control-allow-origin'), '*')
    assert.match((await second.json()).error, /Too many map requests/)
    assert.deepEqual(calls, ['nominatim.openstreetmap.org'])
    const route = await post(geo, { operation: 'route', payload: { waypoints: [{ lat: 47, lng: 8 }, { lat: 47.1, lng: 8 }] } })
    assert.equal(route.status, 429)
    assert.equal(calls.length, 1)
  })

  test('a query too short to search uses nothing, and an unreadable limit stops the search', async () => {
    assert.deepEqual(await (await search('Zu')).json(), [])
    assert.equal(reservations.length, 0)
    limitError = { message: 'timeout' }
    assert.equal((await search()).status, 503)
    assert.deepEqual(calls, [])
  })
})
