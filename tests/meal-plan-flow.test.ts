import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import * as flow from '../src/lib/cookbook/flow.ts'
import { alternatives, bend } from '../src/lib/cookbook/day.ts'
import type { KnownFacts } from '../src/lib/cookbook/facts.ts'
import { goalOf, type EatenMeal, type PlanFacts } from '../src/lib/cookbook/goal.ts'
import { learnSwaps } from '../src/lib/cookbook/learn.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { changePlan, NO_PLAN, type PlanRecord } from '../src/lib/cookbook/planStore.ts'
import { shoppingList } from '../src/lib/cookbook/shopping.ts'
import { setTable, takeOff } from '../src/lib/cookbook/table.ts'
import type { Cookbook, Guest, MealPlan, PlanAnswers, PlannedDish } from '../src/lib/cookbook/types.ts'
import { clearPlan, fillPlan } from '../src/lib/cookbook/week.ts'
import type { FoodRecord } from '../src/lib/food.ts'
import { dayOf, mealsOf, newPlan } from '../tools/cookbook/people.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
const today = '2027-01-04'
const { goal, lowest } = dayOf({ sex: 'man', kg: 80, cm: 179, age: 32, level: 'light', goal: 'lose' })
const facts: PlanFacts = { goal, lowest, meals: mealsOf(), now: '17:05' }
const made = (answers: Partial<PlanAnswers> = {}, known = facts) => flow.tended(newPlan(goal, { stop: 1, ...answers }) as MealPlan, today, known, book).plan
const plan = made()
const eaten = (day: string, meal: EatenMeal['meal'], foods: EatenMeal['foods'], by = 1): EatenMeal => {
  const { kcal, protein, carbs, fat } = goalOf(day, meal!, facts)
  return { day, meal, foods, kcal: kcal * by, protein: protein * by, carbs: carbs * by, fat: fat * by }
}

test('a new plan starts with the next meal and has seven days, and tending it again changes nothing', () => {
  assert.deepEqual(flow.daysAhead(plan, today), Array.from({ length: 7 }, (_, i) => addDays(today, i)))
  assert.deepEqual(Object.keys(plan.days[today]).sort(), ['dinner', 'snack'])
  assert.deepEqual(flow.tended(plan, today, facts, book), { plan, gaveWay: [] })
  assert.deepEqual(flow.nextMeal(plan, today, facts, true), { day: today, meal: 'dinner' }, 'start with dinner at five')
  assert.deepEqual(flow.nextMeal(plan, today, { ...facts, now: '23:30' }), { day: addDays(today, 1), meal: 'breakfast' })
  assert.deepEqual(flow.nextMeal(plan, today, { ...facts, eaten: [eaten(today, 'dinner', [])] }, true), { day: addDays(today, 1), meal: 'breakfast' })
})

test('a plate for all meals is about the dinner, before breakfast too', () => {
  const early = { ...facts, now: '07:00' }, without = (...gone: string[]) => ({ ...early, meals: early.meals.filter(({ meal }) => !gone.includes(meal)) })
  assert.deepEqual([flow.nextMain(today, early), flow.mainOf(early)], ['breakfast', 'dinner'])
  assert.deepEqual([flow.mainOf(without('dinner')), flow.mainOf(without('dinner', 'lunch'))], ['lunch', 'breakfast'])
})

test('with fewer than three days left the plan goes on by itself, and the days that stand stay as they are', () => {
  for (const [later, goesOn] of [[3, false], [4, true], [9, true]] as const) {
    const day = addDays(today, later), next = flow.tended(plan, day, { ...facts, now: '06:00' }, book).plan
    assert.equal(flow.daysAhead(next, day).length, goesOn ? 7 : 4, `after ${later} days`)
    assert.equal(flow.wentOn(plan, next, day), later === 4, `after ${later} days`)
    for (const old of flow.daysAhead(plan, day)) assert.deepEqual(Object.values(next.days[old]).map(({ dish }) => dish), Object.values(plan.days[old]).map(({ dish }) => dish))
  }
})

test('a plan another device saved is left alone for ten minutes, but not once this one learned something', () => {
  const known: KnownFacts = { today, wants: 'cut', facts: { ...facts, eaten: [eaten(today, 'breakfast', [])] } }, last = { at: 0, known }
  const later = (change: Partial<PlanFacts>, day = today): KnownFacts => ({ ...known, today: day, facts: { ...known.facts, ...change } })
  assert.ok(flow.leavesAlone(last, later({ now: '17:14' }), 9 * 60_000), 'the time that passes is nothing learned')
  assert.ok(!flow.leavesAlone(last, later({ now: '17:15' }), 10 * 60_000), 'a meal can have passed')
  assert.ok(!flow.leavesAlone(last, later({ eaten: [eaten(today, 'breakfast', []), eaten(today, 'lunch', [])] }), 60_000), 'lunch was logged')
  assert.ok(!flow.leavesAlone(last, later({ goal: { ...goal, kcal: goal.kcal + 200 } }), 60_000))
  assert.ok(!flow.leavesAlone(last, later({}, addDays(today, 1)), 60_000))
})

