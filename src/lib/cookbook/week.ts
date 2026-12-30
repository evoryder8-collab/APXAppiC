import { mayEat } from './eater.ts'
import { aroundTraining, dayGoal, goalOf, inTime, mealShare, stillToCome, type PlanFacts } from './goal.ts'
import { habit } from './learn.ts'
import { brokenWeek, countPlate, helpsFor, isMain, LIMITS, type Count, type GaveWay } from './limits.ts'
import { addDays, daysBetween, dice, inOrder } from './numbers.ts'
import { lessSalt, miss, servePlate, totals, type Amount, type Plate } from './plate.ts'
import { MEALS, openPacks, takeFrom, type Stock } from './shopping.ts'
import { kindOf, kitchensAround, setTable, simpler, suits, weighAgain, type Kind, type Table } from './table.ts'
import type { Cookbook, CookbookDish, Goal, MealPlan, PlanMeal, PlanReason, Stop } from './types'

/** Fills the empty meals of a plan. First every promising dish is weighed for its meal, then the days are put together from
 * those plates, so the limits are checked on the grams that are really on the table. */

/** One plate that could stand in a slot. */
type Option = {
  dish: CookbookDish; plate: Plate & { learned: string[] }; count: Count; less: boolean
  /** Zero for a kitchen the person chose, more for one the plan had to borrow from. */
  far: number
  /** Which of the chosen kitchens it belongs to. */
  home: readonly boolean[]
  cost: number; packs: { food: number; grams: number }[]; hero: string; no: number
}
type Slot = {
  day: string; meal: PlanMeal; goal: Goal; share: number; main: boolean; light: boolean
  /** Empty for a meal that was there before. */
  options: readonly Option[]
  kept?: Option
  /** The slot whose pot may be eaten again here. */
  pot?: number
  wanted: number
}

const WARM_UP = 2 // minutes to warm and plate yesterday's portion
const POT_TWICE = 3 // at most so many lunches of a week are yesterday's dinner
const AGAIN = -1

/** A dish keeps two days, one with rice, and nothing that is eaten raw keeps at all. */
export function keeps(dish: CookbookDish, book: Pick<Cookbook, 'foods'>): number {
  if (dish.raw || dish.serves < 2 || dish.stop === 0) return 0
  return dish.foods.some(([key]) => book.foods[key]?.family === 'rice') ? 1 : 2
}

