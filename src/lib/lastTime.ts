/** The numbers a set starts with. They are a suggestion until the person confirms the set.
 *  The rules of LastTime.swift, so the phone and the website propose the same numbers. */
import { isFocusT25Name } from './focusT25.ts'
import {
  descriptorForExercise, descriptorForWorkoutLog, factsFromLog, isValidExerciseFacts, normalizeExerciseFacts,
  type ExerciseLoggingDescriptor,
} from './exerciseLogging.ts'
import type { PlannedExercise } from './plan.ts'
import { repTarget, timedSeconds } from './playerTimeline.ts'
import { sameLoggedMovement } from './progression.ts'
import { finishedWorkouts } from './strengthProgress.ts'
import type { AppData, WorkoutLog, WorkoutSession } from './types.ts'
import type { LoggedSetEntry, SetEntry } from './workoutSession.ts'

/** The sets of one finished workout, by set number. */
export type LastSets = ReadonlyMap<number, WorkoutLog>

const KIT = /\b(?:(barbell|bb)s?|(dumbbell|db)s?|(kettlebell|kb)s?|(cable)s?|(machine)s?|(backpack)s?|(smith)|(band)(?:s|ed)?)\b/gi

function equipment(name: string): Set<number> {
  return new Set([...name.matchAll(KIT)].map((match) => match.slice(1).findIndex(Boolean)))
}

function ended(session: WorkoutSession): number {
  return Date.parse(session.completed_at ?? session.started_at ?? '') || 0
}

/** The sets of the newest finished workout with this movement. The exercise's own history comes first, then the
 *  movement's, the order the guided player looks for a weight in. */
export function lastTimeSets(
  data: Pick<AppData, 'workout_sessions' | 'workout_logs'>,
  exercise: { id?: string | null; name: string; movement_id?: string | null; rep_unit?: string | null },
  ownerId: string | null | undefined,
  through: string,
): LastSets {
  if (!ownerId || exercise.rep_unit === 'check') return new Map()
  const finished = new Map(finishedWorkouts(ownerId, data.workout_sessions)
    .filter((session) => session.date <= through).map((session) => [session.id, session]))
  const descriptor = descriptorForExercise(exercise)
  const probe = { user_id: ownerId, exercise_id: exercise.id ?? null, exercise_name: exercise.name, movement_id: exercise.movement_id }
  const kit = equipment(exercise.name)
  const done = data.workout_logs.filter((log) => {
    if (log.skipped || !finished.has(log.session_id) || !sameLoggedMovement(log, probe)) return false
    // Historical aliases sometimes point different implements at the same movement.
    const used = equipment(log.exercise_name)
    if (kit.size > 0 && used.size > 0 && ![...kit].some((word) => used.has(word))) return false
    // 20 kg in a backpack are not 20 kg in each hand.
    if (descriptorForWorkoutLog(log).loadIsPerDumbbell !== descriptor.loadIsPerDumbbell) return false
    return isValidExerciseFacts(factsFromLog(log), descriptor)
      && (!descriptor.fields.includes('completion') || (log.duration_seconds ?? 0) > 0)
  })
  // A lift or a carry without a weight was not fully typed, so the last one with a weight counts.
  const weighed = descriptor.kind === 'strength' || descriptor.kind === 'carry' ? done.filter((log) => log.weight_kg != null) : []
  const known = weighed.length > 0 ? weighed : done
  const own = known.filter((log) => exercise.id != null && log.exercise_id === exercise.id)
  const pool = own.length > 0 ? own : known
  let newest: WorkoutSession | undefined
  for (const { session_id } of pool) {
    const session = finished.get(session_id)!
    if (!newest || session.date > newest.date || (session.date === newest.date && ended(session) > ended(newest))) newest = session
  }
  const sets = new Map<number, WorkoutLog>()
  for (const log of pool.filter((row) => row.session_id === newest?.id).sort((a, b) => a.created_at.localeCompare(b.created_at))) {
    if (!sets.has(log.set_no)) sets.set(log.set_no, log)
  }
  return sets
}

/** The weight of the same set last time. A set that last time did not have takes the weight of the set before it. */
export function weightOfSet(setNo: number, last: LastSets): number | null {
  const numbers = [...last.keys()]
  const before = numbers.filter((number) => number <= setNo)
  return last.get(before.length > 0 ? Math.max(...before) : Math.min(...numbers))?.weight_kg ?? null
}

/** No mark is a suggestion nobody touched. A skipped set says so itself. */
export interface TrackedSet extends LoggedSetEntry {
  mark?: 'typed' | 'done'
}

const NO_FACTS: SetEntry = { weight: null, reps: null, rir: null }

