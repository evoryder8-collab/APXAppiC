import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { guidedFrame } from '../src/lib/guidedMotion.ts'

test('deck squat and depth jump lower before the drive and pause only after the return', () => {
  const block = {
    exercise: { rep_unit: 'reps', tempo_down_s: 3, tempo_up_s: 1, tempo_pause_s: 1 },
    repDuration: 5, targetReps: 2,
  } as Parameters<typeof guidedFrame>[1]
  const source = JSON.parse(readFileSync(new URL('../tools/exercise-pose-orientation.json', import.meta.url), 'utf8'))
  for (const [id, turn] of [['kettlebell_deck_squat', 4], ['depth_jump', 2]] as const) {
    assert.equal(source[id].first, 'eccentric', id)
    assert.equal(source[id].pause, 'concentric', id)
    assert.equal(source[id].turn ?? 4, turn, id)
    assert.deepEqual([0, .75, 1.5, 2.25, 3, 3.25, 3.5, 3.75, 4, 4.75, 5]
      .map(time => guidedFrame(id, block, time)), turn === 4
      ? [0, 1, 2, 3, 4, 5, 6, 7, 0, 0, 0]
      : [0, 0, 1, 1, 2, 3, 5, 6, 0, 0, 0], id)
  }
})

test('the clean and jerk reaches overhead lockout before its prescribed pause', () => {
  const block = {
    exercise: { rep_unit: 'reps', tempo_down_s: 1, tempo_up_s: 3, tempo_pause_s: 1 },
    repDuration: 5.4, targetReps: 2,
  } as Parameters<typeof guidedFrame>[1]
  assert.deepEqual([0, .5, 1, 1.5, 2, 2.5, 3, 3.9, 4, 4.5, 5]
    .map(t => guidedFrame('clean_and_jerk', block, t)), [0, 1, 2, 3, 4, 5, 6, 6, 6, 7, 0])
})

test('one counted press traverses only the selected arm’s outward and return poses', () => {
  const id = 'alternating_dumbbell_bench_press'
  const block = {
    exercise: { rep_unit: 'reps', tempo_down_s: 3, tempo_up_s: 1, tempo_pause_s: 0 },
    repDuration: 4.4, targetReps: 2,
  } as Parameters<typeof guidedFrame>[1]
  const times = [0, 1 / 3, 2 / 3, 1, 2, 3, 4, 4.4]
  assert.deepEqual(times.map(t => guidedFrame(id, { ...block, side: 'right' }, t)), [0, 1, 2, 3, 2, 1, 0, 0])
  assert.deepEqual(times.map(t => guidedFrame(id, { ...block, side: 'left' }, t)), [4, 5, 6, 7, 6, 5, 4, 4])
  assert.deepEqual([0, 1, 4.4, 5.4].map(t => guidedFrame(id, block, t)), [0, 3, 4, 7])
  assert.equal(guidedFrame(id, { ...block, targetReps: 1 }, 20), 0)
  assert.equal(guidedFrame(id, { ...block, targetReps: 2 }, 20), 4)
  const unpaced = { ...block, exercise: { ...block.exercise, tempo_down_s: 0, tempo_up_s: 0 } }
  assert.deepEqual([0, 2, 4, 6].map(t => guidedFrame(id, unpaced, t)), [0, 3, 4, 7])

  const floorPress = 'kettlebell_alternating_floor_press'
  const floorBlock = { ...block, repDuration: 5.4, exercise: { ...block.exercise, tempo_pause_s: 1 } }
  assert.deepEqual([0, 1, 1.9, 5].map(t => guidedFrame(floorPress, { ...floorBlock, side: 'right' }, t)), [0, 3, 3, 0])
  assert.deepEqual([0, 1, 1.9, 5].map(t => guidedFrame(floorPress, { ...floorBlock, side: 'left' }, t)), [4, 7, 7, 4])
})
