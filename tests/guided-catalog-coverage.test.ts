import assert from 'node:assert/strict'
import { readdirSync } from 'node:fs'
import test from 'node:test'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import loopSeconds from '../ios/APEXNative/APEX/Resources/GuidedArtwork/loop-seconds.json' with { type: 'json' }

// These movements prescribe maintaining a position. A new catalog exercise
// must deliberately get either an animation or a sustained-pose classification.
const sustainedPositions = new Set([
  'airplane_balance',
  'back_lever_full_hold',
  'back_lever_tuck_hold',
  'boat_pose',
  'bow_pose',
  'brettzel_stretch',
  'bridge_pose',
  'butterfly_stretch',
  'camel_pose',
  'chair_pose',
  'childs_pose',
  'cobra_pose',
  'copenhagen_plank',
  'corpse_pose',
  'couch_stretch',
  'crow_pose',
  'dancer_pose',
  'dead_hang',
  'downward_dog',
  'eagle_pose',
  'extended_side_angle',
  'eyes_closed_balance',
  'figure_four_stretch',
  'forward_fold',
  'frog_stretch',
  'front_lever_advanced_tuck',
  'front_lever_tuck_hold',
  'garland_pose',
  'german_hang',
  'half_moon',
  'happy_baby',
  'hip_flexor_stretch',
  'hollow_body_hold',
  'human_flag_progression',
  'isometric_dip_hold',
  'kettlebell_armbar',
  'kettlebell_hollow_body_hold',
  'l_sit',
  'legs_up_wall',
  'lizard_pose',
  'locust_pose',
  'low_lunge',
  'manna_progression_hold',
  'neck_isometric',
  'open_tuck_l_sit',
  'pigeon_pose',
  'pigeon_stretch',
  'planche_lean',
  'plank',
  'plate_pinch',
  'revolved_triangle',
  'rkc_plank',
  'seated_forward_fold',
  'side_plank',
  'side_plank_knees',
  'single_leg_stand',
  'straddle_l_sit',
  'suitcase_hold',
  'supine_twist',
  'tandem_stance',
  'thread_the_needle_stretch',
  'towel_hang',
  'tree_pose',
  'triangle_pose',
  'tuck_planche_hold',
  'upward_dog',
  'v_sit_hold',
  'wall_handstand_hold',
  'wall_sit',
  'warrior_one',
  'warrior_three',
  'warrior_two',
])

test('every exercise has the artwork its movement requires', () => {
  const files = new Set(readdirSync(new URL('../ios/APEXNative/APEX/Resources/GuidedArtwork/', import.meta.url)))
  const catalogIDs = new Set(EXERCISE_CATALOG.map(item => item.movementID))
  for (const id of sustainedPositions) assert.ok(catalogIDs.has(id), id)
  for (const item of EXERCISE_CATALOG) {
    const id = item.movementID
    assert.ok(id, item.name)
    const held = sustainedPositions.has(id)
    assert.equal(files.has(id + '-motion.webp'), !held, item.name)
    assert.equal(Object.hasOwn(loopSeconds, id), !held && item.unit !== 'reps', item.name)
    if (held) assert.ok(files.has(id + '.webp') || files.has(id + '-1.webp'), item.name)
  }
})
