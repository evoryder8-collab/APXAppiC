import type { EatenMeal } from './goal.ts'
import { ALLERGENS, type Appliance, type Cookbook, type CookbookDish, type CookbookStep, type CookbookWords, type Keeping, type SimplePart, type SimpleStyle, type Stop } from './types.ts'

/** The simple plate: a protein, a side and a green, and only the seasoning changes with the kitchen (docs/MEAL-PREP.md). Its id says
 * everything, so a plan keeps it like any other dish. The iPhone does the same in SimplePlate.swift. */

export type SimpleChoice = { protein: string; side: string; green: string; /** Or `plain`: salt, pepper and lemon. */ kitchen: string; stop: Stop }
type Book = Pick<Cookbook, 'foods' | 'actions' | 'simple'>
type Foods = CookbookDish['foods']

export const simpleId = ({ protein, side, green, kitchen, stop }: SimpleChoice): string => ['simple', protein, side, green, kitchen, stop].join(':')

export function simpleChoice(id: string): SimpleChoice | undefined {
  const [, protein, side, green, kitchen, stop] = id.split(':'), choice = { protein, side, green, kitchen, stop: Number(stop) as Stop }
  return id === simpleId(choice) ? choice : undefined
}

type Made = SimpleChoice & { parts: SimplePart[]; style: SimpleStyle; top: Foods; onProtein: Foods; now: (food: string) => string }

function madeOf(id: string, { simple }: Pick<Cookbook, 'simple'>): Made | undefined {
  const choice = id.startsWith('simple:') ? simpleChoice(id) : undefined
  if (!simple || !choice) return undefined
  const { protein, side, green, kitchen, stop } = choice, style = simple.kitchens[kitchen]
  const parts = [simple.proteins[protein]?.[stop], simple.sides[side]?.[stop], simple.greens[green]?.[stop]]
  if (!style?.foods || parts.some((part) => !part)) return undefined
  const cut = style.prep?.flatMap(([, foods]) => foods) ?? [], salted: Foods = [['salt', style.salt], ['pepper_black', 0.5]]
  const spice = stop === 3 ? style.marinade : stop ? style.foods.filter(([food]) => style.rub?.includes(food)) : []
  return {
    ...choice, parts, style, onProtein: stop ? [...salted, ...spice] : [], now: (food) => (kitchen === 'pure' && simple.pure[food]) || food,
    top: stop ? style.foods.filter(([food]) => !spice.some(([each]) => each === food)) : style.quick ?? style.foods.filter(([food]) => !cut.includes(food)),
  }
}

