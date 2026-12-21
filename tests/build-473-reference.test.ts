// Reference tests for build 473. Each "must" case fails on build 472 (2afe3803) and has to pass on 473.
import assert from 'node:assert/strict'
import test from 'node:test'
import { EMPTY_DATA, type AppData, type Exercise, type ImportedActivity, type WorkoutSession } from '../src/lib/types.ts'
import { seedProfile } from '../src/data/seed.ts'
import { computeEngine } from '../src/lib/rpg.ts'
import { recommendLoad } from '../src/lib/progression.ts'
import { recordingCoverage } from '../src/lib/wearableWorkoutLinking.ts'

const days = ['2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16']

function session(date: string, end: string): WorkoutSession {
  return { id: date, user_id: 'owner', date, program_day_id: 'day', is_lite: false, is_deload: false, is_event_recovery: false,
    completed: true, quality_score: 1, started_at: date + 'T08:00:00Z', completed_at: date + end, notes: 'Completed in APEX' }
}
function lift(id: string, date: string, from: string, to: string): ImportedActivity {
  const minutes = Math.round((Date.parse(date + to) - Date.parse(date + from)) / 60_000)
  return { id, user_id: 'owner', date, kind: 'strength', activity: 'Traditional Strength Training', duration_min: minutes,
    active_energy_kcal: minutes * 6, source: 'Apple Watch', healthkit_workout_id: 'hk-' + id,
    started_at: date + from, ended_at: date + to, workout_name_key: 'health.workout.traditional_strength_training',
    source_bundle_id: 'com.apple.health', apex_workout_session_id: date, hidden_at: null } as ImportedActivity
}
function other(kind: 'walk' | 'run', id: string, date: string, from: string, to: string): ImportedActivity {
  const row = lift(id, date, from, to)
  return kind === 'run'
    ? { ...row, kind: 'endurance', activity: 'Outdoor Run', active_energy_kcal: row.duration_min * 10,
        distance_km: row.duration_min / 6, workout_name_key: 'health.workout.running' } as ImportedActivity
    : { ...row, kind: 'walking', activity: 'Walking', active_energy_kcal: row.duration_min * 4,
        workout_name_key: 'health.workout.walking' } as ImportedActivity
}
// Five identical days: squats logged in a workout whose timer starts at 08:00 and ends at `end`.
function score(end: string, recordings: (date: string) => ImportedActivity[]) {
  const data = { ...EMPTY_DATA, profile: { ...seedProfile('owner'), baseline_date: '2026-12-01' },
    settings: { ...EMPTY_DATA.settings!, user_id: 'owner', addons: { ...EMPTY_DATA.settings?.addons } },
    workout_sessions: days.map(d => session(d, end)),
    workout_logs: days.map(d => ({ id: 'squat-' + d, user_id: 'owner', session_id: d, exercise_id: null, exercise_name: 'Squat',
      set_no: 1, weight_kg: 50, reps: 10, rir: null, skipped: false, override_flag: false, created_at: '' })),
    imported_activities: days.flatMap(recordings) } as AppData
  const s = computeEngine(data, days.at(-1)!, { rulesFrom: '2026-12-11' }).snapshots.at(-1)!
  return { overall: s.overall, health: s.health, strength: s.strength, endurance: s.endurance }
}

// The copy of a forgotten timer, asked directly. Timer 08:00 to 15:10 on the first day.
const day = days[0]
const clock = { start: Date.parse(day + 'T08:00:00Z'), end: Date.parse(day + 'T15:10:00Z') }
const strength = new Set(['Resistance'] as const)
const copies = (rows: ImportedActivity[], performed?: typeof strength) => [...recordingCoverage(rows, clock, false, performed).mirrors].sort()
const run = (from: string, to: string) => other('run', 'run', day, from, to)
const walk = (from: string, to: string) => other('walk', 'walk', day, from, to)

