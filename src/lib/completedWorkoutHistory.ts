import { warmupReceipt } from './workoutTimingMetadata.ts'
import { manualWorkoutTitle } from './manualWorkout.ts'
import { workoutGeneratedActivityIDs } from './workoutTimingMetadata.ts'
import type { IntroLanguage } from './introLanguage.ts'
import { visibleImportedActivitiesForOwner } from './importedActivityVisibility.ts'
import { withoutReplays, workoutCopies } from './strengthProgress.ts'
import { isAPEXWorkoutSourceBundle, ownTime, recordingTotals, withWatchPairs } from './wearableWorkoutLinking.ts'
import type { OwnerBoundMutationWrite } from './ownerBoundMutation.ts'
import type { AppData, ImportedActivity, WorkoutSession } from './types.ts'

type WearableReceipt = Pick<ImportedActivity, 'id' | 'activity' | 'workout_name_key' | 'source' | 'date'
  | 'started_at' | 'ended_at' | 'duration_min' | 'active_energy_kcal' | 'distance_km'>

export interface CompletedWorkoutHistoryItem {
  session: WorkoutSession
  title: string
  isQuickLog: boolean
  linkedWearable?: (WearableReceipt & { recordings: ImportedActivity[] }) | null
}

export interface CompletedWorkoutDeletionPlan {
  sessionIds: string[]
  logIds: string[]
  activityLogIds: string[]
}

export type FinishedWorkoutHistoryItem =
  | (CompletedWorkoutHistoryItem & {
      kind: 'apex'
      id: string
      sortTime: string
    })
  | {
      kind: 'external'
      id: string
      sortTime: string
      activity: ImportedActivity
    }

export interface ExternalWorkoutReceiptPresentation {
  title: string
  moment: string
  duration: string
  energy: string | null
  distance: string | null
}

const WORKOUT_RECEIPT_LOCALE: Record<IntroLanguage, string> = {
  en: 'en-GB',
  ro: 'ro-RO',
  th: 'th-TH-u-ca-gregory',
}

export function receiptDuration(minutes: number, translate: (value: string) => string): string {
  const total = Math.round(minutes)
  const hours = Math.floor(total / 60)
  const rest = total % 60
  if (!hours) return `${rest} ${translate('min')}`
  const wholeHours = `${hours}${translate('h')}`
  return rest ? `${wholeHours} ${rest}${translate('min')}` : wholeHours
}

export function recordingTimeSpan(recording: WearableReceipt, language: IntroLanguage, timeZone: string): string | null {
  const start = Date.parse(recording.started_at ?? '')
  const end = Date.parse(recording.ended_at ?? '')
  if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start) return null
  const clock = new Intl.DateTimeFormat(WORKOUT_RECEIPT_LOCALE[language], { hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone })
  return `${clock.format(start)}\u00a0–\u00a0${clock.format(end)}`
}

/**
 * The collapsed history card's time, in the person's time zone. A workout without its own time shows when
 * its Watch recording says it was done; otherwise it shows when it finished. Mirrors iPhone
 * CompletedWorkoutHistoryCards.
 */
export function historyCardTime(
  session: WorkoutSession,
  linked: (WearableReceipt & { recordings?: ImportedActivity[] }) | null | undefined,
  language: IntroLanguage,
  timeZone: string,
): string | null {
  if (linked && (linked.recordings?.length ?? 1) === 1 && !ownTime(session)) {
    const span = recordingTimeSpan(linked, language, timeZone)
    if (span) return span
  }
  const clock = new Intl.DateTimeFormat(WORKOUT_RECEIPT_LOCALE[language], { hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone })
  const finished = Date.parse(session.completed_at ?? '')
  return Number.isFinite(finished) ? clock.format(finished) : null
}

/**
 * Build the visible Apple Health receipt using the language selected inside
 * APEX. The stored fallback name remains authoritative for English and for a
 * future HealthKit key that has not reached the web translation table yet.
 */
