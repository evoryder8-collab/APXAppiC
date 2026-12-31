import assert from 'node:assert/strict'
import test, { beforeEach } from 'node:test'
import { eatenOn, isForgotten, isSameMeal, readStove, saveStove, saveTold, takeBack, wasTold, type CookingMeal } from '../src/components/plan/cookStove.ts'
import { cookView, goesOn, isWaiting, lastTap, placeOf, timeLeft } from '../src/components/plan/cookView.ts'
import { COOK_WORDS, silenced } from '../src/components/plan/cookWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { learnMore } from '../src/lib/cookbook/cook.ts'
import { answer, callNow, openCalls, startClock, type CookRun } from '../src/lib/cookbook/cookRun.ts'
import { sayCall } from '../src/lib/cookbook/cookSay.ts'
import { ANYTHING, APPLIANCES, type CookbookWords } from '../src/lib/cookbook/types.ts'
import { book, cooking, photos } from '../tools/cookbook/cook-cases.mjs'
import { read } from './fixtures/mealPlan.ts'

const names: CookbookWords = read('names/en'), kit = { book, names }, tables = { cooking, photos }, NOON = Date.UTC(2026, 11, 14, 12), HOUR = 3_600_000
const mealOf = (dish: string, change: Partial<CookingMeal> = {}): CookingMeal => ({
  day: '2026-12-14', meal: 'dinner', name: dish, pot: { dish, foods: book.dishes.find(({ id }) => id === dish)!.foods, way: 'tailored' }, plates: 1,
  appliances: [...APPLIANCES], others: {}, logged: null, learned: {}, run: {}, touched: NOON, ...change,
})

const kept = new Map<string, string>()
beforeEach(() => {
  kept.clear()
  globalThis.localStorage = { getItem: (key: string) => kept.get(key) ?? null, setItem: (key: string, value: string) => { kept.set(key, value) }, removeItem: (key: string) => { kept.delete(key) } } as Storage
})

test('what is on survives a reload, for this account and for half a day', () => {
  const meal = mealOf('PU072', { run: startClock({}, 1, NOON) })
  assert.equal(saveStove('me', { cooking: meal, learned: { 'grill no_pink': 2 } }), true)
  assert.deepEqual(readStove('me', NOON + HOUR), { cooking: meal, learned: { 'grill no_pink': 2 } })
  assert.deepEqual(readStove('someone', NOON + HOUR), { cooking: null, learned: {} })
  assert.deepEqual(readStove(undefined), { cooking: null, learned: {} })
  assert.deepEqual(readStove('me', NOON + 13 * HOUR), { cooking: null, learned: { 'grill no_pink': 2 } }, 'nobody is called for yesterday, and what the stove taught stays')
  assert.ok(isForgotten(meal, NOON + 13 * HOUR) && !isForgotten(meal, NOON + 11 * HOUR), 'also in a tab that stays open')
  saveStove('me', { cooking: null, learned: {} })
  assert.equal(readStove('me', NOON).cooking, null)
  assert.ok(isSameMeal(meal, mealOf('PU072')) && !isSameMeal(meal, mealOf('BR151')) && !isSameMeal(meal, { ...meal, day: '2026-12-15' }))
})

test('a broken note, or a browser that keeps nothing, is an empty stove', () => {
  for (const broken of ['{', '"text"', '[]', '{"pot":{"dish":"PU072"}}']) {
    kept.set('fitrmax.cook-along.cooking.me', broken)
    assert.equal(readStove('me', NOON).cooking, null, broken)
  }
  assert.equal(wasTold('me'), false)
  saveTold('me')
  assert.equal(wasTold('me'), true)
  globalThis.localStorage = { getItem() { throw new Error('blocked') }, setItem() { throw new Error('full') } } as unknown as Storage
  assert.equal(saveStove('me', { cooking: mealOf('PU072'), learned: {} }), false, 'the page has to say so')
  assert.deepEqual(readStove('me', NOON), { cooking: null, learned: {} })
})

