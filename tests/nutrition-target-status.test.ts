import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { createServer } from 'vite'
import { calorieTargetNotes } from '../src/lib/nutritionTargetPresentation.ts'
import { UI_TRANSLATIONS } from '../src/lib/translations.ts'
import { computeTargets, earlierTargets, nutritionPlanContext, pastTargets, scoreGoalHistory, targetsOnDay, type Targets } from '../src/lib/nutrition.ts'
import { nutritionDayLabel, resolveNutritionCalorieBalance } from '../src/lib/nutritionBalance.ts'
import { simpleDailyProgress } from '../src/lib/simpleMode.ts'
import { waterTargetResolver } from '../src/lib/dayHydration.ts'
import { EMPTY_DATA, type AppData, type DailyLog, type Profile } from '../src/lib/types.ts'
import type { HydrationPreferences } from '../src/lib/hydrationLedger.ts'
import { todaysNutrition } from '../src/lib/todaysNutrition.ts'
import { computeEngine } from '../src/lib/rpg.ts'

const sourceRoot = new URL('../src/', import.meta.url)
const source = (path: string): string => readFileSync(new URL(path, sourceRoot), 'utf8')

const authoredStatusCopy = [
  'Target source',
  'Resting energy',
  'Profile-calculated target',
  'Bespoke authored target',
  'Mifflin-St Jeor estimate',
  'Katch-McArdle estimate',
  'Measured by indirect calorimetry',
  'Earlier entered resting-energy value',
  'Bespoke resting-energy reference',
  'Review recommended',
  'Target unavailable',
  'Add a valid birthdate before FITR MAX calculates an energy target.',
  'Automatic energy targets are available only for adults aged 19 or older.',
  'Review your age, height, weight, sex and activity details before using this target.',
  'Review the resting-energy value before using this target.',
  'A DEXA-estimated BMR is saved as context; FITR MAX used the calculated resting-energy formula instead.',
  'Confirm that this earlier resting-energy value came from indirect calorimetry, or clear it to use the calculated formula.',
  'This calorie target cannot fit the protected protein and fat minimums. Review the inputs before using it.',
  'Your weight is low for your height. This target keeps your weight instead of lowering it.',
  'This is the lowest we go for you, so your body still gets what it needs.',
  'Your protein stops at about a third of your calories, so there is room for vegetables, fruit and grains.',
] as const

test('target provenance and every review reason have an explicit presentation', async () => {
  const presentation = await import('../src/lib/nutritionTargetPresentation.ts')

  assert.equal(presentation.targetProvenanceLabel('calculated'), 'Profile-calculated target')
  assert.equal(presentation.targetProvenanceLabel('bespoke_authored'), 'Bespoke authored target')
  assert.equal(presentation.restingEnergyProvenanceLabel({ bmrSource: 'mifflin', targetProvenance: 'calculated' }), 'Mifflin-St Jeor estimate')
  assert.equal(presentation.restingEnergyProvenanceLabel({ bmrSource: 'katch', targetProvenance: 'calculated' }), 'Katch-McArdle estimate')
  assert.equal(presentation.restingEnergyProvenanceLabel({ bmrSource: 'custom', targetProvenance: 'measured_indirect_calorimetry' }), 'Measured by indirect calorimetry')
  assert.equal(presentation.restingEnergyProvenanceLabel({ bmrSource: 'custom', targetProvenance: 'legacy_user_entered' }), 'Earlier entered resting-energy value')
  assert.equal(presentation.restingEnergyProvenanceLabel({ bmrSource: 'custom', targetProvenance: 'bespoke_authored' }), 'Bespoke resting-energy reference')

  const expectedReasons = new Set([
    'invalid_birthdate',
    'age_below_19',
    'implausible_demographics',
    'implausible_bmr',
    'dexa_estimated_bmr_ignored',
    'legacy_bmr_needs_review',
    'macro_infeasible',
    'low_body_weight',
    'low_calorie_target',
    'protein_limit',
  ])
  assert.deepEqual(new Set(Object.keys(presentation.TARGET_REVIEW_REASON_LABELS)), expectedReasons)
})

test('target provenance and review copy is authored in every offered web language', () => {
  for (const copy of authoredStatusCopy) {
    assert.ok(UI_TRANSLATIONS[copy]?.ro, `Romanian: ${copy}`)
    assert.ok(UI_TRANSLATIONS[copy]?.th, `Thai: ${copy}`)
  }
})