test('a dish or a food only another app knows stays as it is, and the rest of the plan goes on', () => {
  const early = { ...facts, now: '06:00' }, whole = made({}, early), day = (later: number) => addDays(today, later)
  assert.equal(flow.againOn(whole, { day: day(3), meal: 'dinner' }), null, 'a dinner nobody eats again')
  const strange = (planned: PlannedDish, at = 3, from = whole): MealPlan => ({ ...from, days: { ...from.days, [day(at)]: { ...from.days[day(at)], dinner: planned } } })
  for (const planned of [
    { dish: 'ZZ99', foods: [['moon_rice', 200]], way: 'tailored', mine: true }, { dish: 'ZZ99', foods: [['pasta_dry', 80]], way: 'tailored' },
    { ...whole.days[day(3)].dinner!, foods: [...whole.days[day(3)].dinner!.foods, ['moon_rice', 20]] },
  ] as PlannedDish[]) {
    const plan = strange(planned)
    assert.ok(flow.isUnknown(planned, plan, book))
    assert.deepEqual(flow.tended(plan, today, early, book), { plan, gaveWay: [] }, 'and nothing around it moves')
    const later = flow.tended(plan, day(5), early, book).plan
    assert.equal(flow.daysAhead(later, day(5)).length, 7, 'the plan goes on')
    assert.deepEqual(later.days[day(3)].dinner, planned)
    for (const change of [{ stop: 3 }, { way: 'original' }, { kitchens: ['thai'] }, { appliances: ['kettle'] }] as Partial<PlanAnswers>[]) {
      const next = flow.answered(plan, change, today, early, book)
      assert.deepEqual(next.days[day(3)].dinner, planned, JSON.stringify(change))
      assert.deepEqual(flow.tended(next, today, early, book).plan, next, JSON.stringify(change))
    }
    assert.deepEqual(flow.paused(plan, today, 1, early, book).days[day(3)].dinner, planned)
    assert.deepEqual(flow.resumed(strange(planned, 3, flow.paused(whole, today, 2, early, book)), today, early, book).days[day(3)].dinner, planned)
    for (const change of [{ leaveOut: ['nuts'] }, { diet: 'vegetarian' }] as Partial<PlanAnswers>[]) {
      const { dinner } = flow.answered(plan, change, today, early, book).days[day(3)]
      assert.ok(dinner && dinner.dish !== planned.dish || dinner && dinner.foods.every(([food]) => book.foods[food]), 'nobody here knows what is in it')
    }
  }
  // Whoever leaves something out: a new dish may stay, a food nobody knows may not.
  const strict = made({ diet: 'vegetarian' }, early), pasta: PlannedDish = { dish: 'ZZ99', foods: [['pasta_dry', 80]], way: 'tailored' }
  const mixed = strange({ ...strict.days[day(4)].dinner!, foods: [['moon_rice', 20]] }, 4, strange(pasta, 3, strict)), safe = flow.tended(mixed, today, early, book).plan
  assert.deepEqual(safe.days[day(3)].dinner, pasta)
  assert.ok(safe.days[day(4)].dinner!.foods.every(([food]) => book.foods[food]))
  assert.equal(flow.isUnknown({ ...pasta, dish: 'own:gone' }, whole, book), false, 'a recipe that was deleted makes room for another dish')
})

test('no lunch finishes a pot that was never cooked', () => {
  const early = { ...facts, now: '06:00' }, strange: PlannedDish = { dish: 'ZZ99', foods: [['pasta_dry', 80]], way: 'tailored', mine: true }
  let pots = 0
  for (let seed = 1; seed <= 12; seed++) {
    const whole = flow.tended({ ...newPlan(goal, { stop: 1 }) as MealPlan, seed }, today, early, book).plan
    pots += Object.values(whole.days).filter(({ lunch }) => lunch?.from).length
    const dinners = Object.fromEntries(Object.entries(whole.days).map(([day]) => [day, { dinner: strange }]))
    const plan = flow.tended({ ...whole, days: dinners }, today, early, book).plan
    for (const [day, { lunch }] of Object.entries(plan.days)) assert.equal(lunch?.from, undefined, `${seed} ${day}`)
    assert.deepEqual(flow.tended(plan, today, early, book).plan, plan)
  }
  assert.ok(pots > 0, 'with dinners this app knows there are some')
})

