import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import { CARDIO_MODALITIES, MOVEMENTS } from '../src/data/movements.ts'
import {
  derivePaceSecondsPerKilometre,
  descriptorForExercise,
  descriptorForWorkoutLog,
  isValidExerciseFacts,
  normalizeExerciseFacts,
  workoutLogFactSummary,
  type ExerciseLoggingKind,
} from '../src/lib/exerciseLogging.ts'
import { compareExerciseProgress, progressForWorkoutLog } from '../src/lib/progression.ts'
import { buildSessionRecords, hasLoggedFact, type SetEntry } from '../src/lib/workoutSession.ts'
import { EMPTY_DATA, type AppData, type WorkoutLog, type WorkoutSession } from '../src/lib/types.ts'
import { workoutReceiptSummary } from '../src/lib/strengthProgress.ts'
import { workoutInsights } from '../src/lib/workoutInsights.ts'
import { seedProfile } from '../src/data/seed.ts'
import { EQUIPMENT_CATALOG, generateTrainingPlan, type TrainingInductionInput } from '../src/lib/trainingInduction.ts'
import { performedWorkoutTypes } from '../src/lib/performedWorkoutAttribution.ts'
import { observationMode } from '../src/lib/trainingModes.ts'
import { performedWorkoutObservations } from '../src/lib/strengthProgress.ts'

function log(facts: Partial<WorkoutLog>): WorkoutLog {
  return {
    id: 'log', user_id: 'user', session_id: 'session', exercise_id: null,
    exercise_name: 'Test', set_no: 1, weight_kg: null, reps: null, rir: 2,
    movement_id: null, duration_seconds: null, distance_meters: null, contacts: null,
    rounds: null, work_seconds: null, recovery_seconds: null,
    skipped: false, override_flag: false, created_at: '2026-08-23T08:00:00Z',
    ...facts,
  }
}

test('the supported kinds classify all 550 selectable catalogue rows', () => {
  const counts = new Map<ExerciseLoggingKind, number>()
  for (const movement of MOVEMENTS) {
    const kind = descriptorForExercise({ name: movement.name, movement_id: movement.id }).kind
    counts.set(kind, (counts.get(kind) ?? 0) + 1)
  }
  for (const modality of CARDIO_MODALITIES) {
    const kind = descriptorForExercise({ name: modality.name, movement_id: modality.id }).kind
    counts.set(kind, (counts.get(kind) ?? 0) + 1)
  }
  assert.deepEqual(Object.fromEntries(counts), {
    strength: 242, bodyweight: 133, isometric: 17, carry: 24,
    mobility: 91, interval: 28, cardio: 15,
  })
  assert.equal([...counts.values()].reduce((sum, count) => sum + count, 0), 550)
})

test('one descriptor drives the facts shown by manual, guided and tracked logging', () => {
  assert.deepEqual(descriptorForExercise({ name: 'Pull-Up' }).fields, ['reps', 'signedLoad', 'rir'])
  assert.deepEqual(descriptorForExercise({ name: 'Box Jump' }).fields, ['contacts'])
  assert.deepEqual(descriptorForExercise({ name: 'Plank' }).fields, ['duration', 'signedLoad'])
  assert.deepEqual(descriptorForExercise({ name: "Farmer's Carry" }).fields, ['duration', 'distance', 'signedLoad'])
  assert.deepEqual(descriptorForExercise({ name: 'Stationary Bike' }).fields, ['duration', 'distance'])
  assert.equal(descriptorForExercise({ name: 'Treadmill Walk' }).kind, 'cardio')
  assert.equal(descriptorForExercise({ name: 'Assault Bike Sprint' }).movementId, 'air_bike')
  assert.deepEqual(descriptorForExercise({ name: 'Couch Stretch' }).fields, ['duration', 'completion'])
  assert.deepEqual(descriptorForExercise({ name: 'Burpee' }).fields, ['rounds', 'work', 'recovery'])
  assert.equal(descriptorForExercise({ name: 'Sun Salutation A' }).supported, true)
})

test('supplementary load and RIR cannot make an otherwise blank set complete', () => {
  const strength = descriptorForExercise({ name: 'Romanian Deadlift' })
  const bodyweight = descriptorForExercise({ name: 'Pull-Up' })
  const carry = descriptorForExercise({ name: "Farmer's Carry" })
  const interval = descriptorForExercise({ name: 'Burpee' })
  const contacts = descriptorForExercise({ name: 'Box Jump' })

  assert.equal(hasLoggedFact({ weight: 80, reps: null, rir: 2 }, strength), false)
  assert.equal(hasLoggedFact({ weight: 80, reps: 8, rir: null }, strength), true)
  assert.equal(hasLoggedFact({ weight: 0, reps: null, rir: null }, bodyweight), false)
  assert.equal(hasLoggedFact({ weight: 0, reps: 8, rir: null }, bodyweight), true)
  assert.equal(hasLoggedFact({ weight: 24, reps: null, rir: null }, carry), false)
  assert.equal(hasLoggedFact({ weight: 24, reps: null, rir: null, distanceMeters: 20 }, carry), true)
  assert.equal(hasLoggedFact({ weight: null, reps: null, rir: null, recoverySeconds: 30 }, interval), false)
  assert.equal(hasLoggedFact({ weight: null, reps: null, rir: null, rounds: 8, workSeconds: 30 }, interval), false)
  assert.equal(hasLoggedFact({ weight: null, reps: null, rir: null, rounds: 8, workSeconds: 30, recoverySeconds: 20 }, interval), true)
  assert.equal(hasLoggedFact({ weight: null, reps: null, rir: null }, contacts), false)
  assert.equal(hasLoggedFact({ weight: null, reps: null, rir: null, contacts: 12 }, contacts), true)
})

