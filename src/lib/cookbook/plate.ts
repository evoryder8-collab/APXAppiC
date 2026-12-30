import { clamp, inOrder, round } from './numbers.ts'
import { ALLERGENS, type Cookbook, type CookbookDish, type CookbookFood, type FoodKind, type Goal, type Hit, type PlannedDish, type Way } from './types.ts'

/** Weighs one dish for one person. Every ingredient gets its own grams, and the dish stays the dish. */

export type Amount = [food: string, grams: number]
export type Totals = Goal & { salt: number; fibre: number; saturated: number; sugar: number }
export type Plate = { foods: Amount[]; sides: string[]; totals: Totals; hit: Hit }
/** Grams the person set by hand. */
export type Fixed = Readonly<Record<string, number>>
type Foods = Pick<Cookbook, 'foods'>

/** How far a kind may move away from the recipe before it is another dish, and how gladly it moves. */
const KIND: Record<FoodKind, { low: number; high: number; stay: number }> = {
  protein: { low: 0.6, high: 2, stay: 0.05 },
  starch: { low: 0.5, high: 1.8, stay: 0.03 },
  pulse: { low: 0.6, high: 1.8, stay: 0.06 },
  fat: { low: 0.6, high: 1.8, stay: 0.06 },
  other: { low: 0.5, high: 1.6, stay: 0.1 },
  veg: { low: 0.85, high: 1.5, stay: 0.25 },
  taste: { low: 0.7, high: 1.5, stay: 0 }, // salt, herbs and sauces follow the size of the dish
}

/** A table without a value for saturated fat: half of the fat, as in palm oil, so a plan never looks better than it is. */
const saturatedOf = (food: CookbookFood): number => food.saturated ?? food.fat / 2

export function totals(foods: readonly Amount[], book: Foods): Totals {
  const sum: Totals = { kcal: 0, protein: 0, carbs: 0, fat: 0, salt: 0, fibre: 0, saturated: 0, sugar: 0 }
  for (const [key, grams] of foods) {
    const food = book.foods[key]
    if (!food) continue
    sum.kcal += food.kcal * grams / 100
    sum.protein += food.protein * grams / 100
    sum.carbs += food.carbs * grams / 100
    sum.fat += food.fat * grams / 100
    sum.salt += food.salt * grams / 100
    sum.fibre += food.fibre * grams / 100
    sum.saturated += saturatedOf(food) * grams / 100
    sum.sugar += (food.sugar ?? 0) * grams / 100
  }
  return sum
}

export function verdict(sum: Goal, goal: Goal): Hit {
  const near = (is: number, aim: number, share: number, least: number) => Math.abs(is - aim) <= Math.max(aim * share, least)
  if (sum.protein >= goal.protein * 0.9 && near(sum.kcal, goal.kcal, 0.07, 30)
    && near(sum.carbs, goal.carbs, 0.15, 8) && near(sum.fat, goal.fat, 0.2, 5)) return 0
  return sum.protein >= goal.protein * 0.8 && near(sum.kcal, goal.kcal, 0.12, 60) ? 1 : 2
}

/** How far a plate is from the goal. Too little protein counts more than too much. */
function missOf(kcal: number, protein: number, carbs: number, fat: number, salt: number, goal: Goal): number {
  const k = (kcal - goal.kcal) / Math.max(goal.kcal, 1), p = (protein - goal.protein) / Math.max(goal.protein, 1)
  const c = (carbs - goal.carbs) / Math.max(goal.carbs, 1), f = (fat - goal.fat) / Math.max(goal.fat, 1)
  return 4 * (k * k) + (p < 0 ? 4 : 1.5) * (p * p) + c * c + f * f + (salt > 2.5 ? (salt - 2.5) * (salt - 2.5) * 0.05 : 0)
}
export const miss = (sum: Totals, goal: Goal): number => missOf(sum.kcal, sum.protein, sum.carbs, sum.fat, sum.salt, goal)

