/** Sixteen made-up people cook on Sundays for four weeks and eat from their boxes. Counts whether the limits hold, what is thrown
 * away and how old a box is when it is eaten. Every tenth meal is something else, and now and then somebody has to skip a Sunday.
 * The same people without boxes show what the boxes change.
 *
 *   node tools/cookbook/simulate-prep.mjs [weeks] [keeping.json]
 *   OTHER=0 node tools/cookbook/simulate-prep.mjs                         everybody eats what is planned */
import { fork } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { recommend } from '../../src/lib/cookbook/day.ts'
import { mealGoal } from '../../src/lib/cookbook/goal.ts'
import { brokenWeek } from '../../src/lib/cookbook/limits.ts'
import { addDays, daysBetween, dice } from '../../src/lib/cookbook/numbers.ts'
import { totals } from '../../src/lib/cookbook/plate.ts'
import { ate, batchOf, cooked, cooling, evening, forBoxes, keeps, mostBoxes, moved, pot, runsLow, state, withBoxes } from '../../src/lib/cookbook/prep.ts'
import { MEALS } from '../../src/lib/cookbook/shopping.ts'
import { tended, withPot } from '../../src/lib/cookbook/flow.ts'
import { dayOf, mealsOf, newPlan } from './people.mjs'

const OTHER = +(process.env.OTHER ?? 1)
const [weeks = '4', keeping = new URL('../../shared/cookbook/keeping.json', import.meta.url), part] = process.argv.slice(2)
const read = (name) => JSON.parse(readFileSync(new URL(`../../shared/cookbook/${name}.json`, import.meta.url)))
const book = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions'), keeping: JSON.parse(readFileSync(keeping)) }
const cooking = read('cooking'), TOOLS = ['kettle', 'microwave', 'hob', 'oven', 'blender']

const woman = { sex: 'woman', kg: 64, cm: 167, age: 34, level: 'light', goal: 'stay' }, man = { sex: 'man', kg: 82, cm: 181, age: 31, level: 'moderate', goal: 'build' }
const guest = { id: 'g1', name: 'Guest', sex: 'male', kg: 80, goal: 'maintain', level: 'moderate' }
/** Who they are, what they answered, and what they cook ahead: so many boxes of each meal. */
const PEOPLE = [
  [woman, { kitchens: ['italian', 'thai'] }, { lunch: 5 }], [man, { kitchens: ['american', 'mexican'] }, { lunch: 5, dinner: 3 }],
  [{ ...woman, goal: 'lose' }, { kitchens: ['indian'], diet: 'vegetarian' }, { lunch: 5 }], [{ ...man, goal: 'lose', kg: 96 }, { kitchens: ['german', 'balkan'] }, { lunch: 6 }],
  [woman, { kitchens: ['japanese', 'korean'], diet: 'pescatarian' }, { lunch: 4 }], [man, { kitchens: ['chinese', 'vietnamese'] }, { lunch: 7 }],
  [woman, { kitchens: ['mediterranean', 'lebanese-syrian'], diet: 'vegan' }, { lunch: 5 }], [man, { kitchens: ['pure'] }, { lunch: 5 }],
  [woman, { kitchens: ['french', 'swiss'], leaveOut: ['gluten'] }, { lunch: 5 }], [man, { kitchens: ['romanian', 'turkish'], diet: 'no_pork' }, { lunch: 3, dinner: 3 }],
  [woman, { kitchens: ['british', 'nordic'], leaveOut: ['milk', 'egg'] }, { lunch: 5 }], [man, { kitchens: ['filipino', 'indonesian'], guests: [guest] }, { dinner: 4 }],
  [{ ...woman, goal: 'lose', kg: 52, cm: 158 }, { kitchens: ['persian', 'moroccan'] }, { lunch: 5, breakfast: 4 }], [{ ...man, kg: 104, level: 'very' }, { kitchens: ['tex-mex', 'brazilian'] }, { lunch: 7, breakfast: 5 }],
  [woman, { kitchens: ['ethiopian', 'west-african'] }, { lunch: 2 }], [man, { kitchens: ['peruvian', 'argentinian'], way: 'original' }, { lunch: 5 }, ['lunch', 'dinner']],
]