test('the shared save boundary requires a complete fact set for each kind', () => {
  const cardio = descriptorForExercise({ name: 'Stationary Bike' })
  const carry = descriptorForExercise({ name: "Farmer's Carry" })
  const interval = descriptorForExercise({ name: 'Burpee' })
  const flow = descriptorForExercise({ name: 'Sun Salutation A' })

  assert.equal(isValidExerciseFacts({ weight: null, reps: null, rir: null, durationSeconds: 600 }, cardio), true)
  assert.equal(isValidExerciseFacts({ weight: null, reps: null, rir: null, distanceMeters: 3_000 }, cardio), false)
  assert.equal(isValidExerciseFacts({ weight: null, reps: null, rir: null, durationSeconds: 600, distanceMeters: 3_000 }, cardio), true)
  assert.equal(isValidExerciseFacts({ weight: 24, reps: null, rir: null, distanceMeters: 20 }, carry), true)
  assert.equal(isValidExerciseFacts({ weight: 24, reps: null, rir: null, durationSeconds: 30 }, carry), true)
  assert.equal(isValidExerciseFacts({ weight: 24, reps: null, rir: null, durationSeconds: 30, distanceMeters: 20 }, carry), false)
  assert.equal(isValidExerciseFacts({ weight: null, reps: null, rir: null, rounds: 8, workSeconds: 30 }, interval), false)
  assert.equal(isValidExerciseFacts({ weight: null, reps: null, rir: null, rounds: 8, workSeconds: 30, recoverySeconds: 20 }, interval), true)
  assert.equal(isValidExerciseFacts({ weight: null, reps: null, rir: null }, flow), true)

  assert.throws(() => buildSessionRecords({
    sessionId: 'invalid', userId: 'user', date: '2026-08-23', programDayId: 'day',
    isLite: false, isDeload: false, isEventRecovery: false, qualityScore: 0,
    startedAt: '2026-08-23T08:00:00Z', completedAt: '2026-08-23T08:10:00Z',
    exercises: [{
      exerciseId: null, movementId: 'cycle_stationary', name: 'Stationary Bike',
      plannedSets: 1, skipped: false, override: false,
      sets: [{ weight: null, reps: null, rir: null, distanceMeters: 3_000 }],
    }],
  }), /Incomplete cardio facts/)
})

test('normalization makes bodyweight explicit and skipped facts empty', () => {
  const bodyweight = descriptorForExercise({ name: 'Pull-Up' })
  assert.equal(normalizeExerciseFacts({ weight: null, reps: 8, rir: null }, bodyweight, false).weight, 0)
  assert.deepEqual(
    normalizeExerciseFacts({
      weight: -20, reps: 8, rir: 2, durationSeconds: 30, distanceMeters: 20,
      contacts: 4, rounds: 3, workSeconds: 30, recoverySeconds: 20,
    }, bodyweight, true),
    {
      weight: null, reps: null, rir: null, durationSeconds: null, distanceMeters: null,
      contacts: null, rounds: null, workSeconds: null, recoverySeconds: null,
    },
  )
})

const workout: WorkoutSession = { id: 'session', user_id: 'user', date: '2026-12-09', program_day_id: 'day', is_lite: false,
  is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null,
  completed_at: '2026-12-09T09:00:00.000Z', notes: '' }
let setNumber = 0
function set(exercise_name: string, weight_kg: number | null, reps: number | null, facts: Partial<WorkoutLog> = {}): WorkoutLog {
  return log({ id: `set-${++setNumber}`, exercise_name, weight_kg, reps, ...facts })
}
const receipt = (logs: WorkoutLog[]) => workoutReceiptSummary(workout, logs)
const insights = (logs: WorkoutLog[]) => workoutInsights({ ownerID: 'user', from: workout.date, to: workout.date,
  sessions: [workout], logs, importedActivities: [] })

test('Flying Lunge counts both legs and one optional dumbbell', () => {
  const sets = [
    set('Flying Lunge', 0, 10, { movement_id: 'flying_lunge' }),
    set('Flying Lunge', 5, 8, { movement_id: 'flying_lunge', set_no: 2 }),
  ]
  assert.equal(receipt(sets.slice(0, 1)).volumeKg, 0)
  assert.equal(receipt(sets).volumeKg, 80)
  assert.equal(insights(sets).reps, 36)
  assert.equal(insights(sets).volumeKg, 80)
})

test('loaded volume counts added bodyweight load but never assistance', () => {
  const summary = receipt([
    set('Bench Press', 50, 10),
    set('Pull-Up', -20, 8, { movement_id: 'pull_up' }),
    set('Weighted Push-Up', 7, 10, { movement_id: 'weighted_push_up' }),
  ])
  assert.equal(summary.volumeKg, 570)
  assert.equal(summary.sets, 3)
})

test('the receipt counts the performed sets and movements that Insights counts', () => {
  // Three push-up sets, the reps of one cleared afterwards: two sets were performed.
  const pushUps = [1, 2, 3].map((number) => set('Push-Up', null, number === 2 ? null : 10, { set_no: number, movement_id: 'push_up' }))
  assert.equal(insights(pushUps).sets, 2)
  assert.equal(receipt(pushUps).sets, insights(pushUps).sets, 'The receipt and Insights count the same sets.')
  // Five movements, every set of one of them marked not completed: four were performed.
  const five = ['Push-Up', 'Squat', 'Lunge', 'Plank', 'Row'].flatMap((name) => [1, 2].map((number) =>
    set(name, null, name === 'Row' ? null : 10, { set_no: number, skipped: name === 'Row' })))
  assert.equal(receipt(five).movements, 4, 'A movement nobody did is not a movement of the workout.')
})

test('receipt volume is weight times reps, a skipped set adds nothing and conditioning is no working set', () => {
  const squatAndBench = receipt([set('Back squat', 100, 5), set('Back squat', 100, 5, { set_no: 2 }), set('Bench press', 60, 8)])
  assert.deepEqual([squatAndBench.volumeKg, squatAndBench.sets, squatAndBench.movements], [1_480, 3, 2])
  const skipped = receipt([set('Back squat', 100, 5), set('Back squat', 100, 5, { set_no: 2, skipped: true })])
  assert.deepEqual([skipped.volumeKg, skipped.sets, skipped.movements], [500, 1, 1], 'A skipped set is still a movement performed.')
  const conditioning = receipt([set('Back squat', 100, 5), set('Focus T25 Alpha Cardio', null, null)])
  assert.deepEqual([conditioning.volumeKg, conditioning.sets, conditioning.movements], [500, 1, 2], 'Conditioning was performed but is no working set.')
  const missing = receipt([set('Pull-up', null, 8), set('Plank', 0, null)])
  assert.equal(missing.volumeKg, 0)
  assert.equal(missing.sets, 1, 'The pull-ups were performed; a plank with no time recorded was not.')
})

