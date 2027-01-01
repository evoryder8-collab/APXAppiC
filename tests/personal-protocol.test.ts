import test from 'node:test'
import assert from 'node:assert/strict'
import {
  PERSONAL_CALORIE_PROTOCOLS,
  assessRecovery,
  typedScore,
  normalizeRecoveryHistory,
  normalizeWatchActivityHistory,
  personalTargetFor,
  postWorkoutMealTargetFor,
  powderGramsForProtein,
  recommendActivityMode,
  recommendTargetCalibration,
  withDay,
} from '../src/lib/personalProtocol.ts'
import { computeTargets, goalPresetForPlan, presetForPerson } from '../src/lib/nutrition.ts'
import type { ActivityLevel, Goal, Profile } from '../src/lib/types.ts'

const levels: ActivityLevel[] = ['sedentary', 'light', 'moderate', 'very', 'extra']
const goals: Goal[] = ['recomp', 'maintain', 'bulk']
const protectedPolicy = {
  constantine: {
    user_id: '9a0fffbc-bb02-40ac-834a-d4e339b32574',
    profile_kind: 'bespoke' as const,
    bespoke_protocol_id: 'constantine-v8.5' as const,
  },
  june: {
    user_id: 'f1cc8158-0480-47c9-a2f1-bd03890182f9',
    profile_kind: 'bespoke' as const,
    bespoke_protocol_id: 'june-v8.4' as const,
  },
}

const expected = {
  constantine: {
    calories: {
      recomp: [2300, 2400, 2450, 2650, 2900],
      maintain: [2400, 2500, 2550, 2750, 3000],
      bulk: [2550, 2650, 2700, 2900, 3150],
    },
    protein: { recomp: 150, maintain: 150, bulk: 150 },
    fat: { recomp: 75, maintain: 80, bulk: 85 },
    carbs: {
      recomp: [256, 281, 293, 343, 406],
      maintain: [270, 295, 307, 357, 420],
      bulk: [296, 321, 333, 383, 446],
    },
  },
  june: {
    calories: {
      recomp: [2200, 2200, 2200, 2350, 2550],
      maintain: [2200, 2250, 2300, 2450, 2650],
      bulk: [2300, 2350, 2400, 2550, 2750],
    },
    protein: { recomp: 85, maintain: 85, bulk: 85 },
    fat: { recomp: 90, maintain: 92, bulk: 95 },
    carbs: {
      recomp: [262, 262, 262, 300, 350],
      maintain: [258, 270, 283, 320, 370],
      bulk: [276, 288, 301, 338, 388],
    },
  },
} as const

test('all 30 bespoke goal and activity combinations match the native energy-safe macro table', () => {
  for (const persona of ['constantine', 'june'] as const) {
    for (const goal of goals) {
      for (const [index, activity_level] of levels.entries()) {
        const result = personalTargetFor({ persona, goal, activity_level, ...protectedPolicy[persona] })
        assert.ok(result)
        const kcal = expected[persona].calories[goal][index]
        const protein = expected[persona].protein[goal]
        const fat = expected[persona].fat[goal]
        assert.deepEqual(
          { kcal: result.kcal, protein: result.proteinG, fat: result.fatG, carbs: result.carbsG },
          { kcal, protein, fat, carbs: expected[persona].carbs[goal][index] },
          `${persona} ${goal} ${activity_level}`,
        )
        assert.ok(result.proteinG * 4 + result.fatG * 9 + result.carbsG * 4 <= result.kcal)
        assert.equal(result.tdee, expected[persona].calories.maintain[index])
      }
    }
  }
  assert.deepEqual(
    personalTargetFor({ persona: 'constantine', goal: 'recomp', activity_level: 'moderate', ...protectedPolicy.constantine }),
    { kcal: 2450, tdee: 2550, proteinG: 150, fatG: 75, carbsG: 293 },
  )
  assert.deepEqual(
    personalTargetFor({ persona: 'june', goal: 'bulk', activity_level: 'moderate', ...protectedPolicy.june }),
    { kcal: 2400, tdee: 2300, proteinG: 85, fatG: 95, carbsG: 301 },
  )
})

