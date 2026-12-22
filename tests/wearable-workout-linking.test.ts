import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { UI_TRANSLATIONS } from '../src/lib/translations.ts'
import { EMPTY_DATA, type AppData, type ImportedActivity, type WorkoutLog, type WorkoutSession } from '../src/lib/types.ts'
import { seedProfile } from '../src/data/seed.ts'
import { externalWorkoutReceiptPresentation, finishedWorkoutHistoryForDate, linkedWearablesForDate } from '../src/lib/completedWorkoutHistory.ts'
import { trainingProfile } from '../src/lib/trainingProfile.ts'
import { workoutInsights } from '../src/lib/workoutInsights.ts'
import { computeEngine } from '../src/lib/rpg.ts'
import {
  automaticWearableLinks as storedJoins,
  explicitWearableLink,
  separateWatchRecordings,
  watchRecordingPairs,
  wearableCandidatesForDay,
  recordingCoverage,
  keptWatchRecording,
  wearableSuggestions,
} from '../src/lib/wearableWorkoutLinking.ts'
import { stageManualWorkoutSave } from '../src/lib/manualWorkoutSave.ts'
import { signalBearingImportedActivitiesForOwner } from '../src/lib/importedActivityVisibility.ts'

/** One set of strength work, so a strength recording's kind fits the workout. */
function squat(sessionId: string): WorkoutLog {
  return { id: `squat-${sessionId}`, user_id: 'owner', session_id: sessionId, exercise_id: null, exercise_name: 'Squat',
    set_no: 1, weight_kg: 50, reps: 10, rir: null, skipped: false, override_flag: false, created_at: '' }
}

function pairing(sessions: WorkoutSession[], activities: ImportedActivity[], logs: WorkoutLog[] = sessions.map((row) => squat(row.id)),
  separated: Record<string, string[]> = {}): AppData {
  const profile = seedProfile('owner')
  return { ...EMPTY_DATA, profile, settings: { ...EMPTY_DATA.settings!, user_id: 'owner',
    addons: { ...EMPTY_DATA.settings?.addons, separated_watch_recordings: separated } } as AppData['settings'],
  workout_sessions: sessions, workout_logs: logs, imported_activities: activities }
}

function automaticWearableLinks(sessions: WorkoutSession[], activities: ImportedActivity[], owner: string): ImportedActivity[] {
  return storedJoins(pairing(sessions, activities), owner)
}

function session(overrides: Partial<WorkoutSession> = {}): WorkoutSession {
  return {
    id: overrides.id ?? 'session',
    user_id: overrides.user_id ?? 'owner',
    date: overrides.date ?? '2026-08-29',
    program_day_id: overrides.program_day_id ?? 'day',
    is_lite: false,
    is_deload: false,
    is_event_recovery: false,
    completed: true,
    quality_score: 1,
    started_at: overrides.started_at ?? '2026-08-29T10:00:00.000Z',
    completed_at: overrides.completed_at ?? '2026-08-29T11:00:00.000Z',
    notes: overrides.notes ?? 'Completed in APEX',
  }
}

function activity(id: string, overrides: Partial<ImportedActivity> = {}): ImportedActivity {
  return {
    id,
    user_id: overrides.user_id ?? 'owner',
    date: overrides.date ?? '2026-08-29',
    kind: overrides.kind ?? 'strength',
    activity: overrides.activity ?? 'Traditional Strength Training',
    duration_min: overrides.duration_min ?? 60,
    active_energy_kcal: overrides.active_energy_kcal,
    distance_km: overrides.distance_km,
    source: overrides.source ?? 'Constantin’s Apple Watch',
    healthkit_workout_id: overrides.healthkit_workout_id ?? `hk-${id}`,
    started_at: overrides.started_at ?? '2026-08-29T09:55:00.000Z',
    ended_at: overrides.ended_at ?? '2026-08-29T10:55:00.000Z',
    workout_name_key: overrides.workout_name_key ?? 'health.workout.traditional_strength_training',
    source_bundle_id: overrides.source_bundle_id ?? 'com.apple.health',
    apex_workout_session_id: overrides.apex_workout_session_id ?? null,
    hidden_at: overrides.hidden_at ?? null,
  }
}

test('Insights counts a Watch recording spanning two workouts once and keeps uncovered minutes', () => {
  const start = '2026-08-29T10:00:00Z', mid = '2026-08-29T10:30:00Z', end = '2026-08-29T11:00:00Z'
  const first = session({ id: 'first', started_at: start, completed_at: mid })
  const second = session({ id: 'second', started_at: mid, completed_at: end })
  const watch = activity('watch', { started_at: start, ended_at: end, active_energy_kcal: 400 })
  const data = pairing([first, second], [watch])
  assert.equal(watchRecordingPairs(data, 'owner').get(watch.id)?.id, first.id)
  const insights = (rows: ImportedActivity[]) => workoutInsights({ ownerID: 'owner', from: first.date, to: first.date,
    sessions: data.workout_sessions, logs: data.workout_logs, importedActivities: rows })
  const full = insights([watch])
  assert.equal(full.durationMinutes, 60)
  assert.equal(full.workouts, 2)
  assert.equal(full.sets, 2)
  assert.equal(full.activeEnergyKcal, 400)
  const partial = { ...watch, ended_at: '2026-08-29T10:40:00Z', duration_min: 40, apex_workout_session_id: first.id }
  const tail = activity('tail', { started_at: '2026-08-29T10:35:00Z', ended_at: '2026-08-29T10:45:00Z',
    duration_min: 10, apex_workout_session_id: first.id })
  assert.equal(insights([tail, partial, { ...watch, user_id: 'other' }]).durationMinutes, 60)
  assert.equal(insights([{ ...partial, ended_at: mid, duration_min: 30 }]).durationMinutes, 60)
  assert.equal(watch.apex_workout_session_id, null)
})

test('a Watch recording across midnight contributes its minutes and energy to the range once', () => {
  const start = '2026-08-29T23:30:00Z', mid = '2026-08-30T00:00:00Z', end = '2026-08-30T00:30:00Z'
  const first = session({ id: 'first', started_at: start, completed_at: mid })
  const second = session({ id: 'second', date: '2026-08-30', started_at: mid, completed_at: end })
  const watch = activity('watch', { started_at: start, ended_at: end, active_energy_kcal: 400, apex_workout_session_id: first.id })
  const summary = (from: string, to = from) => workoutInsights({ ownerID: 'owner', from, to, sessions: [first, second],
    logs: [squat(first.id), squat(second.id)], importedActivities: [watch] })
  const a = summary(first.date), b = summary(second.date), both = summary(first.date, second.date)
  assert.equal(a.durationMinutes, 60)
  assert.equal(b.workouts, 1)
  assert.equal(b.sets, 1)
  assert.equal(a.durationMinutes + b.durationMinutes, both.durationMinutes)
  assert.equal((a.activeEnergyKcal ?? 0) + (b.activeEnergyKcal ?? 0), 400)
})

