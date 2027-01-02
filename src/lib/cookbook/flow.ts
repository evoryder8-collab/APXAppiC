import { displayFoodName, type FoodRecord } from '../food.ts'
import type { IntroLanguage } from '../introLanguage.ts'
import type { Cooking } from './cookSteps.ts'
import { bend } from './day.ts'
import { findDish, ownDish, type DishBook } from './dish.ts'
import { mayEat } from './eater.ts'
import type { KnownFacts } from './facts.ts'
import { goalOf, inTime, mealShare, stillToCome, type PlanFacts } from './goal.ts'
import { eatAlong } from './guest.ts'
import { habit } from './learn.ts'
import { isMain, type GaveWay } from './limits.ts'
import { sameJSON } from './mergePlan.ts'
import { addDays, daysBetween, inOrder, minuteOfDay, round } from './numbers.ts'
import { allowed, besideBoxes, onStove, tidied, withBoxes, withoutWrongPots } from './prep.ts'
import { guestFacts, otherFood } from './serving.ts'
import { MEALS } from './shopping.ts'
import { setTable, swappedAway, weighAgain } from './table.ts'
import { cookedAt, isOvernight, keepsDishes, stepsFor } from './tools.ts'
import { ANYTHING, type Batch, type Box, type Cookbook, type CookbookWords, type Guest, type MealPlan, type OwnRecipe, type PlanAnswers, type PlanMeal, type PlannedDish } from './types.ts'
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

/** Whether a newer app, or a scan on another device, brought a dish or a food into this meal. */
export function isUnknown({ dish, foods }: PlannedDish, plan: Pick<MealPlan, 'recipes'>, book: DishBook): boolean {
  if (!findDish(dish, plan.recipes, book)) return !dish.startsWith('own:') // a deleted recipe is known
  return foods.some(([food]) => !book.foods[food])
}

/** What stands in one meal of a day. Every screen asks here, so none can forget a case. `Usual` is what the person always has,
 * in the form of the screen. */
export type There<Usual> = { kind: 'planned' | 'unknown'; planned: PlannedDish } | { kind: 'usual'; usual: Usual }

export function there<Usual>(plan: MealPlan, { day, meal }: Spot, usual: ReadonlyMap<PlanMeal, Usual>, book: DishBook): There<Usual> | undefined {
  const planned = plan.days[day]?.[meal], always = usual.get(meal)
  if (planned) return { kind: isUnknown(planned, plan, book) ? 'unknown' : 'planned', planned }
  return always && { kind: 'usual', usual: always }
}

/** Whether these days are empty only because each of their meals has a box, was eaten or is always the same. */
function isBoxed(plan: MealPlan, from: string, before: string, facts: PlanFacts, book: Cookbook): boolean {
  if (!plan.batches?.length) return false
  // A pot nobody cooked on its day holds no meals any more, but the days it was for are still empty.
  const batches = plan.batches.map((batch) => ({ ...batch, boxes: batch.boxes.map((box): Box => box.place === 'pot' ? { ...box, place: 'freezer' } : box) }))
  const all = withBoxes({ ...plan, batches }, from, { ...facts, now: undefined }, book), eaten = facts.eaten ?? [], usual = besideBoxes(plan, eaten)
  for (let day = from; day < before; day = addDays(day, 1)) for (const { meal } of facts.meals) {
    if (!all.days[day]?.[meal] && !eaten.some((each) => each.day === day && each.meal === meal) && !habit(usual, meal)) return false
  }
  return true
}

/** Where the plan is filled from: today, or the day a break ends. A break ends with a whole day of the plan, so a later day with
 * nothing but what the person chose is none. */
const fillsFrom = (plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): string => {
  const [first] = daysAhead(plan, today)
  return first && Object.values(plan.days[first]).some((planned) => !planned.mine && !planned.hand?.length && !isUnknown(planned, plan, book))
    && !isBoxed(plan, today, first, facts, book) ? first : today
}

/** `fillPlan` around the meals this version does not know: they are not weighed, not replaced and not thrown away. Only a food
 * nobody knows goes as soon as the person leaves something out. */
