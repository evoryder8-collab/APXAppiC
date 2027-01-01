import test from 'node:test'
import assert from 'node:assert/strict'
import {
  dailyActivityUpdate,
  dedupeUpsertRows,
  enqueuePendingSyncOperation,
  hasPendingSyncForRecord,
  mergePendingSyncOperations,
  nextPendingSyncOperation,
  normalizeDailyLogIntegers,
  normalizeSyncPayload,
  normalizeSyncRecord,
  replayPendingList,
  replayPendingSingleton,
  syncGroupFailureBlockKeys,
  syncFailureBlockKeys,
  syncOperationConflicts,
  syncOperationKeys,
  upsertConflictTarget,
  isUnsendableUpsertBatch,
  mergeSettingsAddons,
  settingsAddonChanges,
  rowChanges,
  saveChangedColumns,
} from '../src/lib/sync.ts'
import { readdirSync, readFileSync } from 'node:fs'
import { separateWatchRecordings, watchSeparations } from '../src/lib/wearableWorkoutLinking.ts'

test('a newer edit never replaces the operation currently in flight', () => {
  const queued = [
    { id: 'blocked', ts: 1, table: 'programs', type: 'upsert' as const, payload: { id: 'program' } },
    { id: 'sending', ts: 2, table: 'workout_sessions', type: 'upsert' as const, payload: { id: 'session', notes: 'old' } },
  ]
  const next = enqueuePendingSyncOperation(
    queued,
    { table: 'workout_sessions', type: 'upsert', payload: { id: 'session', notes: 'new' } },
    { id: 'new-intent', ts: 3, inFlightId: 'sending' },
  )

  assert.deepEqual(next.map((operation) => operation.id), ['blocked', 'sending', 'new-intent'])
  assert.deepEqual(next.at(-1)?.payload, { id: 'session', notes: 'new' })
  assert.equal(next.filter((operation) => operation.id !== 'sending').some((operation) => (
    !Array.isArray(operation.payload) && operation.payload.notes === 'new'
  )), true)
})

test('daily shadow telemetry coalesces offline retries without replacing an in-flight payload', () => {
  const key = 'fitness-brain-shadow:2026-08-31:web:2'
  const first = enqueuePendingSyncOperation([], {
    table: 'fitness_brain_shadow_observations',
    type: 'rpc',
    rpc_function: 'record_fitness_brain_shadow_observation',
    dedupe_key: key,
    payload: { p_shadow_overall_band: 'capable' },
  }, { id: 'first', ts: 1 })
  const coalesced = enqueuePendingSyncOperation(first, {
    table: 'fitness_brain_shadow_observations',
    type: 'rpc',
    rpc_function: 'record_fitness_brain_shadow_observation',
    dedupe_key: key,
    payload: { p_shadow_overall_band: 'strong' },
  }, { id: 'second', ts: 2 })

  assert.equal(coalesced.length, 1)
  assert.equal(coalesced[0].id, 'second')
  assert.deepEqual(coalesced[0].payload, { p_shadow_overall_band: 'strong' })

  const whileSending = enqueuePendingSyncOperation(coalesced, {
    table: 'fitness_brain_shadow_observations',
    type: 'rpc',
    rpc_function: 'record_fitness_brain_shadow_observation',
    dedupe_key: key,
    payload: { p_shadow_overall_band: 'exceptional' },
  }, { id: 'third', ts: 3, inFlightId: 'second' })
  assert.deepEqual(whileSending.map((operation) => operation.id), ['second', 'third'])
})

test('queue compaction respects a later delete instead of reviving stale order', () => {
  const next = enqueuePendingSyncOperation([
    { id: 'upsert', ts: 1, table: 'workout_logs', type: 'upsert', payload: { id: 'set' } },
    { id: 'delete', ts: 2, table: 'workout_logs', type: 'delete', payload: { id: 'set' } },
  ], {
    table: 'workout_logs', type: 'upsert', payload: { id: 'set', reps: 12 },
  }, { id: 'restore', ts: 3 })

  assert.deepEqual(next.map((operation) => operation.id), ['upsert', 'delete', 'restore'])
})

test('tail coalescing never erases a training transaction boundary', () => {
  const ordinary = [{
    id: 'settings', ts: 1, table: 'settings', type: 'upsert' as const,
    payload: { user_id: 'user', addons: { weight_unit: 'kg' } },
  }]
  const pending = enqueuePendingSyncOperation(ordinary, {
    table: 'settings', type: 'upsert', sync_group: 'training:user:2',
    payload: { user_id: 'user', addons: { training_induction_pending_day_ids: ['day'] } },
  }, { id: 'pending', ts: 2 })
  assert.deepEqual(pending.map((operation) => operation.id), ['settings', 'pending'])
  assert.equal(pending[0].sync_group, undefined)
  assert.equal(pending[1].sync_group, 'training:user:2')

  const laterOrdinary = enqueuePendingSyncOperation(pending, {
    table: 'settings', type: 'upsert',
    payload: { user_id: 'user', addons: { weight_unit: 'lb' } },
  }, { id: 'ordinary', ts: 3 })
  assert.deepEqual(laterOrdinary.map((operation) => operation.id), ['settings', 'pending', 'ordinary'])
  assert.equal(laterOrdinary[1].sync_group, 'training:user:2')
  assert.equal(laterOrdinary[2].sync_group, undefined)
})