test('a food of a scan has its name once its row is there', () => {
  const recipe = { id: 'a', name: 'Moussaka', serves: 2, meal: 'dinner' as const, foods: [['00000000-0000-4000-8000-0000000000aa', 300]] as [string, number][] }
  const row = { id: recipe.foods[0][0].toUpperCase(), name: 'Lamb mince', names_i18n: {}, nutrition_basis: 'per_100g', kcal_100: 250, protein_100: 18, carbs_100: 0, fat_100: 20, source: 'user' } as unknown as FoodRecord
  const kit = flow.knowing({ book, names: read('names/en'), language: 'en' as const }, { ...plan, recipes: [recipe] }, [row])
  assert.equal(kit.names.foods[recipe.foods[0][0]], 'Lamb mince')
  assert.equal(flow.daysAhead(flow.tended({ ...plan, recipes: [recipe] }, addDays(today, 9), facts, book).plan, addDays(today, 9)).length, 7, 'and without it the plan goes on')
})

test('new answers fill the days again, but not what was chosen or is over, and one more person changes no dish', () => {
  const day = addDays(today, 1), mine: MealPlan = flow.swapped(plan, { day, meal: 'dinner' }, { ...plan.days[day].dinner!, mine: true })
  const night = { ...facts, now: '23:00' }, over = flow.answered(mine, { stop: 0 }, today, night, book)
  assert.deepEqual(over.days[today], mine.days[today], 'today is over')
  const vegan = flow.answered(mine, { diet: 'vegan' }, today, facts, book)
  for (const later of flow.daysAhead(vegan, day)) for (const { dish } of Object.values(vegan.days[later])) assert.equal(book.dishes.find(({ id }) => id === dish)!.diet, 'vegan')
  const quick = flow.answered(mine, { stop: 0 }, today, facts, book)
  assert.equal(quick.days[day].dinner!.dish, mine.days[day].dinner!.dish)
  const guest = { id: 'g', name: '', sex: 'female' as const, kg: 60, goal: 'maintain' as const, level: 'light' }
  assert.deepEqual(flow.answered(mine, { guests: [guest] }, today, facts, book).days, mine.days)
  const more = flow.answered(mine, { appliances: [...mine.answers.appliances, 'grill'] }, today, facts, book)
  assert.deepEqual([more.days, more.answers.appliances.at(-1)], [mine.days, 'grill'], 'one tool more takes nothing away')
  const original = flow.answered(mine, { way: 'original' }, today, facts, book)
  for (const later of flow.daysAhead(mine, day)) assert.deepEqual(Object.values(original.days[later]).map(({ dish, way }) => [dish, way]), Object.values(mine.days[later]).map(({ dish }) => [dish, 'original']))
})

test('boxes, and whatever only a newer app knows, come through load, every change and save', () => {
  const boxes = [{ id: 'a', dish: 'RO103', meal: 'lunch', day: today, later: 1, portions: { me: [['rice_dry', 75]] }, boxes: [{ id: 'b', of: 'me', place: 'freezer', later: 2 }] }]
  const day = addDays(today, 1), slot = { day, meal: 'dinner' as const }, dinner = { ...plan.days[day].dinner!, mine: true, later: { by: 'a newer app' } }
  const raw = JSON.stringify({ ...plan, later: ['kept'], batches: boxes, days: { ...plan.days, [day]: { ...plan.days[day], dinner } } })
  const start: PlanRecord = { ...NO_PLAN, row: { id: 'p', revision: 1, plan: JSON.parse(raw) as MealPlan } }
  const table = setTable(plan, facts, book), food = dinner.foods.find(([key]) => !dinner.sides?.includes(key))![0]
  const guest = { id: 'g', name: '', sex: 'female' as const, kg: 60, goal: 'maintain' as const, level: 'light' }
  const answer = (change: Partial<PlanAnswers>) => (now: MealPlan) => flow.answered(now, change, today, facts, book)
  const changes: Record<string, (now: MealPlan) => MealPlan> = {
    'cleared and filled again': (now) => fillPlan(clearPlan(now, today), today, 7, facts, book).plan,
    'tended five days later': (now) => flow.tended(now, addDays(today, 5), facts, book).plan,
    'another goal': (now) => fillPlan(now, today, 7, { ...facts, goal: { ...goal, kcal: goal.kcal * 1.2 } }, book).plan,
    'a big lunch': (now) => bend(now, day, [{ ...eaten(day, 'lunch', [], 1), kcal: 1500 }], facts, book),
    'a food taken off': (now) => flow.swapped(now, slot, takeOff(now.days[day].dinner!, food, goalOf(day, 'dinner', facts), table)),
    'less time': answer({ stop: 0 }), 'the original recipe': answer({ way: 'original' }), 'one more person': answer({ guests: [guest] }),
  }
  for (const [name, change] of Object.entries(changes)) {
    const now = changePlan(start, (from) => change(from!), today).unsent!.plan
    assert.notDeepEqual(now, start.row!.plan, name)
    const { later, batches, days } = JSON.parse(JSON.stringify(now))
    assert.deepEqual([later, batches, days[day].dinner.later], [['kept'], boxes, dinner.later], name)
  }
})

