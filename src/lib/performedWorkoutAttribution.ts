import { withoutWorkoutTimingMetadata } from './workoutTimingMetadata.ts'
import { CARDIO_MODALITIES, MOVEMENTS } from '../data/movements.ts'
import type { WorkoutLog, WorkoutSession } from './types.ts'

/** These are game-index activity domains, never measured physical capacity. */
export type PerformedWorkoutType = 'upper' | 'legs_a' | 'mobility' | 'cardio' | 'core' | 'balance'

const movements = new Map(MOVEMENTS.map((movement) => [movement.id, movement]))
const cardioIDs = new Set(CARDIO_MODALITIES.map((movement) => movement.id))
const lowerMuscles = new Set(['hamstrings', 'glutes', 'quadriceps', 'glute_medius', 'calves', 'soleus', 'adductors', 'hip_flexors', 'tibialis'])
const upperMuscles = new Set(['chest', 'front_delts', 'triceps', 'lats', 'upper_back', 'biceps', 'forearms', 'lower_traps', 'traps', 'side_delts', 'rear_delts', 'rotator_cuff', 'mid_traps'])
/* From the rules day: the neck is upper-body work, the trunk feeds Core and the foot's arch feeds Joint. */
const currentUpperMuscles = new Set([...upperMuscles, 'neck'])
const trunkMuscles = new Set(['core', 'obliques', 'erectors', 'spinal_erectors', 'full_body'])
const balanceMuscles = new Set(['foot_intrinsics'])
// shortcut: the catalogue lists German Hang under "hips" only; it loads the shoulders, chest and biceps in
// extension. Correct its muscles in tools/exercise_enrichment.py when the movement library is next regenerated.
const correctedMuscles: Record<string, string[]> = { german_hang: ['front_delts', 'chest', 'biceps'] }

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
  const muscles = current ? [...movement.primaryMuscles, ...(correctedMuscles[movement.id] ?? [])] : movement.primaryMuscles
  const upper = current ? currentUpperMuscles : upperMuscles
  const types: PerformedWorkoutType[] = []
  if (muscles.some((muscle) => upper.has(muscle))) types.push('upper')
  if (muscles.some((muscle) => lowerMuscles.has(muscle))) types.push('legs_a')
  if (current && muscles.some((muscle) => trunkMuscles.has(muscle))) types.push('core')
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
