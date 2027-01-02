import { dayGoal, goalOf, stillToCome, type EatenMeal, type PlanFacts } from './goal.ts'
import { ownDish } from './dish.ts'
import { dishFor, isForFew, mayEat } from './eater.ts'
import { brokenWeek, type Limit } from './limits.ts'
import { addDays, daysBetween, inOrder } from './numbers.ts'
import { miss, servePlate, totals, type Totals } from './plate.ts'
import { MEALS, openPacks } from './shopping.ts'
import { oftenEaten, simpleChoice, simpleId, type SimpleChoice } from './simple.ts'
import { intoPlan, kindOf, kitchensAround, setTable, suits, weighAgain, type Table } from './table.ts'
import { lacks } from './tools.ts'
import { MOODS, type Appliance, type Cookbook, type CookbookDish, type CookbookFood, type Goal, type Hit, type MealPlan, type Mood, type PlanMeal, type PlannedDish, type PlanReason, type SimplePart, type Stop } from './types.ts'

/** What a plan does on the day itself. */

/** After a bigger or smaller meal the meals still to come share what is left. Protein stays and starch gives way first. No meal
 * goes under 60 % of its goal and the day never under the lowest energy. The same meals always give the same plates. */
export function bend(plan: MealPlan, day: string, eaten: readonly EatenMeal[], facts: PlanFacts, book: Cookbook): MealPlan {
  const today = eaten.filter((each) => each.day === day)
  const now: PlanFacts = { ...facts, eaten: [...(facts.eaten ?? []).filter((each) => each.day !== day), ...today] }
  const enabled = facts.meals.map((each) => each.meal)
  const left = MEALS.filter((meal) => enabled.includes(meal) && plan.days[day]?.[meal] && stillToCome(day, meal, now))
  if (!left.length) return plan
  const over = { kcal: 0, protein: 0 } // more than those meals should have been
  for (const each of today) { over.kcal += each.kcal; over.protein += each.protein }
  for (const meal of enabled) {
    if (!today.some((each) => each.meal === meal)) continue
    const goal = goalOf(day, meal, facts)
    over.kcal -= goal.kcal
    over.protein -= goal.protein
  }
  const whole = dayGoal(day, facts).kcal, bends = Math.abs(over.kcal) > whole * 0.05
  const goals = left.map((meal) => goalOf(day, meal, facts)), sum = goals.reduce((total, goal) => total + goal.kcal, 0)
  const kcal = goals.map((goal) => Math.max(goal.kcal * 0.6, goal.kcal - over.kcal * goal.kcal / sum))

  const table = setTable(plan, now, book), of = (planned: PlannedDish) => totals(planned.foods, book).kcal
  let next = { ...plan.days[day] }
  // A plate can land a little under what it aims at, so it aims higher until no meal is under 60 % and the day not under the floor.
  for (const by of [1, 1.05, 1.1, 1.15, 1.2, 1.3]) {
    next = { ...plan.days[day] }
    left.forEach((meal, i) => {
      const planned = plan.days[day][meal]!, goal = goals[i]
      const bent = planned.why?.some(({ kind }) => kind === 'bigger_earlier' || kind === 'smaller_earlier')
      if (bends) {
        const more = Math.max(0, -over.protein) * goal.kcal / sum
        next[meal] = weighAgain(planned, lighterOnStarch(goal, kcal[i] * by, goal.protein + more), { kind: over.kcal > 0 ? 'bigger_earlier' : 'smaller_earlier' }, table)
      } else if (bent) next[meal] = weighAgain(planned, goal, null, table)
    })
    const rest = left.reduce((total, meal) => total + of(next[meal]!), 0)
    if (!bends || (left.every((meal, i) => of(next[meal]!) >= goals[i].kcal * 0.6) && whole + over.kcal - sum + rest >= Math.min(facts.lowest, whole))) break
  }
  return { ...plan, days: { ...plan.days, [day]: next } }
}

function lighterOnStarch(goal: Goal, kcal: number, wanted: number): Goal {
  const protein = Math.min(wanted, kcal * 0.45 / 4), size = kcal / goal.kcal
  if (size >= 1) {
    const fat = goal.fat * size
    return { kcal, protein, fat, carbs: Math.max(0, (kcal - 4 * protein - 9 * fat) / 4) }
  }
  const carbs = Math.max(goal.carbs * 0.35, (kcal - 4 * protein - 9 * goal.fat) / 4)
  return { kcal, protein, carbs, fat: Math.max(goal.fat * 0.4, Math.min(goal.fat, (kcal - 4 * protein - 4 * carbs) / 9)) }
}