test('new answers leave no day empty and no old dish, also with one dish chosen for later, and a break stays a break', () => {
  const early = { ...facts, now: '06:00' }, whole = made({}, early), mayStay = (from: MealPlan) => flow.daysAhead(from, today).every((day) =>
    Object.values(from.days[day]).every(({ dish }) => !book.dishes.find(({ id }) => id === dish)!.contains.includes('fish')))
  assert.ok(!mayStay(whole), 'the week has fish')
  for (const later of [2, 5]) {
    const day = addDays(today, later), snack = book.dishes.find((dish) => dish.meal === 'snack' && dish.diet === 'vegan' && !dish.contains.length)!
    const chosen = flow.placed(whole, { day, meal: 'snack' }, { dish: snack.id, foods: snack.foods, way: 'tailored', mine: true })
    const next = flow.answered(chosen, { leaveOut: ['fish'] }, today, early, book)
    assert.deepEqual(flow.daysAhead(next, today), Array.from({ length: 7 }, (_, i) => addDays(today, i)))
    assert.equal(next.days[day].snack!.dish, snack.id)
    assert.ok(mayStay(next))
    // The same when another device saved the answers and not yet the new days.
    const bare = { ...chosen, days: { [day]: { snack: chosen.days[day].snack } } }
    assert.equal(flow.daysAhead(flow.tended(bare, today, early, book).plan, today)[0], today)
  }
  const back = addDays(today, 3), rest = flow.answered(flow.paused(whole, today, 3, early, book), { leaveOut: ['fish'] }, today, early, book)
  assert.equal(flow.startsAgain(rest, today, early), back)
  assert.ok(mayStay(rest))
})

test('a recipe that is taken away stays on the days that are over, and another dish takes its place, tonight too', () => {
  const recipe = { id: 'r', name: 'Moussaka', serves: 2, meal: 'dinner' as const, foods: [['aubergine', 300]] as [string, number][] }, day = addDays(today, 1)
  const own: PlannedDish = { dish: 'own:r', foods: recipe.foods, way: 'tailored', mine: true }
  const next = flow.withoutRecipe({ ...plan, recipes: [recipe], days: { ...plan.days, [today]: { dinner: own }, [day]: { dinner: own } } }, 'r')
  assert.deepEqual(next.recipes, [])
  assert.equal(flow.startsAgain(next, day, facts), null, 'the only meal of a day was the recipe, and that is no break')
  const { days } = flow.tended(next, day, facts, book).plan
  assert.deepEqual(days[today].dinner, own)
  assert.ok(book.dishes.some(({ id }) => id === days[day].dinner?.dish))
})

test('whoever plans no week has only what they chose, for as long as they like', () => {
  const none = made({ week: false })
  assert.deepEqual(none.days, {})
  const one = flow.placed(none, { day: today, meal: 'dinner' }, { ...plan.days[today].dinner!, mine: true }), later = flow.tended(one, addDays(today, 1), { ...facts, now: '08:00' }, book)
  assert.deepEqual(flow.tended(one, today, facts, book), { plan: one, gaveWay: [] })
  assert.deepEqual(later, { plan: one, gaveWay: [] })
  assert.equal(flow.nextMeal(later.plan, addDays(today, 1), facts), null)
  assert.equal(flow.startsAgain(flow.placed(none, { day: addDays(today, 2), meal: 'dinner' }, plan.days[today].dinner!), today, facts), null, 'a dish for Wednesday is no break until then')
  const stricter = flow.answered(one, { leaveOut: ['gluten', 'milk', 'soy', 'fish', 'egg', 'nuts', 'sesame', 'celery', 'mustard'] }, today, facts, book)
  assert.ok(Object.values(stricter.days).every((day) => !Object.values(day).some((each) => !each.mine)), 'another answer fills nothing')
})

