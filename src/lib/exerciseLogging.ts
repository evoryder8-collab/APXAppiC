import {
  CARDIO_MODALITIES,
  CARDIO_ALIASES,
  MOVEMENTS,
  MOVEMENT_ALIASES,
  type Movement,
} from '../data/movements.ts'
import { resolveMovement } from './liftingTempo.ts'
import { dumbbellsPerRep, oneDumbbellBase } from '../data/exerciseCatalog.ts'
import { effortTime } from './effortTime.ts'
import { isFocusT25Name } from './focusT25.ts'
import type { Settings, WorkoutLog } from './types.ts'

export type ExerciseLoggingKind =
  | 'strength'
  | 'bodyweight'
  | 'isometric'
  | 'carry'
  | 'cardio'
  | 'mobility'
  | 'interval'
  | 'circuit'

export type ExerciseLoggingField =
  | 'reps'
  | 'signedLoad'
  | 'rir'
  | 'duration'
  | 'distance'
  | 'contacts'
  | 'completion'
  | 'rounds'
  | 'work'
  | 'recovery'

export const loadTips = {
  pair: 'Enter the weight of one dumbbell, not both together.',
  single: 'Enter the weight of one dumbbell. Use 0 without it.',
  barbell: 'Enter the total weight of the bar and plates.',
  machine: 'Enter the weight selected on the machine.',
  bodyweight: 'Enter 0 for bodyweight or just the added weight. Use a negative number for assistance.',
  general: 'Negative load means supported; zero means bodyweight; positive means added load.',
}

export interface ExerciseLoggingDescriptor {
  kind: ExerciseLoggingKind
  fields: ExerciseLoggingField[]
  supported: boolean
  movementId: string | null
  /** The load is what one dumbbell weighs, whether the movement holds one or a pair. */
  loadIsPerDumbbell: boolean
  loadTip?: keyof typeof loadTips
}

export interface ExerciseLoggingFacts {
  weight: number | null
  reps: number | null
  rir: number | null
  durationSeconds?: number | null
  distanceMeters?: number | null
  contacts?: number | null
  rounds?: number | null
  workSeconds?: number | null
  recoverySeconds?: number | null
}

const MOVEMENT_BY_ID = new Map(MOVEMENTS.map((movement) => [movement.id, movement]))
const CARDIO_BY_ID = new Map(CARDIO_MODALITIES.map((modality) => [modality.id, modality]))

// Keep the qualifier in names like Hip Thrust (Bodyweight) before trying looser aliases.
const EXACT_ID = new Map([...MOVEMENTS, ...CARDIO_MODALITIES].map(row => [row.name.toLowerCase(), row.id]))

function normalized(value: string): string {
  return value
    .replace(/\([^)]*\)/g, '')
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLocaleLowerCase('en')
    .replace(/[^\p{Letter}\p{Number}]+/gu, '')
}

const CARDIO_BY_NAME = new Map(CARDIO_MODALITIES.map((modality) => [normalized(modality.name), modality]))
const MOVEMENT_ALIAS_BY_NAME = new Map(Object.entries(MOVEMENT_ALIASES).map(([name, movementID]) => [
  normalized(name),
  MOVEMENT_BY_ID.get(movementID) ?? null,
]))
const CARDIO_ALIAS_BY_NAME = new Map(Object.entries(CARDIO_ALIASES).map(([name, value]) => [
  normalized(name),
  CARDIO_BY_ID.get(value.modality) ?? null,
]))

function kindForMovement(movement: Movement): ExerciseLoggingKind {
  switch (movement.entityType) {
    // A mobility or yoga flow is done or not done, like any other mobility work.
    case 'movement_sequence':
      return movement.disciplines.some((discipline) => discipline === 'mobility' || discipline === 'yoga') ? 'mobility' : 'circuit'
    case 'conditioning_complex': return 'interval'
    case 'balance_drill':
    case 'mobility_drill':
    case 'skill_drill':
    case 'yoga_pose': return 'mobility'
    case 'resistance_isometric': return movement.prescriptionMode === 'carry' ? 'carry' : 'isometric'
    case 'plyometric': return 'bodyweight'
    case 'resistance_dynamic':
      return !movement.loadable
        || movement.disciplines.includes('calisthenics')
        || movement.id === 'assisted_pull_up_machine'
        ? 'bodyweight'
        : 'strength'
    default: return 'strength'
  }
}

function fieldsFor(kind: ExerciseLoggingKind, movement: Movement | null): ExerciseLoggingField[] {
  if (movement?.prescriptionMode === 'contacts') return ['contacts']
  switch (kind) {
    case 'strength':
    case 'bodyweight': return ['reps', 'signedLoad', 'rir']
    case 'isometric': return ['duration', 'signedLoad']
    case 'carry': return ['duration', 'distance', 'signedLoad']
    case 'cardio': return ['duration', 'distance']
    case 'mobility': return ['duration', 'completion']
    case 'interval': return ['rounds', 'work', 'recovery']
    case 'circuit': return []
  }
}

