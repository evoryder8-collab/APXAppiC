import type { AppData, Exercise, JointCheckin, Profile, RepUnit, WorkoutLog, WorkoutSession } from './types'
import pushUpGuide from '../../shared/push-up-load-guide.json' with { type: 'json' }
import frequencyFamilies from '../../shared/exercise-frequency-families.json' with { type: 'json' }
import { MOVEMENTS } from '../data/movements.ts'
import { catalogExerciseByName, dumbbellsPerRep, oneDumbbellBase, pairedHingeName } from '../data/exerciseCatalog.ts'
import { descriptorForExercise, isValidExerciseFacts } from './exerciseLogging.ts'
import { MANUAL_WORKOUT_PREFIX, parseTreadmillLog } from './manualWorkout.ts'
import { replayReceiptId } from './workoutTimingMetadata.ts'
import { isFocusT25Name } from './focusT25.ts'
import { bespokeProtocolFor } from './profilePolicy.ts'
import type { IntroLanguage } from './introLanguage.ts'
import { romanianJoint } from './translations.ts'

export type JointRegion = 'arms' | 'core' | 'legs'
export type DeloadState = 'clear' | 'watch' | 'regional_deload' | 'whole_deload' | 'stop_and_review'

export interface StrengthPoint {
  sessionId: string
  date: string
  topWeight: number
  topSetName?: string
  topReps: number | null
  estimated1rm: number
  volume: number
  setWeights: Record<number, number>
}

export interface ExerciseStrengthSeries {
  key: string
  exerciseId: string | null
  name: string
  points: StrengthPoint[]
}

export type StrengthRegion = 'lower' | 'upper' | 'core' | 'other'

export interface RecordedWork {
  sets: number
  recordedReps: number | null
  liftedKg: number | null
  loadedReps: number
  missingReps: boolean
  missingVolume: boolean
  /** A total counted both sides of a set typed per side. */
  repsBeyondTyped: boolean
  /** A total counted every dumbbell or both sides, so it is more than typed load × typed reps. */
  volumeBeyondTyped: boolean
}

function emptyWork(): RecordedWork {
  return { sets: 0, recordedReps: null, liftedKg: null, loadedReps: 0, missingReps: false, missingVolume: false,
    repsBeyondTyped: false, volumeBeyondTyped: false }
}

function accumulateWork(total: RecordedWork, work: RecordedWork) {
  total.sets += work.sets
  if (work.recordedReps != null) total.recordedReps = (total.recordedReps ?? 0) + work.recordedReps
  if (work.liftedKg != null) total.liftedKg = (total.liftedKg ?? 0) + work.liftedKg
  total.loadedReps += work.loadedReps
  total.missingReps ||= work.missingReps
  total.missingVolume ||= work.missingVolume
  total.repsBeyondTyped ||= work.repsBeyondTyped
  total.volumeBeyondTyped ||= work.volumeBeyondTyped
}

export function totalRecordedWork(rows: ReadonlyArray<{ work: RecordedWork }>): RecordedWork {
  const total = emptyWork()
  for (const row of rows) accumulateWork(total, row.work)
  return total
}

export interface WorkoutReceiptSummary {
  volumeKg: number
  /** A loaded set saved without its load or reps makes the volume a lower bound. */
  partialVolume: boolean
  /** No recorded load and a blank one: the volume is unknown, not 0 kg. */
  volumeUnknown: boolean
  /** The volume counted every dumbbell or both sides: "Each dumbbell and each side counts." */
  volumeBeyondTyped: boolean
  /** Push-up work estimated from the day's body weight, beside the loaded volume and never in it. */
  bodyweightWorkKg: number | null
  bodyweightReps: number
  sets: number
  movements: number
}

/** A finished workout's receipt reads the totals Insights and the report read. */
export function workoutReceiptSummary(session: WorkoutSession, logs: readonly WorkoutLog[], exercises: Exercise[] = [],
  bodyKg: number | null = null): WorkoutReceiptSummary {
  const history = { profile: { user_id: session.user_id }, exercises,
    workout_sessions: [session], workout_logs: logs.filter((log) => !isFocusT25Name(log.exercise_name)) }
  const work = totalRecordedWork(buildExerciseFamilies(history))
  const pushUps = pushUpBodyweightWork(history, () => bodyKg)
  return {
    bodyweightWorkKg: bodyKg != null && pushUps.reps > 0 ? pushUps.kg : null,
    bodyweightReps: pushUps.reps,
    volumeKg: work.liftedKg ?? 0,
    partialVolume: work.missingVolume,
    volumeUnknown: work.liftedKg == null && work.missingVolume,
    volumeBeyondTyped: work.volumeBeyondTyped,
    sets: work.sets,
    // Conditioning counts as a movement; one with every set marked not completed was not performed.
    movements: new Set(logs.filter((log) => !log.skipped).map((log) => log.exercise_name)).size,
  }
}

interface SessionWork {
  sessionId: string
  date: string
  work: RecordedWork
  /** The session's working load: its heaviest set with a recorded load, 0 kg included. */
  heaviestSet?: { kg: number; reps: number | null }
}

