import { finishedWorkouts } from './strengthProgress.ts'
import { recordingMode, workoutModes, type TrainingType } from './trainingModes.ts'
import type { AppData, ImportedActivity, WorkoutLog, WorkoutSession } from './types.ts'

const APEX_BUNDLE_ID = 'ch.apexperformance.APEX'

export function isAPEXWorkoutSourceBundle(value: string | null | undefined): boolean {
  return value === APEX_BUNDLE_ID || value?.startsWith(`${APEX_BUNDLE_ID}.`) === true
}

function validTime(value: string | null | undefined): number | null {
  if (!value) return null
  const parsed = Date.parse(value)
  return Number.isFinite(parsed) ? parsed : null
}

function isSelectableExternalActivity(
  activity: ImportedActivity,
  ownerId: string,
  date: string,
): boolean {
  return activity.user_id === ownerId
    && activity.date === date
    && Boolean(activity.healthkit_workout_id)
    && activity.hidden_at == null
    && activity.apex_workout_session_id == null
    && !isAPEXWorkoutSourceBundle(activity.source_bundle_id)
}

function chronologicalTime(activity: ImportedActivity): number {
  return validTime(activity.started_at)
    ?? validTime(activity.ended_at)
    ?? validTime(`${activity.date}T00:00:00.000Z`)
    ?? 0
}

/** Local copies can have different row IDs for one Health UUID. A hidden copy hides that recording.
 * Otherwise a stored join takes precedence over a free copy, regardless of sync order. */
export function visibleOwnerActivities<T extends ImportedActivity>(activities: readonly T[], ownerId: string): T[] {
  const recordings = new Map<string, T>()
  const priority = (row: T) => (row.hidden_at != null ? 4 : row.apex_workout_session_id ? 2 : 0) + Number(Boolean(row.healthkit_workout_id))
  for (const row of activities) {
    if (row.user_id !== ownerId) continue
    const key = separationKey(row)
    const previous = recordings.get(key)
    if (!previous || priority(row) > priority(previous)
      || (priority(row) === priority(previous) && row.id < previous.id)) recordings.set(key, row)
  }
  return [...recordings.values()].filter((row) => row.hidden_at == null)
}

/** Same-day choices for the deliberate recovery flow, newest first. */
export function wearableCandidatesForDay(
  activities: readonly ImportedActivity[],
  ownerId: string,
  date: string,
): ImportedActivity[] {
  return visibleOwnerActivities(activities, ownerId)
    .filter((activity) => isSelectableExternalActivity(activity, ownerId, date))
    .sort((left, right) => chronologicalTime(right) - chronologicalTime(left) || right.id.localeCompare(left.id))
}

export function explicitWearableLink(
  activity: ImportedActivity,
  session: WorkoutSession,
): ImportedActivity | null {
  if (activity.user_id !== session.user_id || activity.hidden_at != null) return null
  if (activity.apex_workout_session_id === session.id) return activity
  if (!isSelectableExternalActivity(activity, session.user_id, session.date)) return null
  return { ...activity, apex_workout_session_id: session.id }
}

/** Settings add-on: each Health workout id to the workouts the person said it is not. */
export const SEPARATED_WATCH_RECORDINGS = 'separated_watch_recordings'

export type PairingData = Pick<AppData, 'workout_sessions' | 'workout_logs' | 'exercises' | 'imported_activities' | 'settings'>

/** The pairs the person separated, by Health workout id. Kept in the account's settings so every device honours them. */
export function watchSeparations(settings: PairingData['settings'], ownerId: string): Map<string, Set<string>> {
  const stored: unknown = settings?.user_id === ownerId ? (settings.addons as Record<string, unknown> | undefined)?.[SEPARATED_WATCH_RECORDINGS] : null
  const separations = new Map<string, Set<string>>()
  if (!stored || typeof stored !== 'object' || Array.isArray(stored)) return separations
  for (const [recording, sessions] of Object.entries(stored)) {
    const ids = new Set((Array.isArray(sessions) ? sessions : []).flatMap((id) => typeof id === 'string' ? [id.toLowerCase()] : []))
    if (ids.size) separations.set(recording.toLowerCase(), ids)
  }
  return separations
}

