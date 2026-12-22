import assert from 'node:assert/strict'
import test, { mock } from 'node:test'
import { createClient } from '@supabase/supabase-js'
import { equalStartingPoints, saveRemoteStartingPoints } from '../src/lib/avatarStartingPoints.ts'
import { avatarPublicationPayload, computeEngine, earliestRulesDay, firstRulesDay, keptRulesDay, observedDomainScores, publishableSnapshots, reconcileRulesDay, saveRemoteRulesDay } from '../src/lib/rpg.ts'
import { coreCredit, performedWorkoutTypes, type CoreCredit } from '../src/lib/performedWorkoutAttribution.ts'
import { CARDIO_MODALITIES, MOVEMENTS } from '../src/data/movements.ts'
import movementTiming from '../ios/APEXNative/APEX/Resources/movement-timing.json' with { type: 'json' }
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { buildParityFixture, buildParityFixtureScenarios, PARITY_FIXTURE_PATH } from '../ios/APEXNative/Tools/generate-parity-fixtures.mts'
import { EMPTY_DATA, type AppData, type ImportedActivity, type Settings, type WorkoutLog, type WorkoutSession } from '../src/lib/types.ts'
import { importedActivityId } from '../src/lib/ids.ts'
import { orbitStandIns, scoringRunsForAvatar, withoutRecordedRuns, type ProfileRun } from '../src/lib/trainingProfile.ts'

const owner = '77777777-aaaa-4bbb-8ccc-777777777777'
const date = '2026-11-02'
const baseline: AppData = {
  ...EMPTY_DATA,
  profile: {
    id: 'profile', user_id: owner, persona: 'constantine', display_name: 'Audit',
    sex: 'male', weight_kg: 80, body_fat_pct: 15, custom_bmr: null, height_cm: 180,
    birthdate: '1990-01-01', activity_level: 'moderate', goal: 'maintain',
    target_kcal: null, target_protein_g: null, target_fat_g: null, target_carbs_g: null,
    training_time: '18:00', baseline_date: '2026-11-01', profile_note: '', seed_version: 1,
    calibration_k: 1, calibration_history: [], updated_at: `${date}T00:00:00Z`,
  },
}

function session(changes: Partial<WorkoutSession> = {}): WorkoutSession {
  // Distinct workout days need distinct starts. An identical start means a replay, even across midnight.
  const day = changes.date ?? date
  return {
    id: 'session', user_id: owner, date, program_day_id: 'custom-day', is_lite: false,
    is_deload: false, is_event_recovery: false, completed: true, quality_score: 1,
    started_at: `${day}T10:00:00Z`, completed_at: `${day}T10:45:00Z`, notes: '', ...changes,
  }
}

function log(changes: Partial<WorkoutLog> = {}): WorkoutLog {
  return {
    id: 'log', user_id: owner, session_id: 'session', exercise_id: null,
    exercise_name: 'Barbell Back Squat', movement_id: 'barbell_back_squat',
    set_no: 1, weight_kg: 80, reps: 10, rir: 2, skipped: false, override_flag: false,
    created_at: `${date}T10:00:00Z`, ...changes,
  }
}

function custom(logs = [log()], sessions = [session()]): AppData {
  return {
    ...baseline,
    program_days: [{
      id: 'custom-day', user_id: owner, program_id: 'custom-program', weekday: 1,
      day_type: 'custom', title: 'Quick Log', estimated_minutes: 45, sort_order: 0,
    }],
    workout_sessions: sessions, workout_logs: logs,
  }
}

function latest(data: AppData, throughDate = date) {
  return computeEngine(data, throughDate).snapshots.at(-1)!
}

test('Quick Log attributes saved squat, push-up, mobility and cardio to their own domains', () => {
  const before = latest(baseline)
  const cases: Array<[Partial<WorkoutLog>, keyof typeof before, number]> = [
    [{}, 'strength_lower', 51.4],
    [{ movement_id: 'push_up', weight_kg: 0 }, 'strength_upper', 51.1],
    [{ movement_id: 'cat_cow', reps: null, duration_seconds: 120 }, 'flexibility', 51.5],
    [{ movement_id: 'run_outdoor', reps: null, duration_seconds: 1800, distance_meters: 5000 }, 'endurance', 51.8],
  ]
  for (const [facts, domain, expected] of cases) {
    const result = latest(custom([log(facts)]))
    assert.equal(result[domain], expected, `${facts.movement_id ?? 'squat'} credit`)
    for (const other of ['strength_lower', 'strength_upper', 'endurance', 'flexibility'] as const) {
      if (other !== domain) assert.equal(result[other], before[other], `${domain} must not feed ${other}`)
    }
  }
})

test('unknown, skipped, zero-effort, incomplete, foreign and future Quick Logs give no credit', () => {
  const empty = latest(baseline)
  for (const changes of [
    { movement_id: 'unknown' }, { movement_id: null }, { skipped: true }, { reps: 0 },
    { reps: null }, { user_id: 'other' }, { session_id: 'orphan' },
  ]) assert.deepEqual(latest(custom([log(changes)])), empty)
  for (const changes of [
    { completed: false }, { user_id: 'other' }, { date: '2026-11-03' },
  ]) assert.deepEqual(latest(custom([log()], [session(changes)])), empty)
  const backdated = custom([log()], [session({ date: '2026-11-01' })])
  assert.ok(latest(backdated, '2026-11-01').strength_lower > latest(baseline, '2026-11-01').strength_lower)
})

test('repeated sets and sessions cannot multiply a Quick Log domain or an existing planned-day credit', () => {
  const once = custom()
  const repeated = custom(
    [log(), log({ id: 'set2', set_no: 2 }), log({ id: 'other', session_id: 'other' })],
    [session(), session({ id: 'other' })],
  )
  assert.deepEqual(latest(repeated), latest(once))
  const plan = {
    ...once,
    program_days: [...once.program_days, { ...once.program_days[0], id: 'leg-day', day_type: 'legs_a' as const }],
    workout_sessions: [session({ id: 'planned', program_day_id: 'leg-day' })],
    workout_logs: [],
  }
  assert.deepEqual(latest({ ...plan, workout_sessions: [...plan.workout_sessions, session()], workout_logs: [log()] }), latest(plan))
})

test('a coach-plan workout is credited from the movements performed, exactly as a Quick Log is', () => {
  const asCoach = (data: AppData): AppData => ({
    ...data,
    program_days: data.program_days.map((day) => ({ ...day, day_type: 'coach' as const })),
  })
  for (const facts of [{}, { movement_id: 'push_up', weight_kg: 0 }, { movement_id: 'cat_cow', reps: null, duration_seconds: 120 }]) {
    assert.deepEqual(latest(asCoach(custom([log(facts)]))), latest(custom([log(facts)])))
  }
  assert.ok(latest(asCoach(custom())).strength_lower > latest(baseline).strength_lower)
  // Two coach sessions on one day credit a body area once, and a deload flag adds nothing a Quick Log would not get.
  const twice = custom(
    [log(), log({ id: 'other', session_id: 'other' })],
    [session({ is_deload: true }), session({ id: 'other' })],
  )
  assert.deepEqual(latest(asCoach(twice)), latest(custom()))
})

