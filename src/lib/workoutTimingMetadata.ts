import { activityLogId } from './ids.ts'
import type { WorkoutSession } from './types.ts'

const TIMING_LINE = /\nFITR_WORKOUT_TIMING_V1\|(\d{4}-\d{2}-\d{2})(?=\n|$)/g
const REPLAY_LINE = /\nFITR_WORKOUT_TIMING_V1\|replay=([\w-]+)(?=\n|$)/

export function isWorkoutDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false
  const instant = new Date(`${value}T12:00:00.000Z`)
  return Number.isFinite(instant.getTime()) && instant.toISOString().slice(0, 10) === value
}

/** A future prescription can be trained now, but a completion always belongs to a performed day. */
export function performedWorkoutDay(requested: string, today: string): string {
  return isWorkoutDate(requested) && requested <= today ? requested : today
}

/** A timed, set-free recovery receipt uses the active countdown, excluding pauses. */
export function warmupReceipt(notes: string): { title: string; seconds: number } | null {
  const match = /^FITR_WARMUP_V1\|(walk|warmup)\|(\d+)(?:\n|$)/.exec(notes)
  if (!match) return null
  const seconds = Number(match[2])
  return Number.isSafeInteger(seconds) && seconds > 0 ? { title: match[1] === 'walk' ? 'Walking' : 'Warm-up', seconds } : null
}

export function workoutTimingMetadataDate(notes: string): string | null {
  for (const match of notes.matchAll(TIMING_LINE)) if (isWorkoutDate(match[1])) return match[1]
  return null
}

export function withoutWorkoutTimingMetadata(notes: string): string {
  return notes.replace(REPLAY_LINE, '').replace(TIMING_LINE, (line, date: string) => isWorkoutDate(date) ? '' : line)
}

/** Keep the visible receipt when a correction ties the finish times or removes the shared start. */
export function replayReceiptId(notes?: string): string | undefined {
  return notes?.match(REPLAY_LINE)?.[1]
}

export function withWorkoutTimingMetadata(notes: string, originalDate: string, receiptId?: string): string {
  const replay = receiptId ? `\nFITR_WORKOUT_TIMING_V1|replay=${receiptId}` : ''
  return `${withoutWorkoutTimingMetadata(notes)}${replay}\nFITR_WORKOUT_TIMING_V1|${workoutTimingMetadataDate(notes) ?? originalDate}`
}

export function workoutGeneratedActivityIDs(session: Pick<WorkoutSession, 'id' | 'user_id' | 'date' | 'notes'>): string[] {
  const originalDate = workoutTimingMetadataDate(session.notes) ?? session.date
  return ['', ':focus-t25'].map((suffix) => activityLogId(originalDate, session.user_id, `workout:${session.id}${suffix}`))
}
