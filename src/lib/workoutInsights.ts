import { warmupReceipt } from './workoutTimingMetadata.ts'
import { buildExerciseFamilies, finishedWorkouts, pushUpBodyweightWork, totalRecordedWork } from './strengthProgress.ts'
import type { Exercise, ImportedActivity, Settings, WorkoutLog, WorkoutSession } from './types.ts'
import { isAPEXWorkoutSourceBundle, recordingTotals, withWatchPairs } from './wearableWorkoutLinking.ts'
import { orbitStandIns, withoutRecordedRuns, type ProfileRun } from './trainingProfile.ts'

export interface WorkoutInsightInput {
  ownerID: string
  from: string
  to: string
  sessions: WorkoutSession[]
  logs: WorkoutLog[]
  exercises?: Exercise[]
  importedActivities: ImportedActivity[]
  orbitRuns?: readonly ProfileRun[]
  /** The account's settings, for the recordings the person separated from a workout. */
  settings?: Settings | null
  /** The body weight on a day, for the push-up work estimate. */
  bodyKg?: (date: string) => number | null
}

export interface WorkoutInsightSummary {
  from: string
  to: string
  workouts: number
  activeDays: number
  durationMinutes: number
  activeEnergyKcal: number | null
  sets: number
  reps: number
  volumeKg: number | null
  partialVolume: boolean
  /** The reps or volume counted every dumbbell or both sides: "Each dumbbell and each side counts." */
  countsBeyondTyped: boolean
  /** Push-up work estimated from each day's body weight, beside the volume and never in it. */
  bodyweightWorkKg: number | null
  distanceKm: number | null
  anniversaryYears: 1 | 5 | 10 | null
}

function inRange(date: string, from: string, to: string): boolean {
  return date >= from && date <= to
}

export function validDurationMinutes(startedAt?: string | null, completedAt?: string | null,
  recordingsByStart: readonly { start: number; end: number }[] = []): number | null {
  if (!startedAt || !completedAt) return null
  const start = Date.parse(startedAt)
  const end = Date.parse(completedAt)
  // A draft reopened the next day keeps its first start; a span over six hours is not training time.
  if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start || end - start > 6 * 3_600_000) return null
  // A single Watch recording can cover parts of several workouts. Advance past each covered stretch once.
  let cursor = start, uncovered = 0
  for (const recording of recordingsByStart) {
    if (recording.start >= end || cursor >= end) break
    if (recording.end <= cursor) continue
    uncovered += Math.max(0, recording.start - cursor)
    cursor = recording.end
  }
  uncovered += Math.max(0, end - cursor)
  return uncovered > 0 ? Math.max(1, Math.round(uncovered / 60_000)) : 0
}

function subtractCalendarYears(isoDate: string, years: number): string | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(isoDate)
  if (!match) return null
  const year = Number(match[1]) - years
  const month = Number(match[2])
  const day = Number(match[3])
  const result = new Date(Date.UTC(year, month - 1, day))
  if (result.getUTCMonth() !== month - 1) result.setUTCDate(0)
  return result.toISOString().slice(0, 10)
}

export function anniversaryYearsForWorkoutRange(
  oldestEvidenceDate: string | null,
  from: string,
  to: string,
): 1 | 5 | 10 | null {
  if (!oldestEvidenceDate || from > to) return null
  for (const years of [10, 5, 1] as const) {
    const boundary = subtractCalendarYears(to, years)
    if (boundary && from <= boundary && oldestEvidenceDate <= boundary) return years
  }
  return null
}

