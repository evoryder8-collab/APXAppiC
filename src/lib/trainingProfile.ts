import type { OrbitRun } from '../orbit/domain/types'
import { canonicalTrainingGoal } from './nutrition.ts'
import { importedActivityType } from './healthImport.ts'
import { importedActivityId } from './ids.ts'
import { isIsoDate } from './activeDate.ts'
import { orbitUuid } from '../orbit/domain/ids.ts'
import type { AppData, DayType, ImportedActivity, ImportedActivityKind } from './types'
import { finishedWorkouts, performedWorkoutObservations } from './strengthProgress.ts'
import { isAPEXWorkoutSourceBundle, localDay, withWatchPairs } from './wearableWorkoutLinking.ts'

export type ProfileRun = Pick<OrbitRun, 'id' | 'user_id' | 'client_idempotency_key' | 'local_date' | 'started_at' | 'ended_at' | 'status'>
  & { metrics: Pick<OrbitRun['metrics'], 'distance_m'> }

/** Every finished Orbit run's stand-in row among the imports, by the row's id. The run is saved beside such a row so
    Workout insights and the Avatar see it; the iPhone and the website name the row differently. */
export function orbitStandIns<R extends ProfileRun>(runs: readonly R[], ownerId: string): Map<string, R> {
  const rows = new Map<string, R>()
  for (const run of runs) {
    if (run.user_id !== ownerId || run.status !== 'completed') continue
    const id = run.id.toLowerCase()
    rows.set(orbitUuid(ownerId, `imported:${id}`), run)
    rows.set(importedActivityId(run.local_date, ownerId, `orbit:${id}`), run)
  }
  return rows
}

/** A running recording that began within two minutes of an Orbit run, on its day, is that run. */
function recordedRun(run: ProfileRun, runningStarts: ReadonlyMap<string, number[]>): boolean {
  const start = Date.parse(run.started_at)
  return runningStarts.get(run.local_date)?.some((time) => Math.abs(time - start) <= 120_000) ?? false
}

/** One person's imports without the stand-in of any Orbit run the Watch recorded as well, so the run is one workout. */
export function withoutRecordedRuns<T extends ImportedActivity>(imports: readonly T[], standIns: ReadonlyMap<string, ProfileRun>): T[] {
  if (!standIns.size) return [...imports]
  const runningStarts = new Map<string, number[]>()
  for (const row of imports) {
    const start = Date.parse(row.started_at ?? '')
    if (row.hidden_at || !(row.duration_min > 0) || !importedActivityType(row)?.running
      || isAPEXWorkoutSourceBundle(row.source_bundle_id) || !Number.isFinite(start)) continue
    runningStarts.set(row.date, [...(runningStarts.get(row.date) ?? []), start])
  }
  return imports.filter((row) => {
    const run = standIns.get(row.id)
    return !run || !recordedRun(run, runningStarts)
  })
}
export type TrainingType = 'Resistance' | 'Cardio' | 'Mobility'
type Focus = 'Limited history' | 'Resistance-focused' | 'Running-focused' | 'Cardio-focused' | 'Mobility-focused' | 'Mixed training'
type Comparison = { name: string; reps: number; previous: number; recent: number }

export interface TrainingProfile {
  focus: Focus
  muscleGrowthGoal?: boolean
  workouts: number
  counts: Record<TrainingType, number>
  running: number
  medianReps: number | null
  comparison: Comparison | null
  /** The first day the profile reads: 90 days back, or a newer account's first evidence. */
  from: string
  days: number
  period?: { from: string; split: string; to: string; days: number }
}

const dayMilliseconds = 86_400_000
const median = (values: number[]) => {
  if (!values.length) return null
  values.sort((a,b) => a - b)
  return (values[Math.floor((values.length - 1) / 2)] + values[Math.floor(values.length / 2)]) / 2
}

const recordingModes: Record<ImportedActivityKind, TrainingType> = { strength: 'Resistance', endurance: 'Cardio', mobility: 'Mobility' }
/** The kind of training a planned day stands for (FBDayType.activityDomain on the iPhone). */
const dayTypeModes: Partial<Record<DayType, TrainingType>> = {
  push: 'Resistance', pull: 'Resistance', upper: 'Resistance', legs_a: 'Resistance', legs_b: 'Resistance',
  mobility: 'Mobility', fix: 'Mobility', t25: 'Cardio',
}