test('Nutrition and Settings display provenance and review reasons', () => {
  const nutrition = source('pages/Nutrition.tsx')
  const settings = source('pages/Settings.tsx')
  const status = source('components/nutrition/NutritionTargetStatus.tsx')

  assert.match(nutrition, /<NutritionTargetStatus targets=\{targets\} translate=\{tx\}/)
  assert.match(settings, /<NutritionTargetStatus targets=\{targets\} translate=\{t\}/)
  assert.match(status, /targets\.reviewReasons\.map/)
  assert.match(status, /targetProvenanceLabel\(targets\.targetProvenance\)/)
  assert.match(status, /restingEnergyProvenanceLabel\(targets\)/)
})

test('unpublishable targets fail closed at every web goal selector', () => {
  const nutrition = source('pages/Nutrition.tsx')
  const simple = source('pages/SimpleHome.tsx')
  const picker = source('components/nutrition/NutritionGoalPresetPicker.tsx')

  assert.match(nutrition, /<NutritionGoalPresetPicker[\s\S]*?disabled=\{!targets\.isPublishable\}/)
  assert.match(simple, /<NutritionGoalPresetPicker[\s\S]*?disabled=\{!targets\.isPublishable\}/)
  assert.match(picker, /disabled\?: boolean/)
  assert.match(picker, /disabled=\{disabled\}/)
  assert.match(picker, /if \(!disabled\) onSelect\(preset\.goal\)/)
})

/* A past day is judged against the targets it had. The iPhone keeps them in the settings add-ons
   (score_goal_history, planned_training_minutes); the website reads them and never writes them. */
const owner = '00000000-0000-0000-0000-0000000000aa'
const asOf = new Date('2026-12-11T12:00:00Z')
const today = '2026-12-11'
const past = '2026-11-27'

function person(goal: Profile['goal']): Profile {
  return {
    id: 'profile', user_id: owner, persona: 'iulian', display_name: 'Test', sex: 'male',
    weight_kg: 80, body_fat_pct: null, height_cm: 180, birthdate: '1990-01-01',
    activity_level: 'moderate', goal, target_kcal: null, target_protein_g: null,
    target_fat_g: null, target_carbs_g: null, training_time: '18:00', baseline_date: '2026-01-01',
    profile_note: '', seed_version: 1, calibration_k: 1, calibration_history: [], updated_at: '2026-01-01T00:00:00Z',
  }
}

/** The account as the iPhone leaves it after `addons` were kept with the settings. */
function account(goal: Profile['goal'], addons: Record<string, unknown> = {}): AppData {
  return {
    ...EMPTY_DATA,
    profile: person(goal),
    settings: { user_id: owner, voice_on: true, ticks_on: true, notifications_on: false, guardian_factor: 1.5,
      addons: { endurance1: false, endurance2: false, endurance3: false, ...addons } } as AppData['settings'],
  }
}

/** The goals a day had, in the shape the iPhone stores them: FBTargets keys, unrounded figures. */
function stored(targets: Targets, weightKG = 80, customWaterML?: number) {
  const { bmrMifflin, bmrKatch, tdee, kcal, protein_g, fat_g, carbs_g, water_l } = targets
  return { ...(customWaterML == null ? {} : { customWaterML }), weightKG,
    targets: { bmrMifflin, bmrKatch, tdee, kcal: kcal + 0.4, protein_g: protein_g - 0.4, fat_g, carbs_g, water_l } }
}

test('a past day that met its targets still reads as met after the targets change', () => {
  const had = computeTargets(person('maintain'), undefined, { asOf })
  // Today the person switches goal and the target rises; the iPhone noted the goals the day before had.
  const data = account('bulk', { score_goal_history: {
    current: stored(computeTargets(person('bulk'), undefined, { asOf })),
    past: [{ until: today, goals: stored(had) }],
  } })
  const now = computeTargets(data.profile!, undefined, { asOf })
  assert.ok(now.kcal > had.kcal)
  const history = scoreGoalHistory(data)

  const shown = targetsOnDay(now, history, past, today)
  assert.deepEqual([shown.kcal, shown.protein_g, shown.carbs_g, shown.fat_g], [had.kcal, had.protein_g, had.carbs_g, had.fat_g],
    'The day keeps the targets it had')
  const balance = resolveNutritionCalorieBalance(shown.kcal, had.kcal)
  assert.equal(balance.amount, 0, "Not 'Remaining' the difference to today's target")
  assert.equal(balance.isOverTarget, false)
  const ring = (target: Targets) => simpleDailyProgress({ completedMeals: 0, totalMeals: 0, consumed: had, target,
    waterLitres: 0, waterTargetLitres: 0, workoutScheduled: false, workoutCompleted: false, activityProgress: 1,
    supplements: [], goal: 'maintain' })
  assert.equal(ring(shown), 100, 'The Simple ring closes as it did on the day')

  assert.deepEqual(targetsOnDay(now, history, today, today), now, "Today reads against today's targets")
  assert.ok(ring(now) < 100)
  assert.equal(earlierTargets(history, today), null)
  assert.notEqual(earlierTargets(history, past), null)
})

