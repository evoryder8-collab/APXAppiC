import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import type { LoggedFoodEntry, LoggedMeal } from '../src/lib/food.ts'
import { completedWorkoutHistoryForDate } from '../src/lib/completedWorkoutHistory.ts'
import { manualWorkoutNotes } from '../src/lib/manualWorkout.ts'
import {
  analyzeMealTiming,
  comfortZone,
  daylineDateForInstant,
  daylineDateTimeToIso,
  daylineRatio,
  isQuietClock,
  layoutDaylineLabels,
  mealDaylineHeight,
  mealComfortWindow,
  mergeMealComfortBands,
  normalizeMealDaylineDensity,
  normalizeMealStartTimes,
  normalizeMealTimelineSnap,
  normalizeRecoveryNutrition,
  recoveryTimingScore,
  resolvePostWorkoutNutrition,
  snapDaylineMinute,
  timedMeal,
  timedWorkout,
  zonedClock,
  zonedDateTimeToIso,
  mealFinishTime,
  pickedFinishTime,
} from '../src/lib/mealTiming.ts'
import { EMPTY_DATA, type WorkoutSession } from '../src/lib/types.ts'

function meal(patch: Partial<LoggedMeal> = {}): LoggedMeal {
  return {
    id: 'meal-1',
    user_id: 'user-1',
    local_date: '2026-07-25',
    meal_slot: 'lunch',
    display_name: 'Lunch',
    source_preset_id: null,
    source_planned_meal_id: null,
    logged_at: '2026-07-25T13:00:00.000Z',
    client_idempotency_key: 'meal-1',
    logged_as: 'custom',
    total_kcal: 520,
    total_protein_g: 40,
    total_carbs_g: 62,
    total_fat_g: 17,
    created_at: '2026-07-25T13:00:00.000Z',
    updated_at: '2026-07-25T13:00:00.000Z',
    ...patch,
  }
}

function fibreEntry(mealId: string, fibreG: number): LoggedFoodEntry {
  return {
    id: `entry-${mealId}`,
    meal_id: mealId,
    user_id: 'user-1',
    food_id: null,
    sort_order: 0,
    snapshot_name: 'Food',
    snapshot_brand: null,
    snapshot_preparation_state: 'prepared',
    snapshot_nutrition_basis: 'per_100g',
    snapshot_kcal_100: 100,
    snapshot_protein_100: 10,
    snapshot_carbs_100: 10,
    snapshot_fat_100: 2,
    snapshot_fibre_100: fibreG,
    snapshot_sugar_100: null,
    snapshot_saturated_fat_100: null,
    snapshot_salt_100: null,
    quantity: 100,
    unit: 'g',
    equivalent_amount: 100,
    kcal: 100,
    protein_g: 10,
    carbs_g: 10,
    fat_g: 2,
    fibre_g: fibreG,
    sugar_g: null,
    saturated_fat_g: null,
    salt_g: null,
    created_at: '2026-07-25T13:00:00.000Z',
  }
}

function session(patch: Partial<WorkoutSession> = {}): WorkoutSession {
  return {
    id: 'session-1',
    user_id: 'user-1',
    date: '2026-07-25',
    program_day_id: 'day-1',
    is_lite: false,
    is_deload: false,
    is_event_recovery: false,
    completed: true,
    quality_score: 1,
    started_at: '2026-07-25T15:30:00.000Z',
    completed_at: '2026-07-25T16:30:00.000Z',
    notes: '',
    ...patch,
  }
}

