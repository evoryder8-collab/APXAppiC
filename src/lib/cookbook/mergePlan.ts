import { findDish } from './dish.ts'
import { isLeftOut } from './eater.ts'
import { ALLERGENS, APPLIANCES, type Box, type Cookbook, type Diet, type MealPlan, type OwnRecipe, type PlanAnswers, type PlannedDish } from './types.ts'

/** Two phones changed the same plan. shared/cookbook/merge-cases.json holds the rules, for this file and for PlanMerge.swift. */

type Book = Pick<Cookbook, 'foods' | 'dishes'>
type Rule = (base: unknown, mine: unknown, theirs: unknown) => unknown
type Fields = Record<string, unknown>

const STRICTER: Diet[] = ['everything', 'no_pork', 'pescatarian', 'vegetarian', 'vegan']

/** The same JSON, in whatever order its keys stand. */
export function sameJSON(a: unknown, b: unknown): boolean {
  if (a === b) return true
  if (!a || !b || typeof a !== 'object' || typeof b !== 'object' || Array.isArray(a) !== Array.isArray(b)) return false
  const keys = Object.keys(a)
  return keys.length === Object.keys(b).length
    && keys.every((key) => key in b && sameJSON((a as Fields)[key], (b as Fields)[key]))
}

/** What only one side changed is taken from that side. When both did, mine is the later save. */
const pick: Rule = (base, mine, theirs) => sameJSON(mine, base) ? theirs : mine

const eachField = (rule: (key: string) => Rule): Rule => (base, mine, theirs) => {
  const b = (base ?? {}) as Fields, m = (mine ?? {}) as Fields, t = (theirs ?? {}) as Fields
  const all = Object.keys({ ...t, ...m }).map((key) => [key, rule(key)(b[key], m[key], t[key])] as const)
  return Object.fromEntries(all.filter(([, value]) => value !== undefined))
}

/** A list both sides changed keeps the entries of both. `rule` is for an entry both have. */
const unite = (key: (entry: unknown) => unknown = (entry) => entry, rule: Rule = pick): Rule => (base, mine, theirs) => {
  if (sameJSON(mine, base)) return theirs
  if (sameJSON(theirs, base)) return mine
  const m = (mine ?? []) as unknown[], t = (theirs ?? []) as unknown[]
  const twin = (list: unknown[], entry: unknown) => list.find((other) => sameJSON(key(other), key(entry)))
  return [
    ...t.map((entry) => {
      const own = twin(m, entry)
      return own === undefined ? entry : rule(twin((base ?? []) as unknown[], entry), own, entry)
    }),
    ...m.filter((entry) => twin(t, entry) === undefined),
  ]
}
// The iPhone writes ids in capitals.
const id = (entry: unknown) => (entry as { id: string }).id.toLowerCase()
const byId = unite(id)

/** One device adds peanuts to a recipe while the other gives it a new name. Both stay, or nobody would know about the peanuts. */
const recipe = eachField((key) => key === 'foods' ? unite((entry) => (entry as unknown[])[0]) : key === 'unknown' ? unite() : pick)

/** When both sides changed a box, it is gone if either says so. */
const box: Rule = (base, mine, theirs) =>
  !sameJSON(mine, base) && !sameJSON(theirs, base) && !(mine as Box).gone && (theirs as Box).gone ? theirs : pick(base, mine, theirs)

const strictest: Rule = (base, mine, theirs) =>
  sameJSON(mine, base) ? theirs : sameJSON(theirs, base) ? mine
    : STRICTER[Math.max(STRICTER.indexOf(mine as Diet), STRICTER.indexOf(theirs as Diet))]

const ANSWERS: Record<string, Rule> = { leaveOut: unite(), diet: strictest, guests: byId }
const mergeAnswers = eachField((key) => ANSWERS[key] ?? pick)

/** What was ticked and unticked on a list that showed `seen`, put on what stands there by now. In one order, so ticking something
 * off and on again changes nothing. */
export function ticked<T>(order: readonly T[], seen: T[], now: T[], theirs: T[]): T[] {
  const all = [...new Set([...order, ...theirs, ...seen, ...now])], isTouched = (each: T) => now.includes(each) !== seen.includes(each)
  return all.some(isTouched) ? all.filter((each) => (isTouched(each) ? now : theirs).includes(each)) : theirs
}

/** The answers given on a page that showed `seen`, put on those another tab of this browser may have saved since. */
export const answersOn = (seen: PlanAnswers, now: PlanAnswers, theirs: PlanAnswers): PlanAnswers => ({
  ...mergeAnswers(seen, now, theirs) as PlanAnswers,
  leaveOut: ticked(ALLERGENS, seen.leaveOut, now.leaveOut, theirs.leaveOut), appliances: ticked(APPLIANCES, seen.appliances, now.appliances, theirs.appliances),
})

