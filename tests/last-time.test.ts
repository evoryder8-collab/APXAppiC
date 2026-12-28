import assert from 'node:assert/strict'
import { test } from 'node:test'
import { descriptorForExercise, shortFacts } from '../src/lib/exerciseLogging.ts'
import {
  carryingWeight, finishedSets, isOpenSet, lastTimeSets, nextOpenSet, restoredSets, startingSets, steppedDistance, steppedWeight,
  weightOfSet, type TrackedSet,
} from '../src/lib/lastTime.ts'
import { setsOfLastTime } from '../src/lib/manualWorkout.ts'
import type { PlannedExercise } from '../src/lib/plan.ts'
import type { WorkoutLog, WorkoutSession } from '../src/lib/types.ts'

// The cases of LastTimeTests.swift: the phone and the website must start a set with the same numbers.
const owner = 'owner'
let ids = 0
const id = () => `id-${ids += 1}`

function exercise(
  name = 'Goblet Squat', movement_id: string | null = 'goblet_squat',
  { sets = 3, low = 8, high = 12, unit = 'reps' }: { sets?: number; low?: number; high?: number; unit?: string } = {},
): PlannedExercise {
  return {
    id: id(), user_id: owner, program_day_id: 'day', name, movement_id, sets, planned_sets: sets, rep_min: low, rep_max: high,
    rep_unit: unit, per_side: false, rest_sec: 60, tempo_up_s: 1, tempo_down_s: 2, tempo_pause_s: 0, tempo_note: '', notes: '',
    increment_kg: 0, is_lite: false, optional: false, sort_order: 0, swapped: false,
  } as PlannedExercise
}

function workout(date: string, { user_id = owner, completed = true } = {}): WorkoutSession {
  return {
    id: id(), user_id, date, program_day_id: id(), is_lite: false, is_deload: false, is_event_recovery: false, completed,
    quality_score: 1, started_at: null, completed_at: `${date}T18:00:00Z`, notes: '',
  } as WorkoutSession
}

function log(
  session: WorkoutSession, of: PlannedExercise, set_no: number,
  { kg = null, reps = null, seconds = null, metres = null, own = true, skipped = false }:
  { kg?: number | null; reps?: number | null; seconds?: number | null; metres?: number | null; own?: boolean; skipped?: boolean } = {},
): WorkoutLog {
  return {
    id: id(), user_id: session.user_id, session_id: session.id, exercise_id: own ? of.id : id(), exercise_name: of.name, set_no,
    weight_kg: kg, reps, rir: 2, movement_id: of.movement_id, duration_seconds: seconds, distance_meters: metres,
    contacts: null, rounds: null, work_seconds: null, recovery_seconds: null, skipped, override_flag: false,
    created_at: `${session.date}T18:0${set_no}:00Z`,
  } as WorkoutLog
}

const last = (of: PlannedExercise, workout_sessions: WorkoutSession[], workout_logs: WorkoutLog[], through = '2026-12-28') =>
  lastTimeSets({ workout_sessions, workout_logs }, of, owner, through)

test('each set starts with the same set of the newest finished workout', () => {
  const squat = exercise()
  const old = workout('2026-12-14'), latest = workout('2026-12-21'), running = workout('2026-12-27', { completed: false })
  const logs = [
    log(old, squat, 1, { kg: 30, reps: 12 }), log(old, squat, 3, { kg: 30, reps: 9 }),
    log(latest, squat, 1, { kg: 40, reps: 10 }), log(latest, squat, 2, { kg: 42.5, reps: 8 }),
    log(running, squat, 1, { kg: 99, reps: 1 }),
  ]
  const sets = startingSets(squat, last(squat, [latest, running, old], logs))
  assert.deepEqual(sets.map(set => set.weight), [40, 42.5, 42.5], 'a set last time did not have takes the weight before it')
  assert.deepEqual(sets.map(set => set.reps), [10, 8, 10], 'and the plan\'s number, the middle of 8 to 12')
  assert.deepEqual(sets.map(set => set.rir), [null, null, null], 'how hard it was is never filled in')
  assert.ok(sets.every(set => !set.skipped && !set.mark))
})

