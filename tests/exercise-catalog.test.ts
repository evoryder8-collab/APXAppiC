import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import {
  EXERCISE_CATEGORIES,
  EXERCISE_CATALOG,
  catalogExerciseByName,
  displayExerciseName,
  EXERCISE_CHOICES,
  searchExerciseCatalog,
  shownExerciseName,
} from '../src/data/exerciseCatalog.ts'
import { CARDIO_MODALITIES, MOVEMENTS } from '../src/data/movements.ts'
import { descriptorForExercise } from '../src/lib/exerciseLogging.ts'
import { UI_TRANSLATIONS } from '../src/lib/translations.ts'

test('name-only logs keep each canonical exercise distinct before looser alias matching', () => {
  const missed = [...MOVEMENTS, ...CARDIO_MODALITIES].filter(row =>
    descriptorForExercise({ name: ' ' + row.name.toUpperCase() + ' ' }).movementId !== row.id)
  assert.deepEqual(missed.map(row => row.name), [])
  const explicit = descriptorForExercise({ name: CARDIO_MODALITIES[0].name, movement_id: 'l_sit' })
  assert.equal(explicit.movementId, 'l_sit')
})

test('Flying Lunge searches and logs as supported single-leg work, distinct from reverse and jumping lunges', () => {
  for (const name of ['Flying Lunge', 'Flying Lunges', 'Supported Flying Lunge', 'Supported Floating Lunge',
    'Dumbbell Flying Lunge', 'Single-Dumbbell Flying Lunge']) {
    assert.equal(searchExerciseCatalog(name, 'all')[0]?.id, 'flying_lunge', name)
    assert.equal(catalogExerciseByName(name)?.id, 'flying_lunge', name)
    const descriptor = descriptorForExercise({ name })
    assert.equal(descriptor.movementId, 'flying_lunge')
    assert.equal(descriptor.kind, 'bodyweight')
    assert.equal(descriptor.loadIsPerDumbbell, false)
    assert.deepEqual(descriptor.fields, ['reps', 'signedLoad', 'rir'])
  }
  const item = catalogExerciseByName('Flying Lunge')
  assert.ok(item?.perSide)
  assert.equal(item.unit, 'reps')
  assert.equal(item.loadable, false)
  assert.equal(catalogExerciseByName('Supported Reverse Lunge')?.id, 'reverse_lunge')
  assert.equal(catalogExerciseByName('Jumping Lunge')?.id, 'jumping_lunge')
})

test('the workout studio exposes every canonical movement exactly once', () => {
  const expected = new Set([
    ...MOVEMENTS.map((movement) => movement.id),
    ...CARDIO_MODALITIES.map((modality) => modality.id),
  ])
  const offered = new Set(EXERCISE_CATALOG.map((exercise) => exercise.id))

  assert.equal(EXERCISE_CATALOG.length, 550)
  assert.equal(offered.size, 550)
  assert.deepEqual(offered, expected)
})

test('the workout studio exposes the canonical sport and training filters', () => {
  const offered = new Set(EXERCISE_CATEGORIES.map((category) => category.id))
  for (const category of [
    'hyrox', 'crossfit', 'olympic_weightlifting', 'powerlifting',
    'kettlebell_sport', 'strongman', 'mobility',
  ]) {
    assert.ok(offered.has(category as never), `${category} is missing from the workout studio`)
  }

  const expectedCounts = {
    hyrox: 8,
    crossfit: 40,
    olympic_weightlifting: 7,
    powerlifting: 4,
    kettlebell_sport: 6,
    strongman: 9,
    mobility: 54,
  }
  for (const [category, count] of Object.entries(expectedCounts)) {
    assert.equal(searchExerciseCatalog('', category as never).length, count, category)
  }

  assert.deepEqual(
    searchExerciseCatalog('', 'hyrox' as never).map((exercise) => exercise.id),
    [
      'ski_erg', 'sled_push', 'sled_pull', 'burpee_broad_jump',
      'row_erg', 'kettlebell_farmers_walk', 'sandbag_lunge', 'wall_ball',
    ],
    'the HYROX shelf follows the official station order from SkiErg to Wall Balls',
  )
  assert.deepEqual(
    new Set(searchExerciseCatalog('', 'olympic_weightlifting' as never).map((exercise) => exercise.id)),
    new Set([
      'power_clean', 'power_snatch', 'clean_and_jerk',
      'snatch_grip_romanian_deadlift', 'barbell_split_jerk',
      'barbell_push_jerk', 'barbell_power_jerk',
    ]),
  )
  assert.deepEqual(
    new Set(searchExerciseCatalog('', 'powerlifting' as never).map((exercise) => exercise.id)),
    new Set(['barbell_back_squat', 'barbell_bench_press', 'conventional_deadlift', 'barbell_rack_pull']),
  )
})

