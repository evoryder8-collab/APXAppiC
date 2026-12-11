import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { UI_TRANSLATIONS } from '../src/lib/translations.ts'
import { EMPTY_DATA, type AppData, type ImportedActivity, type WorkoutLog, type WorkoutSession } from '../src/lib/types.ts'
import { seedProfile } from '../src/data/seed.ts'
import { finishedWorkoutHistoryForDate } from '../src/lib/completedWorkoutHistory.ts'
import { trainingProfile } from '../src/lib/trainingProfile.ts'
import { workoutInsights } from '../src/lib/workoutInsights.ts'
import {
  automaticWearableLinks as storedJoins,
  explicitWearableLink,
  separateWatchRecordings,
  watchRecordingPairs,
  wearableCandidatesForDay,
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

test('a recording joins only a workout whose sets name its kind, or whose sets name none, and never one it was separated from', () => {
  const workout = session()
  const run = activity('run', { kind: 'endurance', activity: 'Running', workout_name_key: 'health.workout.running' })
  assert.deepEqual(automaticWearableLinks([workout], [run], 'owner'), [])
  // A workout whose sets name no kind (a done check, a warm-up, a day closed as finished): the shared time decides.
  assert.deepEqual(storedJoins(pairing([workout], [run], []), 'owner').map((row) => row.apex_workout_session_id), ['session'])
  // "Not this workout" keeps that pair apart on every read, and the recording stays free for another workout.
  const lifted = activity('lifted')
  assert.deepEqual(storedJoins(pairing([workout], [lifted], undefined, { 'HK-LIFTED': ['SESSION'] }), 'owner'), [])
  assert.deepEqual(storedJoins(pairing([workout], [lifted], undefined, { 'hk-lifted': ['another-workout'] }), 'owner')
    .map((row) => row.id), ['lifted'])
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
  const dayLate = session({ id: 'day-late', date: '2026-08-28', started_at: '2026-08-29T12:00:00.000Z', completed_at: '2026-08-29T12:45:00.000Z' })
  assert.deepEqual(fed(pairing([dayLate], [activity('next-day', { started_at: '2026-08-29T11:50:00.000Z', ended_at: '2026-08-29T12:45:00.000Z' })])),
    [], 'a plan day done a day late, the Watch started ten minutes early')
  assert.deepEqual(fed(pairing([workout], [activity('loose', { started_at: '2026-08-29T09:48:00.000Z', ended_at: '2026-08-29T11:06:00.000Z' })])),
    [], 'the Watch started twelve minutes early and stopped six late')
  const run = activity('run', { kind: 'endurance', activity: 'Running', workout_name_key: 'health.workout.running' })
  assert.deepEqual(fed(pairing([workout], [run], [])), [], 'sets that name no kind leave the shared time to decide')
  assert.deepEqual(fed(pairing([workout], [run])), ['run'], 'squats are not the run recorded over them')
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
})

// Rewritten on purpose for the iPhone rule: equal shares go to the workout that began first instead of to neither.
test('an activity sharing equal time with two APEX sessions joins the one that began first', () => {
  const shared = activity('shared', {
    started_at: '2026-08-29T10:02:00.000Z',
    ended_at: '2026-08-29T10:45:00.000Z',
  })
  const first = session({ id: 'first', started_at: '2026-08-29T10:00:00.000Z' })
  const second = session({ id: 'second', started_at: '2026-08-29T10:01:00.000Z' })

  assert.deepEqual(automaticWearableLinks([first, second], [shared], 'owner').map((row) => row.apex_workout_session_id), ['first'])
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

test('a quick log is offered the day\'s free recordings of a kind its sets name, latest first, and keeps the one chosen', () => {
  const draft = { ...session({ id: 'draft', completed_at: '2026-08-29T19:00:00.000Z' }), started_at: null }
  const morning = activity('morning', { started_at: '2026-08-29T07:00:00.000Z', ended_at: '2026-08-29T07:40:00.000Z' })
  const evening = activity('evening', { started_at: '2026-08-29T18:00:00.000Z', ended_at: '2026-08-29T18:45:00.000Z' })
  const run = activity('run', { kind: 'endurance', activity: 'Running', workout_name_key: 'health.workout.running',
    started_at: '2026-08-29T12:00:00.000Z', ended_at: '2026-08-29T12:30:00.000Z' })
  // Another workout already is the morning recording.
  const lifted = session({ id: 'lifted', started_at: '2026-08-29T07:00:00.000Z', completed_at: '2026-08-29T07:45:00.000Z' })
  const data = pairing([lifted], [morning, evening, run])
  assert.deepEqual(wearableSuggestions(data, { session: draft, logs: [squat('draft')] }, 'owner').map((row) => row.id), ['evening'])
  // Until a movement is added any kind can fit.
  assert.deepEqual(wearableSuggestions(data, { session: draft, logs: [] }, 'owner').map((row) => row.id), ['evening', 'run'])
  // One the person removed from this workout is not offered again; it is still offered to another.
  const separated = pairing([lifted], [morning, evening, run], undefined, { 'hk-evening': ['draft'] })
  assert.deepEqual(wearableSuggestions(separated, { session: draft, logs: [squat('draft')] }, 'owner'), [])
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
