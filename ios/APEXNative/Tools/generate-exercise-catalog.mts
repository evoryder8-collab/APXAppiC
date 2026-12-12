/*
 * Exports the web exercise catalogue as JSON for the native builder.
 *
 * Transcribing a hundred-plus movements into Swift by hand would drift from
 * the web the first time either side changed. Generating it keeps one source
 * of truth. Re-run after editing src/data/exerciseCatalog.ts:
 *
 *   node --experimental-strip-types ios/APEXNative/Tools/generate-exercise-catalog.mts
 */
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  EXERCISE_CATALOG,
  EXERCISE_CATEGORIES,
  EXERCISE_CATEGORY_ORDERS,
  hingeOptions,
} from '../../../src/data/exerciseCatalog.ts'

const here = dirname(fileURLToPath(import.meta.url))
const out = join(here, '..', 'APEX', 'Resources', 'exercise-catalog.json')

// Preserve native translations that have no equivalent in the three-language web catalogue.
const previous: typeof EXERCISE_CATALOG = existsSync(out) ? JSON.parse(readFileSync(out, 'utf8')).exercises : []
const existing = new Map(previous.map(item => [item.id, item]))
const exercises = EXERCISE_CATALOG.map(item => {
  const prior = existing.get(item.id)
  if (!prior || prior.name !== item.name) return item
  const names = { ...prior.names, ...item.names }
  if (prior.names.ro.toLowerCase() === names.ro.toLowerCase()) names.ro = prior.names.ro
  return { ...item, names }
})

writeFileSync(out, JSON.stringify({
  generated_note: 'Generated from src/data/exerciseCatalog.ts. Do not edit by hand.',
  categories: EXERCISE_CATEGORIES,
  categoryOrders: EXERCISE_CATEGORY_ORDERS,
  exercises,
  hingeOptions,
}, null, 1))

console.log(`wrote ${EXERCISE_CATALOG.length} exercises, ${EXERCISE_CATEGORIES.length} categories`)
