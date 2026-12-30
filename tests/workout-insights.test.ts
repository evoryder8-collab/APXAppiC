import assert from 'node:assert/strict'
import { buildExerciseFamilies, totalRecordedWork } from '../src/lib/strengthProgress.ts'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { insightEnergyLabel } from '../src/lib/workoutInsightsCard.ts'
import type { ImportedActivity, WorkoutLog, WorkoutSession } from '../src/lib/types.ts'
import {
  anniversaryYearsForWorkoutRange,
  workoutInsights,
} from '../src/lib/workoutInsights.ts'

function session(id: string, overrides: Partial<WorkoutSession> = {}): WorkoutSession {
  return {
    id,
    user_id: overrides.user_id ?? 'owner',
    date: overrides.date ?? '2026-08-29',
    program_day_id: overrides.program_day_id ?? `day-${id}`,
    is_lite: false,
    is_deload: false,
    is_event_recovery: false,
    completed: overrides.completed ?? true,
    quality_score: 1,
    started_at: 'started_at' in overrides ? overrides.started_at ?? null : '2026-08-29T10:00:00.000Z',
    completed_at: 'completed_at' in overrides ? overrides.completed_at ?? null : '2026-08-29T11:00:00.000Z',
    notes: '',
  }
}

function log(id: string, sessionId: string, overrides: Partial<WorkoutLog> = {}): WorkoutLog {
  return {
    id,
    user_id: overrides.user_id ?? 'owner',
    session_id: sessionId,
    exercise_id: null,
    exercise_name: overrides.exercise_name ?? 'Squat',
    set_no: overrides.set_no ?? 1,
    weight_kg: 'weight_kg' in overrides ? overrides.weight_kg ?? null : 50,
    reps: 'reps' in overrides ? overrides.reps ?? null : 10,
    rir: null,
    duration_seconds: overrides.duration_seconds ?? null,
    distance_meters: overrides.distance_meters ?? null,
    skipped: overrides.skipped ?? false,
    override_flag: false,
    created_at: '2026-08-29T10:15:00.000Z',
  }
}

function activity(id: string, overrides: Partial<ImportedActivity> = {}): ImportedActivity {
  return {
    id,
    user_id: overrides.user_id ?? 'owner',
    date: overrides.date ?? '2026-08-29',
    kind: overrides.kind ?? 'strength',
    activity: 'Traditional Strength Training',
    duration_min: overrides.duration_min ?? 58,
    source: 'Apple Watch',
    source_bundle_id: overrides.source_bundle_id ?? 'com.apple.health',
    started_at: overrides.started_at ?? null,
    ended_at: overrides.ended_at ?? null,
    active_energy_kcal: overrides.active_energy_kcal,
    distance_km: overrides.distance_km,
    apex_workout_session_id: overrides.apex_workout_session_id ?? null,
    hidden_at: overrides.hidden_at ?? null,
  }
}

test('linked wearable evidence replaces duration and energy without becoming a second workout', () => {
  const result = workoutInsights({
    ownerID: 'owner',
    from: '2026-08-23',
    to: '2026-08-29',
    sessions: [session('apex')],
    logs: [log('set-1', 'apex'), log('set-2', 'apex', { set_no: 2, weight_kg: 60, reps: 5 })],
    importedActivities: [activity('watch', {
      apex_workout_session_id: 'apex',
      active_energy_kcal: 420,
      distance_km: 1.2,
    })],
  })

  assert.equal(result.workouts, 1)
  assert.equal(result.activeDays, 1)
  assert.equal(result.durationMinutes, 58)
  assert.equal(result.activeEnergyKcal, 420)
  assert.equal(result.sets, 2)
  assert.equal(result.reps, 15)
  assert.equal(result.volumeKg, 800)
  assert.equal(result.distanceKm, 1.2)
})