test('training rebuild keeps the pending settings barrier ahead of rows and the final marker behind them', () => {
  let queue = enqueuePendingSyncOperation([], {
    table: 'settings', type: 'upsert', payload: { user_id: 'user', addons: { training_induction_pending_day_ids: ['day-v2'] } },
  }, { id: 'pending-settings', ts: 1 })
  queue = enqueuePendingSyncOperation(queue, {
    table: 'programs', type: 'upsert', payload: [{ id: 'program' }],
  }, { id: 'programs', ts: 2 })
  queue = enqueuePendingSyncOperation(queue, {
    table: 'program_days', type: 'upsert', payload: [{ id: 'day-v2' }],
  }, { id: 'days', ts: 3 })
  queue = enqueuePendingSyncOperation(queue, {
    table: 'exercises', type: 'upsert', payload: [{ id: 'exercise-v2' }],
  }, { id: 'exercises', ts: 4 })
  queue = enqueuePendingSyncOperation(queue, {
    table: 'settings', type: 'upsert', payload: { user_id: 'user', addons: { training_induction: { generation_revision: 2 } } },
  }, { id: 'final-settings', ts: 5 })

  assert.deepEqual(queue.map((operation) => operation.id), [
    'pending-settings', 'programs', 'days', 'exercises', 'final-settings',
  ])
})

test('a failed training-plan group blocks its final marker without blocking unrelated records', () => {
  const group = 'training-plan:user:2'
  const queue = [
    { id: 'pending', ts: 1, sync_group: group, table: 'settings', type: 'upsert' as const, payload: { user_id: 'user' } },
    { id: 'days', ts: 2, sync_group: group, table: 'program_days', type: 'upsert' as const, payload: [{ id: 'day', user_id: 'user' }] },
    { id: 'final', ts: 3, sync_group: group, table: 'settings', type: 'upsert' as const, payload: { user_id: 'user' } },
    {
      id: 'ordinary-settings', ts: 4, table: 'settings', type: 'upsert' as const,
      payload: { user_id: 'user', addons: { training_induction: { generation_revision: 2 } } },
    },
    { id: 'meal', ts: 5, table: 'meals', type: 'upsert' as const, payload: { id: 'meal' } },
  ]
  const attempted = new Set(['pending', 'days'])
  const failedGroups = new Set([group])
  const blockedKeys = new Set(syncGroupFailureBlockKeys(queue[1]))

  assert.equal(
    nextPendingSyncOperation(queue, attempted, blockedKeys, failedGroups)?.id,
    'meal',
  )
  attempted.add('meal')
  assert.equal(nextPendingSyncOperation(queue, attempted, blockedKeys, failedGroups), undefined)
})

test('a later plan group cannot upload rows ahead of its blocked pending marker', () => {
  const failedGroup = 'training-plan:user:1'
  const laterGroup = 'training-plan:user:2'
  const queue = [
    { id: 'a-pending', ts: 1, sync_group: failedGroup, table: 'settings', type: 'upsert' as const, payload: { user_id: 'user' } },
    { id: 'a-days', ts: 2, sync_group: failedGroup, table: 'program_days', type: 'upsert' as const, payload: [{ id: 'day-a', user_id: 'user' }] },
    { id: 'b-pending', ts: 3, sync_group: laterGroup, table: 'settings', type: 'upsert' as const, payload: { user_id: 'user' } },
    { id: 'b-programs', ts: 4, sync_group: laterGroup, table: 'programs', type: 'upsert' as const, payload: [{ id: 'program-b', user_id: 'user' }] },
    { id: 'b-days', ts: 5, sync_group: laterGroup, table: 'program_days', type: 'upsert' as const, payload: [{ id: 'day-b', user_id: 'user' }] },
    { id: 'b-final', ts: 6, sync_group: laterGroup, table: 'settings', type: 'upsert' as const, payload: { user_id: 'user' } },
    { id: 'meal', ts: 7, table: 'meals', type: 'upsert' as const, payload: { id: 'meal', user_id: 'user' } },
  ]
  const attempted = new Set(['a-pending', 'a-days'])
  const blockedKeys = new Set(syncGroupFailureBlockKeys(queue[1]))
  const blockedGroups = new Set([failedGroup])

  assert.equal(
    nextPendingSyncOperation(queue, attempted, blockedKeys, blockedGroups)?.id,
    'meal',
  )
  attempted.add('meal')
  assert.equal(nextPendingSyncOperation(queue, attempted, blockedKeys, blockedGroups), undefined)
})