function forbids(diet: Diet, tags: string[], animal?: boolean): boolean {
  const has = (...some: string[]) => some.some((tag) => tags.includes(tag))
  if (diet === 'everything') return false
  if (diet === 'no_pork') return has('pork')
  return has('meat', 'beef', 'pork') || diet !== 'pescatarian' && has('fish', 'crustacean', 'mollusc')
    || diet === 'vegan' && (!!animal || has('milk', 'egg', 'honey'))
}

/** `planned` are the answers everyone who holds this meal had. What the merge adds to them, the meal must prove to fit:
 * unknown counts as "contains it". For the rest the plan may have replaced a food, so there only known foods can speak against it. */
function mayStay(meal: PlannedDish, planned: PlanAnswers[], answers: PlanAnswers, recipes: OwnRecipe[], book: Book): boolean {
  const own = meal.dish.startsWith('own:'), recipe = recipes.find(({ id }) => `own:${id}`.toLowerCase() === meal.dish.toLowerCase())
  if (own && !recipe) return false
  if (recipe?.unknown?.length && (answers.leaveOut.length || answers.diet !== 'everything')) return false
  const foods = [...meal.foods.map(([key]) => key), ...meal.sides ?? []].map((key) => book.foods[key])
  if (foods.some((food) => food && isLeftOut(answers.leaveOut, food.tags))) return false
  const added = answers.leaveOut.filter((each) => planned.some((had) => !had.leaveOut.includes(each)))
  const stricter = planned.some((had) => STRICTER.indexOf(had.diet) < STRICTER.indexOf(answers.diet))
  if (!added.length && !stricter) return true
  const dish = findDish(meal.dish, [], book)
  if (!own && (!dish || isLeftOut(added, dish.contains)
    || stricter && (answers.diet === 'vegan' && dish.diet !== 'vegan' || answers.diet === 'vegetarian' && !dish.diet))) return false
  return foods.every((food) => food && !(stricter && forbids(answers.diet, food.tags, food.animal)))
}

/** What a person set in a meal: the dish they chose, how it is cooked, what they replaced or took off, and the grams they set. */
function byHand(meal?: PlannedDish): unknown {
  if (!meal) return null
  const { dish, way, instead = {}, hand = [], mine } = meal, set = meal.foods.filter(([food]) => hand.includes(food))
  return mine || set.length ? [dish, way, instead, hand, set] : null
}

/** How much a person had to do with what one side did to a meal: 3 they chose it, 2 they took it away, 1 their new answers brought it,
 * 0 the plan weighed or filled it by itself, which every device does after a big lunch or on a new day. */
function said(before: PlannedDish | undefined, now: PlannedDish | undefined, isAnswered: boolean): number {
  const chosen = byHand(now)
  return chosen && !sameJSON(chosen, byHand(before)) ? 3 : before && !now ? 2 : isAnswered ? 1 : 0
}

/** `base` is the plan both sides started from. Fields this app does not know go through like every other. */
export function mergePlan(base: MealPlan | null, mine: MealPlan, theirs: MealPlan, book: Book): MealPlan {
  const answers = mergeAnswers(base?.answers, mine.answers, theirs.answers) as PlanAnswers
  const recipes = unite(id, recipe)(base?.recipes, mine.recipes, theirs.recipes) as OwnRecipe[]
  const isAnswered = (side: MealPlan) => !sameJSON(side.answers, base?.answers)
  const [iAnswered, theyAnswered] = [isAnswered(mine), isAnswered(theirs)]
  const meal: Rule = (before, m, t) => {
    const [was, own, other] = [before, m, t] as (PlannedDish | undefined)[]
    const chosen = !sameJSON(t, before) && said(was, other, theyAnswered) > said(was, own, iAnswered) ? t : pick(before, m, t)
    if (chosen === undefined) return undefined
    const held = [[before, base?.answers], [m, mine.answers], [t, theirs.answers]] as [PlannedDish | undefined, PlanAnswers][]
    const fits = (each: unknown) => each !== undefined
      && mayStay(each as PlannedDish, held.filter(([other]) => sameJSON(other, each)).map(([, had]) => had), answers, recipes, book)
    return [chosen, m, t].find(fits)
  }
  const days = eachField(() => eachField(() => meal))(base?.days, mine.days, theirs.days) as MealPlan['days']
  const rules: Record<string, Rule> = {
    answers: () => answers,
    // The meals may come from both sides. With the other side's target, a device that has a new one weighs them all.
    madeFor: (_base, m, t) => t ?? m,
    recipes: () => recipes,
    swaps: unite(),
    bought: eachField(() => unite()),
    batches: unite(id, eachField((key) => key === 'boxes' ? unite(id, box) : pick)),
    days: () => Object.fromEntries(Object.entries(days).filter(([, meals]) => Object.keys(meals).length)),
  }
  return eachField((key) => rules[key] ?? pick)(base, mine, theirs) as MealPlan
}
