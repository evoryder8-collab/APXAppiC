import assert from 'node:assert/strict'
import test from 'node:test'
import { EMPTY_DATA, type AppData, type WorkoutLog, type WorkoutSession } from '../src/lib/types.ts'
import {
  encodeTreadmillLog,
  manualExerciseTimelineForDate,
  manualWorkoutDeletionPlan,
  manualWorkoutHasAutomaticTitle,
  manualWorkoutEditorDraft,
  manualWorkoutNotes,
  manualSessionsForDate,
  parseTreadmillLog,
  rankManualWorkoutPresets,
  rememberQuickLogExercise,
  rankQuickLogExercises,
  resequenceManualWorkoutLogs,
} from '../src/lib/manualWorkout.ts'

test('Quick Log remembers the latest selection first without duplicates or unbounded growth', () => {
  assert.deepEqual(rememberQuickLogExercise('row', ['curl', 'row', 'squat']), ['row', 'curl', 'squat'])
  assert.equal(rememberQuickLogExercise('new', Array.from({ length: 80 }, (_, i) => String(i))).length, 64)
})

test('Quick Log promotes recent matching exercises while retaining the search result boundary and tie order', () => {
  const matches = [{ id: 'squat' }, { id: 'row' }, { id: 'curl' }, { id: 'lunge' }]
  assert.deepEqual(rankQuickLogExercises(matches, ['unrelated', 'curl', 'row']).map(item => item.id),
    ['curl', 'row', 'squat', 'lunge'])
  assert.deepEqual(rankQuickLogExercises(matches, []), matches)
})

function session(id: string, date: string, title: string): WorkoutSession {
  return {
    id, user_id: 'user', date, program_day_id: 'day', is_lite: false, is_deload: false,
    is_event_recovery: false, completed: true, quality_score: 1, started_at: `${date}T10:00:00Z`,
    completed_at: `${date}T11:00:00Z`, notes: manualWorkoutNotes(title),
  }
}

function log(sessionId: string, name: string, setNo = 1): WorkoutLog {
  return {
    id: `${sessionId}-${name}-${setNo}`, user_id: 'user', session_id: sessionId, exercise_id: null,
    exercise_name: name, set_no: setNo, weight_kg: 80, reps: 10, rir: null,
    skipped: false, override_flag: false, created_at: `2026-07-01T10:0${setNo}:00Z`,
  }
}

test('treadmill metrics round trip without becoming strength load', () => {
  const encoded = encodeTreadmillLog('Treadmill Walk', { distanceKm: 4.5, inclineDeg: 13, durationMin: 25 })
  assert.equal(encoded, 'Treadmill Walk · 4.5 km · 13° · 25 min')
  assert.deepEqual(parseTreadmillLog(encoded), {
    name: 'Treadmill Walk',
    metrics: { distanceKm: 4.5, inclineDeg: 13, durationMin: 25 },
  })
})

test('automatic workout titles remain localizable after a language switch', () => {
  const notes = manualWorkoutNotes('')
  assert.equal(manualWorkoutHasAutomaticTitle(notes), true)
})

test('a saved manual workout reopens with its title, exercises, sets and weights', () => {
  const savedSession = session('editable', '2026-07-15', 'Back day')
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [savedSession],
    workout_logs: [log('editable', 'Seated Cable Row', 1), { ...log('editable', 'Seated Cable Row', 2), weight_kg: 86, reps: 8 }],
  }
  const draft = manualWorkoutEditorDraft(data, savedSession.id)
  assert.equal(draft?.title, 'Back day')
  assert.equal(draft?.exercises[0]?.canonicalName, 'Seated Cable Row')
  assert.deepEqual(draft?.exercises[0]?.sets.map((set) => [set.reps, set.weightKg]), [[10, 80], [8, 86]])
})

test('reopening legacy rows preserves unknown strength load and resolves bodyweight to zero', () => {
  const savedSession = session('legacy-load', '2026-07-15', 'Legacy loads')
  const unknownStrength = {
    ...log(savedSession.id, 'Seated Cable Row', 1),
    weight_kg: null,
  }
  const bodyweight = {
    ...log(savedSession.id, 'Pull-Up', 2),
    id: 'legacy-load-pull-up',
    movement_id: 'pull_up',
    weight_kg: null,
  }
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [savedSession],
    workout_logs: [unknownStrength, bodyweight],
  }

  const draft = manualWorkoutEditorDraft(data, savedSession.id)
  assert.equal(draft?.exercises[0]?.sets[0]?.weightKg, null)
  assert.equal(draft?.exercises[1]?.sets[0]?.weightKg, 0)
})

