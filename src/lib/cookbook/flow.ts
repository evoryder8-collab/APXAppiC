import { displayFoodName, type FoodRecord } from '../food.ts'
import type { IntroLanguage } from '../introLanguage.ts'
import { bend } from './day.ts'
import { goalOf, inTime, mealShare, stillToCome, type PlanFacts } from './goal.ts'
import { isMain, type GaveWay } from './limits.ts'
import { addDays, daysBetween, inOrder, minuteOfDay } from './numbers.ts'
import { guestFacts, otherFood } from './serving.ts'
import { MEALS } from './shopping.ts'
import { setTable, weighAgain } from './table.ts'
import { ALLERGENS, type Cookbook, type CookbookWords, type MealPlan, type OwnRecipe, type PlanAnswers, type PlanMeal, type PlannedDish } from './types.ts'
import { clearPlan, fillPlan } from './week.ts'

/** What the screens around the plate decide: which meal comes next, when the plan goes on by itself, and what a swap or a break
 * leaves in it. The iPhone does the same in MealPlanFlow.swift. */

export type Spot = { day: string; meal: PlanMeal }

/** With fewer days than this after today, the plan goes on by itself. */
const DAYS_IN_FRONT = 3
export const WEEK = 7
/** A meal stands as the next one until this many minutes after its time. */
const LATE = 60

/** The days of the plan from today on that have a meal. */
export const daysAhead = (plan: MealPlan, today: string): string[] =>
  Object.keys(plan.days).filter((day) => day >= today && Object.keys(plan.days[day]).length > 0).sort(inOrder)

export type Tended = { plan: MealPlan; gaveWay: GaveWay[] }

/** Where the plan is filled from: today, or the day a break ends. A break ends with a whole day of the plan, so a later day with
 * nothing but what the person chose is none. */
const fillsFrom = (plan: MealPlan, today: string): string => {
  const [first] = daysAhead(plan, today)
  return first && Object.values(plan.days[first]).some(({ mine, hand }) => !mine && !hand?.length) ? first : today
}

function filled(plan: MealPlan, start: string, days: number, today: string, facts: PlanFacts, book: Cookbook): Tended {
  const next = fillPlan(plan, start, days, start === today ? facts : { ...facts, now: undefined }, book)
  return { plan: start === today ? bend(next.plan, today, facts.eaten ?? [], facts, book) : next.plan, gaveWay: next.gaveWay }
}

/** Brings the plan up to today: the next days when few are left, new grams when the target or lunch was another one, and nothing
 * the person leaves out by now. Twice in a row changes nothing more. A break ends on its own day, not earlier. */
export function tended(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): Tended {
  // A recipe with a food only another device knows would be thrown out here, and then there too.
  if (unknownFoods(plan, book, today).length) return { plan, gaveWay: [] }
  const start = fillsFrom(plan, today), last = daysAhead(plan, today).at(-1), goesOn = !last || daysBetween(today, last) < DAYS_IN_FRONT
  return filled(plan, start, goesOn ? Math.max(1, WEEK - daysBetween(today, start)) : daysBetween(start, last) + 1, today, facts, book)
}

/** The plan only got new days at its end, nothing else was missing. */
export const wentOn = (before: MealPlan, after: MealPlan, today: string): boolean => {
  const old = daysAhead(before, today), meals = (plan: MealPlan, day: string) => Object.keys(plan.days[day] ?? {}).length
  return old.length > 0 && old.every((day) => meals(before, day) === meals(after, day)) && daysAhead(after, today).length > old.length
}

/** The plan with other answers. Its days are filled again with them in the same step, except for what was eaten and what the
 * person chose, so a dish with something they just left out is never seen again. */