/** Kit a name brings besides dumbbells, whose load is the whole load: a barbell shrug's is the bar's. */
const OTHER_KIT = /\b(?:barbells?|bbs?|kettlebells?|kbs?|cables?|machines?|backpacks?|smith|bands?|banded)\b/i

/** Resolve on every read. Neither the row nor the database stores a logging kind.
 *  `rep_unit` is the plan's: a name the catalogue does not know, planned for a time, logs that time. */
export function descriptorForExercise(exercise: {
  name: string
  movement_id?: string | null
  rep_unit?: string | null
}): ExerciseLoggingDescriptor {
  const saved = exercise.movement_id
  const id = saved && (MOVEMENT_BY_ID.has(saved) || CARDIO_BY_ID.has(saved))
    ? saved : EXACT_ID.get(exercise.name.trim().toLowerCase())
  const key = id ? '' : normalized(exercise.name)
  const resolvedMovement = id ? MOVEMENT_BY_ID.get(id) ?? null : MOVEMENT_ALIAS_BY_NAME.get(key)
    ?? resolveMovement(exercise.name, MOVEMENTS, MOVEMENT_ALIASES)
  const resolvedCardio = id ? CARDIO_BY_ID.get(id) : CARDIO_BY_NAME.get(key) ?? CARDIO_ALIAS_BY_NAME.get(key)

  if (resolvedCardio) {
    return { kind: 'cardio', fields: fieldsFor('cardio', null), supported: true, movementId: resolvedCardio.id, loadIsPerDumbbell: false }
  }
  // A Focus T25 session is confirmed, not measured, so its minutes are no hold.
  const timed = (exercise.rep_unit === 'seconds' || exercise.rep_unit === 'minutes') && !isFocusT25Name(exercise.name)
  const kind = resolvedMovement ? kindForMovement(resolvedMovement) : timed ? 'isometric' : 'strength'
  const loadIsPerDumbbell = resolvedMovement?.equipment.includes('dumbbells') === true && !OTHER_KIT.test(exercise.name)
  const loadTip = resolvedMovement && (loadIsPerDumbbell || (resolvedMovement.id === 'flying_lunge' && !OTHER_KIT.test(exercise.name)))
    ? (dumbbellsPerRep(resolvedMovement.id) === 2 && !oneDumbbellBase(exercise.name) ? 'pair' : 'single')
    : /\b(?:barbells?|bbs?)\b/i.test(exercise.name) ? 'barbell'
    : kind === 'bodyweight' ? 'bodyweight'
    : /\b(?:machines?|cables?)\b/i.test(exercise.name) ? 'machine' : 'general'
  return {
    kind,
    fields: fieldsFor(kind, resolvedMovement),
    supported: kind !== 'circuit',
    movementId: resolvedMovement?.id ?? exercise.movement_id ?? null,
    loadIsPerDumbbell,
    loadTip,
  }
}

/** The fields of a saved set. A row keeps no unit: one without a count was timed when it holds a time, or when its plan is. */
export function descriptorForWorkoutLog(
  log: Pick<WorkoutLog, 'exercise_name' | 'movement_id' | 'reps' | 'duration_seconds'>,
  plannedUnit?: string | null,
): ExerciseLoggingDescriptor {
  return descriptorForExercise({
    name: log.exercise_name,
    movement_id: log.movement_id,
    rep_unit: log.reps != null ? null : log.duration_seconds != null ? 'seconds' : plannedUnit,
  })
}

const emptyFacts = (): Required<ExerciseLoggingFacts> => ({
  weight: null,
  reps: null,
  rir: null,
  durationSeconds: null,
  distanceMeters: null,
  contacts: null,
  rounds: null,
  workSeconds: null,
  recoverySeconds: null,
})

function positiveOrNull(value: number | null | undefined): number | null {
  return value != null && Number.isFinite(value) && value > 0 ? value : null
}

// workout_logs.rir is a PostgreSQL integer. The quick picks are only shortcuts.
export const MAX_STORED_RIR = 2_147_483_647

/** Clear irrelevant observations and make unassisted bodyweight an explicit zero. */
export function normalizeExerciseFacts(
  facts: ExerciseLoggingFacts,
  descriptor: ExerciseLoggingDescriptor,
  skipped: boolean,
): Required<ExerciseLoggingFacts> {
  if (skipped || !descriptor.supported) return emptyFacts()
  const has = (field: ExerciseLoggingField): boolean => descriptor.fields.includes(field)
  const load = has('signedLoad') && facts.weight != null && Number.isFinite(facts.weight)
    ? facts.weight
    : has('signedLoad') && descriptor.kind === 'bodyweight' ? 0 : null
  const rir = has('rir') && facts.rir != null && Number.isInteger(facts.rir)
    && facts.rir >= 0 && facts.rir <= MAX_STORED_RIR ? facts.rir : null
  return {
    weight: load,
    reps: has('reps') ? positiveOrNull(facts.reps) : null,
    rir,
    durationSeconds: has('duration') ? positiveOrNull(facts.durationSeconds) : null,
    distanceMeters: has('distance') ? positiveOrNull(facts.distanceMeters) : null,
    contacts: has('contacts') ? positiveOrNull(facts.contacts) : null,
    rounds: has('rounds') ? positiveOrNull(facts.rounds) : null,
    workSeconds: has('work') ? positiveOrNull(facts.workSeconds) : null,
    recoverySeconds: has('recovery') ? positiveOrNull(facts.recoverySeconds) : null,
  }
}