test('a single earlier recording keeps its Avatar credit, and splitting one recording earns no bonus', () => {
  const days = ['2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16']
  const scores = (end: string, rows: ImportedActivity[]) => {
    const data = pairing(days.map(date => session({ id: date, date, started_at: date + 'T08:00:00Z', completed_at: date + end })), rows)
    data.profile = { ...data.profile!, baseline_date: '2026-12-01' }
    return computeEngine(data, days.at(-1)!, { rulesFrom: '2026-12-11' }).snapshots.at(-1)!
  }
  for (const [kind, stat] of [['strength', 'health'], ['endurance', 'endurance'], ['mobility', 'flexibility']] as const) {
    const key = { strength: 'traditional_strength_training', endurance: 'running', mobility: 'yoga' }[kind]
    const rows = days.map(date => activity(date, { date, kind, workout_name_key: 'health.workout.' + key, started_at: date + 'T06:43:00Z', ended_at: date + 'T07:41:00Z',
      duration_min: 58, active_energy_kcal: 152.8 }))
    const score = (input: ImportedActivity[]) => scores('T08:33:00Z', input)[stat]
    assert.ok(score(rows) > score([]), kind)
    assert.equal(score(rows.map(row => ({ ...row, apex_workout_session_id: row.date }))), score(rows), kind)
  }
  const whole = days.map(date => activity(date, { date, started_at: date + 'T08:00:00Z', ended_at: date + 'T09:00:00Z',
    active_energy_kcal: 700, apex_workout_session_id: date }))
  const halves = whole.flatMap(row => [
    { ...row, ended_at: row.date + 'T08:30:00Z', duration_min: 30, active_energy_kcal: 350 },
    { ...row, id: 'second-' + row.id, healthkit_workout_id: 'second-' + row.id,
      started_at: row.date + 'T08:30:00Z', duration_min: 30, active_energy_kcal: 350 },
  ])
  const early = days.map(date => activity('early-' + date, { date, started_at: date + 'T07:45:00Z',
    ended_at: date + 'T08:00:00Z', duration_min: 15, active_energy_kcal: 30, apex_workout_session_id: date }))
  assert.deepEqual(scores('T09:00:00Z', [...early, ...halves]), scores('T09:00:00Z', whole))
  assert.deepEqual(scores('T09:00:00Z', halves), scores('T09:00:00Z', whole))
})

function scoreLift(end: string, recordings: (date: string) => ImportedActivity[]) {
  const days = ['2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16']
  const data = pairing(days.map(date => session({ id: date, date, started_at: date + 'T08:00:00Z', completed_at: date + end })),
    days.flatMap(recordings))
  data.profile = { ...data.profile!, baseline_date: '2026-12-01' }
  return computeEngine(data, days.at(-1)!, { rulesFrom: '2026-12-11' }).snapshots.at(-1)!
}

test('Apple Health Other never gives a flexibility or intensity bonus, linked or standalone', () => {
  const end = 'T08:33:00Z'
  const baseline = scoreLift(end, () => [])
  for (const linked of [true, false]) {
    const other = scoreLift(end, date => [activity(date, { date, activity: 'Apple Health Workout', kind: 'mobility',
      workout_name_key: 'health.workout.other', started_at: date + 'T06:00:00Z', ended_at: date + 'T07:00:00Z',
      active_energy_kcal: 700, apex_workout_session_id: linked ? date : null })])
    assert.deepEqual(other, baseline)
  }
})

test('an attached run touching or briefly overlapping a lift keeps its separate minutes', () => {
  const end = 'T09:00:00Z'
  const score = (overlap: number, link: boolean) => scoreLift(end, date => [
    activity('run-' + date, { date, activity: 'Outdoor Run', kind: 'endurance', workout_name_key: 'health.workout.running',
      started_at: date + 'T07:30:00Z', ended_at: date + 'T08:0' + overlap + ':00Z', duration_min: 30 + overlap,
      apex_workout_session_id: link ? date : null }),
    activity(date, { date, started_at: date + 'T08:00:00Z', ended_at: date + end, apex_workout_session_id: date }),
  ]).endurance
  const before = score(0, false)
  assert.ok(before > scoreLift(end, () => []).endurance)
  assert.equal(score(0, true), before)
  assert.equal(score(2, true), before)
  const overlapping = scoreLift(end, date => [
    activity('other-' + date, { date, kind: 'mobility', workout_name_key: 'health.workout.other',
      started_at: date + 'T07:25:00Z', ended_at: date + 'T08:00:00Z', duration_min: 35, apex_workout_session_id: date }),
    activity('empty-' + date, { date, started_at: date + 'T07:27:00Z', ended_at: date + 'T08:00:00Z',
      duration_min: 0, apex_workout_session_id: date }),
    activity('run-' + date, { date, kind: 'endurance', workout_name_key: 'health.workout.running',
      started_at: date + 'T07:30:00Z', ended_at: date + 'T08:00:00Z', duration_min: 30, apex_workout_session_id: date }),
  ])
  assert.equal(overlapping.endurance, before)
})

test('a late Watch lift remains one workout while a preceding run keeps only its separate time', () => {
  const end = 'T08:33:00Z'
  const lift = (minute: number) => scoreLift(end, date => [activity(date, { date, started_at: date + 'T08:' + minute + ':00Z',
    ended_at: date + 'T08:58:00Z', duration_min: 58 - minute, apex_workout_session_id: date })])
  assert.deepEqual(lift(20), lift(10))
  for (const overlap of [20, 25]) {
    const run = (minutes: number) => scoreLift(end, date => [activity(date, { date, kind: 'endurance',
      activity: 'Outdoor Run', workout_name_key: 'health.workout.running', duration_min: minutes,
      started_at: date + 'T07:' + (20 + overlap) + ':00Z', ended_at: date + 'T08:' + (minutes === 40 ? overlap : '00') + ':00Z',
      apex_workout_session_id: date })])
    const before = run(40 - overlap).endurance
    assert.ok(before > scoreLift(end, () => []).endurance)
    assert.equal(run(40).endurance, before)
  }
})

test('an abandoned clock cannot turn a simultaneous recording into a second sport', () => {
  const copy = (offset: number) => (date: string) => [activity(date, { date, kind: 'endurance', activity: 'Running',
    workout_name_key: 'health.workout.running',
    started_at: new Date(Date.parse(date + 'T08:00:00Z') + offset * 1000).toISOString(),
    ended_at: new Date(Date.parse(date + 'T09:00:00Z') + offset * 1000).toISOString(),
    duration_min: 60, active_energy_kcal: 600, apex_workout_session_id: date })]
  const closed = scoreLift('T09:00:00Z', copy(0))
  for (const offset of [-59, -1, 0, 1, 59]) assert.deepEqual(scoreLift('T15:10:00Z', copy(offset)), closed)
  for (const offset of [-60, 60]) assert.ok(scoreLift('T15:10:00Z', copy(offset)).endurance > closed.endurance)
})