test('a meal that is taken out leaves the others, and its day when it was the last', () => {
  const dish: PlannedDish = { dish: 'ME07', foods: [], way: 'tailored', mine: true }, tomorrow = addDays(today, 1)
  const plan = { ...newPlan(goal), days: { [today]: { lunch: dish, dinner: dish }, [tomorrow]: { lunch: dish } } } as MealPlan
  assert.deepEqual(flow.takenOut(plan, { day: today, meal: 'lunch' }).days, { [today]: { dinner: dish }, [tomorrow]: { lunch: dish } })
  assert.deepEqual(flow.takenOut(plan, { day: tomorrow, meal: 'lunch' }).days, { [today]: { lunch: dish, dinner: dish } })
  assert.deepEqual(flow.takenOut(plan, { day: tomorrow, meal: 'dinner' }).days, plan.days, 'nothing there, nothing changes')
})

test('the whole week comes around what was chosen, and goes again without it', () => {
  const one = flow.placed(made({ week: false }), { day: addDays(today, 1), meal: 'dinner' }, { ...plan.days[today].dinner!, mine: true })
  const whole = flow.answered(one, { week: true }, today, facts, book)
  assert.equal(flow.daysAhead(whole, today).length, 7)
  assert.equal(whole.days[addDays(today, 1)].dinner!.dish, plan.days[today].dinner!.dish)
  assert.deepEqual(flow.answered(whole, { week: false }, today, facts, book).days, one.days)
})

test('a swap is remembered, a food that was taken off counts by itself, and both can come back', () => {
  const spot = { day: today, meal: 'dinner' as const }, old = plan.days[today].dinner!, food = old.foods[0][0]
  const without: PlannedDish = { ...old, foods: old.foods.slice(1), hand: [food] }
  const next = flow.swapped(plan, spot, { ...old, dish: 'mediterranean-0', mine: true })
  assert.deepEqual(next.swaps, [{ day: today, meal: 'dinner', dish: old.dish }])
  assert.deepEqual(flow.placed(plan, spot, { ...old, dish: 'mediterranean-0' }).swaps, [], 'only tonight is no swap')
  const change = (now: MealPlan, at: typeof spot, to: PlannedDish) => flow.placed(flow.remembered(now, at, to, facts, book), at, to)
  const once = change(change(plan, spot, without), spot, without)
  assert.deepEqual(once.swaps, [{ day: today, meal: 'dinner', dish: old.dish, food }], 'the same dinner counts once')
  assert.deepEqual(learnSwaps(once).foods, [])
  const [, kept] = old.foods.map(([key]) => key)
  assert.deepEqual(change(plan, spot, { ...without, hand: [kept] }).swaps, [], 'what "Fit the rest" let go was not swapped away')
  assert.deepEqual(change(plan, spot, { ...without, hand: undefined, instead: { [food]: 'another' } }).swaps.map((swap) => swap.food), [food], 'a replaced food was')
  const other = { day: addDays(today, 1), meal: 'dinner' as const }
  const twice = change({ ...once, days: { ...once.days, [other.day]: { dinner: old } } }, other, without)
  assert.deepEqual(learnSwaps(twice).foods, [food])
  assert.deepEqual(learnSwaps(flow.broughtBack(twice, { food })).foods, [])
  const again = { ...twice, swaps: [...twice.swaps, ...next.swaps, ...next.swaps] }
  assert.deepEqual(learnSwaps(again).dishes, [old.dish])
  assert.deepEqual(learnSwaps(flow.broughtBack(again, { dish: old.dish })), { foods: [food], dishes: [] }, 'bringing back a dish leaves the foods')
})

test('a break has no meals until its last day, and the plan does not fill it', () => {
  const rest = flow.paused(plan, today, 5, facts, book), back = addDays(today, 5)
  assert.equal(flow.startsAgain(rest, today, facts), back)
  assert.deepEqual(flow.daysAhead(rest, today), Array.from({ length: 7 }, (_, i) => addDays(back, i)))
  const later = addDays(today, 2), still = flow.tended(rest, later, facts, book).plan
  assert.equal(flow.startsAgain(still, later, facts), back)
  assert.equal(flow.startsAgain(plan, today, facts), null)
  const isIn = (now: MealPlan, at: number, time = '09:00') => flow.inBreak(now, addDays(today, at), today, { ...facts, now: time })
  assert.deepEqual([0, 1, 4, 5, 6].map((at) => isIn(rest, at)), [true, true, true, false, false])
  assert.deepEqual([isIn(rest, 1, '23:30'), isIn(plan, 0), isIn(plan, 1, '23:30')], [true, false, false], 'late in the evening it is still one')
  const early = flow.resumed(still, later, facts, book)
  assert.deepEqual(flow.daysAhead(early, later).slice(0, 3), [later, addDays(later, 1), addDays(later, 2)])
  assert.deepEqual(early.days[back], rest.days[back])
})