test('repeated same-name exercises remain separate occurrences after reload', () => {
  const savedSession = session('repeat', '2026-07-15', 'Back and arms')
  const rows = [
    { ...log('repeat', 'Hammer Curl', 1), id: 'curl-a-1', created_at: '2026-07-15T10:00:00.000Z', reps: 12 },
    { ...log('repeat', 'Hammer Curl', 2), id: 'curl-a-2', created_at: '2026-07-15T10:00:00.100Z', reps: 10 },
    { ...log('repeat', 'Hammer Curl', 1), id: 'curl-b-1', created_at: '2026-07-15T10:01:00.000Z', reps: 8 },
    { ...log('repeat', 'Hammer Curl', 2), id: 'curl-b-2', created_at: '2026-07-15T10:01:00.100Z', reps: 6 },
  ]
  const data: AppData = { ...EMPTY_DATA, workout_sessions: [savedSession], workout_logs: rows }

  const draft = manualWorkoutEditorDraft(data, savedSession.id)
  assert.deepEqual(draft?.exercises.map((exercise) => exercise.sets.map((set) => set.reps)), [[12, 10], [8, 6]])
  const timeline = manualExerciseTimelineForDate(data, savedSession.date)
  assert.equal(timeline.length, 2)
  assert.deepEqual(timeline.map((entry) => entry.logIds), [['curl-a-1', 'curl-a-2'], ['curl-b-1', 'curl-b-2']])
  assert.notEqual(timeline[0].key, timeline[1].key)
})

test('manual workout exercises read from first performed at the top to last performed at the bottom', () => {
  const early = {
    ...session('early', '2026-07-15', 'Pull-ups'),
    started_at: '2026-07-15T08:00:00Z',
    completed_at: '2026-07-15T08:10:00Z',
  }
  const late = {
    ...session('late', '2026-07-15', 'Hammer curls'),
    started_at: '2026-07-15T09:00:00Z',
    completed_at: '2026-07-15T09:10:00Z',
  }
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [late, early],
    workout_logs: [
      { ...log('late', 'Hammer Curl'), created_at: '2026-07-15T09:05:00Z' },
      { ...log('early', 'Pull-up'), created_at: '2026-07-15T08:05:00Z' },
    ],
  }

  assert.deepEqual(manualSessionsForDate(data, '2026-07-15').map((item) => item.id), ['early', 'late'])
  assert.deepEqual(manualExerciseTimelineForDate(data, '2026-07-15').map((item) => item.canonicalName), ['Pull-up', 'Hammer Curl'])
})

test('manual exercise reordering persists through workout-log chronology', () => {
  const firstSession = session('first', '2026-07-15', 'Pull-ups')
  const secondSession = session('second', '2026-07-15', 'Rows')
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [firstSession, secondSession],
    workout_logs: [
      { ...log('first', 'Pull-up'), created_at: '2026-07-15T08:00:00Z' },
      { ...log('second', 'Seated Cable Row'), created_at: '2026-07-15T09:00:00Z' },
    ],
  }
  const reversed = manualExerciseTimelineForDate(data, '2026-07-15').reverse()
  const workoutLogs = resequenceManualWorkoutLogs(data.workout_logs, reversed)
  const reordered = manualExerciseTimelineForDate({ ...data, workout_logs: workoutLogs }, '2026-07-15')

  assert.deepEqual(reordered.map((item) => item.canonicalName), ['Seated Cable Row', 'Pull-up'])
})

test('exercise order keys remain stable after chronology changes', () => {
  const savedSession = session('stable-order', '2026-07-15', 'A B C')
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [savedSession],
    workout_logs: [
      { ...log(savedSession.id, 'Exercise A'), id: 'log-a', created_at: '2026-07-15T08:00:00Z' },
      { ...log(savedSession.id, 'Exercise B'), id: 'log-b', created_at: '2026-07-15T08:01:00Z' },
      { ...log(savedSession.id, 'Exercise C'), id: 'log-c', created_at: '2026-07-15T08:02:00Z' },
    ],
  }
  const initial = manualExerciseTimelineForDate(data, '2026-07-15')
  const requested = [initial[1], initial[0], initial[2]]
  const resequenced = resequenceManualWorkoutLogs(data.workout_logs, requested)
  const reloaded = manualExerciseTimelineForDate({ ...data, workout_logs: resequenced }, '2026-07-15')

  assert.deepEqual(reloaded.map((item) => item.canonicalName), ['Exercise B', 'Exercise A', 'Exercise C'])
  assert.deepEqual(reloaded.map((item) => item.key), requested.map((item) => item.key))
})