function fillAround(plan: MealPlan, from: string, days: number, facts: PlanFacts, book: Cookbook): Tended {
  const eatsAll = plan.answers.diet === 'everything' && !plan.answers.leaveOut.length, unknown: (Spot & { planned: PlannedDish })[] = [], known = { ...plan.days }
  for (const day of daysAhead(plan, from)) for (const meal of MEALS) {
    const { [meal]: planned, ...others } = known[day]
    if (!planned || !isUnknown(planned, plan, book) || !(eatsAll || planned.foods.every(([food]) => book.foods[food]))) continue
    unknown.push({ day, meal, planned })
    known[day] = others
  }
  const next = fillPlan({ ...plan, days: known }, from, days, facts, book)
  for (const { day, meal, planned } of unknown) {
    next.plan = placed(next.plan, { day, meal }, planned)
    // The dinner `fillPlan` thought of for this place is never cooked, so its second half is a lunch of its own.
    const again = addDays(day, 1), lunch = next.plan.days[again]?.lunch
    if (meal !== 'dinner' || lunch?.from !== day || lunch.dish === planned.dish) continue
    const { from: _from, why = [], ...own } = lunch, others = why.filter(({ kind }) => kind !== 'cook_twice')
    next.plan = placed(next.plan, { day: again, meal: 'lunch' }, { ...own, ...(others.length && { why: others }) })
  }
  return next
}

function filled(plan: MealPlan, start: string, days: number, today: string, facts: PlanFacts, book: Cookbook): Tended {
  if (start !== today) return fillAround(plan, start, days, { ...facts, now: undefined }, book)
  const next = fillAround(plan, start, days, facts, book), eaten = facts.eaten ?? []
  // What was eaten today has moved the rest of the day by now, so its calories are no longer the ones that were counted.
  const gaveWay = eaten.some(({ day }) => day === today) ? next.gaveWay.filter(({ day, limit }) => day !== today || limit !== 'kcal') : next.gaveWay
  return { plan: bend(next.plan, today, eaten, facts, book), gaveWay }
}

/** Brings the plan up to today: the next days when few are left, new grams when the target or lunch was another one, and nothing
 * the person leaves out by now. Twice in a row changes nothing more. A break ends on its own day, not earlier. */
export function tended(before: MealPlan, today: string, facts: PlanFacts, book: Cookbook): Tended {
  const all = tidied(before, today), plan = withoutWrongPots(all, book)
  // Where a pot stood until now the days are empty, which is no break: its boxes count once more.
  const start = fillsFrom(plan === all ? all : { ...all, answers: { ...all.answers, diet: 'everything', leaveOut: [] } }, today, facts, book)
  const last = daysAhead(plan, today).at(-1), goesOn = !last || daysBetween(today, last) < DAYS_IN_FRONT
  return filled(plan, start, goesOn ? Math.max(1, WEEK - daysBetween(today, start)) : daysBetween(start, last) + 1, today, facts, book)
}

/** The plan got new days at its end, and the ones it had are as full as before. A day filled in the middle is no news. */
export const wentOn = (before: MealPlan, after: MealPlan, today: string): boolean => {
  const old = daysAhead(before, today), last = old.at(-1), meals = (plan: MealPlan, day: string) => Object.keys(plan.days[day] ?? {}).length
  return !!last && old.every((day) => meals(before, day) === meals(after, day)) && daysAhead(after, today).at(-1)! > last
}

/** When this device last brought the plan up to today, and with what it knew then. */
export type Tending = { at: number; known: KnownFacts }
/** Whether a plan that another device saved stays as it is for now. That device keeps it up to today as well, and two that know
 * different things would correct each other for ever. What was learned since is a reason to look again, and so are ten minutes. */
export function leavesAlone(last: Tending, known: KnownFacts, at: number): boolean {
  const timeless = ({ today, facts }: KnownFacts) => ({ today, facts: { ...facts, now: null } })
  return at - last.at < 600_000 && sameJSON(timeless(last.known), timeless(known))
}