test('protocol metadata preserves the requested defaults and 14/21-day gates', () => {
  assert.deepEqual(
    {
      goal: PERSONAL_CALORIE_PROTOCOLS.constantine?.defaultGoal,
      activity: PERSONAL_CALORIE_PROTOCOLS.constantine?.defaultActivity,
      gate: PERSONAL_CALORIE_PROTOCOLS.constantine?.freezeLoggedDays,
    },
    { goal: 'recomp', activity: 'moderate', gate: 14 },
  )
  assert.deepEqual(
    {
      goal: PERSONAL_CALORIE_PROTOCOLS.june?.defaultGoal,
      activity: PERSONAL_CALORIE_PROTOCOLS.june?.defaultActivity,
      gate: PERSONAL_CALORIE_PROTOCOLS.june?.freezeLoggedDays,
    },
    { goal: 'bulk', activity: 'moderate', gate: 21 },
  )
})

test('Watch activity thresholds recommend a whole-day mode and never auto-apply it', () => {
  const constantineCases: Array<[number, number, ActivityLevel]> = [
    [3999, 249, 'sedentary'],
    [4000, 250, 'light'],
    [7500, 500, 'moderate'],
    [12000, 750, 'very'],
    [18000, 1100, 'extra'],
  ]
  for (const [steps, activeCalories, level] of constantineCases) {
    const recommendation = recommendActivityMode('constantine', { steps, activeCalories, exerciseMinutes: 0 })
    assert.equal(recommendation.level, level)
    assert.equal(recommendation.shouldAutoApply, false)
  }

  const juneCases: Array<[number, number, ActivityLevel]> = [
    [3999, 179, 'sedentary'],
    [4000, 180, 'light'],
    [7000, 350, 'moderate'],
    [11500, 550, 'very'],
    [16000, 800, 'extra'],
  ]
  for (const [steps, activeCalories, level] of juneCases) {
    const recommendation = recommendActivityMode('june', { steps, activeCalories, exerciseMinutes: 0 })
    assert.equal(recommendation.level, level)
    assert.equal(recommendation.shouldAutoApply, false)
  }

  assert.equal(
    recommendActivityMode('constantine', { steps: 3000, activeCalories: 200, exerciseMinutes: 0 }, { gimbalMinutes: 480 }).level,
    'extra',
  )
  assert.equal(
    recommendActivityMode('june', { steps: 3000, activeCalories: 150, exerciseMinutes: 0 }, { massageAppointments: 3 }).level,
    'moderate',
  )
  assert.equal(
    recommendActivityMode('constantine', { steps: 0, activeCalories: 0, exerciseMinutes: 25 }).level,
    'moderate',
  )
})

test('source-tagged recovery history remains valid across source changes', () => {
  const history = normalizeRecoveryHistory([
    { date: '2026-07-25', source: 'apple', sleep_score: 86, sleep_pct: null, recovery_pct: null, updated_at: '2026-07-25T07:00:00Z' },
    { date: '2026-07-26', source: 'other', sleep_score: null, sleep_pct: 91, recovery_pct: 74, updated_at: '2026-07-26T07:00:00Z' },
    { date: 'bad', source: 'other', sleep_pct: 80, recovery_pct: null, updated_at: '2026-07-26T07:00:00Z' },
  ])
  assert.equal(history.length, 2)
  assert.equal(history[0].source, 'other')
  assert.equal(history[1].source, 'apple')
  assert.equal(assessRecovery(history[1]).state, 'strong')
  assert.equal(assessRecovery(history[0]).state, 'strong')
  assert.equal(
    assessRecovery(
      { date: '2026-07-27', source: 'apple', sleep_score: 55, sleep_pct: null, recovery_pct: null, updated_at: '2026-07-27T07:00:00Z' },
      { consecutiveLowMornings: 2, decliningPerformance: true },
    ).state,
    'very_low',
  )
})