test('briefly overlapping same-sport recordings and surrounding other sports keep their uncovered minutes', () => {
  const days = ['2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16']
  const scoreWith = (
    end: string,
    makeLogs: (sessionId: string) => WorkoutLog[],
    makeRecordings: (date: string) => ImportedActivity[],
  ) => {
    const sessions = days.map(date => session({ id: date, date, started_at: date + 'T08:00:00Z', completed_at: date + end }))
    const data = pairing(sessions, days.flatMap(makeRecordings), sessions.flatMap(s => makeLogs(s.id)))
    data.profile = { ...data.profile!, baseline_date: '2026-12-01' }
    return computeEngine(data, days.at(-1)!, { rulesFrom: '2026-12-11' }).snapshots.at(-1)!
  }
  const baseline = scoreLift('T08:30:00Z', () => [])

  // Same sport sharing 1 minute: Watch run (08:29-09:29) on a logged run (08:00-08:30) keeps its 59 uncovered minutes.
  const runLog = (id: string): WorkoutLog[] => [{
    id: `run-${id}`, user_id: 'owner', session_id: id, exercise_id: null, exercise_name: 'Outdoor Run',
    movement_id: 'run_outdoor', set_no: 1, weight_kg: null, reps: null, duration_seconds: 1800,
    distance_meters: 5000, rir: null, skipped: false, override_flag: false, created_at: '',
  }]
  const yogaLog = (id: string): WorkoutLog[] => [{
    id: `yoga-${id}`, user_id: 'owner', session_id: id, exercise_id: null, exercise_name: 'Pigeon Pose',
    movement_id: 'pigeon_pose', set_no: 1, weight_kg: null, reps: null, duration_seconds: 60,
    rir: null, skipped: false, override_flag: false, created_at: '',
  }]
  const mixedLog = (id: string): WorkoutLog[] => [squat(id), ...runLog(id)]
  const touchingRun = scoreWith('T08:30:00Z', mixedLog, date => [activity('run-' + date, {
    date, kind: 'endurance', activity: 'Outdoor Run', workout_name_key: 'health.workout.running',
    started_at: date + 'T07:30:00Z', ended_at: date + 'T08:01:00Z', duration_min: 31, active_energy_kcal: 310,
    apex_workout_session_id: date,
  })])
  assert.ok(touchingRun.endurance > baseline.endurance, 'a run sharing 1 min with a mixed session keeps its 30 uncovered minutes')

  // Same sport strength sharing 1 minute (08:24-09:24 on 08:00-08:25) keeps its uncovered minutes, matching loose/touching.
  const liftOverlap1 = scoreLift('T08:25:00Z', date => [activity('lift-' + date, {
    date, started_at: date + 'T08:24:00Z', ended_at: date + 'T09:24:00Z', duration_min: 60,
    active_energy_kcal: 360, apex_workout_session_id: date,
  })])
  const liftTouching = scoreLift('T08:25:00Z', date => [activity('lift-' + date, {
    date, started_at: date + 'T08:25:00Z', ended_at: date + 'T09:25:00Z', duration_min: 60,
    active_energy_kcal: 360, apex_workout_session_id: date,
  })])
  assert.equal(liftOverlap1.health, liftTouching.health, 'a Watch lift sharing 1 min keeps its 59 uncovered minutes')

  // Workout without logged sets: a Watch yoga or run sharing 1 min still keeps its uncovered minutes.
  const noSetsRun = scoreWith('T08:30:00Z', () => [], date => [activity('run-' + date, {
    date, kind: 'endurance', activity: 'Outdoor Run', workout_name_key: 'health.workout.running',
    started_at: date + 'T07:30:00Z', ended_at: date + 'T08:01:00Z', duration_min: 31, active_energy_kcal: 310,
    apex_workout_session_id: date,
  })])
  assert.ok(noSetsRun.endurance > baseline.endurance, 'a run sharing 1 min with a no-sets session keeps its uncovered minutes')
  const noSetsYoga = scoreWith('T08:30:00Z', () => [], date => [activity('yoga-' + date, {
    date, kind: 'mobility', activity: 'Yoga', workout_name_key: 'health.workout.yoga',
    started_at: date + 'T08:29:00Z', ended_at: date + 'T09:29:00Z', duration_min: 60, active_energy_kcal: 180,
    apex_workout_session_id: date,
  })])
  assert.ok(noSetsYoga.flexibility > baseline.flexibility, 'a yoga session sharing 1 min keeps its uncovered minutes')
  const yogaTouching = scoreWith('T08:30:00Z', yogaLog, date => [activity('yoga-' + date, {
    date, kind: 'mobility', activity: 'Yoga', workout_name_key: 'health.workout.yoga',
    started_at: date + 'T08:29:00Z', ended_at: date + 'T09:29:00Z', duration_min: 60, active_energy_kcal: 180,
    apex_workout_session_id: date,
  })])
  assert.ok(yogaTouching.flexibility > baseline.flexibility)

  // Other sport starting 59 s vs 61 s after the lift has no 60-second cliff.
  const hikeAt = (sec: string) => scoreLift('T08:33:00Z', date => [activity('hike-' + date, {
    date, kind: 'endurance', activity: 'Hiking', workout_name_key: 'health.workout.hiking',
    started_at: date + 'T' + sec + 'Z', ended_at: date + 'T09:10:00Z', duration_min: 69, active_energy_kcal: 414,
    apex_workout_session_id: date,
  })]).endurance
  assert.ok(hikeAt('08:00:59') > baseline.endurance, 'a hike starting 59 s after a lift keeps its minutes after the lift')
  assert.equal(hikeAt('08:00:59'), hikeAt('08:01:01'), 'no 60-second step discontinuity for another sport')

  // Other sport ending with the lift vs 1 min early, and a 3-hour hike enclosing a 20-min lift.
  const hikeEndsAt = (endTime: string, minutes: number) => scoreLift('T08:20:00Z', date => [activity('hike-' + date, {
    date, kind: 'endurance', activity: 'Hiking', workout_name_key: 'health.workout.hiking',
    started_at: date + 'T07:00:00Z', ended_at: date + 'T' + endTime + 'Z', duration_min: minutes,
    active_energy_kcal: minutes * 6, apex_workout_session_id: date,
  })]).endurance
  assert.ok(hikeEndsAt('08:20:00', 80) > baseline.endurance, 'a hike ending with the lift keeps its 60 min before the lift')
  assert.equal(hikeEndsAt('08:20:00', 80), hikeEndsAt('08:19:00', 79))
  assert.ok(hikeEndsAt('10:00:00', 180) > baseline.endurance, 'a 3-hour hike enclosing a 20-min lift keeps its 160 uncovered minutes')
})

test('normal workout credit changes smoothly at every second of overlap', () => {
  const start = Date.parse('2026-08-29T08:00:00Z'), end = start + 3_600_000
  let last = 60, largest = 0
  for (let seconds = 0; seconds <= 3600; seconds++) {
    const from = end - seconds * 1000
    const row = activity('watch', { started_at: new Date(from).toISOString(), ended_at: new Date(from + 3_600_000).toISOString(),
      apex_workout_session_id: 'one' })
    const credit = 60 * recordingCoverage([row], { start, end }).creditParts.get(row.id)!
    largest = Math.max(largest, Math.abs(credit - last))
    last = credit
  }
  assert.ok(Math.abs(largest - 2 / 60) < 1e-6, String(largest))
})

test('restarted Watch shares one allowance and a stale timer takes only the nearest start', () => {
  const start = Date.parse('2026-08-29T08:00:00Z')
  const stamp = (minutes: number) => new Date(start + minutes * 60_000).toISOString()
  const row = (from: number, to: number, walk = false) => activity(String(from), {
    started_at: stamp(from), ended_at: stamp(to), duration_min: to - from, apex_workout_session_id: 'one',
    ...(walk ? { kind: 'endurance', activity: 'Outdoor Walk', workout_name_key: 'health.workout.outdoor_walk' } : {}),
  })
  function credit(...rows: ImportedActivity[]) {
    const { creditParts } = recordingCoverage(rows, { start, end: start + 3_600_000 })
    return rows.reduce((sum, r) => sum + r.duration_min * creditParts.get(r.id)!, 0)
  }
  function mirrors(...rows: ImportedActivity[]) {
    return [...recordingCoverage(rows, { start, end: start + 12 * 3_600_000 }, false).mirrors]
  }
  const nearest = row(1, 25), edge = row(-10, 2, true), late = row(420, 480, true)
  assert.deepEqual([credit(row(-15, 75)), credit(row(31, 75), row(-15, 30)), credit(row(-30, 10), row(50, 90)),
    credit(row(-15, 5), row(2, 8)), credit(row(-15, 30), row(90, 110))].map(n => +n.toFixed(3)), [20, 20, 50, 7, 25])
  assert.deepEqual(mirrors(late, nearest, edge), [nearest.id])
  assert.deepEqual(mirrors(edge, late), [edge.id])
  assert.deepEqual(mirrors(row(11, 45), late), [])
})

