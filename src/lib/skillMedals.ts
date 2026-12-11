import { MOVEMENT_BY_ID } from '../data/movements.ts'
import { descriptorForExercise } from './exerciseLogging.ts'
import { finishedWorkouts } from './strengthProgress.ts'
import type { AppData } from './types'

/* Every skill and balance drill earns Bronze, Silver and Gold, worked out from the finished workouts each time they
   are read, as the iPhone's SkillMedals does. Nothing is stored, so a person who practised already holds what they
   earned. */

/** Bronze, Silver and Gold. */
export type MedalLevel = 1 | 2 | 3
export const MEDAL_LEVEL_NAMES = { 1: 'Bronze', 2: 'Silver', 3: 'Gold' } as const
export const MEDAL_NAMES = { 1: 'Bronze medal', 2: 'Silver medal', 3: 'Gold medal' } as const

export interface MedalDrill {
  movementId: string
  /** What Silver and Gold ask for: the longest single timed hold, or the days the drill was done. */
  measure: 'holdSeconds' | 'practiceDays'
  silver: number
  gold: number
  /** The catalogue's name. */
  name: string
}

const drill = (movementId: string, measure: MedalDrill['measure'], silver: number, gold: number): MedalDrill =>
  ({ movementId, measure, silver, gold, name: MOVEMENT_BY_ID.get(movementId)?.name ?? movementId })

/** The one table to adjust, the iPhone's. Bronze is the first time a drill is done, and a done tick without a time
    counts. Holds are in seconds of one hold; a one-sided hold is recorded as its weaker side. Other drills count days. */
export const MEDAL_DRILLS: readonly MedalDrill[] = [
  drill('l_sit', 'holdSeconds', 10, 30),
  drill('open_tuck_l_sit', 'holdSeconds', 20, 45),
  drill('straddle_l_sit', 'holdSeconds', 10, 20),
  drill('v_sit_hold', 'holdSeconds', 5, 15),
  drill('manna_progression_hold', 'holdSeconds', 5, 10),
  drill('wall_handstand_hold', 'holdSeconds', 30, 60),
  drill('crow_pose', 'holdSeconds', 15, 30),
  drill('planche_lean', 'holdSeconds', 20, 45),
  drill('tuck_planche_hold', 'holdSeconds', 10, 20),
  drill('front_lever_tuck_hold', 'holdSeconds', 10, 20),
  drill('front_lever_advanced_tuck', 'holdSeconds', 8, 15),
  drill('back_lever_tuck_hold', 'holdSeconds', 15, 30),
  drill('back_lever_full_hold', 'holdSeconds', 5, 15),
  drill('german_hang', 'holdSeconds', 30, 60),
  drill('human_flag_progression', 'holdSeconds', 5, 15),
  drill('muscle_up_practice', 'practiceDays', 6, 18),
  drill('planche_push_up', 'practiceDays', 6, 18),
  drill('one_arm_pull_up_assisted', 'practiceDays', 6, 18),
  drill('skin_the_cat', 'practiceDays', 6, 18),
  drill('turkish_get_up', 'practiceDays', 8, 24),
  drill('short_foot', 'practiceDays', 10, 30),
  drill('single_leg_stand', 'holdSeconds', 30, 60),
  drill('eyes_closed_balance', 'holdSeconds', 10, 30),
  drill('tandem_stance', 'holdSeconds', 30, 60),
  drill('airplane_balance', 'holdSeconds', 15, 30),
  drill('heel_toe_walk', 'practiceDays', 10, 30),
  drill('single_leg_reach', 'practiceDays', 8, 24),
  drill('single_leg_balance_reach', 'practiceDays', 8, 24),
  drill('step_down_control', 'practiceDays', 8, 24),
]

export const MEDAL_TOTAL = MEDAL_DRILLS.length * 3

/** Where one person stands on one drill. */
export interface MedalStanding {
  drill: MedalDrill
  level: MedalLevel | null
  /** The longest single timed hold; null until a hold is timed. */
  bestHoldSeconds: number | null
  practiceDays: number
}

/** The unlock nearest to done. */
export interface NextMedal {
  drill: MedalDrill
  level: MedalLevel
  /** Seconds or days still missing; null for a hold that has only ever been ticked as done. */
  missing: number | null
}

type MedalData = Pick<AppData, 'workout_sessions' | 'workout_logs' | 'exercises'>

const drillById = new Map(MEDAL_DRILLS.map((row) => [row.movementId, row]))

