import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { alternatives } from '../src/lib/cookbook/day.ts'
import { dishFor, isPure, keeps, mayEat } from '../src/lib/cookbook/eater.ts'
import type { EatenMeal, PlanFacts } from '../src/lib/cookbook/goal.ts'
import { brokenWeek, countDay } from '../src/lib/cookbook/limits.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { totals } from '../src/lib/cookbook/plate.ts'
import { MEALS } from '../src/lib/cookbook/shopping.ts'
import type { Cookbook, MealPlan, PlanAnswers, PlannedDish } from '../src/lib/cookbook/types.ts'
import { clearPlan, dayMinutes, fillPlan } from '../src/lib/cookbook/week.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
const first = '2027-01-04', last = '2027-01-10', none = new Set<string>()

const man = { sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' }
const smallWoman = { sex: 'woman', kg: 50, cm: 156, age: 58, level: 'sedentary', goal: 'lose' }
const largeMan = { sex: 'man', kg: 105, cm: 194, age: 26, level: 'very', goal: 'build' }

type Who = typeof man
function week(who: Who, answers: Partial<PlanAnswers> = {}, over: Partial<PlanFacts> = {}, meals: string[] = []) {
  const { goal, lowest } = dayOf(who), facts: PlanFacts = { goal, lowest, meals: mealsOf(...meals), ...over }
  return { facts, ...fillPlan(newPlan(goal, answers), first, 7, facts, book) as ReturnType<typeof fillPlan> }
}
const planned = (plan: MealPlan) => Object.keys(plan.days).sort().flatMap((day) =>
  MEALS.flatMap((meal) => plan.days[day][meal] ? [{ day, meal, ...plan.days[day][meal] as PlannedDish }] : []))
const dish = (id: string) => book.dishes.find((each) => each.id === id)!
const health = (gaveWay: { limit: string }[]) => gaveWay.filter(({ limit }) => limit !== 'variety').map(({ limit }) => limit)
/** The same object with every key in the opposite order. */
const turned = <T>(value: T): T => Array.isArray(value) || typeof value !== 'object' || !value ? value
  : Object.fromEntries(Object.entries(value).reverse().map(([key, each]) => [key, turned(each)])) as T

test('the same seed and facts give the same week, in whatever order the keys come', () => {
  const { goal, lowest } = dayOf(man), facts = { goal, lowest, meals: mealsOf() }, plan = newPlan(goal, { stop: 2, kitchens: ['thai', 'italian'] })
  const one = fillPlan(plan, first, 7, facts, book)
  const upsideDown = { ...book, foods: Object.fromEntries(Object.entries(book.foods).reverse()) }
  assert.deepEqual(fillPlan(turned(plan), first, 7, { ...turned(facts), meals: [...facts.meals].reverse() }, upsideDown), one)
  assert.notDeepEqual(fillPlan({ ...plan, seed: 8 }, first, 7, facts, book).plan.days, one.plan.days)
})

test('very different people get a week that holds every health limit', () => {
  for (const who of [man, smallWoman, largeMan]) for (const stop of [0, 1, 2, 3] as const) {
    const { plan, facts, gaveWay } = week(who, { stop, kitchens: ['mediterranean', 'mixed'] })
    assert.deepEqual(health(gaveWay), [], `${who.sex} ${who.kg} kg, stop ${stop}`)
    assert.equal(planned(plan).length, 28)
    assert.deepEqual(brokenWeek(plan, last, facts, book), [])
    for (let i = 0; i < 7; i++) assert.ok(countDay(plan, addDays(first, i), facts, book).sum.kcal >= facts.lowest)
  }
})

test('every limit sits at the number of docs/MEAL-PLAN.md', () => {
  const { goal, lowest } = dayOf(man), facts = { goal, lowest, meals: mealsOf() }
  /** Days whose lunch holds only this food. */
  const breaks = (limit: string, days: number, key: string, grams: number) => brokenWeek({ ...newPlan(goal), days: Object.fromEntries(Array.from({ length: days }, (_, i) =>
    [addDays(last, -i), Object.fromEntries(MEALS.slice(0, 4).map((meal) => [meal, { dish: `${meal} ${i}`, foods: meal === 'lunch' ? [[key, grams]] : [], way: 'tailored' }]))])) } as MealPlan, last, facts, book).some((each) => each.limit === limit)
  const { sirloin_raw: beef, linseed } = book.foods
  for (const [limit, days, key, grams] of [
    ['red_meat', 7, 'sirloin_raw', 350 / beef.cooked! / 7], ['processed_meat', 7, 'ham', 100 / 7], ['salt_day', 1, 'salt', 6], ['salt_week', 7, 'salt', 5],
  ] as const) assert.deepEqual([breaks(limit, days, key, grams * 0.99), breaks(limit, days, key, grams * 1.01)], [false, true], limit)
  for (const [limit, key, grams] of [['greens', 'tomato', 400], ['fibre', 'linseed', 25 / linseed.fibre * 100]] as const) {
    assert.deepEqual([breaks(limit, 1, key, grams * 0.99), breaks(limit, 1, key, grams * 1.01)], [true, false], limit)
  }
  const often = (meal: string, days: number) => brokenWeek({ ...newPlan(goal), days: Object.fromEntries(Array.from({ length: days }, (_, i) =>
    [addDays(last, -i), { [meal]: { dish: 'ME06', foods: [], way: 'tailored' } }])) } as MealPlan, last, facts, book).some(({ limit }) => limit === 'same_dish')
  assert.deepEqual([often('dinner', 3), often('dinner', 4), often('breakfast', 4), often('breakfast', 5)], [false, true, false, true])
})

test('whoever eats fish gets an oily one in the week, also where few dishes have it', () => {
  for (const kitchen of ['italian', 'mediterranean', 'mixed']) {
    const { plan } = week(man, { stop: 1, kitchens: [kitchen] })
    assert.ok(planned(plan).some(({ foods }) => foods.some(([key]) => book.foods[key].tags.includes('oily'))), kitchen)
  }
})

test('diet and several allergies hold for every food and every label', () => {
  const people: Partial<PlanAnswers>[] = [
    { diet: 'vegan', stop: 1, kitchens: ['indian'] }, { diet: 'vegetarian', kitchens: ['swiss'] }, { diet: 'pescatarian', kitchens: ['nordic'] }, { diet: 'no_pork', kitchens: ['german'] },
    { leaveOut: ['gluten', 'milk', 'egg', 'nuts', 'soy'], stop: 2, kitchens: ['italian'] }, { leaveOut: ['celery', 'mustard', 'fish', 'crustacean', 'mollusc'], stop: 3, kitchens: ['french'] },
  ]
  for (const who of people) {
    const { plan } = week(man, who)
    assert.equal(planned(plan).length, 28)
    for (const { dish: id, foods } of planned(plan)) assert.ok(mayEat({ ...dishFor(dish(id), plan.answers, book), foods }, plan.answers, none, book), id)
    for (const { foods } of planned(plan)) for (const [key] of foods) for (const each of plan.answers.leaveOut) assert.ok(!book.foods[key].tags.includes(each), key)
  }
})

test('the six thin kitchens fill up from their region and say so', () => {
  for (const kitchen of ['argentinian', 'brazilian', 'indonesian', 'mexican', 'peruvian', 'turkish']) {
    const { plan, gaveWay } = week(man, { stop: 0, kitchens: [kitchen] })
    assert.deepEqual(health(gaveWay), [], kitchen)
    for (const { dish: id, why } of planned(plan)) {
      assert.equal(dish(id).kitchen !== kitchen, Boolean(why?.some((each) => each.kind === 'second_kitchen')), `${kitchen} ${id}`)
    }
  }
})

test('a Pure week stays pure, and a dish comes back when there are too few', () => {
  const { plan, gaveWay } = week(man, { stop: 1, kitchens: ['pure', 'italian'] })
  assert.deepEqual(health(gaveWay), [])
  for (const { foods } of planned(plan)) for (const [key] of foods) assert.ok(book.foods[key].pure, key)

  const main = (each: { meal: string }) => each.meal === 'lunch' || each.meal === 'dinner'
  const pure = new Set(book.dishes.filter((each) => main(each) && isPure(dishFor(each, plan.answers, book), book)).map(({ id }) => id))
  const few = [...pure].filter((id) => dish(id).stop <= 1).slice(0, 5)
  const thin = { ...book, dishes: book.dishes.filter(({ id }) => !pure.has(id) || few.includes(id)) }
  const { goal, lowest } = dayOf(man), again = fillPlan(newPlan(goal, { stop: 1, kitchens: ['pure'] }), first, 7, { goal, lowest, meals: mealsOf() }, thin)
  assert.equal(planned(again.plan).length, 28)
  for (const { foods } of planned(again.plan)) for (const [key] of foods) assert.ok(book.foods[key].pure, key)
  const variety = again.gaveWay.find(({ limit }) => limit === 'variety')
  assert.ok(variety && variety.is <= 5, JSON.stringify(again.gaveWay))
  assert.equal(variety.helps[0], 'another_kitchen')
})

test('the slider decides how much is cooked', () => {
  const minutes = ([0, 1, 2, 3] as const).map((stop) => {
    const { plan } = week(man, { stop, kitchens: ['italian'] })
    const stops = planned(plan).filter(({ meal, from, why }) => meal === 'dinner' && !from && !why?.some(({ kind }) => kind === 'second_kitchen')).map(({ dish: id }) => dish(id).stop)
    assert.ok(stops.every((each) => each === stop), `${stop}: ${stops}`)
    return Array.from({ length: 7 }, (_, i) => dayMinutes(plan, addDays(first, i), book)).reduce((a, b) => a + b) / 7
  })
  assert.ok(minutes[0] < 35 && minutes[3] > 45 && minutes[3] > minutes[2] && minutes[2] > minutes[0], minutes.join())
})

test('a pot is eaten twice only while it keeps, and its minutes count once', () => {
  const { plan } = week(man, { stop: 2, kitchens: ['romanian'] }), again = planned(plan).filter(({ from }) => from)
  assert.ok(again.length > 0)
  for (const { day, meal, dish: id, from, why } of again) {
    assert.equal(meal, 'lunch')
    assert.equal(from, addDays(day, -1))
    assert.equal(plan.days[from!].dinner?.dish, id)
    assert.ok(keeps(dish(id)))
    assert.deepEqual(why?.[0], { kind: 'cook_twice', day: from })
    assert.ok(dayMinutes(plan, day, book) < dayMinutes({ ...plan, days: { [day]: { ...plan.days[day], lunch: { ...plan.days[day].lunch!, from: undefined } } } }, day, book))
  }
})

test('yesterday\'s pot stays away from someone who may not eat it since today', () => {
  const { goal, lowest } = dayOf(man), today = addDays(first, 1), tuna = dish('ME116')
  const small = { ...book, dishes: book.dishes.filter(({ id }) => ['ME116', 'ME145', 'ME05', 'ME28', 'PU033'].includes(id)) }
  const lunch = (days: number, answers: Partial<PlanAnswers> = {}, hidden: string[] = [], foods = tuna.foods) => fillPlan({
    ...newPlan(goal, { stop: 1, ...answers }), days: { [first]: { dinner: { dish: tuna.id, foods, way: 'tailored' } } },
  }, today, days, { goal, lowest, meals: mealsOf(), hidden }, small).plan.days[today].lunch
  for (const days of [1, 3, 6]) {
    assert.equal(lunch(days)?.from, first, 'everyone else finishes it')
    for (const answers of [{ leaveOut: ['fish'] }, { diet: 'vegetarian' }, { diet: 'vegan' }] as Partial<PlanAnswers>[]) assert.notEqual(lunch(days, answers)?.dish, tuna.id)
    assert.notEqual(lunch(days, {}, ['tuna'])?.dish, tuna.id)
  }
  assert.notEqual(lunch(1, { leaveOut: ['nuts'] }, [], [...tuna.foods, ['walnut', 15]])?.dish, tuna.id, 'what lay next to it counts')
})

test('one meal block, and a day without a dinner', () => {
  const only = week(man, { kitchens: ['italian'] }, {}, ['dinner'])
  assert.equal(planned(only.plan).length, 7)
  assert.deepEqual(health(only.gaveWay), [])
  for (const { foods } of planned(only.plan)) assert.ok(totals(foods, book).kcal < dayOf(man).goal.kcal * 0.55, 'one dinner is half a day')
  const evening = week(man, { stop: 1, kitchens: ['italian'] }, {}, ['breakfast', 'lunch', 'snack', 'post_workout'])
  assert.deepEqual(health(evening.gaveWay), [])
  for (const { meal, dish: id } of planned(evening.plan)) if (meal === 'post_workout') assert.ok(['lunch', 'dinner'].includes(dish(id).meal))
})

test('a plan that starts at five in the afternoon starts with what is still to come', () => {
  const { plan, gaveWay } = week(man, {}, { now: '17:00', eaten: [{ day: first, meal: 'snack', kcal: 200, protein: 10, carbs: 20, fat: 8, foods: [['apple', 200]] }] })
  assert.deepEqual(Object.keys(plan.days[first]), ['dinner'])
  assert.equal(planned(plan).length, 25)
  assert.deepEqual(health(gaveWay), [])
})

test('when every food is hidden the plan says which meals have no dish', () => {
  const { plan, gaveWay } = week(man, {}, { hidden: Object.keys(book.foods) })
  assert.equal(planned(plan).length, 0)
  assert.deepEqual(gaveWay.map(({ limit, meal, aim }) => [limit, meal, aim]), ['breakfast', 'lunch', 'snack', 'dinner'].map((meal) => ['no_dish', meal, 7]))
  assert.ok(gaveWay.every(({ helps }) => helps.includes('unhide')))
})

test('what is planned stays, and only the empty meals are filled', () => {
  const { plan, facts } = week(man, { stop: 1 })
  const mine: PlannedDish = { ...plan.days['2027-01-06'].dinner!, foods: [...plan.days['2027-01-06'].dinner!.foods, ['scan:7610', 30]], hand: ['scan:7610'], mine: true }
  const holes: MealPlan = { ...plan, days: { ...plan.days, '2027-01-06': { ...plan.days['2027-01-06'], dinner: mine, lunch: undefined } } }
  const { plan: full } = fillPlan(holes, first, 7, facts, book)
  assert.ok(full.days['2027-01-06'].lunch)
  assert.deepEqual({ ...full.days['2027-01-06'], lunch: undefined }, holes.days['2027-01-06'])
  assert.deepEqual({ ...full.days, '2027-01-06': undefined }, { ...plan.days, '2027-01-06': undefined })
  // Nobody knows what is in the scanned food, so it goes once it matters.
  const dinner = (answers: Partial<PlanAnswers>) => fillPlan({ ...holes, answers: { ...holes.answers, ...answers } }, first, 7, facts, book).plan.days['2027-01-06'].dinner
  for (const answers of [{ leaveOut: ['lupin'] }, { diet: 'no_pork' }] as Partial<PlanAnswers>[]) assert.ok(!dinner(answers)?.foods.some(([key]) => key === 'scan:7610'))
  // New answers: what nobody touched goes, and the dish of the person stays.
  const cleared = clearPlan(holes, '2027-01-05')
  assert.deepEqual(Object.keys(cleared.days), [first, '2027-01-06'])
  assert.deepEqual(cleared.days['2027-01-06'], { dinner: mine })
})

test('a dish someone chose stays when only what the app laid next to it is left out now', () => {
  const { plan, facts } = week(man, { stop: 2, kitchens: ['romanian'] }), day = '2027-01-06', isMilk = (key: string) => book.foods[key].tags.includes('milk')
  const offers = MEALS.flatMap((meal) => alternatives(plan, day, meal, facts, book).map(({ planned }) => ({ meal, planned })))
  const { meal, planned: offer } = offers.find(({ planned: { dish: id, foods, sides = [] } }) =>
    sides.some(isMilk) && !dish(id).contains.includes('milk') && foods.every(([key]) => sides.includes(key) || !isMilk(key)))!
  const without = (planned: PlannedDish) => fillPlan({ ...plan, answers: { ...plan.answers, leaveOut: ['milk'] },
    days: { ...plan.days, [day]: { ...plan.days[day], [meal]: { ...planned, mine: true } } } }, first, 7, facts, book).plan.days[day][meal]!
  const kept = without(offer)
  assert.equal(kept.dish, offer.dish)
  assert.ok(!kept.foods.some(([key]) => isMilk(key)))
  assert.ok(Math.abs(totals(kept.foods, book).kcal - totals(offer.foods, book).kcal) < totals(offer.foods, book).kcal * .25, 'and it is weighed again')
  assert.ok(!without({ ...offer, foods: [...offer.foods, ['milk', 200]] }).mine, 'with milk in the dish itself, another one comes')
})

test('a dish that is gone, or that holds what the person now leaves out, is replaced', () => {
  const { plan, facts } = week(man, { stop: 1, kitchens: ['italian'] }), day = '2027-01-05'
  const lost: MealPlan = { ...plan, days: { ...plan.days, [day]: { ...plan.days[day], dinner: { dish: 'no-longer-there', foods: [['banana', 100]], way: 'tailored', mine: true } } } }
  const found = fillPlan(lost, first, 7, facts, book).plan
  assert.ok(book.dishes.some(({ id }) => id === found.days[day].dinner?.dish))
  assert.deepEqual(found.days[first], plan.days[first])

  const careful = fillPlan({ ...plan, answers: { ...plan.answers, leaveOut: ['milk', 'gluten'] } }, first, 7, facts, book).plan
  assert.equal(planned(careful).length, 28)
  for (const { foods } of planned(careful)) for (const [key] of foods) assert.ok(!book.foods[key].tags.some((tag) => tag === 'milk' || tag === 'gluten'), key)
})

test('a goal out of reach is said, and loosens no ceiling', () => {
  const { goal, lowest } = dayOf({ sex: 'man', kg: 90, cm: 180, age: 34, level: 'sedentary', goal: 'lose' }), facts: PlanFacts = { goal, lowest, meals: mealsOf('dinner') }
  for (const [kitchen, seed] of [['british', 104], ['mexican', 68]] as const) {
    const answers = { stop: 3 as const, kitchens: [kitchen], diet: 'vegan' as const, leaveOut: ['soy', 'gluten'] }
    const limits = fillPlan(newPlan(goal, answers, seed), first, 7, facts, book).gaveWay.map(({ limit }) => limit)
    assert.ok(limits.includes('protein'), kitchen)
    assert.deepEqual(limits.filter((limit) => ['red_meat', 'processed_meat', 'salt_week', 'lowest'].includes(limit)), [], kitchen)
  }
})

test('a food that was hidden since leaves the meals nobody touched', () => {
  const { plan, facts } = week(man, { stop: 1, kitchens: ['italian'] }), holds = (each: PlannedDish) => each.foods.some(([key]) => key === 'tomato')
  const [mine, other] = planned(plan).filter((each) => holds(each) && !each.from)
  const chosen: MealPlan = { ...plan, days: { ...plan.days, [mine.day]: { ...plan.days[mine.day], [mine.meal]: { ...plan.days[mine.day][mine.meal]!, mine: true } } } }
  const { plan: after } = fillPlan(chosen, first, 7, { ...facts, hidden: ['tomato'] }, book)
  assert.ok(other)
  assert.deepEqual(planned(after).filter(holds).filter(({ from }) => !from).map(({ day, meal }) => [day, meal]), [[mine.day, mine.meal]])
  assert.equal(planned(after).length, 28)
})

test('when the goal moves the dishes stay and their grams follow, and a small step moves nothing', () => {
  const { plan, facts } = week(man, { stop: 1 }), bigger = { kcal: 2500, protein: 170, carbs: 300, fat: 69 }
  const nearly = { ...facts, goal: { ...facts.goal, kcal: facts.goal.kcal * 1.03 } }
  assert.deepEqual(fillPlan(plan, '2027-01-07', 4, nearly, book).plan.days, plan.days)
  const moved = fillPlan(plan, '2027-01-07', 4, { ...facts, goal: bigger }, book).plan
  assert.deepEqual(moved.madeFor, bigger)
  assert.deepEqual(planned(moved).map(({ dish: id }) => id), planned(plan).map(({ dish: id }) => id))
  assert.deepEqual(moved.days['2027-01-06'], plan.days['2027-01-06'])
  for (const { day, why } of planned(moved)) assert.equal(day >= '2027-01-07', Boolean(why?.some(({ kind }) => kind === 'goal_moved')), day)
  assert.ok(countDay(moved, '2027-01-08', facts, book).sum.kcal > countDay(plan, '2027-01-08', facts, book).sum.kcal)
})

test('carbs move to the meal before a workout and protein to the meal after it', () => {
  const { plan, facts, gaveWay } = week(man, { stop: 1, kitchens: ['italian', 'mixed'] }, { training: { '2027-01-06': '17:30' } })
  assert.deepEqual(plan.days['2027-01-06'].snack?.why?.find(({ kind }) => kind === 'training_day'), { kind: 'training_day', part: 'before' })
  assert.deepEqual(plan.days['2027-01-06'].dinner?.why?.find(({ kind }) => kind === 'training_day'), { kind: 'training_day', part: 'after' })
  assert.ok(!plan.days['2027-01-07'].dinner?.why?.some(({ kind }) => kind === 'training_day'))
  assert.deepEqual(health(gaveWay), [])
  assert.ok(facts.training)
})

test('a habit is left alone, and a learned hand and a food swapped away twice show in the plan', () => {
  const { goal } = dayOf(man), ate = (i: number, foods: EatenMeal['foods']): EatenMeal => ({ day: addDays(first, -i), meal: 'breakfast', kcal: 500, protein: 30, carbs: 60, fat: 12, foods })
  const usual = [1, 2, 3, 4, 5].map((i) => ate(i, [['oats', 60], ['milk15', 250]]))
  assert.equal(planned(week(man, {}, { eaten: usual }).plan).filter(({ meal }) => meal === 'breakfast').length, 0)

  const before = Object.fromEntries([1, 2, 3, 4].map((i) => [addDays(first, -i * 2), { lunch: { dish: 'ME06', foods: [['rice_cooked', 200]], way: 'tailored' } }])) as MealPlan['days']
  const eaten = [1, 2, 3, 4].map((i): EatenMeal => ({ ...ate(i * 2, [['rice_cooked', 140]]), meal: 'lunch' }))
  const plan: MealPlan = { ...newPlan(goal, { stop: 1, kitchens: ['thai'] }), days: before, swaps: [1, 2].map((i) => ({ day: first, meal: 'lunch', dish: `x${i}`, food: 'coriander' })) }
  const { plan: full } = fillPlan(plan, first, 7, { goal, lowest: 1500, meals: mealsOf(), eaten }, book), fresh = planned(full).filter(({ day }) => day >= first)
  assert.ok(fresh.some(({ why }) => why?.some((each) => each.kind === 'your_hand' && each.food === 'rice_cooked')))
  assert.ok(fresh.every(({ foods }) => foods.every(([key]) => key !== 'coriander')))
  assert.equal(fresh.flatMap(({ why }) => why ?? []).filter(({ kind }) => kind === 'swapped_away').length, 1)
})

test('at least half of the second week is new', () => {
  const { goal, lowest } = dayOf(man), { plan } = fillPlan(newPlan(goal, { stop: 2, kitchens: ['italian'] }), first, 14, { goal, lowest, meals: mealsOf() }, book)
  const mains = (from: string, to: string) => new Set(planned(plan).filter(({ day, meal }) => day >= from && day <= to && (meal === 'lunch' || meal === 'dinner')).map(({ dish: id }) => id))
  const one = mains(first, last), two = mains('2027-01-11', '2027-01-17')
  assert.equal(planned(plan).length, 56)
  assert.ok([...two].filter((id) => one.has(id)).length <= two.size / 2, [...two].filter((id) => one.has(id)).join())
})