/** A dish that could be served instead, weighed and ready for the plan. */
export type Offer = { planned: PlannedDish; stop: Stop; totals: Totals; hit: Hit; /** Tools this kitchen lacks for it. */ missing?: Appliance[] }

function offer(dish: CookbookDish, goal: Goal, why: PlanReason[], table: Table): Offer {
  const plate = table.serve(dish, goal), all = [...why, ...plate.learned.map((food): PlanReason => ({ kind: 'your_hand', food }))]
  return {
    planned: { ...intoPlan(dish, plate, table.plan.answers.way, all, table), mine: true }, stop: dish.stop, totals: plate.totals, hit: plate.hit,
    ...(dish.missing && { missing: dish.missing }),
  }
}

/** Dishes to swap to, the best fit first: the person's own recipes and kitchens at this stop, and more kitchens when they are few.
 * Those that lack a tool follow, the fewest missing first. */
export function alternatives(plan: MealPlan, day: string, meal: PlanMeal, facts: PlanFacts, book: Cookbook, at?: Stop): Offer[] {
  const table = setTable(plan, facts, book), goal = goalOf(day, meal, facts), kind = kindOf(meal, facts.meals.map((each) => each.meal))
  const now = plan.days[day]?.[meal]?.dish, stop = at ?? (now && table.dish(now)?.stop) ?? (kind === 'main' ? plan.answers.stop : 0)
  const found: CookbookDish[] = table.offered.filter((dish) => dish.kitchen === 'own' && suits(dish, kind) && dish.id !== now)
  for (const kitchens of kitchensAround(plan.answers, book)) {
    if (found.filter((dish) => !lacks(dish)).length >= 5) break
    found.push(...table.listed.filter((dish) =>
      suits(dish, kind) && dish.stop === stop && dish.id !== now && !found.includes(dish) && kitchens.some((kitchen) => table.isOf(dish, kitchen))))
  }
  return found.map((dish) => ({ each: offer(dish, goal, [], table), dish }))
    .sort((a, b) => lacks(a.dish) - lacks(b.dish) || a.each.hit - b.each.hit || miss(a.each.totals, goal) - miss(b.each.totals, goal) || inOrder(a.dish.id, b.dish.id))
    .map(({ each }) => each)
}

/** What the plate is built around, so that chicken stays chicken when the evening gets simpler. */
function heroOf(foods: PlannedDish['foods'], book: Cookbook): { key: string; sort: string } {
  let hero = '', most = 0
  for (const [key, grams] of foods) {
    const protein = (book.foods[key]?.protein ?? 0) * grams
    if (protein > most) { hero = key; most = protein }
  }
  const food: CookbookFood | undefined = book.foods[hero]
  return { key: hero, sort: ['beef', 'pork', 'red', 'meat', 'fish', 'crustacean', 'mollusc', 'egg', 'soy', 'milk'].find((tag) => food?.tags.includes(tag)) ?? food?.kind ?? '' }
}

/** These foods the way the person gets them, when they may have all of them. */
function asEaten(foods: PlannedDish['foods'], { plan: { answers }, hidden, book }: Table): PlannedDish['foods'] | undefined {
  const made = dishFor(ownDish({ id: '', name: '', serves: 1, meal: 'dinner', foods }), answers, book)
  return mayEat(made, answers, hidden, book) ? made.foods : undefined
}

export type SimpleParts = Record<'proteins' | 'sides' | 'greens', string[]>
/** What this person can choose for a simple plate with this seasoning at this stop. What they eat most comes first. */
export function simpleParts(plan: MealPlan, { kitchen, stop }: Pick<SimpleChoice, 'kitchen' | 'stop'>, facts: PlanFacts, book: Cookbook): SimpleParts {
  const table = setTable(plan, facts, book), { proteins, sides, greens, pure, order } = book.simple!
  const list = (parts: Record<string, SimplePart[]>) => {
    const often = oftenEaten(facts.eaten ?? [], parts, book)
    return order.filter((part) => {
      const foods = parts[part] && asEaten(parts[part][stop].foods.map(([food, grams]) => [(kitchen === 'pure' && pure[food]) || food, grams]), table)
      return foods && (kitchen !== 'pure' || foods.every(([food]) => book.foods[food].pure))
    }).sort((a, b) => often.get(b)! - often.get(a)!)
  }
  return { proteins: list(proteins), sides: list(sides), greens: list(greens) }
}