export const separationKey = (activity: ImportedActivity): string => (activity.healthkit_workout_id || activity.id).toLowerCase()

/** The workout's own start and finish. A quick log has none: it is saved without a start, or with its finish as its start. */
export function ownTime(session: WorkoutSession): { start: number; end: number } | null {
  const start = validTime(session.started_at)
  const end = validTime(session.completed_at)
  return start != null && end != null && end > start ? { start, end } : null
}

/** A moment's day where the person is, as the iPhone dates it. */
export function localDay(time: number): string {
  const day = new Date(time)
  return `${day.getFullYear()}-${String(day.getMonth() + 1).padStart(2, '0')}-${String(day.getDate()).padStart(2, '0')}`
}

/** The days a recording of this workout can be dated: the day it is filed under, and the local days it began and ended. */
export function recordingDays(session: WorkoutSession): Set<string> {
  return new Set([session.date, ...[session.started_at, session.completed_at].flatMap((value) => {
    const time = validTime(value)
    return time == null ? [] : [localDay(time)]
  })])
}

function sessionsByRecordingDay(sessions: readonly WorkoutSession[]): Map<string, WorkoutSession[]> {
  const index = new Map<string, WorkoutSession[]>()
  for (const session of sessions) for (const day of recordingDays(session)) index.set(day, [...(index.get(day) ?? []), session])
  return index
}

/**
 * Which finished workout each free recording is, by recording id: the one rule behind the stored join and every screen
 * (WearableWorkoutLinking.pairs on the iPhone). A recording can be a timed workout of its day it shares at least half of
 * the shorter of the two with, unless the person separated them. Of those, it is the one it shares most time with among
 * the workouts its kind fits: a kind the workout's sets name, or any kind when the sets name none. When none fits it is
 * the only one there is, whatever its kind (a lift the Watch recorded as HIIT or Other), when the time they share is also
 * at least half of that workout's own. With several, or with less of the workout (a run late in a lift left open all
 * day), it stays free. A workout without its own time takes a recording of its day only when that is the single pairing
 * possible: one free recording of a kind its sets name, and no other workout of that kind that day.
 */
