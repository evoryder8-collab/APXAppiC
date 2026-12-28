import { plannedTime } from './effortTime.ts'
import { manualWorkoutTitle } from './manualWorkout.ts'
import { guidedSessionId } from './workoutSession.ts'
import type { PlannedDay } from './plan.ts'
import type { WorkoutSession } from './types.ts'

export interface DailyGuidedSession {
  plan: PlannedDay
  completedSessionID?: string
  resumeLite?: boolean
  status: 'Start' | 'Continue' | 'Completed'
}

/** What one set asks for: "8–12 reps", "3 min", "Max". */
export function targetText(
  exercise: { rep_min: number; rep_max: number; rep_unit: string }, translate: (key: string) => string = (key) => key,
): string {
  if (exercise.rep_unit === 'check') return translate('Complete')
  if (exercise.rep_unit === 'max') return translate('Max')
  const time = plannedTime(exercise)
  if (time) return translate(time)
  const range = exercise.rep_min === exercise.rep_max ? `${exercise.rep_min}` : `${exercise.rep_min}–${exercise.rep_max}`
  return `${range} ${translate(exercise.rep_unit)}`
}

/** Describes the resolved player prescription without guessing time or work. */
export function guidedSessionPreview(plan: PlannedDay, translate: (key: string) => string = (key) => key) {
  return {
    exerciseCount: plan.exercises.length,
    plannedSets: plan.exercises.reduce((sum, exercise) => sum + exercise.planned_sets, 0),
    exercises: plan.exercises.map((exercise) => ({
      id: exercise.id, name: exercise.name, movement_id: exercise.movement_id, optional: exercise.optional,
      prescription: `${exercise.planned_sets} × ${targetText(exercise, translate)}${exercise.per_side ? ` · ${translate('per side')}` : ''}`,
    })),
  }
}

/** Receives the active programme's resolved plans, never all weekday matches. */
export function dailyGuidedSessions(
  plans: PlannedDay[], sessions: WorkoutSession[], ownerID: string | undefined, date: string,
  resumableModes: ReadonlyMap<string, boolean> = new Map(),
): DailyGuidedSession[] {
  if (!ownerID) return []
  const seen = new Set<string>()
  return plans.flatMap((plan) => {
    const day = plan.programDay
    if (!day || day.user_id !== ownerID || day.is_active === false || seen.has(day.id)
      || !plan.exercises.some((exercise) => exercise.user_id === ownerID && exercise.program_day_id === day.id)) return []
    seen.add(day.id)
    const completed = sessions.filter((session) => session.user_id === ownerID && session.date === date
      && session.program_day_id === day.id && session.completed && manualWorkoutTitle(session.notes) == null)
      .sort((left, right) => (right.completed_at ?? right.started_at ?? '').localeCompare(left.completed_at ?? left.started_at ?? '')
        || right.id.localeCompare(left.id))[0]
    const resumeLite = completed ? undefined : resumableModes.get(day.id)
    return [{ plan, completedSessionID: completed?.id, resumeLite,
      status: completed ? 'Completed' as const : resumeLite != null ? 'Continue' as const : 'Start' as const }]
  })
}

export interface WorkoutDraftIdentity {
  ownerId: string
  slug: string
  date: string
  lite: boolean
  programDayId?: string
  exerciseIds: string[]
}

function draftScope(identity: Omit<WorkoutDraftIdentity, 'exerciseIds'>): string {
  return `${identity.ownerId}.${identity.slug}.${identity.date}.${identity.programDayId ?? 'default'}.${identity.lite ? 'lite' : 'full'}`
}

export function guidedPlayerDraftKey(identity: Omit<WorkoutDraftIdentity, 'exerciseIds'>): string {
  return `apex.player.v2.${draftScope(identity)}`
}

/** The pages before version 2 take every number in a draft as a set that was done, so they must not find a newer one. */
export function trackedSessionDraftKey(identity: Omit<WorkoutDraftIdentity, 'exerciseIds'>, version: 1 | 2 = 2): string {
  return `apex.tracked.v${version}.${draftScope(identity)}`
}

export function workoutDraftMatches(value: unknown, identity: WorkoutDraftIdentity): boolean {
  if (!value || typeof value !== 'object') return false
  const draft = value as Record<string, unknown>
  return draft.ownerId === identity.ownerId && draft.slug === identity.slug && draft.date === identity.date
    && draft.lite === identity.lite && draft.programDayId === identity.programDayId
    && Array.isArray(draft.exerciseIds) && draft.exerciseIds.length === identity.exerciseIds.length
    && draft.exerciseIds.every((id, index) => id === identity.exerciseIds[index])
}

export function guidedPlayerDraftMatches(value: unknown, identity: WorkoutDraftIdentity): boolean {
  if (!workoutDraftMatches(value, identity)) return false
  const draft = value as Record<string, unknown>
  return typeof draft.idx === 'number' && Number.isInteger(draft.idx) && draft.idx >= 0
    && typeof draft.elapsed === 'number' && Number.isFinite(draft.elapsed) && draft.elapsed >= 0
    && typeof draft.paused === 'boolean'
}

/** A draft whose workout is already saved under its start is finished: restoring it would save that workout again. */
export function guidedPlayerDraftSaved(
  draft: { ownerId: string; programDayId?: string; startedAt?: string },
  sessions: readonly WorkoutSession[],
): boolean {
  const started = Date.parse(draft.startedAt ?? '')
  const id = draft.programDayId && draft.startedAt && guidedSessionId(draft.ownerId, draft.programDayId, draft.startedAt)
  return Number.isFinite(started) && sessions.some((session) => session.completed && session.user_id === draft.ownerId
    && session.program_day_id === draft.programDayId && (session.id === id || Date.parse(session.started_at ?? '') === started))
}
