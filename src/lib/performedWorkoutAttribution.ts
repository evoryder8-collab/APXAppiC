import { withoutWorkoutTimingMetadata } from './workoutTimingMetadata.ts'
import { CARDIO_MODALITIES, MOVEMENTS } from '../data/movements.ts'
import type { WorkoutLog, WorkoutSession } from './types.ts'

/** These are game-index activity domains, never measured physical capacity. */
export type PerformedWorkoutType = 'upper' | 'legs_a' | 'mobility' | 'cardio' | 'core' | 'balance'
/** How a movement trains the trunk. Days of indirect work move Core in part. */
export type CoreCredit = 'direct' | 'indirect' | 'none'

const movements = new Map(MOVEMENTS.map((movement) => [movement.id, movement]))
const cardioIDs = new Set(CARDIO_MODALITIES.map((movement) => movement.id))
const lowerMuscles = new Set(['hamstrings', 'glutes', 'quadriceps', 'glute_medius', 'calves', 'soleus', 'adductors', 'hip_flexors', 'tibialis'])
const upperMuscles = new Set(['chest', 'front_delts', 'triceps', 'lats', 'upper_back', 'biceps', 'forearms', 'lower_traps', 'traps', 'side_delts', 'rear_delts', 'rotator_cuff', 'mid_traps'])
/* From the rules day: the neck is upper-body work, the trunk feeds Core and the foot's arch feeds Joint. */
const currentUpperMuscles = new Set([...upperMuscles, 'neck'])
const trunkMuscles = new Set(['core', 'obliques', 'erectors', 'spinal_erectors', 'full_body'])
const balanceMuscles = new Set(['foot_intrinsics'])
const corrections: Record<string, { muscles?: string[]; core?: CoreCredit }> = {
  // shortcut: the catalogue lists German Hang under "hips" only; it loads the shoulders, chest and biceps in
  // extension. Correct its muscles in tools/exercise_enrichment.py when the movement library is next regenerated.
  german_hang: { muscles: ['front_delts', 'chest', 'biceps'] },
  // shortcut: the catalogue leaves out the bench, or the floor, these three are done lying on. Add it in
  // tools/exercise_enrichment.py when the movement library is next regenerated, and drop these.
  kettlebell_chest_supported_row: { core: 'none' },
  prone_floor_row: { core: 'none' },
  dumbbell_pullover_to_press: { core: 'none' },
  // shortcut: hands on a kettlebell read as a free-weight press done lying down; it is a push-up. Drop this
  // when the catalogue records the floor position.
  kettlebell_crush_grip_push_up: { core: 'indirect' },
  // shortcut: the catalogue files the Nordic curl as leg isolation with no trunk muscle; the body is held
  // straight as in the Nordic eccentric. Correct its stabilisers in tools/exercise_enrichment.py.
  nordic_curl: { core: 'indirect' },
}
const coreTypes = new Set(['resistance_dynamic', 'resistance_isometric', 'plyometric', 'skill_drill'])
const hangingKit = new Set(['pull_up_bar', 'rings', 'rope', 'dip_bars'])
const freeWeights = new Set(['barbell', 'dumbbells', 'kettlebell'])
const pressesAndPulls = new Set(['horizontal_push', 'vertical_push', 'horizontal_pull', 'vertical_pull'])
const isolationPatterns = new Set(['isolation_upper', 'isolation_lower', 'calf'])

/**
 * Direct: a trunk muscle is a prime mover. Indirect: the trunk holds the body or the load steady and
 * nothing does that job for it. None: a machine, a bench or the floor holds the body, or an isolation
 * movement leaves the trunk at rest. Read from the catalogue's own fields; pattern and equipment
 * cover the movements that list no trunk muscle.
 */
export function coreCredit(movementID: string): CoreCredit {
  const movement = movements.get(movementID)
  if (!movement || !coreTypes.has(movement.entityType)) return 'none'
  const fix = corrections[movement.id]
  if ([...movement.primaryMuscles, ...(fix?.muscles ?? [])].some((muscle) => trunkMuscles.has(muscle))) return 'direct'
  if (fix?.core) return fix.core
  const kit = [...movement.equipment, ...movement.equipmentAnyOf.flat()]
  if (movement.stabilityDemand <= 1 || movement.equipment.some((item) => item.endsWith('_machine') || item === 'reformer')) return 'none'
  if (kit.some((item) => hangingKit.has(item))) return 'indirect'
  if (pressesAndPulls.has(movement.pattern) && movement.equipment.some((item) => item === 'bench' || item === 'adjustable_bench')) return 'none'
  // A free weight pushed away from the chest or pulled from overhead is worked lying down.
  if ((movement.pattern === 'horizontal_push' || movement.pattern === 'vertical_pull') && kit.some((item) => freeWeights.has(item))) return 'none'
  if ([...movement.secondaryMuscles, ...movement.stabilizerMuscles].some((muscle) => trunkMuscles.has(muscle))) return 'indirect'
  return isolationPatterns.has(movement.pattern) ? 'none' : 'indirect'
}

