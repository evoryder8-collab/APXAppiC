import { importedActivityType } from './healthImport.ts'
import { performedWorkoutObservations } from './strengthProgress.ts'
import type { AppData, ImportedActivity, ImportedActivityKind } from './types'

export type TrainingType = 'Resistance' | 'Cardio' | 'Mobility'

/** The kind of training each Health workout kind is. */
export const recordingModes: Record<ImportedActivityKind, TrainingType> = { strength: 'Resistance', endurance: 'Cardio', mobility: 'Mobility' }

/** The kind of training a recording is; null for one Health files under no kind ("Other"). */
export function recordingMode(activity: ImportedActivity): TrainingType | null {
  const kind = importedActivityType(activity)?.kind
  return kind ? recordingModes[kind] : null
}

export type Observation = ReturnType<typeof performedWorkoutObservations> extends Generator<infer O> ? O : never

/** What one performed set is, as the profile reads it; null for work the catalogue cannot identify. */
export function observationMode({ name, movement, loadedWeight, repBased, reps }: Observation): { mode: TrainingType; running: boolean } | null {
  const type = movement.entityType
  if (movement.descriptor.kind === 'cardio' || type === 'conditioning_complex') {
    return { mode: 'Cardio', running: movement.descriptor.movementId === 'run_outdoor'
      || (movement.descriptor.movementId === 'treadmill' && /\brun(?:ning)?\b/i.test(name)) }
  }
  if (type === 'mobility_drill' || type === 'yoga_pose' || type === 'balance_drill') return { mode: 'Mobility', running: false }
  const supportedResistance = type === 'resistance_isometric' || (repBased && reps != null
    && (type === 'resistance_dynamic' || (!type && (movement.family != null || loadedWeight != null))))
  return supportedResistance ? { mode: 'Resistance', running: false } : null
}

/** The kinds of training each finished workout's performed sets name, by workout id. */
export function workoutModes(data: Pick<AppData, 'workout_sessions' | 'workout_logs' | 'exercises'>, ownerId: string): Map<string, Set<TrainingType>> {
  const modes = new Map<string, Set<TrainingType>>()
  for (const observation of performedWorkoutObservations({ ...data, profile: { user_id: ownerId } })) {
    const mode = observationMode(observation)?.mode
    if (mode) modes.set(observation.session.id, (modes.get(observation.session.id) ?? new Set<TrainingType>()).add(mode))
  }
  return modes
}