test('the receipt, Insights and the report share one volume rule', () => {
  const logs = [set('Band Abduction', 13, 20), set('B-Stance or Single-Leg Hip Thrust', 36, 10),
    set('Dumbbell Romanian Deadlift', null, 12, { movement_id: 'dumbbell_romanian_deadlift' }),
    set('Weighted or Feet-Elevated Push-Up', 0, 15, { movement_id: 'weighted_push_up' })]
  const summary = receipt(logs)
  assert.equal(summary.volumeKg, 720, 'Band resistance is not lifted mass and 0 kg adds nothing; the thrust is 10 a side.')
  assert.equal(summary.partialVolume, true, 'A blank load on a weighted lift makes the total a lower bound.')
  assert.equal(summary.volumeUnknown, false)
  assert.equal(insights(logs).volumeKg, 720)
  assert.equal(insights(logs).partialVolume, true)
  assert.equal(receipt([set('B-Stance or Single-Leg Hip Thrust', null, 10)]).volumeUnknown, true, 'Only a blank load: the volume is unknown, not 0 kg.')
  for (const screen of ['../src/components/workout/WorkoutStatsSheet.tsx', '../src/components/workout/CompletedWorkoutHistoryCards.tsx']) {
    const source = readFileSync(new URL(screen, import.meta.url), 'utf8')
    assert.match(source, /workoutReceiptSummary\(/, `${screen} reads the shared receipt totals.`)
    assert.match(source, /volumeUnknown \? '\\u2014'/, `${screen} prints a dash for a volume it does not know.`)
  }
})

test('the receipt and Insights count every dumbbell and every side', () => {
  // iPhone testTheReceiptAndInsightsCountEveryDumbbellAndEverySide
  const squat = set('Barbell Back Squat', 100, 5, { movement_id: 'barbell_back_squat' })
  const logs = [set('Flat Dumbbell Press', 20, 10, { movement_id: 'dumbbell_bench_press' }),
    set('Bulgarian Split Squat', 15, 10, { movement_id: 'bulgarian_split_squat' }), squat]
  // 2 × 20 kg × 10 + 2 × 15 kg × 10 a side + 100 kg × 5
  const summary = receipt(logs)
  assert.equal(summary.volumeKg, 1_500)
  assert.equal(summary.sets, 3)
  assert.equal(summary.volumeBeyondTyped, true)
  assert.equal(insights(logs).volumeKg, 1_500)
  assert.equal(insights(logs).reps, 35)
  assert.equal(insights(logs).countsBeyondTyped, true)
  // A barbell lift moved what was typed, so nothing needs saying.
  assert.equal(receipt([squat]).volumeKg, 500)
  assert.equal(receipt([squat]).volumeBeyondTyped, false)
  assert.equal(insights([squat]).countsBeyondTyped, false)
  // Where a total sits beside typed sets, one line says why it is more than their product.
  for (const [screen, flag] of [['../src/components/workout/WorkoutStatsSheet.tsx', 'summary.volumeBeyondTyped'],
    ['../src/components/workout/CompletedWorkoutHistoryCards.tsx', 'summary.volumeBeyondTyped'],
    ['../src/components/workout/WorkoutInsightsCard.tsx', 'summary.countsBeyondTyped']]) {
    const source = readFileSync(new URL(screen, import.meta.url), 'utf8')
    assert.ok(source.includes(`${flag} && `) && source.includes("t('Each dumbbell and each side counts.')"), `${screen} says each dumbbell and side counts`)
  }
})

test('push-ups count as bodyweight work beside the loaded volume', () => {
  // iPhone testPushUpsCountAsBodyweightWorkBesideTheLoadedVolume (914c57a2)
  const guide = JSON.parse(readFileSync(new URL('../shared/push-up-load-guide.json', import.meta.url), 'utf8'))
  const curl = set('Hammer Curl', 5, 12, { movement_id: 'hammer_curl' })
  const logs = [
    curl,
    set('Close-Grip Push-Up', -15, 12, { movement_id: 'close_grip_push_up' }),
    set('Push-Up', 0, 10, { movement_id: 'push_up' }),
    set('Push-Up', 10, 5, { set_no: 2, movement_id: 'weighted_push_up' }),
    set('Push-Up', 0, 9, { set_no: 3, skipped: true, movement_id: 'push_up' }),
  ]
  const plain = workoutReceiptSummary(workout, logs)
  const summary = workoutReceiptSummary(workout, logs, [], 80)
  // Assistance comes off the hands; added weight stays in the loaded volume and is not repeated.
  const expected = (80 * guide.narrowGripBodyweightFraction - 15) * 12 + 80 * guide.bodyweightFraction * 15
  assert.ok(Math.abs(summary.bodyweightWorkKg! - expected) < 0.0001, String(summary.bodyweightWorkKg))
  assert.equal(summary.bodyweightReps, 27)
  assert.equal(summary.volumeKg, plain.volumeKg, 'The loaded volume does not move.')
  assert.equal(plain.bodyweightWorkKg, null, 'No body weight, no estimate.')
  assert.equal(workoutReceiptSummary(workout, [curl], [], 80).bodyweightWorkKg, null, 'No push-ups, no figure.')
  // More assistance than the hands carry is no work, never negative work.
  assert.equal(workoutReceiptSummary(workout, [set('Push-Up', -90, 8, { movement_id: 'push_up' })], [], 80).bodyweightWorkKg, 0)

  const insight = workoutInsights({ ownerID: 'user', from: workout.date, to: workout.date, sessions: [workout], logs,
    importedActivities: [], bodyKg: (day) => day === workout.date ? 80 : null })
  assert.ok(Math.abs(insight.bodyweightWorkKg! - expected) < 0.0001)
  assert.equal(insight.volumeKg, plain.volumeKg)
  assert.equal(insights(logs).bodyweightWorkKg, null)

  // The receipt and Insights show it beside the volume, never in it.
  const sheet = readFileSync(new URL('../src/components/workout/WorkoutStatsSheet.tsx', import.meta.url), 'utf8')
  assert.match(sheet, /summary\.bodyweightWorkKg != null/)
  assert.ok(sheet.includes("t('%d push-up reps, estimated from body weight. Not counted in loaded volume.')"))
  const card = readFileSync(new URL('../src/components/workout/WorkoutInsightsCard.tsx', import.meta.url), 'utf8')
  assert.match(card, /summary\.bodyweightWorkKg == null \? \[\] : \[\{ label: t\('Bodyweight work'\)/)
})

test('bodyweight work reads the day\'s weighed body and never a default nobody typed', async () => {
  // iPhone WorkoutReceipt.bodyKG and Bodyweight.current
  const { bodyweightOnDay } = await import('../src/lib/strengthProgress.ts')
  const profile = { ...seedProfile('user'), weight_kg: 82 }
  const day = (date: string, weight_kg: number, extra = {}) => ({ id: 'day-' + date, user_id: 'user', date, weight_kg, estimated_tdee: null, ...extra })
  const data = { ...EMPTY_DATA, profile, daily_logs: [day('2026-11-12', 80), day('2026-11-20', 78), day('2026-11-01', 90)] }
  assert.equal(bodyweightOnDay(data, 'user', '2026-11-15'), 80, 'the newest weigh-in on or before the day')
  assert.equal(bodyweightOnDay(data, 'user', '2026-11-25'), 78)
  // Rows before 2026-11-10 cannot be ordered against a weight typed in Settings, so the profile speaks.
  assert.equal(bodyweightOnDay(data, 'user', '2026-11-05'), 82)
  assert.equal(bodyweightOnDay(data, 'someone-else', '2026-11-15'), null, 'another account\'s profile')
  // A new profile's 70 kg default is no weight anybody entered.
  const fresh = { ...EMPTY_DATA, profile: { ...profile, weight_kg: 70 } }
  assert.equal(bodyweightOnDay(fresh, 'user', '2026-11-15'), null)
  assert.equal(bodyweightOnDay({ ...fresh, health_metrics: [{ id: 'scale', user_id: 'user', date: '2026-11-11', weight_kg: 70 }] }, 'user', '2026-11-15'), 70)
})

test('a day has the weight that was typed, else the measured one, else the last one known', async () => {
  // iPhone MorningCheckLogic.weight(on:data:)
  const { dayWeight } = await import('../src/lib/strengthProgress.ts')
  const typed = (date: string, weight_kg: number) => ({ id: `day-${date}`, user_id: 'user', date, weight_kg })
  const measured = (date: string, weight_kg: number) => ({ id: `scale-${date}`, user_id: 'user', date, weight_kg, vo2max: null, resting_hr: null })
  const account = (logs: object[], health_metrics: AppData['health_metrics']) =>
    ({ ...EMPTY_DATA, profile: { ...seedProfile('user'), weight_kg: 80 }, daily_logs: logs, health_metrics }) as typeof EMPTY_DATA
  const today = '2026-12-14'
  assert.deepEqual(dayWeight(account([typed(today, 79)], [measured(today, 78.4)]), today), { kg: 79, source: 'typed' })
  assert.deepEqual(dayWeight(account([], [measured('2026-12-13', 78.4), measured(today, 78.4)]), today), { kg: 78.4, source: 'measured' }, 'the same weight on two mornings')
  assert.deepEqual(dayWeight(account([typed('2026-12-12', 79)], [measured('2026-12-10', 78.4)]), today), { kg: 79, source: 'last' })
  assert.deepEqual(dayWeight(account([], [measured(today, 12)]), today), { kg: 80, source: 'last' }, 'no weight a person can have')
  assert.deepEqual(dayWeight(account([], [measured('2026-11-09', 78.4)]), '2026-11-09'), { kg: 80, source: 'last' }, 'older builds repeated old readings')
  assert.equal(dayWeight(EMPTY_DATA, today), null)
})

test('one bodyweight: the newest weigh-in since 10 November and from 30 to 300 kg, else the profile\'s weight', async () => {
  // Web twins of the iPhone NutritionDayTests for Bodyweight.current, read through DashboardData.weighedProfile(on:).
  const { weighedProfile } = await import('../src/lib/strengthProgress.ts')
  const weighIn = (date: string, weight_kg: number, closed = false, user_id = 'user') =>
    ({ id: `day-${user_id}-${date}`, user_id, date, weight_kg, estimated_tdee: closed ? 2_600 : null })
  const health = (date: string, weight_kg: number) => ({ id: `scale-${date}`, user_id: 'user', date, weight_kg })
  const account = (logs: object[], readings: object[] = [], weight_kg = 80) =>
    ({ ...EMPTY_DATA, profile: { ...seedProfile('user'), weight_kg }, daily_logs: logs, health_metrics: readings }) as typeof EMPTY_DATA
  const bodyweight = (data: typeof EMPTY_DATA, day: string) => weighedProfile(data, day)?.weight_kg
  const today = '2026-12-01'

  // testTheLatestWeighInFeedsEveryTarget
  assert.equal(bodyweight(account([]), today), 80, 'with no weigh-in the profile\'s weight stands')
  const weighed = account([weighIn('2026-11-22', 79), weighIn(today, 76)])
  assert.equal(bodyweight(weighed, today), 76)
  assert.equal(weighed.profile!.weight_kg, 80, 'the stored profile is read, never rewritten')
  assert.equal(weighedProfile(EMPTY_DATA, today), null)

  // testThisMorningsEntryOutranksAnOlderHealthReading
  assert.equal(bodyweight(account([weighIn(today, 79.5)], [health('2026-11-24', 82)]), today), 79.5)
  const repeated = ['2026-11-24', '2026-11-25', '2026-11-26', '2026-11-27', '2026-11-28', '2026-11-29', '2026-11-30', today].map((day) => health(day, 82))
  assert.equal(bodyweight(account([weighIn(today, 79.5)], repeated), today), 79.5, 'a week-old reading repeated onto today is still a week old')
  assert.equal(bodyweight(account([weighIn(today, 79.5)], [health('2026-11-24', 82), health(today, 79.2)]), today), 79.5,
    'a scale reading and a typed entry on the same morning: the person\'s own entry is the one kept')

  // testTheProfilesWeightCopiedOntoAClosedDayIsNotAWeighIn
  const closedDay = [weighIn('2026-11-12', 78.5), weighIn('2026-11-13', 80, true), weighIn('2026-11-14', 78.4)]
  assert.equal(bodyweight(account(closedDay), '2026-11-13'), 78.5, 'the 80 kg written when the day was finalised repeats the profile')
  assert.equal(bodyweight(account(closedDay), '2026-11-14'), 78.4)
  assert.equal(bodyweight(account(closedDay.slice(0, 2)), '2026-11-14'), 80, 'the newest weight on record may be the person confirming it')

  // testAWeighInOutsideTheAccountOrInTheFutureIsIgnored
  assert.equal(bodyweight(account([weighIn(today, 60, false, 'someone-else'), weighIn('2026-12-03', 70), weighIn(today, 5)]), today), 80)

  // testUpdatingTheAppChangesNobodysTargets
  const older = account([weighIn('2026-10-20', 76), weighIn('2026-11-02', 80, true), weighIn('2026-11-09', 77)],
    Array.from({ length: 12 }, (_, index) => health(`2026-11-${String(index + 1).padStart(2, '0')}`, 95)))
  for (const day of ['2026-11-10', '2026-11-12', today]) assert.equal(bodyweight(older, day), 80, `the weight the person gave stands on ${day}`)

  // testATypedWeightIsNotReplacedByAnOlderHealthReading
  assert.equal(bodyweight(account([], [health('2023-05-01', 95)], 82), today), 82)
  assert.equal(bodyweight(account([weighIn('2026-11-20', 82)], [health('2023-05-01', 95), health('2026-11-15', 95)], 82), today), 82)

  // testAWeightSetInSettingsAfterTheLastWeighInStands
  assert.equal(bodyweight(account([weighIn('2026-10-20', 76)]), today), 80)
  const settingsChange = account([weighIn('2026-11-12', 76), weighIn('2026-11-15', 80)])
  assert.equal(bodyweight(settingsChange, '2026-11-14'), 76)
  assert.equal(bodyweight(settingsChange, today), 80)

  // testTheNextWeighInAfterUpdatingMovesTheTargets
  const next = account([weighIn('2026-10-20', 78), weighIn('2026-11-12', 76)])
  assert.equal(bodyweight(next, '2026-11-11'), 80, 'until then the profile\'s weight stands')
  assert.equal(bodyweight(next, '2026-11-12'), 76)
  assert.equal(bodyweight(account([weighIn('2026-11-10', 75)]), '2026-11-10'), 75, 'a weigh-in on the first dated day counts')

  // testAHealthReadingAfterTheLastTypedWeightIsUsed
  const reading = account([weighIn('2026-11-11', 82)], [health('2026-11-10', 83), health('2026-11-13', 84)], 82)
  assert.equal(bodyweight(reading, '2026-11-12'), 82, 'a reading sampled before the typed weight stays behind it')
  assert.equal(bodyweight(reading, '2026-11-13'), 84)
  assert.equal(bodyweight(reading, today), 84)
  reading.daily_logs.push(weighIn('2026-11-13', 83.5) as never)
  assert.equal(bodyweight(reading, today), 83.5, 'the person\'s own entry outranks a reading of the same day')

  // testAWeightTheTargetsCannotUseNeverBecomesTheBodyweight
  assert.equal(bodyweight(account([weighIn('2026-11-12', 78), weighIn('2026-11-14', 27)], [health('2026-11-15', 310)]), today), 78,
    'the last weight the targets accept stands')
  assert.equal(bodyweight(account([weighIn('2026-11-14', 27)]), today), 80, 'with nothing usable since, the profile\'s weight stands')
  for (const edge of [30, 300]) assert.equal(bodyweight(account([weighIn('2026-11-14', edge)]), today), edge)
})

test('only a movement that needs dumbbells asks for the weight of one dumbbell', () => {
  // iPhone testOnlyAMovementThatNeedsDumbbellsAsksForTheWeightOfOneDumbbell
  for (const name of ['Hammer Curl', 'Dumbbell Curl', 'Goblet Squat', 'Lateral Raise']) {
    assert.equal(descriptorForExercise({ name }).loadIsPerDumbbell, true, name)
  }
  assert.equal(descriptorForExercise({ name: 'Incline-Bench Overhead Press', movement_id: 'dumbbell_overhead_press' }).loadIsPerDumbbell, true,
    'a plan\'s own name for the exercise is recognised by its movement')
  for (const name of ['Barbell Bench Press', 'Pull-Up', 'Band Face Pull', 'Plank', 'Jefferson Curl', 'Suitcase Hold']) {
    assert.equal(descriptorForExercise({ name }).loadIsPerDumbbell, false, name)
  }
  const fields = readFileSync(new URL('../src/components/workout/ExerciseFactFields.tsx', import.meta.url), 'utf8')
  assert.match(fields, /descriptor\.loadIsPerDumbbell \? 'Kg \/ dumbbell'/)
  assert.equal(descriptorForExercise({ name: 'Dumbbell Curl' }).loadTip, 'pair')
  assert.equal(descriptorForExercise({ name: 'Flying Lunge', movement_id: 'flying_lunge' }).loadTip, 'single')
  for (const [name, tip] of [['One Dumbbell', 'single'], ['Two Dumbbells', 'pair']]) {
    assert.equal(descriptorForExercise({ name: 'Single-Leg Romanian Deadlift · ' + name, movement_id: 'single_leg_romanian_deadlift' }).loadTip, tip)
  }
})

test('pace is derived from two measured facts and never persisted', () => {
  assert.equal(derivePaceSecondsPerKilometre(5_000, 1_500), 300)
  assert.equal(derivePaceSecondsPerKilometre(0, 1_500), null)
  assert.equal(derivePaceSecondsPerKilometre(5_000, 0), null)

  const facts: SetEntry = {
    weight: null, reps: null, rir: null, durationSeconds: 1_500, distanceMeters: 5_000,
  }
  const records = buildSessionRecords({
    sessionId: 'session', userId: 'user', date: '2026-08-23', programDayId: 'day',
    isLite: false, isDeload: false, isEventRecovery: false, qualityScore: 1,
    startedAt: '2026-08-23T07:30:00Z', completedAt: '2026-08-23T08:00:00Z',
    exercises: [{
      exerciseId: null, movementId: 'cycle_stationary', name: 'Stationary Bike',
      plannedSets: 1, sets: [facts], skipped: false, override: false,
    }],
  }, () => 'log')
  assert.equal(records.logs[0].distance_meters, 5_000)
  assert.equal(records.logs[0].duration_seconds, 1_500)
  assert.equal('pace' in records.logs[0], false)
  assert.equal('logging_kind' in records.logs[0], false)
  assert.equal(workoutLogFactSummary(records.logs[0]).at(-1), '5:00 /km')
  assert.equal(workoutLogFactSummary(log({
    exercise_name: 'Stationary Bike', movement_id: 'cycle_stationary',
    duration_seconds: 1_799, distance_meters: 5_000,
  })).at(-1), '6:00 /km')
})

test('skipped rows retain correlation but clear every measured fact', () => {
  const records = buildSessionRecords({
    sessionId: 'session', userId: 'user', date: '2026-08-23', programDayId: 'day',
    isLite: false, isDeload: false, isEventRecovery: false, qualityScore: 0,
    startedAt: '2026-08-23T07:30:00Z', completedAt: '2026-08-23T08:00:00Z',
    exercises: [{
      exerciseId: null, movementId: 'farmers_carry', name: "Farmer's Carry",
      plannedSets: 1, skipped: true, override: false,
      sets: [{
        weight: 24, reps: 10, rir: 2, durationSeconds: 30, distanceMeters: 20,
        contacts: 10, rounds: 4, workSeconds: 30, recoverySeconds: 20,
      }],
    }],
  }, () => 'log')
  assert.deepEqual(records.logs[0], {
    id: 'log', user_id: 'user', session_id: 'session', exercise_id: null,
    exercise_name: "Farmer's Carry", set_no: 1, weight_kg: null, reps: null, rir: null, rir_defaulted: false,
    movement_id: 'farmers_carry', duration_seconds: null, distance_meters: null,
    contacts: null, rounds: null, work_seconds: null, recovery_seconds: null,
    skipped: true, override_flag: false, created_at: '2026-08-23T08:00:00.000Z',
  })
})

test('progress has an explicit rule for every supported kind', () => {
  assert.equal(compareExerciseProgress(log({ weight_kg: -20, reps: 5 }), log({ weight_kg: -15, reps: 5 }), descriptorForExercise({ name: 'Pull-Up' })), 'improved')
  assert.equal(compareExerciseProgress(log({ weight_kg: 10, duration_seconds: 30 }), log({ weight_kg: 10, duration_seconds: 35 }), descriptorForExercise({ name: 'Plank' })), 'improved')
  assert.equal(compareExerciseProgress(log({ weight_kg: 24, distance_meters: 20 }), log({ weight_kg: 28, distance_meters: 20 }), descriptorForExercise({ name: "Farmer's Carry" })), 'improved')
  assert.equal(compareExerciseProgress(log({ distance_meters: 5_000, duration_seconds: 1_500 }), log({ distance_meters: 5_000, duration_seconds: 1_440 }), descriptorForExercise({ name: 'Stationary Bike' })), 'improved')
  assert.equal(compareExerciseProgress(log({ rounds: 8, work_seconds: 30, recovery_seconds: 30 }), log({ rounds: 8, work_seconds: 35, recovery_seconds: 30 }), descriptorForExercise({ name: 'Burpee' })), 'improved')
  assert.equal(compareExerciseProgress(log({ duration_seconds: 30 }), log({ duration_seconds: 45 }), descriptorForExercise({ name: 'Couch Stretch' })), 'adherence')
  assert.equal(compareExerciseProgress(log({ contacts: 5 }), log({ contacts: 8 }), descriptorForExercise({ name: 'Box Jump' })), 'adherence')
})

test('progress remains conservative when effort or load facts are missing', () => {
  const strength = descriptorForExercise({ name: 'Romanian Deadlift' })
  assert.equal(compareExerciseProgress(
    log({ weight_kg: 80, reps: 8, rir: null }),
    log({ weight_kg: 80, reps: 9, rir: null }),
    strength,
  ), 'incomparable')
  assert.equal(compareExerciseProgress(
    log({ weight_kg: null, reps: 8, rir: 2 }),
    log({ weight_kg: 80, reps: 8, rir: 2 }),
    strength,
  ), 'incomparable')
})

test('an inferred zero does not compare as reported effort, but an explicit zero does', () => {
  const strength = descriptorForExercise({ name: 'Bench Press' })
  const prior = log({ weight_kg: 80, reps: 8, rir: 2 })
  const inferred = log({ weight_kg: 80, reps: 8, rir: 0, rir_defaulted: true })
  assert.equal(compareExerciseProgress(prior, inferred, strength), 'incomparable')
  assert.equal(compareExerciseProgress(inferred, prior, strength), 'incomparable')
  assert.equal(compareExerciseProgress(prior, { ...inferred, rir_defaulted: false }, strength), 'regressed')
})

test('manual RIR keeps exact whole counts beyond the shortcuts and clears ineligible values', () => {
  const strength = descriptorForExercise({ name: 'Bench Press' })
  const facts = (rir: number) => ({ weight: 40, reps: 8, rir })
  for (const rir of [0, 5, 6, 8, 10, 100, 2_147_483_647]) {
    assert.equal(normalizeExerciseFacts(facts(rir), strength, false).rir, rir)
  }
  for (const rir of [-1, 8.5, NaN, Infinity, 2_147_483_648]) {
    assert.equal(normalizeExerciseFacts(facts(rir), strength, false).rir, null)
  }
  assert.equal(normalizeExerciseFacts(facts(10), strength, true).rir, null)
  assert.equal(normalizeExerciseFacts(facts(10), descriptorForExercise({ name: 'Plank' }), false).rir, null)
})

test('guided and tracked session records default only blank RIR on eligible completed sets', () => {
  const strengthSet = { weight: 80, reps: 8, rir: null }
  const draft = {
    sessionId: 'session', userId: 'user', date: '2026-08-23', programDayId: 'day',
    isLite: false, isDeload: false, isEventRecovery: false, qualityScore: 1,
    startedAt: '2026-08-23T08:00:00Z', completedAt: '2026-08-23T09:00:00Z',
    exercises: [
      { name: 'Bench Press', skipped: false, sets: [null, 0, 3, 5, 8, 10].map(rir => ({ ...strengthSet, rir })) },
      { name: 'Pull-Up', skipped: false, sets: [{ weight: null, reps: 4, rir: null }] },
      { name: 'Bench Press', skipped: true, sets: [strengthSet] },
      { name: 'Stationary Bike', skipped: false, sets: [{ weight: null, reps: null, rir: null, distanceMeters: 5_000, durationSeconds: 1_500 }] },
      { name: 'Box Jump', skipped: false, sets: [{ weight: null, reps: null, rir: null, contacts: 8 }] },
      { name: 'Focus T25 · Stretch', repUnit: 'check', skipped: false, sets: [{ weight: null, reps: 1, rir: null }] },
      { name: 'Posture and Wrist Circuit', repUnit: 'rounds', skipped: false, sets: [{ weight: null, reps: 1, rir: null }] },
    ].map(exercise => ({ ...exercise, exerciseId: null, plannedSets: exercise.sets.length, override: false })),
  }
  const values = (defaultRirZero: boolean) => buildSessionRecords({ ...draft, defaultRirZero }, () => 'log').logs
    .map(({ rir, rir_defaulted }) => [rir, rir_defaulted])
  const excluded = Array.from({ length: 5 }, () => [null, false])
  const reported = [0, 3, 5, 8, 10].map(rir => [rir, false])
  assert.deepEqual(values(false), [[null, false], ...reported, [null, false], ...excluded])
  assert.deepEqual(values(true), [[0, true], ...reported, [0, true], ...excluded])
})

test('cardio progress compares distance and derived pace rather than raw duration', () => {
  const cardio = descriptorForExercise({ name: 'Stationary Bike' })
  assert.equal(compareExerciseProgress(
    log({ distance_meters: 5_000, duration_seconds: 1_800 }),
    log({ distance_meters: 10_000, duration_seconds: 3_000 }),
    cardio,
  ), 'improved')
})

test('the production history path reports cardio progress from the previous matching set', () => {
  const previous = log({
    id: 'old-log', session_id: 'old-session', exercise_name: 'Stationary Bike',
    movement_id: 'cycle_stationary', duration_seconds: 1_500, distance_meters: 5_000,
  })
  const current = log({
    id: 'new-log', session_id: 'new-session', exercise_name: 'Stationary Bike',
    movement_id: 'cycle_stationary', duration_seconds: 1_440, distance_meters: 5_000,
  })
  const sessions = [
    { id: 'old-session', user_id: 'user', date: '2026-08-20', program_day_id: null, is_lite: false, is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' },
    { id: 'new-session', user_id: 'user', date: '2026-08-23', program_day_id: null, is_lite: false, is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' },
  ]

  assert.equal(progressForWorkoutLog({ ...EMPTY_DATA, workout_sessions: sessions, workout_logs: [previous, current] }, current), 'improved')
})

test('production history lazily correlates legacy aliases with canonical movement ids', () => {
  const previous = log({
    id: 'old-alias', session_id: 'old-session', exercise_name: 'Pull Ups (different grip)',
    movement_id: null, weight_kg: 0, reps: 8, rir: 2,
  })
  const current = log({
    id: 'new-canonical', session_id: 'new-session', exercise_name: 'Pull-Up',
    movement_id: 'pull_up', weight_kg: 0, reps: 9, rir: 2,
  })
  const sessions = [
    { id: 'old-session', user_id: 'user', date: '2026-08-20', program_day_id: null, is_lite: false, is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' },
    { id: 'new-session', user_id: 'user', date: '2026-08-23', program_day_id: null, is_lite: false, is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' },
  ]
  assert.equal(progressForWorkoutLog({ ...EMPTY_DATA, workout_sessions: sessions, workout_logs: [previous, current] }, current), 'improved')
})

test('the database stores measured facts, not derived pace, kind or assistance', () => {
  const migration = readFileSync('supabase/migrations/021_exercise_logging_facts.sql', 'utf8')
  for (const column of [
    'movement_id', 'duration_seconds', 'distance_meters', 'contacts',
    'rounds', 'work_seconds', 'recovery_seconds',
  ]) assert.match(migration, new RegExp(`add column if not exists ${column}\\b`))
  assert.doesNotMatch(migration, /pace|logging_kind|assistance/i)
  assert.match(migration, /workout_logs_skipped_facts_empty/)
  assert.match(migration, /skipped\s*=\s*false[\s\S]*weight_kg is null[\s\S]*recovery_seconds is null/)
})

test('Pages refuses to publish the client before the measured-fact schema exists', () => {
  const workflow = readFileSync('.github/workflows/deploy.yml', 'utf8')
  const gate = workflow.indexOf('Verify exercise log schema')
  const build = workflow.indexOf('npm run build')
  assert.ok(gate >= 0 && build > gate)
  for (const column of [
    'movement_id', 'duration_seconds', 'distance_meters', 'contacts',
    'rounds', 'work_seconds', 'recovery_seconds',
  ]) assert.match(workflow, new RegExp(column))
})

test('every timed exercise of every generated plan saves on its time alone', () => {
  const gear = EQUIPMENT_CATALOG.map(({ id }) => id)
  const setups: Partial<TrainingInductionInput>[] = [
    { recent_operation: true },
    ...(['home', 'gym', 'outdoors'] as const).flatMap((venue) => ([2, 3, 4, 5, 6, 7] as const)
      .map((sessions_per_week) => ({ venue, sessions_per_week }))),
    ...(['rebuild', 'muscle', 'fat_loss', 'strength', 'endurance'] as const).map((goal) => ({ goal })),
    ...[gear, ...gear.map((id) => [id])].flatMap((equipment) => ([3, 7] as const)
      .map((sessions_per_week) => ({ equipment, sessions_per_week }))),
  ]
  const timed = new Set<string>()
  const unsaved = new Set<string>()
  for (const setup of setups) {
    const plan = generateTrainingPlan('user', {
      start_date: '2026-07-15', inactivity: 'one_to_three_months', venue: 'home', equipment: [], pain_areas: [],
      recent_operation: false, chronic_lower_back_pain: false, sessions_per_week: 7, plan_weeks: 12, goal: 'muscle', ...setup,
    })
    for (const { name, movement_id, rep_unit } of plan.exercises) {
      if ((rep_unit !== 'seconds' && rep_unit !== 'minutes') || timed.has(name)) continue
      timed.add(name)
      // A plan made before movement ids were saved carries only the name.
      for (const id of [movement_id, null]) {
        const measured = { weight: null, reps: null, rir: null, durationSeconds: 40 }
        if (!isValidExerciseFacts(measured, descriptorForExercise({ name, movement_id: id, rep_unit }))) unsaved.add(name)
      }
    }
  }
  for (const name of ['March in Place', 'Weighted Vest March', 'Loaded Backpack Carry', 'Walking', 'Easy Walk']) assert.ok(timed.has(name), name)
  assert.deepEqual([...unsaved], [], 'holds, carries, walks and mobility: none of them asks for reps')
})

test('a timed name the catalogue does not know logs its time, a known rep movement still asks for reps', () => {
  for (const rep_unit of ['seconds', 'minutes']) {
    assert.deepEqual(descriptorForExercise({ name: 'March in Place Unlisted', rep_unit }).fields, ['duration', 'signedLoad'])
  }
  for (const rep_unit of ['reps', 'max', 'check', undefined]) {
    assert.deepEqual(descriptorForExercise({ name: 'March in Place Unlisted', rep_unit }).fields, ['reps', 'signedLoad', 'rir'])
  }
  assert.deepEqual(descriptorForExercise({ name: 'Push-Up', rep_unit: 'seconds' }).fields, ['reps', 'signedLoad', 'rir'])
  assert.deepEqual(descriptorForExercise({ name: 'Focus T25 · Cardio', rep_unit: 'minutes' }).fields, ['reps', 'signedLoad', 'rir'])
})

test('a timed set the catalogue does not know is saved, shown and compared by its time', () => {
  const draft = {
    sessionId: 'march', userId: 'user', date: '2026-08-23', programDayId: 'day',
    isLite: false, isDeload: false, isEventRecovery: false, qualityScore: 1,
    startedAt: '2026-08-23T08:00:00Z', completedAt: '2026-08-23T08:10:00Z',
    exercises: [{
      exerciseId: 'march', movementId: null, name: 'March in Place Unlisted', repUnit: 'seconds' as const,
      plannedSets: 1, skipped: false, override: false,
      sets: [{ weight: 10, reps: null, rir: null, durationSeconds: 40 }],
    }],
  }
  const [saved] = buildSessionRecords(draft).logs
  assert.deepEqual([saved.duration_seconds, saved.weight_kg, saved.reps], [40, 10, null])
  assert.deepEqual(workoutLogFactSummary(saved), ['10 kg', '40 s'])
  // A draft kept from before the update may hold a count: it saves as that count.
  const [counted] = buildSessionRecords({
    ...draft, exercises: [{ ...draft.exercises[0], sets: [{ weight: null, reps: 38, rir: null }] }],
  }).logs
  assert.deepEqual([counted.reps, counted.duration_seconds], [38, null])
  // A count saved before the time was asked for stays a count.
  assert.deepEqual(workoutLogFactSummary({ ...saved, weight_kg: null, duration_seconds: null, reps: 38 }), ['38 reps'])
  assert.deepEqual(descriptorForWorkoutLog({ ...saved, reps: 38, duration_seconds: null }, 'seconds').fields, ['reps', 'signedLoad', 'rir'])
  // The plan's unit keeps the time field while the time is being retyped.
  assert.deepEqual(descriptorForWorkoutLog({ ...saved, duration_seconds: null }, 'seconds').fields, ['duration', 'signedLoad'])
})

test('a walk without a distance is saved and shown and earns no cardio credit', () => {
  const walk = log({ exercise_name: 'Walking', movement_id: 'walk', duration_seconds: 900, rir: null })
  const descriptor = descriptorForExercise({ name: 'Walking', movement_id: walk.movement_id })
  assert.equal(descriptor.kind, 'cardio')
  assert.deepEqual(workoutLogFactSummary(walk), ['15 min'])
  const credit = (row: WorkoutLog) => performedWorkoutTypes(row)
  assert.deepEqual([credit(walk), credit({ ...walk, distance_meters: 1_200 })], [[], ['cardio']])
  const observed = (row: WorkoutLog) => [...performedWorkoutObservations({
    ...EMPTY_DATA,
    profile: { user_id: 'user' },
    workout_sessions: [{
      id: 'session', user_id: 'user', date: '2026-08-23', program_day_id: null, is_lite: false, is_deload: false,
      is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '',
    }],
    workout_logs: [row],
  })].map((row) => observationMode(row)?.mode)
  assert.deepEqual([observed(walk), observed({ ...walk, distance_meters: 1_200 })], [[], ['Cardio']])
})