/** The dish an id stands for. Undefined for an id of a newer app, and the plan leaves such a meal as it is. */
export function simpleDish(id: string, book: Book): CookbookDish | undefined {
  const made = madeOf(id, book)
  if (!made) return undefined
  const { protein, side, green, kitchen, stop, parts, style, top, onProtein, now } = made, grams = new Map<string, number>()
  for (const [food, amount] of [...parts.flatMap(({ foods }) => foods), ...top, ...onProtein]) grams.set(now(food), (grams.get(now(food)) ?? 0) + amount)
  const foods: Foods = [...grams], tags = new Set(foods.flatMap(([food]) => book.foods[food].tags)), has = (...some: string[]) => some.some((tag) => tags.has(tag))

  const steps = (all: CookbookStep[]) => all.map(([action, list, ...rest]): CookbookStep => [action, list.flatMap((food) => food === '*' ? onProtein.map(([each]) => each) : [now(food)]), ...rest])
  const only = (list: readonly string[] | undefined) => list?.filter((food) => [...top, ...onProtein].some(([each]) => each === food)) ?? []
  const cut = stop ? (style.prep ?? []).map(([action, list]): CookbookStep => [action, only(list)]).filter(([, list]) => list.length) : []
  const own = steps(parts[0].steps), soaked = own.findIndex(([action]) => action === 'marinate') + 1, beside = parts.slice(1), isSlow = ({ wait }: SimplePart) => wait >= 10
  const sauce = style.dress?.filter((food) => top.some(([each]) => each === food)) ?? [], isSauce = sauce.length > 1, on = top.map(([food]) => food).filter((food) => !isSauce || !sauce.includes(food))
  const all: CookbookStep[] = [
    ...(soaked ? cut : []), ...own.slice(0, soaked), ...steps(beside.filter(isSlow).flatMap((part) => part.steps)), ...(soaked ? [] : cut), ...own.slice(soaked),
    ...steps(beside.filter((part) => !isSlow(part)).flatMap((part) => part.steps)), ...(isSauce ? [['dress', sauce] as CookbookStep] : []), ...(on.length ? [['top', on] as CookbookStep] : []),
  ]

  const cuts = cut.reduce((sum, [, list]) => sum + list.length, 0), add = (what: 'work' | 'head') => parts.reduce((sum, part) => sum + part[what], 0)
  const work = 2 + add('work') + (stop ? 1 + cuts : 1), wait = Math.max(work, 4 + Math.max(...parts.map((part) => part.wait)))
  const effort = work + (wait - work) / 5 + add('head') + cuts // docs/MEAL-PLAN.md: what one plate asks of a cook
  const needs = [...new Set(all.flatMap(([action]) => book.actions[action].needs ?? []))].sort() as Appliance[]
  // Chicken, rice and salad was photographed for every kitchen, every other mix once, without a seasoning.
  const isPhotographed = protein === 'chicken' && side === 'rice' && green === 'salad' && kitchen !== 'plain' && style.foods.every(([food]) => grams.has(food))
  const photo = isPhotographed ? `simple-${kitchen}` : parts.every((part) => part.shown) ? `simple-${protein}-${side}-${green}` : undefined
  return {
    id, kitchen: kitchen === 'plain' ? 'mixed' : kitchen, stop, score: Math.round(100 * 2 ** (-effort / 40)), work, wait, serves: stop ? 2 : 1, meal: 'dinner', foods,
    contains: ALLERGENS.filter((each) => tags.has(each)), needs, steps: all, ...(photo && { photo }), ...(has('alcohol') && { alcohol: true }),
    ...(!has('meat', 'beef', 'pork', 'fish', 'crustacean', 'mollusc') && { diet: has('milk', 'egg', 'honey') || foods.some(([food]) => book.foods[food].animal) ? 'vegetarian' : 'vegan' }),
    ...(all.filter(([action]) => action === 'roast').length === 1 && { airFryer: true }), // one tray for two fits into one basket
  }
}

/** How a simple plate keeps in a box: the salad and what goes on top wait for the day it is eaten. Undefined for any other dish and
 * for the first stop, where nothing is cooked. */
export function simpleKeeps(id: string, { simple }: Pick<Cookbook, 'simple'>): Keeping['dishes'][string] | undefined {
  const made = madeOf(id, { simple })
  if (!made?.stop) return undefined
  const inside = [...made.parts.filter((part) => !part.raw).flatMap(({ foods }) => foods), ...made.onProtein].map(([food]) => made.now(food))
  const later = [...made.parts.filter((part) => part.raw).flatMap(({ foods }) => foods), ...made.top].map(([food]) => made.now(food))
  return { ...Object.assign({}, ...made.parts.map(({ box }) => box)), fresh: [...new Set(later)].filter((food) => !inside.includes(food)) }
}

/** "Chicken, rice and salad, seasoned the Thai way." Undefined for any other dish: its name stands in names/<lang>.json. */
export function simpleName(id: string, { simple }: Pick<CookbookWords, 'simple'>): string | undefined {
  const choice = simpleChoice(id)
  if (!simple || !choice) return undefined
  const { protein, side, green, kitchen, stop } = choice, part = (each: string) => simple.parts[`${each}:${stop}`] ?? simple.parts[each]
  const words: Record<string, string | undefined> = { protein: part(protein), side: part(side), green: part(green), style: simple.styles[kitchen] }
  return Object.values(words).every(Boolean) ? simple.name.replace(/\{(\w+)\}/g, (_, key) => words[key]!) : undefined
}

/** How many of these meals had each part on the plate. The first food of a part is the one it is known by. */
export function oftenEaten(eaten: readonly EatenMeal[], parts: Record<string, SimplePart[]>, { simple }: Pick<Cookbook, 'simple'>): Map<string, number> {
  return new Map(Object.entries(parts).map(([part, ways]) => {
    const known = [...ways.map(({ foods }) => foods[0][0]), ...simple?.also[part] ?? []]
    return [part, eaten.filter(({ foods }) => foods.some(([food]) => known.includes(food))).length]
  }))
}