/** One session's working load: its heaviest recorded set. */
export interface WorkingLoad {
  sessionId: string
  date: string
  kg: number
  reps: number | null
}

/** The record among working loads: the heaviest, then the most reps at it; the earliest wins an exact tie. */
export function recordIndex(loads: ReadonlyArray<{ kg: number; reps: number | null }>): number | null {
  let best: number | null = null
  loads.forEach((load, index) => {
    const peak = best == null ? null : loads[best]
    if (!peak || load.kg > peak.kg || (load.kg === peak.kg && (load.reps ?? 0) > (peak.reps ?? 0))) best = index
  })
  return best
}

/** Each session's working load, oldest first: the one series the screen and the report read First, Latest, Best
    and Change from. A session logged at 0 kg counts; the series is empty until one carries a load. */
export function workingLoads(variant: { sessions?: readonly SessionWork[] }): WorkingLoad[] {
  const loads = (variant.sessions ?? []).flatMap(({ sessionId, date, heaviestSet }) => heaviestSet ? [{ sessionId, date, ...heaviestSet }] : [])
  return loads.some((load) => load.kg > 0) ? loads : []
}

export interface RankedExerciseHistory extends ExerciseStrengthSeries {
  sessions: SessionWork[]
  region: StrengthRegion
  work: RecordedWork
  sessionCount: number
  lastPerformedDate: string
}

export interface ExerciseFrequencyFamily {
  key: string
  name: string
  region: StrengthRegion
  work: RecordedWork
  sessionCount: number
  lastPerformedDate: string
  variants: RankedExerciseHistory[]
  sessions: SessionWork[]
}

export function exerciseChartTitle(family: { key?: string; name: string }, name: string, translate: (text: string) => string) {
  const variant = translate(name)
  if (oneDumbbellBase(name) || pairedHingeName(name) !== name) return { title: variant, subtitle: '' }
  const title = family.key?.startsWith('family:') ? translate(family.name) : variant
  const equipmentLabels: Record<string, string> = { dumbbell: 'With Dumbbells', barbell: 'With a Barbell', kettlebell: 'With a Kettlebell' }
  const equipment = name.trim().match(/^(?:weighted )?(dumbbell|barbell|kettlebell) (.+)$/i)
  if (family.key?.startsWith('family:') && equipment && [family.name.toLowerCase(), family.name.toLowerCase() + 's'].includes(equipment[2].toLowerCase())) {
    return { title, subtitle: translate(equipmentLabels[equipment[1].toLowerCase()]) }
  }
  const folded = variant.trim().toLocaleLowerCase()
  const familyName = title.trim().toLocaleLowerCase()
  if (folded === familyName) return { title, subtitle: '' }
  for (const suffix of [' ' + familyName, ' ' + familyName + 's']) {
    if (folded.endsWith(suffix)) return { title, subtitle: variant.trim().slice(0, -suffix.length).trim() }
  }
  return { title, subtitle: variant }
}

const familyByMovement = new Map(frequencyFamilies.flatMap(family => family.movementIDs.map(id => [id, family] as const)))
const familyAlias = (name: string) => name.toLowerCase().replace(/[^a-z0-9]/g, '')
const equivalentMovementByLabel = new Map(frequencyFamilies.flatMap(family =>
  Object.entries(family.equivalentLabels ?? {}).flatMap(([id, labels]) => labels.map(label => [label.toLowerCase(), id] as const))))
const familyByAlias = new Map(frequencyFamilies.flatMap(family => family.aliases.map(name => [familyAlias(name), family] as const)))

function frequencyOrder(a: Pick<RankedExerciseHistory, 'key' | 'name' | 'sessionCount' | 'lastPerformedDate'>, b: typeof a) {
  return b.sessionCount - a.sessionCount || b.lastPerformedDate.localeCompare(a.lastPerformedDate)
    || a.name.localeCompare(b.name, 'en') || a.key.localeCompare(b.key, 'en')
}

export interface SessionStrengthInsight {
  key: string
  name: string
  current: StrengthPoint
  previous: StrengthPoint | null
  reference: StrengthPoint | null
  daysCompared: number | null
  loadDelta: number | null
  estimated1rmDelta: number | null
}

export interface JointAssessment {
  state: DeloadState
  affected: JointRegion[]
  average: number
  highest: number
  rising: JointRegion[]
}

const movementsById = new Map(MOVEMENTS.map((movement) => [movement.id, movement]))
const lowerMuscles = new Set(['adductors', 'ankle_stabilisers', 'calves', 'foot_intrinsics', 'glute_medius', 'glutes', 'hamstrings', 'hip_flexors', 'hips', 'quadriceps', 'soleus', 'tibialis'])
const upperMuscles = new Set(['biceps', 'chest', 'deep_neck_flexors', 'forearms', 'front_delts', 'lats', 'lower_traps', 'mid_traps', 'neck', 'rear_delts', 'rotator_cuff', 'side_delts', 'traps', 'triceps', 'upper_back'])
const coreMuscles = new Set(['core', 'erectors', 'obliques', 'spinal_erectors'])