export function externalWorkoutReceiptPresentation(
  activity: WearableReceipt,
  language: IntroLanguage,
  timeZone: string,
  translate: (value: string) => string,
): ExternalWorkoutReceiptPresentation {
  const locale = WORKOUT_RECEIPT_LOCALE[language]
  const nameKey = activity.workout_name_key?.trim() ?? ''
  const keyedTitle = nameKey ? translate(nameKey) : ''
  const title = nameKey && keyedTitle !== nameKey ? keyedTitle : translate(activity.activity)
  const integer = new Intl.NumberFormat(locale, { maximumFractionDigits: 0 })
  const decimal = new Intl.NumberFormat(locale, { maximumFractionDigits: 2 })
  const started = activity.started_at ? new Date(activity.started_at) : null
  let moment = activity.date

  if (started && !Number.isNaN(started.getTime())) {
    moment = new Intl.DateTimeFormat(locale, {
      day: 'numeric',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
      hourCycle: 'h23',
      timeZone,
    }).format(started)
  } else {
    const parts = /^(\d{4})-(\d{2})-(\d{2})$/.exec(activity.date)
    if (parts) {
      const dateOnly = new Date(Date.UTC(Number(parts[1]), Number(parts[2]) - 1, Number(parts[3]), 12))
      moment = new Intl.DateTimeFormat(locale, {
        day: 'numeric',
        month: 'short',
        year: 'numeric',
        timeZone: 'UTC',
      }).format(dateOnly)
    }
  }

  return {
    title,
    moment,
    duration: receiptDuration(activity.duration_min, translate),
    energy: activity.active_energy_kcal == null
      ? null
      : `${integer.format(Math.round(activity.active_energy_kcal))} ${translate('kcal')}`,
    distance: activity.distance_km == null
      ? null
      : `${decimal.format(activity.distance_km)} ${translate('km')}`,
  }
}

/**
 * The destructive tray is not part of a resting compact card. Render it only
 * while a deliberate leftward reveal is in progress or has settled open.
 * Expanded cards own their separate, compact corner action.
 */
export function collapsedWorkoutDeleteTrayVisible(isExpanded: boolean, revealOffset: number): boolean {
  return !isExpanded && revealOffset < 0
}

/**
 * A destructive action must resolve from the signed-in owner, never merely
 * from a session id supplied by the interface. Set rows are independently
 * owner-checked so a malformed foreign row cannot be deleted with the workout.
 */
export function completedWorkoutDeletionPlan(
  data: Pick<AppData, 'profile' | 'settings' | 'workout_sessions' | 'workout_logs'> & Partial<Pick<AppData, 'activity_logs'>>,
  sessionId: string,
): CompletedWorkoutDeletionPlan | null {
  const ownerId = data.profile?.user_id ?? data.settings?.user_id ?? null
  if (!ownerId) return null
  const session = data.workout_sessions.find((candidate) => (
    candidate.id === sessionId
    && candidate.user_id === ownerId
    && candidate.completed
  ))
  if (!session) return null
  const copies = workoutCopies(session, data.workout_sessions)
  const sessionIds = copies.map(row => row.id)
  const generatedIds = new Set(copies.flatMap(workoutGeneratedActivityIDs))
  return {
    sessionIds,
    logIds: data.workout_logs
      .filter((log) => sessionIds.includes(log.session_id) && log.user_id === ownerId)
      .map((log) => log.id),
    activityLogIds: (data.activity_logs ?? [])
      .filter((log) => log.user_id === ownerId && log.source === 'workout_module' && generatedIds.has(log.id))
      .map((log) => log.id),
  }
}

