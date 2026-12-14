import { EXERCISE_CATALOG } from '../data/exerciseCatalog.ts'
import { descriptorForExercise } from './exerciseLogging.ts'
import { exerciseRanks, type ExerciseRank } from './exerciseRanks.ts'
import { stageManualWorkoutSave } from './manualWorkoutSave.ts'
import { timeZoneFromSettings, zonedClock } from './mealTiming.ts'
import { testReps } from './rankTest.ts'
import { medalStandings, nextMedal, type MedalStanding, type MedalDrill, type MedalLevel } from './skillMedals.ts'
import type { AppData } from './types.ts'

// Compare local calendar keys. A second chapter or a different push-up grip still fills one slot.
export function weeklyQuest(rows: MedalStanding[], ranks: ExerciseRank[], today: string) {
  function monday(day: string) {
    const date = new Date(day + 'T00:00:00Z')
    if (!Number.isFinite(date.valueOf())) return ''
    date.setUTCDate(date.getUTCDate() - (date.getUTCDay() + 6) % 7)
    return date.toISOString().slice(0, 10)
  }
  const events = [...rows, ...ranks].flatMap(row => {
    const id = 'track' in row ? row.track.id : row.drill.movementId
    const name = 'track' in row ? row.track.name : row.drill.name
    return row.practiceDates.filter(day => day <= today).map(day => ({day, id, name}))
  })
  const weeks = new Map<string, Map<string,string>>()
  const trophies: {date:string; names:string[]}[] = []
  for (const event of events.sort((a,b) => a.day.localeCompare(b.day) || a.id.localeCompare(b.id))) {
    const key = monday(event.day)
    if (!key) continue
    const ids = weeks.get(key) ?? new Map<string,string>()
    if (ids.has(event.id)) continue
    ids.set(event.id, event.name)
    weeks.set(key, ids)
    if (ids.size === 3) trophies.push({date:event.day, names:[...ids.values()]})
  }
  const thisWeek = weeks.get(monday(today))
  return {current:new Set(thisWeek?.keys()), currentNames:[...(thisWeek?.values() ?? [])].slice(0, 3), trophies:trophies.reverse()}
}

export function questChoices(rows: MedalStanding[], week: Set<string>) {
  const open = rows.filter(row => row.level !== 3)
  const fresh = open.filter(row => !week.has(row.drill.movementId))
  const pool = fresh.length && week.size < 3 ? fresh : open
  const closest = nextMedal(pool)?.drill.movementId
  const order = [closest,'single_leg_stand','heel_toe_walk','tandem_stance','step_down_control','plank','cat_cow','dead_bug']
  const score = (row: MedalStanding) => {
    const index = order.indexOf(row.drill.movementId)
    return index < 0 ? order.length : index
  }
  return pool.sort((a,b) => score(a) - score(b))
}

export function questInput(drill: MedalDrill) {
  if (drill.measure === 'holdSeconds') return 'seconds'
  const fields = descriptorForExercise({name:drill.name, movement_id:drill.movementId}).fields
  return fields.includes('reps') ? 'reps' : 'practice'
}

export interface QuestResult {
  row: MedalStanding
  gained: MedalLevel[]
  record: boolean
  repeatedDay: boolean
  unlocked: boolean
  week: Set<string>
}

export interface QuestAttempt {
  sessionID: string
  id: string
  chapter: number
  value: number | null
  title: string
}

export function stageQuest(current: AppData, input: QuestAttempt & {ownerID: string; now: Date}) {
  const { ownerID, id, value, now } = input
  const rows = medalStandings(ownerID, current)
  const index = rows.findIndex(row => row.drill.movementId === id && (row.drill.bronze ? 2 : 1) === input.chapter)
  const before = rows[index]
  const exercise = EXERCISE_CATALOG.find(item => item.movementID === id)
  if (!exercise || !before) throw new Error('Quest unavailable')
  const kind = questInput(before.drill)
  if (kind === 'practice' ? value !== null : !value || testReps(String(value)) !== value) throw new Error('Invalid effort')
  const date = zonedClock(now, timeZoneFromSettings(current.settings)).date
  const plan = stageManualWorkoutSave(current, {
    ...input, date, editing: false,
    exercises: [{id, catalogId:exercise.id, canonicalName:exercise.name, movementId:id, treadmill:null,
      sets:[{id:'1', reps:kind === 'reps' ? value : null, weightKg:null, durationSeconds:kind === 'seconds' ? value : null}]}],
  })
  const after = medalStandings(ownerID, plan.data)
  const row = after[index]
  if (!row?.practiceDates.includes(date)) throw new Error('Quest was not credited')
  const result: QuestResult = {
    row, gained: ([1,2,3] as const).filter(tier => tier > (before.level ?? 0) && tier <= (row.level ?? 0)),
    record: kind === 'seconds' && (row.bestHoldSeconds ?? 0) > (before.bestHoldSeconds ?? 0),
    repeatedDay: kind !== 'seconds' && before.practiceDates.includes(date),
    unlocked: after.length > rows.length,
    week: weeklyQuest(after, exerciseRanks(ownerID, plan.data), date).current,
  }
  return {...plan, result}
}