export function answered(plan: MealPlan, change: Partial<PlanAnswers>, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const next: MealPlan = { ...plan, answers: { ...plan.answers, ...change } }
  const moved = (Object.keys(change) as (keyof PlanAnswers)[]).filter((key) => JSON.stringify(change[key]) !== JSON.stringify(plan.answers[key]))
  if (moved.every((key) => key === 'guests')) return next
  if (moved.every((key) => key === 'guests' || key === 'way')) { // the same dishes, only weighed the other way
    const table = setTable(next, facts, book)
    for (const day of daysAhead(plan, today)) {
      next.days = { ...next.days, [day]: { ...next.days[day] } }
      for (const meal of MEALS) {
        const planned = next.days[day][meal]
        if (planned && (day > today || stillToCome(day, meal, facts))) next.days[day][meal] = weighAgain({ ...planned, way: next.answers.way }, goalOf(day, meal, facts), null, table)
      }
    }
    return next
  }
  const cleared = clearPlan(next, today)
  for (const meal of MEALS) {
    const planned = plan.days[today]?.[meal]
    if (planned && !stillToCome(today, meal, facts)) cleared.days[today] = { ...cleared.days[today], [meal]: planned }
  }
  const start = fillsFrom(plan, today), last = daysAhead(plan, today).at(-1) ?? today
  return filled(cleared, start, Math.max(WEEK - daysBetween(today, start), daysBetween(start, last) + 1), today, facts, book).plan
}

/** The meals of one day in the order they are eaten. */
export const mealsOn = (plan: MealPlan, day: string, facts: PlanFacts): PlanMeal[] =>
  inTime(facts).map((each) => each.meal).filter((meal) => plan.days[day]?.[meal])

/** The next meal of the plan, today or on the first day that has one. */
export function nextMeal(plan: MealPlan, today: string, facts: PlanFacts, onlyMain = false): Spot | null {
  const now = facts.now ? minuteOfDay(facts.now) : 0, on = facts.meals.map((each) => each.meal)
  for (const day of daysAhead(plan, today)) {
    const next = inTime(facts).find(({ meal, time }) => plan.days[day][meal] && (!onlyMain || isMain(meal, on))
      && (day !== today || (stillToCome(day, meal, facts) && minuteOfDay(time) >= now - LATE)))
    if (next) return { day, meal: next.meal }
  }
  return null
}

/** The next lunch or dinner of today, or the last one when both are over. For whoever has no plan yet. */
export function nextMain(today: string, facts: PlanFacts): PlanMeal {
  const on = facts.meals.map((each) => each.meal), mains = inTime(facts).map((each) => each.meal).filter((meal) => isMain(meal, on))
  return mains.find((meal) => stillToCome(today, meal, facts)) ?? mains.at(-1) ?? 'dinner'
}

/** Hands-on minutes of one meal. Nothing for a recipe of the person, whose minutes nobody knows. */
export const minutesOf = (planned: PlannedDish, book: Cookbook): number | undefined =>
  planned.from ? 2 : book.dishes.find(({ id }) => id === planned.dish)?.work

/** The meal that finishes the pot of this one, a day or two later. */
export function againOn(plan: MealPlan, { day, meal }: Spot): Spot | null {
  const cooked = plan.days[day]?.[meal]
  if (!cooked || cooked.from) return null
  for (const later of [addDays(day, 1), addDays(day, 2)]) {
    const again = MEALS.find((each) => plan.days[later]?.[each]?.from === day && plan.days[later][each]!.dish === cooked.dish)
    if (again) return { day: later, meal: again }
  }
  return null
}

/** One plate never carries more than half a day. The meal this holds back, when nothing else is planned next to it. */
export const halfADay = (facts: PlanFacts): PlanMeal | undefined => {
  const on = facts.meals.map((each) => each.meal)
  return on.reduce((sum, meal) => sum + mealShare(meal, on), 0) < 1 - 1e-6 ? on.find((meal) => mealShare(meal, on) === 0.5) : undefined
}

/** A food the person took off a planned dish, or replaced (`instead`, old to new), counts as swapped away, once a meal (learn.ts).
 * What "Fit the rest" let go does not. */
export function tookOff(plan: MealPlan, { day, meal }: Spot, { foods, hand = [] }: Pick<PlannedDish, 'foods' | 'hand'>, instead: Record<string, string> = {}): MealPlan {
  const old = plan.days[day]?.[meal], isOff = (food: string) => food in instead || hand.includes(food) && !foods.some(([key]) => key === food)
  const gone = (old?.foods ?? []).map(([food]) => food).filter((food) => isOff(food)
    && !plan.swaps.some((swap) => swap.day === day && swap.meal === meal && swap.food === food))
  return gone.length ? { ...plan, swaps: [...plan.swaps, ...gone.map((food) => ({ day, meal, dish: old!.dish, food }))] } : plan
}