function positive(value: number | null | undefined): boolean {
  return value != null && Number.isFinite(value) && value > 0
}

export function hasPerformedWorkoutFacts(log: WorkoutLog): boolean {
  return !log.skipped && (positive(log.reps) || positive(log.duration_seconds)
    || positive(log.distance_meters) || positive(log.contacts)
    || (positive(log.rounds) && positive(log.work_seconds)))
}

/**
 * Resolve only a stored catalogue ID. A familiar-looking free-text name is not evidence.
 * `current` applies the rules from the rules day on: trunk work feeds Core, and a skill or balance
 * drill ticked done feeds the bar of its muscles. Days before it keep the rules they were scored by.
 */
export function performedWorkoutTypes(log: WorkoutLog, current = false): PerformedWorkoutType[] {
  if (log.skipped || !log.movement_id) return []
  if (cardioIDs.has(log.movement_id)) {
    return positive(log.duration_seconds) && positive(log.distance_meters) ? ['cardio'] : []
  }
  const movement = movements.get(log.movement_id)
  if (!movement) return []
  // A mobility or yoga sequence is the row a person's own recovery routine uses. It logs as done
  // or not done like the other two, so it earns the same credit.
  const mobilityFlow = movement.entityType === 'movement_sequence'
    && movement.disciplines.some((discipline) => discipline === 'mobility' || discipline === 'yoga')
  if (movement.entityType === 'mobility_drill' || movement.entityType === 'yoga_pose' || mobilityFlow) {
    // These catalogue modes explicitly support a completed checkmark instead
    // of measured time. Retain that evidence without inventing any duration.
    return ['mobility']
  }
  if (movement.entityType === 'conditioning_complex') {
    return positive(log.rounds) && positive(log.work_seconds) ? ['cardio'] : []
  }
  // Drills log like mobility work, time or a done tick, so done is enough.
  if (current && movement.entityType === 'balance_drill') return ['balance']
  const performed = current && movement.entityType === 'skill_drill' ? true
    : movement.entityType === 'resistance_dynamic' ? positive(log.reps)
      : movement.entityType === 'resistance_isometric'
        ? positive(log.duration_seconds) || positive(log.distance_meters)
        : movement.entityType === 'plyometric' ? positive(log.contacts) || positive(log.reps) : false
  if (!performed) return []
  const muscles = current ? [...movement.primaryMuscles, ...(corrections[movement.id]?.muscles ?? [])] : movement.primaryMuscles
  const upper = current ? currentUpperMuscles : upperMuscles
  const types: PerformedWorkoutType[] = []
  if (muscles.some((muscle) => upper.has(muscle))) types.push('upper')
  if (muscles.some((muscle) => lowerMuscles.has(muscle))) types.push('legs_a')
  if (current && coreCredit(movement.id) === 'direct') types.push('core')
  if (current && muscles.some((muscle) => balanceMuscles.has(muscle))) types.push('balance')
  return types
}

/** Distinguish missing historical detail from explicit evidence of no work. */
export function recordedWorkoutQuality(session: WorkoutSession, logs: WorkoutLog[], current = false): number {
  if (!session.completed) return 0
  const notes = withoutWorkoutTimingMetadata(session.notes)
  const external = notes === 'Completed externally from the APEX guided player'
    || notes === 'Completed externally from the FITR MAX guided player'
  if (logs.length > 0 && !external
    && !logs.some((log) => hasPerformedWorkoutFacts(log) || performedWorkoutTypes(log, current).length > 0)) return 0
  const quality = session.quality_score
  if (!Number.isFinite(quality) || quality < 0) return 0
  if (quality === 0 && (logs.length === 0 || external)) return 1
  return Math.min(1, quality)
}

export function workoutActivityDomain(type: string): PerformedWorkoutType | null {
  if (['push', 'pull', 'upper'].includes(type)) return 'upper'
  if (['legs_a', 'legs_b'].includes(type)) return 'legs_a'
  if (['mobility', 'fix'].includes(type)) return 'mobility'
  if (['t25', 'cardio'].includes(type)) return 'cardio'
  if (type === 'core' || type === 'balance') return type
  return null
}
