/*
 * Exports the timings a guided session runs on, for the native player.
 *
 * The web player and the native one had drifted into the same defect from the
 * same source: side switches fired only for exercises whose *name* matched a
 * regex for split squats, and lasted a fixed three seconds. Fixing that needs
 * per-movement facts -- how long the kit takes to reposition, how hard the
 * movement is, how long the next one takes to set up -- so those facts have to
 * reach Swift rather than being guessed again on the other side.
 *
 * Re-run after editing tools/movement-library.py and regenerating movements.ts:
 *
 *   node --experimental-strip-types ios/APEXNative/Tools/generate-movement-timing.mts
 */
import { writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { movementPacing, transitionAliases } from '../../../src/lib/sessionShape.ts'
import {
  CARDIO_MODALITIES,
  CARDIO_ALIASES,
  MOVEMENTS,
  MOVEMENT_ALIASES,
} from '../../../src/data/movements.ts'
import { coreCredit } from '../../../src/lib/performedWorkoutAttribution.ts'

const here = dirname(fileURLToPath(import.meta.url))
const out = join(here, '..', 'APEX', 'Resources', 'movement-timing.json')

/* Kit that has to be moved, re-pinned or walked around before the second side
 * can start. Kept in step with sessionShape.ts. */
const REPOSITIONING = new Set([
  'bench', 'adjustable_bench', 'plyo_box', 'step', 'cable_stack', 'rack',
  'smith_machine', 'landmine', 'reformer', 'chair', 'anchor_point',
])

/* Tempo and rest by goal, decided once on the website. Many movements share
 * one row, so each names its row in `pacings` instead of repeating it. */
const pacings: string[] = []
const pacingRow = (row: string) => {
  if (!pacings.includes(row)) pacings.push(row)
  return pacings.indexOf(row)
}
const pacing = (m: typeof MOVEMENTS[number]) => Object.fromEntries(
  (['rebuild', 'hypertrophy', 'strength', 'endurance'] as const)
    .map((intent) => [intent, pacingRow(JSON.stringify(movementPacing(m, intent)))]),
)

const movements = MOVEMENTS.map((m) => ({
  id: m.id,
  name: m.name,
  setup_seconds: m.setupSeconds,
  fatigue_cost: m.fatigueCost,
  unilateral: m.unilateral,
  repositioning: [...m.equipment, ...m.equipmentAnyOf.flat()]
    .some((item) => REPOSITIONING.has(item)),
  /* How the movement is dosed. The player was treating everything as sets of
   * timed reps, so a stretch flow held for eleven minutes was told "APEX paces
   * you: 1s up, 2s down" and then asked how many reps and kilograms it took. */
  prescription_mode: m.prescriptionMode,
  loadable: m.loadable,
  entity_type: m.entityType,
  disciplines: m.disciplines,
  primary_muscles: m.primaryMuscles,
  /* Decided once, on the website, from fields this file does not carry. */
  core_credit: coreCredit(m.id),
  prescription: m.prescription,
  pacing: pacing(m),
})).concat(CARDIO_MODALITIES.map((modality) => ({
  id: modality.id,
  name: modality.name,
  setup_seconds: 0,
  fatigue_cost: 1,
  unilateral: false,
  repositioning: false,
  prescription_mode: 'distance',
  loadable: false,
  entity_type: 'cardio_modality',
  disciplines: ['cardio'],
  primary_muscles: [],
  core_credit: 'none' as const,
  prescription: 'duration_distance',
  pacing: {},
})))

const aliases = {
  ...MOVEMENT_ALIASES,
  ...Object.fromEntries(Object.entries(CARDIO_ALIASES).map(([name, value]) => [name, value.modality])),
}

writeFileSync(out, JSON.stringify({
  generated_note: 'Generated from src/data/movements.ts. Do not edit by hand.',
  pacings: pacings.map((row) => JSON.parse(row)),
  movements,
  aliases,
  transitionAliases,
}, null, 1))

console.log(`wrote ${movements.length} movements, ${Object.keys(aliases).length} aliases`)
