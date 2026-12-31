/** Writes shared/cookbook/prep-cases.json: what the functions of meal prep and of the simple plate give, and the plan around them. The
 * iPhone must give the same. How food keeps stands in the file itself, so that a new line in keeping.json changes no case. The simple
 * plate comes from simple.json, so run this again whenever that file changes.
 *
 *   node tools/cookbook/prep-cases.mjs */
import { readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { recommend, simpleParts, simplePlate } from '../../src/lib/cookbook/day.ts'
import { findDish } from '../../src/lib/cookbook/dish.ts'
import { answered, listStart, minutesOf, tended, withPot } from '../../src/lib/cookbook/flow.ts'
import { habit } from '../../src/lib/cookbook/learn.ts'
import { brokenWeek } from '../../src/lib/cookbook/limits.ts'
import { sameJSON } from '../../src/lib/cookbook/mergePlan.ts'
import { addDays } from '../../src/lib/cookbook/numbers.ts'
import * as prep from '../../src/lib/cookbook/prep.ts'
import { simpleDish, simpleId, simpleName } from '../../src/lib/cookbook/simple.ts'
import { bookOf, CALLS as PLAN_CALLS, short } from './cases.mjs'
import { mealsOf, newPlan } from './people.mjs'

const file = new URL('../../shared/cookbook/prep-cases.json', import.meta.url)
const cooking = JSON.parse(readFileSync(new URL('../../shared/cookbook/cooking.json', import.meta.url)))

const simple = JSON.parse(readFileSync(new URL('../../shared/cookbook/simple.json', import.meta.url)))

const refs = (all) => all.map(({ batch, box }) => `${batch.id} ${box.id}`)
/** Boxes are named by batch and id. */
const boxesOf = (plan, names) => plan.batches.flatMap((batch) => batch.boxes.map((box) => ({ batch, box }))).filter(({ batch, box }) => names.includes(`${batch.id} ${box.id}`))
/** Where each box is: enough to see every change. */
const places = ({ batches = [] }) => batches.map(({ id, day, boxes }) => ({ id, day, boxes }))
const madeOf = ({ dish, foods, portions, totals, hit }) => ({ work: dish.work, wait: dish.wait, foods, portions, totals, hit })

/** One line that says everything about a simple plate. */
function said(id, book) {
  const dish = simpleDish(id, book)
  if (!dish) return null
  const { days, freezes, fresh } = prep.keeps(dish, book), foods = dish.foods.map(([food, grams]) => `${food} ${Math.round(grams * 10)}`), steps = dish.steps.map(([action, list, minutes, degrees]) => `${action} ${list} ${minutes ?? ''} ${degrees ?? ''}`)
  return [id, dish.kitchen, dish.stop, dish.score, dish.work, dish.wait, dish.serves, dish.meal, foods, dish.contains, dish.needs, dish.diet ?? '', dish.photo ?? '', !!dish.alcohol, !!dish.airFryer, steps, prep.suitsBoxes(dish, book), days, freezes, fresh].join('|')
}
const everyId = (stop) => simple.order.filter((each) => simple.proteins[each]).flatMap((protein) => simple.order.filter((each) => simple.sides[each]).flatMap((side) =>
  simple.order.filter((each) => simple.greens[each]).flatMap((green) => Object.keys(simple.kitchens).sort().map((kitchen) => simpleId({ protein, side, green, kitchen, stop })))))
/** One number for many lines (FNV-1a), so that no line can differ. */
const sumOf = (lines) => new TextEncoder().encode(lines.join('\n')).reduce((sum, byte) => Math.imul(sum ^ byte, 16777619) >>> 0, 2166136261)

export const CALLS = {
  simpleDish: ({ ids }, { book }) => ids.map((id) => said(id, book)),
  everySimpleDish: ({ stops }, { book }) => stops.map((stop) => sumOf(everyId(stop).map((id) => said(id, book)))),
  simpleName: ({ ids }) => Object.fromEntries(Object.entries(simple.words).map(([language, words]) => [language,
    { names: ids.map((id) => simpleName(id, { simple: words }) ?? null), every: sumOf([0, 1, 2, 3].flatMap(everyId).map((id) => simpleName(id, { simple: words }))) }])),
  simpleParts: ({ plan, asks, facts }, { book }) => asks.map((ask) => simpleParts(plan, ask, facts, book)),
  simplePlate: ({ plan, day, meal, choices, facts }, { book }) => choices.map((choice) => simplePlate(plan, day, meal, choice, facts, book)),
  keeps: ({ dishes }, { book, find }) => dishes.map((each) => prep.keeps(typeof each === 'string' ? find(each) : each, book)),
  mostBoxes: ({ keeps, meals }) => keeps.map((each) => meals.map((meal) => prep.mostBoxes(each, meal))),
  stopsAt: ({ dishes, meal, plan, facts }, { book, find }) => dishes.map((id) => { const { count, why } = prep.stopsAt(find(id), meal, plan, facts, book); return { count, why: why ?? null } }),
  split: ({ days, cooked, keeps }) => keeps.map((each) => prep.split(days, cooked, each)),
  pot: ({ dish, meal, count, plan, facts }, { book, find }) => madeOf(prep.pot(find(dish), meal, count, { plan, facts, book }, cooking)),
  /** The minutes of the whole cookbook for so many plates, so that no dish can differ. */
  potMinutes: ({ plates }, { book }) => plates.map((count) => book.dishes.map((dish) => prep.potMinutes(dish, dish.foods.map(([food, grams]) => [food, grams * count]), book, cooking))
    .reduce((sum, { work, wait }) => ({ work: sum.work + work, wait: sum.wait + wait }), { work: 0, wait: 0 })),
  batchOf: ({ id, dish, meal, day, count, plan, facts }, { book, find }) => prep.batchOf(id, prep.pot(find(dish), meal, count, { plan, facts, book }, cooking), meal, day, count),
  onStove: ({ plan, id }, { book }) => { const { dish, foods, fresh } = prep.onStove(plan.batches.find((batch) => batch.id === id), plan, book, cooking); return { work: dish.work, wait: dish.wait, foods, fresh } },
  goodUntil: ({ batch }, { book }) => batch.boxes.map((box) => prep.goodUntil(box, batch, book)),
  cookDay: ({ plan, days, meals, facts }, { book }) => days.map((day) => meals.map((meal) => prep.cookDay(plan, meal, day, facts, book))),
  fill: ({ batch, weighed }, { book }) => weighed.map((grams) => prep.fill(batch, book, grams ?? undefined)),
  cooling: ({ batches }, { book }) => batches.map((batch) => prep.cooling(batch, book)),
  state: ({ batch, days }, { book }) => batch.boxes.map((box) => days.map((day) => prep.state(box, batch, day, book))),
  notFor: ({ batches, people }, { book }) => people.map((answers) => batches.map((batch) => prep.notFor(batch, { answers, recipes: [] }, book))),
  next: ({ plan, days, meals }, { book }) => days.map((day) => meals.map((meal) => refs([prep.next(plan, day, book, meal ?? undefined)].filter(Boolean))[0] ?? null)),
  eatenAs: ({ plan, today, meals, times, facts }, { book }) => times.map((now) => meals.map((meal) => prep.eatenAs(prep.next(plan, today, book, meal), plan, today, { ...facts, now }, book))),
  eatenOn: ({ batches, today, times, facts }) => times.map((now) => batches.map((batch) => prep.eatenOn(batch, today, { ...facts, now: now ?? undefined }))),
  prepDays: ({ plan, from, facts }, { book }) => prep.prepDays(plan, from, facts, book).map(({ day, meal, ...at }) => `${day} ${meal} ${refs([at])[0]}`),
  withBoxes: ({ plan, from, facts }, { book }) => prep.withBoxes(plan, from, facts, book).days,
  cooked: ({ plan, id, today, facts }, { book }) => places(prep.cooked(plan, id, today, facts, book)),
  evening: ({ plan, today, facts }, { book }) => { const { thaw, freeze, again } = prep.evening(plan, today, facts, book); return { thaw: refs(thaw), freeze: refs(freeze), again: again.map(({ meal }) => meal) } },
  /** What the hand does to boxes, step by step. */
  boxes: ({ plan, steps }) => {
    let now = plan
    return steps.map(({ do: what, boxes, day, meal, to }) => {
      const [batch, id] = boxes[0].split(' '), ref = { batch, id }
      now = what === 'ate' ? prep.ate(now, ref, { day, meal }) : what === 'putBack' ? prep.putBack(now, ref)
        : what === 'moved' ? prep.moved(now, boxesOf(now, boxes), to, day) : prep.putAway(now, boxesOf(now, boxes), day)
      return places(now)
    })
  },
  runsLow: ({ plan, days, facts }, { book }) => days.map((day) => prep.runsLow(plan, day, facts, book).map(({ batch, ...low }) => ({ ...low, batch: batch.id }))),
  tidied: ({ plan, days }) => days.map((day) => prep.tidied(plan, day).batches.map(({ id }) => id)),
  withPot: ({ plan, batch, today, facts }, { book }) => { const { days, batches } = withPot(plan, batch, today, facts, book); return { days, batches: places({ batches }) } },
  /** The person leaves out something more, on this device or on another one: the pots and boxes that stay, and what stands in the days. */
  leavesOut: ({ plan, leaveOut, today, facts }, { book }) => {
    const answers = { ...plan.answers, leaveOut }, dishes = (days) => Object.fromEntries(Object.entries(days).map(([day, meals]) => [day, Object.fromEntries(Object.entries(meals).map(([meal, { dish }]) => [meal, dish]))]))
    return [answered(plan, { leaveOut }, today, facts, book), tended({ ...plan, answers }, today, facts, book).plan]
      .map((next) => ({ pots: next.batches.map(({ id }) => id), dishes: dishes(next.days), isSettled: sameJSON(tended(next, today, facts, book).plan, next) }))
  },
  /** What is still crossed off once a pot has joined the plan, and the first day of the list. */
  listAfterPot: ({ plan, batch, today, facts }, { book }) => { const next = withPot(plan, batch, today, facts, book); return { bought: next.bought, from: listStart(next, today) } },
  minutesOf: ({ plan, from, days, facts }, { book }) => { const shown = prep.withBoxes(plan, from, facts, book); return days.map((day) => Object.fromEntries(Object.entries(shown.days[day]).map(([meal, planned]) => [meal, minutesOf(planned, shown, book, cooking)]))) },
  boxedWeek: ({ plan, from, last, facts }, { book }) => brokenWeek(prep.withBoxes(plan, from, facts, book), last, facts, book),
  forBoxes: ({ meal, counts, plan, facts }, { book }) => counts.map((count) => { const { dishes, kitchens } = prep.forBoxes(meal, count, plan, facts, book); return [...dishes.map(({ id }) => id), ...kitchens.flatMap(({ sides }) => sides)] }),
  recommendBoxes: ({ plan, day, meal, seen, count, facts }, { book }) => recommend(plan, day, meal, undefined, seen, facts, prep.forBoxes(meal, count, plan, facts, book), count),
  boxHabit: ({ plan, history, meal }) => [habit(history, meal), habit(prep.besideBoxes(plan, history), meal)],
  ...Object.fromEntries(['aheadOf', 'openPacks', 'shoppingList', 'startsAgain', 'tended', 'tonight'].map((call) => [call, PLAN_CALLS[call]])),
}

export function run({ call, book = 'boxes', in: given }, books) {
  const mine = { ...bookOf(books[book]), keeping: books[book].keeping, simple }
  return short(CALLS[call](given, { book: mine, find: (id) => findDish(id, [], mine) }))
}

const RICE = { days: 1, freezes: true, why: 'bacillus' }, FRESH = { days: 0, freezes: false, fresh: true, why: 'raw' }
const books = {
  boxes: { keeping: {
    foods: { rice_dry: RICE, rice_cooked: { days: 0, freezes: false, why: 'bacillus' }, millet_dry: RICE, egg_boiled: { days: 2, freezes: false, why: 'rubbery' }, lettuce: FRESH, tomato: FRESH, cucumber: FRESH, spinach_raw: FRESH },
    dishes: { IT20: {}, BA148: { fresh: ['gnocchi'] }, AR164: { freezes: false, why: 'mushy' }, PH07: {}, GB168: {}, US171: {}, US232: { fresh: ['greek0'] }, CN156: { fresh: ['spring_onion', 'sesame_roast', 'peanut_roast'] } },
  } },
}

const MAN = { kcal: 2134, protein: 156, carbs: 245, fat: 59 }, SUNDAY = '2027-01-03', on = (by) => addDays(SUNDAY, by)
const facts = (over = {}) => ({ goal: MAN, lowest: 1500, meals: mealsOf(), ...over })
const who = (over = {}) => ({ diet: 'everything', leaveOut: [], kitchens: ['italian'], ...over })
const guest = { id: 'B6B1C1D0-0000-4000-8000-000000000001', name: 'Mia', sex: 'female', kg: 60, goal: 'maintain', level: 'light' }

/** The questions. What is right about the answers is checked in tests/meal-plan-prep.test.ts; here they only have to stay the same. */
function questions() {
  const all = [], ask = (name, call, given) => all.push({ name, call, in: given }), book = { ...bookOf(), keeping: books.boxes.keeping, simple }, find = (id) => findDish(id, [], book)
  const alone = newPlan(MAN, { kitchens: ['italian', 'british'] }), two = newPlan(MAN, { kitchens: ['italian', 'british'], guests: [guest] })
  const made = (id, dish, meal, day, count, plan = alone) => prep.batchOf(id, prep.pot(find(dish), meal, count, { plan, facts: facts(), book }, cooking), meal, day, count)
  const withBatches = (plan, ...batches) => ({ ...plan, batches })
  const isCooked = (plan, id, today, given = facts()) => prep.cooked(plan, id, today, given, book)
  const unknown = { id: 'X', foods: [['scan:1', 100], ['potato_raw', 200]] }

  ask('how long a dish keeps, and what sets it', 'keeps', { dishes: ['IT20', 'BA148', 'AR164', 'PH07', 'CN156', 'US232', unknown, { id: 'X', foods: [['egg_boiled', 55]] }, { id: 'X', foods: [['rice_cooked', 200], ['egg_boiled', 55]] }] })
  const plain = { days: 2, freezes: true }, rice = { days: 1, freezes: true }, mushy = { days: 2, freezes: false }
  ask('how many meals one pot is good for', 'mostBoxes', { keeps: [plain, rice, mushy, { days: 1, freezes: false }], meals: ['breakfast', 'lunch', 'dinner'] })
  ask('where the slider ends, and why', 'stopsAt', { dishes: ['IT20', 'AR164', 'US171', 'GB168', 'DE17'], meal: 'dinner', plan: alone, facts: facts() })
  ask('fridge or freezer', 'split', { cooked: SUNDAY, days: [on(0), on(1), on(2), on(3), on(6)], keeps: [plain, rice, mushy] })
  ask('one pot for five lunches', 'pot', { dish: 'IT20', meal: 'lunch', count: 5, plan: alone, facts: facts() })
  ask('dinner for two, three days long', 'pot', { dish: 'GB168', meal: 'dinner', count: 3, plan: two, facts: facts() })
  ask('a guest at dinner gets no breakfast', 'pot', { dish: 'US232', meal: 'breakfast', count: 4, plan: two, facts: facts() })
  ask('the minutes of big pots', 'potMinutes', { plates: [1, 4, 7, 14] })
  ask('a pot that waits', 'batchOf', { id: 'b1', dish: 'GB168', meal: 'dinner', day: SUNDAY, count: 2, plan: two, facts: facts() })

  const ragu = made('b1', 'IT20', 'lunch', SUNDAY, 5), curry = made('b2', 'GB168', 'dinner', SUNDAY, 3, two), stew = made('b3', 'AR164', 'lunch', on(1), 2), oats = made('b4', 'US232', 'breakfast', SUNDAY, 4)
  ask('the pot on the stove, without what is added later', 'onStove', { plan: withBatches(two, curry), id: 'b2' })
  ask('and lettuce is not cooked', 'onStove', { plan: withBatches(alone, ragu), id: 'b1' })
  ask('what goes into each box', 'fill', { batch: curry, weighed: [null, 3210] })
  ask('lettuce is not in the box', 'fill', { batch: ragu, weighed: [2500] })
  ask('how fast it has to be cold', 'cooling', { batches: [ragu, curry, { ...stew, dish: 'unknown', portions: { me: [['scan:1', 100]] } }] })
  const waiting = withBatches(alone, ragu), stands = isCooked(waiting, 'b1', SUNDAY), both = isCooked(isCooked(withBatches(two, ragu, curry), 'b1', SUNDAY), 'b2', SUNDAY)
  ask('from the pot into fridge and freezer', 'cooked', { plan: waiting, id: 'b1', today: SUNDAY, facts: facts() })
  ask('cooked a day later than planned', 'cooked', { plan: waiting, id: 'b1', today: on(1), facts: facts() })
  ask('rice for two, eaten from today on', 'cooked', { plan: withBatches(two, curry), id: 'b2', today: SUNDAY, facts: facts() })
  ask('what does not freeze stays in the fridge', 'cooked', { plan: withBatches(alone, stew), id: 'b3', today: on(1), facts: facts() })
  const inFridge = stands.batches[0], thawed = { ...inFridge, boxes: inFridge.boxes.map((box) => ({ ...box, place: 'fridge', thawed: on(3) })) }
  ask('good, the last day, too old', 'state', { batch: inFridge, days: [on(0), on(1), on(2), on(3), on(90), on(91)] })
  ask('a box from the freezer has one more day', 'state', { batch: thawed, days: [on(3), on(4), on(5)] })
  ask('the last day of each box', 'goodUntil', { batch: inFridge })
  ask('and of one that came out of the freezer', 'goodUntil', { batch: thawed })
  ask('rice has one day', 'state', { batch: both.batches[1], days: [on(0), on(1), on(2)] })
  ask('who may not have which boxes by now', 'notFor', { batches: [ragu, curry, stew, { ...ragu, dish: 'gone' }, { ...ragu, portions: { me: [['scan:1', 100]] } }],
    people: [who(), who({ leaveOut: ['milk', 'fish'] }), who({ leaveOut: ['mustard'] }), who({ diet: 'vegetarian' }), who({ diet: 'no_pork', leaveOut: ['nuts'] })] })

  ask('the box to take', 'next', { plan: both, days: [on(0), on(1), on(2), on(3), on(4)], meals: [null, 'lunch', 'dinner', 'breakfast'] })
  const times = ['08:00', '11:59', '12:00', '14:00', '14:01', '17:59', '18:00', '20:00', '20:01']
  ask('a box at the time of another meal is that meal', 'eatenAs', { plan: both, today: on(0), meals: ['lunch', 'dinner'], times, facts: facts() })
  ask('unless that one was eaten', 'eatenAs', { plan: both, today: on(0), meals: ['lunch', 'dinner'], times, facts: facts({ eaten: [{ day: on(0), meal: 'lunch', kcal: 600, protein: 40, carbs: 60, fat: 20, foods: [] }] }) })
  const days = (name, plan, from, given = facts()) => { ask(name, 'prepDays', { plan, from, facts: given }); ask(`${name}, as meals`, 'withBoxes', { plan, from, facts: given }) }
  days('five lunches and three dinners', both, SUNDAY)
  days('a pot that is only cooked on Monday', withBatches(alone, { ...ragu, day: on(1) }), SUNDAY)
  days('a pot nobody cooked holds no meals', waiting, on(2))
  const chosen = { dish: 'ME06', foods: [['couscous_dry', 75], ['sardine_oil', 110]], way: 'tailored', mine: true }
  days('what the person chose goes first', { ...stands, days: { [on(1)]: { lunch: chosen }, [on(2)]: { lunch: { ...chosen, mine: undefined } } } }, on(1))
  const lunchAt = (day) => ({ day, meal: 'lunch', kcal: 700, protein: 40, carbs: 80, fat: 20, foods: [['bread', 100]] })
  days('lunch was something else, so the last box is for dinner', stands, on(2), facts({ now: '15:00', eaten: [lunchAt(on(2))] }))
  days('and a box with a day left waits', stands, on(1), facts({ now: '15:00', eaten: [lunchAt(on(1))] }))
  days('no fish and no milk from now on', { ...both, answers: { ...both.answers, leaveOut: ['milk'] } }, on(1))
  const first = prep.ate(stands, { batch: 'b1', id: 'me-1' }, { day: on(1), meal: 'lunch' })
  days('what was eaten stays in its meal', first, on(2))
  days('eaten for dinner', prep.ate(stands, { batch: 'b1', id: 'me-1' }, { day: on(1), meal: 'dinner' }), on(2))

  ask('one out of the freezer for tomorrow', 'evening', { plan: first, today: on(2), facts: facts() })
  ask('a box too many goes into the freezer', 'evening', { plan: { ...stands, days: { [on(1)]: { lunch: chosen }, [on(2)]: { lunch: chosen } } }, today: on(1), facts: facts({ now: '21:00' }) })
  ask('rice does not go into the freezer later', 'evening', { plan: { ...both, days: { [on(0)]: { dinner: chosen }, [on(1)]: { dinner: chosen } } }, today: on(0), facts: facts({ now: '21:00' }) })
  ask('the box of the guest comes along', 'evening', { plan: both, today: on(1), facts: facts({ now: '21:00' }) })
  ask('eaten, twice, taken back, moved and thrown away', 'boxes', { plan: both, steps: [
    { do: 'ate', boxes: ['b2 me-1'], day: on(0), meal: 'dinner' }, { do: 'ate', boxes: ['b2 me-1'], day: on(1), meal: 'dinner' }, { do: 'putBack', boxes: ['b2 me-1'] }, { do: 'ate', boxes: ['b1 me-2'], day: on(1), meal: 'dinner' },
    { do: 'moved', boxes: ['b1 me-3', 'b1 me-4'], to: 'fridge', day: on(2) }, { do: 'moved', boxes: ['b1 me-1'], to: 'freezer', day: on(1) }, { do: 'putAway', boxes: ['b1 me-2', 'b1 me-5'], day: on(3) }, { do: 'ate', boxes: ['b9 me-1'], day: on(3), meal: 'lunch' },
  ] })
  ask('a dinner box for lunch leaves the one of the guest', 'boxes', { plan: both, steps: [{ do: 'ate', boxes: ['b2 me-1'], day: on(1), meal: 'lunch' }, { do: 'ate', boxes: ['b2 me-2'], day: on(1), meal: 'dinner' }, { do: 'putBack', boxes: ['b2 me-1'] }] })
  ask('marked long before the mealtime, a box was for yesterday', 'eatenOn', { batches: both.batches, today: on(1), times: ['09:00', '11:59', '12:00', '16:00', '17:59', '18:00', '22:00', null], facts: facts() })
  ask('but not one that was cooked today, or whose meal is switched off', 'eatenOn', { batches: [curry, { ...ragu, day: on(-1) }], today: SUNDAY, times: ['09:00'], facts: facts({ meals: mealsOf('dinner') }) })
  const eatenUntil = (plan, id, count) => Array.from({ length: count }, (_, at) => at + 1).reduce((now, at) => prep.ate(now, { batch: id, id: `me-${at}` }, { day: on(at), meal: 'lunch' }), plan)
  ask('when to cook again', 'runsLow', { plan: stands, days: [on(0), on(3)], facts: facts() })
  ask('two left, one left, none left, long over', 'runsLow', { plan: eatenUntil(stands, 'b1', 3), days: [on(3), on(4), on(5), on(9)], facts: facts() })
  ask('the evening before cooking again', 'evening', { plan: eatenUntil(stands, 'b1', 4), today: on(4), facts: facts({ now: '21:00' }) })
  ask('which day a new pot is for', 'cookDay', { plan: eatenUntil(stands, 'b1', 3), days: [on(0), on(3), on(4)], meals: ['lunch', 'dinner'], facts: facts() })
  ask('all eaten', 'runsLow', { plan: eatenUntil(stands, 'b1', 5), days: [on(5), on(6), on(12), on(13)], facts: facts() })
  const dinners = isCooked(withBatches(two, curry), 'b2', SUNDAY), eatenDinners = [0, 1, 2].reduce((now, at) => prep.ate(now, { batch: 'b2', id: `me-${at + 1}` }, { day: on(at), meal: 'dinner' }), dinners)
  ask('the last dinner is eaten, so cook tomorrow', 'runsLow', { plan: eatenDinners, days: [on(2), on(3)], facts: facts() })
  ask('and that is said on this evening', 'evening', { plan: eatenDinners, today: on(2), facts: facts({ now: '21:00' }) })
  ask('but not on the next one', 'evening', { plan: eatenDinners, today: on(3), facts: facts({ now: '21:00' }) })
  ask('a dinner that was only marked leaves the next box for tomorrow', 'prepDays', { plan: prep.ate(dinners, { batch: 'b2', id: 'me-1' }, { day: on(0), meal: 'dinner' }), from: on(0), facts: facts({ now: '19:30' }) })
  const before = { ...eatenUntil(stands, 'b1', 5).batches[0], id: 'b0', day: on(-7) }
  ask('whoever cooks on Sundays cooks on Sunday', 'runsLow', { plan: { ...eatenUntil(stands, 'b1', 3), batches: [before, ...eatenUntil(stands, 'b1', 3).batches] }, days: [on(3), on(4)], facts: facts() })
  ask('nobody is told to cook while a pot waits', 'runsLow', { plan: withBatches(alone, before, ragu), days: [on(0)], facts: facts() })
  ask('a pot nobody cooked goes after a week', 'tidied', { plan: withBatches(alone, ragu, inFridge), days: [on(7), on(8)] })

  const mornings = (name, plan, today, given = facts()) => ask(name, 'tended', { plan, today, facts: given })
  mornings('a week around the boxes', both, SUNDAY)
  const week = withPot(alone, ragu, SUNDAY, facts(), book)
  mornings('nothing but boxes is no break', isCooked(withBatches(alone, ragu), 'b1', SUNDAY), on(1), facts({ meals: mealsOf('lunch') }))
  ask('a pot in an empty week', 'withPot', { plan: alone, batch: ragu, today: SUNDAY, facts: facts() })
  ask('and breakfasts in the one that stands', 'withPot', { plan: week, batch: oats, today: SUNDAY, facts: facts() })
  const [ready] = isCooked(withBatches(alone, { ...ragu, id: 'b7', meal: 'dinner' }), 'b7', SUNDAY).batches, strange = { ...ragu, id: 'b8', meal: 'breakfast', portions: { me: [['scan:1', 100]] } }
  ask('a pot with something they leave out by now goes, and boxes that are cooked stay', 'leavesOut', { plan: withBatches(alone, ready, { ...ragu, day: on(1) }, { ...stew, day: on(2) }, strange), leaveOut: ['egg'], today: SUNDAY, facts: facts() })
  const newer = { ...ragu, id: 'b9', dish: 'XX999', portions: { me: [['rice_dry', 70]] } }
  for (const leaveOut of [['egg'], ['milk']]) ask('a pot only a newer app knows stays unless one of its foods is left out', 'leavesOut', { plan: withBatches(alone, newer, { ...newer, id: 'b8', portions: { me: [['mozzarella', 60]] } }), leaveOut, today: SUNDAY, facts: facts() })
  const later = { [on(6)]: { lunch: { ...chosen, mine: undefined } } }, lunches = facts({ meals: mealsOf('lunch') })
  ask('and the days it stood for are filled, also when its day is over', 'leavesOut', { plan: { ...waiting, days: later }, leaveOut: ['milk'], today: on(1), facts: lunches })
  mornings('a pot nobody cooked on its day leaves no empty week', { ...waiting, days: later }, on(1), lunches)
  const crossed = { [on(-1)]: ['bread', 'onion', 'chicken_breast_raw', 'potato_raw'] }
  ask('the foods of a new pot are open again on the list', 'listAfterPot', { plan: { ...alone, bought: crossed }, batch: { ...curry, day: on(3) }, today: on(1), facts: facts() })
  ask('and a pot after the end of the list starts a new one', 'listAfterPot', { plan: { ...alone, bought: crossed }, batch: { ...curry, day: on(6) }, today: on(3), facts: facts() })
  ask('the day of the pot takes the whole pot, the other days a minute or two', 'minutesOf', { plan: withBatches(two, curry), from: SUNDAY, days: [on(0), on(1), on(2)], facts: facts() })
  ask('and once it is cooked, no day does', 'minutesOf', { plan: isCooked(withBatches(two, curry), 'b2', SUNDAY), from: SUNDAY, days: [on(0), on(1)], facts: facts() })
  ask('the limits of a week with boxes', 'boxedWeek', { plan: both, from: SUNDAY, last: on(6), facts: facts() })
  const view = prep.withBoxes(stands, on(1), facts({ meals: mealsOf('lunch') }), book)
  ask('a day of boxes is no break', 'startsAgain', { plans: [view, { ...stands, days: { [on(6)]: { lunch: chosen } } }], today: on(1), facts: facts({ meals: mealsOf('lunch') }) })
  ask('what the pots need from the shop', 'shoppingList', { plan: withPot(week, curry, SUNDAY, facts(), book), from: SUNDAY, days: 7 })
  ask('what the pots leave open', 'openPacks', { plan: both, day: on(1) })
  ask('a pot nobody cooked on its day is still to be bought for', 'shoppingList', { plan: withBatches(two, curry), from: on(1), days: 7 })
  ask('and leaves nothing open', 'openPacks', { plan: withBatches(two, curry), day: on(1) })
  ask('beans for the pot go into water tonight', 'aheadOf', { plan: withBatches(alone, { ...stew, day: on(1) }), today: SUNDAY, facts: facts() })
  ask('nor for a pot they may not have by now', 'aheadOf', { plan: { ...withBatches(alone, { ...stew, day: on(1) }), answers: { ...alone.answers, diet: 'vegetarian' } }, today: SUNDAY, facts: facts() })
  ask('and not once it is cooked', 'aheadOf', { plan: isCooked(withBatches(alone, stew), 'b3', on(1)), today: SUNDAY, facts: facts() })
  ask('which dishes so many boxes can be made of', 'forBoxes', { meal: 'lunch', counts: [1, 2, 3, 7], plan: alone, facts: facts() })
  ask('and breakfasts', 'forBoxes', { meal: 'breakfast', counts: [2], plan: alone, facts: facts() })
  ask('Recommend me: five lunches', 'recommendBoxes', { plan: week, day: on(1), meal: 'lunch', seen: [], count: 5, facts: facts() })
  ask('Recommend me: other ones', 'recommendBoxes', { plan: week, day: on(1), meal: 'lunch', seen: ['GB168', 'IT20'], count: 5, facts: facts() })
  const fromBoxes = eatenUntil(stands, 'b1', 5)
  ask('five days from one pot are no habit', 'boxHabit', { plan: fromBoxes, meal: 'lunch', history: [1, 2, 3, 4, 5].map((at) => ({ ...lunchAt(on(at)), foods: ragu.portions.me })) })

  const at = (protein, side, green, kitchen, stop) => ({ protein, side, green, kitchen, stop }), thai = at('chicken', 'rice', 'salad', 'thai', 1)
  ask('a simple plate from its id', 'simpleDish', { ids: [thai, { ...thai, stop: 0 }, { ...thai, stop: 3 }, { ...thai, kitchen: 'pure', stop: 0 }, at('tofu', 'potato', 'roast', 'turkish', 2), at('salmon', 'sweet', 'peas', 'indian', 3),
    at('steak', 'couscous', 'broccoli', 'swiss', 1), at('steak', 'potato', 'roast', 'plain', 0)].map(simpleId) })
  ask('ids that stand for no dish', 'simpleDish', { ids: ['simple:chicken:rice:salad:thai:4', 'simple:chicken:rice:salad:thai:01', 'simple:chicken:rice:salad:thai', 'simple:chicken:rice:salad:thai:1:1', 'simple:rice:chicken:salad:thai:1', 'simple:chicken:rice:salad:atlantis:1', 'TH08'] })
  ask('every simple plate there is', 'everySimpleDish', { stops: [0, 1, 2, 3] })
  ask('its name in every language', 'simpleName', { ids: [thai, at('steak', 'potato', 'roast', 'plain', 0), at('salmon', 'sweet', 'peas', 'west-african', 2), at('tofu', 'couscous', 'broccoli', 'pure', 3)].map(simpleId).concat('TH08') })
  const vegan = newPlan(MAN, { kitchens: ['indian', 'japanese'], diet: 'vegan', leaveOut: ['gluten'] }), pure = newPlan(MAN, { kitchens: ['pure'] })
  const plate = (day, ...foods) => ({ day: on(day), meal: 'dinner', kcal: 600, protein: 40, carbs: 60, fat: 15, foods: foods.map((food) => [food, 150]) })
  const history = [plate(-1, 'salmon_cooked', 'potato_raw'), plate(-2, 'salmon_raw', 'broccoli', 'potato'), plate(-3, 'rot_breast', 'rice_cooked', 'lettuce')]
  ask('what can be chosen, the usual first', 'simpleParts', { plan: alone, asks: [{ kitchen: 'thai', stop: 1 }, { kitchen: 'pure', stop: 0 }], facts: facts({ eaten: history }) })
  ask('what a vegan without gluten can choose', 'simpleParts', { plan: vegan, asks: [{ kitchen: 'indian', stop: 0 }, { kitchen: 'plain', stop: 2 }], facts: facts() })
  ask('the plate for this dinner', 'simplePlate', { plan: alone, day: SUNDAY, meal: 'dinner', choices: [thai, { ...thai, kitchen: 'german', stop: 2 }, at('salmon', 'potato', 'broccoli', 'nordic', 0)], facts: facts({ eaten: history }) })
  ask('a seasoning they leave out', 'simplePlate', { plan: vegan, day: SUNDAY, meal: 'lunch', choices: [at('tofu', 'rice', 'peas', 'indian', 1), at('tofu', 'rice', 'peas', 'japanese', 1), at('tofu', 'couscous', 'peas', 'indian', 1), thai], facts: facts({ hidden: ['chile'] }) })
  ask('Pure', 'simplePlate', { plan: pure, day: SUNDAY, meal: 'dinner', choices: [at('salmon', 'rice', 'salad', 'pure', 0), { ...thai, kitchen: 'pure', stop: 3 }], facts: facts() })
  ask('no hob and no oven', 'simplePlate', { plan: { ...alone, answers: { ...alone.answers, appliances: ['microwave', 'air_fryer'] } }, day: SUNDAY, meal: 'dinner', choices: [thai, at('steak', 'sweet', 'roast', 'plain', 2)], facts: facts() })
  const dinner = (choice, over = {}) => { const plan = { ...alone, answers: { ...alone.answers, ...over } }; return { ...plan, days: { [SUNDAY]: { dinner: simplePlate(plan, SUNDAY, 'dinner', choice, facts(), book).planned } } } }
  ask('tonight almost no work, the same plate', 'tonight', { plan: dinner({ ...thai, stop: 2 }), day: SUNDAY, meal: 'dinner', stop: 0, facts: facts() })
  ask('and more work', 'tonight', { plan: dinner(thai), day: SUNDAY, meal: 'dinner', stop: 3, facts: facts() })
  mornings('a week around a simple plate', dinner(thai), SUNDAY)
  const bowls = made('b5', simpleId({ ...thai, stop: 2 }), 'lunch', SUNDAY, 4), jackets = made('b6', simpleId(at('salmon', 'potato', 'peas', 'nordic', 1)), 'dinner', SUNDAY, 2)
  ask('a big pot of a simple plate', 'pot', { dish: bowls.dish, meal: 'lunch', count: 4, plan: alone, facts: facts() })
  ask('the salad and the sauce are not in the box', 'fill', { batch: bowls, weighed: [1800] })
  ask('rice and potatoes in their boxes', 'cooked', { plan: withBatches(alone, bowls, jackets), id: 'b5', today: SUNDAY, facts: facts() })
  ask('potatoes stay out of the freezer', 'cooked', { plan: withBatches(alone, jackets), id: 'b6', today: SUNDAY, facts: facts() })
  ask('who may not have these boxes by now', 'notFor', { batches: [bowls, jackets], people: [who({ leaveOut: ['fish'] }), who({ leaveOut: ['milk'] }), who({ diet: 'vegan' })] })
  return all
}

export function write() {
  const line = JSON.stringify, cases = questions().map((each) => ({ ...each, out: run(each, books) }))
  const about = 'Written by tools/cookbook/prep-cases.mjs, never by hand. The same as cases.json, for meal prep, the simple plate and the plan around them.'
  return `{\n"about": ${line(about)},\n"books": {\n${Object.entries(books).map(([name, book]) => `  ${line(name)}: ${line(book)}`).join(',\n')}\n},\n"cases": [\n${cases.map(({ name, call, in: given, out }) =>
    `{ "name": ${line(name)}, "call": ${line(call)}, "book": "boxes",\n  "in": ${line(given)},\n  "out": ${line(out ?? null)} }`).join(',\n')}\n]\n}\n`
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const text = write()
  writeFileSync(file, text)
  console.log(JSON.parse(text).cases.length, 'cases,', Math.round(text.length / 1024), 'KB')
}