test('an external table failure cannot let a later settings snapshot cross a plan barrier', () => {
  const group = 'training-plan:user:2'
  const queue = [
    { id: 'old-programs', ts: 1, table: 'programs', type: 'upsert' as const, payload: [{ id: 'old-program', user_id: 'user' }] },
    { id: 'pending', ts: 2, sync_group: group, table: 'settings', type: 'upsert' as const, payload: { user_id: 'user' } },
    { id: 'programs', ts: 3, sync_group: group, table: 'programs', type: 'upsert' as const, payload: [{ id: 'program', user_id: 'user' }] },
    { id: 'days', ts: 4, sync_group: group, table: 'program_days', type: 'upsert' as const, payload: [{ id: 'day', user_id: 'user' }] },
    { id: 'final', ts: 5, sync_group: group, table: 'settings', type: 'upsert' as const, payload: { user_id: 'user' } },
    {
      id: 'later-settings', ts: 6, table: 'settings', type: 'upsert' as const,
      payload: { user_id: 'user', addons: { training_induction: { generation_revision: 2 } } },
    },
    { id: 'meal', ts: 7, table: 'meals', type: 'upsert' as const, payload: { id: 'meal', user_id: 'user' } },
  ]
  const attempted = new Set(['old-programs', 'pending'])
  const blockedKeys = new Set(syncFailureBlockKeys(queue[0]))

  assert.equal(
    nextPendingSyncOperation(queue, attempted, blockedKeys, new Set())?.id,
    'meal',
  )
  attempted.add('meal')
  assert.equal(nextPendingSyncOperation(queue, attempted, blockedKeys, new Set()), undefined)
})

test('a failed workout set batch blocks later deletes until the replacement retries', () => {
  const failedBatch = {
    table: 'workout_logs',
    type: 'upsert' as const,
    payload: [{ id: 'replacement-1' }, { id: 'replacement-2' }],
  }
  const blocked = new Set(syncFailureBlockKeys(failedBatch))
  assert.equal(syncOperationConflicts({
    table: 'workout_logs', type: 'delete', payload: { id: 'old-set' },
  }, blocked), true)
})

test('hydration retains operations acknowledged while a server snapshot was in flight', () => {
  const before = [
    { id: 'meal-write', ts: 1, table: 'workout_sessions', type: 'upsert' as const, payload: { id: 'future-session' } },
  ]
  assert.deepEqual(mergePendingSyncOperations(before, []), before)
})

test('RPG snapshots reconcile legacy ids through their per-user date key', () => {
  assert.equal(upsertConflictTarget('rpg_snapshots'), 'user_id,date')
})

test('supplement logs use the production composite conflict key', () => {
  assert.equal(upsertConflictTarget('supplement_logs'), 'user_id,date,supplement_id')
})

test('supplement import batches deduplicate composite keys before network replay', () => {
  const rows = dedupeUpsertRows('supplement_logs', [
    { id: 'first-id', user_id: 'user', date: '2026-08-21', supplement_id: 'taurine', taken: false },
    { id: 'second-id', user_id: 'user', date: '2026-08-21', supplement_id: 'taurine', taken: true },
    { id: 'third-id', user_id: 'user', date: '2026-08-21', supplement_id: 'zinc', taken: true },
  ])

  assert.deepEqual(rows, [
    { id: 'second-id', user_id: 'user', date: '2026-08-21', supplement_id: 'taurine', taken: true },
    { id: 'third-id', user_id: 'user', date: '2026-08-21', supplement_id: 'zinc', taken: true },
  ])
})

test('ordinary queued writes retain primary-key upsert behavior', () => {
  assert.equal(upsertConflictTarget('profile'), undefined)
  assert.equal(upsertConflictTarget('workout_logs'), undefined)
})

test('daily log writes round structured decimal macros to database integers', () => {
  const row = normalizeDailyLogIntegers({
    kcal: 1674.6,
    protein_g: 102.4,
    carbs_g: 195.6,
    fat_g: 43,
    manual_kcal: null,
    manual_protein_g: '155.5',
  })

  assert.deepEqual(row, {
    kcal: 1675,
    protein_g: 102,
    carbs_g: 196,
    fat_g: 43,
    manual_kcal: null,
    manual_protein_g: 156,
  })
})

test('shared sync normalization protects daily logs without mutating precise meal records', () => {
  const summary = normalizeSyncRecord('daily_logs', { carbs_g: 195.6 })
  const meal = normalizeSyncRecord('logged_meals', { total_carbs_g: 195.6 })

  assert.equal(summary.carbs_g, 196)
  assert.equal(meal.total_carbs_g, 195.6)
})

test('legacy offline batches are repaired before replay', () => {
  const payload = normalizeSyncPayload('daily_logs', [
    { id: 'today', carbs_g: 195.6, protein_g: 102.4 },
    { id: 'yesterday', carbs_g: null, protein_g: 154.8 },
  ])

  assert.deepEqual(payload, [
    { id: 'today', carbs_g: 196, protein_g: 102 },
    { id: 'yesterday', carbs_g: null, protein_g: 155 },
  ])
})