test('after every tap the page goes where the hands are needed, as on the iPhone', () => {
  // 0 blend, 1 marinate, 2 oven on, 3 cut, 4 potatoes in the oven, 5 salad, 6 chicken on the grill after the marinade, 7 potatoes onto the plate
  const { page } = cookView(mealOf('PU072'), kit, tables)!, at = (minutes: number) => NOON + minutes * 60_000
  let run: CookRun = {}
  const goes = (next: CookRun, here: number) => { const to = goesOn(page, run, next, here); run = next; return to }
  assert.equal(goes(startClock(run, 1, at(0)), 1), 2, 'the marinade leaves the hands free')
  assert.equal(goes(startClock(run, 4, at(5)), 4), 5)
  assert.ok(isWaiting(page, run, 6) && isWaiting(page, run, 7))
  assert.equal(goes(answer(page, run, { card: 1, call: 0 }, true, at(20)), 5), 6, 'the marinade is ready, so the grill is next')
  assert.equal(goes(startClock(run, 6, at(21)), 6), null, 'serving waits for the potatoes')
  assert.equal(placeOf(page, run), 6)
  assert.equal(goes(answer(page, run, { card: 6, call: 0 }, true, at(33)), 6), null, 'turning opens nothing')
  assert.equal(goes(answer(page, run, { card: 4, call: 0 }, false, at(35)), 6), null, '"Not yet" moves nothing')
  assert.equal(goes(answer(page, run, { card: 4, call: 0 }, true, at(37)), 6), 7)
  assert.notEqual(placeOf(page, run), 8, 'the chicken is still on')
})

test('the page never skips a step that waits for a call', () => {
  for (const [dish, waits] of [['US132', 4], ['US151', 5]] as const) {
    const { page } = cookView(mealOf(dish), kit, tables)!, on = page.cards[waits].waits!
    assert.equal(page.cards[waits + 1].waits, undefined, `${dish}: a later card is free, and its food is not`)
    assert.equal(goesOn(page, {}, startClock({}, on, NOON), on), null, dish)
  }
})

test('whoever does what the page says comes to the plate, in every dish, and sees every step', () => {
  for (const { id } of book.dishes) {
    const view = cookView(mealOf(id), kit, tables)
    if (!view) continue
    const { page } = view, end = page.cards.length, seen = new Set([0])
    let run: CookRun = {}, now = 0, here = 0, turns = 0
    while ((here < end || openCalls(page, run).length) && ++turns < 60) {
      const old = run, call = callNow(page, run, now), { start } = page.cards[here] ?? {}
      let next: number | null = null
      if (call) next = goesOn(page, old, run = answer(page, run, call, true, now), here)
      else if (start?.calls.length && !run[here] && !isWaiting(page, run, here)) next = goesOn(page, old, run = startClock(run, here, now), here)
      else if (here + 1 < end && !isWaiting(page, run, here + 1) || !openCalls(page, run).length) next = here + 1 // scrolled
      else now = Math.max(now, openCalls(page, run)[0].at)
      here = next ?? here
      seen.add(here)
    }
    assert.ok(turns < 60, `${id} hangs at ${here}`)
    assert.equal(seen.size, end + 1, `${id} skips a step`)
  }
})

test('a tap goes back, once, with what it taught', () => {
  const { page } = cookView(mealOf('PU072'), kit, tables)!, grill = page.cards[6].start!
  const first = mealOf('PU072', { run: startClock({}, 6, NOON), before: { run: {}, learned: {} } })
  assert.deepEqual(lastTap(page, {}, first.run), { card: 6, word: 'tap_grill' })
  assert.deepEqual(takeBack({ cooking: first, learned: {} }, NOON + 1), { cooking: null, learned: {} }, 'the first tap had taken the stove')

  const pale = answer(page, first.run, { card: 6, call: 0 }, false, NOON + 13 * 60_000), learned = learnMore({}, grill)
  assert.deepEqual(lastTap(page, first.run, pale), { card: 6, word: 'no_turn' })
  const back = takeBack({ cooking: { ...first, run: pale, before: { run: first.run, learned: {} } }, learned }, NOON + 1)
  assert.deepEqual(back, { cooking: { ...mealOf('PU072'), run: first.run, touched: NOON + 1 }, learned: {} })
  assert.deepEqual(takeBack(back, NOON + 2), back, 'only one goes back')
  assert.deepEqual(lastTap(page, first.run, answer(page, first.run, { card: 6, call: 0 }, true, NOON + 12 * 60_000)), { card: 6, word: 'yes_turn' })
  assert.ok(['tap_grill', 'no_turn', 'yes_turn'].every((word) => names.cook[word]))
})