test('Watch history normalization retains the recommendation and explicit user selection separately', () => {
  const rows = normalizeWatchActivityHistory([
    {
      date: '2026-07-26',
      steps: 9000,
      active_calories: 600,
      exercise_minutes: 55,
      suggested_level: 'moderate',
      selected_level: 'light',
      updated_at: '2026-07-26T18:00:00Z',
    },
  ])
  assert.deepEqual(rows[0], {
    date: '2026-07-26',
    steps: 9000,
    active_calories: 600,
    exercise_minutes: 55,
    suggested_level: 'moderate',
    selected_level: 'light',
    updated_at: '2026-07-26T18:00:00Z',
  })
})

test('trend calibration is recommendation-only and June keeps the first 21 logged days stable', () => {
  assert.deepEqual(
    recommendTargetCalibration({
      persona: 'june',
      sufficientlyLoggedDays: 20,
      weeklyWeightChangeKg: -0.2,
      performanceTrend: 'stable',
    }),
    { eligible: false, deltaKcal: 0, label: 'Keep the initial targets stable for 21 sufficiently logged days.' },
  )
  assert.equal(
    recommendTargetCalibration({
      persona: 'june',
      sufficientlyLoggedDays: 21,
      weeklyWeightChangeKg: 0,
      monthlyWeightChangeKg: 0,
      performanceTrend: 'stable',
    }).deltaKcal,
    100,
  )
  assert.equal(
    recommendTargetCalibration({
      persona: 'constantine',
      sufficientlyLoggedDays: 14,
      weeklyWeightChangeKg: -0.3,
      performanceTrend: 'stable',
    }).deltaKcal,
    150,
  )
})

test('weekday post-workout targets and saved-label powder conversion are deterministic', () => {
  assert.deepEqual(postWorkoutMealTargetFor('constantine', 1), {
    proteinG: [35, 45],
    carbsG: [70, 100],
    normalBalancedMeal: false,
  })
  assert.equal(postWorkoutMealTargetFor('june', 4)?.normalBalancedMeal, true)
  assert.equal(powderGramsForProtein(90, 27), 30)
  assert.equal(powderGramsForProtein(0, 27), null)
})

// iPhone testAnAuthoredProtocolKeepsItsOwnFiguresAtAnyWeight
test('an authored protocol keeps its own figures at any weight', () => {
  const thin = { persona: 'june', ...protectedPolicy.june, goal: 'recomp', activity_level: 'moderate', sex: 'female',
    weight_kg: 45, height_cm: 175, birthdate: '1990-01-01', body_fat_pct: null } as Profile
  const targets = computeTargets(thin, { trainingGoal: 'fat_loss', planWeeks: 12 }, { asOf: new Date('2026-09-02T12:00:00Z') })
  assert.deepEqual([targets.kcal, targets.protein_g, targets.fat_g, targets.carbs_g], [2200, 85, 90, 262])
  assert.deepEqual(targets.reviewReasons, [])
  assert.equal(presetForPerson(goalPresetForPlan('recomp'), thin, 1_000).factor, 0.9)
})

test('a typing slip in the morning score is refused, never turned into a perfect score', () => {
  assert.deepEqual(['85', '0', '100', '72.6'].map(typedScore), [85, 0, 100, 73])
  assert.deepEqual(['855', '-5', '100.4', '', ' ', 'e'].map(typedScore), [null, null, null, null, null, null])
})

test('a day written anew leaves the other days as the iPhone stored them', () => {
  const stored = [{ date: '2026-12-30', steps: 12_000, source: 'apple_health', updated_at: '2' }, { date: '2026-12-30', steps: 9, updated_at: '1' }, { date: '2026-12-31', steps: 1, source: 'apple' },
    { date: '2026-12-31', steps: 2, source: 'other' }]
  assert.deepEqual(withDay(stored, { date: '2026-12-31', steps: 3 }), [{ date: '2026-12-31', steps: 3 }, stored[0]])
  assert.deepEqual(withDay(undefined, { date: '2026-12-31' }), [{ date: '2026-12-31' }])
})