test('legacy Orbit imported activity ids are repaired before Supabase replay', () => {
  const repaired = normalizeSyncRecord('imported_activities', {
    id: 'orbit-d4c3a069-9bb5-42c7-83f8-6b6f880d50b9',
    user_id: '00000000-0000-4000-8000-000000000001',
    date: '2026-08-17',
    source: 'APEX Orbit',
    activity: 'APEX Orbit: easy',
  })

  assert.match(repaired.id, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i)
})

test('measured BMR remains compatible with the existing profile schema', () => {
  const profile = normalizeSyncRecord('profile', {
    id: 'profile-id',
    user_id: 'user-id',
    weight_kg: 78,
    custom_bmr: 1840,
    custom_bmr_source: 'indirect_calorimetry',
  })

  assert.deepEqual(profile, {
    id: 'profile-id',
    user_id: 'user-id',
    weight_kg: 78,
  })
})

test('fresh server reads replay queued upserts and deletes without hiding offline edits', () => {
  const rows = replayPendingList('daily_logs', [
    { id: 'remote-kept', user_id: 'user', water_l: 1 },
    { id: 'remote-deleted', user_id: 'user', water_l: 2 },
  ], [
    { table: 'daily_logs', type: 'delete', payload: { id: 'remote-deleted' } },
    { table: 'daily_logs', type: 'upsert', payload: { id: 'local-new', user_id: 'user', water_l: 3 } },
    { table: 'daily_logs', type: 'upsert', payload: { id: 'remote-kept', user_id: 'user', water_l: 4 } },
  ])

  assert.deepEqual(rows, [
    { id: 'remote-kept', user_id: 'user', water_l: 4 },
    { id: 'local-new', user_id: 'user', water_l: 3 },
  ])
})

test('queued singleton settings remain authoritative during reconnect hydration', () => {
  const settings = replayPendingSingleton('settings', { id: 'settings', user_id: 'user', language: 'en' }, [
    { table: 'settings', type: 'upsert', payload: { id: 'settings', user_id: 'user', language: 'ro' } },
  ])
  assert.deepEqual(settings, { id: 'settings', user_id: 'user', language: 'ro' })
})

test('realtime conflict guard detects records inside ordinary and bulk queue payloads', () => {
  const operations = [
    { table: 'meals', type: 'upsert' as const, payload: [{ id: 'meal-1' }, { id: 'meal-2' }] },
  ]
  assert.equal(hasPendingSyncForRecord(operations, 'meals', 'meal-2'), true)
  assert.equal(hasPendingSyncForRecord(operations, 'meals', 'meal-3'), false)
  assert.equal(hasPendingSyncForRecord(operations, 'supplements', 'meal-2'), false)
})

test('a failed record blocks only later writes for the same queued entity', () => {
  const failed = { table: 'meals', type: 'upsert' as const, payload: { id: 'meal-1' } }
  const blocked = new Set(syncOperationKeys(failed))
  assert.equal(syncOperationConflicts({ table: 'meals', type: 'delete', payload: { id: 'meal-1' } }, blocked), true)
  assert.equal(syncOperationConflicts({ table: 'meals', type: 'upsert', payload: { id: 'meal-2' } }, blocked), false)
  assert.equal(syncOperationConflicts({ table: 'daily_logs', type: 'upsert', payload: { id: 'meal-1' } }, blocked), false)
})

test('daily logs reconcile on the per-day key the server and the iPhone app use', () => {
  assert.equal(upsertConflictTarget('daily_logs'), 'user_id,date')
})

test('a queued batch that names one row twice is discarded, not re-sent or trimmed', () => {
  const row = { id: 'exercise-1', name: 'Front Lunge' }
  assert.equal(isUnsendableUpsertBatch({ table: 'exercises', type: 'upsert', payload: [row, { ...row, name: 'Old' }] }), true)
  assert.equal(isUnsendableUpsertBatch({ table: 'exercises', type: 'upsert', payload: [row, { id: 'exercise-2' }] }), false)
  assert.equal(isUnsendableUpsertBatch({ table: 'exercises', type: 'upsert', payload: row }), false)
  assert.equal(isUnsendableUpsertBatch({ table: 'exercises', type: 'delete', payload: [row, row] }), false)
})

test('a settings save from a stale tab keeps every add-on key the website did not change', () => {
  // The tab loaded before the iPhone separated a recording, kept a goal history and switched units.
  const separation = { 'hk-1': ['workout-1'] }
  const history = [{ until: '2026-12-01', goals: { targets: { kcal: 2100 } } }]
  const cached = { water_goal_ml: 2500, units: 'metric', reminder: { at: '08:00' }, retired: true }
  const edited = { ...cached, water_goal_ml: 3000, reminder: { at: '09:00' } }
  delete (edited as Record<string, unknown>).retired
  const server = { water_goal_ml: 2500, units: 'imperial', reminder: { at: '08:00' }, retired: true,
    separated_watch_recordings: separation, score_goal_history: history }
  const changed = settingsAddonChanges(cached, edited)
  assert.deepEqual([...changed].sort(), ['reminder', 'retired', 'water_goal_ml'])
  assert.deepEqual(mergeSettingsAddons(server, edited, changed), {
    water_goal_ml: 3000, units: 'imperial', reminder: { at: '09:00' },
    separated_watch_recordings: separation, score_goal_history: history,
  })
  // A save that changes no add-on leaves the server's add-ons as they are.
  assert.deepEqual(settingsAddonChanges(cached, { ...cached }), [])
  assert.deepEqual(mergeSettingsAddons(server, cached, []), server)
})

