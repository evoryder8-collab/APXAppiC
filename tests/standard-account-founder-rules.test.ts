import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { buildSeedData } from '../src/data/seed.ts'
import { mealMacroStatus } from '../src/lib/mealMacroGuidance.ts'
import { recommendActivityMode } from '../src/lib/personalProtocol.ts'
import { guidedProgramForDate, planForDate, programDaysForDate } from '../src/lib/plan.ts'
import { bespokePersonaFor } from '../src/lib/profilePolicy.ts'
import { whatYourBodyNeeds } from '../src/lib/rpg.ts'
import { simpleActivityProgress } from '../src/lib/simpleMode.ts'
import { repairSeedDefinitions, shouldRepairSeedDefinitions } from '../src/lib/seedRepair.ts'
import { EMPTY_DATA, type AppData, type Exercise, type Profile, type ProgramDay } from '../src/lib/types.ts'

/* A standard account stores the default persona, so the persona alone never
   says whose programme this is. The fixture mirrors a real standard account:
   one main programme of dated, guided morning circles. */
const owner = '5b1d7a52-6c0e-4d0a-9f0e-3a1c2b4d5e6f'
const programID = 'a1000000-0000-4000-8000-000000000001'
const friday = '2026-12-04'

const profile: Profile = {
  id: owner, user_id: owner, persona: 'constantine', profile_kind: 'standard', bespoke_protocol_id: null,
  display_name: 'Standard athlete', sex: 'male', weight_kg: 80, body_fat_pct: null, height_cm: 180, birthdate: '1990-01-01',
  activity_level: 'moderate', goal: 'recomp', target_kcal: null, target_protein_g: null, target_fat_g: null,
  target_carbs_g: null, training_time: '07:00', baseline_date: '2026-12-01', profile_note: '', seed_version: 8,
  calibration_k: 1, calibration_history: [], updated_at: '2026-12-01T00:00:00Z',
}

const day = (id: string, name: string, date: string, weekday: number): ProgramDay => ({
  id, user_id: owner, program_id: programID, weekday, name, day_type: 'strength', est_minutes: 20,
  warmup_note: '', sort_order: 0, session_mode: 'guided', is_active: true, scheduled_date: date,
})

const circle = (dayID: string): Exercise[] => ([
  ['Push-Up', 4, 12, 12], ['Bodyweight Squat', 4, 12, 12], ['Dumbbell Curl', 4, 12, 12], ['Band Pull-Apart', 3, 15, 20],
] as const).map(([name, sets, repMin, repMax], index) => ({
  id: `${dayID}-exercise-${index + 1}`, user_id: owner, program_day_id: dayID, name, sets, rep_min: repMin,
  rep_max: repMax, rep_unit: 'reps', per_side: false, rest_sec: 60, work_group_id: `${dayID}-circle`,
  work_group_position: index + 1, tempo_up_s: 1, tempo_down_s: 2, tempo_pause_s: 0, tempo_note: '',
  notes: `Morning circle · round ${index + 1}`, increment_kg: 0, is_lite: false, optional: false, sort_order: index,
}))

function standardAccount(days: ProgramDay[], exercises: Exercise[]): AppData {
  const { training_induction: _induction, training_protocol: _protocol, ...addons } = buildSeedData(owner, 'constantine').settings!.addons
  return {
    ...EMPTY_DATA,
    profile,
    settings: { user_id: owner, voice_on: true, ticks_on: true, notifications_on: false, guardian_factor: 1.5,
      addons: { ...addons, training_induction_skipped: true } },
    programs: [{ id: programID, user_id: owner, slug: 'main', name: 'Morning plan', description: '' }],
    program_days: days,
    exercises,
  }
}

const morning = day('d3000000-0000-4000-8000-000000000003', 'AM · Day 3 · Push-Ups, Squats & Curls', friday, 5)
const account = standardAccount([morning], circle(morning.id))

test('a standard account is planned exactly as stored, with no founder badge or swap', () => {
  for (const lite of [false, true]) {
    const plan = planForDate(account, 'main', friday, lite)
    assert.equal(plan.programDay?.id, morning.id)
    assert.deepEqual(plan.badges.filter((badge) => !badge.startsWith('Lite')), [])
    assert.equal(plan.isDeload, false)
  }
  const plan = planForDate(account, 'main', friday, false)
  assert.deepEqual(
    plan.exercises.map((exercise) => [exercise.name, exercise.planned_sets, exercise.rep_min, exercise.rep_max, exercise.rest_sec, exercise.swapped]),
    [
      ['Push-Up', 4, 12, 12, 60, false],
      ['Bodyweight Squat', 4, 12, 12, 60, false],
      ['Dumbbell Curl', 4, 12, 12, 60, false],
      ['Band Pull-Apart', 3, 15, 20, 60, false],
    ],
  )
  assert.deepEqual(plan.exercises.map((exercise) => exercise.work_group_position), [1, 2, 3, 4])
  assert.ok(plan.exercises.every((exercise) => exercise.notes.startsWith('Morning circle · ')))
})

