/** Plans whole weeks for made-up people and counts which limits hold.
 *
 *   node tools/cookbook/simulate.mjs [weeks per group] [processes]     whole weeks
 *   WITHOUT=microwave node tools/cookbook/simulate.mjs 16 5            the same people without one tool, or two with a comma
 *   node tools/cookbook/simulate.mjs plates                            every main dish for 36 people */
import { fork } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { fillPlan, dayMinutes } from '../../src/lib/cookbook/week.ts'
import { countDay } from '../../src/lib/cookbook/limits.ts'
import { mealGoal } from '../../src/lib/cookbook/goal.ts'
import { dice } from '../../src/lib/cookbook/numbers.ts'
import { servePlate } from '../../src/lib/cookbook/plate.ts'
import { MEALS } from '../../src/lib/cookbook/shopping.ts'
import { ALLERGENS } from '../../src/lib/cookbook/types.ts'
import { dayOf, mealsOf, newPlan } from './people.mjs'

const read = (name) => JSON.parse(readFileSync(new URL(`../../shared/cookbook/${name}.json`, import.meta.url)))
const book = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }

const KITCHENS = book.kitchens.map(({ id }) => id).filter((id) => id !== 'pure'), THIN = ['argentinian', 'brazilian', 'indonesian', 'mexican', 'peruvian', 'turkish']
const TOOLS = ['kettle', 'microwave', 'hob', 'oven', 'blender'].filter((tool) => !process.env.WITHOUT?.split(',').includes(tool))
const SMALL = { sex: 'woman', kg: 50, cm: 156, age: 58, level: 'sedentary', goal: 'lose' }, LARGE = { sex: 'man', kg: 105, cm: 194, age: 26, level: 'very', goal: 'build' }

/** Every group plans the same kind of week for other people. */
const GROUPS = {
  'eats everything': () => ({}),
  'no pork': () => ({ diet: 'no_pork' }),
  'pescatarian': () => ({ diet: 'pescatarian' }),
  'vegetarian': () => ({ diet: 'vegetarian' }),
  'vegan': () => ({ diet: 'vegan' }),
  'vegan, two kitchens or more': (pick, some) => ({ diet: 'vegan', kitchens: some(KITCHENS, 2 + pick([0, 1])) }),
  'one allergen left out': (pick) => ({ leaveOut: [pick(ALLERGENS)] }),
  'three allergens left out': (pick, some) => ({ leaveOut: some(ALLERGENS, 3) }),
  'gluten, milk, egg left out': () => ({ leaveOut: ['gluten', 'milk', 'egg'] }),
  'thin kitchen, almost none': (pick) => ({ stop: 0, kitchens: [pick(THIN)] }),
  'Pure': () => ({ kitchens: ['pure'] }),
  'small woman losing fat': () => ({ who: SMALL }),
  'large man who builds': () => ({ who: LARGE }),
  'three meals': () => ({ meals: ['breakfast', 'lunch', 'dinner'] }),
  'lunch and dinner only': () => ({ meals: ['lunch', 'dinner'] }),
  'dinner only': () => ({ meals: ['dinner'] }),
  'dinner off, evening block on': () => ({ meals: ['breakfast', 'lunch', 'snack', 'post_workout'] }),
  'original way': () => ({ way: 'original' }),
}

