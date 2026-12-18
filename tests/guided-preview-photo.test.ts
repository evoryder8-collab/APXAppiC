import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import { previewPhotoID } from '../src/lib/guidedPreviewPhoto.ts'
import { shouldSeekGuidedVideo } from '../src/lib/guidedMotion.ts'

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

test('website player keeps Done clear of Already finished, holds video during voice intro, uses still poster, and hides caption on clip failure', async () => {
  const { readFileSync } = await import('node:fs')
  const player = readFileSync(new URL('../src/pages/Player.tsx', import.meta.url), 'utf8')
  const motion = readFileSync(new URL('../src/components/workout/GuidedMotion.tsx', import.meta.url), 'utf8')
  const alreadyFinishedTag = player.slice(player.indexOf('onClick={openAlreadyFinished}') - 80, player.indexOf('data-already-finished') + 40)
  assert.doesNotMatch(alreadyFinishedTag, /\bfixed\b/, 'Already finished button must stay in flow so it never covers Done on small screens')
  assert.match(player, /setAnnouncementReady/, 'Player must pause GuidedMotion while the spoken intro holds the clock')
  const blockViewCall = player.slice(player.indexOf('<BlockView'), player.indexOf('onPause={(p)'))
  assert.match(blockViewCall, /setAnnouncementReady/, 'BlockView must receive the spoken-intro hold state for GuidedMotion')
  assert.match(motion, /poster=/, 'GuidedVideo must pass the shipped still as poster for slow connections')
  assert.match(motion, /readyState/, 'GuidedVideo must avoid repeatedly seeking before video frames have loaded')
  const postureBranch = motion.slice(motion.indexOf('if (id === postureCircuit.stem'), motion.indexOf("if (id !== 'flying_lunge'"))
  assert.match(postureBranch, /caption=/, 'Posture circuit caption must be owned by GuidedVideo so it hides when the clip fails')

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
})
