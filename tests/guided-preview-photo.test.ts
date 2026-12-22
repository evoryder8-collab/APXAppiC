import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import { previewPhotoID } from '../src/lib/guidedPreviewPhoto.ts'
import { isGuidedVideoSynchronized, shouldSeekGuidedVideo } from '../src/lib/guidedMotion.ts'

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

test('a generated exercise shows a picture only when the picture is the same movement', () => {
  const same = {
    'Band Hip Hinge': 'band_good_morning', 'Chest-Supported Row': 'chest_supported_row', 'Controlled Chair Squat': 'sit_to_stand',
    'Easy Walk': 'walk', 'Farmer Carry': 'farmers_carry', 'Lat Pulldown': 'lat_pulldown', 'March in Place': 'marching_in_place',
    'Pain-Free Joint Circles': 'joint_circles', 'Supported Sit-to-Stand': 'sit_to_stand', 'Wall Shoulder Slide': 'wall_slide',
    'Weighted Vest March': 'marching_in_place', 'Weighted Vest Push-Up': 'weighted_push_up', 'Weighted Vest Squat': 'bodyweight_squat',
  }
  for (const [name, id] of Object.entries(same)) assert.equal(previewPhotoID({ name, movement_id: null }), id, name)
  const other = {
    'Assisted Pull-Up': 'band_assisted_pull_up', 'Backpack Front Squat': 'goblet_squat', 'Gentle Mobility Flow': 'mobility_flow',
    'Hip Thrust': 'hip_thrust_barbell', 'Incline Pike Press': 'pike_push_up', 'Prone Lat Sweep': 'band_lat_pulldown',
    'Supported Calf Raise': 'standing_calf_raise', 'Supported Reverse Lunge': 'reverse_lunge',
    'Supported Split Squat': 'split_squat', 'Towel Isometric Row': 'towel_door_row',
  }
  for (const [name, id] of Object.entries(other)) for (const movement_id of [null, id]) {
    assert.equal(previewPhotoID({ name, movement_id }), null, name)
  }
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

test('guided video seek gate and synchronization guard prevent caption drift on slow connections', () => {
  // Slow-connection seek guard: never seek while frames have not decoded or while a seek is in flight.
  assert.equal(shouldSeekGuidedVideo({ currentTime: 0, targetSeconds: 2.5, playing: true, readyState: 0, seeking: false, buffered: [] }), false)
  assert.equal(shouldSeekGuidedVideo({ currentTime: 0, targetSeconds: 2.5, playing: true, readyState: 1, seeking: false, buffered: [[0, 2.4]] }), false)
  assert.equal(shouldSeekGuidedVideo({ currentTime: 0, targetSeconds: 2.5, playing: true, readyState: 3, seeking: true, buffered: [[0, 25]] }), false)
  // On a stalled slow download (readyState 2), never seek outside the buffered range.
  assert.equal(shouldSeekGuidedVideo({ currentTime: 1.5, targetSeconds: 4.0, playing: true, readyState: 2, seeking: false, buffered: [[0, 2.4]] }), false)
  assert.equal(shouldSeekGuidedVideo({ currentTime: 0.5, targetSeconds: 1.5, playing: true, readyState: 2, seeking: false, buffered: [[0, 2.4]] }), true)
  // On a ready connection (readyState >= 3), sync normal drift (>0.13s) and paused frame (>0.04s).
  assert.equal(shouldSeekGuidedVideo({ currentTime: 5.0, targetSeconds: 5.08, playing: true, readyState: 4, seeking: false, buffered: [[0, 25]] }), false)
  assert.equal(shouldSeekGuidedVideo({ currentTime: 5.0, targetSeconds: 5.2, playing: true, readyState: 4, seeking: false, buffered: [[0, 25]] }), true)
  assert.equal(shouldSeekGuidedVideo({ currentTime: 5.0, targetSeconds: 5.06, playing: false, readyState: 2, seeking: false, buffered: [[0, 25]] }), true)

  // Hide the caption whenever seeking, unready, or stalled >1.25s behind.
  assert.equal(isGuidedVideoSynchronized({ currentTime: 2.0, targetSeconds: 2.0, readyState: 2, seeking: false, loopSeconds: 25 }), false)
  assert.equal(isGuidedVideoSynchronized({ currentTime: 2.0, targetSeconds: 2.0, readyState: 4, seeking: true, loopSeconds: 25 }), false)
  assert.equal(isGuidedVideoSynchronized({ currentTime: 2.0, targetSeconds: 11.5, readyState: 4, seeking: false, loopSeconds: 25 }), false)
  assert.equal(isGuidedVideoSynchronized({ currentTime: 11.2, targetSeconds: 11.5, readyState: 3, seeking: false, loopSeconds: 25 }), true)
  // Wrap-around across the 25s -> 0s loop boundary stays synchronized.
  assert.equal(isGuidedVideoSynchronized({ currentTime: 24.8, targetSeconds: 0.2, readyState: 4, seeking: false, loopSeconds: 25 }), true)
  assert.equal(isGuidedVideoSynchronized({ currentTime: 0.0, targetSeconds: undefined, readyState: 3, seeking: false }), true)
})