/** Hands-on minutes of a day. A pot that is eaten twice counts once. */
export function dayMinutes(plan: MealPlan, day: string, book: Cookbook): number {
  return MEALS.reduce((sum, meal) => {
    const planned = plan.days[day]?.[meal]
    if (!planned) return sum
    return sum + (planned.from ? WARM_UP : book.dishes.find(({ id }) => id === planned.dish)?.work ?? 0)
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

const goalKey = (goal: Goal) => `${goal.kcal}|${goal.protein}|${goal.carbs}|${goal.fat}`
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

export function fillPlan(plan: MealPlan, from: string, days: number, facts: PlanFacts, book: Cookbook): Filled {
  const moved = clearlyMoved(facts.goal, plan.madeFor)
  let now: MealPlan = withoutLost({ ...plan, madeFor: moved || !Object.keys(plan.days).length ? facts.goal : plan.madeFor }, from, book)
  if (moved) now = weighAnew(now, from, facts, book)
  const gaveWay: GaveWay[] = []
  for (let start = 0; start < days; start += 7) {
    const filled = fillWeek(now, addDays(from, start), Math.min(7, days - start), start === 0, facts, book)
    now = filled.plan
    gaveWay.push(...filled.gaveWay)
  }
  return { plan: now, gaveWay }
}

/** Takes out what must not stay: a dish the cookbook no longer has, one that holds something the person now leaves out, and
 * the second half of a pot that is no longer cooked. */
function withoutLost(plan: MealPlan, from: string, book: Cookbook): MealPlan {
  const table = setTable(plan, { goal: plan.madeFor, lowest: 0, meals: [] }, book), days = { ...plan.days }
  for (const day of Object.keys(days).filter((day) => day >= from).sort(inOrder)) {
    const kept: MealPlan['days'][string] = {}
    for (const meal of MEALS) {
      const planned = days[day][meal], dish = planned && table.dish(planned.dish)
      if (!planned || !dish || !mayEat(dish, plan.answers, new Set(), book)) continue
      if (planned.from && !MEALS.some((each) => days[planned.from!]?.[each]?.dish === planned.dish)) continue
      const known = planned.foods.every(([key]) => !book.foods[key] || mayEat({ ...dish, foods: [[key, 1]] }, plan.answers, new Set(), book))
      if (known) kept[meal] = planned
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

type Shelf = { chosen: string[]; region: string[]; others: string[]; table: Table }

/** The dishes worth weighing: the person's kitchens at this stop, and only when they are too few the region, simpler dishes
 * and the other kitchens. The plain recipe already tells which ones are promising. */
function* promising(kind: Kind, stops: readonly Stop[], goal: Goal, shelf: Shelf): Generator<{ far: number; dishes: CookbookDish[] }> {
  const { chosen, region, others, table } = shelf, below = simpler(stops[0])
  const best = (kitchens: readonly string[], at: readonly Stop[], most: number) => table.offered
    .filter((dish) => suits(dish, kind) && at.includes(dish.stop) && kitchens.some((kitchen) => table.isOf(dish, kitchen)))
    .map((dish) => ({ dish, away: miss(servePlate(dish, goal, { way: 'original', sides: [], book: table.book }).totals, goal) }))
    .sort((a, b) => a.away - b.away || inOrder(a.dish.id, b.dish.id)).slice(0, most).map(({ dish }) => dish)
  const each = (at: readonly Stop[], first: number, rest: number) => chosen.flatMap((kitchen, i) => best([kitchen], at, i ? rest : first))
  yield { far: 0, dishes: each(stops, 28, 14) }
  yield { far: 0.6, dishes: best(region, stops, 16) }
  yield { far: 0.7, dishes: each(below, 12, 8) }
  yield { far: 1.3, dishes: best(region, below, 12) }
  yield { far: 1.8, dishes: best(others, stops, 24) }
  yield { far: 2.2, dishes: best(others, below, 16) }
}

const SHUFFLES = 16
const HARD = 6, STEEP = 60 // of a broken limit, and per hundred percent it is broken by
/** What nobody can reach, a whole day in one meal, must not cost the person the food they love. */
const FAR_OFF = 0.12, FLAT = 8

function fillWeek(plan: MealPlan, first: string, days: number, today: boolean, facts: PlanFacts, book: Cookbook): Filled {
  const table = setTable(plan, facts, book), { answers } = plan, enabled = inTime(facts).map((each) => each.meal)
  const last = addDays(first, days - 1), roll = dice(plan.seed + 7919 * daysBetween('2026-01-01', first))
  const [chosen, region, others] = kitchensAround(answers, book)

  const numbers = new Map<string, number>(), numberOf = (id: string) => numbers.get(id) ?? numbers.set(id, numbers.size).size - 1
  const packed: { food: string; grams: number; days: number }[] = [], packAt = new Map<string, number>()
  const packOf = (food: string): number | undefined => {
    const pack = book.foods[food]?.pack
    if (!pack) return undefined
    if (!packAt.has(food)) { packAt.set(food, packed.length); packed.push({ food, ...pack }) }
    return packAt.get(food)
  }
  const recent = new Map<string, number>() // what the two weeks before had costs more, and last week costs most
  for (let i = 14; i >= 1; i--) for (const meal of MEALS) {
    const dish = plan.days[addDays(first, -i)]?.[meal]?.dish
    if (dish) recent.set(dish, i > 7 ? 0.2 : 0.45)
  }
  const option = (dish: CookbookDish, plate: Option['plate'], goal: Goal, far: number, less: boolean): Option => {
    let hero = '', most = 0
    for (const [key, grams] of plate.foods) {
      const protein = (book.foods[key]?.protein ?? 0) * grams
      if (protein > most) { hero = key; most = protein }
    }
    const swappedOnce = plan.swaps.some((swap) => !swap.food && swap.dish === dish.id)
    return {
      dish, plate, less, far, hero, count: countPlate(plate.foods, book), no: numberOf(dish.id),
      home: chosen.map((kitchen) => table.isOf(dish, kitchen)),
      packs: plate.foods.flatMap(([key, grams]) => { const food = packOf(key); return food === undefined ? [] : [{ food, grams }] }),
      cost: 0.5 * Math.min(1, miss(plate.totals, goal)) + [0, 0.12, 1][plate.hit] + far + (less ? 0.12 : 0) - (dish.photo ? 0.05 : 0)
        + (recent.get(dish.id) ?? 0) + (swappedOnce ? 0.6 : 0) + (answers.stop < 2 ? 0.02 * dish.work : 0),
    }
  }

  const weighed = new Map<string, Option['plate']>()
  const weigh = (dish: CookbookDish, goal: Goal) => {
    const key = `${dish.id}|${goalKey(goal)}`
    if (!weighed.has(key)) weighed.set(key, table.serve(dish, goal))
    return weighed.get(key)!
  }

  // The seven days up to the last one: the limits of a week also count what was planned before.
  const slots: Slot[] = [], slotAt = new Map<string, number>()
  const plans = new Map(enabled.map((meal) => [meal, cooking(answers.stop, meal, meal === 'dinner' || (meal === 'post_workout' && !enabled.includes('dinner')), days, roll)]))
  const wants: { slot: Slot; kind: Kind; stops: Stop[] }[] = []
  const turn = roll(6)
  for (let i = -6; i < days; i++) {
    const day = addDays(first, i)
    if (daysBetween(day, last) > 6) continue
    for (const meal of MEALS) {
      if (!enabled.includes(meal)) continue
      const planned = plan.days[day]?.[meal], main = isMain(meal, enabled), goal = goalOf(day, meal, facts)
      const slot: Slot = {
        day, meal, goal, main, light: !main || meal === 'breakfast', share: mealShare(meal, enabled), options: [],
        wanted: kitchenAt(turn + 2 * i + 12 + Number(meal === 'dinner'), chosen.length),
      }
      if (planned) {
        const dish = table.dish(planned.dish)
        if (!dish) continue
        slot.kept = option(dish, { foods: planned.foods, sides: planned.sides ?? [], totals: totals(planned.foods, book), hit: 0, learned: [] }, goal, 0, false)
      } else {
        if (i < 0 || (today && i === 0 && !stillToCome(day, meal, facts)) || habit(facts.eaten ?? [], meal)) continue
        const stops = plans.get(meal)![i]
        wants.push({ slot, stops, kind: kindOf(meal, enabled) })
        const pot = slotAt.get(`${addDays(day, -1)}|dinner`)
        if (meal === 'lunch' && answers.stop > 0 && stops[0] === 0 && pot !== undefined) slot.pot = pot
      }
      slotAt.set(`${day}|${meal}`, slots.push(slot) - 1)
    }
  }

  let thin = false
  /** Puts the plates on the shelf that each empty meal can choose from. */
  const stock = (wide: boolean) => {
    const pools = new Map<string, Option[]>()
    for (const { slot, kind, stops } of wants) {
      const same = `${kind}|${stops.join()}`, key = `${same}|${goalKey(slot.goal)}`
      if (!pools.has(key)) {
        const need = kind === 'main' ? wants.filter((each) => `${each.kind}|${each.stops.join()}` === same).length : Math.min(3, days)
        const pool: Option[] = []
        let fitting = 0
        for (const { far, dishes } of promising(kind, stops, slot.goal, { chosen, region, others, table })) {
          if (far && fitting >= need && !wide) break
          if (far) thin ||= kind === 'main' && fitting < need
          for (const dish of dishes) {
            if (pool.some((each) => each.dish === dish)) continue
            const plate = weigh(dish, slot.goal), one = option(dish, plate, slot.goal, far, false)
            one.cost += roll(1000) / 4000 + (kind === 'main' && (dish.meal === 'lunch') !== (slot.meal === 'lunch') ? 0.08 : 0)
            pool.push(one)
            if (plate.hit < 2) fitting++
            const less = lessSalt(plate, slot.goal, book)
            if (less) pool.push({ ...option(dish, { ...less, learned: plate.learned }, slot.goal, far, true), cost: one.cost + 0.12 })
          }
        }
        pools.set(key, pool)
      }
      slot.options = pools.get(key)!
    }
  }

  const open = slots.map((_, i) => i).filter((i) => !slots[i].kept)
  const pick = new Array<number>(slots.length).fill(0), laid = new Array<Option | undefined>(slots.length)
  const eatAgain = new Map<number, number>() // the dinner to the lunch that may finish its pot
  for (const i of open) if (slots[i].pot !== undefined) eatAgain.set(slots[i].pot!, i)
  const potAgain = (i: number): Option | undefined => {
    const cooked = laid[slots[i].pot!]
    if (!cooked || !keeps(cooked.dish, book)) return undefined
    const same = goalKey(slots[i].goal) === goalKey(slots[slots[i].pot!].goal)
    return same ? cooked : { ...option(cooked.dish, weigh(cooked.dish, slots[i].goal), slots[i].goal, 0, false), no: cooked.no }
  }
  const lay = (i: number, choice: number) => {
    pick[i] = choice
    laid[i] = slots[i].kept ?? (choice === AGAIN ? potAgain(i) : slots[i].options[choice])
    const lunch = eatAgain.get(i)
    if (lunch !== undefined && pick[lunch] === AGAIN) laid[lunch] = potAgain(lunch)
  }

  const home = openPacks(plan, first, book)
  for (const { food } of home) packOf(food)
  for (const slot of slots) if (slot.kept) lay(slots.indexOf(slot), 0)
  const eatsFish = table.offered.some((dish) => dish.foods.some(([key]) => book.foods[key]?.tags.includes('oily')))
  const dishes = book.dishes.length + plan.recipes.length, foods = Object.keys(book.foods).length
  const uses = new Int32Array(dishes), fresh = new Int32Array(dishes), lastDay = new Int32Array(dishes)
  const left = new Float64Array(foods), opened = new Int32Array(foods)
  const dayNo = slots.map((slot) => daysBetween(first, slot.day))

  /** What a whole week costs. A broken limit weighs more than all wishes together. */
  function price(): number {
    let cost = 0, again = 0, waste = 0
    let salt = 0, saturated = 0, kcalWeek = 0, shareWeek = 0, red = 0, processed = 0, fibreWeek = 0, greensWeek = 0
    let whole = 0, refined = 0, oily = 0, ultra = 0
    const over = (by: number, weight = 1) => { if (by > 1e-9) cost += weight * (HARD + STEEP * Math.min(by, FAR_OFF) + FLAT * Math.max(0, by - FAR_OFF)) }
    uses.fill(0, 0, numbers.size)
    fresh.fill(0, 0, numbers.size)
    left.fill(0, 0, packed.length)
    lastDay.fill(-99, 0, numbers.size)
    for (const each of home) { const at = packAt.get(each.food)!; left[at] = each.grams; opened[at] = daysBetween(first, each.day) }
    for (let i = 0; i < slots.length;) {
      const { day } = slots[i]
      let kcal = 0, protein = 0, fibre = 0, saltDay = 0, sugar = 0, greens = 0, share = 0, hero = ''
      for (; i < slots.length && slots[i].day === day; i++) {
        const slot = slots[i], now = laid[i]
        if (!now) { if (!slot.kept && pick[i] === AGAIN) cost += 50; continue }
        const { count } = now
        kcal += count.kcal; protein += count.protein; fibre += count.fibre; saltDay += count.salt; sugar += count.freeSugar
        greens += count.greens; share += slot.share; saturated += count.saturated; red += count.red; processed += count.processed
        whole += count.whole; refined += count.refined; ultra += count.ultra
        if (count.oily >= 60) oily++
        if (slot.main) {
          over((LIMITS.mealProtein - count.protein) / LIMITS.mealProtein)
          if (hero === now.hero) cost += 0.15
          hero = now.hero
        }
        const times = ++uses[now.no]
        if (lastDay[now.no] === dayNo[i]) cost += HARD // not twice on one day, and a main dish not on the next one either
        else if (!slot.light && !slot.kept && pick[i] !== AGAIN && lastDay[now.no] === dayNo[i] - 1) cost += 0.8
        lastDay[now.no] = dayNo[i]
        if (times > (slot.light ? LIMITS.sameBreakfast : LIMITS.sameDish)) cost += HARD + STEEP / 3
        if (slot.kept) continue
        if (pick[i] === AGAIN) { again++; cost += answers.stop > 1 ? -0.35 : -0.1 } else {
          const before = fresh[now.no]++
          if (before) cost += slot.light ? [0, 0.1, 0.25, 0.6][Math.min(3, before)] : before === 1 ? 0.5 : 1.2
          cost += now.cost + (!now.far && !now.home[slot.wanted] ? 0.3 : 0)
        }
        if (Math.abs(count.kcal - slot.goal.kcal) > slot.goal.kcal * 0.15) cost += 0.1
        for (const { food, grams } of now.packs) {
          const pack = packed[food]
          if (left[food] > 0 && dayNo[i] - opened[food] > pack.days) { waste += left[food] / pack.grams; left[food] = 0 }
          const rest = grams - left[food]
          if (rest > 0) { left[food] = Math.ceil(rest / pack.grams) * pack.grams - rest; opened[food] = dayNo[i] } else left[food] = -rest
        }
      }
      if (!share) continue
      const goal = dayGoal(day, facts), aim = goal.kcal * share, lowest = Math.min(facts.lowest, goal.kcal) * share
      if (kcal < lowest) cost += 3 * (HARD + STEEP * (lowest - kcal) / aim)
      over(Math.abs(kcal - aim) / aim - LIMITS.kcalOff, 3) // before calories, protein gives way
      cost += Math.abs(kcal - aim) / aim
      over((goal.protein * share - protein) / (goal.protein * share))
      over(sugar * 4 / Math.max(1, kcal) - LIMITS.freeSugar)
      if (share >= 0.5) {
        over((LIMITS.fibre * share - fibre) / LIMITS.fibre)
        over((LIMITS.greens * share - greens) / LIMITS.greens)
        over((saltDay - LIMITS.saltDay * share) / LIMITS.saltDay)
      }
      salt += saltDay; kcalWeek += kcal; shareWeek += share; fibreWeek += fibre; greensWeek += greens
    }
    if (!shareWeek) return cost
    if (shareWeek >= 2) {
      over(salt / shareWeek / LIMITS.saltWeek - 1)
      over(saturated * 9 / Math.max(1, kcalWeek) / LIMITS.saturated - 1)
    }
    over(red / LIMITS.redMeat - 1)
    over(processed / LIMITS.processedMeat - 1)
    if (again > POT_TWICE) cost += 5 * (again - POT_TWICE)
    for (let k = 0; k < packed.length; k++) waste += 0.5 * left[k] / packed[k].grams
    // The wishes, the least important first: photo and variety stand above, then whole grain, oily fish and more vegetables.
    const grain = whole + refined
    return cost + 0.12 * waste + 0.6 * Math.max(0, 0.5 - (grain ? whole / grain : 0.5)) + 0.5 * Math.max(0, 1 - fibreWeek / shareWeek / 30)
      + Math.max(0, ultra / Math.max(1, kcalWeek) - 0.2) + (eatsFish && !oily && shareWeek > 5 ? 0.8 : 0)
      + 3 * Math.max(0, 1 - greensWeek / shareWeek / 600)
  }

  const choices = (i: number): number[] => {
    const all = slots[i].options.map((_, k) => k)
    return slots[i].pot === undefined ? all : [...all, AGAIN]
  }
  /** Takes the best plate for one meal after the other until no change makes the week better. */
  function settle(): number {
    let now = price()
    for (let better = true, turns = 0; better && turns < 12; turns++) {
      better = false
      for (const i of open) {
        const was = pick[i]
        let best = was
        for (const choice of choices(i)) {
          if (choice === best) continue
          lay(i, choice)
          const then = price()
          if (then < now - 1e-9) { now = then; best = choice; better = true }
        }
        lay(i, best)
      }
    }
    return now
  }
  const draw = (which: readonly number[]) => {
    for (const i of which) {
      const { options } = slots[i]
      let best = 0
      for (let k = 0; k < 3 && options.length; k++) { const next = roll(options.length); if (!k || options[next].cost < options[best].cost) best = next }
      lay(i, best)
    }
  }
  /** One good week, then a few meals of it drawn anew again and again. That finds more than starting over. */
  function search(): number {
    draw(open)
    let now = settle(), best = pick.slice()
    for (let k = 0; k < SHUFFLES && open.length; k++) {
      draw(Array.from({ length: 4 }, () => open[roll(open.length)]))
      const then = settle()
      if (then < now - 1e-9) { now = then; best = pick.slice() } else for (const i of open) lay(i, best[i])
    }
    return now
  }
  /** Weighs one meal of a day again so that the whole day lands: the goal of that meal plus what the day still lacks. */
  function land(now: number): number {
    for (const day of new Set(open.map((i) => slots[i].day))) for (let turns = 0; turns < 3; turns++) {
      const all = slots.flatMap((slot, i) => slot.day === day && laid[i] ? [i] : []), goal = dayGoal(day, facts)
      const share = all.reduce((sum, i) => sum + slots[i].share, 0)
      const lack = (key: keyof Goal) => goal[key] * share - all.reduce((sum, i) => sum + laid[i]!.plate.totals[key], 0)
      const kcal = lack('kcal'), protein = lack('protein')
      if (Math.abs(kcal) <= goal.kcal * share * 0.02 && protein <= 0) break
      let best = -1, bestOption: Option | undefined, bestPrice = now
      for (const i of all) {
        if (slots[i].kept || pick[i] === AGAIN) continue
        const { dish, far, less, cost } = laid[i]!, was = slots[i].goal, own = laid[i]!.plate.totals
        const aim: Goal = {
          kcal: Math.max(was.kcal * 0.6, own.kcal + kcal), protein: Math.max(own.protein + protein * 1.05, was.protein * 0.6),
          carbs: Math.max(was.carbs * 0.4, own.carbs + lack('carbs')), fat: Math.max(was.fat * 0.4, own.fat + lack('fat')),
        }
        const plate = table.serve(dish, aim), lighter = less ? lessSalt(plate, aim, book) : null
        const next = { ...option(dish, lighter ? { ...lighter, learned: plate.learned } : plate, was, far, less && lighter !== null), cost }
        const before = pick[i], options = slots[i].options
        slots[i].options = [...options, next]
        lay(i, options.length)
        const then = price()
        if (then < bestPrice - 1e-9) { best = i; bestOption = next; bestPrice = then }
        slots[i].options = options
        lay(i, before)
      }
      if (!bestOption) break
      slots[best].options = [...slots[best].options, bestOption]
      lay(best, slots[best].options.length - 1)
      now = bestPrice
    }
    return now
  }

  /** Choosing and weighing take turns, because a plate that was weighed again makes room for another one. */
  const settled = (): number => {
    let now = land(search())
    for (let turns = 0; turns < 2 && now >= HARD; turns++) now = land(settle())
    return now
  }

  stock(false)
  let cheapest = settled(), served = laid.slice(), again = pick.map((choice) => choice === AGAIN)
  if (region.length && broken(served).length) { // the person's own kitchens cannot hold every limit, so the region helps out
    stock(true)
    const wide = settled()
    if (wide < cheapest) { cheapest = wide; served = laid.slice(); again = pick.map((choice) => choice === AGAIN) }
  }

  /** The lowest energy is never given up. When no plate of a day is big enough, the new ones grow as they are. */
  function lift() {
    for (const day of new Set(open.map((i) => slots[i].day))) {
      const all = slots.flatMap((slot, i) => slot.day === day && served[i] ? [i] : []), fresh = all.filter((i) => !slots[i].kept && !again[i])
      const kcal = (some: readonly number[]) => some.reduce((sum, i) => sum + served[i]!.count.kcal, 0)
      const short = Math.min(facts.lowest, dayGoal(day, facts).kcal) * all.reduce((sum, i) => sum + slots[i].share, 0) - kcal(all)
      if (short <= 0 || !kcal(fresh)) continue
      const by = 1 + short / kcal(fresh)
      for (const i of fresh) {
        const { plate } = served[i]!, foods = plate.foods.map(([key, grams]): Amount => {
          const step = book.foods[key]?.step ?? 1
          return [key, Math.ceil(grams * by / step - 1e-9) * step]
        })
        served[i] = { ...served[i]!, plate: { ...plate, foods }, count: countPlate(foods, book) }
      }
    }
  }

  function filled(): MealPlan {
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
        [slot.meal]: {
          dish: dish.id, foods: plate.foods, ...(plate.sides.length && { sides: plate.sides }), way: answers.way, ...(from && { from }), ...(why.length && { why }),
        },
      }
    })
    return { ...plan, days: withLeftovers(next, first, last, plan, book) }
  }
  function broken(of: readonly (Option | undefined)[]): GaveWay[] {
    served = of.slice()
    again = pick.map((choice) => choice === AGAIN)
    return brokenWeek(filled(), last, facts, book).filter(({ day }) => !day || day >= first)
  }

  lift()
  const done = filled(), gaveWay = brokenWeek(done, last, facts, book).filter(({ day }) => !day || day >= first)
  for (const meal of enabled) {
    const missing = wants.filter(({ slot }) => slot.meal === meal && !done.days[slot.day]?.[meal])
    if (missing.length) gaveWay.push({ limit: 'no_dish', day: missing[0].slot.day, meal, is: 0, aim: missing.length, helps: helpsFor('no_dish', plan, facts) })
  }
  const mains = slots.flatMap((slot, i) => !slot.kept && slot.main && !slot.light && !again[i] && served[i] ? [served[i]!.no] : [])
  const different = new Set(mains).size
  if (thin && different < mains.length) gaveWay.push({ limit: 'variety', is: different, aim: mains.length, helps: helpsFor('variety', plan, facts) })
  return { plan: done, gaveWay }
}

/** Says where a dish uses up what an earlier day left open. */
function withLeftovers(days: MealPlan['days'], first: string, last: string, plan: MealPlan, book: Cookbook): MealPlan['days'] {
  const next = { ...days }, stock: Stock = new Map(openPacks(plan, first, book).map((each) => [each.food, each]))
  for (let day = first; day <= last; day = addDays(day, 1)) for (const meal of MEALS) {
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
  return next
}