test('a skipped set and a longer workout leave nothing behind', () => {
  const squat = exercise(undefined, undefined, { sets: 2 })
  const before = workout('2026-12-14'), newest = workout('2026-12-21'), skippedOnly = workout('2026-12-26')
  const logs = [
    log(before, squat, 1, { kg: 30, reps: 12 }),
    log(newest, squat, 1, { skipped: true }), log(newest, squat, 2, { kg: 40, reps: 9 }), log(newest, squat, 4, { kg: 60, reps: 3 }),
  ]
  const sets = startingSets(squat, last(squat, [before, newest], logs))
  assert.deepEqual(sets.map(set => set.weight), [40, 40])
  assert.deepEqual(sets.map(set => set.reps), [10, 9])
  const earlier = last(squat, [before, newest, skippedOnly], [...logs, log(skippedOnly, squat, 1, { skipped: true })])
  assert.equal(earlier.get(2)?.weight_kg, 40, 'a workout in which the movement was only skipped is no last time')
})

test('another account and another variant are never last time', () => {
  const paired = exercise('Single-Leg Romanian Deadlift · Two Dumbbells', 'single_leg_romanian_deadlift')
  const single = exercise('Single-Leg Romanian Deadlift · One Dumbbell', 'single_leg_romanian_deadlift')
  const stranger = workout('2026-12-27', { user_id: 'other' }), mine = workout('2026-12-20')
  const logs = [log(stranger, paired, 1, { kg: 80, reps: 5 }), log(mine, single, 1, { kg: 24, reps: 8, own: false })]
  assert.equal(last(paired, [stranger, mine], logs).size, 0)
  assert.equal(last(single, [stranger, mine], logs).get(1)?.weight_kg, 24)
  const pack = exercise('Bulgarian Split Squat (backpack)', 'bulgarian_split_squat')
  const bells = exercise('Bulgarian Split Squat', 'bulgarian_split_squat')
  assert.equal(last(bells, [mine], [log(mine, pack, 1, { kg: 20, reps: 8, own: false })]).size, 0,
    '20 kg in a backpack must not become 20 kg in each hand')
  const cable = exercise('Cable goblet squat'), bell = exercise('Kettlebell goblet squat')
  assert.equal(last(cable, [mine], [log(mine, bell, 1, { kg: 24, reps: 8, own: false })]).size, 0,
    'the same movement id with other equipment is another exercise')
})

test('a lift without its weight is not last time but a bodyweight set is', () => {
  const squat = exercise(), push = exercise('Push-ups', 'push_up')
  const full = workout('2026-12-14'), short = workout('2026-12-21')
  const lift = last(squat, [full, short], [log(full, squat, 1, { kg: 30, reps: 12 }), log(short, squat, 1, { reps: 9 })])
  assert.deepEqual([lift.get(1)?.weight_kg, lift.get(1)?.reps], [30, 12])
  assert.equal(last(squat, [short], [log(short, squat, 1, { reps: 9 })]).get(1)?.reps, 9, 'nothing better is known')
  assert.equal(last(push, [full, short], [log(full, push, 1, { kg: 5, reps: 8 }), log(short, push, 1, { reps: 20 })]).get(1)?.reps, 20)
})

test('the exercise\'s own history comes before the movement\'s', () => {
  const heavy = exercise(undefined, undefined, { sets: 1, low: 5, high: 5 }), light = exercise(undefined, undefined, { sets: 1, low: 15, high: 15 })
  const monday = workout('2026-12-21'), thursday = workout('2026-12-24')
  const logs = [log(monday, heavy, 1, { kg: 50, reps: 5 }), log(thursday, light, 1, { kg: 20, reps: 15 })]
  assert.equal(last(heavy, [monday, thursday], logs).get(1)?.weight_kg, 50)
  assert.equal(last(exercise(), [monday, thursday], logs).get(1)?.weight_kg, 20)
  assert.equal(last(exercise(), [monday, thursday], logs, '2026-12-22').get(1)?.weight_kg, 50, 'yesterday does not look at today')
})