function strengthRegion(primary = ''): StrengthRegion {
  if (lowerMuscles.has(primary)) return 'lower'
  if (upperMuscles.has(primary)) return 'upper'
  if (coreMuscles.has(primary)) return 'core'
  return 'other'
}

const levelPushUps = new Set(pushUpGuide.floorNames.map(familyAlias))
const alternativePushUps = new Set(pushUpGuide.floorReferenceNames.map(familyAlias))
const elevatedPushUps = new Set(pushUpGuide.feetElevatedNames.map(familyAlias))
const narrowPushUps = new Set(pushUpGuide.narrowGripNames.map(familyAlias))

export type PushUpSetup = 'floor' | 'alternative' | 'elevated' | 'narrow'
function pushUpSetup(name: string, movementID: string | null | undefined): PushUpSetup | undefined {
  const label = familyAlias(name)
  if (narrowPushUps.has(label) && (!movementID || pushUpGuide.narrowGripMovementIDs.includes(movementID))) return 'narrow'
  if (elevatedPushUps.has(label) && (!movementID || pushUpGuide.feetElevatedMovementIDs.includes(movementID))) return 'elevated'
  if (movementID && !pushUpGuide.floorMovementIDs.includes(movementID)) return
  if (alternativePushUps.has(label)) return 'alternative'
  if (levelPushUps.has(label)) return 'floor'
}

function historyMovement(name: string, movementId: string | null) {
  const single = oneDumbbellBase(name)
  const equivalentId = equivalentMovementByLabel.get(name.trim().toLowerCase().replace(/\s+/g, ' '))
  let descriptor = descriptorForExercise({ name, movement_id: movementId ?? equivalentId })
  if (!descriptor.movementId) {
    const catalog = catalogExerciseByName(name)
    if (catalog) descriptor = descriptorForExercise({ name, movement_id: catalog.movementID })
  }
  const movement = movementsById.get(descriptor.movementId ?? '')
  const bandEquipment = movement?.equipment.includes('bands') === true
  const bandLabel = /\b(?:bands?|banded)\b/i.test(name)
  const equipmentWords = pairedHingeName(name).toLowerCase().replace(/\bdbs?\b/g, 'dumbbell')
    .replace(/\bbbs?\b/g, 'barbell').replace(/\bkbs?\b/g, 'kettlebell')
    .match(/\b(?:barbell|dumbbell|kettlebell|cable|machine|backpack|smith)s?\b/g) ?? []
  const canonicalEquipment = movement && `${movement.name} ${movement.id}`.toLowerCase()
  const differentEquipment = canonicalEquipment && equipmentWords.some((word) => !canonicalEquipment.includes(word.replace(/s$/, '')))
  // The training catalogue also uses substitute IDs, e.g. Barbell Curl maps to Dumbbell Curl.
  const explicitFamily = familyByAlias.get(familyAlias(name))
  const movementFamily = familyByMovement.get(descriptor.movementId ?? '')
  const substitute = explicitFamily && movementFamily && explicitFamily !== movementFamily
  const composite = /[+\/]|\bor\b/i.test(name)
  const key = descriptor.movementId && !single && !substitute && !composite && !differentEquipment && (!bandLabel || bandEquipment)
    ? `movement:${descriptor.movementId.toLowerCase()}`
    : `name:${name.toLowerCase().replace(/\s+/g, ' ')}`
  // Composite programme slots can refer to just their first movement in the catalogue.
  const family = explicitFamily ?? (composite ? undefined : movementFamily)
  const region = family?.region
  const hasRepField = descriptor.fields.includes('reps') && (!movement || movement.repUnit === 'reps')
  const pushSetup = pushUpSetup(name, movementId)
  const sameExternalLoad = !composite || pushSetup === 'narrow' || ['hip_thrust', 'biceps_curl', 'calf_raise'].includes(explicitFamily?.id ?? '')
    || (explicitFamily?.id === 'push_up' && movementId === 'weighted_push_up')
  const assisted = /\b(?:assisted|counterweight(?:ed)?)\b/i.test(`${name} ${movement?.id.replaceAll('_', ' ') ?? ''}`)
  const bodyweight = descriptor.kind === 'bodyweight' || (family?.id === 'push_up' && !descriptor.movementId)
  const measuresExternalWeight = sameExternalLoad && !substitute && !assisted && !bandLabel && !bandEquipment
  // The load typed is one dumbbell's. A name that brings other kit (a barbell, a backpack) carries the whole load.
  const dumbbells = movement && !single && !bandLabel && equipmentWords.every((word) => word.startsWith('dumbbell'))
    ? dumbbellsPerRep(movement.id) ?? 1 : 1
  return {
    dumbbells, unilateral: movement?.unilateral === true,
    descriptor, key, family, hasRepField, bodyweight, measuresExternalWeight, entityType: movement?.entityType,
    pushUpSetup: pushSetup,
    displayName: movement && movement.id === equivalentId ? movement.name : name,
    catalogUnit: movement?.repUnit,
    region: region === 'lower' || region === 'upper' || region === 'core' || region === 'other'
      ? region : strengthRegion(movement?.primaryMuscles[0]),
    comparableLoad: descriptor.kind === 'strength' && !bodyweight && measuresExternalWeight,
  }
}

