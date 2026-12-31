import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import type { LoggedFoodEntry, LoggedMeal } from '../src/lib/food.ts'
import type { WorkoutSession } from '../src/lib/types.ts'
import type { MealBlockKind } from '../src/lib/mealBlocks.ts'
import { eatingMinutes, isDrink, joinEatingTimes, keepingEatingTimes, learnedPace, mealMinutes, nextMinutes, paceOn, readEatingTimes, savingEatingTime,
  type EatingTimes } from '../src/lib/eatingTime.ts'
import { analyzeMealTiming, minutesEating, resolvePostWorkoutNutrition } from '../src/lib/mealTiming.ts'
import { mergeSettingsAddons, settingsAddonChanges } from '../src/lib/sync.ts'

const read = (path: string) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8')
type Fixture = {
  meal: string
  minutes: { kind: MealBlockKind; kcal: number; drink?: boolean; at: Record<string, number> }[]
  pace: { typed: [number, number][]; pace: number }[]
  drinks: { foods: ['per_100g' | 'per_100ml', number | null][]; drink: boolean }[]
  recovery: { why: string; kind: MealBlockKind; kcal: number; finishedAfter: number; typed: EatingTimes; gap: number; score: number }[]
  joined: { one: unknown; other: unknown; both: EatingTimes; pace: number }
}
const cases = JSON.parse(read('tests/fixtures/eating-time.json')) as Fixture

const meal = (patch: Partial<LoggedMeal> = {}) => ({ id: cases.meal, user_id: 'u', local_date: '2026-07-25', meal_slot: 'lunch', display_name: 'Meal',
  client_idempotency_key: 'k', logged_at: '2026-07-25T18:00:00.000Z', total_kcal: 500, ...patch }) as LoggedMeal
const food = (mealId: string, basis: 'per_100g' | 'per_100ml', protein: number) =>
  ({ meal_id: mealId, snapshot_nutrition_basis: basis, snapshot_protein_100: protein }) as LoggedFoodEntry
const session = { id: 's', user_id: 'u', date: '2026-07-25', started_at: '2026-07-25T16:00:00.000Z', completed_at: '2026-07-25T17:00:00.000Z',
  completed: true, notes: '' } as unknown as WorkoutSession

test('a meal takes as long as the rule says, for an average eater and for a slow one', () => {
  for (const { kind, kcal, drink = false, at } of cases.minutes)
    for (const [pace, minutes] of Object.entries(at)) assert.equal(eatingMinutes({ kind, kcal, drink }, Number(pace)), minutes, `${kind} ${kcal} ${pace}`)
  for (const { foods, drink } of cases.drinks) assert.equal(isDrink(foods.map(([basis, protein]) => ({ basis, protein }))), drink, JSON.stringify(foods))
})

test('one to three typed starts teach the pace, and one odd meal cannot take over', () => {
  for (const { typed, pace } of cases.pace)
    assert.ok(Math.abs(learnedPace(typed.map(([base, minutes]) => ({ base, minutes }))) - pace) < 0.0001, JSON.stringify(typed))
})

test('the recovery score counts to about when the meal started', () => {
  for (const { why, kind, kcal, finishedAfter, typed, gap, score } of cases.recovery) {
    const eaten = meal({ meal_slot: kind === 'post_workout' ? 'snack' : kind, total_kcal: kcal,
      logged_at: new Date(Date.parse(session.completed_at!) + finishedAfter * 60_000).toISOString() })
    const [relation] = resolvePostWorkoutNutrition({ sessions: [session], meals: [eaten], timeZone: 'UTC', eatingTimes: typed })
    assert.deepEqual([relation.gapMinutes, relation.timingScore, relation.source], [gap, score, 'recorded_finish'], why)
    const analysis = analyzeMealTiming({ meals: [eaten], entries: [], sessions: [session], timeZone: 'UTC', eatingTimes: typed })
    assert.deepEqual([analysis.averageRecoveryGapMinutes, analysis.recoveryTimingScore], [gap, score], why)
  }
})