test('bodyweight, time and distance start as they were done', () => {
  const push = exercise('Push-ups', 'push_up', { sets: 1 }), plank = exercise('Plank', 'plank', { sets: 1, low: 60, high: 60, unit: 'seconds' })
  const walk = exercise('Walking', 'walk', { sets: 1, low: 25, high: 25, unit: 'minutes' })
  const carry = exercise('Farmer Carry', 'farmers_carry', { sets: 1, low: 30, high: 45, unit: 'seconds' })
  const done = workout('2026-12-21')
  const logs = [
    log(done, push, 1, { kg: 0, reps: 20 }), log(done, plank, 1, { seconds: 75 }),
    log(done, walk, 1, { seconds: 1_800, metres: 2_500 }), log(done, carry, 1, { kg: 24, metres: 40 }),
  ]
  const first = (of: PlannedExercise, rows: WorkoutLog[]) => startingSets(of, last(of, [done], rows))[0]
  assert.equal(first(push, logs).reps, 20)
  assert.equal(first(push, logs).weight, 0)
  assert.equal(first(plank, logs).durationSeconds, 75)
  assert.equal(first(walk, logs).durationSeconds, 1_800)
  assert.equal(first(walk, logs).distanceMeters, 2_500)
  assert.equal(first(carry, logs).distanceMeters, 40)
  assert.equal(first(carry, logs).durationSeconds, null, 'a carry holds a distance or a time, never both')
  // Never done: the plan's own number, in seconds, and no invented weight.
  assert.equal(first(push, []).reps, 10)
  assert.equal(first(plank, []).durationSeconds, 60)
  assert.equal(first(walk, []).durationSeconds, 1_500)
  assert.equal(first(walk, []).distanceMeters, null)
  assert.equal(first(exercise(), []).weight, null)
  // As many as possible, a checkmark and an old Focus session have no number to propose.
  assert.equal(first(exercise('Push-ups', 'push_up', { sets: 1, low: 1, high: 1, unit: 'max' }), []).reps, null)
  assert.equal(first(exercise('Mobility flow', null, { sets: 1, low: 1, high: 1, unit: 'check' }), logs).reps, null)
  assert.equal(first(exercise('Focus T25 · Cardio', null, { sets: 1, low: 25, high: 25, unit: 'minutes' }), []).reps, null)
})

const squat = descriptorForExercise({ name: 'Goblet Squat', movement_id: 'goblet_squat' })
const blank: TrackedSet = {
  weight: null, reps: null, rir: null, durationSeconds: null, distanceMeters: null, contacts: null, rounds: null,
  workSeconds: null, recoverySeconds: null, skipped: false,
}
const numbered = (reps: number | null, weight: number | null = null, more: Partial<TrackedSet> = {}): TrackedSet => ({ ...blank, reps, weight, ...more })

test('a changed weight goes only to later sets nobody touched', () => {
  const sets = [numbered(10), numbered(10, 45, { mark: 'typed' }), numbered(10, null, { mark: 'done' }), numbered(10, null, { mark: 'typed' }), numbered(10)]
  assert.deepEqual(carryingWeight(sets, 1).map(set => set.weight), [null, 45, null, null, 45])
})

test('only confirmed sets are saved as done', () => {
  const sets = [numbered(10, null, { mark: 'done' }), numbered(10, null, { skipped: true }), numbered(10, null, { mark: 'typed' }), numbered(null, null, { mark: 'done' })]
  assert.deepEqual(sets.map(set => isOpenSet(set, squat)), [false, false, true, true], 'a confirmed set without its number is open again')
  assert.deepEqual(finishedSets(sets, squat).map(set => set.skipped), [false, true, true, true])
})

test('the next set follows the rounds and then what was left open', () => {
  assert.equal(nextOpenSet(-1, [true, true, true, true]), 0)
  assert.equal(nextOpenSet(0, [false, true, true, true]), 1)
  assert.equal(nextOpenSet(3, [false, true, true, false]), 1, 'past the end the open ones before it come back')
  assert.equal(nextOpenSet(3, [false, false, false, false]), null)
})

