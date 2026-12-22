import { fileURLToPath } from 'node:url'
import assert from 'node:assert/strict'
import { readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import test, { before } from 'node:test'
import { EXERCISE_CHOICES, shownExerciseName } from '../src/data/exerciseCatalog.ts'
import { MOVEMENTS } from '../src/data/movements.ts'
import { buildSeedData } from '../src/data/seed.ts'
import { followAlongFields } from '../src/lib/sessionShape.ts'
import { descriptorForExercise } from '../src/lib/exerciseLogging.ts'
import { planForDate } from '../src/lib/plan.ts'
import { estimatedTimelineMinutes } from '../src/lib/playerTimeline.ts'
import { repairSeedDefinitions } from '../src/lib/seedRepair.ts'
import { dumbbellsMoved } from '../src/lib/strengthProgress.ts'
import {
  EQUIPMENT_CATALOG,
  activeTrainingProgramDays,
  archivedTrainingDayIds,
  assessTrainingInput,
  canRestoreOriginalTrainingProgramme,
  isTrainingInductionStepComplete,
  isTrainingInductionNothingToFlag,
  commitTrainingPlanAddons,
  generateTrainingPlan,
  hasTrainingPhaseDays,
  invalidateTrainingPlanAddons,
  isInsideInductionWindow,
  isTrainingInductionEligible,
  markPendingTrainingPlanAddons,
  missingProfileTrainingGoal,
  offeredEquipment,
  pendingTrainingDayIds,
  protectOriginalTrainingProgrammeAddons,
  restoreTrainingPlanAddons,
  searchEquipment,
  trainingInductionAnswerRequiredText,
  trainingInductionAnswersFromProfile,
  trainingInductionAcuteSymptomsText,
  trainingInputFromProfile,
  trainingGenerationRevision,
  type GeneratedTrainingPlan,
  type TrainingInductionInput,
  type TrainingInductionRequiredAnswer,
} from '../src/lib/trainingInduction.ts'
import { UI_TRANSLATIONS, translatePlanBadge } from '../src/lib/translations.ts'

const userId = '19191919-aaaa-4bbb-8ccc-292929292929'

const baseInput: TrainingInductionInput = {
  start_date: '2026-07-15',
  inactivity: 'one_to_three_months',
  venue: 'home',
  equipment: ['adjustable_dumbbells', 'resistance_bands'],
  pain_areas: [],
  recent_operation: false,
  chronic_lower_back_pain: false,
  sessions_per_week: 3,
  plan_weeks: 12,
  goal: 'rebuild',
}

test('available session time constrains runnable generated workouts without shortening rest', () => {
  for (const venue of ['home', 'gym'] as const) {
    const original = generateTrainingPlan(userId, { ...baseInput, venue })
    const short = generateTrainingPlan(userId, { ...baseInput, venue, available_minutes: 15 })
    assert.ok(short.program_days.every(day => day.est_minutes <= 15), venue)
    assert.ok(short.exercises.length > 0)
    assert.ok(short.exercises.reduce((sum, e) => sum + e.sets, 0)
      < original.exercises.reduce((sum, e) => sum + e.sets, 0))
    for (const exercise of short.exercises) {
      const source = original.exercises.find(e => e.id === exercise.id)!
      assert.ok(source)
      assert.equal(exercise.rest_sec, source.rest_sec)
      assert.equal(exercise.tempo_down_s, source.tempo_down_s)
      if (!exercise.is_lite && exercise.work_group_id) {
        assert.equal(short.exercises.filter(e => !e.is_lite && e.work_group_id === exercise.work_group_id).length,
          original.exercises.filter(e => !e.is_lite && e.work_group_id === exercise.work_group_id).length)
      }
    }
    const generous = generateTrainingPlan(userId, { ...baseInput, venue, available_minutes: 180 })
    assert.deepEqual(generous.exercises, original.exercises)
  }
})

test('every offered language authors the required-answer prompt', () => {
  assert.deepEqual(
    (['en', 'ro', 'th'] as const).map((language) => trainingInductionAnswerRequiredText(language)),
    [
      'Complete this step before continuing.',
      'Finalizează acest pas înainte de a continua.',
      'ทำขั้นตอนนี้ให้ครบก่อนดำเนินการต่อ',
    ],
  )
})

test('new plan builders require an explicit answer for every prescription and safety step', () => {
  const none = new Set<TrainingInductionRequiredAnswer>()
  for (const step of [0, 1, 2, 3, 4]) {
    assert.equal(isTrainingInductionStepComplete(step, baseInput, none), false, `step ${step}`)
  }
  assert.equal(isTrainingInductionStepComplete(5, baseInput, none), true, 'review has no new question')

  const answered = new Set<TrainingInductionRequiredAnswer>([
    'inactivity', 'frequency', 'safety', 'venue', 'goal', 'duration',
  ])
  for (const step of [0, 1, 2, 3, 4, 5]) {
    assert.equal(isTrainingInductionStepComplete(step, baseInput, answered), true, `step ${step}`)
  }
})

test('persisted plan answers reopen as valid but malformed values still fail closed', () => {
  const answered = new Set<TrainingInductionRequiredAnswer>([
    'inactivity', 'frequency', 'safety', 'venue', 'goal', 'duration',
  ])
  const malformed = {
    ...baseInput,
    sessions_per_week: 0,
    plan_weeks: 5,
    goal: 'unexpected',
  } as unknown as TrainingInductionInput

  assert.equal(isTrainingInductionStepComplete(0, malformed, answered), false)
  assert.equal(isTrainingInductionStepComplete(3, malformed, answered), false)
  assert.equal(isTrainingInductionStepComplete(4, malformed, answered), false)
})

test('only valid raw persisted questionnaire values restore explicit answers', () => {
  const complete = trainingInductionAnswersFromProfile({
    ...baseInput,
    acute_symptoms: false,
  })
  assert.deepEqual([...complete], [
    'inactivity', 'frequency', 'safety', 'venue', 'goal', 'duration',
  ])

  const partial = trainingInductionAnswersFromProfile({
    inactivity: 'one_to_three_months',
    sessions_per_week: 3,
    pain_areas: [],
    recent_operation: false,
    chronic_lower_back_pain: false,
    venue: 'gym',
    goal: 'rebuild',
  })
  assert.equal(partial.has('inactivity'), true)
  assert.equal(partial.has('frequency'), true)
  assert.equal(partial.has('safety'), false, 'missing acute-symptom answer must not become a safe answer')
  assert.equal(partial.has('venue'), true)
  assert.equal(partial.has('goal'), true)
  assert.equal(partial.has('duration'), false, 'a defaulted duration was never explicitly answered')

  const corrupt = trainingInductionAnswersFromProfile({
    inactivity: 'unexpected',
    sessions_per_week: 99,
    pain_areas: ['mystery-joint'],
    recent_operation: 'false',
    chronic_lower_back_pain: false,
    acute_symptoms: false,
    venue: 'garage',
    goal: 'surprise-me',
    plan_weeks: 5,
  })
  assert.deepEqual([...corrupt], [])

  const inheritedPayload = {
    inactivity: 'toString',
    sessions_per_week: 3,
    pain_areas: ['toString'],
    recent_operation: false,
    chronic_lower_back_pain: false,
    acute_symptoms: false,
    venue: 'gym',
    goal: 'constructor',
    plan_weeks: 12,
  }
  const inheritedNames = trainingInductionAnswersFromProfile(inheritedPayload)
  assert.deepEqual(
    [...inheritedNames],
    ['frequency', 'venue', 'duration'],
    'prototype properties are not questionnaire options',
  )
  const normalizedInheritedNames = trainingInputFromProfile(inheritedPayload, '2026-09-03')
  assert.equal(normalizedInheritedNames.inactivity, 'one_to_three_months')
  assert.deepEqual(normalizedInheritedNames.pain_areas, [])
  assert.equal(normalizedInheritedNames.goal, 'rebuild')
})

test('acute warning symptoms prevent the safety step from presenting Nothing to flag', () => {
  assert.equal(isTrainingInductionNothingToFlag({ ...baseInput, acute_symptoms: false }), true)
  assert.equal(isTrainingInductionNothingToFlag({ ...baseInput, acute_symptoms: true }), false)
  assert.equal(isTrainingInductionNothingToFlag({ ...baseInput, pain_areas: ['knees'] }), false)
  assert.deepEqual(
    (['en', 'ro', 'th'] as const).map(trainingInductionAcuteSymptomsText),
    [
      'Exercise has caused chest pain, faintness or unusual breathlessness',
      'Efortul a provocat durere în piept, senzație de leșin sau lipsă de aer neobișnuită',
      'การออกกำลังกายทำให้เจ็บหน้าอก หน้ามืด หรือหายใจไม่อิ่มผิดปกติ',
    ],
  )
})

test('predictive equipment search finds both dumbbell formats from dum', () => {
  const ids = searchEquipment('dum').map((item) => item.id)
  assert.ok(ids.includes('adjustable_dumbbells'))
  assert.ok(ids.includes('fixed_dumbbells'))
})

test('six and seven day requests remain selectable and distribute weekly load', () => {
  for (const requested of [6, 7] as const) {
    const input = { ...baseInput, sessions_per_week: requested } as unknown as TrainingInductionInput
    assert.equal(trainingInputFromProfile(input, input.start_date).sessions_per_week, requested)

    const generated = generateTrainingPlan(userId, input)
    const induction = generated.induction as typeof generated.induction & {
      weekly_load_strategy?: string
      hard_set_cap?: number
    }
    assert.equal(induction.sessions_per_week, requested)
    assert.equal(induction.weekly_load_strategy, requested === 7 ? 'distributed_with_recovery' : 'distributed')
    assert.equal(induction.hard_set_cap, 2)

    for (const program of generated.programs) {
      const days = generated.program_days
        .filter((day) => day.program_id === program.id)
        .sort((left, right) => left.sort_order - right.sort_order)
      assert.equal(days.length, requested)
      assert.deepEqual(days.map((day) => day.weekday), Array.from({ length: requested }, (_, index) => index + 1))

      const loadedExercises = generated.exercises.filter((exercise) => (
        days.some((day) => day.id === exercise.program_day_id) && exercise.increment_kg > 0 && !exercise.is_lite
      ))
      assert.ok(loadedExercises.length > 0)
      assert.ok(loadedExercises.every((exercise) => exercise.sets <= 2))
      assert.ok(days.some((day) => /Mobility|Recovery/.test(day.name)))
    }
  }
})

test('home equipment leads with wearable loads and changes the generated movements', () => {
  assert.deepEqual(
    EQUIPMENT_CATALOG.slice(0, 2).map((item) => item.id),
    ['weighted_vest', 'weighted_backpack'],
  )

  const vest = generateTrainingPlan(userId, {
    ...baseInput,
    equipment: ['weighted_vest'],
  })
  assert.ok(vest.exercises.some((exercise) => exercise.name.includes('Weighted Vest')))

  const backpack = generateTrainingPlan(userId, {
    ...baseInput,
    equipment: ['weighted_backpack'],
  })
  assert.ok(backpack.exercises.some((exercise) => exercise.name.includes('Backpack')))
})

/** The answers that satisfy each piece of kit a row needs. A chair, a wall, a step, a towel and the floor are at hand. */
function kitOf(name: string, id: string | null, chosen: string[]): string[][] {
  const dumbbells = ['adjustable_dumbbells', 'fixed_dumbbells']
  if (name === 'Goblet Squat') return [chosen.some(item => dumbbells.includes(item)) ? dumbbells : ['kettlebell']]
  if (name === 'Suitcase Hold') return [['kettlebell']]
  if (name === 'Barbell Rack Pull') return [['barbell_plates'], ['rack']]
  if (name === 'Assisted Pull-Up') return [['pullup_bar']]
  if (name === 'Incline Push-Up' || name === 'Hip Thrust (Bodyweight)') return [['bench']]
  if (name.startsWith('Weighted Vest')) return [['weighted_vest']]
  if (name === 'Backpack Front Squat') return [['weighted_backpack']]
  if (name === 'Band Hip Hinge') return [['resistance_bands']]
  if (['Supported Reverse Lunge', 'Bodyweight Hip Hinge'].includes(name)) return []
  const answers: Record<string, string[]> = {
    dumbbells, bench: ['bench'], adjustable_bench: ['bench'], kettlebell: ['kettlebell'], bands: ['resistance_bands'],
    backpack: ['weighted_backpack'], pull_up_bar: ['pullup_bar'], rings: ['suspension_trainer'],
    barbell: ['barbell_plates'], plates: ['barbell_plates'], cable_stack: ['cable_machine'],
    chair: [], wall: [], step: [], towel: [], mat: [], floor_space: [], anchor_point: [],
  }
  const movement = MOVEMENTS.find(item => item.id === id)
  const groups = [...(movement?.equipment ?? []).map(item => [item]), ...(movement?.equipmentAnyOf ?? [])]
  return groups.filter(group => !group.some(item => answers[item]?.length === 0))
    .map(group => group.flatMap(item => answers[item] ?? [`unknown kit ${item}`]))
}

test('every chosen item leads to an exercise that uses it and no plan needs more', () => {
  const items = EQUIPMENT_CATALOG.map(item => item.id).filter(id => id !== 'mat' && id !== 'cardio_machine')
  let seed = 20261222
  const random = () => { seed = Math.imul(seed ^ (seed >>> 15), 0x2c1b3c6d) + 0x9e3779b9 | 0; return (seed >>> 0) / 2 ** 32 }
  const setups = [
    [], items, ...items.map(item => [item]), ...items.map(item => items.filter(other => other !== item)),
    ...Array.from({ length: 250 }, () => items.filter(() => random() < 0.4)),
  ]
  for (const [index, picked] of setups.entries()) {
    const equipment = picked.includes('barbell_plates') ? picked : picked.filter(id => id !== 'rack')
    const sessions = (2 + index % 6) as TrainingInductionInput['sessions_per_week']
    const plan = generateTrainingPlan(userId, { ...baseInput, equipment, sessions_per_week: sessions, venue: index % 5 ? 'home' : 'outdoors' })
    const label = `${sessions} sessions with ${equipment.join(', ') || 'nothing'}`
    const kit = plan.exercises.map(row => ({ name: row.name, groups: kitOf(row.name, row.movement_id ?? null, equipment) }))
    for (const { name, groups } of kit) {
      for (const group of groups) assert.ok(group.some(id => equipment.includes(id)), `${name} needs ${group.join(' or ')}: ${label}`)
    }
    for (const id of equipment) {
      // With a kettlebell and a suspension trainer the backpack has no row left once dumbbells or a barbell take the hinge.
      if (id === 'weighted_backpack' && equipment.includes('kettlebell') && equipment.includes('suspension_trainer')) continue
      assert.ok(kit.some(({ groups }) => groups.some(group => group.includes(id))), `${id} is never used: ${label}`)
    }
    assert.ok(plan.exercises.every(row => MOVEMENTS.find(item => item.id === row.movement_id)?.needsSpotter !== true))
  }
})

/** Every exercise name the generator can write, with its movement id. */
const byName = new Map<string, string | null>()

before(() => {
  const kits = [[], ['pullup_bar'], ['weighted_vest'], ['weighted_backpack'], ['resistance_bands'], EQUIPMENT_CATALOG.map(item => item.id)]
  for (const venue of ['home', 'outdoors', 'gym'] as const) for (const equipment of kits) {
    for (const [health, sessions_per_week] of [[{}, 2], [{}, 4], [{}, 7], [{ pain_areas: ['knee'] }, 3], [{ recent_operation: true }, 3]] as const) {
      const plan = generateTrainingPlan(userId, { ...baseInput, ...health, venue, equipment, sessions_per_week } as TrainingInductionInput)
      for (const row of plan.exercises) byName.set(row.name, row.movement_id ?? null)
    }
  }
})

test('a plan shows and says the exercise it planned, not the one its history counts with', () => {
  const folded = new Map(Object.entries(UI_TRANSLATIONS).map(([name, words]) => [name.toLowerCase(), words]))
  const library = new Map(EXERCISE_CHOICES.map(item => [item.name, item.names]))
  const founders = (['constantine', 'june', 'matthew', 'iulian'] as const).flatMap(persona => buildSeedData(userId, persona).exercises)
  for (const name of new Set([...byName.keys(), ...founders.map(row => row.name)])) {
    assert.equal(shownExerciseName(name, 'en') ?? name, name)
    const words = UI_TRANSLATIONS[name] ?? library.get(name) ?? folded.get(name.toLowerCase())
    assert.ok(words, `${name} has no translation`)
    for (const language of ['ro', 'th'] as const) assert.equal(shownExerciseName(name, language) ?? words[language], words[language], name)
  }
  assert.equal(shownExerciseName('Weighted Vest Squat', 'en'), 'Weighted Vest Squat')
  assert.equal(shownExerciseName('Controlled Chair Squat', 'ro'), 'Genuflexiune controlată la scaun')
})

test('new plans and rows without an id both find the movement of a generated name', () => {
  const expected = {
    'Assisted Pull-Up': 'band_assisted_pull_up', 'Backpack Front Squat': 'goblet_squat', 'Band Hip Hinge': 'band_good_morning',
    'Controlled Chair Squat': 'sit_to_stand', 'Incline Pike Press': 'pike_push_up', 'Supported Split Squat': 'split_squat',
    'Towel Isometric Row': 'towel_door_row', 'Weighted Vest Push-Up': 'weighted_push_up', 'Weighted Vest Squat': 'bodyweight_squat',
  }
  for (const [name, id] of Object.entries(expected)) {
    assert.equal(byName.get(name), id, name)
    assert.equal(descriptorForExercise({ name, movement_id: null }).movementId, id, `${name} in an existing row`)
  }
  // The library has no unloaded hinge, its march is an interval drill that asks for rounds, and walks are cardio.
  assert.deepEqual([...byName].filter(([, id]) => !id).map(([name]) => name).sort(),
    ['Bodyweight Hip Hinge', 'Easy Walk', 'March in Place', 'Walking', 'Weighted Vest March'])
  assert.equal(dumbbellsMoved('Supported Split Squat', null), 1, 'the other hand holds the support')
  assert.equal(dumbbellsMoved('Split Squat', null), 2)
})

test('the equipment step offers only what can change a plan and keeps saved choices', () => {
  const ids = (chosen: string[]) => offeredEquipment(chosen).map(item => item.id)
  assert.deepEqual(['mat', 'cardio_machine', 'rack'].filter(id => ids([]).includes(id)), [])
  assert.ok(ids(['barbell_plates']).includes('rack'))
  assert.deepEqual(['mat', 'cardio_machine', 'rack'].filter(id => ids(['mat', 'cardio_machine', 'rack']).includes(id)), ['mat', 'cardio_machine', 'rack'])
  assert.deepEqual(searchEquipment('rack').map(item => item.id), ['barbell_plates'], 'a rack alone leads to the barbell it needs')
  const names = (equipment: string[]) => generateTrainingPlan(userId, { ...baseInput, equipment }).exercises.map(row => row.name)
  for (const { id } of offeredEquipment(['barbell_plates'])) {
    const rest = id === 'rack' ? ['barbell_plates'] : []
    assert.notDeepEqual(names([...rest, id]), names(rest), id)
  }
  assert.deepEqual(names(['mat', 'cardio_machine', 'rack']), names([]))
})

test('web plan builder labels days explicitly and warns without banning six or seven', () => {
  const panel = readFileSync(
    join(process.cwd(), 'src/components/workout/TrainingInductionPanel.tsx'),
    'utf8',
  )
  assert.match(panel, /\[2, 3, 4, 5, 6, 7\]/)
  assert.match(panel, /days \/ week/)
  assert.match(panel, /pendingFrequency/)
  assert.match(panel, /cannot guarantee recovery or prevent overtraining/i)
  assert.match(panel, /TRAINING_PLAN_WEEK_OPTIONS/)
  assert.match(panel, /How long should your plan be\?/)
  assert.match(panel, /plan_weeks/)
  assert.doesNotMatch(panel, /<select[^>]*goal/i)
})

test('every profile can explicitly enable the beginner induction without replacing bespoke plans by default', () => {
  assert.equal(isTrainingInductionEligible('constantine'), true)
  assert.equal(isTrainingInductionEligible('june'), true)
  assert.equal(isTrainingInductionEligible('matthew'), true)
  assert.equal(isTrainingInductionEligible('iulian'), true)
})

test('recent operations receive a clearance-first plan and reduced frequency', () => {
  const assessment = assessTrainingInput({ ...baseInput, recent_operation: true, sessions_per_week: 4 })
  assert.equal(assessment.caution, 'clearance')
  assert.equal(assessment.sessions_per_week, 2)
  const generated = generateTrainingPlan(userId, { ...baseInput, recent_operation: true, sessions_per_week: 4 })
  assert.equal(generated.induction.sessions_per_week, 2)
  assert.match(generated.exercises[0].notes + generated.program_days[0].warmup_note, /clinician|pain-free/i)
})

test('generated foundation occupies the selected 12 weeks and then stops', () => {
  const seeded = buildSeedData(userId, 'matthew')
  const generated = generateTrainingPlan(userId, baseInput, seeded.programs, '2026-07-15T08:00:00.000Z')
  const data = {
    ...seeded,
    settings: {
      ...seeded.settings!,
      addons: { ...seeded.settings!.addons, newbie_mode: true, training_induction: generated.induction },
    },
    programs: generated.programs,
    program_days: [...seeded.program_days, ...generated.program_days],
    exercises: [...seeded.exercises, ...generated.exercises],
  }
  assert.equal(generated.induction.main_start_date, '2026-10-07')
  assert.equal(generated.induction.transition_day_ids.length, 3)
  assert.equal(generated.induction.main_day_ids.length, 3)
  assert.ok(planForDate(data, 'transition', '2026-07-15', false).exercises.length > 0)
  assert.ok(planForDate(data, 'transition', '2026-10-12', false).exercises.length === 0)
  assert.ok(planForDate(data, 'main', '2026-10-12', false).exercises.length === 0)
  assert.ok(planForDate(data, 'main', '2026-07-20', false).exercises.length === 0)
})

test('the selected plan length bounds both generated phases instead of running forever', () => {
  const fourWeek = generateTrainingPlan(userId, {
    ...baseInput,
    plan_weeks: 4,
  } as TrainingInductionInput)
  assert.equal(fourWeek.induction.plan_weeks, 4)
  assert.equal(fourWeek.induction.transition_weeks, 4)
  assert.equal(fourWeek.induction.main_start_date, '2026-08-12')
  assert.equal(fourWeek.induction.end_date, '2026-08-12')
  assert.equal(isInsideInductionWindow(fourWeek.induction, 'transition', '2026-08-11'), true)
  assert.equal(isInsideInductionWindow(fourWeek.induction, 'transition', '2026-08-12'), false)
  assert.equal(isInsideInductionWindow(fourWeek.induction, 'main', '2026-08-12'), false)

  const sixMonth = generateTrainingPlan(userId, {
    ...baseInput,
    plan_weeks: 26,
  } as TrainingInductionInput)
  assert.equal(sixMonth.induction.plan_weeks, 26)
  assert.equal(sixMonth.induction.transition_weeks, 12)
  assert.equal(sixMonth.induction.main_start_date, '2026-10-07')
  assert.equal(sixMonth.induction.end_date, '2027-01-13')
  assert.equal(isInsideInductionWindow(sixMonth.induction, 'main', '2026-10-07'), true)
  assert.equal(isInsideInductionWindow(sixMonth.induction, 'main', '2027-01-12'), true)
  assert.equal(isInsideInductionWindow(sixMonth.induction, 'main', '2027-01-13'), false)
})

test('short generated sessions persist one generic work group for each paired movement', () => {
  const generated = generateTrainingPlan(userId, baseInput)
  const transitionDay = generated.program_days.find((day) => (
    generated.induction.transition_day_ids.includes(day.id) && day.name.includes('Full Body A')
  ))
  assert.ok(transitionDay)
  const rows = generated.exercises
    .filter((exercise) => exercise.program_day_id === transitionDay.id && !exercise.is_lite)
    .map((exercise) => exercise as typeof exercise & {
      work_group_id?: string | null
      work_group_position?: number | null
    })
  const grouped = rows.filter((exercise) => exercise.work_group_id != null)

  assert.equal(grouped.length, 2)
  assert.equal(new Set(grouped.map((exercise) => exercise.work_group_id)).size, 1)
  assert.deepEqual(grouped.map((exercise) => exercise.work_group_position), [1, 2])
  assert.deepEqual(grouped.map((exercise) => exercise.name), ['Dumbbell Floor Press', 'Bent-Over Dumbbell Row'])
})

test('every generated work group position is unique inside its day and full-or-lite mode', () => {
  for (const venue of ['home', 'gym', 'outdoors'] as const) {
    for (let sessions = 2; sessions <= 7; sessions += 1) {
      const generated = generateTrainingPlan(userId, {
        ...baseInput,
        venue,
        sessions_per_week: sessions,
      })
      const keys = generated.exercises.flatMap((exercise) => (
        exercise.work_group_id && exercise.work_group_position
          ? [`${exercise.program_day_id}:${exercise.is_lite}:${exercise.work_group_id}:${exercise.work_group_position}`]
          : []
      ))
      assert.equal(
        new Set(keys).size,
        keys.length,
        `${venue}/${sessions} generated duplicate (day, mode, group, position) rows`,
      )
    }
  }
})

test('a generated grouped day advertises the duration its runnable timeline actually uses', () => {
  const seeded = buildSeedData(userId, 'matthew')
  const generated = generateTrainingPlan(userId, baseInput, seeded.programs)
  const data = {
    ...seeded,
    settings: { ...seeded.settings!, addons: { ...seeded.settings!.addons, training_induction: generated.induction } },
    programs: generated.programs,
    program_days: generated.program_days,
    exercises: generated.exercises,
  }
  const day = planForDate(data, 'transition', baseInput.start_date, false)

  assert.ok(day.exercises.some((exercise) => exercise.work_group_id != null))
  assert.equal(day.programDay?.est_minutes, estimatedTimelineMinutes(day))
})

test('native and web rebuild metadata archives history and activates only the committed revision', () => {
  const seeded = buildSeedData(userId, 'matthew')
  const first = generateTrainingPlan(userId, baseInput, seeded.programs, '2026-07-15T08:00:00.000Z')
  let addons = commitTrainingPlanAddons(seeded.settings!.addons, first)
  let data = {
    ...seeded,
    settings: { ...seeded.settings!, addons },
    programs: first.programs,
    program_days: [...seeded.program_days, ...first.program_days],
    exercises: [...seeded.exercises, ...first.exercises],
  }

  addons = invalidateTrainingPlanAddons(addons)
  assert.deepEqual(
    [...archivedTrainingDayIds(addons)].sort(),
    first.program_days.map((day) => day.id).sort(),
  )
  assert.equal(trainingGenerationRevision(addons), 1)

  const second = generateTrainingPlan(
    userId,
    { ...baseInput, venue: 'outdoors' },
    data.programs,
    '2026-08-22T08:00:00.000Z',
    trainingGenerationRevision(addons),
  )
  assert.equal(
    second.program_days.some((day) => first.program_days.some((old) => old.id === day.id)),
    false,
  )
  addons = markPendingTrainingPlanAddons(addons, second)
  data = {
    ...data,
    settings: { ...data.settings, addons },
    programs: second.programs,
    program_days: [...data.program_days, ...second.program_days],
    exercises: [...data.exercises, ...second.exercises],
  }
  assert.deepEqual([...pendingTrainingDayIds(addons)].sort(), second.program_days.map((day) => day.id).sort())
  assert.equal(
    activeTrainingProgramDays(data).some((day) => second.program_days.some((pending) => pending.id === day.id)),
    false,
  )

  addons = commitTrainingPlanAddons(addons, second)
  data = { ...data, settings: { ...data.settings, addons } }
  assert.equal(
    activeTrainingProgramDays(data).every((day) => !first.program_days.some((old) => old.id === day.id)),
    true,
  )
  assert.equal(
    second.program_days.every((day) => activeTrainingProgramDays(data).some((active) => active.id === day.id)),
    true,
  )
  const planned = planForDate(data, 'transition', '2026-08-24', false)
  assert.equal(second.program_days.some((day) => day.id === planned.programDay?.id), true)

  const restored = restoreTrainingPlanAddons(data)
  assert.ok(restored)
  data = { ...data, settings: { ...data.settings, addons: restored } }
  assert.equal(
    activeTrainingProgramDays(data).some((day) =>
      [...first.program_days, ...second.program_days].some((generated) => generated.id === day.id)),
    false,
  )
  const restoredPlan = planForDate(data, 'transition', '2026-08-24', false)
  assert.ok(restoredPlan.programDay)
  assert.equal(
    [...first.program_days, ...second.program_days].some((day) => day.id === restoredPlan.programDay?.id),
    false,
  )
})

test('Constantine V8.3 Friday remains active despite its historical generated-ID collision', () => {
  const constantineId = '9a0fffbc-bb02-40ac-834a-d4e339b32574'
  const fridayId = '52429d97-dea9-49af-b4bc-f678ad447417'
  const seeded = buildSeedData(constantineId, 'constantine')
  const main = seeded.programs.find((program) => program.slug === 'main')!
  const friday = {
    id: fridayId,
    user_id: constantineId,
    program_id: main.id,
    weekday: 5,
    name: 'Legs B · lunge day + Focus T25',
    day_type: 'legs_b',
    est_minutes: 60,
    warmup_note: 'Authored V8.3 Friday',
    sort_order: 4,
  }
  const data = {
    ...seeded,
    program_days: [
      ...seeded.program_days.filter((day) => day.program_id !== main.id || day.weekday !== 5),
      friday,
    ],
    settings: {
      ...seeded.settings!,
      addons: {
        ...seeded.settings!.addons,
        training_induction: null,
        training_induction_archived_day_ids: [fridayId],
        training_induction_generation_revision: 5,
      },
    },
  }

  assert.equal(activeTrainingProgramDays(data).some((day) => day.id === fridayId), true)
  assert.equal(planForDate(data, 'main', '2026-08-28', false).programDay?.id, fridayId)
  assert.equal(canRestoreOriginalTrainingProgramme(data), true)
})

test('only an account with an original programme is offered it back, and an emptied week leads to the builder', () => {
  const seeded = buildSeedData(userId, 'constantine')
  const plan = generateTrainingPlan(userId, baseInput)
  const install = (data: typeof seeded) => {
    const addons = commitTrainingPlanAddons(protectOriginalTrainingProgrammeAddons(data)!, plan)
    return {
      ...data,
      settings: { ...data.settings!, addons },
      programs: [...data.programs.filter((row) => !plan.programs.some((made) => made.id === row.id)), ...plan.programs],
      program_days: [...data.program_days, ...plan.program_days],
    }
  }
  const custom = { ...seeded.programs[0], id: '71717171-aaaa-4bbb-8ccc-191919191919', slug: 'custom' as const }
  const newAccount = {
    ...seeded,
    programs: [custom],
    program_days: [{ ...seeded.program_days[0], id: '72727272-aaaa-4bbb-8ccc-191919191919', program_id: custom.id }],
  }
  const starter = install(newAccount)
  assert.equal(canRestoreOriginalTrainingProgramme(starter), false, 'a custom workout is not an original programme')
  assert.equal(hasTrainingPhaseDays(starter), true)
  assert.equal(canRestoreOriginalTrainingProgramme(install(seeded)), true)

  const emptied = { ...starter, settings: { ...starter.settings, addons: restoreTrainingPlanAddons(starter)! } }
  assert.equal(emptied.settings.addons.newbie_mode, false)
  assert.equal(hasTrainingPhaseDays(emptied), false, 'the training page then offers the builder again')
  assert.equal(canRestoreOriginalTrainingProgramme(emptied), false)
})

test('native-shaped induction metadata is canonical before the web form or generator uses it', () => {
  const nativeMetadata = {
    start_date: '2026-08-22',
    inactivity: 'under_three_months',
    venue: 'outdoors',
    equipment: ['resistance_bands'],
    pain_areas: ['knee', 'shoulder'],
    recent_operation: false,
    chronic_lower_back_pain: true,
    sessions_per_week: 5,
    goal: 'general',
  }
  const input = trainingInputFromProfile(nativeMetadata, '2026-01-01')

  assert.deepEqual(input, {
    ...nativeMetadata,
    inactivity: 'one_to_three_months',
    pain_areas: ['knees', 'shoulders'],
    acute_symptoms: false,
    plan_weeks: 12,
    goal: 'rebuild',
  })
  const generated = generateTrainingPlan(userId, nativeMetadata as unknown as TrainingInductionInput)
  assert.equal(generated.induction.goal, 'rebuild')
  assert.equal(generated.exercises.every((exercise) => Number.isFinite(exercise.rest_sec)), true)
})

test('native fat-loss and endurance goals remain honest through a web rebuild', () => {
  for (const goal of ['fat_loss', 'endurance'] as const) {
    const input = trainingInputFromProfile({ ...baseInput, goal }, '2026-01-01')
    assert.equal(input.goal, goal)
    assert.equal(generateTrainingPlan(userId, input).induction.goal, goal)
  }

  const panel = readFileSync(
    join(process.cwd(), 'src/components/workout/TrainingInductionPanel.tsx'),
    'utf8',
  )
  assert.match(panel, /fat_loss: copy\.fatLoss/)
  assert.match(panel, /endurance: copy\.endurance/)
})

test('a skipped settings-only account can build without becoming another persona', () => {
  const seeded = buildSeedData(userId, 'constantine')
  const generated = generateTrainingPlan(userId, baseInput, [])
  const committed = commitTrainingPlanAddons({
    ...seeded.settings!.addons,
    newbie_mode: false,
    training_induction: null,
    training_induction_skipped: true,
  }, generated)
  assert.equal(committed.training_induction_skipped, undefined)

  const reloaded = repairSeedDefinitions({
    ...seeded,
    profile: null,
    settings: { ...seeded.settings!, addons: committed },
    meals: [],
    supplements: [],
    programs: generated.programs,
    program_days: generated.program_days,
    exercises: generated.exercises,
    snapshots: [],
  }, seeded)
  assert.equal(reloaded.needsRepair, false)
  assert.equal(reloaded.data.profile, null)
  assert.deepEqual(reloaded.data.programs, generated.programs)
  assert.deepEqual(reloaded.data.program_days, generated.program_days)

  const panel = readFileSync(
    join(process.cwd(), 'src/components/workout/TrainingInductionPanel.tsx'),
    'utf8',
  )
  assert.match(panel, /data\.profile\?\.user_id \?\? data\.settings\?\.user_id/)
  const workout = readFileSync(join(process.cwd(), 'src/pages/WorkoutSection.tsx'), 'utf8')
  assert.match(workout, /training_induction_skipped/)
  const app = readFileSync(join(process.cwd(), 'src/App.tsx'), 'utf8')
  assert.match(app, /data\.profile\?\.user_id \?\? data\.settings\?\.user_id \?\? 'signed-out'/)
  assert.match(app, /settingsOnly \? <AccountFeature capability="can_rebuild_fitness_plan"><WorkoutSection/)
})

test('a committed cross-platform plan recovers only its authenticated missing profile', () => {
  const seeded = buildSeedData(userId, 'constantine')
  const generated = generateTrainingPlan(userId, { ...baseInput, goal: 'muscle' })
  const committed = {
    ...seeded,
    profile: null,
    settings: {
      ...seeded.settings!,
      addons: commitTrainingPlanAddons(seeded.settings!.addons, generated),
    },
  }

  assert.equal(missingProfileTrainingGoal(committed, userId), 'muscle')
  assert.equal(missingProfileTrainingGoal(committed, '29292929-aaaa-4bbb-8ccc-191919191919'), null)
  assert.equal(missingProfileTrainingGoal({ ...committed, profile: seeded.profile }, userId), null)
  assert.equal(missingProfileTrainingGoal({
    ...committed,
    settings: {
      ...committed.settings,
      addons: { ...committed.settings.addons, training_induction: null, training_induction_skipped: true },
    },
  }, userId), null)

  const store = readFileSync(join(process.cwd(), 'src/store/AppStore.tsx'), 'utf8')
  assert.match(store, /missingProfileTrainingGoal\(next, sessionUserId\)/)
  assert.match(store, /id: sessionUserId,[\s\S]*user_id: sessionUserId,[\s\S]*display_name: 'APEX Athlete'/)
})

test('a profileless installed plan remains followable without weight-derived activity', () => {
  const tracked = readFileSync(join(process.cwd(), 'src/pages/TrackedSession.tsx'), 'utf8')
  assert.match(tracked, /const ownerId = data\.profile\?\.user_id \?\? data\.settings\?\.user_id/)
  assert.match(tracked, /if \([^\n]*!ownerId[^\n]*\) return/)
  assert.match(tracked, /userId: ownerId/)
  assert.doesNotMatch(tracked, /!data\.profile\) return/)

  const player = readFileSync(join(process.cwd(), 'src/pages/Player.tsx'), 'utf8')
  assert.match(player, /const ownerId = data\.profile\?\.user_id \?\? data\.settings\?\.user_id/)
  assert.match(player, /if \(!finished \|\| \(!state\.completedAt && !state\.completionTimeUnknown\) \|\| savedRef\.current \|\| !plan\.programDay \|\| !ownerId\) return/)
  assert.match(player, /userId: ownerId/)
  assert.match(player, /if \(!externallyCompleted && completedAt && activityType && data\.profile\)/)

  for (const relativePath of ['src/components/DaySheet.tsx', 'src/pages/WorkoutSection.tsx']) {
    const source = readFileSync(join(process.cwd(), relativePath), 'utf8')
    assert.match(source, /const ownerId = data\.profile\?\.user_id \?\? data\.settings\?\.user_id/)
    assert.doesNotMatch(source, /user_id: data\.profile\?\.user_id \?\? ''/)
  }
})