/** The planned sets of one exercise: each starts with what was done in the same set last time, else with the plan's
 *  number. How hard a set was is never filled in, because nobody has reported it yet. */
export function startingSets(exercise: PlannedExercise, last: LastSets): TrackedSet[] {
  const descriptor = descriptorForExercise(exercise)
  const timed = timedSeconds(exercise)
  // The player counts an old Focus T25 row in seconds; nobody would confirm "1500 reps".
  const unknown = exercise.rep_unit === 'check' || (timed != null && isFocusT25Name(exercise.name))
  return Array.from({ length: exercise.rep_unit === 'check' ? 1 : Math.max(1, exercise.planned_sets) }, (_, index) => {
    const log = last.get(index + 1)
    const planned = repTarget(exercise)
    const unit = exercise.rep_unit
    const facts: SetEntry = log ? { ...factsFromLog(log), rir: null } : unknown ? NO_FACTS : {
      ...NO_FACTS,
      weight: weightOfSet(index + 1, last),
      reps: timed == null ? planned : null,
      durationSeconds: timed,
      distanceMeters: unit === 'metres' ? planned : null,
      contacts: timed == null ? planned : null,
      rounds: unit === 'rounds' ? planned : null,
      workSeconds: timed,
    }
    return { ...normalizeExerciseFacts(facts, descriptor, false), skipped: false }
  })
}

export function isOpenSet(set: TrackedSet, descriptor: ExerciseLoggingDescriptor): boolean {
  return !set.skipped && !(set.mark === 'done' && isValidExerciseFacts(set, descriptor))
}

/** The next set to do: the first open one after this one in the order of the workout, else the first open one. */
export function nextOpenSet(after: number, open: boolean[]): number | null {
  const later = open.indexOf(true, after + 1)
  const next = later >= 0 ? later : open.indexOf(true)
  return next >= 0 ? next : null
}

/** A weight changed in one set goes on to the later sets of that exercise nobody has touched. */
export function carryingWeight(sets: TrackedSet[], from: number): TrackedSet[] {
  return sets.map((set, index) => index > from && !set.mark ? { ...set, weight: sets[from].weight } : set)
}

/** The rows a finished workout saves: only what was confirmed counts as done. */
export function finishedSets(sets: TrackedSet[], descriptor: ExerciseLoggingDescriptor): TrackedSet[] {
  return sets.map((set) => isOpenSet(set, descriptor) ? { ...set, skipped: true } : set)
}

/** A draft as it was left. The older page kept no marks: a set it could have saved is done, a half-typed one keeps what
 *  was typed and stays open. */
export function restoredSets(
  draft: { skipped: boolean; sets: Array<SetEntry & { skipped?: boolean }> }, start: TrackedSet[], descriptor: ExerciseLoggingDescriptor,
): TrackedSet[] {
  return start.map((fresh, index) => {
    const old = draft.sets[index]
    if (old?.skipped != null) return old as TrackedSet
    if (draft.skipped) return { ...fresh, skipped: true }
    if (!old || !Object.values(old).some(Boolean)) return fresh
    if (isValidExerciseFacts(old, descriptor)) return { ...fresh, ...old, skipped: false, mark: 'done' }
    const typed = Object.fromEntries(Object.entries(old).filter(([, value]) => value != null))
    // A carry holds a time or a distance, never both.
    const dose = old.durationSeconds != null || old.distanceMeters != null ? { durationSeconds: null, distanceMeters: null } : {}
    return { ...fresh, ...dose, ...typed, mark: 'typed' }
  })
}

/** One press beside a weight: the plan's own step, else 2.5 kg, and 1 kg for dumbbells up to 10 kg. */
export function steppedWeight(current: number | null, up: boolean, planned: number, descriptor: ExerciseLoggingDescriptor): number {
  const from = current ?? 0
  const light = planned <= 0 && descriptor.loadIsPerDumbbell
  const step = planned > 0 ? planned : light && (up ? from < 10 : from <= 10) ? 1 : 2.5
  let next = up ? from + step : from - step
  if (light && !up && from > 10) next = Math.max(10, next)
  // Below zero is help from a band or a counterweight. A bar, a dumbbell or a stack only adds.
  if (descriptor.loadTip !== 'bodyweight' && descriptor.loadTip !== 'general' && from >= 0) next = Math.max(0, next)
  return Math.round(next * 100) / 100
}

/** One press beside a distance: a carry moves by 5 metres, a run by 500. */
export function steppedDistance(current: number | null, up: boolean, long: boolean): number {
  if (!current || current < 0) return long ? 1_000 : 20
  const near = up ? current : current - 1
  const step = near < 100 ? 5 : near < 1_000 ? 50 : 500
  return up ? (Math.floor(near / step) + 1) * step : Math.max(step, Math.floor(near / step) * step)
}