export function watchRecordingPairs(data: PairingData, ownerId: string,
  recordings = visibleOwnerActivities(data.imported_activities, ownerId)): Map<string, WorkoutSession> {
  const pairs = new Map<string, WorkoutSession>()
  const free = recordings.filter((activity) => isSelectableExternalActivity(activity, ownerId, activity.date))
  if (!free.length) return pairs
  const workouts = finishedWorkouts(ownerId, data.workout_sessions)
  const separations = watchSeparations(data.settings, ownerId)
  let modes: Map<string, Set<TrainingType>> | undefined
  const named = (session: WorkoutSession) => (modes ??= workoutModes(data, ownerId)).get(session.id) ?? new Set<TrainingType>()
  const separated = (activity: ImportedActivity, session: WorkoutSession): boolean =>
    separations.get(separationKey(activity))?.has(session.id.toLowerCase()) === true
  const fits = (activity: ImportedActivity, session: WorkoutSession): boolean => {
    const mode = recordingMode(activity)
    if (!mode || separated(activity, session)) return false
    // A plan day's type is no evidence against what the Watch recorded: a T25 day can be recorded as Cross Training.
    return named(session).size === 0 ? ownTime(session) != null : named(session).has(mode)
  }

  const timedByDay = sessionsByRecordingDay(workouts.filter((session) => ownTime(session)))
  for (const activity of free) {
    const start = validTime(activity.started_at)
    const end = validTime(activity.ended_at)
    if (start == null || end == null || end <= start) continue
    const shares: { session: WorkoutSession; start: number; length: number; shared: number }[] = []
    for (const session of timedByDay.get(activity.date) ?? []) {
      const span = ownTime(session)!
      const shared = Math.min(end, span.end) - Math.max(start, span.start)
      if (shared <= 0 || shared * 2 < Math.min(end - start, span.end - span.start) || separated(activity, session)) continue
      shares.push({ session, start: span.start, length: span.end - span.start, shared })
    }
    const fitting = shares.filter((share) => fits(activity, share.session))
    let best: (typeof shares)[number] | null = null
    for (const share of fitting.length === 0 && shares.length === 1 ? shares.filter((lone) => lone.shared * 2 >= lone.length) : fitting) {
      // Equal shares: the shorter workout, which the recording covers more of, then the one that began first, then the id.
      if (!best || share.shared > best.shared || (share.shared === best.shared && (share.length < best.length
        || (share.length === best.length && (share.start < best.start
          || (share.start === best.start && share.session.id.toLowerCase() < best.session.id.toLowerCase())))))) best = share
    }
    if (best) pairs.set(activity.id, best.session)
  }

  const linked = new Set(data.imported_activities.flatMap((activity) => (
    activity.user_id === ownerId && activity.apex_workout_session_id ? [activity.apex_workout_session_id] : [])))
  const unclaimed = free.filter((activity) => !pairs.has(activity.id))
  const workoutsByDay = sessionsByRecordingDay(workouts)
  for (const session of workouts) {
    if (ownTime(session) || linked.has(session.id)) continue
    const candidates = unclaimed.filter((activity) => activity.date === session.date && fits(activity, session))
    const mode = candidates.length === 1 ? recordingMode(candidates[0]) : null
    if (!mode || (workoutsByDay.get(session.date) ?? []).some((other) => other.id !== session.id && named(other).has(mode))) continue
    pairs.set(candidates[0].id, session)
  }
  return pairs
}

/** The joins to store: the pairs whose workout has its own time. A workout without one is paired when read only. */
export function automaticWearableLinks(data: PairingData, ownerId: string): ImportedActivity[] {
  const recordings = visibleOwnerActivities(data.imported_activities, ownerId)
  const byId = new Map(recordings.map((activity) => [activity.id, activity]))
  return [...watchRecordingPairs(data, ownerId, recordings)].flatMap(([id, session]) => {
    const activity = byId.get(id)
    return activity && ownTime(session) ? [{ ...activity, apex_workout_session_id: session.id }] : []
  }).sort((left, right) => left.id.localeCompare(right.id))
}

/** The day's free recordings a quick log can be, latest first, not another workout's and not one the person separated
    from it: those of a kind its sets name first, then the others, so a lift the Watch recorded as HIIT can still be kept.
    Until a set the catalogue knows is added any kind fits (WearableWorkoutLinking.suggestions on the iPhone). */
export function wearableSuggestions(data: PairingData, draft: { session: WorkoutSession; logs: WorkoutLog[] }, ownerId: string): WatchOffers {
  const modes = workoutModes({ workout_sessions: [draft.session], workout_logs: draft.logs, exercises: data.exercises }, ownerId)
    .get(draft.session.id) ?? new Set<TrainingType>()
  const claimed = watchRecordingPairs({ ...data, workout_sessions: data.workout_sessions.filter((row) => row.id !== draft.session.id) }, ownerId)
  const separations = watchSeparations(data.settings, ownerId)
  const offered = wearableCandidatesForDay(data.imported_activities, ownerId, draft.session.date).filter((activity) =>
    !claimed.has(activity.id) && !separations.get(separationKey(activity))?.has(draft.session.id.toLowerCase()))
  const fits = (activity: ImportedActivity) => {
    const mode = recordingMode(activity)
    return mode != null && (modes.size === 0 || modes.has(mode))
  }
  return { fitting: offered.filter(fits), others: offered.filter((activity) => !fits(activity)) }
}