// iPhone testTodayReadsItsOwnTargetsEvenWhenAClockSetAheadNotedALaterChange
test('today reads its own targets even when a clock set ahead noted a later change', () => {
  const had = computeTargets(person('maintain'), undefined, { asOf })
  // The goal changed while the clock was three days ahead, so the history says the old goal held until then.
  const data = account('bulk', { score_goal_history: {
    current: stored(computeTargets(person('bulk'), undefined, { asOf })),
    past: [{ until: '2026-12-14', goals: stored(had) }],
  } })
  const now = computeTargets(data.profile!, undefined, { asOf })
  assert.ok(now.kcal > had.kcal)
  const history = scoreGoalHistory(data)

  // The clock is right again.
  assert.deepEqual(targetsOnDay(now, history, today, today), now, "Today reads against today's targets")
  assert.equal(pastTargets(history, today, today), null, 'and the Nutrition and Simple pages name today\'s goal beside them')
  const shown = targetsOnDay(now, history, past, today)
  assert.deepEqual([shown.kcal, shown.protein_g, shown.carbs_g, shown.fat_g], [had.kcal, had.protein_g, had.carbs_g, had.fat_g],
    'A past day keeps the targets it had')
})

test("a day before any goal history, or another account's history, reads against today's targets", () => {
  const now = computeTargets(person('bulk'), undefined, { asOf })
  assert.deepEqual(targetsOnDay(now, scoreGoalHistory(account('bulk')), past, today), now, 'An account whose history was never written')
  const foreign = account('bulk', { score_goal_history: { past: [{ until: today, goals: stored(computeTargets(person('maintain'), undefined, { asOf })) }] } })
  foreign.settings = { ...foreign.settings!, user_id: 'someone-else' }
  assert.deepEqual(targetsOnDay(now, scoreGoalHistory(foreign), past, today), now, 'Settings of another account are not this one')
  const broken = account('bulk', { score_goal_history: { past: [{ until: today, goals: { weightKG: 80 } }] } })
  assert.deepEqual(scoreGoalHistory(broken).past, [], 'A history that does not decode whole is no history, as on the iPhone')
})

test('a past day keeps the water goal its plan and goals gave it after they change', () => {
  // No plan today; on the past day the plan set 60 minutes, the goal was a custom 3 L on another day, at 70 kg.
  const data = account('maintain', {
    planned_training_minutes: { [past]: 60, '2026-11-20': 45 },
    score_goal_history: { past: [
      { until: '2026-11-21', goals: { ...stored(computeTargets(person('maintain'), undefined, { asOf }), 70), customWaterML: 3_000 } },
      { until: today, goals: stored(computeTargets(person('maintain'), undefined, { asOf }), 70) },
    ] },
  })
  const history = scoreGoalHistory(data)
  const withHistory = waterTargetResolver(data, false, true, history)
  const withoutHistory = waterTargetResolver(data, false, true)

  const day = withHistory(past, today, 12)
  assert.equal(day.exerciseAdjustmentML, 400, 'The planned workout raised that day’s goal')
  assert.equal(day.baselineML, 2_500, 'at the weight the day had')
  assert.equal(withoutHistory(past, today, 12).exerciseAdjustmentML, 0, 'Read without the history')
  assert.equal(withHistory('2026-11-20', today, 12).targetML, 3_000, 'The custom goal that day had')
  assert.equal(withHistory(today, today, 12).exerciseAdjustmentML, 0, "Today follows today's plan")
  assert.equal(withHistory(today, today, 12).baselineML, withoutHistory(today, today, 12).baselineML)
})

/* The Avatar grades each day against the targets and water goal it had (iPhone AvatarScoreInputTests and
   NutritionDayTests: FitnessBrainService.scoredInput, FitnessBrainEngine's pastTargets). */