/** Puts a dish there, only this once. */
export function placed(plan: MealPlan, spot: Spot, to: PlannedDish, instead?: Record<string, string>): MealPlan {
  const { day, meal } = spot, next = plan.days[day]?.[meal]?.dish === to.dish ? tookOff(plan, spot, to, instead) : plan
  return { ...next, days: { ...plan.days, [day]: { ...plan.days[day], [meal]: to } } }
}

/** Another dish, because the person does not want this one. After the second time the plan stops offering it (learn.ts). */
export function swapped(plan: MealPlan, spot: Spot, to: PlannedDish): MealPlan {
  const old = plan.days[spot.day]?.[spot.meal]?.dish, next = placed(plan, spot, to)
  return old && old !== to.dish ? { ...next, swaps: [...next.swaps, { ...spot, dish: old }] } : next
}

/** Something that was swapped away may come again. */
export const broughtBack = (plan: MealPlan, { food, dish }: { food?: string; dish?: string }): MealPlan =>
  ({ ...plan, swaps: plan.swaps.filter((swap) => food ? swap.food !== food : swap.food || swap.dish !== dish) })

/** No meals from today on, and the plan starts again after `days`. */
export function paused(plan: MealPlan, today: string, days: number, facts: PlanFacts, book: Cookbook): MealPlan {
  const back = addDays(today, days)
  const kept = Object.fromEntries(Object.entries(plan.days).filter(([day]) => day < today || day >= back))
  return fillPlan({ ...plan, days: kept }, back, WEEK, { ...facts, now: undefined }, book).plan
}

/** The day the plan starts again, during a break: today has nothing although there is still something to eat. */
export const startsAgain = (plan: MealPlan, today: string, facts: PlanFacts): string | null => {
  const [first] = daysAhead(plan, today)
  return first && first > today && facts.meals.some(({ meal }) => stillToCome(today, meal, facts)) ? first : null
}

/** The break ends now. The days that were planned for later stay. */
export function resumed(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const [first] = daysAhead(plan, today)
  return first && first > today ? fillPlan(plan, today, daysBetween(today, first), facts, book).plan : plan
}

/** The next meal of the week this recipe is for. */
export const placeFor = (recipe: OwnRecipe, plan: MealPlan, today: string, facts: PlanFacts): Spot | null => {
  const day = daysAhead(plan, today).find((each) => plan.days[each][recipe.meal] && (each > today || stillToCome(each, recipe.meal, facts)))
  return day ? { day, meal: recipe.meal } : null
}

/** A changed recipe is weighed anew where it already stands in the week. Grams set by hand stay for the foods still in it. */
export function withRecipe(plan: MealPlan, recipe: OwnRecipe, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const isKnown = plan.recipes.some(({ id }) => id === recipe.id)
  const next = { ...plan, recipes: isKnown ? plan.recipes.map((each) => each.id === recipe.id ? recipe : each) : [...plan.recipes, recipe], days: { ...plan.days } }
  const table = isKnown ? setTable(next, facts, book) : null
  for (const day of table ? daysAhead(plan, today) : []) {
    for (const meal of MEALS) {
      const planned = plan.days[day][meal]
      if (planned?.dish === `own:${recipe.id}` && (day > today || stillToCome(day, meal, facts))) {
        const hand = planned.hand?.filter((food) => recipe.foods.some(([key]) => key === food))
        next.days[day] = { ...next.days[day], [meal]: weighAgain({ ...planned, hand: hand?.length ? hand : undefined }, goalOf(day, meal, facts), null, table!) }
      }
    }
  }
  return next
}

/** Without this recipe. Its planned meals become free, and the plan fills them again. */
export function withoutRecipe(plan: MealPlan, id: string, today: string): MealPlan {
  const days = Object.fromEntries(Object.entries(plan.days).map(([day, meals]) =>
    [day, day < today ? meals : Object.fromEntries(Object.entries(meals).filter(([, { dish }]) => dish !== `own:${id}`))]))
  return { ...plan, recipes: plan.recipes.filter((each) => each.id !== id), days }
}