test('a day category the engine does not know still credits its performed movements', () => {
  // A dated strength plan stores day_type "strength"; the iPhone engine once dropped such days and left every score at its start.
  for (const dayType of ['strength', 'a category added later']) {
    const data = custom([log(), log({ id: 'push', movement_id: 'push_up', weight_kg: -15, reps: 12 })])
    data.program_days[0] = { ...data.program_days[0], day_type: dayType as never }
    const before = latest(baseline)
    const after = latest(data)
    assert.ok(after.strength_lower > before.strength_lower, `${dayType} lower`)
    assert.ok(after.strength_upper > before.strength_upper, `${dayType} upper`)
  }
})

test('editing or deleting the Quick Log replays its domain, and linked wearable effort adds no second credit', () => {
  const lower = custom()
  const upper = custom([log({ movement_id: 'push_up' })])
  assert.equal(latest(upper).strength_lower, latest(baseline).strength_lower)
  assert.ok(latest(upper).strength_upper > latest(lower).strength_upper)
  assert.deepEqual(latest({ ...lower, workout_sessions: [], workout_logs: [] }), latest(baseline))
  assert.deepEqual(latest({ ...lower, imported_activities: [{
    id: 'wearable', user_id: owner, date, kind: 'strength', activity: 'Strength Training',
    duration_min: 45, source: 'Apple Watch', apex_workout_session_id: 'session',
  }] }), latest(lower))
})

test('planned receipts with only skipped or empty attempts cannot earn completed-work credit', () => {
  const plan = custom()
  plan.program_days[0] = { ...plan.program_days[0], day_type: 'legs_a' }
  for (const [facts, quality] of [
    [{ skipped: true }, 1],
    [{ reps: 0 }, 0],
    [{ reps: null, weight_kg: null }, 1],
    [{ reps: 10 }, 0],
  ] as Array<[Partial<WorkoutLog>, number]>) {
    const result = { ...plan, workout_sessions: [session({ quality_score: quality })], workout_logs: [log(facts)] }
    assert.deepEqual(latest(result), latest(baseline))
  }
})

test('known mobility completion-only logs retain bounded credit without invented measurements', () => {
  const completion = log({ movement_id: 'cat_cow', reps: null, weight_kg: null })
  const customReceipt = custom([completion])
  const timedReceipt = custom([{ ...completion, duration_seconds: 120 }])
  assert.deepEqual(latest(customReceipt), latest(timedReceipt))
  const mobilityDay = { ...customReceipt, program_days: [{ ...customReceipt.program_days[0], day_type: 'mobility' as const }] }
  assert.deepEqual(latest(mobilityDay), latest(timedReceipt))
  // A person's own routine is the catalogue mobility flow. Finished with no time typed, it earns the same.
  const ownRoutine = { ...mobilityDay, workout_logs: [{ ...completion, movement_id: 'mobility_flow', exercise_name: 'Mobility Flow' }] }
  assert.deepEqual(latest(ownRoutine), latest(timedReceipt))
  assert.equal(completion.duration_seconds, undefined)
  assert.equal(completion.reps, null)
})

test('legacy no-log completions and explicit external confirmations keep planned-session credit', () => {
  const plan = custom()
  plan.program_days[0] = { ...plan.program_days[0], day_type: 'legs_a' }
  const expected = latest(plan)
  assert.deepEqual(latest({ ...plan, workout_sessions: [session({ quality_score: 0 })], workout_logs: [] }), expected)
  for (const notes of ['Completed externally from the APEX guided player', 'Completed externally from the FITR MAX guided player']) {
    assert.deepEqual(latest({
      ...plan,
      workout_sessions: [session({ notes, quality_score: 0 })],
      workout_logs: [log({ skipped: true })],
    }), expected)
  }
})

test('unfinished or skipped overrides and heavier sets do not alter the fitness index', () => {
  const planned = custom()
  planned.program_days[0] = { ...planned.program_days[0], day_type: 'legs_a' }
  planned.exercises = [{ id: 'exercise', user_id: owner, program_day_id: 'custom-day' } as AppData['exercises'][number]]
  planned.workout_logs = [log({ exercise_id: 'exercise', weight_kg: 60 })]
  planned.workout_sessions = [session({ date: '2026-11-01' })]
  const pending = session({ id: 'pending', completed: false })
  const pendingLog = log({ id: 'pending', session_id: 'pending', exercise_id: 'exercise', weight_kg: 100, override_flag: true })
  assert.deepEqual(latest({ ...planned, workout_sessions: [...planned.workout_sessions, pending], workout_logs: [...planned.workout_logs, pendingLog] }), latest(planned))
  assert.deepEqual(latest({ ...baseline, workout_sessions: [session()], workout_logs: [log({ skipped: true, override_flag: true })] }), latest(baseline))
  const unmapped = {
    ...planned,
    exercises: [{ ...planned.exercises[0], program_day_id: 'unknown-day' }],
    workout_sessions: [...planned.workout_sessions, { ...pending, completed: true }],
  }
  const unmappedLog = { ...pendingLog, override_flag: false }
  // A lift with neither a known day nor a catalogue movement cannot be attributed.
  const unlisted = (entry: WorkoutLog): WorkoutLog => ({ ...entry, movement_id: null })
  assert.deepEqual(
    latest({ ...unmapped, workout_logs: [unlisted(planned.workout_logs[0]), unlisted(unmappedLog)] }),
    latest({ ...unmapped, workout_logs: [unlisted(planned.workout_logs[0]), unlisted({ ...unmappedLog, weight_kg: 60 })] }),
  )
  // The catalogue movement itself says which half of the body progressed.
  assert.ok(
    latest({ ...unmapped, workout_logs: [...planned.workout_logs, unmappedLog] }).strength_lower
      > latest({ ...unmapped, workout_logs: [...planned.workout_logs, { ...unmappedLog, weight_kg: 60 }] }).strength_lower,
  )
})

test('a planned day credits the body areas its movements trained and keeps its label for unlisted work', () => {
  const fullBody = custom([log(), log({ id: 'press', movement_id: 'push_up', weight_kg: 0 })])
  fullBody.program_days[0] = { ...fullBody.program_days[0], day_type: 'upper' }
  const rested = latest(baseline)
  assert.ok(latest(fullBody).strength_lower > rested.strength_lower)
  assert.ok(latest(fullBody).strength_upper > rested.strength_upper)
  const capacity = custom([log({ movement_id: 'push_up', weight_kg: 0 })])
  capacity.program_days[0] = { ...capacity.program_days[0], day_type: 'fix' }
  assert.equal(latest(capacity).flexibility, rested.flexibility)
  assert.ok(latest(capacity).strength_upper > rested.strength_upper)
  const unlistedLegs = custom([log({ movement_id: null })])
  unlistedLegs.program_days[0] = { ...unlistedLegs.program_days[0], day_type: 'legs_a' }
  assert.ok(latest(unlistedLegs).strength_lower > rested.strength_lower)
})

