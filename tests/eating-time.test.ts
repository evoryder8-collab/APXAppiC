import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import type { LoggedFoodEntry, LoggedMeal } from '../src/lib/food.ts'
import type { WorkoutSession } from '../src/lib/types.ts'
import type { MealBlockKind } from '../src/lib/mealBlocks.ts'
import { eatingMinutes, isDrink, joinEatingTimes, keepingEatingTimes, learnedPace, mealMinutes, nextMinutes, paceOn, readEatingTimes, savingEatingTime,
  type EatenFood, type EatingTimes } from '../src/lib/eatingTime.ts'
import { analyzeMealTiming, minutesEating, resolvePostWorkoutNutrition } from '../src/lib/mealTiming.ts'
import { mergeSettingsAddons, settingsAddonChanges } from '../src/lib/sync.ts'

const read = (path: string) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8')
type Fixture = {
  meal: string
  minutes: { kind: MealBlockKind; kcal: number; drink?: boolean; at: Record<string, number> }[]
  pace: { typed: [number, number][]; pace: number }[]
  drinks: { why: string; foods: EatenFood[]; drink: boolean }[]
  recovery: { why: string; kind: MealBlockKind; kcal: number; finishedAfter: number; typed: EatingTimes; gap: number; score: number }[]
  corrected: { typed: EatingTimes; kind: MealBlockKind; kcal: number; minutes: number; next: number }
  joined: { one: unknown; other: unknown; both: EatingTimes; pace: number }
}
const cases = JSON.parse(read('tests/fixtures/eating-time.json')) as Fixture

const meal = (patch: Partial<LoggedMeal> = {}) => ({ id: cases.meal, user_id: 'u', local_date: '2026-07-25', meal_slot: 'lunch', display_name: 'Meal',
  client_idempotency_key: 'k', logged_at: '2026-07-25T18:00:00.000Z', total_kcal: 500, ...patch }) as LoggedMeal
const food = (mealId: string, { name, basis, protein, carbs, sugar, salt }: EatenFood) =>
  ({ meal_id: mealId, snapshot_name: name, snapshot_nutrition_basis: basis, snapshot_protein_100: protein, snapshot_carbs_100: carbs,
    snapshot_sugar_100: sugar, snapshot_salt_100: salt }) as LoggedFoodEntry
const foodsOf = (why: string) => cases.drinks.find((row) => row.why === why)!.foods
const session = { id: 's', user_id: 'u', date: '2026-07-25', started_at: '2026-07-25T16:00:00.000Z', completed_at: '2026-07-25T17:00:00.000Z',
  completed: true, notes: '' } as unknown as WorkoutSession

test('a meal takes as long as the rule says, for an average eater and for a slow one', () => {
  for (const { kind, kcal, drink = false, at } of cases.minutes)
    for (const [pace, minutes] of Object.entries(at)) assert.equal(eatingMinutes({ kind, kcal, drink }, Number(pace)), minutes, `${kind} ${kcal} ${pace}`)
  for (const { why, foods, drink } of cases.drinks) assert.equal(isDrink(foods), drink, why)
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
    eatingTimes: { [lunch.id]: { at: '2026-07-25T14:10:00Z', since: '2026-07-25T14:10', base: 13.3, minutes: 60 } } })
  assert.equal(analysis.workoutRelations[0].waitedMinutes, 120)
})

test('a shake alone takes five minutes and teaches nothing', () => {
  const shake = meal({ meal_slot: 'breakfast', total_kcal: 400 }), foods = foodsOf('a powder stirred into milk').map((each) => food(shake.id, each))
  assert.equal(mealMinutes(shake, foods, {}), 5)
  const times = savingEatingTime({}, shake, foods, { at: '2026-07-25T18:05:00Z', since: '2026-07-25T18:05', minutes: 20 })
  assert.equal(mealMinutes(shake, foods, times), 20)
  assert.equal(paceOn(times, '2026-07-25'), 1)
})

test('soup sold by the millilitre takes as long as other food, and a slow eater longer', () => {
  const soup = meal({ meal_slot: 'dinner', total_kcal: 600 }), foods = foodsOf('soup sold by the millilitre').map((each) => food(soup.id, each))
  assert.equal(mealMinutes(soup, foods, {}), 19)
  assert.equal(mealMinutes(soup, foods, { slow: { at: '2026-07-20T18:00:00Z', since: '2026-07-20T20:00', base: 10, minutes: 20 } }), 28)
})

