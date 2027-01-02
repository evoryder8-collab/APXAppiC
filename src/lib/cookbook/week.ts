import { mayEat } from './eater.ts'
import { aroundTraining, goalOf, inTime, mealShare, stillToCome, type PlanFacts } from './goal.ts'
import { habit } from './learn.ts'
import { brokenWeek, helpsFor, isMain, type GaveWay } from './limits.ts'
import { sameJSON } from './mergePlan.ts'
import { addDays, daysBetween, dice, inOrder } from './numbers.ts'
import { changedDish, takenOff, totals } from './plate.ts'
import { besideBoxes, boxDays, laid, prepDays } from './prep.ts'
import { findWeek, lift, type Week } from './search.ts'
import { openShelf, type Slot, type Want } from './shelf.ts'
import { MEALS, openPacks, potted, takeFrom, type Stock } from './shopping.ts'
import { intoPlan, kindOf, kitchensAround, setTable, weighAgain, type Table } from './table.ts'
import { cookedAt } from './tools.ts'
import type { Cookbook, CookbookDish, Goal, MealPlan, PlanMeal, PlannedDish, PlanReason, Stop } from './types'

/** Fills the empty meals of a plan. First every promising dish is weighed for its meal, then the days are put together from
 * those plates, so the limits are checked on the grams that are really on the table. */

const WARM_UP = 2 // minutes to warm and plate yesterday's portion

/** Hands-on minutes of a day. A pot that is eaten twice counts once. */
export function dayMinutes(plan: MealPlan, day: string, book: Cookbook): number {
  return MEALS.reduce((sum, meal) => {
    const planned = plan.days[day]?.[meal]
    if (!planned) return sum
    return sum + (planned.from ? WARM_UP : cookedAt(planned.dish, plan, book)?.work ?? 0)
  }, 0)
}

/** Removes what nobody touched from this day on, so that `fillPlan` can fill it with new answers. */
export function clearPlan(plan: MealPlan, from: string): MealPlan {
  const days: MealPlan['days'] = {}
  for (const day of Object.keys(plan.days).sort(inOrder)) {
    const kept: MealPlan['days'][string] = {}
    for (const meal of MEALS) {
      const planned = plan.days[day][meal]
      if (planned && (day < from || planned.mine || planned.hand?.length)) kept[meal] = planned
    }
    if (Object.keys(kept).length) days[day] = kept
  }
  return { ...plan, days }
}

const clearlyMoved = (a: Goal, b: Goal) =>
  Math.abs(a.kcal - b.kcal) > b.kcal * 0.05 || Math.abs(a.protein - b.protein) > b.protein * 0.05

/** The stops a meal is cooked at on the days of a week. */
function cooking(stop: Stop, meal: PlanMeal, isDinner: boolean, days: number, roll: (sides: number) => number): Stop[][] {
  const spread = (cooked: number) => { // the days without cooking lie apart, and never on the first day
    const off = new Set<number>()
    for (let i = 0, at = 1 + roll(2); i < 7 - cooked; i++, at += 3) off.add(at)
    return off
  }
  if (isDinner) return Array.from({ length: days }, () => [stop])
  if (meal === 'lunch' && stop >= 2) {
    const off = spread(stop === 2 ? 5 : 6)
    return Array.from({ length: days }, (_, i) => off.has(i) ? [0] : stop === 2 ? [1] : [1, 2])
  }
  if (meal === 'breakfast' && stop === 3) {
    const first = roll(2)
    return Array.from({ length: days }, (_, i) => i >= first && (i - first) % 2 === 0 && (i - first) / 2 < 3 ? [1] : [0])
  }
  return Array.from({ length: days }, () => [0])
}

/** The first kitchen counts most: of two it cooks two days in three, of more than two every other day. */
const kitchenAt = (turn: number, chosen: number): number =>
  chosen < 2 ? 0 : chosen === 2 ? Number(turn % 3 === 1) : turn % 2 === 0 ? 0 : 1 + (turn - 1) / 2 % (chosen - 1)

export type Filled = { plan: MealPlan; gaveWay: GaveWay[] }