test('a score somebody saw can only stay or rise, and the meal it belongs to stays the same', () => {
  for (let finishedAfter = 0; finishedAfter <= 361; finishedAfter += 19) {
    const eaten = meal({ meal_slot: 'dinner', total_kcal: 900, logged_at: new Date(Date.parse(session.completed_at!) + finishedAfter * 60_000).toISOString() })
    const [now] = resolvePostWorkoutNutrition({ sessions: [session], meals: [eaten], timeZone: 'UTC' })
    // The gap to the finish, as builds before this one counted it.
    const before = finishedAfter <= 120 ? 100 : finishedAfter <= 180 ? 100 - (finishedAfter - 120) * 0.25 : finishedAfter <= 240 ? 85 - (finishedAfter - 180) * 0.25 : 70 - (finishedAfter - 240) * 0.2
    if (finishedAfter > 360) assert.equal(now.source, 'missing')
    else assert.ok(now.timingScore! >= Math.round(before) && now.timingScore! <= Math.round(before) + 7, `${finishedAfter}`)
  }
})

test('the wait before training still counts from the finish', () => {
  const lunch = meal({ logged_at: '2026-07-25T14:00:00.000Z' })
  const analysis = analyzeMealTiming({ meals: [lunch], entries: [], sessions: [session], timeZone: 'UTC',
    eatingTimes: { [lunch.id]: { at: '2026-07-25T14:10:00', base: 13.3, minutes: 60 } } })
  assert.equal(analysis.workoutRelations[0].waitedMinutes, 120)
})

test('a shake alone takes five minutes and teaches nothing', () => {
  const shake = meal({ meal_slot: 'breakfast', total_kcal: 400 }), foods = [food(shake.id, 'per_100ml', 3), food(shake.id, 'per_100g', 80)]
  assert.equal(mealMinutes(shake, foods, {}), 5)
  const times = savingEatingTime({}, shake, foods, { at: '2026-07-25T18:05:00', minutes: 20 })
  assert.equal(mealMinutes(shake, foods, times), 20)
  assert.equal(paceOn(times, '2026-07-25'), 1)
})

test('a typed start stays with its meal, also when the website saves the meal under a new id', () => {
  const lunch = meal(), moved = meal({ id: 'moved' }), at = '2026-07-25T18:05:00'
  const none: EatingTimes = {}
  assert.equal(savingEatingTime(none, lunch, [], { at }), none, 'a guess is never stored')
  const typed = savingEatingTime(none, lunch, [], { at, minutes: 26 })
  assert.deepEqual(typed, { [lunch.id]: { at, base: 13.3, minutes: 26 } })

  const later = '2026-07-26T09:00:00'
  const after = savingEatingTime(typed, moved, [], { at: later, previousId: lunch.id })
  assert.deepEqual(after, { [lunch.id]: { at: later, base: 0, minutes: 0 }, moved: { at, base: 13.3, minutes: 26 } })
  assert.equal(paceOn(after, '2026-07-25'), paceOn(typed, '2026-07-25'), 'moving a meal teaches nothing twice')
  assert.equal(paceOn(joinEatingTimes(typed, after), '2026-07-26'), paceOn(typed, '2026-07-26'), 'nor does a device that still holds the old id')

  assert.deepEqual(savingEatingTime(typed, moved, [], { at: later, previousId: lunch.id, minutes: 40 }).moved, { at: later, base: 13.3, minutes: 40 })
  assert.equal(mealMinutes(moved, [], savingEatingTime(typed, moved, [], { at: later, previousId: lunch.id, minutes: null })), 13, 'a start that no longer fits gives way to the guess')
})

test('the sentence after a typed start names the minutes the next such meal is given', () => {
  const lunch = meal(), at = '2026-07-25T18:05:00', eaten = { kind: 'lunch' as const, kcal: 500, drink: false }
  assert.equal(nextMinutes({}, eaten, 27), 20)
  const times = savingEatingTime({}, lunch, [], { at, minutes: 27 })
  assert.equal(mealMinutes(meal({ id: 'next', local_date: '2026-07-26' }), [], times), 20)
})