/** An egg or a slice counts in whole pieces, unless the recipe only takes a part of one. */
const stepOf = (food: CookbookFood, base: number): number =>
  food.whole && food.unitGrams && base >= food.unitGrams * 0.7 ? food.unitGrams : food.step
/** A pinch stays a pinch: small amounts to the half gram, larger ones to five. */
const pinch = (grams: number): number =>
  grams < 5 ? Math.max(0.5, round(grams * 2) / 2) : grams < 20 ? round(grams) : round(grams / 5) * 5

type Item = { key: string; food: CookbookFood; base: number; side: boolean }

function fit(items: readonly Item[], goal: Goal, fixed: Fixed, starts: readonly number[], least: Fixed): number[] {
  const count = items.length
  const food = items.map((item) => item.food), base = items.map((item) => item.base), side = items.map((item) => item.side)
  const locked = items.map((item) => fixed[item.key] !== undefined)
  const step = items.map((item) => stepOf(item.food, item.base))
  // Too little to count with, such as a spoon of flour or a quarter of an egg: it follows the size of the dish like the spices.
  const tiny = items.map(({ food, base, side }, i) =>
    food.kind === 'taste' || (!side && (base < step[i] * 1.4 || (food.kind === 'starch' && base <= 12))))
  const low = items.map(({ key, food, base, side }, i) => side
    ? step[i] : Math.max(base * KIND[food.kind].low, Math.min(least[key] ?? 0, base * KIND[food.kind].high)))
  // Bread or cooked rice lies next to the food anyway, so it may grow further than the rest.
  const high = items.map(({ food, base, side }) => side ? food.max * 0.7
    : Math.min(food.free ? Math.max(base * 1.8, food.max * 0.7) : base * KIND[food.kind].high, food.max))
  const stay = items.map((item) => KIND[item.food.kind].stay)
  const moves = items.map((_, i) => i).filter((i) => !locked[i] && !tiny[i])

  let plain = 0
  for (let i = 0; i < count; i++) if (!tiny[i] && !side[i]) plain += base[i] * food[i].kcal
  /** The size of the dish is how much the foods that carry its calories grew on the whole. */
  const size = (grams: readonly number[]) => {
    let now = 0
    for (let i = 0; i < count; i++) if (!tiny[i] && !side[i]) now += grams[i] * food[i].kcal
    return plain ? now / plain : 1
  }
  const follow = (size: number) => Math.min(KIND.taste.high, Math.max(KIND.taste.low, size))
  const cost = (grams: readonly number[]) => {
    const big = size(grams), small = follow(big)
    let kcal = 0, protein = 0, carbs = 0, fat = 0, salt = 0, moved = 0
    for (let i = 0; i < count; i++) {
      const each = food[i], now = tiny[i] && !locked[i] ? base[i] * small : grams[i]
      kcal += each.kcal * now / 100
      protein += each.protein * now / 100
      carbs += each.carbs * now / 100
      fat += each.fat * now / 100
      salt += each.salt * now / 100
      if (!locked[i] && !side[i] && !tiny[i]) {
        const away = now / base[i] - big
        moved += stay[i] * (away * away)
      }
    }
    return missOf(kcal, protein, carbs, fat, salt, goal) + moved
  }

  let best: number[] = [], bestCost = Infinity
  for (const start of starts) { // three starts, so a dish does not get stuck at its first good corner
    const grams = items.map(({ key, base }, i) => locked[i] ? fixed[key] : tiny[i] ? base
      : Math.max(step[i], round(Math.min(high[i], Math.max(Math.min(low[i], high[i]), base * start)) / step[i]) * step[i]))
    let now = cost(grams)
    for (let better = true, turns = 0; better && turns < 200; turns++) {
      better = false
      for (const i of moves) for (const jump of [8, -8, 3, -3, 1, -1]) {
        const was = grams[i], to = was + jump * step[i]
        if (to < Math.max(step[i], low[i] - step[i] / 4) || to > high[i] + step[i] / 2) continue
        grams[i] = to
        const then = cost(grams)
        if (then < now - 1e-9) { now = then; better = true } else grams[i] = was
      }
      if (!better) better = tradeTwo()
    }
    if (now < bestCost) { bestCost = now; best = grams.slice() }

    /** A little less of one food for a little more of another. */
    function tradeTwo(): boolean {
      for (const i of moves) for (const j of moves) {
        if (i === j) continue
        const a = grams[i], b = grams[j], more = a + step[i], less = b - step[j]
        if (more > high[i] + step[i] / 2 || less < Math.max(step[j], low[j] - step[j] / 4)) continue
        grams[i] = more
        grams[j] = less
        const then = cost(grams)
        if (then < now - 1e-9) { now = then; return true }
        grams[i] = a
        grams[j] = b
      }
      return false
    }
  }
  const small = follow(size(best))
  return best.map((grams, i) => tiny[i] && !locked[i] ? pinch(base[i] * small) : grams)
}