test('smart presets prioritize a repeated workout on the same weekday', () => {
  const workoutSessions = [
    session('back-1', '2026-07-01', 'Back'),
    session('legs-1', '2026-07-02', 'Legs'),
    session('back-2', '2026-07-08', 'Back'),
  ]
  const workoutLogs = [
    log('back-1', 'Seated Cable Row'),
    log('legs-1', 'Leg Press'),
    log('back-2', 'Seated Cable Row'),
  ]
  const data: AppData = { ...EMPTY_DATA, workout_sessions: workoutSessions, workout_logs: workoutLogs }
  const ranked = rankManualWorkoutPresets(data, '2026-07-15')
  assert.equal(ranked[0]?.title, 'Back')
  assert.equal(ranked[0]?.sameWeekdayUses, 2)
  assert.equal(ranked[0]?.reason, 'same-weekday')
})

test('same-weekday fit remains stronger than a frequently used but off-day recent workout', () => {
  const sameDay = session('wednesday', '2026-07-01', 'Wednesday workout')
  const recentSessions = Array.from({ length: 8 }, (_, index) => (
    session(`frequent-${index}`, '2026-07-14', 'Frequent workout')
  ))
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [sameDay, ...recentSessions],
    workout_logs: [log(sameDay.id, 'Pull-up'), ...recentSessions.map((item) => log(item.id, 'Leg Press'))],
  }

  assert.equal(rankManualWorkoutPresets(data, '2026-07-15')[0]?.title, 'Wednesday workout')
})

test('smart presets fall back to the workout that followed yesterday in past weeks', () => {
  const workoutSessions = [
    session('push-old', '2026-06-01', 'Push'),
    session('pull-old', '2026-06-02', 'Pull'),
    session('push-yesterday', '2026-07-09', 'Push'),
  ]
  const workoutLogs = [
    log('push-old', 'Machine Chest Press'),
    log('pull-old', 'Seated Cable Row'),
    log('push-yesterday', 'Machine Chest Press'),
  ]
  const data: AppData = { ...EMPTY_DATA, workout_sessions: workoutSessions, workout_logs: workoutLogs }
  const ranked = rankManualWorkoutPresets(data, '2026-07-10')
  assert.equal(ranked[0]?.title, 'Pull')
  assert.equal(ranked[0]?.reason, 'sequence')
})

test('quick workout ranking returns at most seven persisted workout signatures', () => {
  const workoutSessions = Array.from({ length: 9 }, (_, index) => (
    session(`session-${index}`, `2026-06-${String(index + 1).padStart(2, '0')}`, `Workout ${index + 1}`)
  ))
  const workoutLogs = workoutSessions.map((item, index) => log(item.id, `Exercise ${index + 1}`))
  const data: AppData = { ...EMPTY_DATA, workout_sessions: workoutSessions, workout_logs: workoutLogs }

  const ranked = rankManualWorkoutPresets(data, '2026-07-15')
  assert.equal(ranked.length, 7)
  assert.equal(new Set(ranked.map((preset) => preset.signature)).size, 7)
})

test('preset learning and whole-workout deletion stay inside the active owner and selected date', () => {
  const ownerSession = session('owner-session', '2026-07-15', 'Back day')
  const otherDateSession = session('owner-other-date', '2026-07-14', 'Leg day')
  const foreignSession = { ...session('foreign-session', '2026-07-15', 'Foreign day'), user_id: 'foreign' }
  const ownerLog = log(ownerSession.id, 'Seated Cable Row')
  const otherDateLog = log(otherDateSession.id, 'Leg Press')
  const foreignLog = { ...log(foreignSession.id, 'Machine Chest Press'), user_id: 'foreign' }
  const data: AppData = {
    ...EMPTY_DATA,
    profile: { user_id: 'user' } as NonNullable<AppData['profile']>,
    workout_sessions: [ownerSession, otherDateSession, foreignSession],
    workout_logs: [ownerLog, otherDateLog, foreignLog],
  }

  assert.deepEqual(rankManualWorkoutPresets(data, '2026-07-15').map((preset) => preset.title), ['Leg day'])
  assert.deepEqual(manualWorkoutDeletionPlan(data, '2026-07-15'), {
    sessionIds: [ownerSession.id],
    logIds: [ownerLog.id],
  })
})

