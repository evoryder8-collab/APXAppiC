import type { Cookbook, CookbookFood, CookbookStep, PlannedDish } from './types'

/** What must be done before what. A recipe says it only by its order and by the foods it names, so this follows every food through
 * the recipe: which foods lie together by now, and in which pan or pot. Two steps are free of each other only when that proves it.
 * Where it does not, the later step waits for the earlier one, as in the recipe. The iPhone does the same in CookSteps.swift. */

export type Place = 'pan' | 'pot' | 'grill' | 'oven' | 'air_fryer' | 'microwave' | 'rice_cooker' | 'toaster' | 'kettle' | 'stand'
/** How an action behaves in the kitchen (shared/cookbook/cooking.json). `hands` in tenths of a minute, `heat` from 1 to 9. */
export type CookingAction = {
  kind: 'board' | 'bowl' | 'stand' | 'pan' | 'pot' | 'oven' | 'self' | 'plate'
  hands: number; place?: Place; heat?: number; minutes?: number
  /** What the food looks like afterwards, and how it looks when it is done. */
  form?: string; look?: string
  /** Takes the food out of its pan or pot. */
  empties?: true
  /** Liquid stands in the pot from now on, so nothing can be fried in it. */
  wet?: true
  /** Always a pan or pot of its own, or always into the one that is on. */
  own?: true; joins?: true
  /** Without a liquid of its own the water is poured away, so nothing else is in that pot. */
  drained?: true
  /** Goes into water that boils already. */
  boils?: true
  /** Has a lid on and wants to be left alone. */
  covered?: true
  /** A whole piece is turned once. */
  turns?: true
}
export type Cooking = { actions: Record<string, CookingAction>; liquid: string[]; wilts: string[]; noodles: string[]; shells: string[] }

export type CookStep = {
  action: string; foods: string[]; minutes?: number; degrees?: number; water?: number
  /** Everything that lies together with it now, itself included. */
  holds: string[]
  /** Steps that must be over first. */
  after: number[]
  /** The step before in the same pan or pot. It goes on without a break. */
  goesOn?: number
  /** The water is poured away in the end. */
  drains?: true
  /** Nothing in the recipe says whether this is the same pan or pot, so its order stands. */
  unsure?: true
  /** Touches raw meat, fish or seafood on the board or with the hands. */
  raw?: true
  /** Neither it nor anything before it needs heat. */
  cold: boolean
}

const ANIMAL = ['meat', 'fish', 'crustacean', 'mollusc']
export const isRaw = (food: string, { foods }: Pick<Cookbook, 'foods'>): boolean =>
  foods[food]?.state === 'raw' && !foods[food].tags.includes('egg') && foods[food].tags.some((tag) => ANIMAL.includes(tag))

type StandIn = CookbookFood & { like?: string }
/** The key of the food, or of the raw one it stands in for. */
export const likeOf = (food: string, { foods }: Pick<Cookbook, 'foods'>): string => (foods[food] as StandIn | undefined)?.like ?? food
/** What came from a search or a scan has no state anybody knows. In the place of a raw food of the recipe it counts as that one, so
 * it is cooked, looked at and called like it. */
export function bookOf({ instead = {} }: Pick<PlannedDish, 'instead'>, book: Cookbook): Cookbook {
  const foods: Record<string, StandIn> = { ...book.foods }
  for (const old of Object.keys(instead).sort()) {
    const now = instead[old], was = book.foods[old]
    if (was?.state !== 'raw' || foods[now]?.id.toLowerCase() !== now || isRaw(now, { foods })) continue
    foods[now] = { ...foods[now], state: 'raw', kind: was.kind, tags: was.tags, like: old }
  }
  return { ...book, foods }
}

/** `drains`: its water is poured away, so the food moves on to another one. */
type Pot = { wet: boolean; own: boolean; covered: boolean; drains: boolean; last: number; open: boolean }
type Lot = { foods: Set<string>; last: number; pot?: Pot }

