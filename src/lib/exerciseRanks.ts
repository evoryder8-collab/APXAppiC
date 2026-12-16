import rules from '../../ios/APEXNative/APEX/Resources/exercise-ranks.json' with { type: 'json' }
import { EXERCISE_CATALOG } from '../data/exerciseCatalog.ts'
import { CHAPTER_TWO, MEDAL_DRILLS, questInput } from './skillMedals.ts'
import { finishedWorkouts } from './strengthProgress.ts'
import type { AppData, Profile, WorkoutLog, WorkoutSession } from './types'

type Receipts = Pick<AppData, 'workout_sessions' | 'workout_logs'> & {
  profile?: Pick<Profile, 'user_id' | 'sex'> | null
}
type Owner = string | null | undefined
export const rankNames = rules.rankNames
export interface ExerciseRank {
  track: typeof rules.tracks[number]
  tier: number
  value: number
  earnedOn: string[]
  practiceDates: string[]
  bestRepsByDay: ReadonlyMap<string, number>
  previousTier?: number
}
export interface PracticeArea { id: string; name: string; days: number }

const key = (s: string) => s.toLowerCase().replace(/[^a-z0-9]/g, '')
const names = new Map<string, string>()
const tracks = new Map<string, number>()
for (const item of EXERCISE_CATALOG) {
  names.set(key(item.name), item.movementID)
}
rules.tracks.forEach((track, index) => {
  for (const id of track.movements) tracks.set(id, index)
  for (const label of [...track.movements, ...track.aliases]) {
    const id = tracks.has(label) ? label : track.id
    names.set(key(label), id)
    names.set(key(label + 's'), id)
  }
})

// Only use exact legacy names if the receipt has no ID. A broad search for
// "pull-up" would award a full pull-up for a scapular or assisted drill.
function movement(log: WorkoutLog) {
  return log.movement_id?.trim() || names.get(key(log.exercise_name)) || ''
}

function standings(owner: Owner, finished: WorkoutSession[], data: Receipts): ExerciseRank[] {
  const dates = new Map(finished.map(s => [s.id, s.date]))
  const best = rules.tracks.map(() => new Map<string, number>())
  for (const log of data.workout_logs) {
    if (log.user_id !== owner || log.skipped || !log.reps || log.reps < 1 || (log.weight_kg ?? 0) < 0) continue
    const day = dates.get(log.session_id)
    if (!day) continue
    const index = tracks.get(movement(log))
    if (index == null || /\b(assisted|assistance|negative|incline|knees?|scapular|eccentric)\b/i.test(log.exercise_name)) continue
    best[index].set(day, Math.max(log.reps, best[index].get(day) ?? 0))
  }
  const useMaleGoals = data.profile?.user_id === owner && data.profile?.sex === 'male'
  return rules.tracks.map((rule, index) => {
    const track = useMaleGoals && rule.maleGoals ? { ...rule, goals: rule.maleGoals } : rule
    let value = 0
    const earnedOn: string[] = []
    const practiceDates = [...best[index].keys()].sort()
    for (const day of practiceDates) {
      value = track.days ? value + 1 : Math.max(value, best[index].get(day)!)
      while (earnedOn.length < track.goals.length && value >= track.goals[earnedOn.length]) earnedOn.push(day)
    }
    return { track, value, practiceDates, bestRepsByDay: best[index], earnedOn, tier: earnedOn.length }
  })
}

export function exerciseRanks(owner: Owner, data: Receipts) {
  return standings(owner, owner ? finishedWorkouts(owner, data.workout_sessions) : [], data)
}

export function ranksRaisedBy(id: string, owner: Owner, data: Receipts) {
  const finished = finishedWorkouts(owner, data.workout_sessions)
  if (!owner || !finished.some(s => s.id === id)) return []
  const before = standings(owner, finished.filter(s => s.id !== id), data)
  return standings(owner, finished, data).flatMap((row, i) =>
    row.tier > before[i].tier ? [{ ...row, previousTier: before[i].tier }] : [])
}

// One primary area per exercise. Specific skills take precedence over the
// catalog's broad category. A day counts once regardless of set volume.
const practiceIDs = new Set([...MEDAL_DRILLS, ...CHAPTER_TWO]
  .filter(drill => questInput(drill) === 'practice').map(drill => drill.movementId))
const areas = new Map<string, number>()
const strength = rules.qualities.findIndex(q => q.name === 'Strength')
for (const item of EXERCISE_CATALOG) {
  const index = rules.qualities.findIndex(q => q.name.toLowerCase() === item.category)
  if (index >= 0) areas.set(item.movementID, index)
  else if (item.categories.includes('strength')) areas.set(item.movementID, strength)
}
rules.qualities.forEach((area, index) => {
  for (const id of [area.id, ...area.related]) areas.set(id, index)
})

export function trainingMix(owner: Owner, data: Receipts, today: string): PracticeArea[] {
  const start = new Date(today + 'T00:00:00Z')
  start.setUTCDate(start.getUTCDate() - 27)
  const first = start.toISOString().slice(0, 10)
  const days = rules.qualities.map(() => new Set<string>())
  const dates = new Map(finishedWorkouts(owner, data.workout_sessions).map(s => [s.id, s.date]))
  for (const log of data.workout_logs) {
    if (!owner || log.user_id !== owner || log.skipped) continue
    const date = dates.get(log.session_id)
    if (!date || date < first || date > today) continue
    const id = movement(log)
    if (!practiceIDs.has(id) && ![log.reps, log.duration_seconds, log.contacts, log.distance_meters, log.rounds, log.work_seconds].some(n => n && n > 0)) continue
    const index = areas.get(id)
    if (index != null) days[index].add(date)
  }
  const mix = rules.qualities.map(({id, name}, i) => ({id, name, days: days[i].size}))
  // Break ties among equally practiced areas with a complementary movement.
  const cardio = mix.find(area => area.id === 'marching_in_place')?.days ?? 0
  const lifting = mix[strength].days
  const prefer = cardio > lifting ? 'bodyweight_squat' : lifting > cardio ? 'cat_cow' : 'single_leg_stand'
  return mix.sort((a, b) => a.days - b.days || Number(b.id === prefer) - Number(a.id === prefer))
}