/**
 * Push-up reps and the body they moved: the share of body weight the hands carry, less any assistance.
 * Added weight is loaded volume and is not repeated. Feet-elevated height is not recorded, so that stance
 * counts at the level-floor share, its lower bound. `kg` sums the days whose body weight is known.
 * Mirrors iPhone SessionTotals.pushUpWork.
 */
export function pushUpBodyweightWork(data: WorkoutHistoryInput, bodyKg: (date: string) => number | null,
  range?: { from: string; to: string }): { kg: number | null; reps: number } {
  let reps = 0
  let kg: number | null = null
  for (const { session, log, movement, reps: typed, repBased } of performedWorkoutObservations(data, range)) {
    const setup = movement.pushUpSetup
    if (!repBased || typed == null || !setup || (log.weight_kg != null && !Number.isFinite(log.weight_kg))) continue
    reps += typed
    const body = bodyKg(session.date)
    if (body == null) continue
    const fraction = setup === 'narrow' ? pushUpGuide.narrowGripBodyweightFraction : pushUpGuide.bodyweightFraction
    kg = (kg ?? 0) + Math.max(0, body * fraction + Math.min(log.weight_kg ?? 0, 0)) * typed
  }
  return { kg, reps }
}

type BodyweightInput = Pick<AppData, 'profile' | 'daily_logs' | 'health_metrics'>
/** Rows before this day cannot be ordered against a weight typed in Settings, which older builds never dated. */
const FIRST_DATED_WEIGH_IN = '2026-11-10'

/** What a scale said, oldest first (iPhone Bodyweight.weighIns). Stored rows are reconciled here and never rewritten. */
function weighIns(ownerId: string, data: BodyweightInput): Array<{ date: string; kg: number }> {
  const valid = (date: string, kg: number | null) => kg != null && Number.isFinite(kg) && kg >= 10 && kg <= 500
    && /^\d{4}-\d{2}-\d{2}$/.test(date) ? kg : null
  const rows: Array<{ date: string; kg: number; typed: boolean; copy: boolean }> = []
  // Older builds saved the newest Health reading again on every later day. A repeated value is that one reading.
  let lastReading: number | null = null
  for (const row of data.health_metrics.filter((row) => row.user_id === ownerId).sort((a, b) => a.date.localeCompare(b.date))) {
    const kg = valid(row.date, row.weight_kg)
    if (kg == null) continue
    if (kg !== lastReading) rows.push({ date: row.date, kg, typed: false, copy: false })
    lastReading = kg
  }
  const profile = data.profile?.user_id === ownerId ? data.profile : null
  for (const row of data.daily_logs) {
    const kg = row.user_id === ownerId ? valid(row.date, row.weight_kg) : null
    // Older builds copied the profile's weight onto a day when it was finalised; no scale said it.
    if (kg != null) rows.push({ date: row.date, kg, typed: true, copy: row.estimated_tdee != null && kg === profile?.weight_kg })
  }
  rows.sort((a, b) => a.date.localeCompare(b.date) || Number(a.typed) - Number(b.typed))
  // A copy is dropped once anything newer is on record; the newest row may be the person confirming their weight.
  return rows.filter((row, index) => !row.copy || index === rows.length - 1)
}

/** The newest usable weigh-in since `FIRST_DATED_WEIGH_IN` and on or before a day, else the profile's weight.
    Mirrors iPhone Bodyweight.current. */
function currentBodyweight(profile: Profile, data: BodyweightInput, day: string): number {
  // The targets accept 30 to 300 kg, so a mistyped weigh-in outside that would block every one of them.
  return weighIns(profile.user_id, data)
    .filter((row) => row.date >= FIRST_DATED_WEIGH_IN && row.date <= day && row.kg >= 30 && row.kg <= 300).at(-1)?.kg
    ?? profile.weight_kg
}

/** The profile carrying the account's one bodyweight in place of the weight it was set up with.
    Mirrors iPhone DashboardData.weighedProfile(on:). */
export function weighedProfile(data: BodyweightInput, day: string): Profile | null {
  return data.profile && { ...data.profile, weight_kg: currentBodyweight(data.profile, data, day) }
}

/** The weight a day has before the person types one. Mirrors iPhone MorningCheckLogic.weight(on:data:). */
export function dayWeight(data: BodyweightInput, day: string): { kg: number; source: 'typed' | 'measured' | 'last' } | null {
  const profile = data.profile
  if (!profile) return null
  const own = (row: { user_id: string; date: string }): boolean => row.user_id === profile.user_id && row.date === day
  const typed = data.daily_logs.filter(own).at(-1)?.weight_kg
  if (typed != null) return { kg: typed, source: 'typed' }
  // Not from `weighIns`, which reads the same weight on two mornings as one reading.
  const measured = data.health_metrics.filter(own).at(-1)?.weight_kg
  if (day >= FIRST_DATED_WEIGH_IN && measured != null && measured >= 30 && measured <= 300) return { kg: measured, source: 'measured' }
  return { kg: currentBodyweight(profile, data, day), source: 'last' }
}