export function cookSteps(recipe: readonly CookbookStep[], book: Pick<Cookbook, 'foods'>, cooking: Cooking): CookStep[] {
  const steps: CookStep[] = [], handled = new Map<string, number>(), named = new Map<string, number>(), lots = new Set<Lot>(), pots: Pot[] = [], heated = new Set<string>()
  const light = (food: string) => ['taste', 'fat'].includes(book.foods[food]?.kind)
  const lotOf = (food: string) => [...lots].find((lot) => lot.foods.has(food))
  /** The lots a step means. Salt or oil means one only where nothing else is named, or where the lot is nothing but such things. */
  const meant = (foods: string[]) => {
    const alone = foods.every(light), found = new Set<Lot>()
    for (const food of foods) {
      const lot = lotOf(food)
      if (lot && (alone || !light(food) || [...lot.foods].every(light))) found.add(lot)
    }
    return found
  }
  const everything = (without: ReadonlySet<string>) => new Set<Lot>([
    ...lots, ...[...handled].filter(([food]) => !lotOf(food) && !without.has(food)).map(([food, last]) => ({ foods: new Set([food]), last })),
  ])
  const join = (found: Iterable<Lot>, foods: string[], pot?: Pot) => {
    const lot: Lot = { foods: new Set(foods), last: steps.length, pot }
    for (const each of found) {
      for (const food of each.foods) lot.foods.add(food)
      lots.delete(each)
    }
    lots.add(lot)
    return lot
  }
  const add = (step: Omit<CookStep, 'after' | 'cold' | 'holds'>, after: Iterable<number>, holds: Iterable<string>) => {
    const { kind } = cooking.actions[step.action], own = step.foods.map((food) => named.get(food)).filter((each) => each !== undefined)
    const before = [...new Set([...after, ...own])].sort((a, b) => a - b)
    const held = [...holds].sort(), raw = (['board', 'bowl', 'plate'].includes(kind) && !['season', 'whisk', 'blend'].includes(step.action)) && (step.foods.length ? step.foods : held).some((food) => isRaw(food, book) && !heated.has(food))
    if (!['board', 'bowl', 'stand', 'plate'].includes(kind)) for (const food of held) heated.add(food)
    for (const food of step.foods) named.set(food, steps.length)
    steps.push({ ...step, holds: held, after: before, ...(raw && { raw }), cold: ['board', 'bowl', 'stand'].includes(kind) && before.every((each) => steps[each].cold) })
  }

  let topped: number | undefined
  recipe.forEach(([action, foods, number, degrees], at) => {
    const how = cooking.actions[action], next = recipe[at + 1]
    // Water goes into the pot or the dough of the next step.
    if (action === 'add_water' && next && (!foods.length || foods.some((food) => next[1].includes(food)))) return
    const poured = recipe[at - 1]?.[0] === 'add_water' && (!recipe[at - 1][1].length || recipe[at - 1][1].some((food) => foods.includes(food))) ? recipe[at - 1] : undefined
    const water = action === 'add_water' ? number! : poured?.[2] ?? undefined
    const step = { action, foods, ...(action !== 'add_water' && number && { minutes: number }), ...(degrees && { degrees }), ...(water && { water }) }

    if (how.kind === 'board' && foods.length) {
      // Every food by itself, so what is still cold need not wait for what comes out of the pot, and raw meat comes last.
      const groups = [foods.filter((food) => !lotOf(food) && !isRaw(food, book)), foods.filter((food) => !lotOf(food) && isRaw(food, book)), foods.filter(lotOf)]
      for (const group of groups) {
        if (!group.length) continue
        const found = [...meant(group)]
        add({ ...step, foods: group }, found.map(({ last }) => last), group)
        for (const lot of found) {
          lot.last = steps.length - 1
          if (action === 'drain' && lot.pot) lot.pot.open = false
        }
        for (const food of group) if (!found.some((lot) => lot.foods.has(food))) handled.set(food, steps.length - 1)
      }
      return
    }

    // "On top", "season with it", "pour over": they mean what came before, unless the sauce is named again and so stands by itself.
    const isSauce = foods.every((food) => light(food) && !lotOf(food)) && !recipe.slice(at + 1).some(([, later]) => later.some((food) => foods.includes(food)))
    const onAll = !foods.length || action === 'top' || (isSauce && at > 0 && ['season', 'dress', 'coat'].includes(action)) || (action === 'mix' && foods.length === 1 && at > 0)
    if (action === 'side') return add(step, [...meant(foods)].map(({ last }) => last), foods)

    // Tomatoes that were only cut and come up again later are for the salad, not in the pot. Whatever is mixed takes them all.
    const later = new Set(how.kind === 'bowl' && !['season', 'dress', 'coat'].includes(action) ? [] : recipe.slice(at + 1).flatMap(([, named]) => named))
    const found = onAll ? everything(later) : meant(foods), wanted = new Set([...found].flatMap(({ pot }) => pot?.open ? [pot] : []))
    if (how.kind !== 'pan' && how.kind !== 'pot') {
      const pot = [...wanted].sort((a, b) => b.last - a.last)[0], stays = how.kind === 'bowl' && !how.empties
      if (!stays) for (const each of wanted) each.open = false
      const lasts = [...found].map(({ last }) => last), lot = join(found, foods, stays ? pot : undefined)
      if (action === 'top') {
        // Basil on the soup, then cheese on the toast: a second topping means what was made after the first one.
        for (const between of topped === undefined ? [] : steps.slice(topped + 1)) {
          if (cooking.actions[between.action].kind !== 'board' && !between.after.includes(topped!)) between.after.push(topped!)
        }
        topped = steps.length
      }
      add(step, lasts, lot.foods)
      return
    }

    // On the stove: which pan or pot?
    const open = pots.filter((pot) => pot.open).sort((a, b) => b.last - a.last)
    const shared = open.filter((pot) => !pot.own), into = shared.length ? [shared[0], ...(open[0].own && !open[0].covered ? [open[0]] : [])] : open.slice(0, 1)
    const isWatered = water !== undefined && !!poured?.[1].length, isDry = !how.wet
    // Greens may go into the water of the potatoes, but no gravy is boiled down in it, and a sauce is stirred in once it is poured away.
    const fits = (pot: Pot) => !(isDry && pot.wet) && !(pot.drains && (action === 'reduce' || shared.length > 0 || !how.joins))
    let unsure = false
    if (how.joins || !foods.length) {
      if (!wanted.size || how.joins) for (const pot of into) if (fits(pot)) wanted.add(pot)
      unsure = into.length > 1
    } else if (![...wanted].some(fits) && !isWatered && !(how.own && !(action === 'steam' && foods.some((food) => cooking.shells.includes(likeOf(food, book)))))) {
      const hasLiquid = water !== undefined || foods.some((food) => cooking.liquid.includes(food))
      const joins = (isDry ? shared.slice(0, 1) : how.drained && !hasLiquid ? [] : shared).filter(fits)
      for (const pot of joins) wanted.add(pot)
      unsure = joins.length > 0
    }
    const lasts = [...found].map(({ last }) => last)
    for (const lot of lots) if (lot.pot && wanted.has(lot.pot)) { found.add(lot); lasts.push(lot.last) }
    const first = [...wanted].filter(fits).sort((a, b) => Number(a.own) - Number(b.own) || b.last - a.last)[0]
    const goesOn = first && [...found].every((lot) => lot.pot !== first || lot.last === first.last) ? first.last : undefined
    for (const pot of wanted) if (pot !== first) pot.open = false
    if (first?.drains && action === 'stir_in') {
      first.drains = false
      unsure ||= !foods.some(lotOf)
    }
    const drains = !!how.drained && !water && !foods.some((food) => cooking.liquid.includes(food))
    const pot: Pot = first ?? { own: !!how.own || drains || isWatered, drains, covered: !!how.covered, wet: false, last: 0, open: true }
    if (!first) pots.push(pot)
    pot.wet ||= !!how.wet || water !== undefined
    pot.last = steps.length
    const lot = join(found, foods, pot)
    add({ ...step, ...(goesOn !== undefined && { goesOn }), ...(pot.drains && { drains: true as const }), ...(unsure && { unsure: true as const }) }, lasts, lot.foods)
  })
  return steps
}