test('workout pickers do not silently truncate the canonical library', () => {
  const webBuilder = readFileSync('src/components/CustomWorkoutBuilder.tsx', 'utf8')
  const nativeBuilder = readFileSync('ios/APEXNative/APEX/Features/Training/CustomWorkoutBuilder.swift', 'utf8')
  const nativeManual = readFileSync('ios/APEXNative/APEX/Features/Training/ManualWorkoutLoggerView.swift', 'utf8')

  assert.doesNotMatch(webBuilder, /searchExerciseCatalog\([^\n]+\.slice\(/)
  assert.doesNotMatch(nativeBuilder, /results\.prefix\(/)
  assert.doesNotMatch(nativeManual, /ExerciseCatalog\.search\([^\n]+\.prefix\(/)
})

test('every exercise has Romanian and Thai display names', () => {
  assert.ok(EXERCISE_CATALOG.length >= 80)
  for (const exercise of EXERCISE_CATALOG) {
    assert.ok(displayExerciseName(exercise, 'ro').trim(), `${exercise.id} Romanian name`)
    assert.ok(displayExerciseName(exercise, 'th').trim(), `${exercise.id} Thai name`)
  }
})

test('every exercise result subtitle has readable equipment metadata', () => {
  for (const exercise of EXERCISE_CATALOG) {
    assert.ok(exercise.equipment.trim(), `${exercise.id} equipment`)
    assert.doesNotMatch(exercise.equipment, /_/, `${exercise.id} exposes a storage key`)
  }
  assert.equal(UI_TRANSLATIONS['Leg press']?.ro, 'Presă pentru picioare')
  assert.equal(UI_TRANSLATIONS['Step and dumbbells']?.ro, 'Treaptă și gantere')
  assert.equal(UI_TRANSLATIONS['Leg press']?.th, 'เครื่องเลกเพรส')
  assert.equal(UI_TRANSLATIONS.machine?.ro, 'aparat')
})

test('alternative equipment is never presented as bodyweight', () => {
  const byID = new Map(EXERCISE_CATALOG.map((exercise) => [exercise.id, exercise]))
  assert.equal(byID.get('pallof_press')?.equipment, 'Bands or Cable Stack')
  assert.equal(byID.get('cable_external_rotation')?.equipment, 'Bands or Cable Stack')
  assert.equal(byID.get('hip_abduction')?.equipment, 'Abduction Machine or Bands')
})

test('Romanian partial searches resolve common gym vocabulary', () => {
  assert.ok(searchExerciseCatalog('tra', 'all', 'ro').some((exercise) => exercise.id === 'pull_up'))
  assert.ok(searchExerciseCatalog('fandari', 'all', 'ro').some((exercise) => exercise.id === 'walking_lunge'))
  assert.ok(searchExerciseCatalog('ramat', 'all', 'ro').some((exercise) => exercise.id === 'barbell_row'))
  assert.equal(searchExerciseCatalog('ciocane', 'all', 'ro')[0]?.id, 'hammer_curl')
  assert.ok(searchExerciseCatalog('banda', 'all', 'ro').some((exercise) => exercise.id === 'treadmill'))
  assert.ok(searchExerciseCatalog('gambe', 'all', 'ro').some((exercise) => exercise.id === 'standing_calf_raise'))
  assert.ok(searchExerciseCatalog('gambe', 'all', 'ro').some((exercise) => exercise.id === 'calf_press_leg_press'))
  assert.ok(searchExerciseCatalog('abdomene', 'all', 'ro').some((exercise) => exercise.id === 'machine_crunch'))
  assert.ok(searchExerciseCatalog('aductori', 'all', 'ro').some((exercise) => exercise.id === 'hip_adduction'))
})

test('exercise discovery tolerates common spelling errors', () => {
  assert.ok(searchExerciseCatalog('gammbe', 'all', 'ro').slice(0, 5).some((exercise) => exercise.id === 'standing_calf_raise'))
  assert.ok(searchExerciseCatalog('abdomeen', 'all', 'ro').some((exercise) => exercise.id === 'machine_crunch'))
  assert.ok(searchExerciseCatalog('adutori', 'all', 'ro').some((exercise) => exercise.id === 'hip_adduction'))
  assert.ok(searchExerciseCatalog('chset', 'all', 'en').some((exercise) => exercise.muscles.includes('chest')))
})

// The iPhone test testSearchFindsAMovementTheWayPeopleTypeIt reads the same words.
test('people find a movement the way they type it', () => {
  for (const [typed, id] of [
    ['crunches', 'cable_crunch'], ['sit ups', 'decline_sit_up'], ['situps', 'decline_sit_up'], ['burpees', 'burpee'],
    ['dips', 'dip'], ['squats', 'goblet_squat'], ['planks', 'plank'], ['lunges', 'reverse_lunge'], ['rows', 'barbell_row'],
    ['calf raises', 'standing_calf_raise'], ['push ups', 'push_up'], ['pushups', 'push_up'], ['pull ups', 'pull_up'],
    ['pullups', 'pull_up'], ['pull downs', 'lat_pulldown'], ['bicep curl', 'hammer_curl'], ['curl hammer', 'hammer_curl'],
    ['dumbell press', 'dumbbell_bench_press'], ['chest flies', 'machine_chest_fly'],
  ]) assert.ok(searchExerciseCatalog(typed, 'all').some((exercise) => exercise.id === id), typed)
  assert.deepEqual(searchExerciseCatalog('bicep zzz', 'all'), [])
  // The coach's picker shows eight. A plural must not put the lateral raises first.
  assert.ok(searchExerciseCatalog('lats', 'all').slice(0, 8).some((exercise) => exercise.id === 'lat_pulldown'), 'lats')
})

test('Thai search and native names resolve to canonical exercises', () => {
  assert.ok(searchExerciseCatalog('ลู่วิ่ง', 'all', 'th').some((exercise) => exercise.id === 'treadmill'))
  assert.equal(catalogExerciseByName('เดินบนลู่วิ่ง')?.id, 'treadmill')
  assert.equal(catalogExerciseByName('Tracțiuni la bară')?.id, 'pull_up')
  assert.ok(searchExerciseCatalog('น่อง', 'all', 'th').some((exercise) => exercise.id === 'standing_calf_raise'))
  assert.ok(searchExerciseCatalog('หน้าท้อง', 'all', 'th').some((exercise) => exercise.id === 'machine_crunch'))
})

test('every library exercise has its own name, also where it took over the row of another one', () => {
  for (const item of EXERCISE_CHOICES) for (const language of ['en', 'ro', 'th'] as const) {
    assert.equal(shownExerciseName(item.name, language), item.names[language], `${item.id} ${language}`)
  }
  for (const [name, romanian, thai] of [
    ['Dumbbell Curl', 'Flexii cu gantere pentru biceps', 'ดัมเบลเคิร์ล'],
    ['Dumbbell Shrug', 'Ridicări din umeri cu gantere', 'ยักไหล่ด้วยดัมเบล'],
    ['Cable Fly', 'Fluturări la cablu', 'เคเบิลฟลาย'],
    ['Overhead Triceps Extension', 'Extensii triceps deasupra capului', 'เหยียดไตรเซปส์เหนือศีรษะ'],
    ['Thoracic Extension', 'Extensie toracică', 'เหยียดหลังส่วนบน'],
    ['Hanging Knee Raise', 'Ridicări de genunchi din atârnat', 'ยกเข่าขณะโหนบาร์'],
    ['Calf Raise on Step', 'Ridicări pe vârfuri pe treaptă', 'เขย่งน่องบนขั้นบันได'],
  ]) {
    assert.equal(shownExerciseName(name, 'ro'), romanian)
    assert.equal(shownExerciseName(name, 'th'), thai)
  }
  assert.equal(shownExerciseName('Push-up', 'en'), 'Push-Up', 'another spelling of the same name')
  assert.ok(searchExerciseCatalog('flexii gantere', 'all', 'ro').some((exercise) => exercise.id === 'dumbbell_curl'))
})