export type Serving = {
  way: Way; sides: readonly string[]; fixed?: Fixed; book: Foods
  /** Lies next to the dish in any case, because the person put it in the place of something there. */
  beside?: readonly string[]
}

const besideGrams = (food: CookbookFood) => food.unitGrams ?? (food.kind === 'fat' ? 10 : 80)

/** `tailored` moves each food by itself and may put two things next to the dish. `original` keeps the proportions. */
export function servePlate(dish: Pick<CookbookDish, 'foods'>, goal: Goal, { way, sides, fixed = {}, beside = [], book }: Serving): Plate {
  const own = new Set(dish.foods.map(([key]) => key))
  const items: Item[] = dish.foods.filter(([key]) => fixed[key] !== 0 && book.foods[key])
    .map(([key, base]) => ({ key, food: book.foods[key], base, side: false }))
  for (const key of [...new Set([...Object.keys(fixed), ...beside])].sort(inOrder)) { // something the person put next to it
    const food = book.foods[key]
    if (food && !own.has(key) && fixed[key] !== 0) items.push({ key, food, base: fixed[key] ?? besideGrams(food), side: true })
  }
  // A food whose values nobody knows keeps its grams and is left out of the sums.
  const unknown: Amount[] = dish.foods.filter(([key]) => fixed[key] !== 0 && !book.foods[key]).map(([key, grams]) => [key, fixed[key] ?? grams])
  const plate = (items: readonly Item[], grams: readonly number[]): Plate => {
    const foods = items.map(({ key }, i): Amount => [key, grams[i]]), sum = totals(foods, book)
    const next = items.filter((item) => item.side).map((item) => item.key)
    return {
      foods: [...foods.slice(0, foods.length - next.length), ...unknown, ...foods.slice(foods.length - next.length)],
      sides: next, totals: sum, hit: verdict(sum, goal),
    }
  }
  if (way === 'original') return plate(items, sizedRecipe(items, goal, fixed))

  let grams = fit(items, goal, fixed, [0.7, 1, 1.4], {}), now = plate(items, grams)
  // A dish without animal food stays one: plant protein goes next to it, never yoghurt.
  const plain = items.every((item) => !item.food.animal)
  const offers = sides.filter((key) => {
    const food = book.foods[key]
    return food && fixed[key] === undefined && !(plain ? food.animal : food.plain)
  })
  while (now.hit && now.sides.length < 2) {
    // The dish first uses up its own bread, rice or beans. What lies next to it only adds: it never pushes the dish's own
    // fish or meat below the recipe.
    const least: Record<string, number> = {}
    items.forEach(({ key, food, base, side }, i) => {
      if (side || (food.kind !== 'starch' && food.kind !== 'pulse' && food.kind !== 'protein')) return
      least[key] = food.kind === 'protein' ? Math.min(grams[i], base) : grams[i]
    })
    let best: Item | undefined, bestMiss = Infinity
    for (const key of offers) {
      const food = book.foods[key]
      if (items.some((item) => item.key === key || (!item.side && item.food.family && item.food.family === food.family))) continue
      const item: Item = { key, food, base: besideGrams(food), side: true }
      const tried = [...items, item], away = miss(plate(tried, fit(tried, goal, fixed, [1], least)).totals, goal)
      if (away < bestMiss) { best = item; bestMiss = away }
    }
    if (!best || bestMiss > miss(now.totals, goal) - 0.03) break
    items.push(best)
    grams = fit(items, goal, fixed, [0.7, 1, 1.4], least)
    now = plate(items, grams)
  }
  return now
}