test('forgotten timer: a run that starts 9 minutes after logged squats is its own workout', () => {
  assert.deepEqual(copies([run('T08:09:00Z', 'T09:00:00Z')], strength), [])
})
test('forgotten timer: of a run at 07:55 and a lift at 08:05 the lift is the copy', () => {
  assert.deepEqual(copies([run('T07:55:00Z', 'T08:40:00Z'), lift('lift', day, 'T08:05:00Z', 'T09:00:00Z')], strength), ['lift'])
})
test('forgotten timer: after a walk into the gym the lift is the copy', () => {
  assert.deepEqual(copies([walk('T07:56:00Z', 'T08:05:00Z'), lift('lift', day, 'T08:07:00Z', 'T09:05:00Z')], strength), ['lift'])
})
test('forgotten timer: a Watch lift restarted after 2 minutes is one copy', () => {
  assert.deepEqual(copies([lift('a', day, 'T08:01:00Z', 'T08:30:00Z'), lift('b', day, 'T08:32:00Z', 'T09:05:00Z')], strength), ['a', 'b'])
})
test('forgotten timer: a lift saved as two files that touch is one copy', () => {
  assert.deepEqual(copies([lift('a', day, 'T08:00:00Z', 'T08:30:00Z'), lift('b', day, 'T08:30:00Z', 'T09:00:00Z')], strength), ['a', 'b'])
})
test('forgotten timer: a treadmill warm-up that starts with the timer and the lift after it are one copy', () => {
  assert.deepEqual(copies([run('T08:00:30Z', 'T08:05:00Z'), lift('lift', day, 'T08:05:30Z', 'T09:00:00Z')], strength), ['lift', 'run'])
})
test('forgotten timer: a Watch lift that ended at the timer start and was restarted is one copy', () => {
  assert.deepEqual(copies([lift('a', day, 'T07:50:00Z', 'T08:00:30Z'), lift('b', day, 'T08:02:00Z', 'T09:00:00Z')], strength), ['a', 'b'])
})
test('control: a run that starts with the timer is still its copy', () => {
  assert.deepEqual(copies([run('T08:00:59Z', 'T09:00:00Z')], strength), ['run'])
})
test('control: with no sets logged the nearest start within 10 minutes is the copy, an afternoon walk is not', () => {
  assert.deepEqual(copies([run('T08:09:00Z', 'T09:00:00Z')]), ['run'])
  assert.deepEqual(copies([walk('T15:00:00Z', 'T16:00:00Z')]), [])
})
test('control: a second lift in the afternoon is not part of the copy', () => {
  assert.deepEqual(copies([lift('a', day, 'T08:00:00Z', 'T09:00:00Z'), lift('late', day, 'T14:00:00Z', 'T15:00:00Z')], strength), ['a'])
})

// The same cases as scores over five identical days.
const restarted = (d: string) => [lift('a-' + d, d, 'T08:01:00Z', 'T08:30:00Z'), lift('b-' + d, d, 'T08:32:00Z', 'T09:05:00Z')]
test('forgotten timer: the restarted lift scores like the same workout closed on time', () => {
  const closed = score('T09:05:00Z', restarted), forgotten = score('T15:10:00Z', restarted)
  console.log('restarted', JSON.stringify({ closed, forgotten }))
  assert.equal(forgotten.health, 51.7)
  assert.deepEqual(forgotten, closed)
})
const squatsThenRun = (d: string) => [other('run', 'r-' + d, d, 'T08:09:00Z', 'T09:00:00Z')]
test('forgotten timer: the run after the squats earns endurance', () => {
  const none = score('T15:10:00Z', () => []), forgotten = score('T15:10:00Z', squatsThenRun)
  console.log('squats then run', JSON.stringify({ none, forgotten }))
  assert.deepEqual([forgotten.endurance, forgotten.overall], [56.5, 51.6])
  assert.ok(forgotten.endurance > none.endurance)
})

function load(rowSets: number, loggedSets: number, deload: boolean) {
  const exercise: Exercise = { id: 'goblet', user_id: 'u', program_day_id: 'd', name: 'Goblet Squat', sets: rowSets,
    rep_min: 8, rep_max: 12, rep_unit: 'reps', per_side: false, rest_sec: 90, tempo_up_s: 1, tempo_down_s: 2, tempo_pause_s: 0,
    tempo_note: '', notes: '', increment_kg: 2, is_lite: false, optional: false, sort_order: 0 }
  const data = { ...EMPTY_DATA, exercises: [exercise],
    workout_sessions: [{ id: 's1', user_id: 'u', date: '2026-12-15', program_day_id: 'd', is_lite: false, is_deload: deload,
      is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' }],
    workout_logs: Array.from({ length: loggedSets }, (_, i) => ({ id: 'l' + i, user_id: 'u', session_id: 's1', exercise_id: 'goblet',
      exercise_name: 'Goblet Squat', set_no: i + 1, weight_kg: 16, reps: 12, rir: 3, skipped: false, override_flag: false,
      created_at: '2026-12-15T10:00:00Z' })) } as AppData
  const answer = recommendLoad(data, exercise)
  console.log(JSON.stringify({ rowSets, loggedSets, deload, weight: answer.weight, reason: answer.reason }))
  return answer.weight
}
test('lighter week: both of the 2 prescribed sets earn the step (row says 3)', () => assert.equal(load(3, 2, true), 18))
test('lighter week: a 4-set row earns the step with 2 sets and not with 1', () => {
  assert.equal(load(4, 2, true), 18)
  assert.equal(load(4, 1, true), 16)
})
test('control: 3 of 3 on a normal day earns the step', () => assert.equal(load(3, 3, false), 18))
test('control: 2 of 3 on a normal day repeats the load', () => assert.equal(load(3, 2, false), 16))