function live(no, isAhead) {
  const [who, answers, cooks, on = []] = PEOPLE[no], ahead = isAhead ? cooks : {}, roll = dice(17 + no * 101), { goal, lowest } = dayOf(who), meals = mealsOf(...on), first = '2027-01-03' // a Sunday
  const eaten = [], seen = { boxes: 0, eaten: 0, old: 0, riceLate: 0, fridge: [], frozen: 0, thaws: 0, freezes: 0, empty: 0, stray: 0, skipped: 0, dishes: [], pots: [], low: [], held: [], hits: [0, 0, 0] }
  let plan = newPlan(goal, { stop: 1 + no % 3, appliances: TOOLS, ...answers }, 5 + no)
  const factsAt = (now) => ({ goal, lowest, meals, eaten: [...eaten], ...(now && { now }) })
  const gone = new Set()
  for (let i = 0; i < +weeks * 7; i++) {
    const today = addDays(first, i), isSunday = i % 7 === 0
    plan = tended(plan, today, factsAt('07:00'), book).plan
    if (isSunday && roll(8)) for (const [meal, count] of Object.entries(ahead)) {
      const left = (plan.batches ?? []).filter((batch) => batch.meal === meal).flatMap(({ boxes }) => boxes.filter((box) => box.of === 'me' && !box.gone)).length
      const facts = factsAt('07:00')
      let need = count - left, pick = null
      for (; need > 1; need--) { // nothing for so many meals: the slider goes down
        ({ pick } = recommend(withBoxes(plan, today, facts, book), addDays(today, 1), meal, undefined, seen.dishes.slice(-3), facts, forBoxes(meal, need, plan, facts, book), need))
        if (pick) break
        seen.held.push(`${meal}: nothing for ${need}`)
      }
      if (!pick) continue
      const dish = book.dishes.find(({ id }) => id === pick.planned.dish), made = pot(dish, meal, need, { plan, facts, book }, cooking)
      seen.hits[made.hit]++
      seen.dishes.push(dish.id)
      seen.pots.push(made.dish.work - dish.work)
      plan = withPot(plan, batchOf(`${today}-${meal}`, made, meal, today, need), today, facts, book)
      plan = cooked(plan, `${today}-${meal}`, today, facts, book)
      seen.boxes += plan.batches.at(-1).boxes.filter(({ of }) => of === 'me').length
      if (need > mostBoxes(keeps(dish, book), meal)) seen.held.push('too many boxes')
    }
    for (const { meal, time } of meals) {
      const facts = factsAt(time), shown = withBoxes(plan, today, facts, book), planned = shown.days[today]?.[meal]
      if (!planned) { seen.empty++; continue }
      if (roll(10) < OTHER) { // something else, somewhere else
        const other = mealGoal(goal, meal, meals.map((each) => each.meal))
        eaten.push({ day: today, meal, ...other, kcal: other.kcal * (0.8 + roll(6) / 10), foods: [] })
        seen.stray++
        plan = tended(plan, today, factsAt(time), book).plan
        continue
      }
      const { kcal, protein, carbs, fat } = totals(planned.foods, book)
      eaten.push({ day: today, meal, kcal, protein, carbs, fat, foods: planned.foods })
      if (!planned.box) continue
      const batch = plan.batches.find(({ id }) => id === planned.box.batch), box = batch.boxes.find(({ id }) => id === planned.box.id), age = daysBetween(batch.day, today)
      if (state(box, batch, today, book) === 'old') seen.held.push('ate an old one')
      if (box.place === 'fridge' && !box.thawed) { seen.fridge.push(age); if (cooling(batch, book) === 60 && age > 1) seen.riceLate++ } else seen.frozen++
      seen.eaten++
      plan = ate(plan, planned.box, { day: today, meal })
    }
    const late = evening(plan, today, factsAt('21:00'), book)
    seen.thaws += late.thaw.length
    seen.freezes += late.freeze.length
    plan = moved(moved(plan, late.thaw, 'fridge', today), late.freeze, 'freezer', today)
    for (const batch of plan.batches ?? []) for (const box of batch.boxes) if (!box.gone && state(box, batch, today, book) === 'old' && !gone.has(`${batch.id} ${box.id}`)) { gone.add(`${batch.id} ${box.id}`); seen.old++ }
    seen.low.push(...runsLow(plan, today, factsAt('21:00'), book).map(({ meal, left, cook }) => `${meal} ${left} ${daysBetween(today, cook)}`))
  }
  // What stood on the table in the weeks that are over, with and without boxes.
  const past = withBoxes(plan, addDays(first, +weeks * 7), factsAt(), book), broken = []
  for (let week = 1; week <= +weeks; week++) broken.push(brokenWeek(past, addDays(first, week * 7 - 1), factsAt(), book).map(({ limit, is, aim, day, meal }) => ({ limit, by: Math.abs(is - aim) / aim, isBox: !!day && MEALS.some((each) => past.days[day]?.[each]?.box) })))
  return { no, who: `${who.sex} ${Object.keys(ahead).join('+')}`, broken, ...seen }
}