export type WatchOffers = { fitting: ImportedActivity[]; others: ImportedActivity[] }

/** The recording kept with a quick log: the latest of its kind until the person picks one (undefined) or removes it
    (null). A recording of another kind is kept only when picked. */
export function keptWatchRecording(offers: WatchOffers, choice: string | null | undefined): ImportedActivity | null {
  if (choice === undefined) return offers.fitting[0] ?? null
  return [...offers.fitting, ...offers.others].find((offer) => offer.id === choice) ?? null
}

/** "Not this workout": the settings add-ons with these recordings kept apart from the workout on every device, and the
    recordings whose stored join to it is undone. Null when none of them is the person's own. */
export function separateWatchRecordings(data: PairingData, recordingIds: readonly string[], sessionId: string, ownerId: string):
  { addons: Record<string, unknown>; unlinked: ImportedActivity[] } | null {
  const recordings = data.imported_activities.filter((activity) => activity.user_id === ownerId && recordingIds.includes(activity.id))
  if (!recordings.length || data.settings?.user_id !== ownerId) return null
  const addons = { ...(data.settings.addons as Record<string, unknown>) }
  const stored = addons[SEPARATED_WATCH_RECORDINGS]
  const separated: Record<string, unknown> = stored && typeof stored === 'object' && !Array.isArray(stored) ? { ...stored } : {}
  for (const recording of recordings) {
    const key = separationKey(recording)
    const before = Array.isArray(separated[key]) ? (separated[key] as unknown[]).filter((id): id is string => typeof id === 'string') : []
    separated[key] = [...new Set([...before, sessionId.toLowerCase()])].sort()
  }
  addons[SEPARATED_WATCH_RECORDINGS] = separated
  const unlinked = recordings.filter((activity) => activity.apex_workout_session_id === sessionId)
    .map((activity) => ({ ...activity, apex_workout_session_id: null }))
  return { addons, unlinked }
}

/** Every visible recording of the person's own, with the workout the pairing rule says it is joined to it as if stored. */
export function withWatchPairs<T extends ImportedActivity>(activities: readonly T[], data: PairingData, ownerId: string): T[] {
  const recordings = visibleOwnerActivities(activities, ownerId)
  const pairs = watchRecordingPairs(data, ownerId, recordings)
  return recordings.map((activity) => {
    const session = activity.apex_workout_session_id ? undefined : pairs.get(activity.id)
    return session ? { ...activity, apex_workout_session_id: session.id } : activity
  })
}

/**
 * The part of each joined recording no earlier recording of its workout already covers, by recording id. The Watch
 * and another app can both write one session to Health: the time they share is the workout's once, and so are its
 * energy and distance, each recording's taken at its own rate for the time only it covers.
 */
export function unsharedRecordingParts(recordings: readonly ImportedActivity[]): Map<string, number> {
  return recordingCoverage(recordings, null).parts
}