/** One account's body weight on a day for the bodyweight-work estimate, or null for someone else's profile or the
    database default nobody typed. Mirrors iPhone WorkoutReceipt.bodyKG. */
export function bodyweightOnDay(data: BodyweightInput, ownerId: string | null | undefined, day: string): number | null {
  const profile = data.profile
  if (!profile || !ownerId || profile.user_id !== ownerId) return null
  const kg = currentBodyweight(profile, data, day)
  if (!Number.isFinite(kg) || kg < 10 || kg > 500) return null
  if (kg === 70 && !bespokeProtocolFor(profile) && !weighIns(ownerId, data).some((row) => row.kg === 70)) return null
  return kg
}

/** How many dumbbells one rep of this logged exercise moves: 2 for a pair, else 1. */
export function dumbbellsMoved(name: string, movementId: string | null): number {
  return historyMovement(name, movementId).dumbbells
}

function daysBetween(earlier: string, later: string): number {
  return Math.max(0, Math.round((Date.parse(`${later}T12:00:00Z`) - Date.parse(`${earlier}T12:00:00Z`)) / 86_400_000))
}

/** One sentence on a movement's working weight against its reference, or null while there is nothing to compare. */
export function strengthInsightText(
  { name, loadDelta, estimated1rmDelta, reference, daysCompared: days }: SessionStrengthInsight, language: IntroLanguage,
): string | null {
  if (reference == null || loadDelta == null || days == null) return null
  const delta = Math.abs(loadDelta)
  // More weight for fewer reps can leave the estimate where it was, or lower: then nothing is said about it.
  const rise = (estimated1rmDelta ?? 0) > 0 ? estimated1rmDelta!.toFixed(1) : null
  if (language === 'ro') {
    const span = days === 1 ? '1 zi' : `${days}${romanianJoint(days)} zile`
    if (loadDelta > 0) return `Ai crescut greutatea de lucru pentru ${name} cu ${delta} kg în ${span}.${rise ? ` Forța estimată a urcat cu ${rise} kg.` : ''}`
    if (loadDelta < 0) return `${name} a fost cu ${delta} kg sub reperul de acum ${span}. Contextul de deload, repetările și RIR-ul contează înainte de următoarea creștere.`
    return `${name} a rămas stabil timp de ${span}. Următoarea creștere se câștigă prin repetări curate și RIR controlat.`
  }
  if (language === 'th') {
    if (loadDelta > 0) return `น้ำหนักฝึก ${name} เพิ่มขึ้น ${delta} กก. ใน ${days} วัน${rise ? ` ความแข็งแรงโดยประมาณเพิ่ม ${rise} กก.` : ''}`
    if (loadDelta < 0) return `${name} ต่ำกว่าค่าอ้างอิงเมื่อ ${days} วันก่อน ${delta} กก. ควรดูช่วงลดโหลด จำนวนครั้ง และ RIR ก่อนเพิ่มครั้งถัดไป`
    return `${name} คงที่ตลอด ${days} วัน เพิ่มระดับเมื่อทำซ้ำได้คมชัดและควบคุม RIR ได้`
  }
  const span = days === 1 ? '1 day' : `${days} days`
  if (loadDelta > 0) return `You increased ${name} by ${delta} kg across ${span}.${rise ? ` Estimated strength rose ${rise} kg.` : ''}`
  if (loadDelta < 0) return `${name} was ${delta} kg below the ${days}-day reference. Deload context, reps and RIR matter before the next increase.`
  return `${name} held steady across ${span}. The next increase is earned through clean reps and controlled RIR.`
}

export function distinctInsightTexts(lines: string[], limit = 3): string[] {
  if (limit <= 0) return []
  return [...new Set(lines)].slice(0, limit)
}

export function estimatedOneRepMax(weight: number, reps: number | null): number {
  if (!Number.isFinite(weight) || weight <= 0) return 0
  if (reps == null || reps <= 1) return Math.round(weight * 10) / 10
  /* Epley is intentionally capped at 15 reps; higher-rep sets are poor
     maximal-strength estimators and should not create spectacular fake gains. */
  const boundedReps = Math.min(15, reps)
  return Math.round(weight * (1 + boundedReps / 30) * 10) / 10
}

type ReplayCandidate = Pick<WorkoutSession, 'id' | 'user_id' | 'program_day_id' | 'completed' | 'started_at' | 'completed_at'>
  & { notes?: string }

function replayKey(session: ReplayCandidate): string {
  const start = session.started_at?.trim() ?? ''
  const receiptId = replayReceiptId(session.notes)
  if (!session.completed || (!start && !receiptId)) return session.id
  // Quick Logs share one programme day. Only a saved receipt ID links distinct rows.
  if (!receiptId && session.notes?.startsWith(`${MANUAL_WORKOUT_PREFIX}|`)) return session.id
  return [session.user_id, session.program_day_id, start, receiptId].join('|')
}

