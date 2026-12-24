import { EXERCISE_CATALOG } from '../data/exerciseCatalog.ts'
import { isFocusT25Name } from './focusT25.ts'
import rules from '../../ios/APEXNative/APEX/Resources/GuidedArtwork/lookup.json' with { type: 'json' }

const key = (value: string) => value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim()
const ids = new Set(EXERCISE_CATALOG.map(item => item.movementID))
const excluded = new Set(rules.excluded.map(key))
export const postureCircuit = rules.postureCircuit
export const isPostureCircuit = (exercise: { name: string }) => key(exercise.name) === key(postureCircuit.name)
// Some plans store the first option's ID for a choice of two exercises.
// Resolve the demonstration only. Keep the original exercise on the receipt.
const elevatedNames = new Set(rules.elevatedPushUps.flatMap(prefix =>
  rules.pushUpEndings.map(suffix => key(prefix + ' ' + suffix))))
const names = new Map<string, string | null>()
function register(label: string, id: string) {
  const name = key(label)
  names.set(name, !names.has(name) || names.get(name) === id ? id : null)
}
for (const item of EXERCISE_CATALOG) {
  for (const label of [item.name, item.name + 's', ...Object.values(item.names)]) register(label, item.movementID)
}
for (const [label, id] of Object.entries(rules.aliases)) register(label, id)

export function previewPhotoID(exercise: { name: string; movement_id?: string | null }) {
  if (isPostureCircuit(exercise)) return postureCircuit.stem
  if (isFocusT25Name(exercise.name) || excluded.has(key(exercise.name))) return null
  if (elevatedNames.has(key(exercise.name)) &&
    (!exercise.movement_id || ['push_up', 'weighted_push_up', 'close_grip_push_up'].includes(exercise.movement_id) ||
      elevatedNames.has(key(exercise.movement_id)))) {
    return 'feet_elevated_push_up'
  }
  if (exercise.movement_id) return ids.has(exercise.movement_id) ? exercise.movement_id : null
  return ids.has(exercise.name) ? exercise.name : names.get(key(exercise.name)) ?? null
}