test('a typed start stays with its meal, also when the website saves the meal under a new id', () => {
  const lunch = meal(), moved = meal({ id: 'moved' }), at = '2026-07-25T16:05:00Z', since = '2026-07-25T18:05'
  const none: EatingTimes = {}
  assert.equal(savingEatingTime(none, lunch, [], { at, since }), none, 'a guess is never stored')
  const typed = savingEatingTime(none, lunch, [], { at, since, minutes: 26 })
  assert.deepEqual(typed, { [lunch.id]: { at, since, base: 13.3, minutes: 26 } })

  const later = { at: '2026-07-26T07:00:00Z', since: '2026-07-26T09:00', previousId: lunch.id }
  const after = savingEatingTime(typed, moved, [], later)
  assert.deepEqual(after, { [lunch.id]: { at, since, base: 0, minutes: 0 }, moved: { at: later.at, since, base: 13.3, minutes: 26 } })
  assert.equal(paceOn(after, '2026-07-25'), paceOn(typed, '2026-07-25'), 'moving a meal teaches nothing twice')
  assert.equal(paceOn(joinEatingTimes(typed, after), '2026-07-26'), paceOn(typed, '2026-07-26'), 'nor does a device that still holds the old id')
  assert.equal(mealMinutes(moved, [], savingEatingTime(typed, moved, [], { ...later, minutes: null })), 13, 'a start that no longer fits gives way to the guess')
})

test('correcting an old meal again leaves the days in between their lesson', () => {
  // Monday's dinner took 50 minutes. On Friday its start is moved by five.
  const monday = meal({ id: 'monday', local_date: '2026-07-20', meal_slot: 'dinner', total_kcal: 900 })
  const typed = savingEatingTime({}, monday, [], { at: '2026-07-20T18:10:00Z', since: '2026-07-20T20:10', minutes: 50 })
  const corrected = savingEatingTime(typed, { ...monday, id: 'again' }, [], { at: '2026-07-24T18:00:00Z', since: '2026-07-24T20:00', previousId: 'monday', minutes: 55 })
  assert.deepEqual(corrected.again, { at: '2026-07-24T18:00:00Z', since: '2026-07-20T20:10', base: 25, minutes: 55 })
  assert.equal(paceOn(typed, '2026-07-22'), 1.5)
  assert.equal(paceOn(corrected, '2026-07-22'), 1.6, 'Wednesday counts with the corrected pace')
  assert.equal(paceOn(corrected, '2026-07-19'), 1, 'and the day before Monday as it always did')

  // A start that was taken back and typed anew is a new lesson.
  const gone = savingEatingTime(typed, monday, [], { at: '2026-07-24T18:00:00Z', since: '2026-07-24T20:00', previousId: 'monday', minutes: null })
  assert.equal(savingEatingTime(gone, { ...monday, id: 'anew' }, [], { at: '2026-07-25T18:00:00Z', since: '2026-07-25T20:00', previousId: 'monday', minutes: 50 }).anew.since, '2026-07-25T20:00')
})

test('a deleted meal teaches nothing any more, on every device', () => {
  const lunch = meal(), typed = savingEatingTime({}, lunch, [], { at: '2026-07-25T16:05:00Z', since: '2026-07-25T18:05', minutes: 240 })
  assert.equal(paceOn(typed, '2026-07-26'), 1.75)
  const deleted = savingEatingTime(typed, lunch, [], { at: '2026-07-25T16:09:00Z', since: '2026-07-25T18:09', previousId: lunch.id, minutes: null })
  assert.equal(paceOn(deleted, '2026-07-26'), 1)
  assert.equal(paceOn(joinEatingTimes(typed, deleted), '2026-07-26'), 1)
  assert.deepEqual(keepingEatingTimes({ eating_times: typed }, { eating_times: deleted }), { eating_times: deleted }, 'the server hears of it')
  const none: EatingTimes = {}
  assert.equal(savingEatingTime(none, lunch, [], { at: '', since: '', previousId: lunch.id, minutes: null }), none, 'a meal without a typed start writes nothing')
})

test('an edit made over an old copy leaves the start typed on another device alone', () => {
  // The website still shows the first start. The iPhone corrected it, so the server refuses the website's edit.
  const lunch = meal(), first = savingEatingTime({}, lunch, [], { at: '2026-07-25T16:05:00Z', since: '2026-07-25T18:05', minutes: 20 })
  const iPhone = { [lunch.id]: { ...first[lunch.id], at: '2026-07-25T17:00:00Z', minutes: 40 } }
  const website = savingEatingTime(first, meal({ id: 'refused' }), [], { at: '2026-07-25T18:00:00Z', since: '2026-07-25T20:00', previousId: lunch.id })
  assert.equal(joinEatingTimes(iPhone, website)[lunch.id].minutes, 40)
  assert.equal(joinEatingTimes(website, iPhone)[lunch.id].minutes, 40)
})