export function workoutCopies(session: WorkoutSession, sessions: WorkoutSession[]): WorkoutSession[] {
  const key = replayKey(session)
  return sessions.filter(row => row.user_id === session.user_id && row.completed && replayKey(row) === key)
}

/** One person's finished workouts, a replayed receipt once: the list a workout count reads. */
export function finishedWorkouts<T extends ReplayCandidate>(ownerId: string | null | undefined, sessions: readonly T[]): T[] {
  return withoutReplays(sessions.filter((session) => session.user_id === ownerId && session.completed))
}

/** A client that replays a finished draft saves the same performance again under a new id. */
export function withoutReplays<T extends ReplayCandidate>(sessions: readonly T[]): T[] {
  const kept = new Map<string, T>()
  for (const session of sessions) {
    const key = replayKey(session)
    const existing = kept.get(key)
    if (!existing) {
      kept.set(key, session)
      continue
    }
    // Keep the receipt that was finished first; the replay arrives later.
    const finished = session.completed_at ?? '~'
    const existingFinished = existing.completed_at ?? '~'
    const original = replayReceiptId(session.notes)
    const earlier = finished < existingFinished || (finished === existingFinished && session.id < existing.id)
    if (session.id === original || (existing.id !== original && earlier)) kept.set(key, session)
  }
  return [...kept.values()]
}

type WorkoutHistoryInput = Pick<AppData, 'workout_sessions' | 'workout_logs' | 'exercises'> & {
  profile?: { user_id: string } | null
  settings?: { user_id: string } | null
}

export function* performedWorkoutObservations(data: WorkoutHistoryInput, range?: { from: string; to: string }) {
  const owner = data.profile?.user_id ?? data.settings?.user_id
  if (!owner) return
  const sessions = new Map(finishedWorkouts(owner, data.workout_sessions)
    .filter((session) => !range || (session.date >= range.from && session.date <= range.to))
    .map((session) => [session.id, session]))
  const ownedExercises = data.exercises.filter(exercise => exercise.user_id === owner)
  const prescribedUnits = new Map(ownedExercises.map(exercise => [exercise.id, exercise.rep_unit]))
  const perSide = new Map(ownedExercises.map(exercise => [exercise.id, exercise.per_side]))
  const unitsByName = new Map<string, RepUnit | 'ambiguous'>()
  for (const exercise of ownedExercises) {
    const key = exercise.name.trim().toLowerCase()
    const previous = unitsByName.get(key)
    unitsByName.set(key, previous && previous !== exercise.rep_unit ? 'ambiguous' : exercise.rep_unit)
  }
  // Older clients saved some sets without a movement id; the same name logged with one carries it. Two ids lend neither.
  const nameKey = (name: string) => name.toLowerCase().split(/\s+/).filter(Boolean).join(' ')
  const movementByName = new Map<string, string>()
  for (const log of data.workout_logs) {
    if (log.user_id !== owner || !log.movement_id) continue
    const key = nameKey(log.exercise_name)
    const known = movementByName.get(key)
    movementByName.set(key, known === undefined || known === log.movement_id ? log.movement_id : '')
  }
  const movements = new Map<string, ReturnType<typeof historyMovement>>()
  const seen = new Set<string>()
  for (const log of data.workout_logs) {
    const session = sessions.get(log.session_id)
    if (!session || log.user_id !== owner || log.skipped || seen.has(log.id)) continue
    seen.add(log.id)
    const treadmill = parseTreadmillLog(log.exercise_name)
    const name = (treadmill?.name ?? log.exercise_name).trim()
    if (!name) continue
    const movementId = log.movement_id || movementByName.get(nameKey(log.exercise_name)) || null
    const lookup = JSON.stringify([movementId, name])
    const movement = movements.get(lookup) ?? historyMovement(name, movementId)
    movements.set(lookup, movement)
    const normalized = name.toLowerCase()
    const unit = prescribedUnits.get(log.exercise_id ?? '') ?? unitsByName.get(normalized)
    // Programme revisions used both checkmarks and minutes for Focus T25 episodes.
    const episode = normalized.startsWith('focus t25 · ') || normalized === 'focust25 session (shaun t), alpha or beta cycle'
      || normalized === 'any 10-min hiit video' || normalized === 'functional stretch flow (saved youtube favorite)'
    const repBased = !episode && !treadmill && movement.hasRepField && (!unit || unit === 'reps' || unit === 'max')
    const weight = log.weight_kg
    const loaded = repBased && movement.comparableLoad && weight != null && Number.isFinite(weight) && weight > 0
    const reps = log.reps != null && Number.isFinite(log.reps) && log.reps > 0 ? log.reps : null
    const kind = movement.descriptor.kind
    const timed = unit === 'seconds' || unit === 'minutes'
      || ((!unit || unit === 'max') && kind === 'isometric' && movement.catalogUnit === 'seconds')
    // Early players stored the completed quantity in reps, including seconds and checkmarks.
    const historicalQuantity = episode || unit === 'check' || (timed && (kind === 'strength' || kind === 'bodyweight' || kind === 'isometric'))
    const quantity = log.duration_seconds ?? reps
    const distance = log.distance_meters ?? (treadmill && treadmill.metrics.distanceKm * 1_000)
    // A walk saves on its time alone, but cardio counts as training only with its distance, as the credit rule has it.
    const performed = historicalQuantity ? quantity != null && Number.isFinite(quantity) && quantity > 0
      : (kind !== 'cardio' || (distance ?? 0) > 0) && isValidExerciseFacts({
        weight, reps, rir: log.rir, contacts: log.contacts, rounds: log.rounds,
        workSeconds: log.work_seconds, recoverySeconds: log.recovery_seconds,
        durationSeconds: log.duration_seconds ?? (treadmill && treadmill.metrics.durationMin * 60),
        distanceMeters: distance,
      }, movement.descriptor)
    // Old strength receipts sometimes recorded a working load without reps.
    if (!performed && !(loaded && log.reps == null)) continue

    // A plain bodyweight movement saved without a weight carried no added load; a weighted one stays unknown.
    const loggedKg = weight ?? (movement.bodyweight && !/weighted/i.test(`${name} ${movementId ?? ''}`) ? 0 : null)
    // What the body moved: the reps typed are one side's, so totals count both sides.
    const sides = perSide.get(log.exercise_id ?? '') || movement.unilateral ? 2 : 1
    yield { session, log, movement, name: movement.displayName, loadedWeight: loaded ? weight : null, loggedKg, reps, repBased, sides }
  }
}