test('standard accounts with no evidence publish neither a score nor a downward trend', () => {
  const empty = computeEngine(baseline, '2026-12-01')
  assert.deepEqual(observedDomainScores(empty), {})
  assert.deepEqual(publishableSnapshots(empty), [])
  assert.equal(empty.snapshots[0].overall, empty.snapshots.at(-1)?.overall)
  const lowerOnly = computeEngine(custom(), '2026-12-01')
  assert.deepEqual(observedDomainScores(lowerOnly), { strength_lower: 51.4 })
  assert.deepEqual(publishableSnapshots(lowerOnly), [])
  assert.equal(lowerOnly.snapshots.at(-1)?.strength_lower, latest(custom()).strength_lower)
})

test('hydration credits the account/day total including food water and never counts the same food twice', () => {
  const fixture = custom()
  fixture.program_days[0] = { ...fixture.program_days[0], day_type: 't25' }
  fixture.daily_logs = [{ id: 'daily', user_id: owner, date, water_l: 1.7 } as AppData['daily_logs'][number]]
  const preferences = { user_id: owner, target_mode: 'custom', target_ml: 2000 } as AppData['hydration_preferences']
  fixture.hydration_preferences = preferences
  const events = (foodML: number) => computeEngine(fixture, date, { foodWaterML: { [date]: foodML } }).synergies.map(e => e.kind)
  assert.ok(events(300).includes('hydration_endurance'))
  fixture.hydration_events = [{ user_id: owner, local_date: date, kind: 'food', amount_ml: 300,
    client_idempotency_key: 'meal-water', updated_at: date, occurred_at: date } as AppData['hydration_events'][number]]
  fixture.hydration_preferences = { ...preferences!, target_ml: 2250 }
  assert.ok(!events(300).includes('hydration_endurance'))
  fixture.hydration_preferences = { ...preferences!, target_ml: 3500 }
  fixture.daily_logs[0].water_l = 2.5
  assert.ok(!events(0).includes('hydration_endurance'))
})

test('breakfast and a partial diary cannot be judged as a full-day calorie deficit', () => {
  const fixture = custom()
  fixture.daily_logs = [{ id: 'daily', user_id: owner, date, water_l: 0, kcal: 400, protein_g: 12 } as AppData['daily_logs'][number]]
  const deficits = (through: string) => computeEngine(fixture, through).synergies.filter(e => e.kind === 'deficit_strength')
  assert.equal(deficits(date).length, 0)
  assert.equal(deficits('2026-11-03').length, 0)
  fixture.settings = { user_id: owner, addons: { meal_rhythm_history: { [date]: {
    date, expected_meals: 3, logged_meals: 3, completion_score: 100, timing_score: 100,
    rhythm_score: 100, finalized:true, verdict:'complete_on_time', meal_times:['08:00','13:00','19:00'],
  } } } } as AppData['settings']
  assert.equal(deficits(date).length, 0)
  assert.equal(deficits('2026-11-03').length, 1)
})

const allocation = { health: 0, joint: 45, flexibility: 50, endurance: 65, strength_upper: 100, strength_lower: 40 }
const allocatedProfile = { ...baseline.profile!, avatar_starting_points: allocation }

test('self-selected starting scores publish exactly once, stay stable without receipts, and reject invalid allocations', () => {
  const noHistory = { ...baseline, profile: allocatedProfile }
  const engine = computeEngine(noHistory, date)
  const withCore = { ...allocation, strength_core: 70 }
  assert.deepEqual(observedDomainScores(engine), withCore)
  const priorWatchReading = { id: 'prior', user_id: owner, date: '2026-10-30', vo2max: 55, weight_kg: null, resting_hr: null }
  assert.deepEqual(observedDomainScores(computeEngine({ ...noHistory, health_metrics: [priorWatchReading] }, date)), withCore)
  assert.equal(publishableSnapshots(engine)[0].date, allocatedProfile.baseline_date)
  for (const invalid of [{ ...allocation, health: 1 }, { ...allocation, health: 1.5, joint: 43.5 },
    { ...allocation, unexpected: 0 }, { ...allocation, health: -1, joint: 46 }, null]) {
    const engine = computeEngine({ ...baseline, profile: { ...baseline.profile!, avatar_starting_points: invalid } }, date)
    assert.equal(publishableSnapshots(engine).length, 0)
  }
})

test('backdated Quick Log activity replays from the allocation and editing or deleting the receipt removes its old gain', () => {
  const day = '2026-10-28'
  const data = { ...custom([log()], [session({ date: day })]), profile: allocatedProfile }
  const trained = computeEngine(data, date)
  assert.equal(publishableSnapshots(trained)[0].date, day)
  assert.ok(trained.snapshots.at(-1)!.strength_lower > allocation.strength_lower)
  const edited = latest({ ...data, workout_logs: [log({ movement_id: 'cat_cow' })] })
  assert.equal(edited.strength_lower, allocation.strength_lower)
  assert.ok(edited.flexibility > allocation.flexibility)
  assert.deepEqual(observedDomainScores(computeEngine({ ...data, workout_sessions: [] }, date)), { ...allocation, strength_core: 70 })
})

test('only recorded all-skipped training lowers the selected domain, and a matching backfill erases that deduction', () => {
  const data = custom([log({ session_id: 'skip', skipped: true })], [session({ id: 'skip', program_day_id: 'lower' })])
  data.program_days.push({ ...data.program_days[0], id: 'lower', day_type: 'legs_a' })
  const allocated = { ...data, profile: allocatedProfile }
  assert.equal(latest(allocated).strength_lower, allocation.strength_lower - 1)
  assert.equal(latest({ ...allocated, workout_sessions: [session({ program_day_id: 'lower', completed: false })] }).strength_lower, allocation.strength_lower)
  assert.equal(latest(data).strength_lower, 50)
  const correction = { ...allocated, workout_sessions: [...allocated.workout_sessions,session()], workout_logs: [...allocated.workout_logs,log()] }
  assert.equal(latest(correction).strength_lower, latest({ ...custom(), profile: allocatedProfile }).strength_lower)
  assert.deepEqual(computeEngine(correction, date).synergies.filter(row => row.kind === 'skipped_session'), [])
})

test('one-time save reads the winning device allocation and sends only an owner-scoped conditional update', async () => {
  const saved = { ...equalStartingPoints }
  let writes = 0
  let reads = 0
  const client = createClient('https://example.invalid', 'test', {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: async (url, init) => {
      const request = new Request(url, init)
      const path = new URL(request.url)
      assert.equal(path.pathname, '/rest/v1/profile')
      assert.equal(path.searchParams.get('user_id'), 'eq.' + owner)
      if (request.method === 'PATCH') {
        assert.equal(path.searchParams.get('avatar_starting_points'), 'is.null')
        assert.deepEqual(await request.json(), { avatar_starting_points: allocation })
        writes++
        return new Response(null, { status: 204 })
      }
      assert.equal(request.method, 'GET')
      assert.equal(path.searchParams.get('select'), 'avatar_starting_points')
      reads++
      return Response.json({ avatar_starting_points: saved })
    } },
  })
  assert.deepEqual(await saveRemoteStartingPoints(client, owner, allocation), saved)
  assert.deepEqual([writes, reads], [1, 1])
})