type Observation = ReturnType<typeof performedWorkoutObservations> extends Generator<infer O> ? O : never

/** What one performed set is, as the profile reads it; null for work the catalogue cannot identify. */
function observationMode({ name, movement, loadedWeight, repBased, reps }: Observation): { mode: TrainingType; running: boolean } | null {
  const type = movement.entityType
  if (movement.descriptor.kind === 'cardio' || type === 'conditioning_complex') {
    return { mode: 'Cardio', running: movement.descriptor.movementId === 'run_outdoor'
      || (movement.descriptor.movementId === 'treadmill' && /\brun(?:ning)?\b/i.test(name)) }
  }
  if (type === 'mobility_drill' || type === 'yoga_pose' || type === 'balance_drill') return { mode: 'Mobility', running: false }
  const supportedResistance = type === 'resistance_isometric' || (repBased && reps != null
    && (type === 'resistance_dynamic' || (!type && (movement.family != null || loadedWeight != null))))
  return supportedResistance ? { mode: 'Resistance', running: false } : null
}

/** The kinds of training each finished workout's performed sets name, by workout id. */
export function workoutModes(data: Pick<AppData, 'workout_sessions' | 'workout_logs' | 'exercises'>, ownerId: string): Map<string, Set<TrainingType>> {
  const modes = new Map<string, Set<TrainingType>>()
  for (const observation of performedWorkoutObservations({ ...data, profile: { user_id: ownerId } })) {
    const mode = observationMode(observation)?.mode
    if (mode) modes.set(observation.session.id, (modes.get(observation.session.id) ?? new Set<TrainingType>()).add(mode))
  }
  return modes
}

/** The day an account was created where the person is, from its creation time; null when that time is unknown. */
export function joinedDay(joined?: string | null): string | null {
  const time = Date.parse(joined ?? '')
  return Number.isFinite(time) ? localDay(time) : null
}