export function buildExerciseFamilies(data: WorkoutHistoryInput, range?: { from: string; to: string }): ExerciseFrequencyFamily[] {
  const sessionTimes = new Map<string, number>()
  function sessionOrder(a: Pick<SessionWork, 'sessionId' | 'date'>, b: typeof a) {
    return a.date.localeCompare(b.date)
      || (sessionTimes.get(a.sessionId) ?? 0) - (sessionTimes.get(b.sessionId) ?? 0)
      || a.sessionId.localeCompare(b.sessionId)
  }
  const groups = new Map<string, {
    family: (typeof frequencyFamilies)[number] | undefined
    history: Omit<RankedExerciseHistory, 'sessionCount' | 'points' | 'sessions'>
    performed: Map<string, SessionWork>
    points: Map<string, StrengthPoint>
  }>()

  for (const { session, log, movement, name, loadedWeight, loggedKg, reps, repBased, sides } of performedWorkoutObservations(data, range)) {
    const group = groups.get(movement.key) ?? {
      family: movement.family,
      history: {
        key: movement.key, exerciseId: log.exercise_id, name, region: movement.region,
        lastPerformedDate: session.date, work: emptyWork(),
      },
      performed: new Map<string, SessionWork>(), points: new Map<string, StrengthPoint>(),
    }
    groups.set(movement.key, group)
    sessionTimes.set(session.id, Date.parse(session.started_at ?? session.completed_at ?? '') || 0)
    const sessionWork = group.performed.get(session.id) ?? { sessionId: session.id, date: session.date, work: emptyWork() }
    group.performed.set(session.id, sessionWork)
    if (session.date > group.history.lastPerformedDate
      || (session.date === group.history.lastPerformedDate && name.localeCompare(group.history.name, 'en') < 0)) {
      group.history.lastPerformedDate = session.date
      group.history.name = name
      group.history.exerciseId = log.exercise_id
    }

    const setWork = emptyWork()
    setWork.sets = 1
    if (repBased) {
      const weight = log.weight_kg
      const measured = movement.measuresExternalWeight && weight != null && Number.isFinite(weight) && weight > 0
      const missingWeight = (weight == null || !Number.isFinite(weight)) && !movement.bodyweight
      // Totals count every dumbbell and both sides; the set, its records and its suggestions keep the typed figures.
      const movedReps = reps == null ? null : reps * sides
      setWork.recordedReps = movedReps
      setWork.liftedKg = measured && movedReps != null ? weight * movement.dumbbells * movedReps : null
      setWork.loadedReps = measured ? movedReps ?? 0 : 0
      setWork.missingReps = reps == null
      setWork.missingVolume = movement.measuresExternalWeight && (missingWeight || (measured && reps == null))
      setWork.repsBeyondTyped = movedReps != null && sides > 1
      setWork.volumeBeyondTyped = setWork.liftedKg != null && (sides > 1 || movement.dumbbells > 1)
    }
    accumulateWork(group.history.work, setWork)
    accumulateWork(sessionWork.work, setWork)
    // A load saved with its reps cleared is still that session's working load; only its reps are unknown.
    const kg = loggedKg
    if (repBased && movement.measuresExternalWeight && (movement.descriptor.kind === 'strength' || movement.descriptor.kind === 'bodyweight')
      && kg != null && Number.isFinite(kg) && kg >= 0 && (reps != null || (log.reps == null && kg > 0 && !movement.bodyweight))) {
      const previous = sessionWork.heaviestSet
      if (!previous || kg > previous.kg || (kg === previous.kg && (reps ?? 0) > (previous.reps ?? 0))) sessionWork.heaviestSet = { kg, reps }
    }
    if (loadedWeight == null) continue
    const weight = loadedWeight
    const point = group.points.get(session.id) ?? {
      sessionId: session.id, date: session.date, topWeight: 0, topReps: null,
      estimated1rm: 0, volume: 0, setWeights: {},
    }
    if (weight > point.topWeight || (weight === point.topWeight && (reps ?? 0) > (point.topReps ?? 0))) {
      point.topWeight = weight
      point.topSetName = name
      point.topReps = reps
    }
    point.estimated1rm = Math.max(point.estimated1rm, estimatedOneRepMax(weight, reps))
    point.volume += weight * (reps ?? 0)
    point.setWeights[log.set_no] = weight
    group.points.set(session.id, point)
  }

  const families = new Map<string, { row: ExerciseFrequencyFamily; sessions: Map<string, SessionWork> }>()
  for (const { history, performed, points, family } of groups.values()) {
    const variant = {
      ...history, sessionCount: performed.size, sessions: [...performed.values()].sort(sessionOrder),
      points: [...points.values()].sort(sessionOrder),
    }
    const key = family ? `family:${family.id}` : variant.key
    const entry = families.get(key) ?? {
      row: { key, name: family?.name ?? variant.name, region: variant.region,
        lastPerformedDate: variant.lastPerformedDate, sessionCount: 0, work: emptyWork(), variants: [], sessions: [] },
      sessions: new Map<string, SessionWork>(),
    }
    for (const [id, observation] of performed) {
      const previous = entry.sessions.get(id)
      if (previous) accumulateWork(previous.work, observation.work)
      else entry.sessions.set(id, { sessionId: observation.sessionId, date: observation.date, work: { ...observation.work } })
    }
    entry.row.sessionCount = entry.sessions.size
    accumulateWork(entry.row.work, variant.work)
    entry.row.variants.push(variant)
    if (variant.lastPerformedDate > entry.row.lastPerformedDate) entry.row.lastPerformedDate = variant.lastPerformedDate
    families.set(key, entry)
  }
  return [...families.values()].map(({ row, sessions }) => {
    row.sessions = [...sessions.values()].sort(sessionOrder)
    row.variants.sort(frequencyOrder)
    return row
  }).sort(frequencyOrder)
}