test('completed workout time is editable from both Dayline surfaces', () => {
  const dayline = readFileSync(new URL('../src/components/food/MealDayline.tsx', import.meta.url), 'utf8')
  const simpleHome = readFileSync(new URL('../src/pages/SimpleHome.tsx', import.meta.url), 'utf8')
  const nutrition = readFileSync(new URL('../src/components/food/ActualFoodTracker.tsx', import.meta.url), 'utf8')
  assert.match(dayline, /onWorkoutCompletedAt\?: \(sessionId: string, completedAt: string\)/)
  assert.match(dayline, /daylineDateTimeToIso\(date, visibleTime, timeZone\)/)
  assert.match(simpleHome, /onWorkoutCompletedAt=\{(?:async )?\(sessionId, completedAt\) =>/)
  assert.match(nutrition, /onWorkoutCompletedAt=\{(?:async )?\(sessionId, completedAt\) =>/)
})

test('the dayline spans 03:00 through the next quiet hours and preserves night context', () => {
  assert.equal(daylineRatio(3 * 60), 0)
  assert.equal(daylineRatio(2 * 60), 23 / 24)
  assert.equal(isQuietClock(22 * 60 + 30), true)
  assert.equal(isQuietClock(4 * 60 + 59), true)
  assert.equal(isQuietClock(5 * 60), false)
})

test('IANA timezone conversion round-trips a Zurich summer clock', () => {
  const instant = zonedDateTimeToIso('2026-07-25', '14:30', 'Europe/Zurich')
  assert.equal(instant, '2026-07-25T12:30:00.000Z')
  assert.deepEqual(zonedClock(instant, 'Europe/Zurich'), {
    date: '2026-07-25',
    time: '14:30',
    minute: 14 * 60 + 30,
  })
})

// The moments are those of the iPhone's UsualMealTests.swift.
test('a new meal is finished now near its own time and at its own time otherwise', () => {
  const finished = (blockTime: string, now: string, day = '2026-12-28', zone = 'Asia/Tokyo') =>
    mealFinishTime(day, blockTime, new Date(now), zone)
  assert.equal(finished('09:30', '2026-12-28T03:20:00Z'), '2026-12-28T03:20:00.000Z')
  assert.equal(finished('09:30', '2026-12-28T04:00:00Z'), '2026-12-28T00:30:00.000Z')
  assert.equal(finished('09:30', '2026-12-28T00:30:00Z', '2026-12-26'), '2026-12-26T00:30:00.000Z')
  assert.equal(finished('22:00', '2026-12-28T23:40:00Z', '2026-12-28', 'Europe/Zurich'), '2026-12-28T23:40:00.000Z', 'a late dinner after midnight')
  assert.equal(finished('07:00', '2027-03-28T18:00:00Z', '2027-03-28', 'Europe/Zurich'), '2027-03-28T05:00:00.000Z', 'the clock change')
})

test('a clock time picked after midnight means the right night', () => {
  const picked = (clock: string, blockTime: string, now = '2026-12-28T23:40:00Z') =>
    pickedFinishTime('2026-12-28', clock, blockTime, new Date(now), 'Europe/Zurich')
  assert.equal(picked('23:50', '22:00'), '2026-12-28T22:50:00.000Z', 'never tomorrow evening')
  assert.equal(picked('00:10', '22:00'), '2026-12-28T23:10:00.000Z', '00:10 is this night')
  assert.equal(picked('00:10', '07:00'), '2026-12-27T23:10:00.000Z', '00:10 is before breakfast')
  assert.equal(picked('00:10', '22:00', '2026-12-28T20:00:00Z'), '2026-12-27T23:10:00.000Z', 'a night still to come was not eaten in')
})

test('the selected Dayline owns next-calendar-day events until 02:59', () => {
  assert.equal(daylineDateForInstant('2026-08-02T02:40:00.000Z', 'UTC'), '2026-08-01')
  assert.equal(daylineDateForInstant('2026-08-02T03:00:00.000Z', 'UTC'), '2026-08-02')
  assert.equal(daylineDateTimeToIso('2026-08-01', '02:40', 'UTC'), '2026-08-02T02:40:00.000Z')
  assert.equal(daylineDateTimeToIso('2026-08-01', '23:40', 'UTC'), '2026-08-01T23:40:00.000Z')
})

test('meal comfort bands expand with actual energy, fat and fibre load', () => {
  const light = mealComfortWindow({ total_kcal: 180, total_fat_g: 4 }, 3)
  const standard = mealComfortWindow({ total_kcal: 500, total_fat_g: 14 }, 8)
  const substantial = mealComfortWindow({ total_kcal: 700, total_fat_g: 26 }, 10)
  const large = mealComfortWindow({ total_kcal: 1_000, total_fat_g: 20 }, 8)
  assert.deepEqual(
    [light.readyAfterMinutes, standard.readyAfterMinutes, substantial.readyAfterMinutes, large.readyAfterMinutes],
    [60, 120, 180, 240],
  )
  assert.equal(comfortZone(20, standard), 'settling')
  assert.equal(comfortZone(70, standard), 'transition')
  assert.equal(comfortZone(130, standard), 'ready')
})

test('a later light snack cannot erase an active longer lunch comfort window', () => {
  const lunch = mealComfortWindow({ total_kcal: 700, total_fat_g: 26 }, 10)
  const snack = mealComfortWindow({ total_kcal: 180, total_fat_g: 4 }, 3)

  assert.deepEqual(mergeMealComfortBands([
    { startMinute: 12 * 60, window: lunch },
    { startMinute: 12 * 60 + 5, window: snack },
  ]), [
    { zone: 'settling', startMinute: 12 * 60, endMinute: 13 * 60 + 30 },
    { zone: 'transition', startMinute: 13 * 60 + 30, endMinute: 15 * 60 },
  ])

  const dayline = readFileSync(new URL('../src/components/food/MealDayline.tsx', import.meta.url), 'utf8')
  assert.match(dayline, /const comfortBands = mergeMealComfortBands\(recordedEvents/)
  assert.doesNotMatch(dayline, /\{latest\?\.window && \(\(\) =>/)
})

test('meal timestamps are recorded only when they belong to the selected nutrition date', () => {
  const recorded = timedMeal(meal(), [], 'UTC', '13:00')
  const estimated = timedMeal(meal({ logged_at: '2026-07-24T13:00:00.000Z' }), [], 'UTC', '12:45')
  assert.equal(recorded.recorded, true)
  assert.equal(recorded.time, '13:00')
  assert.equal(estimated.recorded, false)
  assert.equal(estimated.time, '12:45')
})

test('meal finish is the sole recorded timing signal and anchors the comfort window', () => {
  const event = timedMeal(meal({
    logged_at: '2026-07-25T13:25:00.000Z',
  }), [], 'UTC', '13:00')
  assert.equal(event.time, '13:25')
  assert.equal(event.timingSource, 'recorded_finish')
  assert.equal(event.comfortMinute, 13 * 60 + 25)
  assert.equal(event.finishedAt, '2026-07-25T13:25:00.000Z')
})

test('meal finish movement snaps across the full 03:00 to 02:59 dayline', () => {
  assert.equal(normalizeMealTimelineSnap(15), 15)
  assert.equal(normalizeMealTimelineSnap(17), 30)
  assert.equal(snapDaylineMinute(13 * 60 + 8, 15), 13 * 60 + 15)
  assert.equal(snapDaylineMinute(2 * 60 + 58 + 1440, 60), 26 * 60)
})

test('dayline density defaults to spacious medium and grows predictably', () => {
  assert.equal(normalizeMealDaylineDensity(undefined), 'medium')
  assert.equal(normalizeMealDaylineDensity('long'), 'long')
  assert.equal(normalizeMealDaylineDensity('invalid'), 'medium')
  const compact = mealDaylineHeight('compact', true, 5)
  const medium = mealDaylineHeight('medium', true, 5)
  const long = mealDaylineHeight('long', true, 5)
  assert.ok(compact < medium)
  assert.ok(medium < long)
  assert.ok(medium >= 780)
  assert.ok(long >= 1_040)
})

test('Dayline labels separate a meal logged minutes after a completed workout', () => {
  const labels = layoutDaylineLabels([
    { key: 'workout:legs', minute: 20 * 60, height: 34 },
    { key: 'meal:dinner', minute: 20 * 60 + 10, height: 64 },
  ], 860)
  const workout = labels.get('workout:legs')
  const dinner = labels.get('meal:dinner')
  assert.ok(workout != null)
  assert.ok(dinner != null)
  assert.ok(dinner - workout >= 59)
})

test('meal start records reject invalid timestamps and remain bounded sync data', () => {
  assert.deepEqual(normalizeMealStartTimes({
    valid: { started_at: '2026-07-25T12:00:00.000Z', updated_at: '2026-07-25T12:05:00.000Z' },
    invalid: { started_at: 'not-a-date', updated_at: 'not-a-date' },
  }), {
    valid: { started_at: '2026-07-25T12:00:00.000Z', updated_at: '2026-07-25T12:05:00.000Z' },
  })
})

test('Avatar and AI timing analysis joins workout starts to the latest completed meal', () => {
  const lunch = meal()
  const analysis = analyzeMealTiming({
    meals: [lunch],
    entries: [fibreEntry(lunch.id, 8)],
    sessions: [session()],
    timeZone: 'UTC',
  })
  assert.equal(analysis.recordedMeals, 1)
  assert.equal(analysis.workoutsWithContext, 1)
  assert.equal(analysis.readyStarts, 1)
  assert.equal(analysis.workoutRelations[0].waitedMinutes, 150)
  assert.equal(analysis.workoutRelations[0].mealName, 'Lunch')
})

test('completed workouts become exact dayline events in the selected timezone', () => {
  const event = timedWorkout(session(), 'UTC')
  assert.ok(event)
  assert.equal(event.completedTime, '16:30')
  assert.equal(event.completedMinute, 16 * 60 + 30)
  assert.equal(timedWorkout(session({ completed: false }), 'UTC'), null)
})

test('historical Quick Log save times do not become Dayline finishes or recovery windows', () => {
  for (const [assignedDate, savedAt] of [
    ['2026-11-01', '2026-11-02T18:38:00.000Z'],
    ['2026-10-14', '2026-11-02T18:55:00.000Z'],
  ]) {
    const receipt = session({
      date: assignedDate,
      started_at: savedAt,
      completed_at: savedAt,
      notes: manualWorkoutNotes('Quick Log'),
    })
    assert.equal(timedWorkout(receipt, 'Europe/Zurich'), null)
    assert.deepEqual(resolvePostWorkoutNutrition({
      sessions: [receipt], meals: [], timeZone: 'Europe/Zurich',
    }), [])
    const data = {
      ...EMPTY_DATA,
      settings: { ...EMPTY_DATA.settings!, user_id: receipt.user_id },
      workout_sessions: [receipt],
    }
    assert.deepEqual(completedWorkoutHistoryForDate(data, assignedDate).map((item) => item.session.id), [receipt.id])
    assert.deepEqual(completedWorkoutHistoryForDate(data, '2026-11-02'), [])
  }
})

test('a Quick Log with an assigned-day finish retains its overnight Dayline event without inventing a start', () => {
  const receipt = session({
    date: '2026-11-01',
    started_at: null,
    completed_at: '2026-11-02T01:40:00.000Z',
    notes: manualWorkoutNotes('Late workout'),
  })
  const event = timedWorkout(receipt, 'Europe/Zurich')
  assert.ok(event)
  assert.equal(event.completedTime, '02:40')
  assert.equal(event.completedLineMinute, 26 * 60 + 40)
  assert.equal(event.startedTime, null)
  assert.equal(resolvePostWorkoutNutrition({
    sessions: [receipt], meals: [], timeZone: 'Europe/Zurich',
  }).length, 1)
})

test('a 02:40 workout remains visible and editable on the previous training day', () => {
  const event = timedWorkout(session({
    date: '2026-08-01',
    started_at: '2026-08-02T01:40:00.000Z',
    completed_at: '2026-08-02T02:40:00.000Z',
  }), 'UTC')
  assert.ok(event)
  assert.equal(event.completedTime, '02:40')
  assert.equal(event.completedLineMinute, 26 * 60 + 40)
  assert.equal(event.startedTime, '01:40')
})

test('post-workout scoring uses a broad two-hour plateau rather than an artificial minute cliff', () => {
  assert.equal(recoveryTimingScore(5), 100)
  assert.equal(recoveryTimingScore(60), 100)
  assert.equal(recoveryTimingScore(120), 100)
  assert.equal(recoveryTimingScore(180), 85)
  assert.equal(recoveryTimingScore(240), 70)
  assert.equal(recoveryTimingScore(-1), null)
})

test('legacy post-workout start data cannot override the recorded meal finish', () => {
  const recovery = resolvePostWorkoutNutrition({
    sessions: [session()],
    meals: [meal({ id: 'recovery-meal', logged_at: '2026-07-25T18:00:00.000Z' })],
    timeZone: 'UTC',
    recoveryNutrition: {
      'session-1': {
        meal_id: 'recovery-meal',
        started_at: '2026-07-25T17:15:00.000Z',
        updated_at: '2026-07-25T17:15:00.000Z',
      },
    },
  })
  assert.equal(recovery[0].source, 'recorded_finish')
  assert.equal(recovery[0].gapMinutes, 90 - 14, 'to the start of a meal of 520 kcal')
  assert.equal(recovery[0].timingScore, 100)
  assert.equal(recovery[0].mealName, 'Lunch')
})

test('legacy meal-start records are ignored in post-workout timing', () => {
  const recoveryMeal = meal({
    id: 'recovery-meal',
    client_idempotency_key: 'write|apex-meal-block=post_workout',
    logged_at: '2026-07-25T17:45:00.000Z',
  })
  const recovery = resolvePostWorkoutNutrition({
    sessions: [session()],
    meals: [recoveryMeal],
    timeZone: 'UTC',
    mealStartTimes: {
      legacy: {
        started_at: '2026-07-25T17:10:00.000Z',
        updated_at: '2026-07-25T17:10:00.000Z',
      },
    },
  })
  assert.equal(recovery[0].source, 'recorded_finish')
  assert.equal(recovery[0].gapMinutes, 75 - 14, 'to the start of a meal of 520 kcal')
  assert.equal(recovery[0].mealName, 'Lunch')
})

test('legacy recovery-start records are ignored and the next finish is linked', () => {
  const recovery = resolvePostWorkoutNutrition({
    sessions: [session()],
    meals: [meal({
      id: 'meal-added-after-start',
      display_name: 'Recovery shake',
      logged_at: '2026-07-25T17:20:00.000Z',
    })],
    timeZone: 'UTC',
    recoveryNutrition: {
      'session-1': {
        meal_id: null,
        started_at: '2026-07-25T17:15:00.000Z',
        updated_at: '2026-07-25T17:15:00.000Z',
      },
    },
  })
  assert.equal(recovery[0].source, 'recorded_finish')
  assert.equal(recovery[0].gapMinutes, 50 - 14, 'to the start of a meal of 520 kcal')
  assert.equal(recovery[0].mealId, 'meal-added-after-start')
  assert.equal(recovery[0].mealName, 'Recovery shake')
})

test('recovery timing settings discard malformed records and cap persisted history', () => {
  const normalized = normalizeRecoveryNutrition({
    valid: {
      meal_id: '',
      started_at: '2026-07-25T17:15:00.000Z',
      updated_at: 'bad',
    },
    invalid: {
      meal_id: null,
      started_at: 'not-a-date',
      updated_at: 'not-a-date',
    },
  })
  assert.deepEqual(normalized, {
    valid: {
      meal_id: null,
      started_at: '2026-07-25T17:15:00.000Z',
      updated_at: '2026-07-25T17:15:00.000Z',
    },
  })
})

test('snack and after-training meals are separate timing series, and midnight is circular', () => {
  const items = [
    meal({ meal_slot:'snack', local_date:'2026-07-25', logged_at:'2026-07-25T15:00:00Z', client_idempotency_key:'a|apex-meal-block=snack' }),
    meal({ meal_slot:'snack', local_date:'2026-07-26', logged_at:'2026-07-26T21:00:00Z', client_idempotency_key:'b|apex-meal-block=post_workout' }),
  ]
  const analysis = (meals: typeof items) => analyzeMealTiming({ meals, entries:[], sessions:[], timeZone:'UTC' })
  assert.equal(analysis(items).typicalVariationMinutes, null)
  assert.equal(analysis([...items, meal({ meal_slot:'snack', local_date:'2026-07-27', logged_at:'2026-07-27T15:00:00Z', client_idempotency_key:'c|apex-meal-block=snack' })]).typicalVariationMinutes, 0)
  assert.equal(analysis([
    meal({ meal_slot:'snack', local_date:'2026-07-25', logged_at:'2026-07-25T23:55:00Z' }),
    meal({ meal_slot:'snack', local_date:'2026-07-26', logged_at:'2026-07-27T00:05:00Z' }),
  ]).typicalVariationMinutes, 5)
})

test('a tracked workout completed on a different day from its assignment appears only on its recorded day', () => {
  const work = session({ date: '2026-11-01', started_at: '2026-11-02T17:00:00Z', completed_at: '2026-11-02T18:38:00Z' })
  const event = timedWorkout(work, 'Europe/Zurich')
  assert.equal(event?.localDate, '2026-11-02')
  assert.equal(event?.completedTime, '19:38')
})