test('linked recordings credit unshared minutes without a one-third cliff and treat unlogged stale timers as one workout', () => {
  const days = ['2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16']
  const runLog = (id: string): WorkoutLog[] => [{
    id: `run-${id}`, user_id: 'owner', session_id: id, exercise_id: null, exercise_name: 'Outdoor Run',
    movement_id: 'run_outdoor', set_no: 1, weight_kg: null, reps: null, duration_seconds: 1800,
    distance_meters: 5000, rir: null, skipped: false, override_flag: false, created_at: '',
  }]
  const scoreWith = (
    start: string,
    end: string,
    makeLogs: (sessionId: string) => WorkoutLog[],
    makeRecordings: (date: string) => ImportedActivity[],
  ) => {
    const sessions = days.map(date => session({ id: date, date, started_at: date + 'T' + start + 'Z', completed_at: date + 'T' + end + 'Z' }))
    const data = pairing(sessions, days.flatMap(makeRecordings), sessions.flatMap(s => makeLogs(s.id)))
    data.profile = { ...data.profile!, baseline_date: '2026-12-01' }
    return computeEngine(data, days.at(-1)!, { rulesFrom: '2026-12-11' }).snapshots.at(-1)!
  }
  const watchRec = (kind: 'strength' | 'endurance' | 'mobility', act: string, key: string, from: string, to: string) =>
    (date: string): ImportedActivity[] => {
      const s = Date.parse(`${date}T${from}Z`), e = Date.parse(`${date}T${to}Z`)
      const mins = Math.round((e - s) / 60_000)
      return [activity(`w-${date}`, {
        date, kind, activity: act, workout_name_key: key, duration_min: mins,
        active_energy_kcal: mins * 6, started_at: new Date(s).toISOString(), ended_at: new Date(e).toISOString(),
        apex_workout_session_id: date,
      })]
    }

  // No one-third cliff: 20 min vs 19 min (and 1,200 s vs 1,199 s) shared on a 60-min run.
  const run19 = scoreWith('08:00:00', '09:00:00', runLog, watchRec('endurance', 'Outdoor Run', 'health.workout.running', '08:41:00', '09:41:00'))
  const run20 = scoreWith('08:00:00', '09:00:00', runLog, watchRec('endurance', 'Outdoor Run', 'health.workout.running', '08:40:00', '09:40:00'))
  assert.ok(Math.abs(run20.endurance - run19.endurance) <= 0.25, `sharing 20 vs 19 min must be smooth (${run20.endurance} vs ${run19.endurance})`)
  assert.ok(run20.endurance > 54)

  const run1199 = scoreWith('08:00:00', '09:00:00', runLog, watchRec('endurance', 'Outdoor Run', 'health.workout.running', '08:40:01', '09:40:01'))
  assert.equal(run20.endurance, run1199.endurance, '1 second across 1/3 must not flip endurance')

  // Same-sport 30-min run/lift sharing 10:00 vs 9:54 with 60-min Watch recording.
  const liftAt = scoreWith('08:00:00', '08:30:00', id => [squat(id)], watchRec('strength', 'Traditional Strength Training', 'health.workout.traditional_strength_training', '08:20:00', '09:20:00'))
  const liftPast = scoreWith('08:00:00', '08:30:00', id => [squat(id)], watchRec('strength', 'Traditional Strength Training', 'health.workout.traditional_strength_training', '08:20:06', '09:20:06'))
  assert.equal(liftAt.health, liftPast.health, '6 seconds across 1/3 must not flip strength health')

  // A 3 h 52 min Watch run sharing 31 min with a 79-min mixed session keeps its uncovered minutes.
  const longRun = scoreWith('09:06:00', '10:25:00', id => [squat(id), ...runLog(id)],
    watchRec('endurance', 'Outdoor Run', 'health.workout.running', '09:54:00', '13:46:00'))
  assert.ok(longRun.endurance > 55, '3h52m run sharing 31 min must keep its uncovered minutes')

  // Logged sets vs no sets on the same 08:00-08:30 clock with a late Watch lift 08:10-08:45 agree and match no-Watch.
  const noWatch = scoreWith('08:00:00', '08:30:00', () => [], () => [])
  const noSetsLateLift = scoreWith('08:00:00', '08:30:00', () => [],
    watchRec('strength', 'Traditional Strength Training', 'health.workout.traditional_strength_training', '08:10:00', '08:45:00'))
  const squatLateLift = scoreWith('08:00:00', '08:30:00', id => [squat(id)],
    watchRec('strength', 'Traditional Strength Training', 'health.workout.traditional_strength_training', '08:10:00', '08:45:00'))
  assert.equal(noSetsLateLift.health, squatLateLift.health, 'unlogged workout must not diverge from logged workout for same Watch copy')
  assert.equal(noSetsLateLift.health, noWatch.health, 'Watch copy overhang must not pay extra Health over no Watch')

  const lateWalk = scoreWith('08:00:00', '20:00:00', () => [],
    watchRec('endurance', 'Outdoor Walk', 'health.workout.outdoor_walk', '15:00:00', '16:00:00'))
  assert.deepEqual([run19.endurance, run20.endurance, run1199.endurance, longRun.endurance], [55.2, 55.1, 55.1, 56.5])
  assert.equal(lateWalk.endurance, 56.5)

  // Abandoned (>6 h) workout without logged sets: unknown sport is treated as a copy regardless of 60 s or 2 min offset.
  const staleRun59 = scoreWith('08:00:00', '15:10:00', () => [], watchRec('endurance', 'Outdoor Run', 'health.workout.running', '08:00:59', '09:05:00'))
  const staleRun61 = scoreWith('08:00:00', '15:10:00', () => [], watchRec('endurance', 'Outdoor Run', 'health.workout.running', '08:01:01', '09:05:00'))
  assert.equal(staleRun61.endurance, staleRun59.endurance, 'abandoned no-sets timer must have no 60 s cliff for Watch run')
  assert.equal(staleRun61.endurance, 50)

  const staleLift30 = scoreWith('08:00:00', '15:10:00', () => [], watchRec('strength', 'Traditional Strength Training', 'health.workout.traditional_strength_training', '08:00:30', '09:00:30'))
  const staleLift120 = scoreWith('08:00:00', '15:10:00', () => [], watchRec('strength', 'Traditional Strength Training', 'health.workout.traditional_strength_training', '08:02:00', '09:02:00'))
  assert.equal(staleLift120.health, staleLift30.health, 'abandoned no-sets timer with 2-min late Watch lift must not pay extra Health')
})

test('leaving the lift timer open past six hours uses its Watch clock without a second workout bonus', () => {
  const mirror = (date: string) => [activity(date, { date, started_at: date + 'T08:00:00Z', ended_at: date + 'T09:05:00Z',
    duration_min: 65, active_energy_kcal: 700, apex_workout_session_id: date })]
  const closed = scoreLift('T09:05:00Z', mirror)
  assert.ok(closed.health > scoreLift('T15:10:00Z', () => []).health)
  assert.deepEqual(scoreLift('T15:10:00Z', mirror), closed)
})

test('attaching earlier Watch restarts preserves Avatar Health without independent workout credit', () => {
  const days = ['2026-12-12', '2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16']
  const sessions = days.map(date => session({ id: date, date, started_at: date + 'T08:00:00Z', completed_at: date + 'T08:33:00Z' }))
  const recordings = days.flatMap(date => [
    activity('first-' + date, { date, started_at: date + 'T06:43:00Z', ended_at: date + 'T07:41:00Z', duration_min: 58, active_energy_kcal: 152.8 }),
    activity('second-' + date, { date, started_at: date + 'T07:41:00Z', ended_at: date + 'T08:00:00Z', duration_min: 19, active_energy_kcal: 45.7 }),
    activity('last-' + date, { date, started_at: date + 'T08:08:00Z', ended_at: date + 'T10:12:00Z', duration_min: 124, active_energy_kcal: 315.4, apex_workout_session_id: date }),
  ])
  const joined = recordings.map(row => ({ ...row, apex_workout_session_id: row.date }))
  const health = (rows: ImportedActivity[]) => {
    const data = pairing(sessions, rows)
    data.profile = { ...data.profile!, baseline_date: '2026-12-01' }
    return computeEngine(data, '2026-12-16', { rulesFrom: '2026-12-11' }).snapshots.at(-1)!.health
  }
  assert.deepEqual(signalBearingImportedActivitiesForOwner(pairing(sessions, joined)), [])
  assert.ok(health(joined) >= health(recordings))
  assert.ok(health(joined) > health([]))
})