export function stageCompletedWorkoutDeletion(current: AppData, sessionId: string) {
  const ownerID = current.profile?.user_id ?? current.settings?.user_id
  const plan = completedWorkoutDeletionPlan(current, sessionId)
  if (!ownerID || !plan) throw new Error('This workout could not be deleted.')
  const writes: OwnerBoundMutationWrite[] = []
  const imported = current.imported_activities.map(row => {
    if (row.user_id !== ownerID || !row.apex_workout_session_id || !plan.sessionIds.includes(row.apex_workout_session_id)
      || isAPEXWorkoutSourceBundle(row.source_bundle_id)) return row
    const unlinked = { ...row, apex_workout_session_id: null }
    writes.push({ ownerID, table: 'imported_activities', type: 'upsert', payload: unlinked })
    return unlinked
  })
  const remove = <T extends { id: string; user_id: string }>(table: string, rows: T[], ids: string[]) => {
    const selected = new Set(ids)
    for (const id of selected) writes.push({ ownerID, table, type: 'delete', payload: { id, user_id: ownerID } })
    return rows.filter(row => row.user_id !== ownerID || !selected.has(row.id))
  }
  return { data: { ...current, imported_activities: imported,
    workout_logs: remove('workout_logs', current.workout_logs, plan.logIds),
    activity_logs: remove('activity_logs', current.activity_logs, plan.activityLogIds),
    workout_sessions: remove('workout_sessions', current.workout_sessions, plan.sessionIds),
  }, writes, result: plan.sessionIds }
}

/**
 * A day owns every completed workout recorded on it, regardless of whether
 * the current generated plan still contains the session's programme row.
 * That keeps regenerated plans from making old tracked receipts disappear and
 * gives Quick Log sessions the same first-class history as guided work.
 */
export function completedWorkoutHistoryForDate(
  data: Pick<AppData, 'profile' | 'settings' | 'program_days' | 'workout_sessions'>,
  date?: string,
  limit?: number,
): CompletedWorkoutHistoryItem[] {
  const ownerId = data.profile?.user_id ?? data.settings?.user_id ?? null
  const days = new Map(data.program_days.map((day) => [day.id, day]))

  const history = withoutReplays(data.workout_sessions)
    .filter((session) => (
      session.completed
      && (date == null || session.date === date)
      && (!ownerId || session.user_id === ownerId)
    ))
    .sort((left, right) => {
      const leftTime = left.completed_at ?? left.started_at ?? `${left.date}T00:00:00.000Z`
      const rightTime = right.completed_at ?? right.started_at ?? `${right.date}T00:00:00.000Z`
      return rightTime.localeCompare(leftTime) || right.id.localeCompare(left.id)
    })
    .map((session) => {
      const quickTitle = manualWorkoutTitle(session.notes)
      return {
        session,
        title: quickTitle ?? warmupReceipt(session.notes)?.title ?? days.get(session.program_day_id)?.name ?? 'Completed workout',
        isQuickLog: quickTitle != null,
      }
    })
  return limit == null ? history : history.slice(0, Math.max(0, limit))
}

/**
 * HealthKit workouts share the finished-workout timeline, but remain read-only
 * receipts. A rich HealthKit UUID distinguishes event-driven imports from old
 * XML activity summaries. Mirrored APEX workouts are omitted when their owned
 * session is already present, and the limit is applied only after both sources
 * have been merged chronologically.
 */
