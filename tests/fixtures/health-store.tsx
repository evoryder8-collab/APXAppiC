import { createRoot } from 'react-dom/client'
import { AppStoreProvider, useStore } from '../../src/store/AppStore'
import { editWebDrinks } from '../../src/lib/dayHydration'
import { loadQueue } from '../../src/lib/local'
import { supabase } from '../../src/lib/supabase'

// Only the auth event source, realtime and HTTP service are synthetic. Keep
// the provider, session-bound client, drink mutation and localStorage intact.
const user_id = '00000000-0000-4000-8000-000000000001'
const date = '2026-12-15'
const day = { id: 'phone', user_id, date }
const session = { user: { id: user_id }, access_token: 'initial' }
let refresh: (event: string, session: object) => void
Object.assign(supabase!.auth, {
  getSession: async () => ({ data: { session } }),
  onAuthStateChange(callback: typeof refresh) {
    refresh = callback
    return { data: { subscription: { unsubscribe() {} } } }
  },
})
Object.assign(supabase!, {
  channel: () => ({ on() { return this }, subscribe() {} }),
  removeChannel() {},
})

const rows = JSON.parse(sessionStorage.rows ?? JSON.stringify([{ ...day, water_l: 0.25 }]))
const attempts: { ms: number; token: string | null }[] = []
const writes: object[] = []
let start = Date.now()
let failure = ''
let failUntil = 0
let latency = 0
let refreshed = false
window.fetch = async (url, init) => {
  const { pathname, searchParams } = new URL(String(url))
  const table = pathname.split('/').at(-1)
  const token = new Headers(init?.headers).get('authorization')
  if (token === 'Bearer refreshed') refreshed = true
  if (table === 'get_my_app_access') return Response.json([{ user_id, state: 'granted', expires_at: null,
    entitlement_updated_at: null, server_now: new Date().toISOString(), sponsored_seat_active: false,
    minimum_build: 0, update_required: false, web_beta_codes_enabled: false }])
  if (table === 'profile') return Response.json([{ id: user_id, user_id, persona: 'custom', seed_version: 9999,
    sex: 'female', weight_kg: 63, height_cm: 168, birthdate: '1992-04-02', activity_level: 'moderate',
    goal: 'maintain', profile_kind: 'standard', calibration_k: 1, calibration_history: [],
    baseline_date: '2026-12-14', training_time: '08:00' }])
  if (table !== 'daily_logs') return Response.json([])
  const ms = Date.now() - start
  if (init?.method === 'GET') {
    if (searchParams.has('date')) attempts.push({ ms, token })
    return Response.json(rows)
  }
  const body = JSON.parse(String(init?.body))
  if (init?.method === 'PATCH') {
    if (latency && token !== 'Bearer refreshed') await new Promise(resolve => setTimeout(resolve, latency))
    if (ms < failUntil && token !== 'Bearer refreshed') {
      const status = failure === 'PGRST002' ? 503 : failure === 'PGRST301' ? 401 : 400
      const message = failure === '42P01' ? 'Table missing from schema cache' : 'refused'
      return Response.json({ code: failure, message }, { status })
    }
    for (const row of rows) {
      if (!searchParams.get('date')?.includes(row.date)) continue
      if (body.water_l != null && row.water_l >= body.water_l) continue
      if (body.kcal != null && row.kcal != null) continue
      Object.assign(row, body)
    }
  } else {
    for (const change of [body].flat()) {
      const row = rows.find(item => item.date === change.date)
      if (row) Object.assign(row, change)
      else rows.push(change)
    }
  }
  if (body.water_l != null || body.kcal != null || Array.isArray(body)) writes.push(body)
  sessionStorage.rows = JSON.stringify(rows)
  return new Response(null, { status: 204 })
}

function Probe() {
  const store = useStore()
  window.fixture = {
    ready: store.dailyLogsReady,
    attempts, writes, rows,
    refreshed: () => refreshed,
    queue: () => loadQueue(user_id),
    refresh: () => refresh('TOKEN_REFRESHED', { ...session, access_token: 'refreshed' }),
    begin(code: string, duration = Infinity, historical = false, delay = 0) {
      failure = code
      failUntil = duration
      latency = delay
      start = Date.now()
      const batch = [{ ...day, id: 'browser', water_l: 1.5, kcal: 1250 }]
      if (historical) batch.push({ ...batch[0], id: 'older', date: '2026-12-14' })
      store.bulkUpsert('daily_logs', batch)
    },
    drink: (totalML: number, on = date) => store.commitOwnerBoundMutation(user_id,
      data => editWebDrinks(data, user_id, on, { totalML })),
  }
  return null
}
createRoot(document.body).render(<AppStoreProvider><Probe /></AppStoreProvider>)