/* ---- The rules day: Core Strength, drills and trunk work (web twins of FitnessBrainParityTests) ---- */
const rulesDay = '2026-11-01'
function underRules(data: AppData, rulesFrom: string | null = rulesDay, throughDate = date) {
  return computeEngine(data, throughDate, { rulesFrom }).snapshots.at(-1)!
}
const done = (movement_id: string, changes: Partial<WorkoutLog> = {}) =>
  log({ movement_id, exercise_name: movement_id, reps: null, weight_kg: null, ...changes })
// Health follows the week from the rules day, so any workout moves it. These read the bars a movement feeds.
const bars = ['joint', 'flexibility', 'endurance', 'strength_upper', 'strength_lower', 'strength_core'] as const

test('a plank feeds Core only', () => {
  const before = underRules(baseline)
  const plank = underRules(custom([done('plank', { duration_seconds: 60 })]))
  assert.equal(plank.strength_core, 51.1)
  assert.equal(plank.strength, 50.4, 'Strength is the mean of three bars from the rules day')
  for (const bar of bars) if (bar !== 'strength_core') assert.equal(plank[bar], before[bar], bar)
  assert.deepEqual(underRules(custom([done('plank', { duration_seconds: 60 })]), null), underRules(baseline, null),
    'before the rules day a plank feeds nothing, as it always did')
})

test('Core starts at the mean, so Strength and Overall hold on the rules day', () => {
  const chosen = { ...baseline, profile: allocatedProfile }
  const old = computeEngine(chosen, date).snapshots.at(-1)!
  const onRulesDay = underRules(chosen, date)
  assert.equal(onRulesDay.strength_core, (allocation.strength_upper + allocation.strength_lower) / 2)
  assert.equal(observedDomainScores(computeEngine(chosen, date, { rulesFrom: date })).strength_core, 70,
    'Core is known wherever Upper and Lower are')
  assert.equal(onRulesDay.strength, old.strength)
  assert.equal(onRulesDay.overall, old.overall)
  // A decaying account: an unfed Core falls exactly as the old mean of Upper and Lower did.
  const bespoke = buildParityFixtureScenarios().find(row => row.name === 'bespoke_partly_logged_day')!
  const before = computeEngine(bespoke.data, bespoke.throughDate).snapshots
  const after = computeEngine(bespoke.data, bespoke.throughDate, { rulesFrom: '2026-06-10' }).snapshots
  for (const [index, row] of after.entries()) {
    assert.equal(row.strength, before[index].strength, `strength on ${row.date}`)
    assert.equal(row.overall, before[index].overall, `overall on ${row.date}`)
  }
})

test('every day before the rules day matches the old engine', () => {
  const rules = '2026-11-05'
  const days = ['2026-11-02', '2026-11-03', '2026-11-06', '2026-11-07']
  const pull = { ...custom().program_days[0], id: 'pull-day', day_type: 'pull' as const }
  const data: AppData = {
    ...custom([], days.map(day => session({ id: `s-${day}`, date: day, program_day_id: 'pull-day' }))),
    exercises: [{ id: 'crunch', user_id: owner, program_day_id: 'pull-day' } as AppData['exercises'][number]],
  }
  data.program_days = [pull]
  data.workout_logs = days.flatMap((day, index) => [
    done('cable_crunch', { id: `crunch-${day}`, session_id: `s-${day}`, exercise_id: 'crunch', reps: 12, weight_kg: 20 + index * 5 }),
    done('muscle_up_practice', { id: `skill-${day}`, session_id: `s-${day}` }),
    done('single_leg_stand', { id: `balance-${day}`, session_id: `s-${day}` }),
    done('neck_isometric', { id: `neck-${day}`, session_id: `s-${day}`, duration_seconds: 30 }),
  ])
  const old = computeEngine(data, '2026-11-08')
  const next = computeEngine(data, '2026-11-08', { rulesFrom: rules })
  const before = (rows: typeof old.snapshots) => rows.filter(row => row.date < rules)
  assert.deepEqual(before(next.snapshots), before(old.snapshots))
  assert.deepEqual(next.synergies.filter(row => row.date < rules), old.synergies.filter(row => row.date < rules))
  assert.notDeepEqual(next.snapshots.at(-1), old.snapshots.at(-1), 'the rules day changes what follows it')
})

test('a skill drill feeds the bar of its muscles', () => {
  const before = underRules(baseline)
  const cases: Array<[string, Array<(typeof bars)[number]>]> = [
    ['muscle_up_practice', ['strength_upper', 'strength_core']],
    ['l_sit', ['strength_lower', 'strength_core']],
    ['front_lever_tuck_hold', ['strength_core']],
    ['german_hang', ['strength_upper', 'strength_core']],
    ['short_foot', ['joint']],
  ]
  for (const [movement, fed] of cases) {
    const after = underRules(custom([done(movement)]))
    for (const bar of bars) {
      if (fed.includes(bar)) assert.ok(after[bar] > before[bar], `${movement} feeds ${bar}`)
      else assert.equal(after[bar], before[bar], `${movement} leaves ${bar}`)
    }
  }
})

test('a balance drill ticked done feeds Joint', () => {
  const before = underRules(baseline)
  const after = underRules(custom([done('single_leg_stand')]))
  assert.equal(after.joint, 50.8)
  for (const bar of bars) if (bar !== 'joint') assert.equal(after[bar], before[bar], bar)
})

test('every catalogued strength, skill and balance movement feeds a bar', () => {
  const everyFact = { skipped: false, reps: 10, duration_seconds: 60, distance_meters: 1000, contacts: 10, rounds: 3, work_seconds: 30 }
  const silent = [...MOVEMENTS, ...CARDIO_MODALITIES].map(movement => movement.id)
    .filter(id => performedWorkoutTypes({ ...log(), ...everyFact, movement_id: id }, true).length === 0)
  assert.equal(MOVEMENTS.length + CARDIO_MODALITIES.length, 550)
  assert.deepEqual(silent, [])
})

test('the rules day is tomorrow and the earliest wins', () => {
  assert.equal(firstRulesDay('2026-11-01', '2026-12-11'), '2026-12-12', 'an account with history starts tomorrow')
  assert.equal(firstRulesDay('2026-12-11', '2026-12-11'), '2026-12-11', 'a new account starts on its start date')
  assert.equal(earliestRulesDay('2026-12-14', '2026-12-12', null, undefined, 'tomorrow'), '2026-12-12')
  assert.equal(earliestRulesDay(null, undefined), null)
})