test('a stale tab that separates a recording keeps the "Not this workout" the iPhone saved since', () => {
  const owner = 'u'
  const recording = (id: string) => ({ id, user_id: owner, date: '2026-12-09', healthkit_workout_id: `HK-${id}`, apex_workout_session_id: null })
  // 1. A tab loads on Monday.
  const monday = { interface_mode: 'advanced' }
  // 2. On Tuesday the person taps "Not this workout" on the iPhone, for recording A and workout s1.
  const server = { ...monday, separated_watch_recordings: { 'hk-a': ['s1'] } }
  // 3. The tab misses that change. 4. On Wednesday the person separates recording B from workout s2 in that tab.
  const tab = separateWatchRecordings({ workout_sessions: [], workout_logs: [], exercises: [],
    imported_activities: [recording('a'), recording('b')], settings: { user_id: owner, addons: monday } } as never, ['b'], 's2', owner)!.addons
  const changed = settingsAddonChanges(monday, tab)
  assert.deepEqual(changed, ['separated_watch_recordings'])
  // 5. The flush lays the tab's change over the server's add-ons: both separations stand.
  const merged = mergeSettingsAddons(server, tab, changed)
  assert.deepEqual(merged, { ...monday, separated_watch_recordings: { 'hk-a': ['s1'], 'hk-b': ['s2'] } })
  assert.deepEqual(watchSeparations({ user_id: owner, addons: merged } as never, owner),
    new Map([['hk-a', new Set(['s1'])], ['hk-b', new Set(['s2'])]]), 'the pairing rule keeps A apart from s1')
  // One recording kept apart from a different workout on each side is kept apart from both.
  assert.deepEqual(mergeSettingsAddons({ separated_watch_recordings: { 'hk-a': ['s1'] } },
    { separated_watch_recordings: { 'hk-a': ['s3'] } }, ['separated_watch_recordings']),
  { separated_watch_recordings: { 'hk-a': ['s1', 's3'] } })
  // A save that does not touch the key still leaves the server's separations alone, and another changed key is still the tab's.
  assert.deepEqual(mergeSettingsAddons(server, { ...monday, interface_mode: 'simple' }, ['interface_mode']),
    { interface_mode: 'simple', separated_watch_recordings: { 'hk-a': ['s1'] } })
})

test("a waiting settings save and a repair merged into it keep the goal history and separations the iPhone saved since", () => {
  const owner = 'u'
  const row = (addons: Record<string, unknown>) => ({ user_id: owner, voice_on: true, addons })
  // The tab loaded an older goal history, then switched to the simple screen while offline.
  const cached = { interface_mode: 'advanced', score_goal_history: { past: [] }, archived_training_day_ids: ['day-1'] }
  const tabSave = row({ ...cached, interface_mode: 'simple' })
  const waiting = enqueuePendingSyncOperation([], { table: 'settings', type: 'upsert', payload: tabSave,
    addon_keys: settingsAddonChanges(cached, tabSave.addons) }, { id: 'tab', ts: 1 })
  // Since then the iPhone noted a goal change and a "Not this workout".
  const iphone = { past: [{ until: '2026-12-09', goals: { weightKG: 81.5, targets: { kcal: 2400 } } }] }
  const server = row({ ...cached, score_goal_history: iphone, separated_watch_recordings: { 'hk-a': ['s1'] } })

  // The next fetch shows the server's add-ons with only the waiting save's key laid over them.
  const fetched = replayPendingSingleton('settings', server, waiting)!
  assert.deepEqual(fetched.addons, { ...server.addons, interface_mode: 'simple' })

  // A repair of the fetched settings is merged into the waiting save, which still writes only the changed keys.
  const repaired = row({ ...fetched.addons, archived_training_day_ids: [] })
  const queue = enqueuePendingSyncOperation(waiting, { table: 'settings', type: 'upsert', payload: repaired,
    addon_keys: settingsAddonChanges(fetched.addons, repaired.addons) }, { id: 'repair', ts: 2 })
  assert.equal(queue.length, 1)
  assert.deepEqual([...queue[0].addon_keys!].sort(), ['archived_training_day_ids', 'interface_mode'])
  const written = mergeSettingsAddons(server.addons, (queue[0].payload as typeof repaired).addons, queue[0].addon_keys!)
  assert.deepEqual(written, { ...server.addons, interface_mode: 'simple', archived_training_day_ids: [] })

  // Every settings write the store queues names the add-on keys it changed.
  const store = readFileSync(new URL('../src/store/AppStore.tsx', import.meta.url), 'utf8')
  const writes = store.match(/enqueue\(\{ table: 'settings'[^}]*\}\)/g) ?? []
  assert.equal(writes.length, 3)
  for (const write of writes) assert.match(write, /addon_keys: settingsAddonChanges\(/, write)
})