test('one overlapping wearable workout links at the inclusive five-minute boundary', () => {
  const workout = session()
  const boundary = activity('boundary')

  assert.deepEqual(
    automaticWearableLinks([workout], [boundary], 'owner').map((row) => [row.id, row.apex_workout_session_id]),
    [['boundary', 'session']],
  )

  const endedBeforeAPEX = activity('ended-before', {
    started_at: '2026-08-29T09:50:00.000Z',
    ended_at: '2026-08-29T09:59:59.000Z',
  })
  assert.deepEqual(automaticWearableLinks([workout], [endedBeforeAPEX], 'owner'), [])
})

// Rewritten on purpose for the iPhone rule (WearableWorkoutLinking.pairs): it no longer refuses when two recordings fit.
test('a workout recorded twice keeps both recordings, and a recording goes to the workout it shares most time with', () => {
  const workout = session()
  // The Watch workout was ended and started again halfway: both recordings are this workout.
  const firstHalf = activity('first-half', { started_at: '2026-08-29T09:58:00.000Z', ended_at: '2026-08-29T10:30:00.000Z' })
  const secondHalf = activity('second-half', { started_at: '2026-08-29T10:30:00.000Z', ended_at: '2026-08-29T11:02:00.000Z' })
  assert.deepEqual(automaticWearableLinks([workout], [firstHalf, secondHalf], 'owner')
    .map((row) => [row.id, row.apex_workout_session_id]), [['first-half', 'session'], ['second-half', 'session']])

  const early = session({ id: 'early', started_at: '2026-08-29T10:00:00.000Z', completed_at: '2026-08-29T10:30:00.000Z' })
  const late = session({ id: 'late', started_at: '2026-08-29T10:30:00.000Z', completed_at: '2026-08-29T11:00:00.000Z' })
  const across = activity('across', { started_at: '2026-08-29T10:05:00.000Z', ended_at: '2026-08-29T10:50:00.000Z' })
  // It shares 25 minutes with the first and 20 with the second.
  assert.deepEqual(automaticWearableLinks([early, late], [across], 'owner').map((row) => row.apex_workout_session_id), ['early'])
})

function splitWorkout(recordings: ImportedActivity[], separated: Record<string, string[]> = {}) {
  const workout = session({ started_at: '2026-08-29T13:55:00Z', completed_at: '2026-08-29T15:50:00Z' })
  const data = pairing([workout], recordings, undefined, separated)
  const history = finishedWorkoutHistoryForDate(data, workout.date)
  const item = history.find((row) => row.kind === 'apex')
  assert.ok(item?.linkedWearable)
  const insights = workoutInsights({ ownerID: 'owner', from: workout.date, to: workout.date, sessions: data.workout_sessions,
    logs: data.workout_logs, importedActivities: data.imported_activities, settings: data.settings })
  return { data, history, linked: item.linkedWearable, insights }
}

const beforeRestart = activity('before', { started_at: '2026-08-29T13:55:00Z', ended_at: '2026-08-29T15:20:00Z',
  duration_min: 85, active_energy_kcal: 410.4 })
const afterRestart = activity('after', { started_at: '2026-08-29T15:20:00Z', ended_at: '2026-08-29T15:50:00Z',
  duration_min: 30, active_energy_kcal: 155.4 })

test('a Watch restart at 15:20 in a 13:55–15:50 guided lift contributes both parts to one receipt and one daily total', () => {
  for (const rows of [
    [afterRestart, beforeRestart],
    [{ ...beforeRestart, apex_workout_session_id: 'session' }, afterRestart],
    [beforeRestart, afterRestart].map((row) => ({ ...row, apex_workout_session_id: 'session' })),
  ]) {
    const { data, history, linked, insights } = splitWorkout(rows)
    assert.equal(history.length, 1)
    assert.equal(linked.duration_min, 115)
    assert.equal(linked.active_energy_kcal, 565.8)
    assert.equal(linked.distance_km, null)
    assert.equal(linked.started_at, beforeRestart.started_at)
    assert.equal(linked.ended_at, afterRestart.ended_at)
    assert.deepEqual(linked.recordings.map((row) => row.id), ['before', 'after'])
    assert.equal(externalWorkoutReceiptPresentation(linked, 'en', 'UTC', (value) => value).energy, '566 kcal')
    assert.equal(insights.workouts, 1)
    assert.equal(insights.durationMinutes, 115)
    assert.equal(insights.activeEnergyKcal, linked.active_energy_kcal)
    assert.equal(trainingProfile(data, [], '2026-08-29').workouts, 1)
    assert.deepEqual(signalBearingImportedActivitiesForOwner(data), [])
    assert.equal(beforeRestart.duration_min, 85)
  }
})

test('overlap, duplicates and gaps use only recorded time on both the receipt and daily totals', () => {
  const overlap = activity('overlap', { started_at: '2026-08-29T15:10:00Z', ended_at: '2026-08-29T15:30:00Z',
    duration_min: 20, active_energy_kcal: 100, distance_km: 1 })
  const tail = activity('tail', { started_at: '2026-08-29T15:40:00Z', ended_at: '2026-08-29T15:50:00Z',
    duration_min: 10, active_energy_kcal: null })
  const { linked, insights } = splitWorkout([tail, overlap, { ...overlap, id: 'copy', healthkit_workout_id: 'copy-hk' }, beforeRestart])
  assert.equal(linked.duration_min, 105)
  assert.equal(linked.active_energy_kcal, 460.4)
  assert.equal(linked.distance_km, 1, 'the earlier segment had no distance measurement')
  assert.equal(insights.activeEnergyKcal, linked.active_energy_kcal)
  assert.equal(insights.durationMinutes, linked.duration_min)
  assert.equal(insights.distanceKm, linked.distance_km)
})

test('a stored or hidden Health workout never rejoins as a new segment through another local copy', () => {
  const copy = { ...afterRestart, id: 'local-copy', healthkit_workout_id: 'HK-AFTER' }
  for (const existing of [
    { ...afterRestart, apex_workout_session_id: 'another-workout' },
    { ...afterRestart, hidden_at: '2026-08-29T16:00:00Z' },
  ]) {
    const { data, linked, insights } = splitWorkout([copy, beforeRestart, existing])
    assert.deepEqual(storedJoins(data, 'owner').map((row) => row.id), ['before'])
    assert.equal(linked.active_energy_kcal, beforeRestart.active_energy_kcal)
    assert.equal(insights.activeEnergyKcal, existing.hidden_at ? 410.4 : 565.8)
    assert.deepEqual(signalBearingImportedActivitiesForOwner(data), [])
  }
})

test('separating one of several stored Watch segments keeps its siblings linked and leaves daily energy intact', () => {
  const rows = [beforeRestart, afterRestart].map((row) => ({ ...row, apex_workout_session_id: 'session' }))
  const { data, linked } = splitWorkout(rows)
  const separated = separateWatchRecordings(data, [linked.recordings[1].id], 'session', 'owner')
  assert.ok(separated)
  assert.deepEqual(separated.unlinked.map((row) => row.id), ['after'])
  const apart = splitWorkout([rows[0], ...separated.unlinked], separated.addons.separated_watch_recordings as Record<string, string[]>)
  assert.equal(apart.linked.active_energy_kcal, 410.4)
  assert.equal(apart.insights.activeEnergyKcal, 565.8)
  assert.deepEqual(apart.history.map((item) => item.id).sort(), ['after', 'session'])
})

test('a missing calorie measurement cannot mask valid energy from a second overlapping source', () => {
  const missing = { ...beforeRestart, id: 'a', healthkit_workout_id: 'hk-a', active_energy_kcal: null }
  const { linked, insights } = splitWorkout([missing, beforeRestart])
  assert.equal(linked.active_energy_kcal, 410.4)
  assert.equal(insights.activeEnergyKcal, 410.4)
  assert.equal(linked.duration_min, 85)
  assert.equal(splitWorkout([missing]).linked.active_energy_kcal, null)
})