test('a rules day more than two days ahead came from a clock set ahead and is chosen again', () => {
  // The first launch of this build ran with the clock months ahead; the clock is right again on 20 Dec.
  assert.equal(keptRulesDay(['2027-06-02', null], '2026-11-01', '2026-12-20'), '2026-12-21', 'a day no right clock could have chosen')
  assert.equal(keptRulesDay(['2026-12-12', '2027-06-02'], '2026-11-01', '2026-12-20'), '2026-12-12', 'the server holds the clock-ahead day')
  assert.equal(keptRulesDay(['2026-12-21', undefined], '2026-11-01', '2026-12-20'), '2026-12-21', 'tomorrow is a day this device chooses')
  assert.equal(keptRulesDay(['2026-12-22', null], '2026-11-01', '2026-12-20'), '2026-12-22',
    'updated in New Zealand and landed in Hawaii the same day: two days ahead is a right clock in another zone')
  assert.equal(keptRulesDay(['2026-12-23', null], '2026-11-01', '2026-12-20'), '2026-12-21', 'three days ahead no right clock chose')
  assert.equal(keptRulesDay([null, '2026-12-12'], '2026-11-01', '2026-12-20'), '2026-12-12')
  assert.equal(keptRulesDay([null, null], '2026-11-01', '2026-12-20'), '2026-12-21')
})

test('tomorrow and today are the same days east of UTC+12 as west of UTC', () => {
  const zone = process.env.TZ ?? Intl.DateTimeFormat().resolvedOptions().timeZone
  try {
    for (const where of ['Pacific/Auckland', 'America/Los_Angeles']) {
      process.env.TZ = where
      assert.equal(firstRulesDay('2026-11-01', '2026-12-11'), '2026-12-12', `${where}: an account with history starts tomorrow`)
      assert.equal(keptRulesDay(['2026-12-12', null], '2026-11-01', '2026-12-11'), '2026-12-12', `${where}: a kept tomorrow stays`)
      assert.equal(keptRulesDay([null, null], '2026-11-01', '2026-12-11'), '2026-12-12', `${where}: none kept, tomorrow`)
      assert.deepEqual(computeEngine(custom(), date).snapshots.map(row => row.date), ['2026-11-01', date],
        `${where}: the Avatar's days run from the start date to today`)
    }
  } finally {
    process.env.TZ = zone
  }
})

test('no account is scored by the current rules before they shipped', () => {
  assert.equal(firstRulesDay('2026-11-01', '2026-12-01'), '2026-12-11', 'a device clock set early')
  assert.equal(firstRulesDay('2026-12-05', '2026-12-05'), '2026-12-11')
  assert.equal(earliestRulesDay('2026-12-12', '2026-12-05'), '2026-12-11', 'a day kept from before the floor')
})

test('the device adopts the server\'s rules day even when later, but never before the floor', () => {
  assert.equal(reconcileRulesDay('2026-12-12', '2026-12-14'), '2026-12-14', 'every device scores the account from the day the server keeps')
  assert.equal(reconcileRulesDay('2026-12-12', '2026-12-05'), '2026-12-11', 'never before the day the rules shipped')
  assert.equal(reconcileRulesDay('2026-12-12', null), '2026-12-12', 'a refused write keeps the local day')
  assert.equal(reconcileRulesDay('2026-12-12', 'tomorrow'), '2026-12-12')
})

test('the stored Avatar row keeps nine values', () => {
  const raw = computeEngine(custom([done('plank', { duration_seconds: 60 })]), date, { rulesFrom: rulesDay }).snapshots.at(-1)!
  assert.ok(raw.strength_core > 0)
  const payload = avatarPublicationPayload(raw, raw)
  const nine = ['date', 'overall', 'health', 'joint', 'flexibility', 'endurance', 'strength', 'strength_upper', 'strength_lower']
  assert.deepEqual(Object.keys(payload.verified_avatar!).sort(), [...nine].sort())
  assert.deepEqual(Object.keys(payload).sort(), [...nine, 'id', 'user_id', 'verified_avatar'].sort())
  assert.equal(avatarPublicationPayload(raw, undefined).verified_avatar, null)
})

test('a refused write of the rules day resolves without throwing, so nothing waits on it', async () => {
  let writes = 0
  const client = createClient('https://example.invalid', 'test', {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: async (url, init) => {
      const request = new Request(url, init)
      const path = new URL(request.url)
      assert.equal(path.pathname, '/rest/v1/settings')
      assert.equal(request.method, 'PATCH')
      assert.equal(path.searchParams.get('user_id'), 'eq.' + owner)
      assert.deepEqual(await request.json(), { avatar_rules_from: '2026-12-12' })
      writes++
      return writes === 1
        ? Response.json({ code: 'PGRST204', message: "Could not find the 'avatar_rules_from' column of 'settings'" }, { status: 400 })
        : Response.json([{ avatar_rules_from: '2026-12-05' }])
    } },
  })
  assert.equal(await saveRemoteRulesDay(client, owner, '2026-12-12'), null)
  assert.equal(await saveRemoteRulesDay(client, owner, '2026-12-12'), '2026-12-05', 'the server keeps the earliest day')
})

/* ---- Braced work moves Core in part (web twins of FitnessBrainParityTests) ---- */
const lifted = (...movements: string[]) =>
  custom(movements.map((movement_id, index) => log({ id: `lift-${index}`, movement_id, exercise_name: movement_id })))
const plankDay = (...braced: string[]) => custom([done('plank', { duration_seconds: 60 }), ...lifted(...braced).workout_logs])
const guarded = '9a0fffbc-bb02-40ac-834a-d4e339b32574'
const asGuarded = (data: AppData): AppData => {
  const mine = <Row extends { user_id: string }>(rows: Row[]) => rows.map(row => ({ ...row, user_id: guarded }))
  return { ...data, profile: { ...data.profile!, user_id: guarded, profile_kind: 'bespoke', bespoke_protocol_id: 'constantine-v8.5' },
    program_days: mine(data.program_days), workout_sessions: mine(data.workout_sessions), workout_logs: mine(data.workout_logs),
    imported_activities: mine(data.imported_activities), settings: null }
}

test('a push-up only day moves Core by a quarter of a direct day', () => {
  const before = underRules(baseline).strength_core
  const direct = underRules(plankDay()).strength_core - before
  const pushUps = underRules(lifted('push_up')).strength_core
  // A plank adds 2 × 1.005 × (1 − 50/110) = 1.10 at 50, and a quarter of that is 0.27.
  assert.equal(pushUps, 50.3)
  assert.ok(Math.abs(pushUps - before - direct / 4) < 0.1, `push-ups ${pushUps - before} against a plank ${direct}`)
  assert.equal(underRules(lifted('push_up', 'push_up', 'push_up')).strength_core, pushUps, 'three sets are still one movement')
})

test('two braced movements move Core by half', () => {
  assert.equal(underRules(lifted('push_up', 'barbell_back_squat')).strength_core, 50.5)
})

test('three braced movements still stop at half', () => {
  assert.equal(underRules(lifted('push_up', 'barbell_back_squat', 'pull_up')).strength_core, 50.5)
})

