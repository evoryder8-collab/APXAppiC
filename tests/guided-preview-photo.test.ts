import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import { previewPhotoID } from '../src/lib/guidedPreviewPhoto.ts'

test('all catalog movements map to shipped artwork; legacy names, substitutions and custom movements stay distinct', () => {
  const folder = '../ios/APEXNative/APEX/Resources/GuidedArtwork/'
  for (const exercise of EXERCISE_CATALOG) {
    const id = previewPhotoID({ name: exercise.name, movement_id: exercise.movementID })
    assert.ok(id && ['', '-1'].some(suffix => existsSync(new URL(folder + id + suffix + '.webp', import.meta.url))), exercise.name)
  }
  assert.equal(previewPhotoID({ name: 'Weighted Dumbbell Hip Thrust' }), 'hip_thrust_dumbbell')
  for (const name of ['B-Stance or Single-Leg Hip Thrust', 'Single-Leg or B-Stance Hip Thrust']) {
    assert.equal(previewPhotoID({ name }), 'b_stance_hip_thrust')
    for (const movement_id of ['b_stance_hip_thrust', 'single_leg_hip_thrust_bodyweight']) {
      assert.equal(previewPhotoID({ name, movement_id }), movement_id)
    }
  }
  assert.equal(previewPhotoID({ name: 'Any 10-min HIIT video', movement_id: 'burpee' }), null)
  assert.equal(previewPhotoID({ name: 'My custom exercise' }), null)
})

test('the posture circuit has its own example even with a placeholder logging ID', () => {
  for (const movement_id of [null, '', 'bird_dog', 'joint_circles']) {
    assert.equal(previewPhotoID({ name: 'Posture and Wrist Circuit', movement_id }), 'posture_wrist_circuit')
  }
  assert.equal(previewPhotoID({ name: 'Bird-Dog', movement_id: 'bird_dog' }), 'bird_dog')
  for (const ext of ['mp4', 'webp']) {
    assert.ok(existsSync(new URL('../ios/APEXNative/APEX/Resources/GuidedArtwork/posture_wrist_circuit.' + ext, import.meta.url)))
  }
})

test('feet elevated demonstrations survive legacy spellings and combined programme rows', () => {
  for (const name of ['Feet Elevated Push-ups', 'Feet Elevated Pushups', 'Weighted or Feet-Elevated Push-Up',
    'Weighted/Feet-Elevated Push-Ups', 'Close-grip or feet-elevated push-ups', 'Decline Push-Ups']) {
    for (const movement_id of [null, '', 'push_up', 'feet_elevated_push_up', 'feet_elevated_pushups', 'weighted_push_up']) {
      assert.equal(previewPhotoID({name, movement_id}), 'feet_elevated_push_up', name)
    }
  }
  assert.equal(previewPhotoID({name:'Feet Elevated Push-ups', movement_id:'barbell_bench_press'}), 'barbell_bench_press')
  assert.equal(previewPhotoID({name:'Weighted Pushups'}), 'weighted_push_up')
})