test('web generation matches the shared native revision fixture', () => {
  const fixture = JSON.parse(readFileSync(
    join(process.cwd(), 'tests/fixtures/training-induction-revision.json'),
    'utf8',
  )) as {
    user_id: string
    generation_revision: number
    input: unknown
    expected: { first_day_id: string; first_exercise_id: string }
  }
  const generated = generateTrainingPlan(
    fixture.user_id,
    fixture.input as TrainingInductionInput,
    [],
    '2026-08-22T08:00:00.000Z',
    fixture.generation_revision,
  )

  assert.equal(generated.program_days[0].id, fixture.expected.first_day_id)
  assert.equal(generated.exercises[0].id, fixture.expected.first_exercise_id)
})

/* One line per row. ManualAndInductionTests.swift builds the same lines from the iPhone's plan.
 * Regenerate after a wanted change: WRITE_PLAN_FIXTURE=1 node --test tests/training-induction.test.ts */
const planParityUrl = new URL('./fixtures/training-plan-parity.json', import.meta.url)
function planLines(plan: GeneratedTrainingPlan): { days: string[]; exercises: string[] } {
  const dayNumber = new Map(plan.program_days.map((day, index) => [day.id, index]))
  return {
    days: plan.program_days.map(day => [day.id, day.weekday, day.name, day.day_type, `${day.est_minutes} min`].join(' | ')),
    exercises: plan.exercises.map(e => [
      dayNumber.get(e.program_day_id), e.is_lite ? 'lite' : 'full', e.sort_order, e.name, e.movement_id ?? 'no id',
      `${e.sets} x ${e.rep_min}-${e.rep_max} ${e.rep_unit}`, e.per_side ? 'per side' : 'both sides', `rest ${e.rest_sec}`,
      `${e.tempo_down_s}-${e.tempo_pause_s}-${e.tempo_up_s} ${e.tempo_note}`.trim(), `+${e.increment_kg} kg`,
      e.work_group_id ? `pair ${e.work_group_id.slice(0, 8)}/${e.work_group_position}` : 'alone',
    ].join(' | ')),
  }
}