const month = Array.from({ length: 30 }, (_, index) => new Date(Date.UTC(2026, 8, 1 + index)).toISOString().slice(0, 10))
const startedSeptember = (goal: Profile['goal'], addons: Record<string, unknown> = {}): AppData => {
  const data = account(goal, addons)
  return { ...data, profile: { ...data.profile!, baseline_date: '2026-09-01' } }
}
const logged = (date: string, kcal: number | null, protein: number | null, water_l = 0): DailyLog => ({
  id: `log-${date}`, user_id: owner, date, kcal, protein_g: protein, fat_g: null, carbs_g: null, water_l,
  estimated_tdee: null, computed_pal: null, activity_mode: 'quick', weight_kg: null })
const waterGoal = (target_ml: number): HydrationPreferences => ({
  user_id: owner, target_ml, target_mode: 'custom', display_unit: 'liters', reminders_enabled: false,
  reminder_interval_minutes: 60, quiet_hours_start_minutes: 0, quiet_hours_end_minutes: 0, shows_preset_names: true,
  confirmation_haptics: true, motion_intensity: 'subtle', created_at: '2026-09-01T00:00:00Z', updated_at: '2026-09-01T00:00:00Z' })
const health = (data: AppData, through: string) => computeEngine(data, through).snapshots.at(-1)!.health

test('raising the water goal today leaves earlier days graded as they were', () => {
  const drank = month.map((date) => logged(date, null, null, 2.2))
  const before = health({ ...startedSeptember('maintain'), daily_logs: drank, hydration_preferences: waterGoal(2_000) }, '2026-10-01')
  assert.ok(before > health({ ...startedSeptember('maintain'), hydration_preferences: waterGoal(2_000) }, '2026-10-01'), '2.2 L a day lifts Health')
  // The goal rises to 3 L today; the iPhone noted the 2 L the days before had.
  const goals = (customWaterML: number) => ({ ...stored(computeTargets(person('maintain'), undefined, { asOf })), customWaterML })
  const raised = { ...startedSeptember('maintain', { score_goal_history: { current: goals(3_000), past: [{ until: '2026-10-02', goals: goals(2_000) }] } }),
    daily_logs: drank, hydration_preferences: waterGoal(3_000) }
  assert.equal(health(raised, '2026-10-02'), before)
})

test('changing weight or activity today leaves earlier days graded as they were', () => {
  const had = computeTargets(startedSeptember('maintain').profile!, nutritionPlanContext(undefined))
  assert.ok(had.isPublishable)
  const ate = month.map((date) => logged(date, Math.round(had.kcal), Math.round(had.protein_g) + 5))
  const before = health({ ...startedSeptember('maintain'), daily_logs: ate }, '2026-10-01')
  assert.ok(before > health(startedSeptember('maintain'), '2026-10-01'), 'eating to the targets lifts Health')
  const changed = startedSeptember('maintain', { score_goal_history: { past: [{ until: '2026-10-02', goals: stored(had) }] } })
  changed.profile = { ...changed.profile!, weight_kg: 105, activity_level: 'sedentary' }
  assert.equal(health({ ...changed, daily_logs: ate }, '2026-10-02'), before)
})

test('the Avatar grades a past day against the water goal the screens show for it', () => {
  // On the past day the plan set 60 minutes of training; no plan trains that day now.
  const data = account('maintain', { planned_training_minutes: { [past]: 60 } })
  const shown = waterTargetResolver(data, false, true, scoreGoalHistory(data))(past, today, 12).targetML
  const todaysPlan = waterTargetResolver(data, false, true)(past, today, 12).targetML
  assert.ok(shown > todaysPlan, 'the planned workout raised that day\u2019s goal')
  const between = { ...data, daily_logs: [logged(past, null, null, (shown + todaysPlan) / 2_000)] }
  assert.equal(computeEngine(between, today).hydrationDays[past], false, 'short of the goal the day had')
  assert.equal(computeEngine({ ...between, daily_logs: [logged(past, null, null, shown / 1_000)] }, today).hydrationDays[past], true)
})

const lowWeight = 'Your weight is low for your height. This target keeps your weight instead of lowering it.'
const lowestCalories = 'This is the lowest we go for you, so your body still gets what it needs.'
const proteinStops = 'Your protein stops at about a third of your calories, so there is room for vegetables, fruit and grains.'

