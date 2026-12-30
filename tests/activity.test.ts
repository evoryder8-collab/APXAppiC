import test from 'node:test'
import assert from 'node:assert/strict'
import {
  ACTIVITY_BY_ID,
  ACTIVITY_CATEGORIES,
  activityBmr,
  activityLevelForPal,
  calibrateActivityK,
  isWeeklyCalibrationDue,
  championshipPrefill,
  emptyActivityBlock,
  estimateActivityDay,
  netKcalForBlock,
  resolveDailyBurnedEnergy,
  type ActivityBlock,
} from '../src/lib/activity.ts'
import { buildTargetMealPlan, computeTargets, type Targets } from '../src/lib/nutrition.ts'

const baseProfile = {
  weight_kg: 70,
  height_cm: 175,
  birthdate: '1992-07-25',
  sex: 'male' as const,
  body_fat_pct: 20,
  body_fat_source: 'dexa' as const,
  activity_level: 'moderate' as const,
  goal: 'recomp' as const,
  calibration_k: 1,
}

test('weekly calibration waits seven calendar days and rejects invalid history', () => {
  const now = new Date(2026, 8, 9, 12)
  for (const [last, expected] of [
    [undefined, true], [new Date(2026, 8, 9, 1).toISOString(), false],
    [new Date(2026, 8, 3, 12).toISOString(), false],
    [new Date(2026, 8, 2, 23, 59, 59).toISOString(), true],
    [new Date(2026, 8, 10, 12).toISOString(), false], ['invalid', false],
  ] as const) assert.equal(isWeeklyCalibrationDue(last, now), expected, last)
})

function closeTo(actual: number, expected: number, tolerance = 0.01): void {
  assert.ok(Math.abs(actual - expected) <= tolerance, `${actual} was not within ${tolerance} of ${expected}`)
}

function block(typeId: string, patch: Partial<ActivityBlock> = {}): ActivityBlock {
  const type = ACTIVITY_BY_ID.get(typeId)
  assert.ok(type, `Missing catalog type ${typeId}`)
  return { ...emptyActivityBlock(type, `${typeId}-test`), ...patch }
}

test('activity catalogue leads with broadly useful groups before specialist work', () => {
  assert.deepEqual(
    ACTIVITY_CATEGORIES.map(({ id, label }) => [id, label]),
    [
      ['work', 'Work: general'],
      ['life', 'Errands & life'],
      ['camera', 'Work: camera'],
      ['therapy', 'Work: hands-on therapy'],
      ['training', 'Training'],
      ['device', 'Device import'],
    ],
  )
})

test('zero-block day reports sedentary observed burn while retaining the habitual prescription', () => {
  const estimate = estimateActivityDay(baseProfile, [])
  const bmr = activityBmr(baseProfile)
  assert.equal(estimate.floorKcal, Math.round(bmr * 1.2))
  assert.equal(estimate.tdee, estimate.floorKcal)
  assert.equal(estimate.level, 'sedentary')
  assert.equal(estimate.targetKcal, Math.round(bmr * 1.55 * 0.90))
})

test('activity target policy does not invent a BMR multiplier floor', () => {
  const estimate = estimateActivityDay({ ...baseProfile, activity_level: 'sedentary' }, [], ACTIVITY_BY_ID, 0.9)
  const bmr = activityBmr(baseProfile)
  assert.equal(estimate.targetKcal, Math.round(bmr * 1.2 * 0.9))
})

test('no day asks for more than 20 % less than the person burns', () => {
  const estimate = estimateActivityDay(baseProfile, [], ACTIVITY_BY_ID, 0.5)
  assert.equal(estimate.targetKcal, Math.round(activityBmr(baseProfile) * 1.55 * 0.8))
})

test('Quick Mode uses the selected multiplier before applying the goal factor', () => {
  const targets = computeTargets({ ...baseProfile, activity_level: 'sedentary' })
  const bmr = activityBmr(baseProfile)
  assert.equal(targets.tdee, Math.round(bmr * 1.2))
  assert.equal(targets.kcal, Math.round(targets.tdee * 0.90))
})

test('a measured BMR becomes the authoritative source for TDEE and targets', () => {
  const targets = computeTargets({
    ...baseProfile,
    activity_level: 'moderate',
    goal: 'maintain',
    custom_bmr: 1840,
    custom_bmr_source: 'indirect_calorimetry',
  })

  assert.equal(targets.bmrSource, 'custom')
  assert.equal(targets.activeBmr, 1840)
  assert.equal(targets.tdee, Math.round(1840 * 1.55))
  assert.equal(targets.kcal, targets.tdee)
  assert.notEqual(targets.bmrKatch, targets.activeBmr)
})