test('the website and the iPhone build the same plan from the same answers', () => {
  const fixture = JSON.parse(readFileSync(planParityUrl, 'utf8')) as {
    user_id: string
    cases: Array<{ input: TrainingInductionInput; days: string[]; exercises: string[] }>
  }
  const built = fixture.cases.map(({ input }) => ({ input, ...planLines(generateTrainingPlan(fixture.user_id, input)) }))
  if (process.env.WRITE_PLAN_FIXTURE) writeFileSync(planParityUrl, `${JSON.stringify({ ...fixture, cases: built }, null, 1)}\n`)
  else assert.deepEqual(built, fixture.cases)
})

test('a reps drill without a counted tempo keeps a calm pace', () => {
  const plan = generateTrainingPlan(userId, { ...baseInput, sessions_per_week: 7, goal: 'strength' })
  const catCow = plan.exercises.find(e => e.name === 'Cat-Cow')!
  assert.deepEqual([catCow.tempo_down_s, catCow.tempo_pause_s, catCow.tempo_up_s], [2, 0, 1])
  assert.equal(catCow.rest_sec, followAlongFields('Cat-Cow', 'strength').rest_sec)
})

test('an empty legacy induction marker remains safely restorable', () => {
  const seeded = buildSeedData(userId, 'matthew')
  const data = {
    ...seeded,
    program_days: [],
    settings: {
      ...seeded.settings!,
      addons: {
        ...seeded.settings!.addons,
        newbie_mode: false,
        training_induction: {} as never,
      },
    },
  }

  const restored = restoreTrainingPlanAddons(data)
  assert.ok(restored)
  assert.equal(restored.training_induction, null)
})