test('the sentence after a typed start names the minutes the next such meal is given', () => {
  const lunch = meal(), eaten = { kind: 'lunch' as const, kcal: 500, drink: false }
  assert.equal(nextMinutes({}, '', eaten, 27), 20)
  const times = savingEatingTime({}, lunch, [], { at: '2026-07-25T16:05:00Z', since: '2026-07-25T18:05', minutes: 27 })
  assert.equal(mealMinutes(meal({ id: 'next', local_date: '2026-07-26' }), [], times), 20)

  const { typed, kind, kcal, minutes, next } = cases.corrected
  assert.equal(nextMinutes(typed, lunch.id, { kind, kcal, drink: false }, minutes), next)
  const again = savingEatingTime(typed, meal({ id: 'again', meal_slot: 'lunch', total_kcal: kcal }), [], { at: '2026-07-25T16:05:00Z', since: '2026-07-25T18:05', previousId: lunch.id, minutes })
  assert.equal(mealMinutes(meal({ id: 'next', local_date: '2026-07-26' }), [], again), next)
})

test('two devices keep what was typed on either, and the later one of the same meal stands', () => {
  const { one, other, both, pace } = cases.joined
  assert.deepEqual(joinEatingTimes(one, other), both)
  assert.deepEqual(joinEatingTimes(other, one), both)
  assert.equal(paceOn(both, '2026-07-25'), pace)
  for (const broken of [null, 'x', [], { a: null }, { a: { at: 'soon', since: '2026-07-20T12:00', base: 1, minutes: 1 } },
    { a: { at: '2026-07-20T12:00:00Z', base: 1, minutes: 1 } }, { a: { at: '2026-07-20T12:00:00Z', since: '2026-07-20T12:00', base: -1, minutes: 5 } }])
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
    [`m${from + i}`, { at: `2026-07-20T${String(10 + Math.floor((from + i) / 60)).padStart(2, '0')}:${String((from + i) % 60).padStart(2, '0')}:00Z`, since: '2026-07-20T10:00', base: 10, minutes: 20 }]))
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
  assert.equal(food.match(/\n {4}keepEatingTime\(/g)?.length, 3, 'logging a meal, moving its finish and deleting it')
  assert.match(food, /keepEatingTime\(removed, \[\], mealId, null\)/)
  assert.match(food, /settingsRef\.current = \{ \.\.\.settings, addons: [^}]*eating_times: next \} \}/, 'clearing a day deletes several meals between two renders')
  assert.match(line, /minutes !== times\[id\]\?\.minutes && t\('Next time/, 'a finish that changes the length says what that teaches')
  assert.equal(app.match(/keepingEatingTimes\(/g)?.length, 2, 'the load and the live update')
})

test('the iPhone shows it the same way, and joins the starts at a load', () => {
  const [composer, app, card] = ['Features/Nutrition/MealComposerView.swift', 'App/AppSession.swift', 'Features/Nutrition/NutritionParityViews.swift'].map((path) => read(`ios/APEXNative/APEX/${path}`))
  assert.match(composer, /if draft\.mealSlot != "snack", eaten\.kcal > 0, !eaten\.drink \{ mealStart \}/)
  assert.match(composer, /language\.text\(minutes == nil \? "You started about" : "You started at"\)/)
  assert.match(app, /if !keptCachedDashboard, let settings = next\.settings \{[^}]*EatingTime\.keepingEatingTimes\(/)
  assert.match(app, /\?\? settingsWithEatingTimes \{\s*await persistUpsert\(/)
  assert.match(app, /guard serverSettings\.allowsSave\(for: operation\.ownerID\) else \{[^}]*data\.settings\?\.addons\[EatingTime\.key\] = [^}]*saveLocalSnapshot/)
  assert.match(composer, /if started != nil, minutes == nil \|\| minutes != times\[id\]\?\.minutes \{/, 'a finish that no longer fits says so at once')
  assert.match(card, /eatingTimes: session\.data\.settings\?\.addons\[EatingTime\.key\]/)
})

test('the guide explains it in every language with the numbers of the rule', () => {
  const lunch = { kind: 'lunch' as const, kcal: 500, drink: false }
  for (const language of ['en', 'de', 'de-CH', 'es', 'it', 'ja', 'pt', 'ro', 'th']) {
    const { text, example } = JSON.parse(read(`shared/guide/${language}.json`)).topics.eating_time as { text: string; example: string }
    const [finished, guess, typed] = example.match(/\d\d:\d\d/g)!
    assert.equal(minutesEating(guess, finished), eatingMinutes(lunch, 1), language)
    assert.match(text, new RegExp(`500 \\D*\\b${eatingMinutes(lunch, 1)}\\D`), language)
    assert.match(example, new RegExp(`${nextMinutes({}, '', lunch, minutesEating(typed, finished)!)} ?\\D+$`), language)
  }
})