test('quick presets never learn from workouts dated after the selected day', () => {
  const past = session('past', '2026-07-08', 'Past workout')
  const future = session('future', '2026-07-22', 'Future workout')
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [past, future],
    workout_logs: [log(past.id, 'Pull-up'), log(future.id, 'Leg Press')],
  }

  assert.deepEqual(rankManualWorkoutPresets(data, '2026-07-15').map((preset) => preset.title), ['Past workout'])
})

test('quick presets exclude a workout already logged on the selected day', () => {
  const prior = session('prior', '2026-07-08', 'Prior back day')
  const today = session('today', '2026-07-15', 'Already logged today')
  const data: AppData = {
    ...EMPTY_DATA,
    workout_sessions: [prior, today],
    workout_logs: [log(prior.id, 'Pull-up'), log(today.id, 'Leg Press')],
  }

  assert.deepEqual(rankManualWorkoutPresets(data, '2026-07-15').map((preset) => preset.title), ['Prior back day'])
})

test('a Quick Log uses its selected day, creates no daily prescription and stages the same graph on retry', async () => {
  const { buildSeedData } = await import('../src/data/seed.ts')
  const { stageManualWorkoutSave } = await import('../src/lib/manualWorkoutSave.ts')
  const { activeTrainingProgramDays } = await import('../src/lib/trainingInduction.ts')
  const { warmupReceipt, performedWorkoutDay } = await import('../src/lib/workoutTimingMetadata.ts')
  const { accountDay } = await import('../src/lib/mealTiming.ts')
  const owner = '10000000-0000-4000-8000-000000000085'
  const data = buildSeedData(owner, 'constantine')
  const input = {
    ownerID: owner, sessionID: crypto.randomUUID(), date: '2026-11-01', editing: false, title: 'Sunday',
    now: new Date('2026-11-02T17:30:00Z'),
    exercises: [{ id: 'draft-exercise', catalogId: null, canonicalName: 'Seated Cable Row', treadmill: null,
      sets: [{ id: 'draft-set', reps: 8, weightKg: 24.875 }] }],
  }
  const saved = stageManualWorkoutSave(data, input)
  const row = saved.data.workout_sessions.find((item) => item.id === input.sessionID)!
  assert.equal(row.date, input.date)
  assert.equal(accountDay(saved.data, new Date(row.completed_at!)), input.date)
  const holder = saved.data.program_days.find((item) => item.id === row.program_day_id)!
  assert.equal(holder.is_active, false)
  assert.equal(saved.data.programs.find((item) => item.id === holder.program_id)?.slug, 'custom')
  assert.ok(!activeTrainingProgramDays(saved.data).some((item) => item.id === holder.id))
  assert.deepEqual(saved.writes.slice(-2).map((write) => write.table), ['workout_sessions', 'workout_logs'])
  const retry = stageManualWorkoutSave(saved.data, { ...input, now: new Date('2026-11-03T11:40:00Z') })
  assert.deepEqual(retry.data.workout_sessions, saved.data.workout_sessions)
  assert.deepEqual(retry.data.workout_logs, saved.data.workout_logs)
  assert.equal(retry.data.workout_logs.at(-1)?.weight_kg, 24.875)
  assert.throws(() => stageManualWorkoutSave(data, { ...input, date: '2026-11-04' }), /earlier/)
  assert.throws(() => stageManualWorkoutSave(data, { ...input, ownerID: 'foreign' }), /account changed/)
  assert.equal(performedWorkoutDay('2026-11-04', '2026-11-02'), '2026-11-02')
  assert.equal(performedWorkoutDay('2026-11-01', '2026-11-02'), '2026-11-01')
  assert.deepEqual(warmupReceipt('FITR_WARMUP_V1|walk|120\nFITR_WORKOUT_TIMING_V1|2026-11-01'), { title: 'Walking', seconds: 120 })
  assert.equal(warmupReceipt('FITR_WARMUP_V1|walk|0'), null)
})