export function recordingCoverage(recordings: readonly ImportedActivity[], clock: ReturnType<typeof ownTime>, excludeTime = true,
  performed?: ReadonlySet<TrainingType>) {
  type Span = { id: string, start: number, end: number, mode: TrainingType | null }
  const groups = new Map<string, Span[]>()
  const byMode = new Map<string, { mode: TrainingType | null, spans: Span[] }>()
  for (const recording of recordings) {
    const start = validTime(recording.started_at)
    const end = validTime(recording.ended_at)
    const workout = recording.apex_workout_session_id
    if (!workout || start == null || end == null || end <= start) continue
    const mode = clock ? recordingMode(recording) : null
    const span = { id: recording.id, start, end, mode }
    groups.set(workout, [...(groups.get(workout) ?? []), span])
    if (clock && excludeTime) {
      const key = workout + ':' + mode
      const bucket = byMode.get(key) ?? { mode, spans: [] as Span[] }
      bucket.spans.push(span)
      byMode.set(key, bucket)
    }
  }
  const parts = new Map<string, number>()
  const creditParts = new Map<string, number>()
  const mirrors = new Set<string>()
  const earlier = (left: Span, right: Span) => left.start - right.start || (left.id < right.id ? -1 : left.id > right.id ? 1 : 0)
  const allowance = 600_000
  for (const group of groups.values()) {
    let coveredUntil = -Infinity
    for (const recording of group.sort(earlier)) {
      // The unshared suffix can itself overlap the workout's own clock.
      const start = Math.min(recording.end, Math.max(recording.start, coveredUntil))
      const overlap = clock && excludeTime ? Math.max(0, Math.min(recording.end, clock.end) - Math.max(start, clock.start)) : 0
      const share = (recording.end - start - overlap) / (recording.end - recording.start)
      parts.set(recording.id, share)
      creditParts.set(recording.id, share)
      coveredUntil = Math.max(coveredUntil, recording.end)
    }
    if (clock && !excludeTime) {
      let first: Span | undefined
      for (const row of group) {
        const offset = Math.abs(row.start - clock.start)
        if (row.start >= clock.end || row.end <= clock.start || offset > allowance) continue
        if (performed?.size && row.mode && !performed.has(row.mode) && offset >= 60_000) continue
        if (!first || offset < Math.abs(first.start - clock.start)) first = row
      }
      if (!first) continue
      // Sorted starts let us find the whole cluster, even when the nearest piece was a restart.
      const pieces = new Set<string>()
      let end = -Infinity
      for (const row of group) {
        if (row.mode !== first.mode && !(row.mode && performed?.has(row.mode))) continue
        if (row.start - end > allowance) {
          if (pieces.has(first.id)) break
          pieces.clear()
        }
        pieces.add(row.id)
        end = Math.max(end, row.end)
      }
      for (const id of pieces) mirrors.add(id)
    }
  }
  if (clock) for (const { mode, spans: group } of byMode.values()) {
    if (performed?.size && (!mode || !performed.has(mode))) continue
    group.sort(earlier)
    // Merge touching files, then share one allowance across the runs that intersect the workout.
    // Gaps between restarts and time recorded twice do not add to the overlap.
    let shared = 0
    const joined: Span[] = []
    for (let i = 0; i < group.length;) {
      const first = i
      const start = group[i].start
      let end = group[i++].end
      while (i < group.length && group[i].start <= end) end = Math.max(end, group[i++].end)
      const overlap = Math.min(end, clock.end) - Math.max(start, clock.start)
      if (overlap <= 0) continue
      shared += overlap
      for (let j = first; j < i; j++) joined.push(group[j])
    }
    const unshared = joined.reduce((sum, row) => sum + (row.end - row.start) * (parts.get(row.id) ?? 0), 0)
    if (unshared <= 0) continue
    const keep = Math.max(0, (unshared - Math.min(shared, allowance)) / unshared)
    for (const row of joined) creditParts.set(row.id, (parts.get(row.id) ?? 0) * keep)
  }
  return { parts, creditParts, mirrors }
}

/** Use each recording's rate for just the time it adds. A source missing one measurement
 * can't cover up that measurement from a second source. Round only when presenting totals. */
export function recordingTotals(recordings: readonly ImportedActivity[]) {
  const parts = unsharedRecordingParts(recordings)
  function total(field: 'duration_min' | 'active_energy_kcal' | 'distance_km'): number | null {
    const measured = recordings.filter((row) => {
      const value = row[field]
      return value != null && Number.isFinite(value) && value >= 0
    })
    if (!measured.length) return null
    const shares = measured.length === recordings.length ? parts : unsharedRecordingParts(measured)
    return measured.reduce((sum, row) => sum + row[field]! * (shares.get(row.id) ?? 1), 0)
  }
  return {
    duration_min: total('duration_min') ?? 0,
    active_energy_kcal: total('active_energy_kcal'),
    distance_km: total('distance_km'),
  }
}