test('massage, supermarket, and incidental steps add only net energy above the floor', () => {
  const blocks = [
    block('massage-session', { quantity: 2, durationMin: 60 }),
    block('supermarket-trip', { quantity: 1, durationMin: 25 }),
    block('incidental-steps', { steps: 8000 }),
  ]
  closeTo(netKcalForBlock(blocks[0], 70), 392)
  closeTo(netKcalForBlock(blocks[1], 70), 52.5)
  closeTo(netKcalForBlock(blocks[2], 70), 308)
  const estimate = estimateActivityDay(baseProfile, blocks)
  assert.equal(estimate.rawBlockKcal, 753)
  assert.ok(Math.abs(estimate.tdee - (estimate.floorKcal + estimate.rawBlockKcal)) <= 1)
  assert.equal(estimate.level, activityLevelForPal(estimate.tdee / estimate.bmr))
})

test('run distance and discounted watch calories dedupe with max instead of sum', () => {
  const run = block('jog-run', { distanceKm: 5, watchKcal: 420 })
  closeTo(netKcalForBlock(run, 70), 350)
  assert.notEqual(netKcalForBlock(run, 70), 686)
})

test('whole-day wearable burn supersedes rather than adds activity estimates', () => {
  const estimates = [{ computed_kcal: 400 }, { computed_kcal: 200 }]

  assert.equal(resolveDailyBurnedEnergy(900, estimates), 900)
  assert.equal(resolveDailyBurnedEnergy(null, estimates), 600)
  assert.equal(resolveDailyBurnedEnergy(-20, estimates), 600)
})

// iPhone testLoggedActivityAboveTheWatchFigureIsTheDaysActivityEnergy
test('a Watch worn for part of the day does not shrink what was logged', () => {
  assert.equal(resolveDailyBurnedEnergy(441, [{ computed_kcal: 768.6 }]), 769)
  assert.equal(resolveDailyBurnedEnergy(769, [{ computed_kcal: 441 }]), 769)
  assert.equal(resolveDailyBurnedEnergy(Number.NaN, [{ computed_kcal: 441 }, { computed_kcal: Number.NaN }]), 441)

  const logged = [block('massage-session', { quantity: 2, durationMin: 60 })]
  const withWatch = estimateActivityDay(baseProfile, logged, ACTIVITY_BY_ID, undefined, 100)
  assert.equal(withWatch.rawBlockKcal, 392)
  assert.deepEqual(withWatch, estimateActivityDay(baseProfile, logged))
})

test('precise target math replaces block burn with whole-day wearable burn once', () => {
  const blocks = [
    block('massage-session', { quantity: 2, durationMin: 60 }),
    block('supermarket-trip', { quantity: 1, durationMin: 25 }),
  ]
  const blockOnly = estimateActivityDay(baseProfile, blocks)
  const wearableResolved = estimateActivityDay(baseProfile, blocks, ACTIVITY_BY_ID, undefined, 900)

  assert.notEqual(blockOnly.rawBlockKcal, 900)
  assert.equal(wearableResolved.rawBlockKcal, 900)
  assert.equal(wearableResolved.tdee, wearableResolved.floorKcal + 900)
})

test('observed wearable energy does not replace habitual target or macro context', () => {
  const estimate = estimateActivityDay({
    ...baseProfile,
    custom_bmr: 1200,
    goal: 'recomp',
  }, [], ACTIVITY_BY_ID, undefined, 100)

  assert.equal(estimate.targetKcal, 1674)
  assert.equal(estimate.proteinG, 146)
  assert.equal(estimate.fatG, 49)
  assert.equal(estimate.carbsG, 162)
})

test('championship prefill reaches extra active without manual blocks', () => {
  let index = 0
  const estimate = estimateActivityDay(baseProfile, championshipPrefill(() => `event-${index++}`))
  assert.equal(estimate.level, 'extra')
  assert.ok(estimate.pal >= 2)
})