test('coalesced settings saves keep the add-on keys of each, and a whole-row save stays whole', () => {
  const first = enqueuePendingSyncOperation([],
    { table: 'settings', type: 'upsert', payload: { user_id: 'u', addons: { a: 1 } }, addon_keys: ['a'] },
    { id: 'first', ts: 1 })
  const both = enqueuePendingSyncOperation(first,
    { table: 'settings', type: 'upsert', payload: { user_id: 'u', addons: { a: 1, b: 2 } }, addon_keys: ['b'] },
    { id: 'second', ts: 2 })
  assert.equal(both.length, 1)
  assert.deepEqual([...both[0].addon_keys!].sort(), ['a', 'b'])
  const whole = enqueuePendingSyncOperation(first,
    { table: 'settings', type: 'upsert', payload: { user_id: 'u', addons: { a: 2 } } },
    { id: 'third', ts: 3 })
  assert.equal(whole[0].addon_keys, undefined)
  // The store marks each settings save with its changed keys and merges them over the server's add-ons before writing.
  const store = readFileSync(new URL('../src/store/AppStore.tsx', import.meta.url), 'utf8')
  assert.match(store, /addon_keys: settingsAddonChanges\(cur\.settings\.addons, settings\.addons\)/)
  assert.match(store, /await saveChangedColumns\(/)
})

test("a website settings save leaves the iPhone's goal history and planned minutes exactly as the server holds them", () => {
  // The tab loaded an older history; since then the iPhone noted a goal change and the minutes a new plan set.
  const cached = {
    interface_mode: 'advanced',
    score_goal_history: { past: [] },
    planned_training_minutes: { '2026-12-01': 45 },
  }
  const server = {
    interface_mode: 'advanced',
    score_goal_history: { current: { weightKG: 80, targets: { kcal: 2600 } },
      past: [{ until: '2026-12-09', goals: { customWaterML: 3000, weightKG: 81.5, targets: { kcal: 2400 } } }] },
    planned_training_minutes: { '2026-12-01': 45, '2026-12-08': 60 },
  }
  // Every kind of save the website makes: one add-on changed, several changed, none changed.
  for (const edited of [
    { ...cached, interface_mode: 'simple' },
    { ...cached, interface_mode: 'simple', weight_unit: 'kg', simple_show_orbit: false },
    { ...cached },
  ]) {
    const changed = settingsAddonChanges(cached, edited)
    assert.ok(!changed.includes('score_goal_history') && !changed.includes('planned_training_minutes'))
    const merged = mergeSettingsAddons(server, edited, changed)
    assert.equal(merged.score_goal_history, server.score_goal_history)
    assert.equal(merged.planned_training_minutes, server.planned_training_minutes)
  }
  // Nothing on the website writes either key: it only reads them, in one place.
  const writers = readdirSync(new URL('../src/', import.meta.url), { recursive: true, encoding: 'utf8' })
    .filter((file) => /\.tsx?$/.test(file))
    .filter((file) => /score_goal_history|planned_training_minutes/.test(readFileSync(new URL(`../src/${file}`, import.meta.url), 'utf8')))
  assert.deepEqual(writers, ['lib/nutrition.ts'])
})

/** The one-row tables of a server, as PostgREST answers them. */
function oneRowServer(rows: Record<string, Record<string, unknown> | undefined>) {
  const sent: Array<{ verb: string; table: string; body?: Record<string, unknown> }> = []
  const client = { from: (table: string) => ({
    select: () => ({ eq: () => ({ maybeSingle: async () => {
      sent.push({ verb: 'select', table })
      return { data: rows[table] ?? null, error: null }
    } }) }),
    update: (body: Record<string, unknown>) => ({ eq: () => ({ select: async () => {
      sent.push({ verb: 'update', table, body })
      if (rows[table]) rows[table] = { ...rows[table], ...JSON.parse(JSON.stringify(body)) }
      return { data: rows[table] ? [{ user_id: 'u' }] : [], error: null }
    } }) }),
    upsert: async (body: Record<string, unknown>) => {
      sent.push({ verb: 'upsert', table, body })
      rows[table] = { ...rows[table], ...JSON.parse(JSON.stringify(body)) }
      return { error: null }
    },
  }) }
  return { client: client as never, rows, sent }
}

test('a waiting profile change sends only what the person changed, so a goal chosen on the other device stays', async () => {
  const loaded = { id: 'p', user_id: 'u', goal: 'recomp', activity_level: 'moderate', weight_kg: 80, updated_at: '1' }
  // Offline, the person picks another activity level on the website. Meanwhile the iPhone saves a new goal.
  const waiting = enqueuePendingSyncOperation([], { table: 'profile', type: 'upsert',
    payload: { ...loaded, activity_level: 'very', updated_at: '2' }, columns: ['activity_level', 'updated_at'] }, { id: 'a', ts: 1 })
  const server = oneRowServer({ profile: { ...loaded, goal: 'cut', weight_kg: 79 } })

  const shown = replayPendingSingleton('profile', server.rows.profile!, waiting)!
  assert.deepEqual(shown, { ...loaded, goal: 'cut', weight_kg: 79, activity_level: 'very', updated_at: '2' })

  assert.equal((await saveChangedColumns(server.client, 'u', waiting[0])).error, null)
  assert.deepEqual(server.rows.profile, shown)
  assert.deepEqual(server.sent, [{ verb: 'update', table: 'profile', body: { activity_level: 'very', updated_at: '2' } }])
})

test('a settings change keeps the other switches and add-ons the iPhone saved since', async () => {
  const loaded = { user_id: 'u', voice_on: true, ticks_on: true, guardian_factor: 1.5, addons: { weight_unit: 'kg', retired: 1 } }
  const server = oneRowServer({ settings: { ...loaded, ticks_on: false, addons: { ...loaded.addons, time_zone: 'Asia/Bangkok' } } })
  const save = { table: 'settings', type: 'upsert' as const, payload: { ...loaded, voice_on: false, addons: { weight_unit: 'lb' } },
    columns: ['voice_on'], addon_keys: ['weight_unit', 'retired'] }
  await saveChangedColumns(server.client, 'u', save)
  assert.deepEqual(server.rows.settings, { ...loaded, voice_on: false, ticks_on: false, addons: { weight_unit: 'lb', time_zone: 'Asia/Bangkok' } })
  // Without a changed add-on nothing has to be read first.
  server.sent.length = 0
  await saveChangedColumns(server.client, 'u', { ...save, addon_keys: [] })
  assert.deepEqual(server.sent, [{ verb: 'update', table: 'settings', body: { voice_on: false } }])
  // A change that came to nothing is done without a request.
  server.sent.length = 0
  assert.equal((await saveChangedColumns(server.client, 'u', { ...save, columns: [], addon_keys: [] })).error, null)
  assert.deepEqual(server.sent, [])
})

test('two devices can each change an entry of the same list', () => {
  const day = (date: string, legs: number) => ({ id: `${date}-${legs}`, date, legs })
  const block = (id: string, time: string) => ({ id, kind: id, time, enabled: true })
  const loaded = {
    joint_checkins: [day('2026-12-01', 1), day('2026-12-15', 2)],
    meal_protocol_overrides: { 'cut|breakfast': ['Oats'], 'cut|dinner': ['Fish'] },
    meal_blocks: { blocks: [block('breakfast', '07:00'), block('dinner', '19:00')], custom_blocks: [] },
    training_induction: { goal: 'cut', days: 3 },
  }
  const website = {
    joint_checkins: [...loaded.joint_checkins, day('2026-12-30', 3)],
    meal_protocol_overrides: { 'cut|dinner': ['Fish', 'Rice'] },
    meal_blocks: { ...loaded.meal_blocks, blocks: [block('breakfast', '07:00'), block('dinner', '20:00')] },
    training_induction: { goal: 'bulk', days: 3 },
  }
  const server = {
    joint_checkins: [loaded.joint_checkins[0], day('2026-12-15', 5), day('2026-12-29', 4)],
    meal_protocol_overrides: { ...loaded.meal_protocol_overrides, 'bulk|lunch': ['Rice'] },
    // The database gives the members back in an order of its own.
    meal_blocks: { custom_blocks: [], blocks: [{ enabled: true, time: '06:30', kind: 'breakfast', id: 'breakfast' }, block('dinner', '19:00')] },
    training_induction: { goal: 'cut', days: 5 },
  }
  const changed = settingsAddonChanges(loaded, website)
  assert.deepEqual([...changed].sort(), ['joint_checkins/2026-12-30', 'meal_blocks/blocks/dinner',
    'meal_protocol_overrides/cut|breakfast', 'meal_protocol_overrides/cut|dinner', 'training_induction'])
  assert.deepEqual(mergeSettingsAddons(server, website, changed), {
    joint_checkins: [loaded.joint_checkins[0], day('2026-12-15', 5), day('2026-12-29', 4), day('2026-12-30', 3)],
    meal_protocol_overrides: { 'cut|dinner': ['Fish', 'Rice'], 'bulk|lunch': ['Rice'] },
    meal_blocks: { custom_blocks: [], blocks: [block('breakfast', '06:30'), block('dinner', '20:00')] },
    // A plan is one thing: half of one and half of another would fit nobody.
    training_induction: { goal: 'bulk', days: 3 },
  })
  // The first entry of a list that the other device began as well.
  const first = { joint_checkins: [day('2026-12-30', 3)] }
  assert.deepEqual(mergeSettingsAddons({ joint_checkins: [day('2026-12-29', 4)] }, first, settingsAddonChanges({}, first)),
    { joint_checkins: [day('2026-12-29', 4), day('2026-12-30', 3)] })
  assert.deepEqual(mergeSettingsAddons({}, first, settingsAddonChanges({}, first)), first)
  // An account whose server row lacks the list gets all of it, not one dinner without the other meals.
  assert.deepEqual(mergeSettingsAddons({}, website, changed).meal_blocks, website.meal_blocks)
})

test('a body fat is always sent with where it comes from', () => {
  const profile = { body_fat_pct: 20, body_fat_source: 'self_estimate', body_fat_measured_at: null, goal: 'cut' }
  assert.deepEqual(rowChanges(profile, { ...profile, body_fat_pct: 21 }).sort(), ['body_fat_measured_at', 'body_fat_pct', 'body_fat_source'])
  assert.deepEqual(settingsAddonChanges({}, { custom_bmr: 1700, custom_bmr_source: 'legacy_user_entered' }), ['custom_bmr', 'custom_bmr_source'])
})

test('an account without the row yet gets it whole, and a refused change stays an error', async () => {
  const row = { user_id: 'u', voice_on: false, ticks_on: true, addons: { a: 1 } }
  const save = { table: 'settings', type: 'upsert' as const, payload: row, columns: ['voice_on'], addon_keys: ['a'] }
  const empty = oneRowServer({})
  await saveChangedColumns(empty.client, 'u', save)
  assert.deepEqual(empty.rows.settings, row)
  const refused = { error: { code: '23514', message: 'check' }, data: null }
  const client = { from: () => ({ update: () => ({ eq: () => ({ select: async () => refused }) }) }) } as never
  assert.equal((await saveChangedColumns(client, 'u', { ...save, addon_keys: [] })).error?.code, '23514')
})

test('two waiting changes of one row send both, and a whole row from an older version stays whole', () => {
  const change = (payload: Record<string, unknown>, columns?: string[]) => ({ table: 'profile', type: 'upsert' as const, payload, columns })
  const one = enqueuePendingSyncOperation([], change({ id: 'p', user_id: 'u', goal: 'cut', weight_kg: 80 }, ['goal']), { id: '1', ts: 1 })
  const both = enqueuePendingSyncOperation(one, change({ id: 'p', user_id: 'u', goal: 'cut', weight_kg: 81 }, ['weight_kg']), { id: '2', ts: 2 })
  assert.equal(both.length, 1)
  assert.deepEqual(both[0].columns, ['goal', 'weight_kg'])
  const older = enqueuePendingSyncOperation([], change({ id: 'p', user_id: 'u', goal: 'cut', weight_kg: 80 }), { id: '1', ts: 1 })
  const joined = enqueuePendingSyncOperation(older, change({ id: 'p', user_id: 'u', goal: 'cut', weight_kg: 81 }, ['weight_kg']), { id: '2', ts: 2 })
  assert.ok(!('columns' in joined[0]))
  // Every save the store queues for a row all devices share names what it changed.
  const store = readFileSync(new URL('../src/store/AppStore.tsx', import.meta.url), 'utf8')
  const writes = store.match(/enqueue\(\{ table: '(profile|settings|hydration_preferences)'[^}]*\}\)/g) ?? []
  assert.equal(writes.length, 6)
  for (const write of writes) assert.match(write, /columns: /, write)
})