test('a meal the plan leaves to a habit is no break', () => {
  const same = [1, 2, 3, 4, 5].map((back) => ({ ...eaten(addDays(today, -back), 'dinner', [['pasta_dry', 80]]) })), known: PlanFacts = { ...facts, now: '18:00', eaten: same }
  const { dinner: _, ...rest } = plan.days[today], left: MealPlan = { ...plan, days: { ...plan.days, [today]: rest } }
  const evening: MealPlan = { ...left, days: Object.fromEntries(Object.entries(left.days).filter(([day]) => day > today)) }
  assert.equal(flow.startsAgain(evening, today, { ...known, meals: mealsOf('dinner') }), null)
  assert.equal(flow.startsAgain(evening, today, { ...facts, now: '18:00', meals: mealsOf('dinner') }), addDays(today, 1), 'without the habit it is one')
})

test('the list stays the same list for a week, and what was eaten instead opened no pack', () => {
  const list = flow.crossed(flow.crossed(plan, 'egg', today), 'milk', today)
  assert.deepEqual(list.bought, { [today]: ['egg', 'milk'] })
  assert.equal(flow.listStart(list, addDays(today, 2)), today)
  assert.equal(flow.listStart(list, addDays(today, 7)), addDays(today, 7))
  assert.deepEqual(flow.newList(list, addDays(today, 2)).bought, {})
  assert.deepEqual(flow.crossed(flow.crossed(list, 'egg', today), 'milk', today).bought, {})
  const day = addDays(today, 1), [food, grams] = plan.days[day].dinner!.foods[0]
  const need = (from: MealPlan) => shoppingList(from, day, 1, book).find((each) => each.food === food)?.need ?? 0
  const pizza: PlanFacts = { ...facts, eaten: [eaten(day, 'dinner', [['pizza', 400]])] }
  assert.ok(need(plan) - need(flow.forTheShop(plan, pizza, book)) >= grams - 1e-6)
  // What was eaten instead is gone from the cupboard, but nobody buys it afterwards.
  const salmon: PlanFacts = { ...facts, eaten: [eaten(today, 'dinner', [['salmon_raw', 200], [plan.days[today].dinner!.foods[0][0], 70]])] }, dinner = plan.days[today].dinner!.foods[0][0]
  const only = { ...plan, days: { [today]: { dinner: plan.days[today].dinner! } } }
  assert.deepEqual(shoppingList(flow.forTheShop(only, salmon, book, today), today, 1, book).map((each) => [each.food, each.need]), [[book.foods[dinner].buyAs ?? dinner, 70]])
  assert.deepEqual(flow.forTheShop(only, salmon, book, day).days[today].dinner!.foods.map(([key]) => key), ['salmon_raw', dinner], 'a list from tomorrow counts what today opened')
  const guest = { id: 'g', name: '', sex: 'male' as const, kg: 80, goal: 'maintain' as const, level: 'light' }
  const shop = (...guests: Guest[]) => need(flow.forTheShop({ ...plan, answers: { ...plan.answers, guests } }, facts, book))
  assert.ok(shop(guest) > need(plan) + grams * .6)
  assert.equal(shop({ ...guest, onPlate: true }), need(plan), 'picked on a plate once, nobody eats along every evening')
})