test('Iulian-Andrei receives concise gym bodybuilding definitions and versioned upgrades rewrite inherited rows', () => {
  const protectedIulianId = 'ce883869-fe72-4371-9788-5723d76f07b5'
  const seeded = buildSeedData(protectedIulianId, 'iulian')
  assert.equal(seeded.programs.find((program) => program.slug === 'main')?.name, 'Main Training')
  assert.equal(seeded.programs.find((program) => program.slug === 'main')?.description, 'Bodybuilding')
  assert.equal(seeded.programs.find((program) => program.slug === 'transition')?.name, 'Transitional Training')
  assert.equal(seeded.programs.find((program) => program.slug === 'transition')?.description, 'For beginners')
  const names = seeded.exercises.map((exercise) => exercise.name).join('|')
  assert.match(names, /Smith Machine|Cable|Hack Squat/)
  assert.doesNotMatch(names, /SkiErg|Team Calisthenics|Big Hammer Loop/)

  const legacy = {
    ...seeded,
    profile: { ...seeded.profile!, seed_version: 1 },
    programs: seeded.programs.map((program) => ({ ...program, name: 'Inherited home plan' })),
    exercises: seeded.exercises.map((exercise, index) => index === 0 ? { ...exercise, name: 'Push-Up' } : exercise),
  }
  const repaired = repairSeedDefinitions(legacy, seeded)
  assert.equal(repaired.data.programs.find((program) => program.slug === 'main')?.name, 'Main Training')
  assert.equal(repaired.data.exercises.find((exercise) => exercise.id === seeded.exercises[0].id)?.name, seeded.exercises[0].name)
  assert.ok(repaired.missing.programs.length > 0)
})