test('the dayline and stats sheet show the full Watch receipt while the app timestamps stay editable', () => {
  const short = session({ started_at: '2026-08-29T15:12:00Z', completed_at: '2026-08-29T15:45:00Z' })
  const rows = [beforeRestart, afterRestart].map((row) => ({ ...row, apex_workout_session_id: short.id }))
  const data = pairing([short], rows)
  const watch = linkedWearablesForDate(data, short.date).get(short.id)
  assert.ok(watch)
  const receipt = externalWorkoutReceiptPresentation(watch, 'en', 'UTC', (value) => value)
  assert.equal(receipt.duration, '1h 55min')
  assert.equal(receipt.energy, '566 kcal')
  assert.equal(data.workout_sessions[0].started_at, '2026-08-29T15:12:00Z')
  assert.equal(data.workout_sessions[0].completed_at, '2026-08-29T15:45:00Z')
  assert.equal(linkedWearablesForDate(data, '2026-08-30').size, 0)
  assert.equal(linkedWearablesForDate(pairing([short], []), short.date).size, 0)
  for (const path of ['workout/WorkoutStatsSheet', 'food/MealDayline']) {
    const source = readFileSync(new URL(`../src/components/${path}.tsx`, import.meta.url), 'utf8')
    assert.match(source, /<WorkoutWatchSummary session=/)
  }
})

test('a split receipt excludes separate, foreign, hidden, mirrored and short non-strength recordings', () => {
  const walk = activity('walk', { ...afterRestart, kind: 'endurance', activity: 'Walking',
    workout_name_key: 'health.workout.outdoor_walk', healthkit_workout_id: 'hk-walk' })
  const { data, linked, history, insights } = splitWorkout([beforeRestart, afterRestart, walk,
    { ...beforeRestart, id: 'foreign', user_id: 'different', hidden_at: '2026-08-29T16:00:00Z' },
    activity('hidden', { hidden_at: '2026-08-29T16:00:00Z', started_at: beforeRestart.started_at, ended_at: afterRestart.ended_at }),
    activity('mirror', { source_bundle_id: 'ch.apexperformance.APEX.watchkitapp', started_at: beforeRestart.started_at, ended_at: afterRestart.ended_at }),
  ], { 'hk-after': ['session'] })
  assert.deepEqual(storedJoins(data, 'owner').map((row) => row.id), ['before'])
  assert.equal(linked.active_energy_kcal, beforeRestart.active_energy_kcal)
  assert.deepEqual(history.filter((row) => row.kind === 'external').map((row) => row.id).sort(), ['after', 'walk'])
  assert.equal(insights.workouts, 3)
})

test('a recording joins a workout whose sets name its kind, or the only one it shares its time with, and never one it was separated from', () => {
  const workout = session()
  const run = activity('run', { kind: 'endurance', activity: 'Running', workout_name_key: 'health.workout.running' })
  // The only workout it shares its time with, whatever its kind: squats the Watch recorded as a run.
  assert.deepEqual(automaticWearableLinks([workout], [run], 'owner').map((row) => row.apex_workout_session_id), ['session'])
  // A workout whose sets name no kind (a done check, a warm-up, a day closed as finished): the shared time decides.
  assert.deepEqual(storedJoins(pairing([workout], [run], []), 'owner').map((row) => row.apex_workout_session_id), ['session'])
  // "Not this workout" keeps that pair apart on every read, and the recording stays free for another workout.
  const lifted = activity('lifted')
  assert.deepEqual(storedJoins(pairing([workout], [lifted], undefined, { 'HK-LIFTED': ['SESSION'] }), 'owner'), [])
  assert.deepEqual(storedJoins(pairing([workout], [lifted], undefined, { 'hk-lifted': ['another-workout'] }), 'owner')
    .map((row) => row.id), ['lifted'])
})

// iPhone testALiftTheWatchRecordedAsHIITOrOtherIsOneWorkoutAndKindOnlyChoosesAmongSeveral
test('a lift the Watch recorded as HIIT or Other is one workout, and kind only chooses among several', () => {
  const lifting = session({ id: 'lifting', started_at: '2026-08-29T18:00:00.000Z', completed_at: '2026-08-29T18:40:00.000Z' })
  const yoga = session({ id: 'yoga', started_at: '2026-08-29T18:10:00.000Z', completed_at: '2026-08-29T18:50:00.000Z' })
  const pigeon: WorkoutLog = { id: 'pigeon', user_id: 'owner', session_id: 'yoga', exercise_id: null, exercise_name: 'Pigeon Pose',
    movement_id: 'pigeon_pose', set_no: 1, weight_kg: null, reps: null, rir: null, duration_seconds: 60, skipped: false,
    override_flag: false, created_at: '' }
  const hiit = (id: string, started_at: string, ended_at: string) => activity(id, { kind: 'endurance',
    activity: 'High Intensity Interval Training', workout_name_key: 'health.workout.high_intensity_interval_training', started_at, ended_at })
  const check = (sessions: WorkoutSession[], logs: WorkoutLog[], recording: ImportedActivity, joins: string | null, label: string,
    separated: Record<string, string[]> = {}) => {
    const data = pairing(sessions, [recording], logs, separated)
    assert.deepEqual(storedJoins(data, 'owner').map((row) => row.apex_workout_session_id), joins ? [joins] : [], label)
    const workouts = sessions.length + (joins ? 0 : 1)
    assert.equal(workoutInsights({ ownerID: 'owner', from: '2026-08-24', to: '2026-08-30', sessions, logs, exercises: [],
      importedActivities: [recording], settings: data.settings }).workouts, workouts, label)
    assert.equal(trainingProfile(data, [], '2026-08-30').workouts, workouts, label)
    assert.equal(signalBearingImportedActivitiesForOwner(data).length, joins ? 0 : 1, label)
  }
  check([lifting], [squat('lifting')], hiit('hiit', '2026-08-29T17:58:00.000Z', '2026-08-29T18:41:00.000Z'), 'lifting',
    'lifting with an overlapping HIIT recording is one workout')
  check([lifting], [squat('lifting')], activity('other', { kind: 'mobility', activity: 'Other', workout_name_key: 'health.workout.other',
    started_at: '2026-08-29T17:58:00.000Z', ended_at: '2026-08-29T18:41:00.000Z' }), 'lifting',
  'lifting with an overlapping Other recording is one workout')

  // The recording shares more time with the yoga, but only the lifting is of its kind.
  check([lifting, yoga], [squat('lifting'), pigeon], activity('strength', { started_at: '2026-08-29T18:12:00.000Z',
    ended_at: '2026-08-29T18:50:00.000Z' }), 'lifting', 'of two overlapping workouts the one of its kind')
  check([lifting, yoga], [squat('lifting'), pigeon], hiit('hiit', '2026-08-29T18:12:00.000Z', '2026-08-29T18:50:00.000Z'), null,
    'of two overlapping workouts neither of its kind: which one is not known')

  check([lifting], [squat('lifting')], hiit('hiit', '2026-08-29T17:58:00.000Z', '2026-08-29T18:41:00.000Z'), null,
    'separated stays separated', { 'hk-hiit': ['lifting'] })

  // Of another kind, it is the only workout it shares its time with only when that time is half the workout's or more.
  const open = session({ id: 'open', started_at: '2026-08-29T08:00:00.000Z', completed_at: '2026-08-29T20:00:00.000Z' })
  const hour = session({ id: 'hour', started_at: '2026-08-29T18:00:00.000Z', completed_at: '2026-08-29T19:00:00.000Z' })
  const outside = (id: string, key: string, started_at: string, ended_at: string) => activity(id, { kind: 'endurance',
    activity: key, workout_name_key: `health.workout.${key}`, started_at, ended_at })
  check([open], [squat('open')], outside('run', 'running', '2026-08-29T18:00:00.000Z', '2026-08-29T18:45:00.000Z'), null,
    'a lift left open from 08:00 to 20:00 and a 45-minute run at 18:00 stay two workouts')
  check([hour], [squat('hour')], hiit('hiit', '2026-08-29T18:05:00.000Z', '2026-08-29T18:55:00.000Z'), 'hour',
    'a 60-minute lift the Watch recorded as HIIT for 50 minutes is one workout')
  check([hour], [squat('hour')], outside('walk', 'outdoor_walk', '2026-08-29T18:20:00.000Z', '2026-08-29T18:40:00.000Z'), null,
    'a 20-minute walk inside a 60-minute lift stays its own workout')
  check([lifting], [squat('lifting')], outside('long', 'running', '2026-08-29T17:25:00.000Z', '2026-08-29T18:55:00.000Z'),
    'lifting', 'a 90-minute recording of another kind around a 40-minute workout joins it')

  // A quick log has no time of its own, so kind still decides there.
  const quick = { ...session({ id: 'quick', completed_at: '2026-08-29T21:40:00.000Z' }), started_at: null }
  check([quick], [squat('quick')], hiit('hiit', '2026-08-29T12:10:00.000Z', '2026-08-29T12:55:00.000Z'), null,
    "a quick log and the day's one recording of another kind stay apart")
})

