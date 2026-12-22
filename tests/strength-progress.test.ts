import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { assessJointCheckin, buildExerciseFamilies, buildStrengthSeries, checkinDue, distinctInsightTexts, finishedWorkouts, recordIndex, sessionStrengthInsights, strengthInsightText, totalRecordedWork, withoutReplays, workingLoads } from '../src/lib/strengthProgress.ts'
import { seedProfile } from '../src/data/seed.ts'
import { exerciseHistory, guardianCheck, recommendLoad, typicalIncrement } from '../src/lib/progression.ts'
import { EMPTY_DATA, type AppData, type Exercise, type JointCheckin, type ProgramDay } from '../src/lib/types.ts'
import { descriptorForExercise } from '../src/lib/exerciseLogging.ts'
import { dumbbellsPerRep } from '../src/data/exerciseCatalog.ts'

function strengthData(): AppData {
  return {
    ...EMPTY_DATA,
    profile: seedProfile('u'),
    workout_sessions: [
      { id: 's1', user_id: 'u', date: '2026-04-15', program_day_id: 'd', is_lite: false, is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' },
      { id: 's2', user_id: 'u', date: '2026-07-14', program_day_id: 'd', is_lite: false, is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' },
    ],
    workout_logs: [
      { id: 'l1', user_id: 'u', session_id: 's1', exercise_id: 'bench', exercise_name: 'Bench Press', set_no: 1, weight_kg: 80, reps: 8, rir: 2, skipped: false, override_flag: false, created_at: '' },
      { id: 'l2', user_id: 'u', session_id: 's2', exercise_id: 'bench', exercise_name: 'Bench Press', set_no: 1, weight_kg: 85, reps: 8, rir: 2, skipped: false, override_flag: false, created_at: '' },
      { id: 'l3', user_id: 'u', session_id: 's2', exercise_id: 'bench', exercise_name: 'Bench Press', set_no: 2, weight_kg: 82.5, reps: 9, rir: 1, skipped: false, override_flag: false, created_at: '' },
    ],
  }
}

function progressionData(rir: number | null): { data: AppData; exercise: Exercise } {
  const exercise: Exercise = {
    id: 'bench', user_id: 'u', program_day_id: 'd', name: 'Bench Press', sets: 1,
    rep_min: 8, rep_max: 12, rep_unit: 'reps', per_side: false, rest_sec: 120,
    tempo_up_s: 1, tempo_down_s: 2, tempo_pause_s: 0, tempo_note: '', notes: '',
    increment_kg: 2.5, is_lite: false, optional: false, sort_order: 0,
  }
  return {
    exercise,
    data: {
      ...EMPTY_DATA,
      workout_sessions: [{
        id: 's1', user_id: 'u', date: '2026-08-20', program_day_id: 'd',
        is_lite: false, is_deload: false, is_event_recovery: false, completed: true,
        quality_score: 1, started_at: null, completed_at: null, notes: '',
      }],
      workout_logs: [{
        id: 'l1', user_id: 'u', session_id: 's1', exercise_id: 'bench',
        exercise_name: 'Bench Press', set_no: 1, weight_kg: 60, reps: 12, rir,
        skipped: false, override_flag: false, created_at: '2026-08-20T10:00:00Z',
      }],
    },
  }
}

for (const [scenario, reps, expected] of [
  ['complete', [12, 12, 12], 22.5], ['skipped', [12, 12, 0], 20],
  ['missing one', [12, 12], 20], ['missing two', [12], 20], ['short', [12, 12, 9], 20],
  ['duplicate', [12, 12, 12], 20], ['extra', [12, 12, 0, 12], 20],
] as const) {
  test('progression requires every prescribed set in its session – ' + scenario, () => {
    const { data, exercise } = progressionData(2)
    exercise.sets = 3
    data.exercises = [exercise]
    data.workout_logs = reps.map((value, i) => ({ ...data.workout_logs[0], weight_kg: 20, reps: value,
      id: String(i), set_no: scenario === 'duplicate' && i === 2 ? 2 : i + 1, skipped: !value }))
    const result = recommendLoad(data, exercise)
    assert.equal(result.weight, expected)
    assert.equal(result.reason.startsWith('Repeat last load'), expected === 20)
  })
}

test('a Light session uses its own shorter prescription', () => {
  const { data, exercise } = progressionData(2)
  exercise.sets = 3
  const light = { ...exercise, is_lite: true, id: 'light', sets: 2 }
  data.exercises = [exercise, light]
  data.workout_sessions[0].is_lite = true
  for (const count of [2, 1]) {
    data.workout_logs = Array.from({ length: count }, (_, i) => ({ ...data.workout_logs[0],
      exercise_id: light.id, id: String(i), set_no: i + 1, weight_kg: 20 }))
    assert.equal(recommendLoad(data, exercise).weight, count === 2 ? 22.5 : 20)
  }
})

test('progression requires explicit reserve at or above the two-RIR target', () => {
  for (const [rir, expected] of [[null, 60], [0, 60], [1, 60], [2, 62.5], [5, 62.5]] as const) {
    const { data, exercise } = progressionData(rir)
    assert.equal(recommendLoad(data, exercise).weight, expected, `RIR ${rir}`)
  }
})

test('a dumbbell press suggests the next load of one dumbbell', () => {
  // iPhone testADumbbellPressSuggestsTheNextLoadOfOneDumbbell
  const { data, exercise } = progressionData(2)
  const move = { ...exercise, name: 'Flat Dumbbell Press', movement_id: 'dumbbell_bench_press' }
  data.workout_logs = [1, 2].map((set_no) => ({ ...data.workout_logs[0], id: `press-${set_no}`, set_no,
    exercise_name: move.name, movement_id: move.movement_id, weight_kg: 20, reps: 12 }))
  // The totals count both dumbbells; the suggestion stays with the 20 kg typed for one.
  const recommendation = recommendLoad(data, move)
  assert.equal(recommendation.weight, 22.5)
  assert.equal(recommendation.previous?.weight, 20)
})

test('a revisioned exercise keeps same-account movement progression without borrowing another account', () => {
  const { data, exercise } = progressionData(2)
  const rebuilt = { ...exercise, id: 'bench-generation-2' }

  assert.equal(recommendLoad(data, rebuilt).weight, 62.5)
  assert.equal(recommendLoad(data, { ...rebuilt, user_id: 'other-user' }).weight, null)
})

test('strength series uses per-set loads and creates an honest 90-day comparison', () => {
  const data = strengthData()
  const series = buildStrengthSeries(data)
  assert.equal(series.length, 1)
  assert.deepEqual(series[0].points[1].setWeights, { 1: 85, 2: 82.5 })
  const insight = sessionStrengthInsights(data, 's2')[0]
  assert.equal(insight.loadDelta, 5)
  assert.equal(insight.daysCompared, 90)
  assert.ok((insight.estimated1rmDelta ?? 0) > 0)
})

test('tracked history survives regenerated exercise row ids and keeps one point per session', () => {
  const data = strengthData()
  const template = data.workout_logs[0]
  data.workout_logs = [
    { ...template, id: 'front-1a', session_id: 's1', exercise_id: 'front-generation-1', exercise_name: 'Front Lunge', movement_id: 'forward_lunge', set_no: 1, weight_kg: 20, reps: 12 },
    { ...template, id: 'front-1b', session_id: 's1', exercise_id: 'front-generation-1', exercise_name: 'Front Lunge', movement_id: 'forward_lunge', set_no: 2, weight_kg: 20, reps: 12 },
    { ...template, id: 'front-2a', session_id: 's2', exercise_id: 'front-generation-2', exercise_name: 'Front Lunge', movement_id: 'forward_lunge', set_no: 1, weight_kg: 25, reps: 12 },
    { ...template, id: 'front-2b', session_id: 's2', exercise_id: 'front-generation-2', exercise_name: 'Front Lunge', movement_id: 'forward_lunge', set_no: 2, weight_kg: 25, reps: 12 },
  ]

  const series = buildStrengthSeries(data)

  assert.equal(series.length, 1)
  assert.equal(series[0].key, 'movement:forward_lunge')
  assert.deepEqual(series[0].points.map((point) => point.topWeight), [20, 25])
  assert.deepEqual(series[0].points.map((point) => point.volume), [480, 600])
})

test('the receipt claims a rise in strength only when the estimate rose', () => {
  // iPhone testInsightTextReportsDirectionInThePersonsLanguage
  const data = strengthData()
  const insight = sessionStrengthInsights(data, 's2').find((row) => (row.loadDelta ?? 0) > 0)!
  const say = (estimated1rmDelta: number | null, language: 'en' | 'ro' | 'th', daysCompared = 31) =>
    strengthInsightText({ ...insight, name: 'Bench Press', loadDelta: 2.5, daysCompared, estimated1rmDelta }, language)
  assert.equal(say(6, 'en'), 'You increased Bench Press by 2.5 kg across 31 days. Estimated strength rose 6.0 kg.')
  assert.equal(say(6, 'ro'), 'Ai crescut greutatea de lucru pentru Bench Press cu 2.5 kg în 31 de zile. Forța estimată a urcat cu 6.0 kg.')
  assert.equal(say(6, 'th'), 'น้ำหนักฝึก Bench Press เพิ่มขึ้น 2.5 กก. ใน 31 วัน ความแข็งแรงโดยประมาณเพิ่ม 6.0 กก.')
  for (const change of [0, -3.4, null]) {
    assert.equal(say(change, 'en'), 'You increased Bench Press by 2.5 kg across 31 days.')
    assert.equal(say(change, 'ro'), 'Ai crescut greutatea de lucru pentru Bench Press cu 2.5 kg în 31 de zile.')
    assert.equal(say(change, 'th'), 'น้ำหนักฝึก Bench Press เพิ่มขึ้น 2.5 กก. ใน 31 วัน')
  }
  assert.equal(say(null, 'ro', 1), 'Ai crescut greutatea de lucru pentru Bench Press cu 2.5 kg în 1 zi.')
  assert.equal(strengthInsightText({ ...insight, reference: null }, 'en'), null)
})

test('workout receipt removes repeated strength signal copy', () => {
  assert.deepEqual(
    distinctInsightTexts([
      'First clean baseline recorded.',
      'First clean baseline recorded.',
      'Front Lunge increased by 5 kg.',
      'Calf Raise held steady.',
    ], 3),
    [
      'First clean baseline recorded.',
      'Front Lunge increased by 5 kg.',
      'Calf Raise held steady.',
    ],
  )
})

test('legacy strength insights exclude signed bodyweight load', () => {
  const data = strengthData()
  data.workout_logs.push({
    id: 'pull-up', user_id: 'u', session_id: 's2', exercise_id: 'pull-up',
    exercise_name: 'Pull-Up', set_no: 1, weight_kg: 10, reps: 8, rir: 2,
    movement_id: 'pull_up', duration_seconds: null, distance_meters: null, contacts: null,
    rounds: null, work_seconds: null, recovery_seconds: null,
    skipped: false, override_flag: false, created_at: '',
  })

  assert.deepEqual(buildStrengthSeries(data).map((series) => series.name), ['Bench Press'])
})

test('joint check-in separates isolated load reduction from whole-body deload signals', () => {
  const base: JointCheckin = { id: 'a', date: '2026-07-01', arms: 3, core: 3, legs: 3 }
  assert.equal(assessJointCheckin({ ...base, id: 'b', arms: 8 }).state, 'regional_deload')
  assert.equal(assessJointCheckin({ ...base, id: 'c', arms: 7, legs: 7 }).state, 'whole_deload')
  assert.equal(assessJointCheckin({ ...base, id: 'd', core: 9 }).state, 'stop_and_review')
  assert.equal(assessJointCheckin({ ...base, id: 'e', arms: 5 }, base).state, 'watch')
})

test('joint check-in becomes due once a full week has elapsed', () => {
  const latest: JointCheckin = { id: 'a', date: '2026-07-08', arms: 2, core: 2, legs: 2 }
  assert.equal(checkinDue([latest], '2026-07-14'), false)
  assert.equal(checkinDue([latest], '2026-07-15'), true)
})

test('rank all performed sessions, including reps-only sessions, independently of weighted points', () => {
  const data = strengthData()
  const receipt = data.workout_sessions[0]
  const set = data.workout_logs[0]
  data.workout_sessions.push(
    { ...receipt, id: 'old', date: '2020-01-01' },
    { ...receipt, id: 'foreign', user_id: 'other' },
    { ...receipt, id: 'draft', completed: false },
  )
  const press = { ...set, exercise_name: 'Leg Press', movement_id: 'leg_press' }
  const row = { ...set, exercise_name: 'Machine Row', movement_id: 'machine_row' }
  data.workout_logs = [
    { ...row, session_id: 's2', weight_kg: 70 },
    { ...row, session_id: 's1', weight_kg: 65 },
    { ...press, session_id: 'old', weight_kg: 60, reps: 5 },
    { ...press, session_id: 'old', weight_kg: 60, reps: 8, set_no: 2 },
    { ...press, session_id: 's1', weight_kg: null },
    { ...press, session_id: 's2', weight_kg: null },
    { ...set, exercise_name: 'Band or DB Curls', movement_id: 'dumbbell_curl', weight_kg: 80 },
    { ...set, exercise_name: 'Dumbbell Curl', movement_id: 'dumbbell_curl', weight_kg: 8 },
    { ...set, exercise_name: 'Dead Hang', movement_id: 'dead_hang', weight_kg: 85, duration_seconds: 30, reps: null },
    { ...set, exercise_name: 'Custom band exercise', weight_kg: 90 },
    { ...set, exercise_name: 'Skipped', skipped: true },
    { ...set, exercise_name: 'Empty', weight_kg: null, reps: null },
    { ...set, exercise_name: 'Unfinished', session_id: 'draft' },
    { ...set, exercise_name: 'Orphan', session_id: 'missing' },
    { ...set, exercise_name: 'Wrong owner', user_id: 'other' },
    { ...set, exercise_name: 'Wrong receipt owner', session_id: 'foreign' },
    { ...set, exercise_name: 'Invalid load', weight_kg: Infinity, reps: null },
  ].map((log, index) => ({ ...log, id: 'set-' + index }))
  const ranked = buildExerciseFamilies(data)
  assert.deepEqual(ranked.map((item) => [item.name, item.sessionCount]), [
    ['Leg Press', 3], ['Row', 2], ['Biceps Curl', 1],
    ['Custom band exercise', 1], ['Dead Hang', 1],
  ])
  const weighted = buildStrengthSeries(data)
  assert.deepEqual(weighted.map((item) => [item.name, item.region, item.points.length]), [
    ['Leg Press', 'lower', 1], ['Machine Row', 'upper', 2], ['Dumbbell Curl', 'upper', 1],
  ])
  assert.deepEqual([weighted[0].points[0].date, weighted[0].points[0].topWeight, weighted[0].points[0].topReps], ['2020-01-01', 60, 8])
  assert.equal(weighted[2].points[0].topWeight, 8)
  assert.deepEqual(buildExerciseFamilies({ ...data, profile: null, settings: null }), [])
})

test('legacy treadmill distances count as one movement and never produce a weight curve', () => {
  const data = strengthData()
  const set = data.workout_logs[0]
  data.workout_logs = [
    { ...set, session_id: 's1', exercise_name: 'Treadmill Run · 3 km · 2° · 20 min', weight_kg: null, reps: null },
    { ...set, session_id: 's2', exercise_name: 'Treadmill Run · 5 km · 1° · 30 min', weight_kg: null, reps: null },
  ].map((log, index) => ({ ...log, id: 'set-' + index }))
  const history = buildExerciseFamilies(data)
  assert.deepEqual(history.map((item) => [item.name, item.sessionCount, item.variants[0].points.length]), [['Treadmill Run', 2, 0]])
})

test('substitute catalog IDs keep different equipment in distinct load curves', () => {
  const data = strengthData()
  const set = data.workout_logs[0]
  data.workout_logs = [
    { ...set, exercise_name: 'Dumbbell Curl', movement_id: 'dumbbell_curl', weight_kg: 12 },
    { ...set, exercise_name: 'Barbell Curl', movement_id: 'dumbbell_curl', weight_kg: 35, session_id: 's2' },
    { ...set, exercise_name: 'Cable Hip Adduction', movement_id: 'hip_adduction', weight_kg: 10 },
    { ...set, exercise_name: 'Hip Adduction Machine', movement_id: 'hip_adduction', weight_kg: 50, session_id: 's2' },
  ].map((log, index) => ({ ...log, id: 'set-' + index }))
  assert.deepEqual(buildStrengthSeries(data).map(({ name, points }) => [name, points.map((point) => point.topWeight)]), [
    ['Barbell Curl', [35]], ['Dumbbell Curl', [12]], ['Hip Adduction Machine', [50]], ['Cable Hip Adduction', [10]],
  ])
})

test('June’s exercise families count distinct receipts across aliases and morning/evening workouts on one date', () => {
  const data = strengthData()
  const set = data.workout_logs[0]
  data.workout_sessions = ['morning','evening','other'].map((id, index) => ({
    ...data.workout_sessions[0], id, date: index === 2 ? '2026-07-15' : '2026-07-14',
    started_at: index === 0 ? '2026-07-14T08:00:00Z' : index === 1 ? '2026-07-14T18:00:00Z' : '2026-07-15T08:00:00Z',
  }))
  const performed = (name: string, session_id: string, movement_id: string | null, weight_kg: number | null) =>
    ({ ...set, session_id, exercise_name: name, movement_id, weight_kg })
  data.workout_logs = [
    performed('Weighted Dumbbell Hip Thrust','morning',null,24),
    performed('Weighted Dumbbell Hip Thrust','morning',null,24),
    performed('Dumbbell Hip Thrust','evening','hip_thrust_dumbbell',22),
    performed('B-Stance or Single-Leg Hip Thrust','evening','b_stance_hip_thrust',10),
    performed('B-Stance or Single-Leg Hip Thrust','other','b_stance_hip_thrust',12),
    performed('Strict Push-Up','morning','push_up',null),
    performed('Diamond or Close-Grip Push-Up','morning',null,null),
    performed('Weighted or Feet-Elevated Push-Up','evening',null,null),
    performed('Glute Bridge','morning','glute_bridge',null),
    { ...performed('Gimbal Front Hold','morning','plank',null), duration_seconds: 25 },
    { ...performed('Plank','evening','plank',null), duration_seconds: 30 },
    performed('Pike Push-Up','morning','pike_push_up',null),
    performed('Cable Curl + Rope Pressdown','morning','cable_curl',10),
    performed('Cable Curl','evening','cable_curl',12),
  ].map((log, index) => ({ ...log, id: 'set-' + index }))
  const families = buildExerciseFamilies(data)
  assert.deepEqual(families.slice(0,2).map(f => [f.key,f.region,f.sessionCount,f.variants.length]), [
    ['family:hip_thrust','lower',3,2], ['family:push_up','upper',2,3],
  ])
  assert.deepEqual(families[0].variants.map(v => [v.name, v.points.map(p => p.topWeight)]), [
    ['B-Stance or Single-Leg Hip Thrust', [10,12]],
    ['Dumbbell Hip Thrust', [24,22]],
  ])
  assert.ok(families.some(f => f.name === 'Glute Bridge'))
  assert.equal(families.find(f => f.name === 'Gimbal Front Hold')?.sessionCount, 1)
  assert.equal(families.find(f => f.name === 'Plank')?.sessionCount, 1)
  assert.ok(families.some(f => f.name === 'Pike Push-Up'))
  assert.ok(families.some(f => f.name === 'Cable Curl + Rope Pressdown'))
  assert.equal(families.find(f => f.name === 'Biceps Curl')?.sessionCount, 1)
})

test('calendar ticks and chart points share the elapsed-day scale, with repeated dates at the same position', async () => {
  const { datedChartAxis } = await import('../src/lib/datedChartAxis.ts')
  const axis = datedChartAxis(['2026-09-01','2026-09-02','2026-09-02','2026-09-11'], 'en')
  assert.deepEqual(axis.positions,[0,0.1,0.1,1])
  assert.deepEqual(axis.ticks.map(t => t.fraction), [0,0.3,0.7,1])
  assert.equal(datedChartAxis(['2026-09-01','2026-09-01'], 'ro').ticks.length,1)
})

test('lifetime work sums actual external kg × measured reps from each eligible set once', () => {
  const data = strengthData()
  const set = data.workout_logs[0]
  const lift = (name: string, movement_id: string | null, reps: number | null, weight_kg: number | null) =>
    ({ ...set, exercise_name: name, movement_id, reps, weight_kg })
  data.workout_logs = [
    lift('Dumbbell Hip Thrust','hip_thrust_dumbbell',8,50),
    { ...lift('Dumbbell Hip Thrust','hip_thrust_dumbbell',5,60), set_no: 2 },
    lift('Weighted Dumbbell Hip Thrust',null,4,null),
    lift('Weighted Dumbbell Hip Thrust',null,null,20),
    lift('B-Stance or Single-Leg Hip Thrust','b_stance_hip_thrust',6,30),
    { ...lift('Dumbbell Hip Thrust','hip_thrust_dumbbell',8,150), skipped:true },
    { ...lift('Dumbbell Hip Thrust','hip_thrust_dumbbell',8,150), user_id:'foreign' },
    lift('Push-Up','push_up',10,0),
    lift('Weighted Push-Up','weighted_push_up',6,10),
    lift('Weighted or Feet-Elevated Push-Up',null,8,20),
    lift('Pull-Up','pull_up',8,-20),
    lift('Band-Assisted Pull-Up','band_assisted_pull_up',6,30),
    lift('Assisted Pull-Up Machine','assisted_pull_up_machine',10,40),
    lift('Band Row','band_row',12,30),
    { ...lift('Treadmill Run',null,180,80), duration_seconds:180, distance_meters:500 },
    lift('Wrist Roller','wrist_roller',3,10),
  ].map((log, index) => ({ ...log, id: 'set-' + index }))
  data.workout_logs.push({ ...data.workout_logs[0] })
  const families = buildExerciseFamilies(data)
  const hip = families.find(f => f.name === 'Hip Thrust')!
  assert.equal(hip.sessionCount,1)
  // The B-Stance thrust is typed per side: 6 a side moved 30 kg on 12 reps.
  const moved = { repsBeyondTyped:true, volumeBeyondTyped:true }
  const typed = { repsBeyondTyped:false, volumeBeyondTyped:false }
  assert.deepEqual(hip.work,{sets:5, recordedReps:29, liftedKg:1060, loadedReps:25, missingReps:true, missingVolume:true, ...moved})
  assert.deepEqual(hip.variants.find(v => v.name === 'Dumbbell Hip Thrust')?.work,
    {sets:4, recordedReps:17, liftedKg:700, loadedReps:13, missingReps:true, missingVolume:true, ...typed})
  const unilateral = hip.variants.find(v => v.name.startsWith('B-Stance'))!
  assert.equal(unilateral.work.liftedKg,360)
  assert.deepEqual(unilateral.points.map(p => p.topWeight),[30])
  assert.deepEqual(families.find(f => f.name === 'Push-Up')?.work,
    {sets:3, recordedReps:24, liftedKg:60, loadedReps:6, missingReps:false, missingVolume:false, ...typed})
  assert.deepEqual(families.find(f => f.name === 'Pull-Up')?.work,
    {sets:3, recordedReps:24, liftedKg:null, loadedReps:0, missingReps:false, missingVolume:false, ...typed})
  assert.equal(families.find(f => f.name === 'Row')?.work.recordedReps,12)
  assert.equal(families.find(f => f.name === 'Row')?.work.liftedKg,null)
  for (const name of ['Treadmill Run','Wrist Roller']) {
    assert.equal(families.find(f => f.name === name)?.work.recordedReps,null)
    assert.equal(families.find(f => f.name === name)?.work.liftedKg,null)
  }
  assert.deepEqual(totalRecordedWork(families), {
    sets: 14, recordedReps: 89, liftedKg: 1120, loadedReps: 31, missingReps: true, missingVolume: true, ...moved,
  })
})

test('family charts aggregate variations per completed session and keep same-day workouts separate', () => {
  const data = strengthData()
  data.workout_sessions = ['pm', 'am'].map(id => ({
    ...data.workout_sessions[0], id, started_at: '2026-04-15T' + (id === 'am' ? '06' : '18') + ':00:00Z',
  }))
  const exercise = progressionData(2).exercise
  data.exercises = [{ ...exercise, id: 'bulgarian', name: 'Bulgarian Split Squats', per_side: true }]
  const set = data.workout_logs[0]
  data.workout_logs = [
    { ...set, session_id:'pm', exercise_name:'Strict Push-Up', reps:9, weight_kg:null },
    { ...set, session_id:'am', exercise_name:'Strict Push-Up', reps:12, weight_kg:null },
    { ...set, session_id:'am', exercise_name:'Hindu Push-Up', movement_id:'hindu_push_up', reps:6, weight_kg:null },
    { ...set, session_id:'am', exercise_name:'Bulgarian Split Squats', exercise_id:'bulgarian', reps:8, weight_kg:14 },
    { ...set, session_id:'am', exercise_name:'Walking Lunges', reps:10, weight_kg:7 },
    { ...set, session_id:'pm', exercise_name:'Bulgarian Split Squats', exercise_id:'bulgarian', reps:null, weight_kg:15 },
  ].map((log,i) => ({ ...log, id:'set-' + i }))
  const history = buildExerciseFamilies(data)
  const pushUp = history.find(family => family.name === 'Push-Up')!
  assert.deepEqual(pushUp.sessions.map(s => [s.sessionId,s.work.recordedReps]), [['am',18],['pm',9]])
  const splitSquat = history.find(family => family.name === 'Split Squat')!
  // 14 kg × 8 a side counts both sides; the plural name is no catalogue movement, so its dumbbell count is unknown.
  assert.deepEqual(splitSquat.sessions.map(s => [s.work.liftedKg,s.work.missingVolume]), [[224,false],[null,true]])
  // Two 7 kg dumbbells, 10 lunges a side.
  assert.equal(history.find(family => family.name === 'Lunge')?.work.liftedKg,280)
  assert.equal(totalRecordedWork(history).liftedKg,504)
})

test('legacy holds, checkmarks and timed prescriptions count as sets without contributing reps or load', () => {
  const data = strengthData()
  const exercise = progressionData(2).exercise
  data.exercises = [
    { ...exercise, id:'side', name:'Side Plank', rep_unit:'seconds' },
    { ...exercise, id:'new', name:'Cable hold practice', rep_unit:'seconds' },
    { ...exercise, id:'foreign', name:'Cable hold practice', user_id:'foreign', rep_unit:'reps' },
  ]
  const set = data.workout_logs[0]
  data.workout_logs = [
    ...Array.from({length:4}, () => ({ ...set, exercise_id:null, exercise_name:'Dead Hang', reps:30 })),
    ...Array.from({length:2}, () => ({ ...set, exercise_id:'side', exercise_name:'Side Plank', reps:25 })),
    { ...set, exercise_id:'deleted', exercise_name:'Cable hold practice', reps:12 },
    { ...set, exercise_id:null, exercise_name:'Focus T25 · Stretch', reps:1 },
    { ...set, exercise_id:null, exercise_name:'FocusT25 session (Shaun T), Alpha or Beta cycle', reps:25 },
    { ...set, exercise_id:null, exercise_name:'Dead Hang', reps:999, duration_seconds:0 },
    { ...set, exercise_id:null, exercise_name:'Dead Hang', reps:null, duration_seconds:15 },
    { ...set, exercise_id:null, exercise_name:'Dead Hang', reps:35, skipped:true },
    { ...set, exercise_id:null, exercise_name:'Custom set', reps:8, weight_kg:10 },
  ].map((log,i) => ({ ...log, id:'set-' + i }))
  const families = buildExerciseFamilies(data)
  assert.equal(families.find(f => f.name === 'Dead Hang')?.work.sets,5)
  assert.equal(families.find(f => f.name === 'Side Plank')?.work.sets,2)
  assert.equal(families.find(f => f.name === 'Cable hold practice')?.work.recordedReps,null)
  assert.deepEqual(totalRecordedWork(families), {
    sets:11, recordedReps:8, liftedKg:80, loadedReps:8, missingReps:false, missingVolume:false,
    repsBeyondTyped:false, volumeBeyondTyped:false,
  })
})

test('training profile compares equal-rep session peaks across inclusive halves and ignores skipped, future and timed reps', async () => {
  const { trainingProfile,trainingProfileLines,athleteTitle } = await import('../src/lib/trainingProfile.ts')
  const data = strengthData()
  data.workout_sessions = ['2026-08-11','2026-09-01','2026-10-01','2026-11-08','2026-08-10','2026-11-09'].map((date,i) =>
    ({...data.workout_sessions[0], id: 's'+i, date}))
  const set = data.workout_logs[0]
  data.workout_logs = [[0,8,40],[0,8,50],[1,8,60],[2,8,60],[2,6,90],[3,8,70],[4,8,100],[5,8,100]].map(([i,reps,weight],idx)=>
    ({...set,id:'w'+idx,exercise_name:'Dumbbell Hip Thrust',movement_id:'hip_thrust_dumbbell',session_id:'s'+i,reps,weight_kg:weight}))
  data.workout_logs.push({...data.workout_logs[4]}, {...set,id:'x',session_id:'s2',movement_id:'wrist_roller',reps:400},
    {...set,id:'y',session_id:'s1',skipped:true,weight_kg:1000})
  const result = trainingProfile(data,[],'2026-11-08')
  const scoped = trainingProfile(data, [], '2026-10-01', '2026-09-01')
  assert.equal(scoped.workouts,2)
  assert.deepEqual(scoped.period,{ from:'2026-09-01', split:'2026-09-16', to:'2026-10-01', days:31 })
  const scopedLines = trainingProfileLines(scoped,'en',s=>s).join(' ')
  assert.match(scopedLines,/Earlier period · 1 Sept 2026 – 15 Sept 2026/)
  assert.match(scopedLines,/Later period · 16 Sept 2026 – 1 Oct 2026/)
  assert.match(trainingProfileLines(scoped,'th',s=>s).join(' '),/16 ก\.ย\. 2026 – 1 ต\.ค\. 2026/)
  assert.equal(result.focus,'Resistance-focused')
  assert.equal(athleteTitle(result), 'Strength athlete')
  assert.equal(athleteTitle({ ...result, muscleGrowthGoal: true }), 'Bodybuilder')
  assert.equal(athleteTitle({ ...result, focus: 'Mixed training', muscleGrowthGoal: true }), 'All-rounder')
  assert.equal(result.workouts,4)
  assert.equal(result.medianReps,11)
  assert.deepEqual(result.comparison,{name:'Dumbbell Hip Thrust',reps:8,previous:55,recent:65})
  assert.match(trainingProfileLines(result,'en',s=>s).join(' '),/Workouts per week 0.3/)
})

test('training profile deduplicates Health and Orbit, skips unknown and hidden copies, and counts mixed receipts once', async () => {
  const { trainingProfile } = await import('../src/lib/trainingProfile.ts')
  const data = strengthData()
  data.workout_sessions = [{...data.workout_sessions[0],id:'s',date:'2026-11-06'}]
  data.workout_logs = [{...data.workout_logs[0],session_id:'s',exercise_name:'Weighted Dumbbell Hip Thrust',weight_kg:null}]
  const imported = { user_id:'u',source:'Watch',kind:'endurance' as const,activity:'Running',date:'2026-11-06',duration_min:20 }
  data.imported_activities = [
    {...imported,id:'1',healthkit_workout_id:'hk-1',apex_workout_session_id:'s',started_at:'2026-11-06T09:00:00Z'},
    {...imported,id:'2',healthkit_workout_id:'hk-1'},
    {...imported,id:'3',healthkit_workout_id:'hk-3',hidden_at:'2026-11-06'},
    {...imported,id:'4',healthkit_workout_id:'hk-3'},
    {...imported,id:'5',workout_name_key:'health.workout.unknown',activity:'Apple Health Workout',kind:'mobility'},
    {...imported,id:'6',apex_workout_session_id:'missing'},
    {...imported,id:'7',user_id:'someone-else'},
    {...imported,id:'8',source_bundle_id:'ch.apexperformance.APEX'},
  ]
  const orbit = (id:string,date:string,time:string) => ({
    id,user_id:'u',client_idempotency_key:id,local_date:date,started_at:date+'T'+time+':00Z',ended_at:date+'T12:00:00Z',
    metrics:{distance_m:3300},status:'completed' as const,
  })
  const runs = [orbit('duplicate','2026-11-06','09:01'),orbit('second','2026-11-07','10:00'),orbit('third','2026-11-08','10:00')]
  const result = trainingProfile(data,runs,'2026-11-08')
  assert.deepEqual(result.counts,{Resistance:1,Cardio:3,Mobility:0})
  assert.equal(result.workouts,3)
  assert.equal(result.focus,'Running-focused')
  assert.equal(trainingProfile(data,[],'2026-11-08').focus,'Limited history')
})

function receipt(id: string, date: string, start: string | null, end: string | null, overrides: Partial<AppData['workout_sessions'][number]> = {}) {
  return { id, user_id: 'u', date, program_day_id: 'day', is_lite: false, is_deload: false, is_event_recovery: false,
    completed: true, quality_score: 1, started_at: start, completed_at: end, notes: '', ...overrides }
}

function hipThrustSets(sessionId: string): AppData['workout_logs'] {
  return [1, 2, 3].map((set_no) => ({ id: `${sessionId}-${set_no}`, user_id: 'u', session_id: sessionId, exercise_id: null,
    exercise_name: 'B-Stance or Single-Leg Hip Thrust', set_no, weight_kg: 36, reps: 10, rir: null,
    skipped: false, override_flag: false, created_at: '' }))
}

test('a replayed receipt counts once in Insights, the profile, the report and the photo poster', async () => {
  const { workoutInsights } = await import('../src/lib/workoutInsights.ts')
  const { trainingProfile } = await import('../src/lib/trainingProfile.ts')
  const { completedWorkoutHistoryForDate, finishedWorkoutHistoryForDate } = await import('../src/lib/completedWorkoutHistory.ts')
  const { reportExerciseRecords } = await import('../src/lib/avatarReport.ts')
  const { progressJourney } = await import('../src/lib/progressComparison.ts')
  const original = receipt('original', '2026-10-30', '2026-10-30T20:05:22.981Z', '2026-10-30T21:30:00Z')
  const replay = receipt('replay', '2026-10-30', '2026-10-30T20:05:22.981Z', '2026-10-31T20:27:35Z')
  const data: AppData = { ...EMPTY_DATA, profile: seedProfile('u'), workout_sessions: [original, replay],
    workout_logs: [...hipThrustSets('original'), ...hipThrustSets('replay')] }

  assert.deepEqual(withoutReplays([replay, original]).map((session) => session.id), ['original'], 'The receipt finished first is the workout.')
  const [family] = buildExerciseFamilies(data)
  assert.equal(family.sessionCount, 1)
  // 36 kg × 10 a side, three sets (iPhone: 2 160).
  assert.equal(family.work.liftedKg, 2_160)
  const insight = workoutInsights({ ownerID: 'u', from: '2026-10-30', to: '2026-10-30', sessions: data.workout_sessions,
    logs: data.workout_logs, importedActivities: [] })
  assert.equal(insight.workouts, 1)
  assert.equal(insight.sets, 3)
  assert.equal(insight.volumeKg, 2_160)
  assert.equal(completedWorkoutHistoryForDate({ ...data, program_days: [] }, '2026-10-30').length, 1)
  const watch = { id: 'watch', user_id: 'u', date: '2026-10-30', kind: 'strength' as const, activity: 'Traditional Strength Training',
    duration_min: 80, source: 'Apple Watch', healthkit_workout_id: 'hk-watch', apex_workout_session_id: 'replay' }
  assert.deepEqual(finishedWorkoutHistoryForDate({ ...data, program_days: [], imported_activities: [watch] }, '2026-10-30')
    .map((item) => item.id), ['original'], 'A recording joined to the replay is not listed as a second workout.')
  assert.equal(trainingProfile(data, [], '2026-10-30', '2026-10-30').workouts, 1)
  assert.equal(reportExerciseRecords(data, { from: '2026-10-30', to: '2026-10-30' }).values().next().value?.sets.length, 3)
  const journey = progressJourney({ data, ownerId: 'u', through: '2026-10-30' })
  assert.deepEqual([journey.workouts, journey.sets, journey.movedKg], [1, 3, 2_160], 'The photo totals and the poster read the workout once.')
})

test('every workout count reads one person\'s finished workouts with a replay counted once', () => {
  const done = receipt('done', '2026-08-29', '2026-08-29T10:00:00.000Z', '2026-08-29T11:00:00.000Z')
  const replay = receipt('replay', '2026-08-29', '2026-08-29T10:00:00.000Z', '2026-08-29T11:05:00.000Z')
  const counted = finishedWorkouts('u', [done, replay,
    receipt('other', '2026-08-29', '2026-08-29T10:00:00.000Z', null, { user_id: 'someone-else', program_day_id: 'other-day' }),
    receipt('open', '2026-08-29', '2026-08-29T10:00:00.000Z', null, { completed: false, program_day_id: 'open-day' })])
  assert.deepEqual(counted.map((session) => session.id), ['done'], 'One finished workout: not its replay, another person\'s, or an open one.')
  // Without a start there is no instant to replay, and another programme day is another workout.
  assert.equal(withoutReplays([receipt('a', '2026-08-29', null, null), receipt('b', '2026-08-29', null, null)]).length, 2)
  assert.equal(withoutReplays([done, { ...replay, program_day_id: 'other-day' }]).length, 2)
})

test('a day with no recorded load is not a zero kilogram day', () => {
  const move: Exercise = {
    id: 'bench', user_id: 'u', program_day_id: 'd', name: 'Bench Press', sets: 1,
    rep_min: 8, rep_max: 12, rep_unit: 'reps', per_side: false, rest_sec: 120,
    tempo_up_s: 1, tempo_down_s: 2, tempo_pause_s: 0, tempo_note: '', notes: '',
    increment_kg: 2.5, is_lite: false, optional: false, sort_order: 0,
  }
  const days = (sets: Array<{ date: string; weight: number | null; reps: number; rir: number }>): AppData => ({
    ...EMPTY_DATA,
    workout_sessions: sets.map((set, index) => receipt(`s${index}`, set.date, null, null, { program_day_id: 'd' })),
    workout_logs: sets.map((set, index) => ({ id: `l${index}`, user_id: 'u', session_id: `s${index}`, exercise_id: 'bench',
      exercise_name: 'Bench Press', set_no: 1, weight_kg: set.weight, reps: set.reps, rir: set.rir,
      skipped: false, override_flag: false, created_at: '' })),
  })
  // The load of the middle day was cleared on its receipt, which stores it as empty.
  const cleared = days([
    { date: '2026-01-05', weight: 40, reps: 10, rir: 1 },
    { date: '2026-01-12', weight: null, reps: 10, rir: 1 },
    { date: '2026-01-19', weight: 42.5, reps: 10, rir: 1 },
  ])
  const history = exerciseHistory(cleared, move)
  assert.deepEqual(history.map((point) => point.topWeight), [40, 42.5])
  assert.equal(typicalIncrement(history, 5), 2.5, 'The step was 2.5 kg, not 42.5 from nothing.')

  // Cleared on the latest day: the last load on record is the one to repeat, and the one "previous" names.
  const latest = days([
    { date: '2026-01-05', weight: 40, reps: 10, rir: 1 },
    { date: '2026-01-12', weight: null, reps: 12, rir: 2 },
  ])
  const recommendation = recommendLoad(latest, move)
  assert.equal(recommendation.previous?.weight, 40)
  assert.equal(recommendation.weight, 40)
  assert.equal(guardianCheck(40, recommendation, 1.5).triggered, false, 'Repeating the last load is no spike.')

  // A load typed as 0 is a recorded load and stays a day of its own.
  assert.deepEqual(exerciseHistory(days([{ date: '2026-01-05', weight: 0, reps: 10, rir: 1 }]), move).map((point) => point.topWeight), [0])
})

function loadHistory(name: string, movement: string, sets: Array<[string, number | null, number | null]>) {
  const data: AppData = { ...EMPTY_DATA, profile: seedProfile('u'),
    workout_sessions: sets.map(([date], index) => receipt(`load-${index}`, date, null, null, { program_day_id: `day-${index}` })),
    workout_logs: sets.map(([, kg, reps], index) => ({ id: `load-set-${index}`, user_id: 'u', session_id: `load-${index}`,
      exercise_id: null, exercise_name: name, movement_id: movement, set_no: 1, weight_kg: kg, reps, rir: null,
      skipped: false, override_flag: false, created_at: '' })) }
  const variant = buildExerciseFamilies(data)[0]?.variants[0]
  assert.ok(variant)
  return variant
}

test('every movement that needs dumbbells says how many one rep moves', async () => {
  // iPhone testEveryMovementThatNeedsDumbbellsSaysHowManyOneRepMoves
  const { EXERCISE_CATALOG, dumbbellsPerRep } = await import('../src/data/exerciseCatalog.ts')
  for (const id of new Set(EXERCISE_CATALOG.map((item) => item.movementID))) {
    const count = dumbbellsPerRep(id)
    const item = EXERCISE_CATALOG.find((candidate) => candidate.movementID === id)!
    if (item.equipment.split(' · ').includes('Dumbbells')) assert.ok(count === 1 || count === 2, `${id} needs dumbbells, so one rep moves one or two`)
    else assert.equal(count, null, `${id} needs no dumbbells`)
  }
  assert.equal(dumbbellsPerRep('dumbbell_bench_press'), 2)
  assert.equal(dumbbellsPerRep('goblet_squat'), 1)
  assert.equal(dumbbellsPerRep('one_arm_dumbbell_row'), 1)
  assert.equal(dumbbellsPerRep('bulgarian_split_squat'), 2)
})

test('totals count every dumbbell and every side while loads stay as typed', () => {
  // iPhone testTotalsCountEveryDumbbellAndEverySideWhileLoadsStayAsTyped
  const day = '2026-11-03'
  // Two 20 kg dumbbells pressed 10 times moved 400 kg; 20 kg stays the load of each dumbbell.
  const bench = loadHistory('Flat Dumbbell Press', 'dumbbell_bench_press', [[day, 20, 10]])
  assert.equal(bench.work.liftedKg, 400)
  assert.equal(bench.work.recordedReps, 10)
  assert.equal(bench.work.liftedKg! / bench.work.loadedReps, 40)
  assert.equal(bench.work.volumeBeyondTyped, true)
  assert.equal(bench.work.repsBeyondTyped, false)
  assert.deepEqual(workingLoads(bench).map((load) => load.kg), [20])
  assert.deepEqual(bench.points.map((point) => point.topWeight), [20])
  assert.equal(loadHistory('Goblet Squat', 'goblet_squat', [[day, 20, 10]]).work.liftedKg, 200)
  // 15 kg in each hand, 10 a side: 30 kg moved on each of 20 reps.
  const split = loadHistory('Bulgarian Split Squat', 'bulgarian_split_squat', [[day, 15, 10]])
  assert.equal(split.work.liftedKg, 600)
  assert.equal(split.work.recordedReps, 20)
  assert.equal(split.work.repsBeyondTyped, true)
  assert.deepEqual(workingLoads(split).map((load) => load.kg), [15])
  const row = loadHistory('One-Arm Dumbbell Row', 'one_arm_dumbbell_row', [[day, 20, 10]])
  assert.equal(row.work.liftedKg, 400)
  assert.equal(row.work.recordedReps, 20)
  // A barbell and an exercise the catalogue does not know move what was typed.
  for (const typed of [loadHistory('Barbell Back Squat', 'barbell_back_squat', [[day, 100, 5]]), loadHistory('Garage Press', '', [[day, 100, 5]])]) {
    assert.equal(typed.work.liftedKg, 500)
    assert.equal(typed.work.recordedReps, 5)
    assert.equal(typed.work.volumeBeyondTyped || typed.work.repsBeyondTyped, false)
  }
  // A backpack is the whole load: only the two sides count twice.
  const backpack = loadHistory('Reverse Lunge (backpack)', 'reverse_lunge', [[day, 10, 10]])
  assert.equal(backpack.work.liftedKg, 200)
  assert.equal(backpack.work.recordedReps, 20)

  // The same rule with the set saved under a programme row that says whether it is done per side.
  const cases: Array<[name: string, movement: string | null, kg: number | null, reps: number, perSide: boolean, moved: number | null, movedReps: number]> = [
    ['Flat Dumbbell Press', 'dumbbell_bench_press', 20, 10, false, 400, 10],
    ['Goblet Squat', 'goblet_squat', 20, 10, false, 200, 10],
    ['Bulgarian Split Squat', 'bulgarian_split_squat', 15, 10, true, 600, 20],
    ['One-Arm Dumbbell Row', 'one_arm_dumbbell_row', 20, 10, true, 400, 20],
    ['Alternating Dumbbell Bench Press', 'alternating_dumbbell_bench_press', 20, 10, true, 400, 20],
    ['Barbell Back Squat', 'barbell_back_squat', 100, 5, false, 500, 5],
    ['Garage Press', null, 100, 5, false, 500, 5],
    ['Reverse Lunge (backpack)', 'reverse_lunge', 10, 10, true, 200, 20],
    ['B-Stance or Single-Leg Hip Thrust', 'b_stance_hip_thrust', 36, 10, true, 720, 20],
    ['Dumbbell Curl', 'dumbbell_curl', 3.5, 8, false, 56, 8],
    ['Weighted Push-Up', 'weighted_push_up', 10, 8, false, 80, 8],
    ['Garage Press', null, 10, 10, true, 200, 20],
    ['Dead Bug', 'dead_bug', null, 10, true, null, 20],
    ['Barbell Bench Press', 'barbell_bench_press', null, 10, false, null, 10],
  ]
  for (const [name, movement, kg, reps, perSide, moved, movedReps] of cases) {
    const data: AppData = { ...EMPTY_DATA, profile: seedProfile('u'),
      exercises: [{ ...progressionData(2).exercise, id: 'row', name, movement_id: movement, per_side: perSide }],
      workout_sessions: [receipt('moved', day, null, null)],
      workout_logs: [{ id: 'moved-set', user_id: 'u', session_id: 'moved', exercise_id: 'row', exercise_name: name, movement_id: movement,
        set_no: 1, weight_kg: kg, reps, rir: 2, skipped: false, override_flag: false, created_at: '' }] }
    const work = totalRecordedWork(buildExerciseFamilies(data))
    const label = `${name} ${kg ?? 'blank'} × ${reps}${perSide ? ' a side' : ''}`
    assert.equal(work.liftedKg, moved, label)
    assert.equal(work.recordedReps, movedReps, label)
    assert.equal(work.sets, 1, label)
    // A blank load on a lift that takes one leaves the total partial.
    assert.equal(work.missingVolume, name === 'Barbell Bench Press', label)
  }
})

// iPhone testABarbellVersionOfADumbbellMovementCountsItsLoadOnceAndIsNotLabelledPerDumbbell
test('a barbell version of a dumbbell movement counts its load once and is not labelled per dumbbell', () => {
  const day = '2026-11-03'
  // The catalogue files these barbell lifts under movements it loads with two dumbbells.
  for (const [name, movement] of [['Barbell Shrug', 'shrug'], ['Barbell Curl', 'dumbbell_curl']]) {
    assert.equal(dumbbellsPerRep(movement), 2)
    const barbell = loadHistory(name, movement, [[day, 60, 10]])
    assert.equal(barbell.work.liftedKg, 600, name)
    assert.equal(barbell.work.volumeBeyondTyped, false, name)
    assert.equal(descriptorForExercise({ name, movement_id: movement }).loadIsPerDumbbell, false,
      `${name}: the weight typed is the bar's, not one dumbbell's`)
  }
  // The dumbbell version counts both and asks for one dumbbell's weight.
  assert.equal(loadHistory('Dumbbell Shrug', 'shrug', [[day, 30, 10]]).work.liftedKg, 600)
  assert.equal(descriptorForExercise({ name: 'Dumbbell Shrug', movement_id: 'shrug' }).loadIsPerDumbbell, true)
})

test('the training profile classifies by the reps typed', async () => {
  // iPhone testTheTrainingProfileClassifiesByTheRepsTyped
  const { trainingProfile } = await import('../src/lib/trainingProfile.ts')
  const data: AppData = { ...EMPTY_DATA, profile: seedProfile('u'), workout_sessions: [receipt('split', '2026-11-03', null, null)],
    workout_logs: [{ id: 'split-set', user_id: 'u', session_id: 'split', exercise_id: null, exercise_name: 'Bulgarian Split Squat',
      movement_id: 'bulgarian_split_squat', set_no: 1, weight_kg: 15, reps: 10, rir: 2, skipped: false, override_flag: false, created_at: '' }] }
  // Ten a side is a set of ten for the rep range, although the totals count twenty.
  assert.equal(trainingProfile(data, [], '2026-11-03').medianReps, 10)
})

test('a load saved without reps is that session\'s working load for the chart and the working leg', () => {
  const squat = loadHistory('Bulgarian Split Squat', 'bulgarian_split_squat', [['2026-11-03', 20, 8], ['2026-11-10', 25, null]])
  // A recorded load stays on the chart when its reps were cleared: the load is known, the reps are not.
  assert.deepEqual(squat.points.map((point) => point.topWeight), [20, 25])
  assert.deepEqual(workingLoads(squat).map((load) => load.kg), [20, 25])
  assert.equal(workingLoads(squat).at(-1)?.reps, null)
})

test('first, latest, best and change come from one series that counts an explicit zero', () => {
  const curl = loadHistory('Dumbbell Curl', 'dumbbell_curl', [['2026-11-03', 0, 12], ['2026-11-10', 20, 10], ['2026-11-17', 25, 10]])
  const loads = workingLoads(curl)
  // The report starts this exercise at its 0 kg session, so the change is 25 kg, not 5.
  assert.deepEqual(loads.map((load) => load.kg), [0, 20, 25])
  assert.equal(loads.at(-1)!.kg - loads[0].kg, 25)
  assert.equal(recordIndex(loads), 2)
  // Equal loads: the most reps win, and the earliest session wins an exact tie.
  assert.equal(recordIndex([{ kg: 20, reps: 8 }, { kg: 20, reps: 10 }, { kg: 20, reps: 10 }, { kg: 20, reps: null }]), 1)
  // A series that never carries a load is no chart.
  assert.deepEqual(workingLoads(loadHistory('Dumbbell Curl', 'dumbbell_curl', [['2026-11-03', 0, 12], ['2026-11-10', null, 10]])), [])
  // A plain bodyweight movement saved without a weight carried no added load: 0 kg, "Bodyweight only".
  const push = loadHistory('Push-Up', 'push_up', [['2026-11-03', null, 12], ['2026-11-10', 10, 8]])
  assert.deepEqual(workingLoads(push).map((load) => [load.kg, load.reps]), [[0, 12], [10, 8]])
  // A weighted one saved blank stays unknown (iPhone testPDFOrdersUpperAndLowerBodyChartsByRecordedLoadChange).
  const weighted = loadHistory('Weighted or Feet-Elevated Push-Up', 'weighted_push_up', [['2026-01-05', 0, 10], ['2026-01-12', null, 10], ['2026-01-19', 12, 10]])
  assert.deepEqual(workingLoads(weighted).map((load) => load.kg), [0, 12])
  // The screen's tiles and chart read that series, not their own.
  const panel = readFileSync(new URL('../src/components/avatar/StrengthProgressPanel.tsx', import.meta.url), 'utf8')
  assert.match(panel, /workingLoads\(variant\)/)
  assert.doesNotMatch(panel, /\.points\b|topWeight/)
})

test('a new account\'s profile starts at its first evidence and a short span gives no weekly rate', async () => {
  const { trainingProfile, trainingProfileLines } = await import('../src/lib/trainingProfile.ts')
  // iPhone testANewAccountsProfileStartsAtItsFirstEvidence: eight workouts in an account two weeks old.
  const dates = [-13, -11, -9, -7, -5, -3, -1, 0].map((days) => new Date(Date.parse('2026-11-09T12:00:00Z') + days * 86_400_000).toISOString().slice(0, 10))
  const data: AppData = { ...EMPTY_DATA, profile: seedProfile('u'),
    workout_sessions: dates.map((date, index) => receipt(`new-${index}`, date, null, null, { program_day_id: `day-${index}` })),
    workout_logs: dates.map((_, index) => ({ id: `goblet-${index}`, user_id: 'u', session_id: `new-${index}`, exercise_id: null,
      exercise_name: 'Goblet Squat', set_no: 1, weight_kg: 12, reps: 10, rir: null, skipped: false, override_flag: false, created_at: '' })) }
  const profile = trainingProfile(data, [], '2026-11-09', undefined, new Date('2026-10-27T08:00').toISOString())
  assert.equal(profile.from, '2026-10-27')
  assert.equal(profile.days, 14)
  assert.match(trainingProfileLines(profile, 'en', (s) => s).join(' '), /Workouts per week 4\b/)
  // A weekly rate from less than a week of history would extrapolate, not describe.
  const oneDay = trainingProfile(data, [], '2026-11-09', '2026-11-09')
  assert.doesNotMatch(trainingProfileLines(oneDay, 'en', (s) => s).join(' '), /Workouts per week/)
})

test('the profile reads a recording by its Health name key, then its stored kind, and unidentified work by its planned day', async () => {
  const { trainingProfile } = await import('../src/lib/trainingProfile.ts')
  const watch = (id: string, date: string, activity: string, kind: 'strength' | 'endurance' | 'mobility', key?: string) => ({
    id, user_id: 'u', date, kind, activity, duration_min: 45, source: 'Apple Watch', healthkit_workout_id: `hk-${id}`,
    workout_name_key: key ?? null })
  const data: AppData = { ...EMPTY_DATA, profile: seedProfile('u'), imported_activities: [
    watch('boxing', '2026-11-02', 'Boxing', 'endurance', 'health.workout.boxing'),
    watch('dance', '2026-11-03', 'Dance', 'endurance', 'health.workout.dance'),
    // The name key wins over a kind stored by an older import.
    watch('cross', '2026-11-04', 'Cross Training', 'endurance', 'health.workout.cross_training'),
    // "Other" names no training.
    watch('other', '2026-11-05', 'Other', 'mobility'),
  ] }
  const recordings = trainingProfile(data, [], '2026-11-08')
  assert.deepEqual(recordings.counts, { Resistance: 1, Cardio: 2, Mobility: 0 })
  assert.equal(recordings.workouts, 3)

  // Work the catalogue cannot identify is the day it was planned as (TrainingProfile90.swift:128-137).
  const day = (id: string, day_type: ProgramDay['day_type']): ProgramDay => ({ id, user_id: 'u', program_id: 'p', weekday: 1, name: id,
    day_type, est_minutes: 30, warmup_note: '', sort_order: 0 })
  const planned: AppData = { ...EMPTY_DATA, profile: seedProfile('u'),
    program_days: [day('t25', 't25'), day('flow', 'mobility'), day('own', 'custom')],
    workout_sessions: [receipt('t25', '2026-11-06', null, null, { program_day_id: 't25' }),
      receipt('flow', '2026-11-07', null, null, { program_day_id: 'flow' }), receipt('own', '2026-11-08', null, null, { program_day_id: 'own' })],
    workout_logs: [
      { id: 'episode', user_id: 'u', session_id: 't25', exercise_id: null, exercise_name: 'Focus T25 · Core Speed', set_no: 1,
        weight_kg: null, reps: 1500, rir: null, skipped: false, override_flag: false, created_at: '' },
      { id: 'flow-set', user_id: 'u', session_id: 'flow', exercise_id: null, exercise_name: 'My morning flow', set_no: 1,
        weight_kg: null, reps: 1, rir: null, skipped: false, override_flag: false, created_at: '' },
      { id: 'own-set', user_id: 'u', session_id: 'own', exercise_id: null, exercise_name: 'My own thing', set_no: 1,
        weight_kg: null, reps: 1, rir: null, skipped: false, override_flag: false, created_at: '' },
    ] }
  const byDay = trainingProfile(planned, [], '2026-11-08')
  assert.deepEqual(byDay.counts, { Resistance: 0, Cardio: 1, Mobility: 1 })
  assert.equal(byDay.workouts, 2)
})

test('a set saved without a movement id takes it from a set of the same name', () => {
  // iPhone testAReceiptWithoutAMovementIDJoinsTheSameNamedExercise and testInsightsVolumeMatchesAvatarForTheSelectedDatesAndRecordedExternalMass
  const set = (id: string, session_id: string, exercise_name: string, movement_id: string | null, weight_kg: number | null, reps: number,
    user_id = 'u') => ({ id, user_id, session_id, exercise_id: null, exercise_name, movement_id, set_no: 1, weight_kg, reps, rir: null,
    skipped: false, override_flag: false, created_at: '' })
  const data: AppData = { ...EMPTY_DATA, profile: seedProfile('u'),
    workout_sessions: [receipt('early', '2026-07-28', null, null, { program_day_id: 'early' }),
      receipt('later', '2026-09-22', null, null, { program_day_id: 'later' })],
    workout_logs: [
      set('max-early', 'early', 'Strict Push-Up Max Test', null, null, 16), set('max-later', 'later', 'Strict Push-Up Max Test', 'push_up', 0, 20),
      // 14 kg in each hand, 8 a side: the set saved without its id moved what the one saved with it moved, 2 × 14 × 16.
      set('split-early', 'early', 'Bulgarian split  squats', null, 14, 8),
      set('split-later', 'later', 'Bulgarian Split Squats', 'bulgarian_split_squat', 14, 8),
      set('weighted-early', 'early', 'Weighted or Feet-Elevated Push-Up', 'weighted_push_up', 6, 12),
      set('weighted-later', 'later', 'Weighted or Feet-Elevated Push-Up', '', 6, 12),
      // A name saved with two ids lends neither, and another account's set lends nothing.
      set('garage', 'early', 'Garage Press', null, 20, 10), set('garage-a', 'later', 'Garage Press', 'dumbbell_bench_press', 20, 10),
      set('garage-b', 'later', 'Garage Press', 'barbell_bench_press', 20, 10),
      set('yard', 'early', 'Yard Row', null, 20, 10), set('yard-other', 'later', 'Yard Row', 'one_arm_dumbbell_row', 20, 10, 'someone-else'),
    ] }
  const variants = buildExerciseFamilies(data).flatMap((family) => family.variants)
  const variant = (key: string) => variants.find((row) => row.key === key)
  assert.deepEqual(variant('movement:push_up')?.sessions.map((row) => row.sessionId), ['early', 'later'])
  assert.equal(variant('name:strict push-up max test'), undefined)
  assert.deepEqual(variant('movement:bulgarian_split_squat')?.sessions.map((row) => [row.sessionId, row.work.liftedKg]),
    [['early', 448], ['later', 448]])
  assert.equal(variant('name:weighted or feet-elevated push-up')?.work.liftedKg, 2 * 6 * 12)
  assert.equal(variant('name:garage press')?.work.liftedKg, 200)
  assert.equal(variant('name:yard row')?.work.liftedKg, 200)
})