test('one plank in the day gives full Core credit', () => {
  const plank = underRules(plankDay()).strength_core
  assert.equal(underRules(plankDay('push_up', 'barbell_back_squat')).strength_core, plank, 'braced work adds nothing to a direct day')
  assert.ok(plank > underRules(lifted('push_up', 'barbell_back_squat')).strength_core)
  assert.ok(underRules(lifted('push_up', 'barbell_back_squat')).strength_core > underRules(baseline).strength_core)
})

test('a seated machine day does not move Core', () => {
  const before = underRules(baseline)
  const machines = underRules(lifted('leg_extension', 'seated_leg_curl', 'machine_chest_press', 'lat_pulldown'))
  assert.equal(machines.strength_core, before.strength_core)
  assert.ok(machines.strength_upper > before.strength_upper && machines.strength_lower > before.strength_lower)
  assert.ok(underRules(lifted('goblet_squat', 'push_up')).strength_core > before.strength_core, 'the same areas trained standing do')
})

test('braced work before the rules day changes nothing', () => {
  const data = lifted('push_up', 'barbell_back_squat')
  assert.deepEqual(computeEngine(data, date, { rulesFrom: '2026-11-03' }), computeEngine(data, date))
  assert.ok(underRules(data).strength_core > underRules(baseline).strength_core, 'from the rules day it does')
})

test('braced work holds off Core decay only in part', () => {
  const core = (data: AppData) => underRules(asGuarded(data)).strength_core
  // Core starts at 51 and a day's decay toward 38.5 takes 0.28. Push-ups add a quarter of a plank's 1.08
  // and keep a quarter of what decay takes: 51.1. Holding off all of it would give 51.3, none of it 51.0.
  assert.equal(core(baseline), 50.7)
  assert.equal(core(lifted('push_up')), 51.1)
  assert.equal(core(plankDay()), 52.1)
})

test('each movement gets the Core credit a trainer would give it', () => {
  const expected = {
    push_up: 'indirect', incline_push_up: 'indirect', knee_push_up: 'indirect', diamond_push_up: 'indirect',
    pike_push_up: 'indirect', barbell_back_squat: 'indirect', goblet_squat: 'indirect', barbell_overhead_press: 'indirect',
    kettlebell_swing: 'indirect', barbell_row: 'indirect', pull_up: 'indirect', chin_up: 'indirect',
    plank: 'direct', conventional_deadlift: 'direct', renegade_row: 'direct', farmers_carry: 'direct',
    leg_extension: 'none', seated_leg_curl: 'none', machine_chest_press: 'none', dumbbell_bench_press: 'none',
    chest_supported_row: 'none', preacher_curl_machine: 'none',
  }
  assert.deepEqual(Object.fromEntries(Object.keys(expected).map(id => [id, coreCredit(id)])), expected)
})

/* One movement done with another implement gets the same Core credit (twins of FitnessBrainParityTests). */
const coreFamilies: Array<[string, CoreCredit, string[]]> = [
  ['every loaded carry is direct', 'direct', ['farmers_carry', 'kettlebell_farmers_walk', 'farmers_walk_with_trap_bar',
    'suitcase_carry', 'yoke_walk', 'bottoms_up_carry', 'kettlebell_bottoms_up_carry', 'waiter_walk', 'overhead_carry', 'kettlebell_overhead_carry']],
  ['every renegade row holds a plank on one arm, so it is direct', 'direct',
    ['renegade_row', 'kettlebell_renegade_row', 'dumbbell_renegade_row_with_push_up', 'kettlebell_push_up_to_row']],
  ['both Copenhagen planks are direct', 'direct', ['copenhagen_plank', 'copenhagen_side_plank_long_lever']],
  ['glute bridges and hip thrusts are done with the back supported, so they give none', 'none', ['glute_bridge',
    'barbell_glute_bridge', 'single_leg_glute_bridge', 'hip_thrust_barbell', 'barbell_hip_thrust_single_leg', 'hip_thrust_dumbbell',
    'b_stance_hip_thrust', 'hip_thrust_bodyweight', 'single_leg_hip_thrust_bodyweight', 'frog_pump', 'machine_hip_thrust', 'hip_thrust_smith']],
  ['the cable pull-through is a standing hinge, so it still counts in part', 'indirect', ['cable_pull_through']],
  ['a leg curl with the hips held up counts in part', 'indirect',
    ['sliding_leg_curl', 'hamstring_walkout', 'glute_ham_walkout', 'nordic_curl', 'nordic_eccentric']],
  ['a Smith machine squat loads the trunk as a barbell squat does', 'indirect',
    ['smith_machine_squat', 'smith_machine_back_squat', 'smith_split_squat', 'barbell_back_squat', 'split_squat']],
  ['Smith machine presses and the Smith hip thrust give none', 'none',
    ['smith_machine_bench_press', 'smith_machine_incline_bench_press', 'incline_smith_press', 'smith_machine_shoulder_press', 'hip_thrust_smith']],
  ['both bench dips give none', 'none', ['bench_dip_feet_on_floor', 'bench_dip_feet_elevated']],
  ['isolation work standing at a cable gives none', 'none', ['cable_fly', 'cable_cross_over_high_to_low',
    'cable_cross_over_low_to_high', 'standing_cable_fly', 'cable_lateral_raise', 'cable_kickback', 'cable_hip_flexion']],
  ['a straight-arm pulldown counts in part with a cable or a band', 'indirect', ['straight_arm_pulldown', 'band_straight_arm_pulldown']],
  ['every lat pulldown is done seated or kneeling, so it gives none', 'none',
    ['lat_pulldown', 'band_lat_pulldown', 'lat_pulldown_single_arm', 'towel_door_pulldown']],
  ['every good morning is direct', 'direct', ['good_morning', 'band_good_morning', 'kettlebell_good_morning']],
  ['a suitcase deadlift is direct with a dumbbell or a kettlebell', 'direct', ['suitcase_deadlift', 'kettlebell_suitcase_deadlift']],
  ['a lunge with a twist is direct with a mace or a kettlebell', 'direct', ['steel_mace_rotational_lunge', 'kettlebell_lunge_with_rotation']],
]
for (const [family, credit, ids] of coreFamilies) {
  test(family, () => {
    assert.deepEqual(ids.filter(id => !MOVEMENTS.some(movement => movement.id === id)), [], 'every name is in the catalogue')
    assert.deepEqual(Object.fromEntries(ids.map(id => [id, coreCredit(id)])), Object.fromEntries(ids.map(id => [id, credit])))
  })
}

test('every strength movement gets exactly one Core credit, and the iPhone catalogue carries the same', () => {
  const counts: Record<string, number> = {}
  for (const movement of MOVEMENTS) {
    if (!['resistance_dynamic', 'resistance_isometric', 'plyometric'].includes(movement.entityType)) continue
    counts[coreCredit(movement.id)] = (counts[coreCredit(movement.id)] ?? 0) + 1
  }
  assert.deepEqual(counts, { direct: 103, indirect: 183, none: 130 })
  const bundled = Object.fromEntries(movementTiming.movements.map(row => [row.id, (row as { core_credit?: string }).core_credit]))
  assert.deepEqual(bundled, Object.fromEntries([...MOVEMENTS, ...CARDIO_MODALITIES].map(row => [row.id, coreCredit(row.id)])),
    'stale: run node --experimental-strip-types ios/APEXNative/Tools/generate-movement-timing.mts')
})