test('a quick log without its own time takes the single recording that can be it, when read and not stored', () => {
  const quick = { ...session({ id: 'quick', completed_at: '2026-08-29T18:00:00.000Z' }), started_at: null }
  const recording = activity('evening', { started_at: '2026-08-29T17:00:00.000Z', ended_at: '2026-08-29T17:45:00.000Z' })
  assert.equal(watchRecordingPairs(pairing([quick], [recording]), 'owner').get('evening')?.id, 'quick')
  assert.deepEqual(storedJoins(pairing([quick], [recording]), 'owner'), [])
  // Two recordings of its kind that day, or another strength workout that day: no single pairing, so none.
  const second = activity('second', { started_at: '2026-08-29T07:00:00.000Z', ended_at: '2026-08-29T07:40:00.000Z' })
  assert.equal(watchRecordingPairs(pairing([quick], [recording, second]), 'owner').size, 0)
  const other = { ...session({ id: 'other', completed_at: '2026-08-29T08:00:00.000Z' }), started_at: null }
  assert.equal(watchRecordingPairs(pairing([quick, other], [recording]), 'owner').size, 0)
})

test('Workout insights, the 90-day profile and the history read a paired recording as the workout, once', () => {
  const quick = { ...session({ id: 'quick', date: '2026-11-04', completed_at: '2026-11-04T18:00:00.000Z' }), started_at: null }
  const recording = activity('evening', { date: '2026-11-04', started_at: '2026-11-04T17:00:00.000Z', ended_at: '2026-11-04T17:45:00.000Z', duration_min: 45 })
  const data = pairing([quick], [recording])
  const insights = workoutInsights({ ownerID: 'owner', from: '2026-11-01', to: '2026-11-07', sessions: data.workout_sessions,
    logs: data.workout_logs, exercises: [], importedActivities: data.imported_activities, settings: data.settings })
  assert.equal(insights.workouts, 1)
  assert.equal(insights.durationMinutes, 45)
  assert.equal(trainingProfile(data, [], '2026-11-07').workouts, 1)
  const history = finishedWorkoutHistoryForDate(data, '2026-11-04')
  assert.deepEqual(history.map((item) => item.kind), ['apex'])
  assert.equal(history[0].kind === 'apex' && history[0].linkedWearable?.id, 'evening')
  // Separated, they are two workouts again.
  const apart = pairing([quick], [recording], undefined, { 'hk-evening': ['quick'] })
  assert.equal(trainingProfile(apart, [], '2026-11-07').workouts, 2)
  assert.equal(finishedWorkoutHistoryForDate(apart, '2026-11-04').length, 2)
})

// The iPhone's FitnessBrainService.engineInput cases (AvatarScoreInputTests, WorkoutInsightsTests), read from the Avatar's input.
test('the Avatar reads a recording the rule pairs with a workout as that workout, and every other recording as its own', () => {
  const fed = (data: AppData) => signalBearingImportedActivitiesForOwner(data).map((row) => row.id).sort()
  const workout = session()
  assert.deepEqual(fed(pairing([workout], [activity('watch')])), [], 'an unlinked recording of the workout is not a second one')
  assert.deepEqual(fed(pairing([workout], [activity('evening', { started_at: '2026-08-29T18:00:00.000Z', ended_at: '2026-08-29T18:56:00.000Z' })])),
    ['evening'], 'a recording later that day is its own workout')
  const nextDay = (time: string) => new Date(`2026-08-29T${time}`).toISOString()
  const dayLate = session({ id: 'day-late', date: '2026-08-28', started_at: nextDay('12:00'), completed_at: nextDay('12:45') })
  assert.deepEqual(fed(pairing([dayLate], [activity('next-day', { started_at: nextDay('11:50'), ended_at: nextDay('12:45') })])),
    [], 'a plan day done a day late, the Watch started ten minutes early')
  assert.deepEqual(fed(pairing([workout], [activity('loose', { started_at: '2026-08-29T09:48:00.000Z', ended_at: '2026-08-29T11:06:00.000Z' })])),
    [], 'the Watch started twelve minutes early and stopped six late')
  const run = activity('run', { kind: 'endurance', activity: 'Running', workout_name_key: 'health.workout.running' })
  assert.deepEqual(fed(pairing([workout], [run], [])), [], 'sets that name no kind leave the shared time to decide')
  assert.deepEqual(fed(pairing([workout], [run])), [], 'the only workout a run recording shares its time with is that run, whatever its kind')
  for (const started_at of [null, '2026-08-29T21:40:00.000Z']) {
    const quick = { ...session({ id: 'quick', completed_at: '2026-08-29T21:40:00.000Z' }), started_at }
    const lift = activity('lift', { started_at: '2026-08-29T12:10:00.000Z', ended_at: '2026-08-29T12:55:00.000Z' })
    assert.deepEqual(fed(pairing([quick], [lift])), [], 'an untimed quick log takes its only possible recording')
    const morning = session({ id: 'morning', started_at: '2026-08-29T07:00:00.000Z', completed_at: '2026-08-29T07:40:00.000Z' })
    assert.deepEqual(fed(pairing([quick, morning], [lift])), ['lift'], 'with a second strength workout that day it is not the only one')
    const second = activity('second', { started_at: '2026-08-29T17:00:00.000Z', ended_at: '2026-08-29T17:40:00.000Z' })
    assert.deepEqual(fed(pairing([quick], [lift, second])), ['lift', 'second'], 'with two recordings of its kind, which one is not known')
  }
  assert.deepEqual(fed(pairing([workout], [activity('watch')], undefined, { 'hk-watch': ['session'] })), ['watch'],
    '"Not this workout" makes it its own workout again')
})

test('manual choices are external, owner/day scoped, unlinked, and newest first', () => {
  const rows = [
    activity('older', { started_at: '2026-08-29T07:00:00.000Z' }),
    activity('newer', { started_at: '2026-08-29T12:00:00.000Z' }),
    activity('hidden', { hidden_at: '2026-08-29T12:30:00.000Z' }),
    activity('foreign', { user_id: 'someone-else' }),
    activity('other-day', { date: '2026-08-28' }),
    activity('already-linked', { apex_workout_session_id: 'another-session' }),
    activity('apex-mirror', { source_bundle_id: 'ch.apexperformance.APEX.watchkitapp' }),
  ]

  assert.deepEqual(wearableCandidatesForDay(rows, 'owner', '2026-08-29').map((row) => row.id), ['newer', 'older'])
  assert.equal(explicitWearableLink(rows[1], session())?.apex_workout_session_id, 'session')
  assert.equal(explicitWearableLink(rows[3], session()), null)
  for (const row of [rows[2], rows[3]]) {
    assert.equal(explicitWearableLink({ ...row, apex_workout_session_id: 'session' }, session()), null)
  }
})

