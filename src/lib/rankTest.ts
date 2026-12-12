import { EXERCISE_CATALOG } from '../data/exerciseCatalog.ts'
import { exerciseRanks, type ExerciseRank } from './exerciseRanks.ts'
import { stageManualWorkoutSave } from './manualWorkoutSave.ts'
import { timeZoneFromSettings, zonedClock } from './mealTiming.ts'
import type { AppData } from './types.ts'

export function testReps(raw: string) {
  return /^[0-9]{1,4}$/.test(raw) && Number(raw) > 0 ? Number(raw) : null
}

export interface RankResult {
  row: ExerciseRank
  record: boolean
  promotions: number[]
}

export function stageRankTest(current: AppData, input: {
  ownerID: string; sessionID: string; id: string; reps: number; title: string; now: Date
}) {
  const { ownerID, id, reps, now } = input
  const exercise = EXERCISE_CATALOG.find(item => item.movementID === id)
  const before = exerciseRanks(ownerID, current).find(row => row.track.movements.includes(id))
  if (!exercise || !before || testReps(String(reps)) !== reps) throw new Error('Invalid challenge set')
  const date = zonedClock(now, timeZoneFromSettings(current.settings)).date
  const plan = stageManualWorkoutSave(current, {
    ...input, date, editing: false,
    exercises: [{id, catalogId:exercise.id, canonicalName:exercise.name, movementId:id, treadmill:null,
      sets:[{id:'1', reps, weightKg:before.track.days ? null : 0}]}],
  })
  const row = exerciseRanks(ownerID, plan.data).find(r => r.track.id === before.track.id)!
  const result: RankResult = {
    row, record: !row.track.days && row.value > before.value,
    promotions: row.earnedOn.map((_, i) => i + 1).slice(before.tier),
  }
  return {...plan, result}
}