/** joined: the account's creation time, when the data is the signed-in person's own. */
export function trainingProfile(data: AppData, runs: ProfileRun[], today: string, rangeStart?: string, joined?: string | null): TrainingProfile {
  const owner = data.profile?.user_id ?? data.settings?.user_id
  const end = Date.parse(today + 'T12:00:00Z')
  const daysAgo = (days: number) => new Date(end - days * dayMilliseconds).toISOString().slice(0,10)
  const joinDay = joinedDay(joined)
  // A newer account's rolling profile starts at its first evidence, so rates are not diluted by days before it existed.
  const firstEvidence = [
    ...data.workout_sessions.filter(s => s.user_id === owner && s.completed).map(s => s.date),
    ...data.imported_activities.filter(a => a.user_id === owner && !a.hidden_at).map(a => a.date),
    ...runs.filter(r => r.user_id === owner && r.status === 'completed').map(r => r.local_date),
    ...(joinDay ? [joinDay] : []),
  ].filter(date => isIsoDate(date) && date <= today).sort()[0]
  const rolling = daysAgo(89)
  const from = rangeStart ?? (firstEvidence && firstEvidence > rolling ? firstEvidence : rolling)
  const days = 1 + Math.round((end - Date.parse(from + 'T12:00:00Z')) / dayMilliseconds)
  const split = daysAgo(Math.ceil(days / 2) - 1)
  const types = { Resistance: new Set<string>(), Cardio: new Set<string>(), Mobility: new Set<string>() }
  const running = new Set<string>()
  const recentReps = new Map<string, number>()
  const comparisons = new Map<string, {
    key: string; name: string; reps: number; previous: Map<string, number>; recent: Map<string, number>
  }>()
  for (const observation of performedWorkoutObservations(data, { from, to: today })) {
    const { session, name, movement, loadedWeight, repBased, reps } = observation
    const kind = observationMode(observation)
    if (!kind) continue
    const receipt = 'session:' + session.id
    types[kind.mode].add(receipt)
    if (kind.running) running.add(receipt)
    if (kind.mode !== 'Resistance' || !repBased || reps == null) continue
    const recent = session.date >= split
    if (recent) recentReps.set(receipt, (recentReps.get(receipt) ?? 0) + reps)
    if (loadedWeight == null || !movement.measuresExternalWeight) continue
    const key = JSON.stringify([movement.key, reps])
    const row = comparisons.get(key) ?? {
      name, key: movement.key, reps, previous: new Map<string, number>(), recent: new Map<string,number>(),
    }
    const period = recent ? row.recent : row.previous
    period.set(receipt, Math.max(period.get(receipt) ?? 0, loadedWeight))
    comparisons.set(key, row)
  }

  const ownedReceipts = new Map(finishedWorkouts(owner, data.workout_sessions).map(s => [s.id,s]))
  // Performed work the catalogue cannot identify is the day it was planned as, the rule the Avatar scores use.
  const dayTypes = new Map(data.program_days.map(day => [day.id, day.day_type]))
  const classified = new Set([...types.Resistance, ...types.Cardio, ...types.Mobility])
  for (const log of data.workout_logs) {
    const session = ownedReceipts.get(log.session_id)
    if (log.user_id !== owner || log.skipped || !session || session.date < from || session.date > today) continue
    const receipt = 'session:' + session.id
    const mode = classified.has(receipt) ? undefined : dayTypeModes[dayTypes.get(session.program_day_id) as DayType]
    if (mode) types[mode].add(receipt)
  }
  const standIns = orbitStandIns(runs, owner ?? '')
  const importedRuns = new Map<string, number[]>()
  const externalIDs = new Set<string>()
  const hidden = new Set(data.imported_activities.filter(a => a.user_id === owner && a.hidden_at).map(a => a.healthkit_workout_id || a.id))
  // A recording the shared rule pairs with a workout is that workout, whichever day the workout is filed under.
  const imports = (owner ? withWatchPairs(data.imported_activities, data, owner) : data.imported_activities)
    .filter(a => a.user_id === owner && !hidden.has(a.healthkit_workout_id || a.id)
    && !isAPEXWorkoutSourceBundle(a.source_bundle_id) && Number.isFinite(a.duration_min) && a.duration_min > 0)
    .sort((a,b) => Number(Boolean(b.apex_workout_session_id)) - Number(Boolean(a.apex_workout_session_id)))
  for (const activity of imports) {
    const recording = importedActivityType(activity)
    if (!recording) continue
    const linked = activity.apex_workout_session_id ? ownedReceipts.get(activity.apex_workout_session_id) : undefined
    if (activity.apex_workout_session_id && !linked) continue
    const date = linked?.date ?? activity.date
    const id = activity.healthkit_workout_id || activity.id
    if (date < from || date > today || externalIDs.has(id)) continue
    externalIDs.add(id)
    const standIn = standIns.get(activity.id)
    const receipt = linked ? 'session:' + linked.id : standIn ? 'orbit:' + standIn.id : 'external:' + id
    types[recordingModes[recording.kind]].add(receipt)
    if (recording.running) {
      running.add(receipt)
      const started = Date.parse(activity.started_at ?? '')
      if (Number.isFinite(started)) {
        const starts = importedRuns.get(activity.date) ?? []
        starts.push(started)
        importedRuns.set(activity.date, starts)
      }
    }
  }
  const orbitKeys = new Set<string>()
  for (const run of runs) {
    if (run.user_id !== owner || run.status !== 'completed' || run.local_date < from || run.local_date > today
      || !Number.isFinite(run.metrics.distance_m) || run.metrics.distance_m <= 0) continue
    const start = Date.parse(run.started_at)
    const key = run.client_idempotency_key || run.id
    if (!(Date.parse(run.ended_at) > start) || orbitKeys.has(key)) continue
    orbitKeys.add(key)
    const receipt = 'orbit:' + run.id
    // The Watch recorded this run as well: that recording is the workout, so the run and its stand-in add nothing.
    if (recordedRun(run, importedRuns)) {
      for (const set of Object.values(types)) set.delete(receipt)
      continue
    }
    running.add(receipt)
    types.Cardio.add(receipt)
  }

  const workouts = new Set([...types.Resistance,...types.Cardio,...types.Mobility]).size
  const counts = { Resistance:types.Resistance.size, Cardio:types.Cardio.size, Mobility:types.Mobility.size }
  const occurrences = counts.Resistance + counts.Cardio + counts.Mobility
  let focus: Focus = 'Limited history'
  if (workouts >= 3) {
    if (counts.Resistance >= occurrences * 0.6) focus = 'Resistance-focused'
    else if (running.size >= occurrences * 0.6) focus = 'Running-focused'
    else if (counts.Cardio >= occurrences * 0.6) focus = 'Cardio-focused'
    else if (counts.Mobility >= occurrences * 0.6) focus = 'Mobility-focused'
    else focus = 'Mixed training'
  }
  const best = [...comparisons.values()].filter(v => v.previous.size && v.recent.size)
    .sort((a,b) => (b.previous.size + b.recent.size) - (a.previous.size + a.recent.size)
      || a.key.localeCompare(b.key, 'en') || a.reps - b.reps)[0]
  const comparison = best ? { name:best.name, reps:best.reps,
    previous:median([...best.previous.values()])!, recent:median([...best.recent.values()])! } : null
  const addons = owner && data.settings?.user_id === owner ? data.settings.addons : undefined
  const goal = (addons?.training_induction ?? addons?.training_induction_baseline)?.goal
  return { focus, workouts, counts, running:running.size, medianReps:median([...recentReps.values()]), comparison,
    muscleGrowthGoal: canonicalTrainingGoal(goal) === 'muscle', from, days, ...(rangeStart ? { period: { from, split, to: today, days } } : {}) }
}