test('a draft of the older page keeps what was typed and a new draft keeps the difference', () => {
  const start = [numbered(12, 30), numbered(12, 30), numbered(12, 30), numbered(12, 30)]
  // The older page kept no marks and wrote a proposed weight into every set.
  const old = [{ weight: 40, reps: 9, rir: null }, { weight: 45, reps: null, rir: null }, { weight: null, reps: null, rir: null }]
  const restored = restoredSets({ skipped: false, sets: old }, start, squat)
  assert.deepEqual(restored.map(set => [set.weight, set.reps, set.mark]), [[40, 9, 'done'], [45, 12, 'typed'], [30, 12, undefined], [30, 12, undefined]])
  assert.deepEqual(restored.map(set => isOpenSet(set, squat)), [false, true, true, true])
  assert.ok(restoredSets({ skipped: true, sets: old }, start, squat).every(set => set.skipped), 'a skipped exercise stays skipped')
  // An untouched stretch is valid without a number, so nothing in it says that it was done.
  const stretch = descriptorForExercise({ name: 'Couch Stretch', movement_id: 'couch_stretch', rep_unit: 'seconds' })
  assert.equal(restoredSets({ skipped: false, sets: [{ weight: null, reps: null, rir: null }] }, [blank], stretch)[0].mark, undefined)
  const carry = descriptorForExercise({ name: 'Farmer Carry', movement_id: 'farmers_carry' })
  const [walked] = restoredSets({ skipped: false, sets: [{ ...blank, skipped: undefined, distanceMeters: 40 }] }, [{ ...blank, weight: 24, durationSeconds: 30 }], carry)
  assert.deepEqual([walked.distanceMeters, walked.durationSeconds], [40, null], 'a carry holds a time or a distance, never both')

  const kept = [numbered(12, 30, { mark: 'done' }), numbered(12, 30)]
  assert.deepEqual(restoredSets({ skipped: false, sets: kept }, [blank, blank], squat), kept)
})

test('a weight moves in the steps of its equipment', () => {
  const bell = descriptorForExercise({ name: 'Dumbbell Bench Press', movement_id: 'dumbbell_bench_press' })
  const bar = descriptorForExercise({ name: 'Barbell Romanian Deadlift', movement_id: 'barbell_romanian_deadlift' })
  const body = descriptorForExercise({ name: 'Push-ups', movement_id: 'push_up' })
  const unknown = descriptorForExercise({ name: 'Something new' })
  const lunge = descriptorForExercise({ name: 'Flying Lunge', movement_id: 'flying_lunge' })
  assert.deepEqual([steppedWeight(9, true, 0, bell), steppedWeight(10, true, 0, bell), steppedWeight(12.5, false, 0, bell),
    steppedWeight(11, false, 0, bell), steppedWeight(10, false, 0, bell)], [10, 12.5, 10, 10, 9])
  assert.deepEqual([steppedWeight(null, true, 0, bar), steppedWeight(40, true, 0, bar), steppedWeight(1, false, 0, bar),
    steppedWeight(40, true, 5, bar)], [2.5, 42.5, 0, 45])
  assert.deepEqual([steppedWeight(0, false, 0, body), steppedWeight(0, false, 0, unknown)], [-2.5, -2.5])
  assert.equal(steppedWeight(0, false, 0, lunge), 0)
  assert.equal(steppedWeight(22.3, true, 0, bar), 24.8)
  assert.deepEqual([steppedWeight(-10, false, 0, unknown), steppedWeight(-10, true, 0, unknown)], [-12.5, -7.5])
  assert.deepEqual([steppedDistance(null, true, true), steppedDistance(5_000, true, true), steppedDistance(40, false, false),
    steppedDistance(5, false, false)], [1_000, 5_500, 35, 5])
})

test('one set in a few words', () => {
  const push = descriptorForExercise({ name: 'Push-ups', movement_id: 'push_up' }), walk = descriptorForExercise({ name: 'Walking', movement_id: 'walk' })
  assert.equal(shortFacts(numbered(10, 42.5, { rir: 2 }), squat), '42.5 kg × 10')
  assert.equal(shortFacts(numbered(12, 0), push), '12 reps')
  assert.equal(shortFacts({ ...blank, durationSeconds: 1_800, distanceMeters: 2_500 }, walk), '30 min · 2500 m')
  assert.equal(weightOfSet(5, new Map()), null)
})

test('a movement picked for the quick log starts with the sets of last time', () => {
  const squatted = exercise(), planned = workout('2026-12-26'), older = workout('2026-12-20')
  const logs = [log(older, squatted, 1, { kg: 20, reps: 12 }), log(planned, squatted, 2, { kg: 42, reps: 4 }), log(planned, squatted, 1, { kg: 40, reps: 5 })]
  const picked = lastTimeSets({ workout_sessions: [older, planned], workout_logs: logs }, { name: 'Goblet Squat', movement_id: 'goblet_squat' }, owner, '2026-12-28')
  const sets = setsOfLastTime(picked.values(), id)
  assert.deepEqual(sets.map(set => [set.weightKg, set.reps, set.rir]), [[40, 5, null], [42, 4, null]], 'the newest time counts, planned or not')
  assert.ok(sets.every(set => logs.every(row => row.id !== set.id)), 'a new set never overwrites the old one')
})