test('every limit on the target is said directly under the calorie number', async () => {
  const cut = { training_induction: { goal: 'fat_loss', plan_weeks: 4 } }
  const born = (age: number) => `${Number(today.slice(0, 4)) - age}-01-01`
  const small = account('maintain', cut)
  small.profile = { ...small.profile!, goal: 'recomp', sex: 'female', weight_kg: 45, height_cm: 150, birthdate: born(40), activity_level: 'sedentary' }
  const smallTargets = todaysNutrition(small, today)!
  assert.deepEqual([smallTargets.targets.tdee, smallTargets.targets.kcal, smallTargets.targets.reviewState], [1232, 1200, 'ready'], '985 kcal before')
  assert.deepEqual(calorieTargetNotes(smallTargets.targets), [lowestCalories])
  // The picker promises the same number: 3 % below what she burns, whichever cut she picks.
  assert.deepEqual(smallTargets.presets.map(({ factor, explanation }) => [Math.round(1232 * factor), explanation]), Array(3).fill([1200, lowestCalories]))
  assert.equal(smallTargets.energyGoal, 'recomp')
  small.profile = { ...small.profile!, birthdate: born(75) }
  assert.equal(todaysNutrition(small, today)!.energyGoal, 'maintain', 'the stop is above what she burns, which is no muscle gain')

  const large = account('maintain', cut)
  large.profile = { ...large.profile!, goal: 'recomp', sex: 'female', weight_kg: 95, height_cm: 165, birthdate: born(60), activity_level: 'sedentary' }
  const largeTargets = todaysNutrition(large, today)!.targets
  assert.deepEqual([largeTargets.kcal, largeTargets.protein_g, largeTargets.fat_g, largeTargets.carbs_g, largeTargets.reviewState], [1459, 128, 67, 86, 'ready'], '171 g protein and 43 g carbs before')
  assert.deepEqual(calorieTargetNotes(largeTargets), [proteinStops])

  const thin = account('maintain', cut)
  thin.profile = { ...thin.profile!, sex: 'female', weight_kg: 45, height_cm: 175, birthdate: born(30) }
  const held = todaysNutrition(thin, today)!
  assert.equal(held.targets.kcal, held.targets.tdee)
  assert.deepEqual(calorieTargetNotes(held.targets), [lowWeight])
  assert.equal(held.energyGoal, 'maintain')
  assert.equal(held.profile.goal, 'maintain', 'the chosen slot is not rewritten')
  assert.deepEqual(held.presets.map(({ factor, explanation }) => [factor, explanation]), Array(3).fill([1, lowWeight]))
  assert.deepEqual(calorieTargetNotes({ ...held.targets, isPublishable: false }), [])
  assert.deepEqual(calorieTargetNotes(todaysNutrition(account('recomp'), today)!.targets), [])

  // A past day that had another target is not described by what today's target says about itself.
  const yesterday = targetsOnDay(held.targets, scoreGoalHistory(account('maintain', {
    score_goal_history: { past: [{ until: today, goals: stored(computeTargets(person('recomp'), undefined, { asOf })) }] },
  })), past, today)
  assert.deepEqual([calorieTargetNotes(yesterday), yesterday.reviewState], [[], 'ready'])
  // The day before the lowest energy came keeps its 985 kcal, and says nothing about today's.
  const before = targetsOnDay(smallTargets.targets, scoreGoalHistory(account('maintain', { score_goal_history: { past: [
    { until: today, goals: stored({ ...smallTargets.targets, kcal: 985, fat_g: 31, carbs_g: 95 }) }] } })), past, today)
  assert.deepEqual([before.kcal, calorieTargetNotes(before)], [985, []])

  const vite = await createServer({ configFile: false, appType: 'custom', logLevel: 'silent', server: { middlewareMode: true, hmr: false, ws: false },
    optimizeDeps: { noDiscovery: true }, root: fileURLToPath(new URL('..', import.meta.url)) })
  try {
    const { NutritionGlance } = await vite.ssrLoadModule('/src/components/food/NutritionGlance.tsx')
    const { LanguageProvider } = await vite.ssrLoadModule('/src/lib/i18n.tsx')
    const { kcal, protein_g, carbs_g, fat_g } = smallTargets.targets
    const page = renderToStaticMarkup(createElement(LanguageProvider, null, createElement(NutritionGlance, { target: { kcal, protein_g, carbs_g, fat_g },
      targetNotes: calorieTargetNotes(smallTargets.targets), consumed: { kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0 },
      burnedKcal: 0, activityLevel: 'sedentary', status: 'PRIVATE' })))
    assert.ok(page.indexOf('1200 kcal') > 0 && page.indexOf('1200 kcal') < page.indexOf(lowestCalories) && page.indexOf(lowestCalories) < page.indexOf('Protein'), page)

    // The card in Settings says it too, without asking for a review.
    const { NutritionTargetStatus } = await vite.ssrLoadModule('/src/components/nutrition/NutritionTargetStatus.tsx')
    const card = (targets: Targets) => renderToStaticMarkup(createElement(NutritionTargetStatus, { targets, translate: (value: string) => value }))
    assert.ok(card(largeTargets).includes(proteinStops) && !card(largeTargets).includes('Review recommended'))
    assert.ok(card(held.targets).includes(lowWeight) && card(held.targets).includes('Review recommended'))
  } finally {
    await vite.close()
  }
})