/** A simple plate, weighed like every other dish. `without` names what the person leaves out and the seasoning holds: then it is
 * salt, pepper and lemon instead, and the app says so. Null when they cannot have one of the three parts. */
export type SimpleOffer = Offer & { without?: string[] }
export function simplePlate(plan: MealPlan, day: string, meal: PlanMeal, choice: SimpleChoice, facts: PlanFacts, book: Cookbook, why: PlanReason[] = []): SimpleOffer | null {
  const table = setTable(plan, facts, book), isFine = (dish: CookbookDish) => mayEat(dish, plan.answers, table.hidden, book)
  const asked = table.dish(simpleId(choice)), dish = asked && isFine(asked) ? asked : table.dish(simpleId({ ...choice, kitchen: 'plain' }))
  if (!asked || !dish || !isFine(dish)) return null
  const without = dish === asked ? [] : asked.foods.map(([food]) => food).filter((food) => !asEaten([[food, 1]], table))
  return { ...offer(dish, goalOf(day, meal, facts), why, table), ...(without.length && { without }) }
}

/** The nearest dish at another stop: the same kitchen and the same main protein if possible, and a simple plate stays the same plate.
 * Only this one meal changes. */
export function tonight(plan: MealPlan, day: string, meal: PlanMeal, stop: Stop, facts: PlanFacts, book: Cookbook,
  because: PlanReason = { kind: 'tonight_only' }): Offer | null {
  const now = plan.days[day]?.[meal], simple = now && simpleChoice(now.dish)
  const same = simple && simple.stop !== stop ? simplePlate(plan, day, meal, { ...simple, stop }, facts, book, [because]) : null
  if (same && !same.missing) return same
  const table = setTable(plan, facts, book), goal = goalOf(day, meal, facts), kind = kindOf(meal, facts.meals.map((each) => each.meal))
  const dish = now && table.dish(now.dish), hero = heroOf(now?.foods ?? [], book)
  const [chosen, region, others] = kitchensAround(plan.answers, book)
  const home = dish && chosen.includes(dish.kitchen) ? dish.kitchen : chosen[0]
  const away = (each: CookbookDish) => {
    const { key, sort } = heroOf(each.foods, book)
    const kitchen = table.isOf(each, home) ? 0 : chosen.some((id) => table.isOf(each, id)) ? 1 : region.includes(each.kitchen) ? 2 : others.includes(each.kitchen) ? 3 : 9
    return kitchen + (key === hero.key ? 0 : sort === hero.sort ? 0.2 : 0.8) - (each.photo ? 0.1 : 0)
  }
  const fits = table.offered.filter((each) => suits(each, kind) && each.stop === stop && each.id !== now?.dish)
  const own = fits.filter((each) => chosen.some((id) => table.isOf(each, id))) // another kitchen only when these have nothing
  const near = (own.length ? own : fits).map((each) => ({ each, far: away(each) })).filter(({ far }) => far < 9)
    .sort((a, b) => a.far - b.far || inOrder(a.each.id, b.each.id)).slice(0, 16)
  let best: Offer | null = null, bestFar = Infinity
  for (const { each, far } of near) {
    const next = offer(each, goal, [because], table), total = far + next.hit * 0.5 + 0.2 * Math.min(1, miss(next.totals, goal))
    if (total < bestFar) { best = next; bestFar = total }
  }
  return best
}

/** A recommendation comes from the app, so it must not be what breaks one of these. */
const KEEP: readonly Limit[] = ['salt_day', 'salt_week', 'free_sugar', 'red_meat', 'processed_meat', 'same_dish']

export type Recommended = {
  /** The answers to "What do you feel like?" that have a dish for this person and this meal. */
  moods: Mood[]
  /** Its `stop` is another one when nothing is left at the stop of the plan, and the app says so. */
  pick: Offer | null
}