test('standalone imports count once while hidden, mirrored, foreign, skipped, and out-of-range facts do not', () => {
  const result = workoutInsights({
    ownerID: 'owner',
    from: '2026-08-23',
    to: '2026-08-29',
    sessions: [
      session('apex'),
      session('unfinished', { completed: false }),
      session('foreign', { user_id: 'other' }),
    ],
    logs: [
      log('kept', 'apex'),
      log('skipped', 'apex', { skipped: true }),
      log('foreign-log', 'apex', { user_id: 'other' }),
    ],
    importedActivities: [
      activity('standalone', { active_energy_kcal: 200 }),
      activity('hidden', { hidden_at: '2026-08-29T12:00:00.000Z', active_energy_kcal: 900 }),
      activity('mirror', { source_bundle_id: 'ch.apexperformance.APEX.watchkitapp', active_energy_kcal: 900 }),
      activity('foreign', { user_id: 'other', active_energy_kcal: 900 }),
      activity('old', { date: '2026-08-22', active_energy_kcal: 900 }),
    ],
  })

  assert.equal(result.workouts, 2)
  assert.equal(result.activeEnergyKcal, 200)
  assert.equal(result.sets, 1)
  assert.equal(result.reps, 10)
  assert.equal(result.volumeKg, 500)
})

test('two recordings joined to one workout count the time they share once', () => {
  // The Watch and a running app both wrote the same run to Health; a third recording lies inside it.
  const joined = (id: string, start: string, end: string, minutes: number, kcal: number, km: number) => activity(id, {
    apex_workout_session_id: 'run', started_at: `2026-08-29T${start}:00.000Z`, ended_at: `2026-08-29T${end}:00.000Z`,
    duration_min: minutes, active_energy_kcal: kcal, distance_km: km,
  })
  const result = workoutInsights({
    ownerID: 'owner',
    from: '2026-08-29',
    to: '2026-08-29',
    sessions: [session('run', { started_at: '2026-08-29T06:00:00.000Z', completed_at: '2026-08-29T07:00:00.000Z' })],
    logs: [],
    importedActivities: [
      joined('watch', '06:00', '07:00', 60, 600, 10),
      joined('app', '06:02', '07:05', 63, 570, 10.4),
      joined('inside', '06:20', '06:40', 20, 250, 4),
    ],
  })

  assert.equal(result.workouts, 1)
  assert.equal(result.durationMinutes, 65)
  assert.ok(Math.abs((result.activeEnergyKcal ?? 0) - (600 + 570 * 5 / 63)) < 0.001)
  assert.ok(Math.abs((result.distanceKm ?? 0) - (10 + 10.4 * 5 / 63)) < 0.0001)
})

test('missing optional workout facts stay absent instead of becoming invented zeroes', () => {
  const result = workoutInsights({
    ownerID: 'owner',
    from: '2026-08-29',
    to: '2026-08-29',
    sessions: [session('external', { started_at: null, completed_at: null })],
    logs: [log('timed', 'external', { weight_kg: null, reps: null, duration_seconds: 90 })],
    importedActivities: [],
  })

  assert.equal(result.activeEnergyKcal, null)
  assert.equal(result.distanceKm, null)
  assert.equal(result.volumeKg, null)
  assert.equal(result.durationMinutes, 2)
})

test('anniversary treatment requires both selected range and real evidence tenure', () => {
  assert.equal(anniversaryYearsForWorkoutRange('2016-08-29', '2016-08-29', '2026-08-29'), 10)
  assert.equal(anniversaryYearsForWorkoutRange('2021-08-29', '2021-08-29', '2026-08-29'), 5)
  assert.equal(anniversaryYearsForWorkoutRange('2025-08-29', '2025-08-29', '2026-08-29'), 1)
  assert.equal(anniversaryYearsForWorkoutRange('2016-08-29', '2026-08-22', '2026-08-29'), null)
  assert.equal(anniversaryYearsForWorkoutRange('2026-01-01', '2025-08-29', '2026-08-29'), null)
})

test('Insights and the PNG show whole calories after adding the precise readings', () => {
  assert.equal(insightEnergyLabel(565.8, 'en'), '566 kcal')
  assert.equal(insightEnergyLabel(1200.5, 'de'), '1.201 kcal')
  assert.equal(insightEnergyLabel(0, 'en'), '0 kcal')
  assert.equal(insightEnergyLabel(null, 'en'), '—')
})