/** The recipe's own proportions. Only the size of the portion follows the calories of the meal. */
function sizedRecipe(items: readonly Item[], goal: Goal, fixed: Fixed): number[] {
  const kcal = items.reduce((sum, { food, base, side }) => side ? sum : sum + food.kcal * base / 100, 0)
  const size = kcal ? clamp(goal.kcal / kcal, 0.6, 1.8) : 1
  return items.map(({ key, food, base, side }) => {
    const step = stepOf(food, base)
    return fixed[key] ?? (side ? base : food.kind === 'taste' || base * size < step ? pinch(base * size) : round(base * size / step) * step)
  })
}

/** Half of the salty sauces: the grams the plan takes off to keep a salty dish on the table. What the person set by `hand` stays. */
export function lessSalt(plate: Plate, goal: Goal, book: Foods, hand: readonly string[] = []): Plate | null {
  let changed = false
  const foods = plate.foods.map(([key, grams]): Amount => {
    const food = book.foods[key]
    if (hand.includes(key) || food?.kind !== 'taste' || food.salt < 4 || grams * food.salt < 40) return [key, grams]
    changed = true
    return [key, grams < 1 ? grams / 2 : Math.max(0.5, round(grams) / 2)]
  })
  if (!changed) return null
  const sum = totals(foods, book)
  return { ...plate, foods, totals: sum, hit: verdict(sum, goal) }
}

/** "Fit the rest": weighs a planned dish again. What the person set by hand stays, the other foods move. */
export function refitPlate(planned: Pick<PlannedDish, 'foods' | 'way' | 'hand'>, dish: Pick<CookbookDish, 'foods'>, goal: Goal,
  { sides, book }: Pick<Serving, 'sides' | 'book'>): Plate {
  const fixed: Record<string, number> = {}
  for (const key of planned.hand ?? []) fixed[key] = planned.foods.find(([each]) => each === key)?.[1] ?? 0
  return servePlate(dish, goal, { way: planned.way, sides, fixed, book })
}

export type Pot = Plate & { shares: { part: number; foods: Amount[]; totals: Totals; hit: Hit }[] }

/** One pot for several people. Everyone takes a share of everything, as large as their goal. */
export function sharePlate(dish: Pick<CookbookDish, 'foods'>, goals: readonly Goal[], { way, sides, book }: Serving): Pot {
  const all: Goal = { kcal: 0, protein: 0, carbs: 0, fat: 0 }
  for (const goal of goals) {
    all.kcal += goal.kcal
    all.protein += goal.protein
    all.carbs += goal.carbs
    all.fat += goal.fat
  }
  const foods: Cookbook['foods'] = {}
  for (const key of [...dish.foods.map(([key]) => key), ...sides]) {
    if (book.foods[key]) foods[key] = { ...book.foods[key], max: book.foods[key].max * goals.length }
  }
  const pot = servePlate({ foods: dish.foods.map(([key, grams]) => [key, grams * goals.length]) }, all, { way, sides, book: { foods } })
  return {
    ...pot,
    shares: goals.map((goal) => {
      const part = goal.kcal / all.kcal, own = pot.foods.map(([key, grams]): Amount => [key, grams * part])
      const sum = totals(own, book)
      return { part, foods: own, totals: sum, hit: verdict(sum, goal) }
    }),
  }
}

const isFlesh = ({ tags }: CookbookFood) => ['meat', 'fish', 'crustacean', 'mollusc'].some((tag) => tags.includes(tag))
const isAnimal = (food: CookbookFood) => food.animal ?? (isFlesh(food) || ['milk', 'egg', 'honey'].some((tag) => food.tags.includes(tag)))