export function workoutInsights(input: WorkoutInsightInput): WorkoutInsightSummary {
  const from = input.from <= input.to ? input.from : input.to
  const to = input.from <= input.to ? input.to : input.from
  const allOwnedSessions = finishedWorkouts(input.ownerID, input.sessions)
  const ownedSessionDates = new Map(allOwnedSessions.map((session) => [session.id, session.date]))
  // An Orbit run reaches this card as its stand-in row; when the Watch recorded the run too, that recording is the workout.
  const standIns = orbitStandIns(input.orbitRuns ?? [], input.ownerID)
  // A recording the shared rule pairs with a workout is that workout's, as a stored join is.
  const paired = withWatchPairs(input.importedActivities, { workout_sessions: input.sessions, workout_logs: input.logs,
    exercises: input.exercises ?? [], imported_activities: input.importedActivities, settings: input.settings ?? null }, input.ownerID)
  const allExternal = withoutRecordedRuns(paired.filter((activity) => !isAPEXWorkoutSourceBundle(activity.source_bundle_id)), standIns)
  const sessions = allOwnedSessions.filter((session) => inRange(session.date, from, to))
  const sessionIDs = new Set(sessions.map((session) => session.id))
  const attributedDate = (activity: ImportedActivity): string =>
    activity.apex_workout_session_id ? ownedSessionDates.get(activity.apex_workout_session_id) ?? activity.date : activity.date
  const external = allExternal.filter((activity) => inRange(attributedDate(activity), from, to))
  const linkedSessionIDs = new Set(external.flatMap((activity) => (
    activity.apex_workout_session_id && sessionIDs.has(activity.apex_workout_session_id)
      ? [activity.apex_workout_session_id]
      : []
  )))
  const logs = input.logs.filter((entry) => (
    entry.user_id === input.ownerID
    && sessionIDs.has(entry.session_id)
    && !entry.skipped
  ))

  const totals = recordingTotals(external.map((activity) => {
    // A stand-in is stored without a distance: its run has it.
    const meters = standIns.get(activity.id)?.metrics.distance_m
    return activity.distance_km == null && meters != null ? { ...activity, distance_km: meters / 1_000 } : activity
  }))
  let durationMinutes = Math.round(totals.duration_min)
  // A recording credited to yesterday can still cover the first workout after midnight.
  const recordingsByStart = allExternal.flatMap(row => {
    const start = Date.parse(row.started_at ?? ''), end = Date.parse(row.ended_at ?? '')
    return row.duration_min > 0 && end > start ? [{ start, end }] : []
  }).sort((a, b) => a.start - b.start)
  for (const session of sessions) {
    if (linkedSessionIDs.has(session.id)) continue
    const warmup = warmupReceipt(session.notes)
    const timestampDuration = validDurationMinutes(session.started_at, session.completed_at, recordingsByStart)
    if (warmup) {
      const active = Math.max(1, Math.round(warmup.seconds / 60))
      durationMinutes += Math.min(active, timestampDuration ?? active)
      continue
    }
    if (timestampDuration != null) {
      durationMinutes += timestampDuration
      continue
    }
    const loggedSeconds = logs
      .filter((entry) => entry.session_id === session.id)
      .reduce((total, entry) => total + Math.max(0, entry.duration_seconds ?? 0), 0)
    if (loggedSeconds > 0) durationMinutes += Math.max(1, Math.round(loggedSeconds / 60))
  }

  const loggedDistanceFacts = logs
    .filter((entry) => !linkedSessionIDs.has(entry.session_id))
    .map((entry) => entry.distance_meters)
    .filter((value): value is number => value != null && Number.isFinite(value) && value >= 0)

  // Sets, reps and volume share the report's rules, so a timed hold stored in the reps field is not a repetition.
  const history = {
    profile: { user_id: input.ownerID }, exercises: input.exercises ?? [],
    workout_sessions: sessions, workout_logs: logs,
  }
  const work = totalRecordedWork(buildExerciseFamilies(history))
  const activeDates = new Set([
    ...sessions.map((session) => session.date),
    ...external.map(attributedDate),
  ])
  const standaloneExternal = external.filter((activity) => (
    !activity.apex_workout_session_id || !sessionIDs.has(activity.apex_workout_session_id)
  ))
  const oldestEvidenceDate = [...allOwnedSessions.map((session) => session.date), ...allExternal.map(attributedDate)]
    .sort()[0] ?? null

  return {
    from,
    to,
    workouts: sessions.length + standaloneExternal.length,
    activeDays: activeDates.size,
    durationMinutes,
    activeEnergyKcal: totals.active_energy_kcal,
    sets: work.sets,
    reps: work.recordedReps ?? 0,
    volumeKg: work.liftedKg,
    partialVolume: work.liftedKg != null && work.missingVolume,
    countsBeyondTyped: work.repsBeyondTyped || work.volumeBeyondTyped,
    bodyweightWorkKg: pushUpBodyweightWork(history, (day) => input.bodyKg?.(day) ?? null).kg,
    distanceKm: totals.distance_km != null || loggedDistanceFacts.length > 0
      ? (totals.distance_km ?? 0)
        + loggedDistanceFacts.reduce((total, value) => total + value, 0) / 1_000
      : null,
    anniversaryYears: anniversaryYearsForWorkoutRange(oldestEvidenceDate, from, to),
  }
}