/* ---- Health follows the weekly habit (web twins of FitnessBrainParityTests) ---- */
const week = ['2026-11-02', '2026-11-03', '2026-11-04', '2026-11-05', '2026-11-06', '2026-11-07', '2026-11-08']
function lift(day: string, minutes = 50, program_day_id = 'pull-day'): WorkoutSession {
  return session({ id: `lift-${day}`, date: day, program_day_id, started_at: `${day}T10:00:00.000Z`,
    completed_at: new Date(Date.parse(`${day}T10:00:00.000Z`) + minutes * 60_000).toISOString() })
}
function walk(day: string, minutes: number, changes: Partial<ImportedActivity> = {}): ImportedActivity {
  return { id: `walk-${day}`, user_id: owner, date: day, kind: 'endurance', activity: 'Walking',
    duration_min: minutes, source: 'Apple Watch', active_energy_kcal: minutes * 3, ...changes }
}
function habit(sessions: WorkoutSession[], imported: ImportedActivity[] = [], addons: Partial<Settings['addons']> = {}): AppData {
  return {
    ...custom([], sessions),
    program_days: (['pull', 't25'] as const).map(type => ({ ...custom().program_days[0], id: `${type}-day`, day_type: type })),
    imported_activities: imported,
    settings: { user_id: owner, addons } as AppData['settings'],
  }
}
const health = (data: AppData, rulesFrom: string | null = rulesDay, throughDate = week[6]) =>
  computeEngine(data, throughDate, { rulesFrom }).snapshots.map(row => row.health)
const sleep = (day: string, score: number) =>
  ({ date: day, source: 'apple' as const, sleep_score: score, sleep_pct: null, recovery_pct: null, updated_at: `${day}T07:00:00Z` })
const steadyWeek = (): [WorkoutSession[], ImportedActivity[]] =>
  [[lift(week[0]), lift(week[2]), lift(week[4])], [walk(week[1], 30), walk(week[3], 30)]]

test('a steady week pays Health more than one huge day', () => {
  const idle = health(habit([])).at(-1)!
  const steady = health(habit(...steadyWeek())).at(-1)!
  const hike = health(habit([], [walk(week[0], 240)])).at(-1)!
  assert.ok(hike > idle, 'one long hike still pays a little')
  assert.ok(steady > hike, `steady ${steady} beats the hike ${hike}`)
})

test('overreaching with poor recovery pays less', () => {
  const nights = { recovery_history: [sleep(week[0], 40), sleep(week[1], 40), sleep(week[2], 70), sleep(week[3], 40), sleep(week[4], 40)] }
  const [lifts, walks] = steadyWeek()
  const steady = health(habit(lifts, walks, nights)).at(-1)!
  const overreach = health(habit([
    lift(week[0], 75), lift(week[2], 75), lift(week[4], 75),
    ...[week[1], week[3], week[5]].map(day => lift(day, 60, 't25-day')),
  ], [], nights)).at(-1)!
  assert.ok(overreach < steady, `overreach ${overreach} pays less than steady ${steady}`)
})

test('a rest day inside a full week earns the same gain', () => {
  const five = week.slice(0, 5).map(day => lift(day, 60))
  const rested = health(habit(five))
  const trainedThrough = health(habit([...five, lift(week[5], 60)]))
  assert.ok(rested[5] > rested[4], 'the rest day still gains')
  assert.equal(rested[5], trainedThrough[5], 'resting inside a full week pays what training that day pays')
})

test('a workout the Watch also recorded counts once', () => {
  // Monday's plan day, done on Tuesday with the Watch started ten minutes early and linked to the receipt.
  const tuesday = (time: string) => new Date(`${week[1]}T${time}`).toISOString()
  const monday = session({ id: 'monday', date: week[0], program_day_id: 'pull-day',
    started_at: tuesday('12:00'), completed_at: tuesday('12:45') })
  const recording = walk(week[1], 55, { kind: 'strength', apex_workout_session_id: 'monday' })
  const once = health(habit([monday]))
  assert.ok(once.at(-1)! > health(habit([])).at(-1)!, 'the workout moves Health')
  assert.deepEqual(health(habit([monday], [recording])), once)
  // Not joined when stored: the iPhone's pairing rule makes it the same workout, so Health is the same on both.
  const unlinked = walk(week[1], 55, { kind: 'strength', activity: 'Traditional Strength Training',
    workout_name_key: 'health.workout.traditional_strength_training', healthkit_workout_id: 'hk-monday',
    source_bundle_id: 'com.apple.health', started_at: tuesday('11:50'), ended_at: tuesday('12:45') })
  assert.deepEqual(health(habit([monday], [unlinked])), once)
})

test('an Orbit run and the Watch\'s recording of it are one workout for the Avatar', () => {
  // iPhone WorkoutInsightsTests.testAnOrbitRunItsStandInAndItsWatchRecordingAreOneWorkoutInInsightsAndTheAvatarScore:
  // the engine input leaves out the run's stand-in row when a running recording began within two minutes of it.
  // Twenty minutes each, so two of them would feed Endurance more than one.
  const run = { id: 'run-tuesday', user_id: owner, client_idempotency_key: 'run-tuesday', local_date: week[1],
    started_at: `${week[1]}T12:00:00.000Z`, ended_at: `${week[1]}T12:20:00.000Z`, status: 'completed' as const, metrics: { distance_m: 3_000 } }
  const standIn = walk(week[1], 20, { id: importedActivityId(run.local_date, owner, `orbit:${run.id}`), activity: 'APEX Orbit: easy run',
    source: 'APEX Orbit', active_energy_kcal: undefined })
  const recording = (started: string) => walk(week[1], 20, { id: `watch-${started}`, activity: 'Running', healthkit_workout_id: `hk-${started}`,
    started_at: `${week[1]}T${started}.000Z`, ended_at: `${week[1]}T12:20:00.000Z`, workout_name_key: 'health.workout.outdoor_run',
    distance_km: 3, source_bundle_id: 'com.apple.health' })
  const endurance = (imported: ImportedActivity[]) =>
    computeEngine(habit([], imported), week[6], { rulesFrom: rulesDay, runs: [run] }).snapshots.at(-1)!.endurance
  assert.equal(endurance([standIn, recording('12:00:30')]), endurance([recording('12:00:30')]), 'the run is the Watch recording')
  assert.ok(endurance([standIn]) > endurance([]), 'a run the Watch did not record still counts')
  assert.ok(endurance([standIn, recording('12:10:00')]) > endurance([recording('12:10:00')]), 'a run ten minutes off is another workout')
})