/** A food from the search or a scan, with the values of its label. Without `tags` nobody knows its allergens, so it counts as all. */
export type OtherFood = { key: string; food: Pick<CookbookFood, 'id' | 'kcal' | 'protein' | 'carbs' | 'fat' | 'salt' | 'fibre' | 'source'> & Partial<CookbookFood> }

/** Grams of the new food that do the work of the old one: as much protein, or as many calories. */
function gramsInstead(base: number, old: CookbookFood | undefined, now: CookbookFood): number {
  const value = (each: CookbookFood) => now.kind === 'protein' ? each.protein : each.kcal
  const matches = old && now.kind !== 'veg' && now.kind !== 'taste' && value(old) > 0 && value(now) > 0
  const wanted = matches ? base * value(old) / value(now) : base
  return Math.max(now.step, round(clamp(wanted, 0, now.max) / now.step) * now.step)
}

/** Foods the person took off the plate. */
export const takenOff = ({ foods, hand = [] }: Pick<PlannedDish, 'foods' | 'hand'>): string[] =>
  hand.filter((key) => !foods.some(([each]) => each === key))

/** The recipe the way the person changed it: new foods in the place of the old ones, and without what they took off. */
export function changedDish(dish: CookbookDish, own: Pick<PlannedDish, 'foods' | 'hand' | 'instead'>, book: Foods): CookbookDish {
  const instead = { ...own.instead }, off = takenOff(own)
  if (!Object.keys(instead).length && !off.length) return dish
  // The person took tuna for the bought chicken, and later the app put plain chicken there: tuna it stays.
  for (const [old, plain] of Object.entries(dish.instead ?? {}).sort(([a], [b]) => inOrder(a, b))) {
    if (instead[old] && instead[old] !== plain) instead[plain] ??= instead[old]
  }
  const foods: Amount[] = [], added: CookbookFood[] = []
  for (const [old, base] of dish.foods) {
    const key = instead[old] ?? old, food = key === old ? undefined : book.foods[key]
    if (off.includes(key)) continue
    if (food) added.push(food)
    const grams = food ? gramsInstead(base, book.foods[old], food) : base, same = foods.find(([each]) => each === key)
    if (same) same[1] += grams
    else foods.push([key, grams])
  }
  return {
    ...dish, foods, instead: { ...dish.instead, ...instead }, ...(off.length && { off }),
    contains: ALLERGENS.filter((each) => dish.contains.includes(each) || added.some(({ tags }) => tags.includes(each))),
    diet: added.some(isFlesh) ? undefined : dish.diet === 'vegan' && added.some(isAnimal) ? 'vegetarian' : dish.diet,
  }
}

/** "I don't have sardines", for a food the cookbook may not have. Returns the dish and the foods it is weighed with. */
export function replaceFood(dish: CookbookDish, food: string, other: string | OtherFood, book: Foods): { dish: CookbookDish; foods: Cookbook['foods'] } {
  const old = book.foods[food], key = typeof other === 'string' ? other : other.key
  let { foods } = book
  if (typeof other !== 'string') {
    const like: CookbookFood = {
      state: 'ready', kind: old?.kind ?? 'other', step: old?.whole ? 5 : old?.step ?? 5, max: old?.max ?? 300, tags: [...ALLERGENS], ...other.food,
    }
    foods = { ...foods, [key]: { ...like, animal: isAnimal(like) } }
  }
  if (!foods[key] || key === food) return { dish, foods }
  return { dish: changedDish(dish, { foods: [], instead: { [food]: key } }, { foods }), foods }
}

/** "2 eggs", "half a tin", so nobody needs a scale. Null when the food has no unit or the amount is too far from one. */
export function measure(food: CookbookFood, grams: number): { count: number; unit: string } | null {
  if (!food.unit || !food.unitGrams || grams <= 0) return null
  const exact = grams / food.unitGrams, part = food.whole || exact >= 3 ? 1 : exact >= 1 ? 2 : 4
  const count = round(exact * part) / part
  return count && Math.abs(count - exact) <= exact * 0.2 ? { count, unit: food.unit } : null
}