test('a food from a scan has its name and its grams on the page, and a dish that is gone opens nothing', () => {
  const pot = mealOf('PU072').pot, scanned = 'a0000000-0000-4000-8000-000000000001'
  const view = cookView(mealOf('PU072', {
    pot: { ...pot, foods: pot.foods.map(([food, grams]) => [food === 'greek2' ? scanned : food, grams]), instead: { greek2: scanned } },
    others: { [scanned]: { food: { ...book.foods.greek2, id: scanned }, name: 'Village yoghurt' } },
  }), kit, tables)!
  assert.equal(view.names.foods[scanned], 'Village yoghurt')
  assert.ok(view.page.cards.some(({ parts }) => parts.some(({ foods }) => foods.some(([food, grams]) => food === scanned && grams))))
  assert.equal(names.foods[scanned], undefined, 'the cookbook itself stays as it is')
  assert.equal(cookView(mealOf('PU072', { pot: { ...pot, dish: 'gone' } }), kit, tables), null)
})

test('meat from a scan is cooked, looked at and called like the meat it stands in for', () => {
  const scanned = 'a0000000-0000-4000-8000-000000000001', food = { ...book.foods.ham, id: scanned, state: 'ready' as const, kind: 'other' as const, tags: [...ANYTHING] }
  // Pork that is turned, mince that is known by its name alone, and fish.
  for (const [dish, old, look, said] of [['TX145', 'pork_loin_raw', 'no_pink', 'turn'], ['US138', 'beef_mince_lean_raw', 'no_pink', 'check'], ['ME160', 'cod_raw', 'flakes', 'off']] as const) {
    const plain = mealOf(dish), swap = (key: string) => key === old ? scanned : key, { page: like } = cookView(plain, kit, tables)!
    const pot = { ...plain.pot, foods: plain.pot.foods.map(([key, grams]): [string, number] => [swap(key), grams]), instead: { [old]: scanned } }
    const view = cookView({ ...plain, pot, others: { [scanned]: { food, name: 'Village meat, frozen' } } }, kit, tables)!
    assert.deepEqual(view.page.cards.map(({ start }) => start), like.cards.map(({ start }) => start), dish)
    const card = view.page.cards.findIndex(({ start }) => start?.look === look), [call] = openCalls(view.page, startClock({}, card, 0))
    assert.equal(call.what.do, said, dish)
    assert.equal(sayCall(call, view.page, view.photos, pot, view.book, view.names).food, 'Village meat', dish)
  }
})

test('a clock never shows 0:00 before its time', () => {
  const said = [600_000, 60_001, 60_000, 59_001, 59_000, 1, 0, -5].map((left) => timeLeft(left, PLATE_WORDS.en))
  assert.deepEqual(said, [PLATE_WORDS.en.time(10), PLATE_WORDS.en.time(2), PLATE_WORDS.en.time(1), PLATE_WORDS.en.time(1), '0:59', '0:01', '0:00', '0:00'])
})

test("tomorrow's dinner eaten tonight is in today, and yesterday's stays where it was", () => {
  assert.deepEqual(['2026-12-13', '2026-12-14', '2026-12-15'].map((day) => eatenOn(day, '2026-12-14')), ['2026-12-13', '2026-12-14', '2026-12-14'])
})

test('a browser that makes no sound promises no call', () => {
  for (const language of ['en', 'ro', 'th'] as const) {
    const own: CookbookWords = read(`names/${language}`), { cook } = silenced(own, language)
    for (const word of ['leave', 'again'] as const) assert.equal(cook[word], COOK_WORDS[language].silent[word])
    assert.match(cook.again, /\{n\}/)
    assert.equal(cook.call_turn, own.cook.call_turn)
  }
})