test('a dated day of a standard account is returned only on its own date', () => {
  assert.deepEqual(programDaysForDate(account, 'main', friday).map((plan) => plan.programDay?.id), [morning.id])
  for (const other of ['2026-12-03', '2026-12-05', '2026-11-27', '2026-12-11']) {
    assert.deepEqual(programDaysForDate(account, 'main', other), [])
    assert.equal(planForDate(account, 'main', other, false).programDay, null)
  }
  assert.equal(guidedProgramForDate(account, friday, false, false), 'main')
})

test('a standard Tuesday session keeps its own exercises instead of the founder push-up benchmark', () => {
  const tuesday = day('d2000000-0000-4000-8000-000000000002', 'Day 2 · Push-Ups, Squats & Curls', '2026-12-01', 2)
  const stored = circle(tuesday.id)
  const plan = planForDate(standardAccount([tuesday], stored), 'main', '2026-12-01', false)
  assert.deepEqual(plan.exercises.map((exercise) => exercise.id), stored.map((exercise) => exercise.id))
  assert.deepEqual(plan.exercises.map((exercise) => exercise.planned_sets), [4, 4, 4, 3])
  assert.deepEqual(plan.badges, [])
})

test('a standard account keeps an exercise it named after Focus T25', () => {
  const monday = day('d1000000-0000-4000-8000-000000000001', 'Day 1 · Conditioning', '2026-11-30', 1)
  const own: Exercise = { ...circle(monday.id)[0], name: 'Focus T25 · Cardio', notes: 'My own video' }
  const plan = planForDate(standardAccount([monday], [own]), 'main', '2026-11-30', false)
  assert.deepEqual(plan.exercises.map((exercise) => [exercise.name, exercise.notes]), [['Focus T25 · Cardio', 'My own video']])
})

test('seed repair leaves a standard account untouched even below the current seed version', () => {
  assert.equal(shouldRepairSeedDefinitions(account), false)
  const behind = { ...account, profile: { ...profile, seed_version: 7 } }
  assert.equal(shouldRepairSeedDefinitions(behind), false)
  const repair = repairSeedDefinitions(behind, buildSeedData(owner, 'constantine'))
  assert.equal(repair.data, behind)
  assert.equal(repair.needsRepair, false)
  assert.deepEqual(repair.removed, { meals: [], supplements: [], exercises: [] })
  assert.deepEqual(Object.values(repair.missing).flat(), [])
})

const founders = [
  ['9a0fffbc-bb02-40ac-834a-d4e339b32574', 'constantine', 'constantine-v8.5'],
  ['f1cc8158-0480-47c9-a2f1-bd03890182f9', 'june', 'june-v8.4'],
  ['ed1fa9d3-9d39-4d39-9b66-a51f2d140492', 'matthew', 'matthew-v1'],
  ['ce883869-fe72-4371-9788-5723d76f07b5', 'iulian', 'iulian-v2'],
] as const

test('only a verified founder account yields its founder persona', () => {
  for (const [user_id, persona, bespoke_protocol_id] of founders) {
    assert.equal(bespokePersonaFor({ user_id, persona, profile_kind: 'bespoke', bespoke_protocol_id }), persona)
    assert.equal(bespokePersonaFor({ user_id: owner, persona, profile_kind: 'bespoke', bespoke_protocol_id }), null)
    assert.equal(bespokePersonaFor({ user_id, persona, profile_kind: 'standard', bespoke_protocol_id: null }), null)
  }
  assert.equal(bespokePersonaFor(profile), null)
  assert.equal(bespokePersonaFor(null), null)
})

test('one seeded programme carries founder rules only on the founder’s verified account', () => {
  const seeded = (userId: string): AppData => {
    const data = buildSeedData(userId, 'constantine')
    return { ...data, settings: { ...data.settings!, addons: { ...data.settings!.addons, training_protocol: { version: 85, start_date: '2026-11-30' } } } }
  }
  const verified = planForDate(seeded(founders[0][0]), 'main', '2026-12-01', false)
  assert.ok(verified.badges.includes('V8.5 · week 1'), verified.badges.join(' | '))
  assert.equal(verified.exercises[0].name, 'Strict Push-Up Max Test')

  const unverified = planForDate(seeded(owner), 'main', '2026-12-01', false)
  assert.deepEqual(unverified.badges, [])
  assert.ok(unverified.exercises.length > 0 && unverified.exercises.every((exercise) => !exercise.swapped))
})