/** The first day of the list the person is working on. A list started on Wednesday is the same list on Friday. */
export const listStart = (plan: MealPlan, today: string): string =>
  Object.keys(plan.bought).filter((day) => plan.bought[day].length && day <= today && daysBetween(day, today) < WEEK).sort(inOrder).at(-1) ?? today

/** A fresh list from today. What was crossed off the old one is at home by now. */
export const newList = (plan: MealPlan, today: string): MealPlan =>
  ({ ...plan, bought: Object.fromEntries(Object.entries(plan.bought).filter(([day]) => day >= today)) })

export function crossed(plan: MealPlan, food: string, list: string): MealPlan {
  const { [list]: before = [], ...others } = plan.bought
  const now = before.includes(food) ? before.filter((each) => each !== food) : [...before, food]
  return { ...plan, bought: now.length ? { ...others, [list]: now } : others }
}

/** The plan as the shop sees it: what was eaten instead opened no pack, and whoever shares dinner needs a part of it. */
export function forTheShop(plan: MealPlan, facts: PlanFacts): MealPlan {
  const days = structuredClone(plan.days), eaten = new Set<PlannedDish>()
  for (const { day, meal, foods } of facts.eaten ?? []) {
    const planned = meal && days[day]?.[meal]
    if (!planned || !foods.length) continue
    planned.foods = eaten.has(planned) ? [...planned.foods, ...foods] : foods
    eaten.add(planned)
  }
  for (const [day, meals] of Object.entries(days)) {
    if (!meals.dinner || !plan.answers.guests.length) continue
    const mine = goalOf(day, 'dinner', facts).kcal
    const share = plan.answers.guests.reduce((sum, guest) => sum + goalOf(day, 'dinner', guestFacts(guest, facts)).kcal / Math.max(1, mine), 1)
    meals.dinner.foods = meals.dinner.foods.map(([food, grams]) => [food, grams * share])
  }
  return { ...plan, days }
}

export type Ahead = { dish: string; what: 'soak' | 'marinate' | 'start'; foods: string[] }

/** What tomorrow's dishes need tonight. */
export function aheadOf(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): Ahead[] {
  const tomorrow = addDays(today, 1)
  return mealsOn(plan, tomorrow, facts).flatMap((meal): Ahead[] => {
    const planned = plan.days[tomorrow][meal]!, dish = book.dishes.find(({ id }) => id === planned.dish)
    if (planned.from || !dish?.ahead) return []
    const [action, foods] = (book.steps[dish.id] ?? []).find(([each]) => each === 'soak_overnight' || each === 'marinate_overnight') ?? []
    if (!foods?.length) return [{ dish: dish.id, what: 'start', foods: [] }]
    return [{ dish: dish.id, what: action === 'soak_overnight' ? 'soak' : 'marinate', foods }]
  })
}

/** Foods from today on that this cookbook does not know. */
const unknownFoods = (plan: MealPlan, book: Pick<Cookbook, 'foods'>, today: string): string[] => {
  const used = [...plan.recipes.flatMap(({ foods }) => foods), ...daysAhead(plan, today).flatMap((day) => Object.values(plan.days[day]).flatMap(({ foods }) => foods))]
  return [...new Set(used.map(([food]) => food))].filter((food) => !book.foods[food])
}

/** The cookbook with the foods a search or a scan brought into this plan. Nobody knows what is in them, so each one counts as
 * every allergen. */
export function knowing<Kit extends { book: Cookbook; names: CookbookWords; language: IntroLanguage }>(kit: Kit, plan: MealPlan | null, rows: readonly FoodRecord[]): Kit {
  const missing = plan ? new Set(unknownFoods(plan, kit.book, '')) : new Set<string>()
  if (!missing.size) return kit
  const foods = { ...kit.book.foods }, names = { ...kit.names.foods }
  for (const row of rows) {
    const key = row.id.toLowerCase(), label = missing.has(key) && otherFood(row)
    if (!label) continue
    foods[key] = { ...label.food, state: 'ready', kind: 'other', step: 5, max: 600, tags: [...ALLERGENS] }
    names[key] = displayFoodName(row, kit.language)
  }
  return { ...kit, book: { ...kit.book, foods }, names: { ...kit.names, foods: names } }
}
