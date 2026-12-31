import assert from 'node:assert/strict'
import test from 'node:test'
import { cookPage, type CookPage } from '../src/lib/cookbook/cook.ts'
import { answer, callNow, isOff, learnedFrom, openCalls, startClock, type CookRun } from '../src/lib/cookbook/cookRun.ts'
import { book, cooking } from '../tools/cookbook/cook-cases.mjs'

const MINUTE = 60_000, NOON = Date.UTC(2026, 0, 3, 12)
const page = (id: string): CookPage => { const dish = book.dishes.find((each) => each.id === id)!; return cookPage(dish, dish, book, cooking) }
const at = (minutes: number) => NOON + minutes * MINUTE
const cardOf = ({ cards }: CookPage, action: string) => cards.findIndex(({ parts }) => parts.some((part) => part.action === action))
const said = (page: CookPage, run: CookRun, minutes: number) => { const call = callNow(page, run, at(minutes)); return call && [call.card, call.what.do] }
const times = (page: CookPage, run: CookRun) => openCalls(page, run).map(({ what, at }) => [what.do, (at - NOON) / MINUTE])

test('chicken on the grill: turn, "still pale", turn late, check', () => {
  const jerk = page('PU072'), grill = cardOf(jerk, 'grill')
  let run = startClock({}, grill, NOON)
  assert.deepEqual(times(jerk, run), [['turn', 12], ['check', 25]])
  assert.equal(said(jerk, run, 11.9), undefined)
  assert.deepEqual(said(jerk, run, 12), [grill, 'turn'])

  run = answer(jerk, run, { card: grill, call: 0 }, false, at(12))
  assert.deepEqual(times(jerk, run), [['turn', 14], ['check', 27]], 'two minutes more for both')
  run = answer(jerk, run, { card: grill, call: 0 }, true, at(17))
  assert.deepEqual(times(jerk, run), [['check', 30]], 'turned three minutes late, so the other side still gets its thirteen')
  run = answer(jerk, run, { card: grill, call: 1 }, true, at(30))
  assert.ok(isOff(jerk, run, grill))
  assert.deepEqual([openCalls(jerk, run), learnedFrom(jerk, run, { 'grill no_pink': 2 })], [[], { 'grill no_pink': 4 }])
})

test('"not yet" counts from the answer, not from the call', () => {
  const jerk = page('PU072'), oven = cardOf(jerk, 'roast'), run = answer(jerk, startClock({}, oven, NOON), { card: oven, call: 0 }, false, at(36))
  assert.deepEqual(times(jerk, run), [['out', 38]])
})

test('what can burn calls before what only waits, and starting the next card answers for it', () => {
  const jerk = page('PU072'), [marinade, oven, grill] = ['marinate', 'roast', 'grill'].map((action) => cardOf(jerk, action))
  let run = startClock(startClock({}, marinade, NOON), oven, at(-10))
  assert.deepEqual(said(jerk, run, 20), [oven, 'out'], 'the potatoes, although the marinade is due as well')
  run = answer(jerk, run, { card: oven, call: 0 }, true, at(20))
  assert.deepEqual(said(jerk, run, 20), [marinade, 'next'])
  run = startClock(run, grill, at(20))
  assert.ok(isOff(jerk, run, marinade))
  assert.equal(said(jerk, run, 21), undefined)
})

test('a second tap, an answer from two places and a clock that ran out while the phone was off', () => {
  const jerk = page('PU072'), grill = cardOf(jerk, 'grill'), run = startClock({}, grill, NOON)
  assert.equal(startClock(run, grill, at(5)), run)
  const turned = answer(jerk, run, { card: grill, call: 0 }, true, at(12))
  assert.equal(answer(jerk, turned, { card: grill, call: 0 }, true, at(12)), turned)
  assert.deepEqual(said(jerk, JSON.parse(JSON.stringify(run)), 300), [grill, 'turn'], 'the first thing first, however late')
})

test('every page can be cooked to the end: each call is answered once, and then nothing is on', () => {
  for (const each of book.dishes) {
    const own = cookPage(each, each, book, cooking)
    let run: CookRun = {}, now = NOON
    own.cards.forEach(({ start }, card) => {
      for (let call = callNow(own, run, now); call; call = callNow(own, run, now)) run = answer(own, run, call, true, now)
      if (start?.calls.length) run = startClock(run, card, now)
      now += MINUTE
    })
    for (let left = openCalls(own, run); left.length; left = openCalls(own, run)) run = answer(own, run, callNow(own, run, left[0].at)!, true, left[0].at)
    assert.ok(own.cards.every(({ start }, card) => !start?.calls.length || isOff(own, run, card)), each.id)
  }
})