export function defaultsRirToZero(settings: Settings | null, ownerId: string): boolean {
  return settings?.user_id === ownerId && settings.addons?.default_rir_zero === true
}

export function newSetRir(
  entry: ExerciseLoggingFacts,
  facts: ExerciseLoggingFacts,
  descriptor: ExerciseLoggingDescriptor,
  useDefault: boolean,
): Pick<WorkoutLog, 'rir' | 'rir_defaulted'> {
  // Normalized reps are positive for performed rep sets and null for skipped or non-rep work.
  const defaulted = useDefault && entry.rir == null && facts.reps != null && descriptor.fields.includes('rir')
  return { rir: defaulted ? 0 : facts.rir, rir_defaulted: defaulted }
}

/** A completed row is valid only when its kind's measured facts are complete. */
export function isValidExerciseFacts(
  facts: ExerciseLoggingFacts,
  descriptor: ExerciseLoggingDescriptor,
): boolean {
  if (!descriptor.supported) return false
  const value = normalizeExerciseFacts(facts, descriptor, false)
  switch (descriptor.kind) {
    case 'strength':
    case 'bodyweight':
      return descriptor.fields.includes('contacts')
        ? value.contacts != null
        : value.reps != null
    case 'isometric': return value.durationSeconds != null
    case 'carry': return (value.durationSeconds != null) !== (value.distanceMeters != null)
    case 'cardio': return value.durationSeconds != null
    case 'mobility': return true
    case 'interval': return value.rounds != null && value.workSeconds != null && value.recoverySeconds != null
    case 'circuit': return false
  }
}

export function derivePaceSecondsPerKilometre(
  distanceMeters: number,
  durationSeconds: number,
): number | null {
  if (!(distanceMeters > 0) || !(durationSeconds > 0)) return null
  return durationSeconds * 1_000 / distanceMeters
}

export function factsFromLog(log: WorkoutLog): Required<ExerciseLoggingFacts> {
  return {
    weight: log.weight_kg,
    reps: log.reps,
    rir: log.rir,
    durationSeconds: log.duration_seconds ?? null,
    distanceMeters: log.distance_meters ?? null,
    contacts: log.contacts ?? null,
    rounds: log.rounds ?? null,
    workSeconds: log.work_seconds ?? null,
    recoverySeconds: log.recovery_seconds ?? null,
  }
}

export function workoutLogFactSummary(log: WorkoutLog): string[] {
  return log.skipped ? ['Not completed'] : factSummary(factsFromLog(log), descriptorForWorkoutLog(log))
}

function factSummary(value: ExerciseLoggingFacts, descriptor: ExerciseLoggingDescriptor): string[] {
  const facts: string[] = []
  if (descriptor.fields.includes('reps') && value.reps != null) facts.push(`${value.reps} ${value.reps === 1 ? 'rep' : 'reps'}`)
  if (descriptor.fields.includes('signedLoad') && value.weight != null) facts.push(`${value.weight} kg`)
  if (descriptor.fields.includes('rir') && value.rir != null) facts.push(`RIR ${value.rir}`)
  if (descriptor.fields.includes('duration') && value.durationSeconds != null) facts.push(effortTime(value.durationSeconds))
  if (descriptor.fields.includes('distance') && value.distanceMeters != null) facts.push(`${value.distanceMeters} m`)
  if (descriptor.fields.includes('contacts') && value.contacts != null) facts.push(`${value.contacts} contacts`)
  if (descriptor.fields.includes('rounds') && value.rounds != null) facts.push(`${value.rounds} rounds`)
  if (descriptor.fields.includes('work') && value.workSeconds != null) facts.push(`${effortTime(value.workSeconds)} work`)
  if (descriptor.fields.includes('recovery') && value.recoverySeconds != null) facts.push(`${effortTime(value.recoverySeconds)} recovery`)
  if (descriptor.fields.includes('completion') && facts.length === 0) facts.push('Completed')
  if (descriptor.kind === 'cardio' && value.distanceMeters != null && value.durationSeconds != null) {
    const pace = derivePaceSecondsPerKilometre(value.distanceMeters, value.durationSeconds)
    if (pace != null) {
      const rounded = Math.round(pace)
      facts.push(`${Math.floor(rounded / 60)}:${String(rounded % 60).padStart(2, '0')} /km`)
    }
  }
  return facts
}

/** One set in a few words, without how hard it was: "40 kg × 10", "12 reps", "30 min · 2500 m". */
export function shortFacts(value: ExerciseLoggingFacts, descriptor: ExerciseLoggingDescriptor): string {
  if (descriptor.fields.includes('reps') && value.reps != null && value.weight) return `${value.weight} kg × ${value.reps}`
  return factSummary({ ...value, rir: null, weight: value.weight || null }, descriptor)
    .filter((fact) => !fact.endsWith('/km')).join(' · ')
}