/** "Recommend me": one dish at this stop from these kitchens. Open packs first, then what was not eaten for the longest time, then
 * the best fit. `seen` are the dishes "Another one" already went past. For a big pot `boxes` says how many days it is eaten, and the
 * book is the one of `forBoxes`. */
export function recommend(plan: MealPlan, day: string, meal: PlanMeal, mood: Mood | undefined, seen: readonly string[],
  facts: PlanFacts, book: Cookbook, boxes = 0): Recommended {
  const table = setTable(plan, facts, book), goal = goalOf(day, meal, facts), kind = kindOf(meal, facts.meals.map((each) => each.meal))
  const [chosen] = kitchensAround(plan.answers, book), stop = kind === 'main' ? plan.answers.stop : 0
  const all = table.offered.filter((dish) => suits(dish, kind) && chosen.some((kitchen) => table.isOf(dish, kitchen)))
    .map((dish) => ({ dish, away: miss(servePlate(dish, goal, { way: 'original', sides: [], book }).totals, goal) }))
    .sort((a, b) => a.away - b.away || inOrder(a.dish.id, b.dish.id)).map(({ dish }) => dish)
  const plates = new Map<string, Offer>()
  const weigh = (dish: CookbookDish) => plates.get(dish.id) ?? plates.set(dish.id, offer(dish, goal, [], table)).get(dish.id)!
  const moods = MOODS[kind === 'main' ? 'main' : 'light'].filter((each) => all.some((dish) => dish.mood === each && weigh(dish).hit < 2))

  const open = new Map(openPacks(plan, day, book).map((each) => [each.food, each]))
  const leftover = (dish: CookbookDish) => weigh(dish).planned.foods.flatMap(([food, grams]) => {
    const pack = weigh(dish).planned.sides?.includes(food) ? undefined : open.get(food), used = Math.min(pack?.grams ?? 0, grams)
    return pack && used >= book.foods[food].pack!.grams * 0.2 ? [{ ...pack, grams: used }] : []
  })[0]
  const last = (dish: CookbookDish) => { // days to the nearest time it is on the table
    let near = Infinity
    for (const each of Object.keys(plan.days)) for (const other of MEALS) {
      if (plan.days[each][other]?.dish === dish.id && !(each === day && other === meal)) near = Math.min(near, Math.abs(daysBetween(each, day)))
    }
    return near
  }
  const now = plan.days[day]?.[meal]?.dish
  for (const at of ([0, 1, 2, 3] as Stop[]).sort((a, b) => Math.abs(a - stop) - Math.abs(b - stop) || a - b)) {
    const fitting = all.filter((dish) => dish.stop === at && dish.id !== now && !seen.includes(dish.id) && (!mood || dish.mood === mood) && weigh(dish).hit < 2)
      .map((dish) => ({ dish, plate: weigh(dish), left: leftover(dish), last: last(dish) }))
      .sort((a, b) => Number(isForFew(a.dish, book)) - Number(isForFew(b.dish, book)) || Number(!a.left) - Number(!b.left)
        || (a.last === b.last ? 0 : b.last - a.last) || Number(!a.dish.photo) - Number(!b.dish.photo) || a.plate.hit - b.plate.hit
        || miss(a.plate.totals, goal) - miss(b.plate.totals, goal) || inOrder(a.dish.id, b.dish.id))
    const on = Array.from({ length: boxes || 1 }, (_, i) => addDays(day, i)), end = addDays(day, boxes ? 6 : 3) // the seven days around this one, or after the pot
    const breaks = (planned: PlannedDish | undefined) => {
      const box = planned && boxes ? { ...planned, box: { batch: '', id: '' } } : planned
      return brokenWeek({ ...plan, days: { ...plan.days, ...Object.fromEntries(on.map((each) => [each, { ...plan.days[each], [meal]: box }])) } }, end, facts, book)
        .filter(({ limit }) => KEEP.includes(limit)).length
    }
    const before = fitting.length ? breaks(undefined) : 0
    const best = fitting.find(({ plate }) => breaks(plate.planned) <= before) ?? fitting[0]
    if (best) {
      const why: PlanReason[] = best.left ? [{ kind: 'leftover', ...best.left }, ...best.plate.planned.why ?? []] : best.plate.planned.why ?? []
      return { moods, pick: { ...best.plate, planned: { ...best.plate.planned, ...(why.length && { why }) } } }
    }
  }
  return { moods, pick: null }
}