export function athleteTitle(profile: TrainingProfile): string {
  switch (profile.focus) {
    case 'Resistance-focused': return profile.muscleGrowthGoal ? 'Bodybuilder' : 'Strength athlete'
    case 'Running-focused': return 'Runner'
    case 'Cardio-focused': return 'Endurance athlete'
    case 'Mobility-focused': return 'Mobility athlete'
    case 'Mixed training': return 'All-rounder'
    case 'Limited history': return 'Building your baseline'
  }
}

export function trainingProfileLines(profile: TrainingProfile, locale: string, t: (text: string) => string): string[] {
  const format = new Intl.NumberFormat(locale, { maximumFractionDigits: 1 }).format
  // A weekly rate from less than a week of history would extrapolate, not describe.
  const lines = [[t('Classified workouts') + ' ' + format(profile.workouts),
    ...(profile.days >= 7 ? [t('Workouts per week') + ' ' + format(profile.workouts * 7 / profile.days)] : [])].join(' · ')]
  const counts = Object.entries(profile.counts).filter(([,count]) => count > 0)
  if (counts.length) lines.push(counts.map(([label,count]) => t(label) + ' ' + format(count)).join(' · '))
  if (profile.running) lines.push(t('Running') + ' · ' + format(profile.running))
  if (counts.reduce((total,[,count]) => total + count,0) > profile.workouts) lines.push(t('Mixed workouts can count in more than one category.'))
  if (profile.workouts < 3) lines.push(t('A pattern needs at least three classified workouts.'))
  if (profile.medianReps != null) lines.push(t('Recent median reps per resistance session') + ' · ' + format(profile.medianReps))
  if (profile.comparison) {
    const { name, reps, previous, recent } = profile.comparison
    lines.push(t('Matched working load') + ' · ' + t(name) + ' × ' + format(reps))
    if (profile.period) {
      const { from, split, to } = profile.period
      const lastEarly = new Date(Date.parse(split + 'T12:00:00Z') - dayMilliseconds).toISOString().slice(0,10)
      lines.push(t('Earlier period') + ' · ' + from + ' – ' + lastEarly + ' · ' + format(previous) + ' kg')
      lines.push(t('Later period') + ' · ' + split + ' – ' + to + ' · ' + format(recent) + ' kg')
    } else {
      lines.push(t('Previous 45 days') + ' ' + format(previous) + ' kg · ' + t('Last 45 days') + ' ' + format(recent) + ' kg')
    }
    lines.push(t('Median session-best load at the same rep count.'))
  }
  return lines
}