// iPhone testARecordingSharingEqualTimeWithTwoWorkoutsJoinsTheShorterThenTheEarlierThenTheSmallerID
test('a recording sharing equal time with two workouts joins the shorter, then the earlier, then the smaller id', () => {
  const shared = activity('shared', {
    started_at: '2026-08-29T10:02:00.000Z',
    ended_at: '2026-08-29T10:45:00.000Z',
  })
  const joined = (sessions: WorkoutSession[]) =>
    automaticWearableLinks(sessions, [shared], 'owner').map((row) => row.apex_workout_session_id)
  // 43 minutes with each: the 59-minute workout is more of the recording than the 60-minute one that began first.
  assert.deepEqual(joined([session({ id: 'first', started_at: '2026-08-29T10:00:00.000Z' }),
    session({ id: 'second', started_at: '2026-08-29T10:01:00.000Z' })]), ['second'])
  // As long as each other: the one that began first.
  assert.deepEqual(joined([session({ id: 'later', started_at: '2026-08-29T10:01:00.000Z', completed_at: '2026-08-29T10:51:00.000Z' }),
    session({ id: 'earlier', started_at: '2026-08-29T10:00:00.000Z', completed_at: '2026-08-29T10:50:00.000Z' })]), ['earlier'])
  // The same start and length: the smaller id, whichever order they arrive in.
  for (const order of [['b', 'a'], ['a', 'b']]) {
    assert.deepEqual(joined(order.map((id) => session({ id }))), ['a'])
  }
})

test('manual completion and linked receipts are implemented without inventing unrecorded sets', () => {
  const player = readFileSync(new URL('../src/pages/Player.tsx', import.meta.url), 'utf8')
  const receipts = readFileSync(new URL('../src/components/workout/CompletedWorkoutHistoryCards.tsx', import.meta.url), 'utf8')

  assert.match(player, /Already finished\?/)
  assert.match(player, /result\?\.finalized === true/)
  assert.match(player, /automaticWearableLinks/)
  assert.match(player, /explicitWearableLink/)
  assert.match(player, /if \(!externallyCompleted && completedAt && activityType && data\.profile\)/)
  assert.match(player, /if \(!externallyCompleted && completedAt && completedFocusT25/)
  assert.match(receipts, /data-linked-wearable-evidence/)
  assert.match(receipts, /Device metrics are read-only and are not added to HealthKit energy twice\./)
})

test('wearable recovery copy is authored in Romanian and Thai', () => {
  for (const key of [
    'Already finished?',
    'Did you finish this planned workout on your own?',
    'Choose the wearable activity that matches this workout',
    'Finish without a wearable',
    'Linked wearable effort',
    'Device metrics are read-only and are not added to HealthKit energy twice.',
    'That wearable activity is no longer available. Choose it again.',
    'Completed externally from the FITR MAX guided player',
    'FROM YOUR WATCH',
    'Time from your Watch',
    'Not this workout',
  ]) {
    assert.ok(UI_TRANSLATIONS[key]?.ro)
    assert.ok(UI_TRANSLATIONS[key]?.th)
    assert.notEqual(UI_TRANSLATIONS[key]?.ro, key)
    assert.notEqual(UI_TRANSLATIONS[key]?.th, key)
  }
})

// iPhone testAQuickLogIsOfferedRecordingsOfItsKindFirstThenTheOthersAndAnotherKindIsNeverTheDefault
test('a quick log is offered recordings of its kind first, then the others, and another kind is never the default', () => {
  const draft = { ...session({ id: 'draft', completed_at: '2026-08-29T19:00:00.000Z' }), started_at: null }
  const morning = activity('morning', { started_at: '2026-08-29T07:00:00.000Z', ended_at: '2026-08-29T07:40:00.000Z' })
  const evening = activity('evening', { started_at: '2026-08-29T18:00:00.000Z', ended_at: '2026-08-29T18:45:00.000Z' })
  const run = activity('run', { kind: 'endurance', activity: 'Running', workout_name_key: 'health.workout.running',
    started_at: '2026-08-29T12:00:00.000Z', ended_at: '2026-08-29T12:30:00.000Z' })
  const other = activity('other', { kind: 'mobility', activity: 'Other', workout_name_key: 'health.workout.other',
    started_at: '2026-08-29T15:00:00.000Z', ended_at: '2026-08-29T15:40:00.000Z' })
  const ids = (offers: { fitting: ImportedActivity[]; others: ImportedActivity[] }) =>
    ({ fitting: offers.fitting.map((row) => row.id), others: offers.others.map((row) => row.id) })
  // Another workout already is the morning recording.
  const lifted = session({ id: 'lifted', started_at: '2026-08-29T07:00:00.000Z', completed_at: '2026-08-29T07:45:00.000Z' })
  const offers = wearableSuggestions(pairing([lifted], [morning, evening, run, other]), { session: draft, logs: [squat('draft')] }, 'owner')
  assert.deepEqual(ids(offers), { fitting: ['evening'], others: ['other', 'run'] })
  assert.equal(keptWatchRecording(offers, undefined)?.id, 'evening', 'a recording of its kind is kept as before')
  assert.equal(keptWatchRecording(offers, 'run')?.id, 'run', 'another kind is kept once picked')
  assert.equal(keptWatchRecording(offers, null), null, 'a removed recording is not kept')
  // Until a movement is added any kind fits; a recording that names no kind never does.
  assert.deepEqual(ids(wearableSuggestions(pairing([lifted], [morning, evening, run, other]), { session: draft, logs: [] }, 'owner')),
    { fitting: ['evening', 'run'], others: ['other'] })

  // A lift the Watch recorded as a run: offered, never chosen for the person.
  const alone = wearableSuggestions(pairing([], [run]), { session: draft, logs: [squat('draft')] }, 'owner')
  assert.deepEqual(ids(alone), { fitting: [], others: ['run'] })
  assert.equal(keptWatchRecording(alone, undefined), null, 'another kind is never the default')
  assert.equal(keptWatchRecording(alone, 'run')?.id, 'run')

  // One the person removed from this workout is not offered again; it is still offered to another.
  const separated = pairing([lifted], [morning, evening, run], undefined, { 'hk-evening': ['draft'], 'hk-run': ['draft'] })
  assert.deepEqual(ids(wearableSuggestions(separated, { session: draft, logs: [squat('draft')] }, 'owner')), { fitting: [], others: [] })
})

test('"Not this workout" separates that pair only and undoes a stored join between them', () => {
  const quick = { ...session({ id: 'quick' }), started_at: null }
  const joined = activity('joined', { apex_workout_session_id: 'quick' })
  const data = pairing([quick], [joined, activity('other')], undefined, { 'hk-older': ['elsewhere'] })
  const result = separateWatchRecordings(data, ['joined'], 'quick', 'owner')
  assert.deepEqual(result?.addons.separated_watch_recordings, { 'hk-older': ['elsewhere'], 'hk-joined': ['quick'] })
  assert.deepEqual(result?.unlinked.map((row) => [row.id, row.apex_workout_session_id]), [['joined', null]])
  assert.equal(separateWatchRecordings(data, ['missing'], 'quick', 'owner'), null)
})

test('saving a quick log with its Watch recording stores the join', () => {
  const data = { ...pairing([], [activity('evening', { started_at: '2026-08-29T18:00:00.000Z', ended_at: '2026-08-29T18:45:00.000Z' })]), profile: seedProfile('owner') }
  const staged = stageManualWorkoutSave(data, { ownerID: 'owner', sessionID: 'quick', editing: false, date: '2026-08-29', title: '',
    exercises: [{ id: 'squat', canonicalName: 'Squat', movementId: null, sets: [{ id: 'one', weightKg: 50, reps: 10 }] }] as never,
    now: new Date('2026-08-29T19:00:00.000Z'), recordingID: 'evening' })
  assert.equal(staged.data.imported_activities.find((row) => row.id === 'evening')?.apex_workout_session_id, 'quick')
  assert.ok(staged.writes.some((write) => write.table === 'imported_activities'
    && (write.payload as ImportedActivity).apex_workout_session_id === 'quick'))
})