test('daily targets follow the latest usable weigh-in while stored goals and profile stay intact', () => {
  const old = computeTargets(person('maintain'), undefined, { asOf })
  const data = account('bulk', { score_goal_history: { past: [{ until: today, goals: stored(old) }] } })
  data.daily_logs = [
    { ...logged('2026-12-12', null, null), weight_kg: 85 },
    { ...logged('2026-12-11', null, null), weight_kg: 95, user_id: 'someone-else' },
    { ...logged('2026-12-10', null, null), weight_kg: 74 },
  ]
  const result = todaysNutrition(data, today)!
  assert.equal(result.profile.weight_kg, 74)
  assert.deepEqual(result.targets, computeTargets({ ...person('bulk'), weight_kg: 74 }, undefined, { asOf, restingEnergy: 1690 }))
  assert.equal(targetsOnDay(result.targets, scoreGoalHistory(data), past, today).kcal, old.kcal)
  assert.equal(data.profile!.weight_kg, 80)
  assert.equal(todaysNutrition(EMPTY_DATA, today), null)
})

test('every website screen that shows a day’s targets reads the targets that day had', () => {
  const nutrition = source('pages/Nutrition.tsx')
  const simple = source('pages/SimpleHome.tsx')
  const composer = source('components/food/MealComposer.tsx')

  assert.match(nutrition, /targetsOnDay\(resolved, goalHistory, selectedLogDate, today\)/)
  assert.match(nutrition, /waterTargetResolver\(\{[^}]*\}, coachPolicy\.can_follow_coach_plan,\s*coachPolicy\.can_create_custom_workouts, goalHistory\)/)
  for (const page of [nutrition, simple, composer, source('pages/Settings.tsx')]) {
    assert.match(page, /todaysNutrition\(data,/)
    assert.doesNotMatch(page, /computeTargets\(/)
  }
  assert.match(simple, /targetsOnDay\(nutrition.targets, goalHistory, selectedDate, today\)/)
  assert.match(simple, /waterTargetResolver\(\{[^}]*\}, [^)]*, goalHistory\)/)
  assert.match(composer, /targetsOnDay\(nutrition.targets, scoreGoalHistory\(data\), mealDate, currentClock\.date\)/)
  // A day that kept earlier targets does not print today's goal name and activity level beside them.
  assert.match(nutrition, /namesTodaysGoal \? `\$\{nutritionPrescription\.kcal\} kcal · \$\{activeDayLabel\} · \$\{activeNutritionGoalPreset\.label\}` : `\$\{nutritionPrescription\.kcal\} kcal`/)
  assert.match(nutrition, /\{namesTodaysGoal && <AccentChip accent=\{amber\}>/)
  assert.match(simple, /namesTodaysGoal \? `\$\{nutritionPrescription\.kcal\} kcal · \$\{t\(activeNutritionGoalPreset\.label\)\}/)
})

test("the past day's Nutrition card names its own date instead of Today", () => {
  assert.equal(nutritionDayLabel(today, today, 'en'), 'Today')
  const label = nutritionDayLabel('2026-11-03', today, 'en')
  assert.notEqual(label, 'Today', 'A past day is not today')
  assert.ok(label.includes('2026') && label.includes('Nov') && label.includes('3'), label)
  assert.notEqual(nutritionDayLabel('2026-12-12', today, 'ro'), 'Today', 'Nor is a day ahead')
  assert.match(nutritionDayLabel('2026-11-03', today, 'ro'), /nov/)

  // Both website Nutrition cards carry the day they show.
  assert.match(source('pages/SimpleHome.tsx'), /<NutritionGlance\s+eyebrow=\{nutritionDayLabel\(selectedDate, today, language\)\}/)
  assert.match(source('pages/Nutrition.tsx'), /dateLabel=\{nutritionDayLabel\(selectedLogDate, today, language\)\}/)
})