/** With `week` off nothing is filled: what is there follows the target, and what must not stay goes. */
export function fillPlan(plan: MealPlan, from: string, days: number, facts: PlanFacts, book: Cookbook): Filled {
  const moved = clearlyMoved(facts.goal, plan.madeFor)
  let now: MealPlan = withoutLost({ ...withoutBoxed(plan, from, facts, book), madeFor: moved || !Object.keys(plan.days).length ? facts.goal : plan.madeFor }, from, facts, book)
  if (moved) now = weighAnew(now, from, facts, book)
  if (plan.answers.week === false) return { plan: now, gaveWay: [] }
  const gaveWay: GaveWay[] = [], boxes = boxDays(now, from, facts, book)
  for (let start = 0; start < days; start += 7) {
    const filled = fillWeek(now, addDays(from, start), Math.min(7, days - start), start === 0, boxes, facts, book)
    now = filled.plan
    gaveWay.push(...filled.gaveWay)
  }
  return { plan: now, gaveWay }
}

/** Without the dishes the plan thought of for meals that have a box by now. */
function withoutBoxed(plan: MealPlan, from: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const days = { ...plan.days }
  for (const { day, meal } of prepDays(plan, from, facts, book)) if (days[day]?.[meal]) { const { [meal]: _gone, ...others } = days[day]; days[day] = others }
  return { ...plan, days }
}

/** What the person changed on the recipe itself goes for everyone who eats from the pot. What lies next to it does not. */
function potOf(planned: PlannedDish, dish: CookbookDish): Pick<PlannedDish, 'hand' | 'instead'> {
  const isIn = (food: string) => dish.foods.some(([key]) => key === food) || !!dish.instead?.[food]
  const instead = Object.fromEntries(Object.entries(planned.instead ?? {}).filter(([old]) => isIn(old)))
  const hand = takenOff(planned).filter((food) => isIn(food) || Object.values(instead).includes(food))
  return { ...(hand.length && { hand }), ...(Object.keys(instead).length && { instead }) }
}

/** The second half of a pot has in it what the pot has. Grams set by hand stay. */
function likePot(planned: PlannedDish, first: PlannedDish, dish: CookbookDish, goal: Goal, table: Table): PlannedDish {
  const pot = potOf(first, dish)
  if (sameJSON(pot, potOf(planned, dish))) return planned
  const { instead: _instead, hand: set = [], ...rest } = planned, off = pot.hand ?? []
  const foods = planned.foods.filter(([key]) => !off.includes(key) && !pot.instead?.[key])
  const hand = [...set.filter((key) => foods.some(([each]) => each === key)), ...off]
  return weighAgain({ ...rest, foods, ...(pot.instead && { instead: pot.instead }), ...(hand.length && { hand }) }, goal, null, table)
}

/** Takes out what must not stay: a dish the cookbook no longer has, one that holds something the person now leaves out, one
 * nobody touched with a food that was hidden since, and the second half of a pot that is no longer cooked. A food nobody knows
 * stays only while the person eats everything. A dish they chose stays when only what lies next to it is wrong. */
function withoutLost(plan: MealPlan, from: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const table = setTable(plan, facts, book), days = { ...plan.days }, none = new Set<string>()
  const eatsAll = plan.answers.diet === 'everything' && !plan.answers.leaveOut.length
  for (const day of Object.keys(days).filter((day) => day >= from).sort(inOrder)) {
    const kept: MealPlan['days'][string] = {}
    for (const meal of MEALS) {
      const planned = days[day][meal], dish = planned && table.dish(planned.dish)
      if (!planned || !dish) continue
      const pot = planned.from ? MEALS.map((each) => days[planned.from!]?.[each]).find((each) => each?.dish === planned.dish) : undefined
      if (planned.from && !pot) continue
      const isChosen = planned.mine || planned.hand
      const eats = (foods: PlannedDish['foods']) =>
        mayEat({ ...dish, foods: eatsAll ? foods.filter(([key]) => book.foods[key]) : foods }, plan.answers, isChosen ? none : table.hidden, book)
      let stays = planned
      if (!eats(planned.foods)) {
        const { sides = [] } = planned, foods = planned.foods.filter(([key]) => !sides.includes(key))
        if (!isChosen || !eats(foods)) continue
        stays = weighAgain({ ...planned, foods }, goalOf(day, meal, facts), null, table)
        if (!eats(stays.foods)) continue
      }
      const follows = pot && !planned.mine && (day > from || stillToCome(day, meal, facts))
      kept[meal] = follows ? likePot(stays, pot, dish, goalOf(day, meal, facts), table) : stays
    }
    days[day] = kept
  }
  return { ...plan, days }
}