export function finishedWorkoutHistoryForDate(
  data: Pick<AppData, 'profile' | 'settings' | 'program_days' | 'workout_sessions' | 'workout_logs' | 'exercises' | 'imported_activities'>,
  date?: string,
  limit?: number,
): FinishedWorkoutHistoryItem[] {
  const ownerId = data.profile?.user_id ?? data.settings?.user_id ?? null
  const visibleExternal = visibleImportedActivitiesForOwner(data)
    .filter((activity) => (
      Boolean(activity.healthkit_workout_id)
    ))
  // A recording the shared rule pairs with a workout when read is that workout's, as a stored join is.
  const joined = ownerId ? withWatchPairs(visibleExternal, data, ownerId) : visibleExternal
  const linkedBySession = new Map<string, ImportedActivity[]>()
  for (const activity of joined) {
    const id = activity.apex_workout_session_id
    if (!id) continue
    const group = linkedBySession.get(id)
    if (group) group.push(activity)
    else linkedBySession.set(id, [activity])
  }
  const apex: FinishedWorkoutHistoryItem[] = completedWorkoutHistoryForDate(data, date).map((item) => {
    const linkedWearable = linkedWearableReceipt(linkedBySession.get(item.session.id))
    return {
      ...item,
      linkedWearable,
      kind: 'apex',
      id: item.session.id,
      // A workout without its own time is placed where its Watch recording says it was done.
      sortTime: (ownTime(item.session) ? null : linkedWearable?.ended_at)
        ?? item.session.completed_at ?? item.session.started_at ?? `${item.session.date}T00:00:00.000Z`,
    }
  })
  // A recording joined to a replayed receipt belongs to the workout listed in the replay's place.
  const visibleAPEXSessionIDs = new Set(data.workout_sessions
    .filter((session) => session.completed && (!ownerId || session.user_id === ownerId)).map((session) => session.id))
  const external: FinishedWorkoutHistoryItem[] = joined
    .filter((activity) => (
      (date == null || activity.date === date)
      && (activity.apex_workout_session_id == null
        || !visibleAPEXSessionIDs.has(activity.apex_workout_session_id))
    ))
    .map((activity) => ({
      kind: 'external',
      id: activity.id,
      activity,
      sortTime: activity.ended_at ?? activity.started_at ?? `${activity.date}T00:00:00.000Z`,
    }))

  const history = [...apex, ...external].sort((left, right) => (
    right.sortTime.localeCompare(left.sortTime) || right.id.localeCompare(left.id)
  ))
  return limit == null ? history : history.slice(0, Math.max(0, limit))
}

/** Keep the original rows for display and separation. Only the receipt carries combined measurements. */
function linkedWearableReceipt(recordings?: ImportedActivity[]): CompletedWorkoutHistoryItem['linkedWearable'] {
  if (!recordings?.length) return null
  const start = (row: ImportedActivity) => Date.parse(row.started_at ?? row.ended_at ?? row.date)
  const end = (row: ImportedActivity) => Date.parse(row.ended_at ?? '')
  recordings.sort((a, b) => start(a) - start(b) || a.id.localeCompare(b.id))
  const last = recordings.reduce((latest, row) => end(row) > end(latest) || !Number.isFinite(end(latest)) ? row : latest)
  return { ...recordings[0], ended_at: last.ended_at, ...recordingTotals(recordings), recordings }
}

/** Receipt editors and training previews use the same recorded totals as the finished-workout cards. */
export function linkedWearablesForDate(data: AppData, date: string) {
  const bySession = new Map<string, NonNullable<CompletedWorkoutHistoryItem['linkedWearable']>>()
  for (const item of finishedWorkoutHistoryForDate(data, date)) {
    if (item.kind === 'apex' && item.linkedWearable) bySession.set(item.session.id, item.linkedWearable)
  }
  return bySession
}

/**
 * Hiding is an APEX-owned preference update. It deliberately returns the full
 * imported row for upsert and never exposes an Apple Health deletion plan.
 */
export function externalWorkoutHidePlan(
  data: Pick<AppData, 'profile' | 'settings' | 'imported_activities'>,
  activityId: string,
  hiddenAt = new Date().toISOString(),
): ImportedActivity | null {
  const ownerId = data.profile?.user_id ?? data.settings?.user_id ?? null
  if (!ownerId) return null
  const activity = data.imported_activities.find((candidate) => (
    candidate.id === activityId
    && candidate.user_id === ownerId
    && Boolean(candidate.healthkit_workout_id)
    && candidate.hidden_at == null
  ))
  return activity ? { ...activity, hidden_at: hiddenAt } : null
}