test('web and native surfaces provide range controls and rounded PNG export', () => {
  const web = readFileSync(new URL('../src/components/workout/WorkoutInsightsCard.tsx', import.meta.url), 'utf8')
  const canvas = readFileSync(new URL('../src/lib/workoutInsightsCard.ts', import.meta.url), 'utf8')
  const native = readFileSync(new URL('../ios/APEXNative/APEX/Features/Training/WorkoutInsightsCard.swift', import.meta.url), 'utf8')

  for (const label of ['Day', 'Week', 'Year', 'Custom']) {
    assert.match(web, new RegExp(label))
    assert.match(native, new RegExp(label))
  }
  assert.match(canvas, /canvas\.toBlob/)
  assert.match(canvas, /roundRect/)
  assert.match(native, /ImageRenderer/)
  assert.match(native, /ShareLink/)
})

test('multi-year native insights load complete paginated workout facts', () => {
  const service = readFileSync(new URL('../ios/APEXNative/APEX/Core/Networking/SupabaseService.swift', import.meta.url), 'utf8')
  const dashboard = service.slice(service.indexOf('func loadDashboard('), service.indexOf('func startRealtime'))

  assert.match(dashboard, /load\(\\\.workoutSessions\) { try await self\.loadAllWorkoutSessions/)
  assert.match(dashboard, /load\(\\\.workoutLogs\) { try await self\.loadAllWorkoutLogs/)
  assert.match(service, /private func loadAllWorkoutSessions[\s\S]*?Self\.collectPaginatedRows/)
  assert.match(service, /private func loadAllWorkoutLogs[\s\S]*?Self\.collectPaginatedRows/)
  for (const table of ['programs', 'program_days', 'exercises', 'daily_logs', 'health_metrics', 'activity_logs', 'hydration_events', 'rpg_snapshots', 'orbit_runs']) {
    assert.ok(dashboard.includes(`loadOwnedRows(client: client, table: "${table}", ownerID: ownerID`), table)
  }
  assert.doesNotMatch(dashboard, /client\.from\("workout_sessions"\)\.select\(\)\.order\("date", ascending: false\)\.limit\(180\)/)
  assert.doesNotMatch(dashboard, /client\.from\("workout_logs"\)\.select\(\)\.order\("created_at", ascending: false\)\.limit\(2000\)/)
})

test('dashboard and export agree on historic completed external load in the selected period', () => {
  const ownerID = 'owner'
  const sessions = [session('a'), session('outside', { date:'2026-07-01' }), session('incomplete', { completed:false })]
  const exercises = [{ id:'seconds', user_id:ownerID, name:'Legacy hold', rep_unit:'seconds' as const }]
  const weight = { ...log('positive', 'a', { exercise_name:'Weighted or Feet-Elevated Push-Up', reps:8, weight_kg:5 }), movement_id:'weighted_push_up' }
  const logs = [weight, weight, log('missing','a',{ weight_kg:null }), log('squat','a',{ reps:12, weight_kg:50 }),
    { ...log('hold','a',{ exercise_name:'Legacy hold', reps:30, weight_kg:20 }), exercise_id:'seconds' },
    log('band','a',{ exercise_name:'Band Row', reps:10, weight_kg:15 }),
    log('assisted','a',{ exercise_name:'Assisted Pull-Up', reps:6, weight_kg:35 }),
    log('skipped','a',{ skipped:true }), log('out','outside'), log('uncompleted','incomplete')]
  const summary = workoutInsights({ ownerID, sessions, logs, exercises, importedActivities:[], from:'2026-08-29', to:'2026-08-29' })
  const sameDate = totalRecordedWork(buildExerciseFamilies({ profile:{ user_id:ownerID }, exercises,
    workout_sessions:sessions.filter(s=>s.date==='2026-08-29'), workout_logs:logs }))
  assert.equal(summary.volumeKg,640)
  assert.equal(summary.partialVolume,true)
  assert.equal(summary.volumeKg,sameDate.liftedKg)
  const all = workoutInsights({ ownerID, sessions, logs, exercises, importedActivities:[], from:'2026-01-01', to:'2026-08-29' })
  assert.equal(all.volumeKg,1140)
})

test('Insights counts the sets with recorded work and a timed hold saved as reps is not reps', () => {
  const exercises = [{ id: 'hold', user_id: 'owner', name: 'Legacy hold', rep_unit: 'seconds' as const }]
  const logs = [log('squat', 'a', { reps: 10 }), log('cleared', 'a', { set_no: 2, reps: null, weight_kg: null }),
    { ...log('hold', 'a', { exercise_name: 'Legacy hold', reps: 60, weight_kg: null }), exercise_id: 'hold' }]
  const summary = workoutInsights({ ownerID: 'owner', from: '2026-08-29', to: '2026-08-29', sessions: [session('a')],
    logs, exercises, importedActivities: [] })
  assert.equal(summary.sets, 2, 'The squat set and the hold were done; the set whose numbers were cleared was not.')
  assert.equal(summary.reps, 10, 'Sixty seconds of hold are not sixty reps.')
})

test('a workout left open overnight adds no recorded time beyond six hours', () => {
  const reopened = session('reopened', { started_at: '2026-08-29T18:00:00.000Z', completed_at: '2026-08-30T19:00:00.000Z' })
  const summary = workoutInsights({ ownerID: 'owner', from: '2026-08-29', to: '2026-08-29', sessions: [reopened],
    logs: [log('timed', 'reopened', { duration_seconds: 90 })], importedActivities: [] })
  assert.equal(summary.durationMinutes, 2, 'A draft reopened the next day keeps its first start; that span is not training time.')
  const sixHours = session('long', { started_at: '2026-08-29T08:00:00.000Z', completed_at: '2026-08-29T14:00:00.000Z' })
  assert.equal(workoutInsights({ ownerID: 'owner', from: '2026-08-29', to: '2026-08-29', sessions: [sixHours], logs: [],
    importedActivities: [] }).durationMinutes, 360)
})

test('an Orbit run, its stand-in row and its Watch recording are one workout with the run\'s distance', async () => {
  const { importedActivityId } = await import('../src/lib/ids.ts')
  const { orbitUuid } = await import('../src/orbit/domain/ids.ts')
  const run = { id: 'run-11', user_id: 'owner', client_idempotency_key: 'run-11-12', local_date: '2026-11-11',
    started_at: '2026-11-11T12:00:00Z', ended_at: '2026-11-11T12:40:00Z', status: 'completed' as const,
    metrics: { distance_m: 5_000 } }
  // The iPhone and the website name the row saved beside a run differently; both are stored without a distance.
  const standIn = (id: string): ImportedActivity => ({ id, user_id: 'owner', date: run.local_date, kind: 'endurance',
    activity: 'APEX Orbit: easy run', duration_min: 40, source: 'APEX Orbit' })
  const watch: ImportedActivity = { id: 'watch', user_id: 'owner', date: run.local_date, kind: 'endurance', activity: 'Running',
    duration_min: 40, source: 'Apple Watch', healthkit_workout_id: 'hk-run', started_at: '2026-11-11T12:00:30Z',
    ended_at: '2026-11-11T12:40:00Z', workout_name_key: 'health.workout.outdoor_run', distance_km: 5,
    source_bundle_id: 'com.apple.health' }
  const insights = (rows: ImportedActivity[]) => workoutInsights({ ownerID: 'owner', from: run.local_date, to: run.local_date,
    sessions: [], logs: [], importedActivities: rows, orbitRuns: [run] })
  for (const id of [orbitUuid('owner', 'imported:run-11'), importedActivityId(run.local_date, 'owner', 'orbit:run-11')]) {
    assert.equal(insights([standIn(id)]).workouts, 1)
    assert.equal(insights([standIn(id)]).distanceKm, 5, 'A run saved by the iPhone or by the website shows its distance.')
    const both = insights([standIn(id), watch])
    assert.equal(both.workouts, 1, 'The run and the Watch\'s recording of it are one workout.')
    assert.equal(both.durationMinutes, 40)
    assert.equal(both.distanceKm, 5)
  }
})