/** The plan with other answers. Its days are filled again with them in the same step, except for what was eaten and what the
 * person chose, so a dish with something they just left out is never seen again. */
export function answered(plan: MealPlan, change: Partial<PlanAnswers>, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const next: MealPlan = { ...plan, answers: { ...plan.answers, ...change } }
  if (keepsDishes(plan.answers, next.answers)) {
    if (next.answers.way === plan.answers.way) return next
    // The same dishes, weighed the other way.
    const table = setTable(next, facts, book)
    for (const day of daysAhead(plan, today)) {
      next.days = { ...next.days, [day]: { ...next.days[day] } }
      for (const meal of MEALS) {
        const planned = next.days[day][meal]
        if (planned && !isUnknown(planned, plan, book) && (day > today || stillToCome(day, meal, facts))) next.days[day][meal] = weighAgain({ ...planned, way: next.answers.way }, goalOf(day, meal, facts), null, table)
      }
    }
    return next
  }
  // Nobody here can say whether an unknown dish holds what the person leaves out from now on.
  return refilled(plan, next, today, facts, book, next.answers.diet !== plan.answers.diet || next.answers.leaveOut.some((each) => !plan.answers.leaveOut.includes(each))).plan
}

/** The coming days of `next` filled again, except for what was eaten and what the person chose. */
function refilled(plan: MealPlan, next: MealPlan, today: string, facts: PlanFacts, book: Cookbook, isStricter = false): Tended {
  const cleared = clearPlan(withoutWrongPots(next, book), today)
  for (const day of daysAhead(plan, today)) for (const meal of MEALS) {
    const planned = plan.days[day][meal], isOver = day === today && !stillToCome(day, meal, facts)
    if (planned && (isOver || isUnknown(planned, plan, book))) cleared.days[day] = { ...cleared.days[day], [meal]: isOver || !isStricter ? planned : undefined }
  }
  const start = fillsFrom(plan, today, facts, book), last = daysAhead(plan, today).at(-1) ?? today
  return filled(cleared, start, Math.max(WEEK - daysBetween(today, start), daysBetween(start, last) + 1), today, facts, book)
}

/** What is crossed off was bought before this pot was planned, so its foods are open again. A pot after the end of the running list
 * needs a new one. */
function listFor({ day, portions }: Batch, plan: MealPlan, today: string, book: Cookbook): MealPlan['bought'] {
  const list = listStart(plan, today), { [list]: before = [], ...others } = plan.bought
  if (daysBetween(list, day) >= WEEK) return newList(plan, today).bought
  const foods = new Set(Object.values(portions).flat().map(([food]) => book.foods[food]?.buyAs ?? food)), left = before.filter((food) => !foods.has(food))
  return left.length ? { ...others, [list]: left } : others
}

