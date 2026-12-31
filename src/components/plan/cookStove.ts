import type { Learned } from '../../lib/cookbook/cook.ts'
import type { CookRun } from '../../lib/cookbook/cookRun.ts'
import type { Appliance, CookbookFood, PlanMeal, PlannedDish } from '../../lib/cookbook/types.ts'
import type { LoggedDish } from './IngredientsSheet.tsx'

/** What this person cooks right now, kept in this browser, because the pan is not in two kitchens. A reload loses nothing.
 * The iPhone keeps the same in CookStove.swift. */

export type CookMeal = {
  day: string; meal: PlanMeal; name: string
  /** The whole pot, the way the dish page showed it. */
  pot: PlannedDish
  /** The tools of this kitchen, which decide the steps. */
  appliances: Appliance[]
  /** Foods from a search or a scan, which the cookbook does not know. */
  others: Record<string, { food: CookbookFood; name: string }>
  /** How many plates and boxes the amounts are for. */
  plates: number
  /** What "Let's eat" logs: this person's own share. Null when someone else eats all of it. */
  logged: LoggedDish | null
  /** The pot of the plan that is cooked here. After its last step come the boxes. */
  batch?: string
}
export const COOK_PAGE = '/meal-plan/cook'
/** The dish someone tapped "Cook it now" on travels with the address, so a reload still knows it. */
export type CookAsked = { owner: string; meal: CookMeal }
export type CookingMeal = CookMeal & {
  /** What this stove had taught before the first tap. What it teaches now is for the next time, or a clock would move twice. */
  learned: Learned
  run: CookRun
  /** The last tap. */
  touched: number
  /** How it was before that tap, because hands are wet and fingers slip. The next tap forgets it. */
  before?: { run: CookRun; learned: Learned }
}
export type Stove = { cooking: CookingMeal | null; learned: Learned }

/** Nobody stands at the stove for so long, and nobody is called for yesterday's rice. */
const FORGOTTEN = 12 * 60 * 60_000
const key = (what: 'cooking' | 'learned' | 'told', owner: string) => `fitrmax.cook-along.${what}.${owner}`

const read = (what: 'cooking' | 'learned' | 'told', owner: string): unknown => {
  try { return JSON.parse(localStorage.getItem(key(what, owner)) ?? 'null') } catch { return null }
}
/** False when this browser keeps nothing, or has no room left. */
const write = (what: 'cooking' | 'learned' | 'told', owner: string, value: unknown): boolean => {
  try {
    if (value === null) localStorage.removeItem(key(what, owner))
    else localStorage.setItem(key(what, owner), JSON.stringify(value))
    return true
  } catch { return false }
}

const isMeal = (value: unknown): value is CookingMeal => {
  const { pot, run, touched, appliances } = (value ?? {}) as Partial<CookingMeal>
  return typeof pot?.dish === 'string' && Array.isArray(pot.foods) && Array.isArray(appliances) && !!run && typeof touched === 'number'
}

export const isForgotten = ({ touched }: Pick<CookingMeal, 'touched'>, now: number): boolean => now - touched > FORGOTTEN

/** A meal of a later day that is eaten now counts for today, as on the iPhone. */
export const eatenOn = (day: string, today: string): string => day < today ? day : today

export function readStove(owner: string | undefined, now = Date.now()): Stove {
  if (!owner) return { cooking: null, learned: {} }
  const cooking = read('cooking', owner)
  return { cooking: isMeal(cooking) && !isForgotten(cooking, now) ? cooking : null, learned: read('learned', owner) as Learned | null ?? {} }
}

/** False when a reload would not know it any more. The page itself still does. */
export function saveStove(owner: string, { cooking, learned }: Stove): boolean {
  write('learned', owner, learned)
  return write('cooking', owner, cooking)
}

/** The last tap was a mistake. Only one goes back, and the very first one had taken the stove. */
export function takeBack({ cooking, learned }: Stove, now: number): Stove {
  if (!cooking?.before) return { cooking, learned }
  const { before, ...meal } = cooking
  return { cooking: Object.keys(before.run).length ? { ...meal, run: before.run, touched: now } : null, learned: before.learned }
}

export const isSameMeal = (a: CookMeal, b: CookMeal): boolean => a.day === b.day && a.meal === b.meal && a.pot.dish === b.pot.dish

/** That a browser calls only while the page is open is said once. */
export const wasTold = (owner: string): boolean => read('told', owner) === true
export const saveTold = (owner: string) => write('told', owner, true)
