import { createRoot } from 'react-dom/client'
import { AppStoreProvider, useStore } from '../../src/store/AppStore'
import type { MealPlan } from '../../src/lib/cookbook/types'
import { supabase } from '../../src/lib/supabase'

// Two accounts on one browser. Only the auth events, realtime and HTTP are synthetic: the provider, the
// session-bound client, localStorage and the merge with the real cookbook are the ones people use.
const session = (id: string) => ({ user: { id }, access_token: `token-${id}` })
const signedIn = sessionStorage.account ?? '00000000-0000-4000-8000-00000000000a'
let announce: (event: string, next: object | null) => void
Object.assign(supabase!.auth, {
  getSession: async () => ({ data: { session: session(signedIn) } }),
  signOut: async () => ({}),
  onAuthStateChange(callback: typeof announce) {
    announce = callback
    return { data: { subscription: { unsubscribe() {} } } }
  },
})
Object.assign(supabase!, { channel: () => ({ on() { return this }, subscribe() {} }), removeChannel() {} })

type Row = { id: string; revision: number; plan: MealPlan }
const plans = (): Record<string, Row> => JSON.parse(sessionStorage.plans ?? '{}')
const keep = (owner: string, row: Row) => { sessionStorage.plans = JSON.stringify({ ...plans(), [owner]: row }) }
window.fetch = async (url, init) => {
  const name = new URL(String(url)).pathname.split('/').at(-1)
  const owner = new Headers(init?.headers).get('authorization')!.replace('Bearer token-', '')
  if (name === 'get_my_app_access') return Response.json([{ user_id: owner, state: 'granted', expires_at: null,
    entitlement_updated_at: null, server_now: new Date().toISOString(), sponsored_seat_active: false,
    minimum_build: 0, update_required: false, web_beta_codes_enabled: false }])
  if (name === 'profile') return Response.json([{ id: owner, user_id: owner, persona: 'custom', seed_version: 9999,
    sex: 'female', weight_kg: 63, height_cm: 168, birthdate: '1992-04-02', activity_level: 'moderate',
    goal: 'maintain', profile_kind: 'standard', calibration_k: 1, calibration_history: [],
    baseline_date: '2026-12-14', training_time: '08:00' }])
  if (sessionStorage.down && /meal_plan/.test(name!)) throw new TypeError('Failed to fetch')
  const row = plans()[owner]
  if (name === 'meal_plans') return Response.json(row ? [row] : [])
  if (name === 'meal_plan_my_access') return Response.json({ allowed: true, paid_only: false })
  if (name === 'save_meal_plan') {
    const { p_id, p_revision, p_plan } = JSON.parse(String(init?.body))
    const accepted = row ? row.id === p_id && row.revision === p_revision : true
    if (accepted) keep(owner, { id: p_id, revision: (row?.revision ?? 0) + 1, plan: p_plan })
    return Response.json({ accepted, row: plans()[owner] })
  }
  return Response.json([])
}

function Probe() {
  const store = useStore()
  window.fixture = {
    ready: store.accountLoaded,
    mealPlan: store.mealPlan,
    syncStatus: store.syncStatus,
    change: (change: Partial<MealPlan>) => store.changeMealPlan((plan) => ({ ...plan, ...change }) as MealPlan),
    server: () => plans(),
    otherDevice: (owner: string, change: Partial<MealPlan>) =>
      keep(owner, { ...plans()[owner], revision: plans()[owner].revision + 1, plan: { ...plans()[owner].plan, ...change } }),
    signIn: (owner: string) => { sessionStorage.account = owner; announce('SIGNED_IN', session(owner)) },
    signOut: () => store.signOut(),
  }
  return null
}
createRoot(document.body).render(<AppStoreProvider><Probe /></AppStoreProvider>)