/** The target moved: the dishes stay, their grams follow. */
function weighAnew(plan: MealPlan, from: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const table = setTable(plan, facts, book), days = { ...plan.days }
  for (const day of Object.keys(days).filter((day) => day >= from)) {
    days[day] = { ...days[day] }
    for (const { meal } of facts.meals) {
      const planned = days[day][meal]
      if (planned && (day > from || stillToCome(day, meal, facts))) days[day][meal] = weighAgain(planned, goalOf(day, meal, facts), { kind: 'goal_moved' }, table)
    }
  }
  return { ...plan, days }
}

/** What a box has too much or too little, the empty meals of that day make up for, each as much as it is of them. */
function besideBox({ day, goal }: Slot, wants: readonly Want[], all: MealPlan, facts: PlanFacts, book: Cookbook): Goal {
  const boxes = MEALS.flatMap((meal) => { const planned = all.days[day]?.[meal]; return planned?.box ? [{ aim: goalOf(day, meal, facts), is: totals(planned.foods, book) }] : [] })
  if (!boxes.length) return goal
  const part = goal.kcal / wants.reduce((sum, { slot }) => slot.day === day ? sum + goalOf(day, slot.meal, facts).kcal : sum, 0)
  const next = (key: keyof Goal) => Math.max(goal[key] / 2, goal[key] + part * boxes.reduce((sum, { aim, is }) => sum + aim[key] - is[key], 0))
  return { kcal: next('kcal'), protein: next('protein'), carbs: next('carbs'), fat: next('fat') }
}