function filesBelow(directory: string): string[] {
  return readdirSync(directory).flatMap((name) => {
    const path = join(directory, name)
    return statSync(path).isDirectory() ? filesBelow(path) : [path]
  })
}

test('website source contains no em dash characters or entities', () => {
  for (const path of filesBelow(fileURLToPath(new URL('../src', import.meta.url)))) {
    const source = readFileSync(path, 'utf8')
    assert.equal(source.includes('—'), false, `em dash in ${path}`)
    assert.equal(/&mdash;|&#8212;/.test(source), false, `em dash entity in ${path}`)
  }
})

test('every badge above the exercises of a day has Romanian and Thai wording', () => {
  for (const badge of ['Lite: first two exercises only', 'Lite day: every set 0-1 RIR', 'Championship rule: no leg training in the final 7 days',
    'Final 72 h: heavy pulling and spinal loading swapped for thoracic work', 'Return from layoff: deload week. Minus 1 set, 3-4 RIR, lighter loads',
    'Deload day: two controlled sets per exercise, 3-4 RIR, lighter', 'Endurance Phase 1: biweekly max test']) {
    assert.ok(UI_TRANSLATIONS[badge]?.ro && UI_TRANSLATIONS[badge]?.th, badge)
  }
  for (const [badge, ro, th] of [
    ['V8.5 · week 6', 'V8.5 · săptămâna 6', 'V8.5 · สัปดาห์ 6'],
    ['Spring Cup: recovery micro-session', 'Spring Cup: micro-sesiune de recuperare', 'Spring Cup: เซสชันฟื้นตัวสั้น'],
    ['Taper: 60% fewer sets, 1 day to Spring Cup', 'Reducerea volumului: cu 60% mai puține serii, 1 zi până la Spring Cup', 'ช่วงเทเปอร์: ลดเซตลง 60% อีก 1 วันถึง Spring Cup'],
    ['Taper: 40% fewer sets, 5 days to Spring Cup', 'Reducerea volumului: cu 40% mai puține serii, 5 zile până la Spring Cup', 'ช่วงเทเปอร์: ลดเซตลง 40% อีก 5 วันถึง Spring Cup'],
  ]) {
    assert.equal(translatePlanBadge(badge, 'ro'), ro)
    assert.equal(translatePlanBadge(badge, 'th'), th)
  }
  assert.equal(translatePlanBadge('Home Full Body A', 'ro'), null)
})

test('every name and text of a generated plan has Romanian and Thai wording', () => {
  const texts = new Set<string>()
  for (const goal of ['rebuild', 'muscle', 'fat_loss', 'strength', 'endurance'] as const) {
    for (const venue of ['home', 'gym', 'outdoors'] as const) {
      for (const sessions_per_week of [2, 3, 4, 5, 6, 7] as const) {
        for (const plan_weeks of [4, 8, 12, 26] as const) {
          for (const recent_operation of [false, true]) {
            const plan = generateTrainingPlan(userId, { ...baseInput, goal, venue, sessions_per_week, plan_weeks, recent_operation })
            for (const day of plan.program_days) texts.add(day.name)
            for (const program of plan.programs) texts.add(program.name).add(program.description)
            for (const exercise of plan.exercises) texts.add(exercise.notes)
          }
        }
      }
    }
  }
  texts.delete('')
  assert.ok(texts.size > 40)
  assert.deepEqual([...texts].filter(text => !UI_TRANSLATIONS[text]?.ro || !UI_TRANSLATIONS[text]?.th), [])
})