function standingsFrom(ownerId: string, finished: readonly { id: string; date: string }[], data: MedalData): MedalStanding[] {
  const dates = new Map<string, string>()
  for (const session of finished) if (!dates.has(session.id)) dates.set(session.id, session.date)
  const plannedUnit = new Map<string, string>()
  for (const exercise of data.exercises) {
    if (exercise.user_id === ownerId && !plannedUnit.has(exercise.id)) plannedUnit.set(exercise.id, exercise.rep_unit)
  }
  const days = new Map<string, Set<string>>()
  const holds = new Map<string, number>()
  for (const log of data.workout_logs) {
    if (log.user_id !== ownerId || log.skipped) continue
    const date = dates.get(log.session_id)
    const id = date && descriptorForExercise({ name: log.exercise_name, movement_id: log.movement_id }).movementId
    if (!date || !id || !drillById.has(id)) continue
    days.set(id, (days.get(id) ?? new Set()).add(date))
    // Early players saved a hold planned in seconds as its reps.
    const legacy = log.exercise_id && plannedUnit.get(log.exercise_id) === 'seconds' ? log.reps : null
    const seconds = log.duration_seconds ?? legacy
    if (seconds != null && seconds > 0) holds.set(id, Math.max(holds.get(id) ?? 0, seconds))
  }
  return MEDAL_DRILLS.map((row) => {
    const practiceDays = days.get(row.movementId)?.size ?? 0
    const bestHoldSeconds = holds.get(row.movementId) ?? null
    const measured = row.measure === 'holdSeconds' ? bestHoldSeconds ?? 0 : practiceDays
    const level: MedalLevel | null = practiceDays === 0 ? null : measured >= row.gold ? 3 : measured >= row.silver ? 2 : 1
    return { drill: row, level, bestHoldSeconds, practiceDays }
  })
}

/** One standing per drill, in the table's order. */
export function medalStandings(ownerId: string | null | undefined, data: MedalData): MedalStanding[] {
  return ownerId ? standingsFrom(ownerId, finishedWorkouts(ownerId, data.workout_sessions), data) : standingsFrom('', [], data)
}

export function medalsEarned(standings: readonly MedalStanding[]): number {
  return standings.reduce((sum, standing) => sum + (standing.level ?? 0), 0)
}

/** Among drills already started, the next level closest to done. A hold never timed counts as not begun, because
    its seconds are unknown. Ties go to more days practised, then to the drill earlier in the table. */
export function nextMedal(standings: readonly MedalStanding[]): NextMedal | null {
  let best: { next: NextMedal; ratio: number; days: number } | null = null
  for (const standing of standings) {
    if (standing.level == null || standing.level === 3) continue
    const level = (standing.level + 1) as MedalLevel
    const needed = level === 2 ? standing.drill.silver : standing.drill.gold
    const have = standing.drill.measure === 'holdSeconds' ? standing.bestHoldSeconds : standing.practiceDays
    const ratio = (have ?? 0) / needed
    if (!best || ratio > best.ratio || (ratio === best.ratio && standing.practiceDays > best.days)) {
      best = { next: { drill: standing.drill, level, missing: have == null ? null : needed - have }, ratio, days: standing.practiceDays }
    }
  }
  return best?.next ?? null
}

/** The drills a finished workout raised, each at the level it reached. A workout that only repeats what other
    workouts already earned raises nothing, and a replayed receipt raises nothing. */
export function medalsRaisedBy(sessionId: string, ownerId: string | null | undefined, data: MedalData): MedalStanding[] {
  if (!ownerId) return []
  const finished = finishedWorkouts(ownerId, data.workout_sessions)
  if (!finished.some((session) => session.id === sessionId)) return []
  const before = standingsFrom(ownerId, finished.filter((session) => session.id !== sessionId), data)
  return standingsFrom(ownerId, finished, data).filter((standing, index) => (standing.level ?? 0) > (before[index].level ?? 0))
}

/** Fills `%@` and `%d` in order, or `%1$@` by position, as a translated sentence may reorder them. */
export function formatCopy(template: string, ...values: Array<string | number>): string {
  let index = 0
  return template.replace(/%(?:(\d)\$)?[@d]/g, (_, position?: string) => String(values[position ? Number(position) - 1 : index++]))
}

/** The next step in the words a coach would use, with the missing amount in the drill's own unit. */
export function nextMedalStep(next: NextMedal, translate: (text: string) => string): string {
  const level = translate(MEDAL_LEVEL_NAMES[next.level])
  const name = next.drill.name
  // The amount is one piece so a line never breaks between a figure and its unit.
  const amount = (text: string) => text.replaceAll(' ', '\u00A0')
  if (next.drill.measure === 'holdSeconds' && next.missing == null) {
    const needed = next.level === 2 ? next.drill.silver : next.drill.gold
    return formatCopy(translate('Time your next %@. %@ starts at %@.'), name, level, amount(formatCopy(translate('%d seconds'), needed)))
  }
  const count = next.missing ?? 0
  if (next.drill.measure === 'holdSeconds') {
    const missing = count === 1 ? translate('1 more second') : formatCopy(translate('%d more seconds'), count)
    return formatCopy(translate('%@ on your %@ for %@'), amount(missing), name, level)
  }
  const missing = count === 1 ? translate('1 more day') : formatCopy(translate('%d more days'), count)
  return formatCopy(translate('%@ of %@ for %@'), amount(missing), name, level)
}