function fillWeek(plan: MealPlan, first: string, days: number, today: boolean, boxes: MealPlan['days'], facts: PlanFacts, book: Cookbook): Filled {
  const table = setTable(plan, facts, book), { answers } = plan, enabled = inTime(facts).map((each) => each.meal)
  const last = addDays(first, days - 1), roll = dice(plan.seed + 7919 * daysBetween('2026-01-01', first))
  const [chosen, region] = kitchensAround(answers, book), shelf = openShelf(table, first, roll)

  // The seven days up to the last one: the limits of a week also count what was planned before.
  const slots: Slot[] = [], slotAt = new Map<string, number>()
  const plans = new Map(enabled.map((meal) => [meal, cooking(answers.stop, meal, meal === 'dinner' || (meal === 'post_workout' && !enabled.includes('dinner')), days, roll)]))
  const wants: Want[] = [], all = laid(plan, boxes), eaten = besideBoxes(plan, facts.eaten ?? [])
  const turn = roll(6)
  for (let i = -6; i < days; i++) {
    const day = addDays(first, i)
    if (daysBetween(day, last) > 6) continue
    for (const meal of MEALS) {
      if (!enabled.includes(meal)) continue
      const planned = all.days[day]?.[meal], main = isMain(meal, enabled), goal = goalOf(day, meal, facts)
      const slot: Slot = {
        day, meal, goal, main, light: !main || meal === 'breakfast', share: mealShare(meal, enabled), options: [],
        wanted: kitchenAt(turn + 2 * i + 12 + Number(meal === 'dinner'), chosen.length),
      }
      if (planned) {
        const dish = table.dish(planned.dish)
        if (!dish) continue
        slot.kept = shelf.option(changedDish(dish, { foods: planned.foods, ...potOf(planned, dish) }, book), { foods: planned.foods, sides: planned.sides ?? [], totals: totals(planned.foods, book), hit: 0, learned: [] }, goal, 0, false)
        if (planned.box) slot.kept.packs = [] // opened on the day of the pot
      } else {
        if (i < 0 || (today && i === 0 && !stillToCome(day, meal, facts)) || habit(eaten, meal)) continue
        const stops = plans.get(meal)![i]
        wants.push({ slot, stops, kind: kindOf(meal, enabled) })
        const pot = slotAt.get(`${addDays(day, -1)}|dinner`)
        // Yesterday may have been cooked before the person left something out.
        const cooked = pot === undefined ? undefined : slots[pot].kept
        const mayFinish = !cooked || mayEat({ ...cooked.dish, foods: [...cooked.dish.foods, ...cooked.plate.foods] }, answers, table.hidden, book)
        if (meal === 'lunch' && answers.stop > 0 && stops[0] === 0 && pot !== undefined && mayFinish) slot.pot = pot
      }
      const at = slots.push(slot) - 1
      if (!planned?.box) slotAt.set(`${day}|${meal}`, at) // a box is no pot that is left for tomorrow
    }
  }

  for (const { slot } of wants) slot.goal = besideBox(slot, wants, all, facts, book)

  let thin = shelf.stock(wants, days, false), week = findWeek(slots, shelf, first, table, roll)
  if (region.length && broken(filled(week)).length) { // the person's own kitchens cannot hold every limit, so the region helps out
    thin = shelf.stock(wants, days, true) || thin
    const wide = findWeek(slots, shelf, first, table, roll)
    if (wide.cost < week.cost) week = wide
  }
  lift(slots, week, table)

  function filled({ served, again }: Week): MealPlan {
    const next: MealPlan['days'] = { ...plan.days }
    const told = new Set<string>()
    slots.forEach((slot, i) => {
      const now = served[i]
      if (slot.kept || !now) return
      const { dish, plate } = now, why: PlanReason[] = [], from = again[i] ? slots[slot.pot!].day : undefined
      if (from) why.push({ kind: 'cook_twice', day: from })
      if (!now.home.includes(true) || (thin && !now.home[0])) why.push({ kind: 'second_kitchen', kitchen: dish.kitchen })
      const { before, after } = aroundTraining(slot.day, facts)
      if (before && after && slot.meal === before) why.push({ kind: 'training_day', part: 'before' })
      if (before && after && slot.meal === after) why.push({ kind: 'training_day', part: 'after' })
      for (const food of plate.learned) why.push({ kind: 'your_hand', food })
      if (now.less) why.push({ kind: 'less_salt' })
      for (const food of table.away) if (!told.has(food)) { told.add(food); why.push({ kind: 'swapped_away', food }) }
      next[slot.day] = {
        ...next[slot.day],
        [slot.meal]: { ...intoPlan(dish, plate, answers.way, why, table), ...(from && { from }) },
      }
    })
    return { ...plan, days: withLeftovers(next, first, last, plan, book) }
  }
  function broken(of: MealPlan): GaveWay[] {
    return brokenWeek(laid(of, boxes), last, facts, book).filter(({ day }) => !day || day >= first)
  }

  const done = filled(week), gaveWay = broken(done)
  for (const meal of enabled) {
    const missing = wants.filter(({ slot }) => slot.meal === meal && !done.days[slot.day]?.[meal])
    if (missing.length) gaveWay.push({ limit: 'no_dish', day: missing[0].slot.day, meal, is: 0, aim: missing.length, helps: helpsFor('no_dish', plan, facts) })
  }
  const mains = slots.flatMap((slot, i) => !slot.kept && slot.main && !slot.light && !week.again[i] && week.served[i] ? [week.served[i]!.no] : [])
  const different = new Set(mains).size
  if (thin && different < mains.length) gaveWay.push({ limit: 'variety', is: different, aim: mains.length, helps: helpsFor('variety', plan, facts) })
  return { plan: done, gaveWay }
}

/** Says where a dish uses up what an earlier day left open. */
function withLeftovers(days: MealPlan['days'], first: string, last: string, plan: MealPlan, book: Cookbook): MealPlan['days'] {
  const next = { ...days }, stock: Stock = new Map(openPacks(plan, first, book).map((each) => [each.food, each]))
  for (let day = first; day <= last; day = addDays(day, 1)) {
    for (const meal of MEALS) {
      const planned = next[day]?.[meal]
      if (!planned || planned.from) continue
      let most: { food: string; grams: number; day: string } | null = null, part = 0.2 // a fifth of a pack is worth a word
      for (const [food, grams] of planned.foods) {
        const pack = book.foods[food]?.pack, left = pack && takeFrom(stock, food, grams, day, pack)
        const same = left && MEALS.some((each) => next[left.day]?.[each]?.dish === planned.dish) // its own yoghurt, no news
        if (left && !same && left.grams / pack.grams >= part) { most = left; part = left.grams / pack.grams }
      }
      if (most && !plan.days[day]?.[meal]) next[day] = { ...next[day], [meal]: { ...planned, why: [{ kind: 'leftover', ...most }, ...planned.why ?? []] } }
    }
    for (const [food, grams] of potted(plan, day)) if (book.foods[food]?.pack) takeFrom(stock, food, grams, day, book.foods[food].pack)
  }
  return next
}