test('a changed recipe is weighed again where it stands, and an own recipe goes onto its next meal', () => {
  const recipe = { id: 'r', name: 'Moussaka', serves: 6, meal: 'dinner' as const, foods: [['aubergine', 1200], ['beef_mince_raw', 900], ['potato_raw', 900], ['greek0', 500]] as [string, number][] }
  for (const [food] of recipe.foods) assert.ok(book.foods[food], food)
  const known = flow.withRecipe(plan, recipe, today, facts, book), spot = flow.placeFor(recipe, known, today, facts)!
  assert.deepEqual(spot, { day: today, meal: 'dinner' })
  assert.deepEqual(flow.placeFor(recipe, known, today, { ...facts, now: '23:00' }), { day: addDays(today, 1), meal: 'dinner' })
  const noWeek = { ...known, days: {}, answers: { ...known.answers, week: false } }
  assert.deepEqual(['18:00', '23:00'].map((now) => flow.placeFor(recipe, noWeek, today, { ...facts, now })?.day), [today, addDays(today, 1)], 'without a week it is the next dinner')
  assert.equal(flow.placeFor({ ...recipe, meal: 'post_workout' }, noWeek, today, facts), null, 'nobody asked for that meal')
  const mine = alternatives(known, spot.day, spot.meal, facts, book).find(({ planned }) => planned.dish === 'own:r')!
  assert.ok(Math.abs(mine.totals.kcal / goalOf(spot.day, spot.meal, facts).kcal - 1) < .25)
  const cooked = flow.swapped(known, spot, mine.planned), less = { ...recipe, foods: recipe.foods.slice(0, 3) }
  const next = flow.withRecipe(cooked, less, today, facts, book)
  assert.deepEqual(next.days[today].dinner!.foods.map(([food]) => food).filter((food) => food === 'greek0'), [])
  assert.deepEqual(next.days[addDays(today, 1)], cooked.days[addDays(today, 1)])
  const byHand = { ...mine.planned, foods: mine.planned.foods.map(([key, grams]): [string, number] => [key, key === 'potato_raw' ? 210 : grams]), hand: ['potato_raw', 'greek0'] }
  const again = flow.withRecipe(flow.swapped(known, spot, byHand), less, today, facts, book).days[today].dinner!
  assert.deepEqual([again.foods.find(([key]) => key === 'potato_raw')?.[1], again.hand], [210, ['potato_raw']], 'grams set by hand stay for what is still in it')
})

test('a food that stood for another leaves with it when the recipe changes, and stays while the recipe still has the other', () => {
  const pasta: [string, number][] = [['pasta_dry', 200], ['chicken_breast_raw', 300]], recipe = { id: 'r', name: 'Sunday pasta', serves: 2, meal: 'dinner' as const, foods: pasta }
  const tofu: PlannedDish = { dish: 'own:r', foods: [['pasta_dry', 90], ['tofu', 180]], way: 'tailored', mine: true, instead: { chicken_breast_raw: 'tofu' }, hand: ['pasta_dry', 'tofu'] }
  const after = (foods: [string, number][]) => {
    const { instead, hand, foods: now } = flow.withRecipe({ ...plan, recipes: [recipe], days: { ...plan.days, [today]: { dinner: tofu } } }, { ...recipe, foods }, today, facts, book).days[today].dinner!
    return { instead, hand, grams: ['pasta_dry', 'chicken_breast_raw', 'tofu'].map((food) => now.find(([key]) => key === food)?.[1]) }
  }
  assert.deepEqual(after([...pasta, ['tomato', 300]]), { instead: { chicken_breast_raw: 'tofu' }, hand: ['pasta_dry', 'tofu'], grams: [90, undefined, 180] })
  assert.deepEqual(after([pasta[0], ['chickpeas_tin', 240]]), { instead: undefined, hand: ['pasta_dry'], grams: [90, undefined, undefined] }, 'no chicken, so nothing stands for it')
  assert.deepEqual(after([pasta[0], ['tofu', 300]]), { instead: undefined, hand: ['pasta_dry', 'tofu'], grams: [90, undefined, 180] }, 'the recipe has its own tofu now')
})

test('a line nobody found a food for keeps a recipe from whoever leaves something out, and from nobody else', () => {
  const recipe = { id: 'r', name: 'Beans', serves: 2, meal: 'dinner' as const, foods: [['chickpeas_tin', 240], ['tomato', 300]] as [string, number][], unknown: ['6 tbsp satay sauce'] }
  for (const [answers, isOffered] of [[{}, true], [{ leaveOut: ['milk'] }, false], [{ diet: 'vegan' }, false], [{ diet: 'no_pork' }, false]] as [Partial<PlanAnswers>, boolean][]) {
    const mine = flow.withRecipe(made(answers), recipe, today, facts, book), offers = (known: MealPlan) => alternatives(known, today, 'dinner', facts, book).some(({ planned }) => planned.dish === 'own:r')
    assert.equal(offers(mine), isOffered, JSON.stringify(answers))
    assert.equal(flow.lineInTheWay(recipe, mine.answers, book), isOffered ? undefined : '6 tbsp satay sauce')
    assert.equal(offers(flow.withRecipe(mine, { ...recipe, unknown: undefined }, today, facts, book)), true, 'found or left out, it is a recipe like every other')
  }
})

