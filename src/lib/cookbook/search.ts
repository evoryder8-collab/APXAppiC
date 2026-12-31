import { keeps } from './eater.ts'
import { dayGoal } from './goal.ts'
import { countPlate, LIMITS } from './limits.ts'
import { daysBetween } from './numbers.ts'
import { lessSalt, type Amount } from './plate.ts'
import { goalKey, type Option, type Shelf, type Slot } from './shelf.ts'
import { openPacks } from './shopping.ts'
import type { Table } from './table.ts'
import type { Goal } from './types'

/** Puts a week together from the plates on the shelf. */

const SHUFFLES = 16
const POT_TWICE = 3 // at most so many lunches of a week are yesterday's dinner
const AGAIN = -1
const HARD = 6, STEEP = 60 // of a broken limit, and per hundred percent it is broken by
/** A goal nobody can reach, a whole day in one meal, must not cost the person the food they love. A ceiling can always be
 * held, so going over one never gets cheaper. */
const FAR_OFF = 0.12, FLAT = 8

/** `again` marks the lunches that finish yesterday's pot. */
export type Week = { served: (Option | undefined)[]; again: boolean[]; cost: number }

export function findWeek(slots: Slot[], shelf: Shelf, first: string, table: Table, roll: (sides: number) => number): Week {
  const { plan, facts, book } = table, { answers } = plan, { option, weigh, packed, packAt, trouble } = shelf
  const open = slots.map((_, i) => i).filter((i) => !slots[i].kept)
  const pick = new Array<number>(slots.length).fill(0), laid = new Array<Option | undefined>(slots.length)
  const eatAgain = new Map<number, number>() // the dinner to the lunch that may finish its pot
  for (const i of open) if (slots[i].pot !== undefined) eatAgain.set(slots[i].pot!, i)
  const potAgain = (i: number): Option | undefined => {
    const cooked = laid[slots[i].pot!]
    if (!cooked || !keeps(cooked.dish)) return undefined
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
  for (const { food } of home) shelf.packOf(food)
  for (const slot of slots) if (slot.kept) lay(slots.indexOf(slot), 0)
  const eatsFish = table.offered.some((dish) => dish.foods.some(([key]) => book.foods[key]?.tags.includes('oily')))
  // Room for the whole cookbook: a plate that is weighed again may bring something new to lie next to it. The simple plate stands in no book.
  const dishes = book.dishes.length + plan.recipes.length + slots.length, foods = Object.keys(book.foods).length
  const uses = new Int32Array(dishes), fresh = new Int32Array(dishes), lastDay = new Int32Array(dishes)
  const inBasket = new Uint8Array(foods), left = new Float64Array(foods), opened = new Int32Array(foods)
  const dayNo = slots.map((slot) => daysBetween(first, slot.day))

  /** What a whole week costs. A broken limit weighs more than all wishes together. */
  function price(): number {
    let cost = 0, again = 0, waste = 0, basket = 0
    let salt = 0, saturated = 0, kcalWeek = 0, shareWeek = 0, red = 0, processed = 0, fibreWeek = 0, greensWeek = 0
    let whole = 0, refined = 0, oily = 0, ultra = 0
    const over = (by: number) => { if (by > 1e-9) cost += HARD + STEEP * by }
    const short = (by: number, weight = 1) => { if (by > 1e-9) cost += weight * (HARD + STEEP * Math.min(by, FAR_OFF) + FLAT * Math.max(0, by - FAR_OFF)) }
    uses.fill(0)
    fresh.fill(0)
    left.fill(0)
    inBasket.fill(0)
    lastDay.fill(-99)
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
          short((LIMITS.mealProtein - count.protein) / LIMITS.mealProtein)
          if (hero === now.hero) cost += 0.15
          hero = now.hero
        }
        const times = ++uses[now.no]
        if (lastDay[now.no] === dayNo[i]) cost += HARD // not twice on one day, and a main dish not on the next one either
        else if (!slot.light && !slot.kept && pick[i] !== AGAIN && lastDay[now.no] === dayNo[i] - 1) cost += 0.8
        lastDay[now.no] = dayNo[i]
        if (times > (slot.light ? LIMITS.sameBreakfast : LIMITS.sameDish)) cost += HARD + STEEP / 3
        if (dayNo[i] >= 0) for (const food of now.basket) if (!inBasket[food]) { inBasket[food] = 1; basket += trouble[food] }
        if (slot.kept) continue
        if (pick[i] === AGAIN) { again++; cost += answers.stop > 1 ? -0.35 : -0.1 } else {
          const before = fresh[now.no]++
          if (before) cost += slot.light ? [0, 0.1, 0.25, 0.6][Math.min(3, before)] : before === 1 ? 1 : 1.7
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
      short(Math.abs(kcal - aim) / aim - LIMITS.kcalOff, 3) // before calories, protein gives way
      cost += Math.abs(kcal - aim) / aim
      short((goal.protein * share - protein) / (goal.protein * share))
      over(sugar * 4 / Math.max(1, kcal) - LIMITS.freeSugar)
      if (share >= 0.5) {
        short((LIMITS.fibre * share - fibre) / LIMITS.fibre)
        short((LIMITS.greens * share - greens) / LIMITS.greens)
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
    // The wishes, the least important first: photo and variety stand above, then a short shopping list (it counts more where someone wants almost no work), whole grain, oily fish and more vegetables.
    const grain = whole + refined
    return cost + 0.12 * waste + (answers.stop ? 0.3 : 0.5) * basket + 0.6 * Math.max(0, 0.5 - (grain ? whole / grain : 0.5)) + 0.5 * Math.max(0, 1 - fibreWeek / shareWeek / 30)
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

  // Choosing and weighing take turns, because a plate that was weighed again makes room for another one.
  let cost = land(search())
  for (let turns = 0; turns < 2 && cost >= HARD; turns++) cost = land(settle())
  return { served: laid, again: pick.map((choice) => choice === AGAIN), cost }
}

/** The lowest energy is never given up. When no plate of a day is big enough, the new ones grow as they are. */
export function lift(slots: readonly Slot[], { served, again }: Week, { facts, book }: Table) {
  for (const day of new Set(slots.flatMap((slot) => slot.kept ? [] : [slot.day]))) {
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
