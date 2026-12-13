import test from 'node:test'
import assert from 'node:assert/strict'
import { readdirSync } from 'node:fs'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import { flyingLungePlayback, guidedFrame, illustrativeRepSeconds, showsExamplePace } from '../src/lib/guidedMotion.ts'
import { previewPhotoID } from '../src/lib/guidedPreviewPhoto.ts'
import { timedSeconds, usesAutomaticCadence } from '../src/lib/playerTimeline.ts'
import loopSeconds from '../ios/APEXNative/APEX/Resources/GuidedArtwork/loop-seconds.json' with { type: 'json' }
import demoSeconds from '../ios/APEXNative/APEX/Resources/GuidedArtwork/demo-seconds.json' with { type: 'json' }
import movementTiming from '../ios/APEXNative/APEX/Resources/movement-timing.json' with { type: 'json' }

const block = {
  exercise: { rep_unit: 'reps', tempo_down_s: 3, tempo_up_s: 1, tempo_pause_s: 1 },
  repDuration: 5.4, targetReps: 2,
} as Parameters<typeof guidedFrame>[1]

test('Flying Lunge plays forward through a custom descent, a bottom hold, the real ascent and reset', () => {
  const play = (t: number) => flyingLungePlayback(block!, t)
  assert.deepEqual(play(1.5), { seconds: 1, rate: 2 / 3 })
  assert.deepEqual(play(3.5), { seconds: 2, rate: 0 })
  assert.deepEqual(play(4.5), { seconds: 2.5, rate: 1 })
  assert.deepEqual(play(5.25), { seconds: 3.25, rate: 1 })
  assert.deepEqual(play(5.4), { seconds: 0, rate: 2 / 3 })
  assert.deepEqual(play(10.8), { seconds: 0, rate: 0 })
})

test('motion follows both travel directions, the prescribed pause, reset and set finish', () => {
  const frame = (id: string, t: number) => guidedFrame(id, block, t)
  assert.deepEqual([0, 1.5, 3, 3.9, 4.5, 5, 5.3].map(t => frame('flying_lunge', t)),
    [0, 4, 7, 7, 4, 0, 0])
  assert.deepEqual([0, 1.5, 3, 3.9, 4.5, 5, 5.3, 6.9, 11].map(t => frame('push_up', t)),
    [0, 4, 7, 7, 4, 0, 0, 4, 0])
  assert.deepEqual([0, 0.5, 1.3, 2, 3.5, 5].map(t => frame('hammer_curl', t)), [0, 4, 4, 7, 4, 0])
  assert.deepEqual([0, 1, 1.9, 3.5, 5].map(t => frame('glute_bridge', t)), [0, 7, 7, 4, 0])
  assert.deepEqual([0, .75, 1.5, 2.25, 3, 3.99, 4, 4.25, 4.5, 4.75, 5, 5.3]
    .map(t => frame('kettlebell_lateral_squat', t)), [0, 1, 2, 3, 4, 4, 4, 5, 6, 7, 0, 0])
  assert.equal(frame('unmapped', 1), null)
  assert.equal(frame('push_up', NaN), null)
  assert.equal(guidedFrame('push_up', { ...block, exercise: { ...block.exercise, rep_unit: 'seconds' } }, 1), 4)
})

test('unpaced rep prescriptions show an illustrative cycle with the authored sheet layout', () => {
  const unpaced = { ...block, exercise: { ...block.exercise, tempo_down_s: 0, tempo_up_s: 0 } }
  for (const [id, expected] of Object.entries({ kettlebell_swing: [0, 4, 7, 3], box_jump: [0, 2, 4, 6] })) {
    const duration = illustrativeRepSeconds(id)
    assert.equal(showsExamplePace(id, unpaced), true)
    assert.equal(showsExamplePace(id, block), false)
    assert.deepEqual([0, 0.27, 0.5, 0.77].map(phase => guidedFrame(id, unpaced, duration * phase)), expected)
  }
  const repIDs = new Set(EXERCISE_CATALOG.filter(e => e.unit === 'reps').map(e => e.movementID))
  const unpacedIDs = movementTiming.movements.filter(m => repIDs.has(m.id) && m.prescription_mode !== 'tempo_reps').map(m => m.id)
  assert.deepEqual(new Set(unpacedIDs), new Set(Object.keys(demoSeconds)))
})
test('continuous demonstrations loop without advancing the workout target', () => {
  const seconds = loopSeconds.burpee
  assert.ok(seconds > 0)
  const exercise = { ...block.exercise, rep_unit: 'seconds' as const, rep_min: 30, rep_max: 30 }
  const timed = { ...block, exercise, timed: timedSeconds(exercise) }
  assert.equal(timed.timed, 30)
  assert.equal(usesAutomaticCadence(exercise), false)
  for (const rep_unit of ['metres', 'steps', 'rounds'] as const) {
    assert.equal(usesAutomaticCadence({ ...exercise, rep_unit }), false)
    assert.equal(timedSeconds({ ...exercise, rep_unit }), null)
  }
  assert.equal(guidedFrame('burpee', timed, seconds), 0)
  assert.equal(guidedFrame('burpee', timed, seconds * 20.55), 4)
  assert.equal(guidedFrame('burpee', timed, -5), 0)
  assert.equal(guidedFrame('plank', timed, 1), null)
})

test('all motion assets have a matching exercise and usable cadence or full cycle', () => {
  const files = readdirSync(new URL('../ios/APEXNative/APEX/Resources/GuidedArtwork/', import.meta.url))
  const ids = files.filter(f => f.endsWith('-motion.webp')).map(f => f.slice(0, -'-motion.webp'.length))
  const expected = EXERCISE_CATALOG.filter(item => item.unit === 'reps').map(item => item.movementID)
  assert.deepEqual(new Set(ids), new Set([...expected, ...Object.keys(loopSeconds)]))
  for (const id of expected) {
    const item = EXERCISE_CATALOG.find(item => item.movementID === id)
    assert.ok(item, id)
    assert.equal(previewPhotoID({ name: item.name, movement_id: id }), id)
    const poses = new Set((['left', 'right'] as const).flatMap(side =>
      Array.from({ length: 54 }, (_, i) => guidedFrame(id, { ...block, side }, i / 10))))
    assert.deepEqual(poses, new Set([0, 1, 2, 3, 4, 5, 6, 7]), id)
  }
  for (const [id, seconds] of Object.entries(loopSeconds)) {
    const item = EXERCISE_CATALOG.find(item => item.movementID === id)
    assert.ok(item && item.unit !== 'reps', id)
    assert.equal(previewPhotoID({ name: item.name, movement_id: id }), id)
    assert.ok(Number.isFinite(seconds) && seconds > 0, id)
    const timed = { ...block, exercise: { ...block.exercise, rep_unit: item.unit } }
    for (let i = 0; i < 8; i++) {
      assert.equal(guidedFrame(id, timed, seconds * (2 + (i + 0.5) / 8)), i, id)
    }
  }
})