export function buildStrengthSeries(data: AppData): RankedExerciseHistory[] {
  return buildExerciseFamilies(data).flatMap((family) => family.variants.filter((variant) => variant.points.length > 0))
}

export function sessionStrengthInsights(data: AppData, sessionId: string): SessionStrengthInsight[] {
  const currentSession = data.workout_sessions.find((session) => session.id === sessionId)
  if (!currentSession) return []

  return buildStrengthSeries(data).flatMap((series) => {
    const current = series.points.find((point) => point.sessionId === sessionId)
    if (!current) return []
    const prior = series.points.filter((point) => point.date < currentSession.date)
    const previous = prior.at(-1) ?? null
    /* Prefer a meaningful 30-90 day comparison. If history is newer, the
       earliest prior point is still more honest than fabricating a horizon. */
    const inNinetyDays = prior.filter((point) => daysBetween(point.date, currentSession.date) <= 90)
    const reference = inNinetyDays[0] ?? previous
    return [{
      key: series.key,
      name: series.name,
      current,
      previous,
      reference,
      daysCompared: reference ? daysBetween(reference.date, currentSession.date) : null,
      loadDelta: reference ? Math.round((current.topWeight - reference.topWeight) * 10) / 10 : null,
      estimated1rmDelta: reference ? Math.round((current.estimated1rm - reference.estimated1rm) * 10) / 10 : null,
    }]
  }).sort((a, b) => (b.loadDelta ?? -Infinity) - (a.loadDelta ?? -Infinity))
}

export function assessJointCheckin(current: JointCheckin, previous?: JointCheckin | null): JointAssessment {
  const regions: JointRegion[] = ['arms', 'core', 'legs']
  const scores = regions.map((region) => current[region])
  const affected = regions.filter((region) => current[region] >= 5)
  const rising = previous
    ? regions.filter((region) => current[region] - previous[region] >= 2)
    : []
  const highest = Math.max(...scores)
  const average = Math.round((scores.reduce((sum, score) => sum + score, 0) / scores.length) * 10) / 10
  const severe = regions.filter((region) => current[region] >= 9)
  const high = regions.filter((region) => current[region] >= 7)
  const elevated = regions.filter((region) => current[region] >= 6)

  let state: DeloadState = 'clear'
  if (severe.length > 0) state = 'stop_and_review'
  else if (high.length >= 2 || elevated.length >= 2 || average >= 7) state = 'whole_deload'
  else if (high.length === 1) state = 'regional_deload'
  else if (affected.length > 0 || rising.length > 0) state = 'watch'

  return { state, affected: severe.length > 0 ? severe : affected, average, highest, rising }
}

export function checkinDue(checkins: JointCheckin[], today: string, intervalDays = 7): boolean {
  const latest = [...checkins].sort((a, b) => b.date.localeCompare(a.date))[0]
  return !latest || daysBetween(latest.date, today) >= intervalDays
}