test('Avatar waits for missing Orbit matches, then credits the Watch and Orbit only once', () => {
  const { data, throughDate, rulesFrom, runs } = buildParityFixtureScenarios().find(s => s.name === 'orbit_run_watch_recorded')!
  assert.ok(runs)
  const user = data.profile!.user_id
  const imports = data.imported_activities
  const minutes = (history: readonly ProfileRun[]) => withoutRecordedRuns(imports, orbitStandIns(history, user))
    .reduce((sum, activity) => sum + activity.duration_min, 0)
  assert.equal(minutes([]), 210, 'scoring before Orbit loads would count two runs twice')
  assert.equal(scoringRunsForAvatar(user, imports, null), null)
  assert.equal(scoringRunsForAvatar(user, imports, { ownerID: user, runs: runs.slice(0, 1), complete: false }), null)
  assert.equal(scoringRunsForAvatar(user, imports, { ownerID: 'another owner', runs: [], complete: true }), null)
  for (const complete of [false, true]) {
    const matched = scoringRunsForAvatar(user, imports, { ownerID: user, runs, complete })
    assert.ok(matched, 'a populated offline cache can resolve all possible matches')
    assert.equal(minutes(matched), 150)
    assert.equal(computeEngine(data, throughDate, { rulesFrom, runs: matched }).snapshots.at(-1)!.endurance, 54.4)
  }
  assert.deepEqual(scoringRunsForAvatar(user, imports, { ownerID: user, runs: [], complete: true }), [],
    'a successful empty fetch is different from a pending one')
})

test('Avatar remains available without a potential same-day Orbit and Watch pair', () => {
  const orbit = walk(week[0], 20, { source: 'APEX Orbit', activity: 'APEX Orbit: easy' })
  const run = walk(week[0], 20, { id: 'watch', activity: 'Running', started_at: week[0] + 'T12:00:00Z' })
  for (const imports of [[], [orbit], [run], [orbit, { ...run, user_id: 'another owner' }],
    [orbit, { ...run, date: week[1] }], [orbit, { ...run, hidden_at: run.started_at }], [orbit, walk(week[0], 12)]]) {
    assert.deepEqual(scoringRunsForAvatar(owner, imports, null), [])
  }
  assert.equal(scoringRunsForAvatar(owner, [orbit, run], null), null)
})

test('few steps never lower Health', () => {
  const steps = (count: number) => ({ watch_activity_history: week.map(day => ({
    date: day, steps: count, active_calories: 0, exercise_minutes: 0,
    suggested_level: 'sedentary' as const, selected_level: 'sedentary' as const, updated_at: `${day}T21:00:00Z` })) })
  assert.deepEqual(health(habit([], [], steps(2_000))), health(habit([])))
  assert.ok(health(habit([], [], steps(9_000))).at(-1)! > health(habit([])).at(-1)!, 'a walking week lifts Health')
})

test('a Watch recording is weighed against the newest weigh-in, as the iPhone engine weighs it', async () => {
  // iPhone FitnessBrainService.engineInput starts from data.weighedProfile(). The profile still says 80 kg and the
  // scale said 70 kg: 260 kcal in 40 minutes is 0.081 kcal per kg per minute at 80 kg and 0.093 at 70 kg, so the
  // recording is vigorous and counts as 80 minutes of the week.
  const { weighedProfile } = await import('../src/lib/strengthProgress.ts')
  const sunday = '2026-11-22'
  const scale = { id: 'scale', user_id: owner, date: '2026-11-16', weight_kg: 70, estimated_tdee: null }
  const weighed = { ...habit([], [walk('2026-11-17', 40, { active_energy_kcal: 260 })]), daily_logs: [scale] } as AppData
  const setUpAt70 = { ...weighed, profile: { ...weighed.profile!, weight_kg: 70 } }
  const scored = health({ ...weighed, profile: weighedProfile(weighed, sunday) }, rulesDay, sunday)
  assert.deepEqual(scored, health(setUpAt70, rulesDay, sunday), 'an account weighed at 70 kg is scored like one set up at 70 kg')
  assert.ok(scored.at(-1)! > health(weighed, rulesDay, sunday).at(-1)!, 'the profile\'s 80 kg would count 40 minutes')
  const appStore = readFileSync(new URL('../src/store/AppStore.tsx', import.meta.url), 'utf8')
  assert.match(appStore, /computeEngine\(\{ \.\.\.data, profile: weighedProfile\(data, scoreClock\.date\) \}, scoreClock\.date,/,
    'the website\'s Avatar is computed from the weighed profile')
})

test('activity before the rules day is not counted', () => {
  const data = habit(week.slice(0, 5).map(day => lift(day, 60)))
  assert.deepEqual(health(data, '2026-11-09', '2026-11-12'), health(data, null, '2026-11-12'))
  assert.ok(health(data, week[0], '2026-11-12').at(-1)! > health(data, null, '2026-11-12').at(-1)!)
})

test('a protected account decays less as its week fills, and an ordinary account never decays', () => {
  const idle = health(asGuarded(habit([]))).at(-1)!
  const oneWalk = health(asGuarded(habit([], [walk(week[0], 40)]))).at(-1)!
  const fullWeek = health(asGuarded(habit(week.slice(0, 5).map(day => lift(day, 60))))).at(-1)!
  assert.ok(idle < oneWalk && oneWalk < fullWeek, `idle ${idle} < one walk ${oneWalk} < full week ${fullWeek}`)
  const ordinary = health(habit(week.slice(0, 5).map(day => lift(day, 60))), rulesDay, '2026-11-28')
  for (const [index, value] of ordinary.entries()) if (index) assert.ok(value >= ordinary[index - 1], `day ${index}`)
})

/* ---- The iPhone parity fixture ---- */
const parityFixture = JSON.parse(readFileSync(PARITY_FIXTURE_PATH, 'utf8'))

test('the iPhone parity fixture is what the website engine produces today', () => {
  // The fixture records its day; targets and seed dates read the clock, so rebuild on that day.
  mock.timers.enable({ apis: ['Date'], now: Date.parse(`${parityFixture.generated_on}T12:00:00.000Z`) })
  try {
    assert.deepEqual(JSON.parse(JSON.stringify(buildParityFixture())), parityFixture,
      'stale: run node --experimental-strip-types ios/APEXNative/Tools/generate-parity-fixtures.mts')
  } finally {
    mock.timers.reset()
  }
})

test('the twelve parity scenarios from before Core keep their Avatar values', () => {
  const avatarOnly = (value: unknown) => JSON.parse(JSON.stringify(value,
    (key, entry) => key === 'strength_core' || key === 'targets' ? undefined : entry))
  const earlier = parityFixture.scenarios.slice(0, 12).map((row: { name: string; expected: unknown }) => ({ name: row.name, expected: row.expected }))
  // sha256 of the same twelve scenarios in the fixture at 3bd4df2f, the last commit before Core existed.
  assert.equal(createHash('sha256').update(JSON.stringify(avatarOnly(earlier))).digest('hex'),
    '00e6e60be4ac3bb13b84293f08daedb53b52ebb523f928126aa1064e2ac70837')
})