test('goal changes recalculate protein, fat, carbohydrate and calories together', () => {
  const blocks = [block('full-gym', { durationMin: 60 })]
  const recomp = estimateActivityDay({ ...baseProfile, goal: 'recomp' }, blocks)
  const maintain = estimateActivityDay({ ...baseProfile, goal: 'maintain' }, blocks)
  const bulk = estimateActivityDay({ ...baseProfile, goal: 'bulk' }, blocks)
  assert.ok(recomp.proteinG > maintain.proteinG)
  assert.ok(maintain.proteinG > bulk.proteinG)
  assert.ok(recomp.targetKcal < maintain.targetKcal)
  assert.ok(maintain.targetKcal < bulk.targetKcal)
  assert.ok(recomp.fatG < maintain.fatG)
  assert.ok(maintain.fatG < bulk.fatG)
  assert.ok(recomp.carbsG < maintain.carbsG)
  assert.ok(maintain.carbsG < bulk.carbsG)

  const meals = [
    { id: 'oats', user_id: 'user', time: '08:00', name: 'Oat Jar', foods: 'Oats', kcal: 700, protein_g: 45, fat_g: 18, carbs_g: 95, full_days_only: false, sort_order: 0 },
    { id: 'dinner', user_id: 'user', time: '18:30', name: 'Dinner', foods: 'Dinner', kcal: 700, protein_g: 50, fat_g: 20, carbs_g: 120, full_days_only: false, sort_order: 1 },
    { id: 'casein', user_id: 'user', time: '21:00', name: 'Casein shake', foods: 'Casein', kcal: 180, protein_g: 35, fat_g: 2, carbs_g: 4, full_days_only: false, sort_order: 2 },
  ]
  const asTargets = (estimate: typeof recomp): Targets => ({
    bmrMifflin: estimate.bmr,
    bmrKatch: estimate.bmr,
    tdee: estimate.tdee,
    kcal: estimate.targetKcal,
    protein_g: estimate.proteinG,
    fat_g: estimate.fatG,
    carbs_g: estimate.carbsG,
    water_l: 2.75,
    bmrSource: 'custom',
    activeBmr: estimate.bmr,
    targetProvenance: 'calculated',
    reviewState: 'ready',
    reviewReasons: [],
    isPublishable: true,
  })
  const recompMeals = buildTargetMealPlan(meals, asTargets(recomp), 'Sedentary')
  const bulkMeals = buildTargetMealPlan(meals, asTargets(bulk), 'Very active')
  assert.notEqual(
    recompMeals.reduce((sum, meal) => sum + meal.protein_g, 0),
    bulkMeals.reduce((sum, meal) => sum + meal.protein_g, 0),
  )
  assert.notEqual(recompMeals[0].foods, bulkMeals[0].foods)
  assert.match(recompMeals[0].portionNote, /oats .* instead of 80 g/i)
})

test('activity selection updates every macro and gives Iulian a realistic maintenance fat target', () => {
  const iulian = {
    ...baseProfile,
    weight_kg: 78,
    height_cm: 177,
    birthdate: '1997-05-09',
    body_fat_pct: 13,
    goal: 'maintain' as const,
  }
  const sedentary = computeTargets({ ...iulian, activity_level: 'sedentary' })
  const moderate = computeTargets({ ...iulian, activity_level: 'moderate' })
  const extra = computeTargets({ ...iulian, activity_level: 'extra' })
  assert.ok(sedentary.protein_g < moderate.protein_g)
  assert.ok(moderate.protein_g < extra.protein_g)
  assert.ok(sedentary.fat_g < moderate.fat_g)
  assert.ok(moderate.fat_g < extra.fat_g)
  assert.ok(sedentary.carbs_g < moderate.carbs_g)
  assert.ok(moderate.carbs_g < extra.carbs_g)
  assert.ok(moderate.fat_g >= 80)
  const fatShare = moderate.fat_g * 9 / moderate.kcal
  assert.ok(fatShare >= 0.26 && fatShare <= 0.29)
})

test('two weeks of stable weight and higher observed intake nudges calibration upward', () => {
  const days = Array.from({ length: 14 }, (_, index) => ({
    date: `2026-07-${String(index + 1).padStart(2, '0')}`,
    intakeKcal: 2300,
    morningWeightKg: 70,
    predictedTdee: 2100,
  }))
  const result = calibrateActivityK(days, 1)
  assert.equal(result.eligible, true)
  assert.equal(result.observedTdee, 2300)
  assert.equal(result.predictedTdee, 2100)
  closeTo(result.nextK, 1 + 0.2 * (200 / 2100), 0.0001)
  assert.ok(result.nextK <= 1.15)
})

test('the same shared activity scales to each viewing profile weight', () => {
  const massage = block('massage-session', { quantity: 1, durationMin: 60 })
  const seventyKg = netKcalForBlock(massage, 70)
  const fiftyEightKg = netKcalForBlock(massage, 58)
  closeTo(seventyKg, 196)
  closeTo(fiftyEightKg, 162.4)
  assert.ok(seventyKg > fiftyEightKg)
})

test('catalog MET edits are honored without changing application code', () => {
  const massage = block('massage-session', { quantity: 1, durationMin: 60 })
  const original = ACTIVITY_BY_ID.get('massage-session')!
  const editedCatalog = new Map(ACTIVITY_BY_ID)
  editedCatalog.set('massage-session', { ...original, met: 5 })
  closeTo(netKcalForBlock(massage, 70, editedCatalog), 266)
})

test('PAL thresholds map exactly to the intelligent labels', () => {
  assert.equal(activityLevelForPal(1.39), 'sedentary')
  assert.equal(activityLevelForPal(1.4), 'light')
  assert.equal(activityLevelForPal(1.55), 'moderate')
  assert.equal(activityLevelForPal(1.75), 'very')
  assert.equal(activityLevelForPal(2), 'extra')
})