test('a background activity estimate preserves phone data and pending daily edits through replay', () => {
  const day = { id: 'phone', user_id: 'athlete', date: '2026-12-15', weight_kg: 62.4, kcal: 540, water_l: 0.75 }
  const latest = { ...day, estimated_tdee: 2200, computed_pal: 1.6, activity_mode: 'quick' as const,
    protein_g: 35, fat_g: 18, carbs_g: 60 }
  const patch = dailyActivityUpdate(day.user_id, day.date, latest, latest)
  assert.deepEqual(patch, { id: day.id, user_id: day.user_id, date: day.date,
    estimated_tdee: 2200, computed_pal: 1.6, activity_mode: 'quick' })
  const key = { id: 'web', user_id: day.user_id, date: day.date }
  const estimate = { table: 'daily_logs', type: 'upsert' as const, payload: { ...key, estimated_tdee: 2200, computed_pal: 1.6, activity_mode: 'quick' } }
  assert.deepEqual(replayPendingList('daily_logs', [day], [estimate]), [{ ...day, ...estimate.payload }])
  const previous = { ...estimate, id: 'pending', ts: 1, payload: { ...key, weight_kg: 61.8 } }
  const queued = enqueuePendingSyncOperation([previous], estimate, { id: 'estimate', ts: 2 })
  assert.deepEqual(queued.map(op => op.payload), [{ ...estimate.payload, weight_kg: 61.8 }])
  assert.deepEqual(replayPendingList('daily_logs', [day], queued), [{ ...day, ...estimate.payload, weight_kg: 61.8 }])
})