test('Quick Log defaults only new sets and preserves the RIR source through corrections and retries', async () => {
  const { buildSeedData } = await import('../src/data/seed.ts')
  const { stageManualWorkoutSave } = await import('../src/lib/manualWorkoutSave.ts')
  const ownerID = '10000000-0000-4000-8000-000000000085'
  const data = buildSeedData(ownerID, 'constantine')
  const sessionID = crypto.randomUUID()
  const input = { ownerID, sessionID, editing: false, date: '2026-11-01', title: '', now: new Date('2026-11-01T17:30:00Z') }
  const bench = { id: 'bench', catalogId: null, canonicalName: 'Bench Press', treadmill: null }
  const initial = stageManualWorkoutSave(data, { ...input, exercises: [{ ...bench, sets: [{ id: 'first', reps: 8, weightKg: 60 }] }] }).data
  const settings = { ...initial.settings!, addons: { ...initial.settings!.addons, default_rir_zero: true } }
  const loaded = manualWorkoutEditorDraft(initial, sessionID)!.exercises[0]
  const oldSet = loaded.sets[0]
  const newSet = { id: 'added', reps: 7, weightKg: 60 }
  const correction = { ...input, editing: true, exercises: [{ ...loaded, sets: [oldSet, newSet] }] }
  const saved = stageManualWorkoutSave({ ...initial, settings }, correction).data
  const rows = (state: AppData) => state.workout_logs.filter(row => row.session_id === sessionID)
  assert.deepEqual(rows(saved).map(row => [row.rir, row.rir_defaulted]), [[null, false], [0, true]])
  assert.deepEqual(rows(stageManualWorkoutSave(saved, correction).data), rows(saved))

  const reopened = manualWorkoutEditorDraft(saved, sessionID)!.exercises[0]
  const [blank, inferred] = reopened.sets
  const checkEdit = (sets: typeof reopened.sets) => rows(stageManualWorkoutSave(saved, {
    ...input, editing: true, exercises: [{ ...reopened, sets }],
  }).data)
  assert.deepEqual(checkEdit([blank, { ...inferred, weightKg: 65 }]).map(row => [row.rir, row.rir_defaulted]), [[null, false], [0, true]])
  assert.deepEqual(checkEdit([{ ...inferred, rir: 0, rirDefaulted: false }]).map(row => [row.id, row.rir, row.rir_defaulted]), [[inferred.id, 0, false]])
  assert.deepEqual(checkEdit([{ ...inferred, rir: 10, rirDefaulted: false }]).map(row => [row.rir, row.rir_defaulted]), [[10, false]])
  assert.deepEqual(checkEdit([{ ...inferred, rir: null, rirDefaulted: false }]).map(row => [row.rir, row.rir_defaulted]), [[null, false]])
})

test('Quick Log retries apply the latest RIR and keep counting each movement across repeated entries', async () => {
  const { buildSeedData } = await import('../src/data/seed.ts')
  const { stageManualWorkoutSave } = await import('../src/lib/manualWorkoutSave.ts')
  const ownerID = '10000000-0000-4000-8000-000000000085'
  const data = buildSeedData(ownerID, 'constantine')
  data.settings!.addons.default_rir_zero = true
  const sessionID = crypto.randomUUID()
  const bench = { id: 'bench', catalogId: null, canonicalName: 'Bench Press', treadmill: null,
    sets: [{ id: 'one', reps: 8, weightKg: 60 }, { id: 'two', reps: 7, weightKg: 60 }] }
  const input = { ownerID, sessionID, editing: false, date: '2026-11-01', title: '', now: new Date('2026-11-01T17:30:00Z'),
    exercises: [bench, { ...bench, id: 'row', canonicalName: 'Seated Cable Row' }, { ...bench, id: 'again' }] }
  const first = stageManualWorkoutSave(data, input).data
  const rows = (state: AppData) => state.workout_logs.filter(row => row.session_id === sessionID)
  const retry = stageManualWorkoutSave(first, { ...input, exercises: [
    { ...bench, sets: bench.sets.map((set, i) => ({ ...set, rir: i ? 0 : 4 })) }, ...input.exercises.slice(1),
  ] }).data
  assert.deepEqual(rows(retry).map(row => row.id), rows(first).map(row => row.id))
  assert.deepEqual(rows(retry).map(row => [row.rir, row.rir_defaulted]).slice(0, 3), [[4, false], [0, false], [0, true]])
  assert.deepEqual(rows(retry).map(row => row.set_no), [1, 2, 1, 2, 3, 4])
})