test('two devices keep what was typed on either, and the later one of the same meal stands', () => {
  const { one, other, both, pace } = cases.joined
  assert.deepEqual(joinEatingTimes(one, other), both)
  assert.deepEqual(joinEatingTimes(other, one), both)
  assert.equal(paceOn(both, '2026-07-25'), pace)
  for (const broken of [null, 'x', [], { a: null }, { a: { at: 'soon', base: 1, minutes: 1 } }, { a: { at: '2026-07-20T12:00:00', base: -1, minutes: 5 } }])
    assert.deepEqual(readEatingTimes(broken), {})

  // The tab typed one start while the iPhone saved another: the tab's save keeps both.
  const cached = { units: 'metric', eating_times: {} }, tab = { ...cached, eating_times: one }
  assert.deepEqual(mergeSettingsAddons({ units: 'imperial', eating_times: other }, tab, settingsAddonChanges(cached, tab)), { units: 'imperial', eating_times: both })

  // An iPhone that loaded its settings earlier wrote its whole row over the server's: the next load puts the starts back.
  const server = { units: 'metric' }
  assert.deepEqual(keepingEatingTimes(server, { eating_times: one }), { units: 'metric', eating_times: joinEatingTimes(one, {}) })
  const complete = { units: 'metric', eating_times: both }
  assert.equal(keepingEatingTimes(complete, { units: 'imperial', eating_times: one }), complete, 'nothing is written when nothing is missing')
  const many = (from: number) => Object.fromEntries(Array.from({ length: 200 }, (_, i) =>
    [`m${from + i}`, { at: `2026-07-20T${String(10 + Math.floor((from + i) / 60)).padStart(2, '0')}:${String((from + i) % 60).padStart(2, '0')}:00`, base: 10, minutes: 20 }]))
  const full = { eating_times: many(100) }
  assert.equal(Object.keys(joinEatingTimes(many(0), many(100))).length, 200)
  assert.equal(keepingEatingTimes(full, { eating_times: many(0) }), full, 'starts older than the newest 200 are not sent again and again')
})

test('a typed start has to lie before the finish, across midnight too', () => {
  assert.equal(minutesEating('12:05', '12:30'), 25)
  assert.equal(minutesEating('23:50', '00:20'), 30)
  for (const [start, finish] of [['12:30', '12:30'], ['12:31', '12:30'], ['08:29', '12:30'], ['', '12:30'], ['12:05', '']]) assert.equal(minutesEating(start, finish), null)
})

test('the website shows the start beside the finish, always with "about" until it is typed, and joins the starts at every load', () => {
  const [composer, line, food, app] = ['components/food/MealComposer.tsx', 'components/food/MealStartLine.tsx', 'store/FoodStore.tsx', 'store/AppStore.tsx'].map((path) => read(`src/${path}`))
  assert.match(composer, /!planning && mealKind !== 'snack' && totals\.kcal > 0 && !eaten\.drink && finishedTime && \(\s*<MealStartLine/)
  assert.match(composer, /eatenMinutes: startedTime === null \? undefined : minutesEating\(startedTime, finishedTime\)/)
  assert.match(line, /minutes = started === null \? null : minutesEating\(started, finished\)\n  const label = t\(minutes \? 'You started at' : 'You started about'\)/)
  assert.equal(food.match(/\n {4}keepEatingTime\(/g)?.length, 2, 'logging a meal and moving its finish')
  assert.equal(app.match(/keepingEatingTimes\(/g)?.length, 2, 'the load and the live update')
})

test('the iPhone shows it the same way, and joins the starts at a load', () => {
  const [composer, app, card] = ['Features/Nutrition/MealComposerView.swift', 'App/AppSession.swift', 'Features/Nutrition/NutritionParityViews.swift'].map((path) => read(`ios/APEXNative/APEX/${path}`))
  assert.match(composer, /if draft\.mealSlot != "snack", eaten\.kcal > 0, !eaten\.drink \{ mealStart \}/)
  assert.match(composer, /language\.text\(minutes == nil \? "You started about" : "You started at"\)/)
  assert.match(app, /if !keptCachedDashboard, let settings = next\.settings \{[^}]*EatingTime\.keepingEatingTimes\(/)
  assert.match(app, /\?\? settingsWithEatingTimes \{\s*await persistUpsert\(/)
  assert.match(card, /eatingTimes: session\.data\.settings\?\.addons\[EatingTime\.key\]/)
})

test('the guide explains it in every language with the numbers of the rule', () => {
  const lunch = { kind: 'lunch' as const, kcal: 500, drink: false }
  for (const language of ['en', 'de', 'de-CH', 'es', 'it', 'ja', 'pt', 'ro', 'th']) {
    const { text, example } = JSON.parse(read(`shared/guide/${language}.json`)).topics.eating_time as { text: string; example: string }
    const [finished, guess, typed] = example.match(/\d\d:\d\d/g)!
    assert.equal(minutesEating(guess, finished), eatingMinutes(lunch, 1), language)
    assert.match(text, new RegExp(`500 \\D*\\b${eatingMinutes(lunch, 1)}\\D`), language)
    assert.match(example, new RegExp(`${nextMinutes({}, lunch, minutesEating(typed, finished)!)} ?\\D+$`), language)
  }
})