function week(group, no) {
  const roll = dice(1000 * (Object.keys(GROUPS).indexOf(group) + 1) + no * 7 + 1)
  const pick = (all) => all[roll(all.length)]
  const some = (all, many) => { const left = [...all]; return Array.from({ length: many }, () => left.splice(roll(left.length), 1)[0]) }
  const sex = pick(['woman', 'man'])
  const anyone = {
    sex, kg: (sex === 'man' ? 62 : 48) + roll(42), cm: (sex === 'man' ? 170 : 158) + roll(18), age: 20 + roll(40),
    level: pick(['sedentary', 'light', 'moderate', 'very']), goal: pick(['lose', 'stay', 'build']),
  }
  const { who = anyone, meals = [], ...answers } = GROUPS[group](pick, some)
  const { goal, lowest } = dayOf(who), facts = { goal, lowest, meals: mealsOf(...meals) }
  const plan = newPlan(goal, { stop: no % 4, kitchens: some(KITCHENS, 1 + roll(3)), appliances: TOOLS, ...answers }, 1 + no), first = '2027-01-04', start = process.cpuUsage().user // the machine may be busy with other things
  const done = fillPlan(plan, first, 7, facts, book), ms = (process.cpuUsage().user - start) / 1000
  const days = Object.keys(done.plan.days).sort(), counts = days.map((day) => countDay(done.plan, day, facts, book))
  const dishes = days.flatMap((day) => MEALS.flatMap((meal) => done.plan.days[day][meal] ? [{ meal, ...done.plan.days[day][meal] }] : []))
  const share = counts.reduce((sum, { share }) => sum + share, 0), times = {}
  for (const { dish } of dishes) times[dish] = (times[dish] ?? 0) + 1
  const mains = dishes.filter(({ meal, from }) => (meal === 'lunch' || meal === 'dinner') && !from)
  const kitchenOf = new Map(book.dishes.map((dish) => [dish.id, dish.kitchen]))
  return {
    group, stop: plan.answers.stop, ms, broken: done.gaveWay.map(({ limit, is, aim }) => ({ limit, by: Math.abs(is - aim) / aim })), who,
    kcal: counts.map(({ sum, goal, share }) => Math.abs(sum.kcal - goal.kcal * share) / (goal.kcal * share)),
    protein: counts.map(({ sum, goal, share }) => sum.protein / (goal.protein * share)),
    salt: counts.reduce((sum, { sum: day }) => sum + day.salt, 0) / share, fibre: counts.reduce((sum, { sum: day }) => sum + day.fibre, 0) / share,
    greens: counts.reduce((sum, { sum: day }) => sum + day.greens, 0) / share,
    minutes: days.map((day) => dayMinutes(done.plan, day, book)), most: Math.max(0, ...Object.values(times)),
    different: new Set(mains.map(({ dish }) => dish)).size / Math.max(1, mains.length),
    borrowed: dishes.filter(({ dish }) => plan.answers.kitchens[0] !== 'pure' && !plan.answers.kitchens.includes(kitchenOf.get(dish))).length / Math.max(1, dishes.length),
    again: dishes.filter(({ from }) => from).length, less: dishes.filter(({ why }) => why?.some(({ kind }) => kind === 'less_salt')).length,
    impure: plan.answers.kitchens[0] === 'pure' ? dishes.filter(({ foods }) => foods.some(([key]) => !book.foods[key].pure)).length : 0,
    pairs: days.map((day) => new Set(MEALS.flatMap((meal) => done.plan.days[day][meal]?.dish ?? [])).size === MEALS.filter((meal) => done.plan.days[day][meal]).length),
  }
}

const at = (all, part) => [...all].sort((a, b) => a - b)[Math.min(all.length - 1, Math.floor(all.length * part))] ?? 0
const mean = (all) => all.reduce((sum, each) => sum + each, 0) / Math.max(1, all.length)
const percent = (part, digits = 0) => `${(100 * part).toFixed(digits)} %`
function table(head, rows) {
  const all = [head, ...rows].map((row) => row.map(String)), wide = head.map((_, i) => Math.max(...all.map((row) => row[i].length)))
  console.log(all.map((row, i) => row.map((cell, k) => k ? cell.padStart(wide[k]) : cell.padEnd(wide[k])).join('  ') + (i ? '' : `\n${'-'.repeat(wide.reduce((a, b) => a + b + 2))}`)).join('\n'), '\n')
}

