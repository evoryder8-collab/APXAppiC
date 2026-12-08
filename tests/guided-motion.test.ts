import test from 'node:test'
import assert from 'node:assert/strict'
import { readdirSync } from 'node:fs'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import { guidedFrame } from '../src/lib/guidedMotion.ts'
import { previewPhotoID } from '../src/lib/guidedPreviewPhoto.ts'

const block = {
  exercise: { rep_unit: 'reps', tempo_down_s: 3, tempo_up_s: 1, tempo_pause_s: 1 },
  repDuration: 5.4, targetReps: 2,
} as Parameters<typeof guidedFrame>[1]

test('motion follows both travel directions, the prescribed pause, reset and set finish', () => {
  const frame = (id: string, t: number) => guidedFrame(id, block, t)
  assert.deepEqual([0, 1.5, 3, 3.9, 4.5, 5, 5.3, 6.9, 11].map(t => frame('push_up', t)),
    [0, 4, 7, 7, 4, 0, 0, 4, 0])
  assert.deepEqual([0, 0.5, 1.3, 2, 3.5, 5].map(t => frame('hammer_curl', t)), [0, 4, 4, 7, 4, 0])
  assert.deepEqual([0, 1, 1.9, 3.5, 5].map(t => frame('glute_bridge', t)), [0, 7, 7, 4, 0])
  assert.deepEqual([0, .75, 1.5, 2.25, 3, 3.99, 4, 4.25, 4.5, 4.75, 5, 5.3]
    .map(t => frame('kettlebell_lateral_squat', t)), [0, 1, 2, 3, 4, 4, 4, 5, 6, 7, 0, 0])
  assert.equal(frame('unmapped', 1), null)
  assert.equal(frame('push_up', NaN), null)
  assert.equal(guidedFrame('push_up', { ...block, exercise: { ...block.exercise, rep_unit: 'seconds' } }, 1), null)
})

test('all motion assets have a matching exercise and usable cadence', () => {
  const files = readdirSync(new URL('../ios/APEXNative/APEX/Resources/GuidedArtwork/', import.meta.url))
  const ids = files.filter(f => f.endsWith('-motion.webp')).map(f => f.slice(0, -'-motion.webp'.length))
  const expected = EXERCISE_CATALOG.filter(item => item.unit === 'reps').map(item => item.movementID)
  assert.deepEqual(new Set(ids), new Set(expected))
  for (const id of ids) {
    const item = EXERCISE_CATALOG.find(item => item.movementID === id)
    assert.ok(item, id)
    assert.equal(previewPhotoID({ name: item.name, movement_id: id }), id)
    const poses = new Set(Array.from({ length: 54 }, (_, i) => guidedFrame(id, block, i / 10)))
    assert.deepEqual(poses, new Set([0, 1, 2, 3, 4, 5, 6, 7]), id)
  }
})