/** A big pot joins the plan. The other meals stay, unless a limit of the week breaks next to the boxes. */
export function withPot(plan: MealPlan, batch: Batch, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const next = { ...plan, bought: listFor(batch, plan, today, book), batches: [...plan.batches ?? [], batch] }, stays = tended(next, today, facts, book)
  if (!stays.gaveWay.length) return stays.plan
  const anew = refilled(next, next, today, facts, book)
  return anew.gaveWay.length < stays.gaveWay.length ? anew.plan : stays.plan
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

/** The meal a plate is about when it is about all of them: the dinner, or else the lunch. The same at every hour. */
export const mainOf = ({ meals }: PlanFacts): PlanMeal =>
  (['dinner', 'lunch'] as const).find((main) => meals.some(({ meal }) => meal === main)) ?? meals[0]?.meal ?? 'dinner'

/** The next main meal of today, a breakfast too, or the last one when all are over. What a question is set to, for the person to change. */
export function nextMain(today: string, facts: PlanFacts): PlanMeal {
  const on = facts.meals.map((each) => each.meal), mains = inTime(facts).map((each) => each.meal).filter((meal) => isMain(meal, on))
  return mains.find((meal) => stillToCome(today, meal, facts)) ?? mains.at(-1) ?? 'dinner'
}

/** When this meal is eaten next: today, or tomorrow when it is over. */
export const nextTime = (meal: PlanMeal, today: string, facts: PlanFacts): Spot => ({ day: stillToCome(today, meal, facts) ? today : addDays(today, 1), meal })

/** Hands-on minutes of one meal with the tools at home. A box is only warmed, but the meal of the day its pot is cooked on takes the
 * whole pot, or without `cooking` what the recipe says. Nothing for a recipe of the person, whose minutes nobody knows. */
export function minutesOf(planned: PlannedDish, plan: MealPlan, book: Cookbook, cooking?: Cooking): number | undefined {
  const recipe = () => cookedAt(planned.dish, plan, book)?.work, { from, box: mine } = planned
  if (!from) return recipe()
  const pot = plan.batches?.find(({ id, boxes }) => id === mine?.batch && boxes.some(({ place }) => place === 'pot'))
  if (!pot || !Object.values(plan.days[pot.day] ?? {}).some(({ box }) => box?.batch === pot.id && box.id === mine!.id)) return 2
  return cooking ? onStove(pot, plan, book, cooking)?.dish.work : recipe()
}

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

/** The foods this person replaced or took off in this meal count as swapped away, once a meal (learn.ts). */
export const remembered = (plan: MealPlan, { day, meal }: Spot, now: PlannedDish, facts: PlanFacts, book: Cookbook): MealPlan =>
  ({ ...plan, swaps: [...plan.swaps, ...swappedAway(setTable(plan, facts, book), day, meal, now)] })

/** Puts a dish there, only this once. */
export const placed = (plan: MealPlan, { day, meal }: Spot, to: PlannedDish): MealPlan =>
  ({ ...plan, days: { ...plan.days, [day]: { ...plan.days[day], [meal]: to } } })

/** Nothing comes back for it in a plan without a week, which holds only what the person chose. */
export function takenOut(plan: MealPlan, { day, meal }: Spot): MealPlan {
  const { [meal]: _, ...meals } = plan.days[day] ?? {}, { [day]: __, ...days } = plan.days
  return { ...plan, days: Object.keys(meals).length ? { ...days, [day]: meals } : days }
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
  return filled({ ...plan, days: kept }, back, WEEK, today, facts, book).plan
}

/** The day the plan starts again, during a break: today has nothing although there is still something to eat. A meal that is empty
 * because the person always has the same there, or a box, is no break. Whoever plans no week has none. */
export const startsAgain = (plan: MealPlan, today: string, facts: PlanFacts): string | null => {
  if (plan.answers.week === false) return null
  const first = daysAhead(plan, today).find((day) => Object.values(plan.days[day]).some(({ box }) => !box)), eaten = besideBoxes(plan, facts.eaten ?? [])
  return first && first > today && facts.meals.some(({ meal }) => stillToCome(today, meal, facts) && !plan.days[today]?.[meal] && !habit(eaten, meal)) ? first : null
}

/** Whether this day lies in a break. A dish taken there would end it, because the plan is filled from its first day on. */
export function inBreak(plan: MealPlan, day: string, today: string, facts: PlanFacts): boolean {
  const back = startsAgain(plan, today, { ...facts, now: undefined }) // late in the evening it is still one
  return !!back && day < back
}

/** The break ends now. The days that were planned for later stay. */
export function resumed(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const [first] = daysAhead(plan, today)
  return first && first > today ? filled(plan, today, daysBetween(today, first), today, facts, book).plan : plan
}

/** The next meal of the week this recipe is for. Without a week it is the next time that meal is eaten. */
export const placeFor = (recipe: OwnRecipe, plan: MealPlan, today: string, facts: PlanFacts): Spot | null => {
  if (plan.answers.week === false) return facts.meals.some(({ meal }) => meal === recipe.meal) ? nextTime(recipe.meal, today, facts) : null
  const day = daysAhead(plan, today).find((each) => plan.days[each][recipe.meal] && (each > today || stillToCome(each, recipe.meal, facts)))
  return day ? { day, meal: recipe.meal } : null
}

/** The line nobody found a food for, when it alone keeps this recipe off the table: it may hold what the person leaves out. */
export function lineInTheWay(recipe: OwnRecipe, answers: PlanAnswers, book: Cookbook): string | undefined {
  const may = (unknown?: string[]) => mayEat(ownDish({ ...recipe, unknown }), answers, new Set(), book)
  return may() && !may(recipe.unknown) ? recipe.unknown?.[0] : undefined
}

/** A changed recipe is weighed anew where it already stands in the week. Grams set by hand and replaced foods stay, unless their
 * food left the recipe. */
export function withRecipe(plan: MealPlan, recipe: OwnRecipe, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const old = plan.recipes.find(({ id }) => id === recipe.id), kept = recipe.foods.map(([food]) => food), left = (old?.foods ?? []).map(([food]) => food).filter((food) => !kept.includes(food))
  const next = { ...plan, recipes: old ? plan.recipes.map((each) => each.id === recipe.id ? recipe : each) : [...plan.recipes, recipe], days: { ...plan.days } }
  const table = old ? setTable(next, facts, book) : null
  for (const day of table ? daysAhead(plan, today) : []) {
    for (const meal of MEALS) {
      const planned = plan.days[day][meal]
      if (planned?.dish === `own:${recipe.id}` && (day > today || stillToCome(day, meal, facts))) {
        const { instead: replaced = {}, hand: set = [], ...rest } = planned, instead = Object.fromEntries(Object.entries(replaced).filter(([food]) => !left.includes(food)))
        const gone = [...left, ...Object.values(replaced).filter((food) => !Object.values(instead).includes(food))].filter((food) => !kept.includes(food)), hand = set.filter((food) => !gone.includes(food))
        const now = { ...rest, ...(Object.keys(instead).length && { instead }), ...(hand.length && { hand }) }
        next.days[day] = { ...next.days[day], [meal]: weighAgain(now, goalOf(day, meal, facts), null, table!) }
      }
    }
  }
  return next
}

/** Its planned meals stay until `tended` puts another dish there. Days emptied here would look like a break. */
export const withoutRecipe = (plan: MealPlan, id: string): MealPlan => ({ ...plan, recipes: plan.recipes.filter((each) => each.id !== id) })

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

/** The plan as the shop sees it: what was eaten instead opened no pack, and whoever shares dinner needs a part of it. From the
 * first day of a `list` on, a food nobody had planned is not bought afterwards. What was eaten and is not in the cookbook counts nowhere. */
export function forTheShop(plan: MealPlan, facts: PlanFacts, book: Pick<Cookbook, 'foods'>, list?: string): MealPlan {
  const days = structuredClone(plan.days), eaten = new Set<PlannedDish>()
  for (const { day, meal, foods } of facts.eaten ?? []) {
    const planned = meal && days[day]?.[meal]
    if (!planned || !foods.length) continue
    const gone = foods.filter(([food]) => book.foods[food] && (!list || day < list || plan.days[day][meal]!.foods.some(([key]) => key === food)))
    planned.foods = eaten.has(planned) ? [...planned.foods, ...gone] : gone
    eaten.add(planned)
  }
  const guests = eatAlong(plan.answers.guests)
  for (const [day, meals] of Object.entries(days)) {
    if (!meals.dinner || !guests.length) continue
    const share = shareOf(guests, day, facts)
    meals.dinner.foods = meals.dinner.foods.map(([food, grams]) => [food, grams * share])
  }
  return { ...plan, days }
}

/** The dinner for everybody at the table, counted in plates of this person. */
function shareOf(guests: readonly Guest[], day: string, facts: PlanFacts): number {
  const mine = goalOf(day, 'dinner', facts).kcal
  return guests.reduce((sum, guest) => sum + goalOf(day, 'dinner', guestFacts(guest, facts)).kcal / Math.max(1, mine), 1)
}

/** Everything that is cooked at once: the plan holds the person's own plate, but whoever eats dinner along takes from the same pot,
 * and so does the later meal that finishes it. */
export function potOf(plan: MealPlan, { day, meal }: Spot, dish: PlannedDish, facts: PlanFacts, book: Pick<Cookbook, 'foods'>): { pot: PlannedDish; plates: number } {
  const planned = plan.days[day]?.[meal]
  if (planned?.dish !== dish.dish || planned.from) return { pot: dish, plates: 1 }
  const guests = meal === 'dinner' ? eatAlong(plan.answers.guests) : [], again = againOn(plan, { day, meal }), later = again && plan.days[again.day][again.meal]
  if (!guests.length && !later) return { pot: dish, plates: 1 }
  // What lies next to it is not cooked, so the later meal brings its own.
  const share = shareOf(guests, day, facts), kept = new Map(later?.foods.filter(([food]) => !later.sides?.includes(food)))
  const foods = dish.foods.map(([food, mine]): [string, number] => {
    const grams = mine * share + (kept.get(food) ?? 0), { whole, unitGrams = 1, step = 1 } = book.foods[food] ?? {}, by = whole ? unitGrams : step
    // Nobody weighs 329 g or boils three and a half eggs.
    return [food, grams < by ? grams : round(grams / by) * by]
  })
  return { pot: { ...dish, foods }, plates: 1 + guests.length + (later ? 1 : 0) }
}

export type Ahead = { dish: string; what: 'soak' | 'marinate' | 'start'; foods: string[] }

/** What tomorrow's dishes and pots need tonight. */
export function aheadOf(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): Ahead[] {
  const tomorrow = addDays(today, 1), pots = allowed(plan, book).filter(({ day, boxes }) => day === tomorrow && boxes.some(({ place }) => place === 'pot'))
  const meals = mealsOn(plan, tomorrow, facts).map((meal) => plan.days[tomorrow][meal]!).filter(({ from }) => !from)
  return [...meals, ...pots.map((batch) => ({ ...batch, foods: batch.portions.me ?? [] }))].flatMap((planned): Ahead[] => {
    const dish = cookedAt(planned.dish, plan, book)
    if (!dish) return []
    const steps = stepsFor(dish, planned, book)
    if (!isOvernight(steps)) return []
    const [action, foods = []] = steps.find(([each]) => each.endsWith('_overnight')) ?? []
    return [{ dish: dish.id, what: !foods.length ? 'start' : action === 'soak_overnight' ? 'soak' : 'marinate', foods }]
  })
}

/** Foods from today on that this cookbook does not know. */
const unknownFoods = (plan: MealPlan, book: Pick<Cookbook, 'foods'>, today: string): string[] => {
  const used = [...plan.recipes.flatMap(({ foods }) => foods), ...(plan.batches ?? []).flatMap(({ portions }) => Object.values(portions).flat()), ...daysAhead(plan, today).flatMap((day) => Object.values(plan.days[day]).flatMap(({ foods }) => foods))]
  return [...new Set(used.map(([food]) => food))].filter((food) => !book.foods[food])
}

/** The cookbook with the foods a search or a scan brought into this plan. Nobody knows what is in them, so each one counts as
 * everything a person can leave out or not eat. */
export function knowing<Kit extends { book: Cookbook; names: CookbookWords; language: IntroLanguage }>(kit: Kit, plan: MealPlan | null, rows: readonly FoodRecord[]): Kit {
  const missing = plan ? new Set(unknownFoods(plan, kit.book, '')) : new Set<string>()
  if (!missing.size) return kit
  const foods = { ...kit.book.foods }, names = { ...kit.names.foods }
  for (const row of rows) {
    const key = row.id.toLowerCase(), label = missing.has(key) && otherFood(row)
    if (!label) continue
    foods[key] = { ...label.food, state: 'ready', kind: 'other', step: 5, max: 600, tags: [...ANYTHING] }
    names[key] = displayFoodName(row, kit.language)
  }
  return { ...kit, book: { ...kit.book, foods }, names: { ...kit.names, foods: names } }
}