function report(weeks) {
  const holds = (each) => each.broken.every(({ limit }) => limit === 'variety')
  const rows = (names, of) => names.map((name) => {
    const some = weeks.filter((each) => of(each, name)), days = some.flatMap(({ kcal }) => kcal), limits = {}
    for (const { broken } of some) for (const limit of new Set(broken.map((each) => each.limit))) limits[limit] = (limits[limit] ?? 0) + 1
    return [name, some.length, percent(some.filter(holds).length / some.length), percent(at(days, 0.5), 1), percent(at(days, 0.9), 1), percent(at(some.flatMap(({ protein }) => protein), 0.5)),
      percent(at(some.flatMap(({ protein }) => protein), 0.05)), mean(some.map(({ salt }) => salt)).toFixed(1), mean(some.map(({ fibre }) => fibre)).toFixed(0), mean(some.map(({ greens }) => greens)).toFixed(0),
      mean(some.flatMap(({ minutes }) => minutes)).toFixed(0), mean(some.map(({ most }) => most)).toFixed(1), percent(mean(some.map(({ different }) => different))), percent(mean(some.map(({ borrowed }) => borrowed))),
      mean(some.map(({ again }) => again)).toFixed(1), mean(some.map(({ less }) => less)).toFixed(1),
      Object.entries(limits).sort((a, b) => b[1] - a[1]).map(([limit, times]) => `${limit} ${percent(times / some.length)}`).join(', ') || 'none']
  })
  const head = ['', 'weeks', 'all hold', 'kcal off', '9 in 10', 'protein', '1 in 20', 'salt', 'fibre', 'greens', 'min/day', 'most often', 'different', 'borrowed', 'pot twice', 'less salt', 'gave way in weeks']
  table(head, rows(Object.keys(GROUPS), (each, name) => each.group === name))
  table(head, rows([0, 1, 2, 3], (each, stop) => each.stop === stop && each.group === 'eats everything'))
  table(head, rows(['all'], () => true))
  const by = {}
  for (const { broken } of weeks) for (const { limit, by: much } of broken) (by[limit] ??= []).push(much)
  table(['limit', 'times', 'middle off', 'most off'], Object.entries(by).sort((a, b) => b[1].length - a[1].length).map(([limit, all]) => [limit, all.length, percent(at(all, 0.5), 1), percent(Math.max(...all), 1)]))
  console.log('ms of processor time a week: middle', at(weeks.map(({ ms }) => ms), 0.5).toFixed(0), ', 19 in 20 under', at(weeks.map(({ ms }) => ms), 0.95).toFixed(0), ', longest', Math.max(...weeks.map(({ ms }) => ms)).toFixed(0),
    '| Pure plates with a food that is not pure:', weeks.reduce((sum, { impure }) => sum + impure, 0), '| days with the same dish twice:', weeks.flatMap(({ pairs }) => pairs).filter((good) => !good).length)
}

function plates() {
  const people = ['woman', 'man'].flatMap((sex) => ['lose', 'stay', 'build'].flatMap((goal) => (sex === 'woman' ? [[52, 160], [64, 167], [80, 170]] : [[66, 172], [80, 179], [98, 186]])
    .flatMap(([kg, cm]) => ['light', 'moderate'].map((level) => ({ sex, goal, kg, cm, age: 32, level })))))
  const sides = Object.fromEntries(book.kitchens.map((kitchen) => [kitchen.id, kitchen.sides])), hits = { original: [0, 0, 0], tailored: [0, 0, 0] }
  let ms = 0
  for (const dish of book.dishes) if (dish.meal === 'lunch' || dish.meal === 'dinner') for (const who of people) {
    const goal = mealGoal(dayOf(who).goal, 'dinner', ['breakfast', 'lunch', 'dinner', 'snack'])
    for (const way of ['original', 'tailored']) {
      const start = performance.now()
      hits[way][servePlate(dish, goal, { way, sides: sides[dish.kitchen] ?? [], book }).hit]++
      ms += performance.now() - start
    }
  }
  const all = hits.original.reduce((a, b) => a + b)
  table(['', 'on goal', 'close', 'cannot'], Object.entries(hits).map(([way, three]) => [way, ...three.map((each) => percent(each / all, 1))]))
  console.log(all, 'plates for', people.length, 'people,', (ms / all).toFixed(2), 'ms for both ways')
}

const [many = '40', parts = '6', part] = process.argv.slice(2)
if (many === 'plates') plates()
else if (part !== undefined) {
  Object.keys(GROUPS).forEach((group, g) => { for (let no = 0; no < +many; no++) if ((no + g) % +parts === +part) process.send(week(group, no)) })
  process.disconnect()
} else {
  const weeks = []
  await Promise.all(Array.from({ length: +parts }, (_, i) => new Promise((done, fail) => {
    fork(new URL(import.meta.url), [many, parts, String(i)]).on('message', (each) => weeks.push(each)).on('error', fail).on('exit', (code) => code ? fail(new Error(`part ${i} ended with ${code}`)) : done())
  })))
  report(weeks)
}