test('a pot names the meal that finishes it, and an overnight dish asks for something tonight', () => {
  const cooked: PlannedDish = { dish: 'stew', foods: [['beans', 100]], way: 'tailored' }, day = addDays(today, 1)
  const pot = { ...plan, days: { [today]: { dinner: cooked }, [day]: { lunch: { ...cooked, from: today } } } }
  assert.deepEqual(flow.againOn(pot, { day: today, meal: 'dinner' }), { day, meal: 'lunch' })
  assert.equal(flow.againOn(pot, { day, meal: 'lunch' }), null)
  assert.equal(flow.minutesOf(pot.days[day].lunch!, pot, book), 2)
  const soaks = book.dishes.find((dish) => dish.ahead && book.steps[dish.id]?.some(([action, foods]) => action === 'soak_overnight' && foods.length))!
  const evening = (planned: Partial<PlannedDish>) => flow.aheadOf({ ...plan, days: { [day]: { dinner: { ...cooked, dish: soaks.id, foods: soaks.foods, ...planned } } } }, today, facts, book), tonight = evening({})
  assert.deepEqual([tonight[0].what, tonight[0].dish, tonight[0].foods.length > 0], ['soak', soaks.id, true])
  assert.deepEqual(evening({ from: today }), [])
  const [beans] = tonight[0].foods, tinned = soaks.foods.map(([key, grams]): [string, number] => [key === beans ? 'chickpeas_tin' : key, grams])
  assert.deepEqual(evening({ foods: tinned, instead: { [beans]: 'chickpeas_tin' } }).flatMap(({ foods }) => foods), tonight[0].foods.slice(1), 'nobody soaks a tin')
  const dry = Object.keys(book.foods).find((key) => book.foods[key].state === 'dry' && key !== beans && !soaks.foods.some(([on]) => on === key))!
  assert.deepEqual(evening({ foods: soaks.foods.map(([key, grams]): [string, number] => [key === beans ? dry : key, grams]), instead: { [beans]: dry } })[0].foods[0], dry, 'other dry beans need the water too')
  assert.deepEqual(evening({ foods: soaks.foods.filter(([key]) => key !== beans), hand: [beans] }).flatMap(({ foods }) => foods), tonight[0].foods.slice(1), 'nor what was taken off')
})

test('someone who only plans dinner hears that it is half the day', () => {
  assert.equal(flow.halfADay({ ...facts, meals: mealsOf('dinner') }), 'dinner')
  assert.equal(flow.halfADay({ ...facts, meals: mealsOf('dinner', 'snack') }), 'dinner')
  assert.equal(flow.halfADay({ ...facts, meals: mealsOf('lunch', 'dinner') }), undefined)
  assert.equal(flow.halfADay(facts), undefined)
})

test('the pot is for everybody who eats from it', () => {
  const dinner: PlannedDish = { dish: 'PU072', foods: [['rice_dry', 80], ['egg', 55], ['greek2', 100]], sides: ['greek2'], way: 'tailored' }, spot = { day: today, meal: 'dinner' } as const
  const plan: MealPlan = { ...newPlan(goal, { stop: 1 }) as MealPlan, days: { [today]: { dinner } } }, pot = (now: MealPlan) => flow.potOf(now, spot, dinner, facts, book)
  assert.deepEqual(pot(plan), { pot: dinner, plates: 1 })

  const later = { ...plan, days: { ...plan.days, [addDays(today, 2)]: { lunch: { ...dinner, from: today, foods: [...dinner.foods, ['bread_whole', 60]], sides: ['greek2', 'bread_whole'] } } } } as MealPlan
  assert.deepEqual(pot(later), { pot: { ...dinner, foods: [['rice_dry', 160], ['egg', 110], ['greek2', 100]] }, plates: 2 }, 'the yoghurt and the bread beside it are not cooked')

  const guest: Guest = { id: 'g', name: '', sex: 'male', kg: 85, goal: 'maintain', level: 'moderate' }, both = { ...plan, answers: { ...plan.answers, guests: [guest] } }
  const { pot: { foods: [[, rice], [, egg], [, yoghurt]] }, plates } = pot(both)
  assert.equal(plates, 2)
  assert.ok(rice > 160 && yoghurt > 200, `someone of 85 kg eats more than this person: ${rice} g rice`)
  assert.equal(egg % book.foods.egg.unitGrams!, 0, 'nobody boils half an egg')
  assert.equal(pot({ ...later, answers: both.answers }).plates, 3)
  assert.equal(flow.potOf(both, { day: today, meal: 'lunch' }, dinner, facts, book).plates, 1, 'guests eat dinner')
  assert.equal(flow.potOf(both, spot, { ...dinner, dish: 'US132' }, facts, book).plates, 1, 'another dish than the planned one is for one')
})