test('without a verified founder the meal, recovery and activity rules are the generic ones', () => {
  assert.equal(mealMacroStatus(110, 100, 'carbs', null, 'recomp').upperGuide, 120)
  assert.equal(mealMacroStatus(110, 100, 'carbs', 'constantine', 'recomp').upperGuide, 115)
  const strengthDay = { strengthCompleted: true, focusT25Completed: true, gimbalMinutes: 600 }
  assert.deepEqual(recommendActivityMode(null, { steps: 0, activeCalories: 0, exerciseMinutes: 0 }, strengthDay),
    recommendActivityMode(null, { steps: 0, activeCalories: 0, exerciseMinutes: 0 }))
  assert.equal(recommendActivityMode('constantine', { steps: 0, activeCalories: 0, exerciseMinutes: 0 }, strengthDay).level, 'extra')
  assert.equal(simpleActivityProgress(null, 'recomp', 0, 250, 0), simpleActivityProgress('constantine', 'recomp', 0, 250, 0))
  assert.notEqual(simpleActivityProgress(null, 'recomp', 0, 175, 0), simpleActivityProgress('june', 'recomp', 0, 175, 0))
})

const source = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8')

test('meal guide, post-workout prompt and activity check-in key founder rules on the verified founder', () => {
  const composer = source('../src/components/food/MealComposer.tsx')
  assert.match(composer, /bespokePersonaFor\(data\.profile\)/, 'meal guide reads the verified founder')
  assert.doesNotMatch(composer, /ATHLETE_SUPPORT_PROTOCOLS\[data\.profile\.persona\]/, 'founder meal lists are not keyed on the raw persona')
  assert.doesNotMatch(composer, /data\.profile\?\.persona \?\? 'matthew'/, 'meal macro guide is not keyed on the raw persona')
  /* Saved lists stay under the key every account already wrote them to. */
  assert.ok(composer.includes('`${data.profile.persona}:${guideSlot}:${data.profile.goal}:${language}${postWorkoutDinnerActive ? \':post-workout-dinner\' : \'\'}`'))

  const player = source('../src/pages/Player.tsx')
  assert.match(player, /bespokePersonaFor\(data\.profile\)/, 'post-workout prompt reads the verified founder')
  assert.doesNotMatch(player, /const persona = data\.profile\?\.persona\n/, 'post-workout prompt is not keyed on the raw persona')

  assert.match(source('../src/components/WatchActivityCheckin.tsx'), /recommendActivityMode\(bespokePersonaFor\(profile\), \{/,
    'activity check-in reads the verified founder')

  const activities = source('../src/components/TodaysActivities.tsx')
  assert.match(activities, /const persona = bespokePersonaFor\(profile\)\n\s+if \(persona === 'constantine'\)/, 'activity presets read the verified founder')
  assert.doesNotMatch(activities, /if \(profile\.persona === '(constantine|june|matthew)'\) \{\n\s+return \[/, 'a founder’s work presets are not keyed on the raw persona')
  /* The Daily targets card beside this panel already decides whole-day mode from the verified protocol. */
  assert.doesNotMatch(activities, /recommendationOnly = profile\.persona/, 'whole-day mode is not keyed on the raw persona')

  for (const page of ['../src/pages/Nutrition.tsx', '../src/pages/SimpleHome.tsx']) {
    assert.doesNotMatch(source(page), /recommendActivityMode\(profile\?\.persona/, `${page} reads the verified founder for activity cut-offs`)
  }
  assert.doesNotMatch(source('../src/pages/SimpleHome.tsx'), /simpleActivityProgress\(\s*profile\.persona,/, 'the activity ring reads the verified founder')
})

test('avatar advice names a founder’s own weekly slots only on that founder’s verified account', () => {
  /* Only the three most severe items are returned: a falling endurance trend and a lagging lower body. */
  const snapshot = (user_id: string) => [70, 50].map((endurance, index) => ({ id: `s${index}`, user_id, date: friday,
    overall: 60, health: 60, joint: 60, flexibility: 60, endurance, strength: 60, strength_upper: 80, strength_lower: 40 }))
  const prescriptions = (data: AppData, user_id: string) => Object.fromEntries(
    whatYourBodyNeeds(data, snapshot(user_id)).map((advice) => [advice.statKey, advice.prescription]))

  const standard = prescriptions(account, owner)
  assert.equal(standard.endurance, 'One conditioning session this week restores the trend.')
  assert.equal(standard.strength_lower, 'Keep your lower-body sessions so the lower body can close the gap.')

  const founderProfile: Profile = { ...profile, id: founders[0][0], user_id: founders[0][0], profile_kind: 'bespoke', bespoke_protocol_id: 'constantine-v8.5' }
  const founder = prescriptions({ ...account, profile: founderProfile }, founders[0][0])
  assert.equal(founder.endurance, 'One FocusT25 session restores the trend. Saturday is the slot.')
  assert.equal(founder.strength_lower, 'Protect Monday and Friday so the lower body can close the gap.')
})