if (part !== undefined) {
  for (let no = 0; no < PEOPLE.length; no++) if (no % 2 === +part) for (const isAhead of [true, false]) process.send({ ...live(no, isAhead), isAhead })
  process.disconnect()
} else {
  const every = [], all = [], sum = (key) => all.reduce((total, each) => total + (Array.isArray(each[key]) ? each[key].length : each[key]), 0)
  await Promise.all([0, 1].map((i) => new Promise((done, fail) => {
    fork(new URL(import.meta.url), [weeks, String(keeping).replace('file://', ''), String(i)]).on('message', (each) => every.push(each)).on('error', fail).on('exit', (code) => code ? fail(new Error(`part ${i} ended with ${code}`)) : done())
  })))
  every.sort((a, b) => a.no - b.no)
  all.push(...every.filter(({ isAhead }) => isAhead))
  for (const { no, who, boxes, eaten, old, frozen, thaws, freezes, empty, stray, dishes, held, broken } of all)
    console.log(String(no).padStart(2), who.padEnd(22), `boxes ${boxes} eaten ${eaten} old ${old} frozen ${frozen} thaw ${thaws} freeze ${freezes} empty ${empty} other ${stray} |`, dishes.join(' '), '|', [...new Set(held)].join(', '), '|', broken.map((week) => week.map(({ limit, by }) => `${limit} ${Math.round(by * 100)}%`).join(' ') || 'holds').join(' / '))
  console.log({ people: all.length, boxes: sum('boxes'), eaten: sum('eaten'), thrownAway: sum('old'), riceOnDayTwo: sum('riceLate'), oldestInTheFridge: Math.max(...all.flatMap(({ fridge }) => fridge)), fromTheFreezer: sum('frozen'), emptyMeals: sum('empty'), somethingElse: sum('stray') })
  const low = {}
  for (const each of all.flatMap(({ low }) => low)) low[each] = (low[each] ?? 0) + 1
  console.log('boxes left and days until the next pot, as said in the evening:', low)
  for (const isAhead of [true, false]) {
    const past = every.filter((each) => each.isAhead === isAhead).flatMap(({ broken }) => broken), limits = {}
    for (const week of past) for (const { limit, by } of week) (limits[limit] ??= []).push(by)
    console.log(isAhead ? 'with boxes   ' : 'without boxes', 'weeks', past.length, 'all limits hold', past.filter((week) => !week.length).length, Object.entries(limits).map(([limit, all]) => `${limit} ${all.length}x, most ${Math.round(100 * Math.max(...all))} %`).join(' | '))
  }
}
