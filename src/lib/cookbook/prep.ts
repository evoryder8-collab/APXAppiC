import type { Cooking } from './cookSteps.ts'
import { findDish } from './dish.ts'
import { dishFor, isLeftOut, mayEat } from './eater.ts'
import { inTime, mealGoal, stillToCome, type EatenMeal, type PlanFacts } from './goal.ts'
import { eatAlong, guestDay } from './guest.ts'
import { countPlate, LIMITS } from './limits.ts'
import { addDays, daysBetween, inOrder, minuteOfDay, round } from './numbers.ts'
import { servePlate, sharePlate, type Amount, type Totals } from './plate.ts'
import { simpleKeeps } from './simple.ts'
import type { Table } from './table.ts'
import type { Batch, Box, Cookbook, CookbookDish, Goal, Hit, MealPlan, PlanMeal, PlannedDish } from './types.ts'

/** Cook once, eat for days (docs/MEAL-PREP.md). Every number is counted from the boxes. The iPhone does the same in MealPrep.swift. */

/** The rule of every food keeping.json does not name. Authorities say 48 hours, two to three days and three to four, so the strictest
 * counts: https://www.gov.uk/government/publications/how-to-chill-freeze-and-defrost-food-safely/how-to-chill-freeze-and-defrost-food-safely */
const FRIDGE = 2
/** The shortest time the BfR gives a cooked box, the one for poultry:
 * https://www.bfr.bund.de/en/service/frequently-asked-questions/topic/pre-cooking-for-several-days-what-should-i-bear-in-mind/ */
const FREEZER = 90
/** Once thawed it is eaten within 24 hours, so on the next day at the latest. */
const THAWED = 1
/** Rice wants to be cold within one hour, everything else within two. Half an hour is left for the way to the fridge. */
const COOLS = { rice: 60, other: 90 }
export const MOST_BOXES = 7
/** A pot nobody cooked by then leaves the plan, and the word about cooking again stops. */
const FORGOTTEN = 7
/** As far ahead as boxes are given a day. */
const AHEAD = 28
/** Minutes around a mealtime that still belong to it. */
const NEAR = 60

export type PrepMeal = Batch['meal']
export const PREP_MEALS: readonly PrepMeal[] = ['breakfast', 'lunch', 'dinner']
const ME = 'me'

export type Keeps = {
  /** In the fridge. The day after cooking is the first. */
  days: number
  freezes: boolean
  /** Not in the box: added on the day. */
  fresh: string[]
  /** What sets the shorter time: a food, or the dish itself, and the key of its reason in keeping.json. */
  by?: { food?: string; why?: string }
}

type Boxes = Pick<Cookbook, 'foods' | 'keeping' | 'simple'>

/** How long a cooked dish keeps in its box. The strictest food decides, and a food nobody knows is the strictest there is. */
export function keeps({ id, foods }: Pick<CookbookDish, 'id' | 'foods'>, { foods: known, keeping, simple }: Boxes): Keeps {
  const own = keeping?.dishes[id] ?? simpleKeeps(id, { simple }), isFresh = (food: string) => !!keeping?.foods[food]?.fresh || !!own?.fresh?.includes(food)
  const fresh = foods.map(([food]) => food).filter(isFresh)
  const rules: { days?: number; freezes?: boolean; why?: string; food?: string }[] = [{ ...own }]
  for (const [food] of foods) if (!isFresh(food)) rules.push({ ...(known[food] ? keeping?.foods[food] : { days: 1, freezes: false }), food })
  const days = Math.min(FRIDGE, ...rules.map((rule) => rule.days ?? FRIDGE)), freezes = rules.every((rule) => rule.freezes !== false)
  const by = rules.find((rule) => freezes ? days < FRIDGE && rule.days === days : rule.freezes === false)
  return { days, freezes, fresh, ...(by && { by: { ...(by.food && { food: by.food }), ...(by.why && { why: by.why }) } }) }
}

/** The first day a box can be eaten: dinner on the day it is cooked, the other meals from the next day on. */
const firstDay = ({ meal, day }: Pick<Batch, 'meal' | 'day'>): string => meal === 'dinner' ? day : addDays(day, 1)

/** How many meals one pot is good for. What cannot be frozen ends with its days in the fridge. */
export const mostBoxes = ({ days, freezes }: Pick<Keeps, 'days' | 'freezes'>, meal: PrepMeal): number =>
  freezes ? MOST_BOXES : days + (meal === 'dinner' ? 1 : 0)

/** Whether a dish suits a big pot and boxes: somebody has read it and said so. Every simple plate that is cooked does. */
export const suitsBoxes = ({ id }: Pick<CookbookDish, 'id'>, { keeping, simple }: Pick<Cookbook, 'keeping' | 'simple'>): boolean => !!keeping && !!(keeping.dishes[id] ?? simpleKeeps(id, { simple }))

/** What a box holds of protein and of the meat a week counts. */
const boxOf = (dish: CookbookDish, goal: Goal, { answers }: MealPlan, book: Cookbook) =>
  countPlate(servePlate(dish, goal, { way: answers.way, sides: [], book }).foods, book)

/** What speaks against so many boxes of a dish: a reason of keeping.json, or the meat a week may have. */
const against = (keep: Keeps, { red, processed }: Pick<ReturnType<typeof boxOf>, 'red' | 'processed'>, meal: PrepMeal, count: number): string | undefined =>
  mostBoxes(keep, meal) < count ? keep.by?.why ?? 'keeps' : red * count > LIMITS.redMeat ? 'red_meat' : processed * count > LIMITS.processedMeat ? 'processed_meat' : undefined

/** Where the slider ends for a dish and this person, and why when that is before seven. */
export function stopsAt(dish: CookbookDish, meal: PrepMeal, plan: MealPlan, facts: PlanFacts, book: Cookbook): { count: number; why?: string } {
  const keep = keeps(dish, book), box = boxOf(dish, eaters(plan, meal, facts)[0].goal, plan, book)
  for (let count = 1; count < MOST_BOXES; count++) {
    const why = against(keep, box, meal, count + 1)
    if (why) return { count, why }
  }
  return { count: MOST_BOXES }
}

/** What each box is eaten on decides where it goes: into the fridge while that is safe, else into the freezer. */
export const split = (days: readonly string[], cooked: string, { days: safe, freezes }: Pick<Keeps, 'days' | 'freezes'>): Box['place'][] =>
  days.map((day) => freezes && daysBetween(cooked, day) > safe ? 'freezer' : 'fridge')

/** Who gets a box, and what a box should bring: no certain day, so nothing of a workout. Guests eat along at dinner. */
function eaters(plan: MealPlan, meal: PrepMeal, facts: PlanFacts): { id: string; goal: Goal }[] {
  const on = facts.meals.map((each) => each.meal), along = meal === 'dinner' ? eatAlong(plan.answers.guests) : []
  return [{ id: ME, goal: mealGoal(facts.goal, meal, on) }, ...along.map((guest) => ({ id: guest.id, goal: mealGoal(guestDay(guest), meal, on) }))]
}

export type Pot = {
  /** With the minutes of the whole pot. `cookPage` takes it together with `foods`. */
  dish: CookbookDish
  /** Everything the pot takes, and what is added fresh later. */
  foods: Amount[]
  /** One box of each eater. */
  portions: Batch['portions']
  totals: Totals; hit: Hit
}

/** The whole pot: so many boxes for everyone who eats along. Nothing lies next to a box, so the dish has to fit by itself. */
export function pot(dish: CookbookDish, meal: PrepMeal, count: number, { plan, facts, book }: Pick<Table, 'plan' | 'facts' | 'book'>, cooking: Cooking): Pot {
  const all = eaters(plan, meal, facts), { shares } = sharePlate(dish, all.map(({ goal }) => goal), { way: plan.answers.way, sides: [], book })
  const foods: Amount[] = shares[0].foods.map(([food], at) => [food, shares.reduce((sum, share) => sum + share.foods[at][1], 0) * count])
  return {
    dish: { ...dish, ...potMinutes(dish, foods, book, cooking) }, foods, portions: Object.fromEntries(all.map(({ id }, at) => [id, shares[at].foods])),
    totals: shares[0].totals, hit: Math.max(...shares.map(({ hit }) => hit)) as Hit,
  }
}

/** So many plates lie side by side in one pan. */
const PAN = 4

/** The minutes of a recipe are those for the plates it makes (`serves`). For more plates the knife and what is shaped or filled by
 * hand take longer in step with the amount, and what is turned in the pan needs one more round for every four plates more. What
 * simmers, boils or bakes takes as long as before. */
export function potMinutes(dish: CookbookDish, foods: readonly Amount[], book: Pick<Cookbook, 'steps' | 'foods'>, { actions }: Cooking): { work: number; wait: number } {
  const weigh = (all: readonly Amount[]) => all.reduce((sum, [, grams]) => sum + grams, 0), serves = Math.max(1, dish.serves)
  const plates = weigh(foods) / Math.max(1, weigh(dish.foods)), size = Math.max(1, plates / serves), rounds = Math.max(0, Math.ceil(plates / PAN - 1e-6) - Math.ceil(serves / PAN))
  let cutting = 0, other = 0, bowls = 0, turned = 0
  for (const [action, , minutes] of dish.steps ?? book.steps[dish.id] ?? []) {
    const { kind, hands, empties, turns } = actions[action]
    if (kind === 'board' || (kind === 'bowl' && empties)) cutting += hands
    else if (kind === 'bowl') bowls += hands
    else other += kind === 'pan' && minutes && minutes <= 10 ? minutes * 10 : hands
    if (turns && minutes) turned += minutes
  }
  // What the pan and the pot leave of the minutes of the dish is cutting and mixing, as in cook.ts, but never more than all of them.
  const prep = cutting + bowls, knife = prep ? Math.min(prep * 3, dish.work * 10, Math.max(dish.work * 10 - other, prep / 2)) * cutting / prep : 0
  const more = round(knife * (size - 1) / 10), again = turned * rounds
  return { work: dish.work + more, wait: Math.max(dish.wait, dish.work) + more + again }
}

/** A pot that waits to be cooked. Its foods are on the shopping list and its boxes have their days already. */
export const batchOf = (id: string, { dish, portions }: Pick<Pot, 'dish' | 'portions'>, meal: PrepMeal, day: string, count: number): Batch => ({
  id, dish: dish.id, meal, day, ...(dish.instead && { instead: dish.instead }), portions,
  boxes: Object.keys(portions).flatMap((of) => Array.from({ length: count }, (_, at): Box => ({ id: `${of}-${at + 1}`, of, place: 'pot' }))),
})

/** What goes on the stove for a pot of the plan, with the minutes of all of it. What is added on the day is not in it. */
export function onStove(batch: Batch, { recipes }: Pick<MealPlan, 'recipes'>, book: Cookbook, cooking: Cooking): { dish: CookbookDish; foods: Amount[]; fresh: string[] } | undefined {
  const dish = findDish(batch.dish, recipes, book), { fresh } = keepsOf(batch, book)
  const foods = (batch.portions[ME] ?? []).map(([food], at): Amount => [food, batch.boxes.reduce((sum, { of }) => sum + (batch.portions[of]?.[at]?.[1] ?? 0), 0)])
  return dish && { dish: { ...dish, ...potMinutes(dish, foods, book, cooking) }, foods: foods.filter(([food]) => !fresh.includes(food)), fresh }
}

/** Every box of a batch has the same foods. */
const keepsOf = ({ dish, portions }: Batch, book: Boxes): Keeps => keeps({ id: dish, foods: portions[ME] ?? [] }, book)

/** What goes into each box. `part` is its share of the pot, for whoever has no scale, and `weighed` the grams of the cooked pot. */
export function fill(batch: Batch, book: Boxes, weighed?: number): Record<string, { part: number; grams?: number }> {
  const { fresh } = keepsOf(batch, book), size = (of: string) => (batch.portions[of] ?? []).reduce((sum, [food, grams]) => fresh.includes(food) ? sum : sum + grams, 0)
  const all = batch.boxes.reduce((sum, { of }) => sum + size(of), 0)
  return Object.fromEntries(Object.keys(batch.portions).map((of) => {
    const part = size(of) / Math.max(1, all)
    return [of, { part, ...(weighed && { grams: round(weighed * part / 5) * 5 }) }]
  }))
}

/** Minutes until the boxes must be in the fridge or the freezer. */
export function cooling(batch: Batch, book: Boxes): number {
  const { foods, keeping } = book, { fresh } = keepsOf(batch, book), isRice = (food: string) => !foods[food] || keeping?.foods[food]?.why === 'bacillus'
  return (batch.portions[ME] ?? []).some(([food]) => !fresh.includes(food) && isRice(food)) ? COOLS.rice : COOLS.other
}

/** The days a box is still good for: none left is the last day. */
function daysLeft(box: Box, batch: Batch, day: string, book: Boxes): number {
  if (box.place === 'pot') return FREEZER
  if (box.place === 'freezer') return FREEZER - daysBetween(batch.day, day)
  return box.thawed ? THAWED - daysBetween(box.thawed, day) : keepsOf(batch, book).days - daysBetween(batch.day, day)
}

/** The last day a box is good for where it stands now. */
export const goodUntil = (box: Box, batch: Batch, book: Boxes): string => addDays(batch.day, daysLeft(box, batch, batch.day, book))

export type BoxState = 'good' | 'last' | 'old'
/** A box that is too old is never offered. */
export function state(box: Box, batch: Batch, day: string, book: Boxes): BoxState {
  const left = daysLeft(box, batch, day, book)
  return left < 0 ? 'old' : left ? 'good' : 'last'
}

/** What the person leaves out by now and these boxes hold: allergens, or else their diet. Empty when they may have them. */
export function notFor(batch: Batch, { answers, recipes }: Pick<MealPlan, 'answers' | 'recipes'>, book: Cookbook): string[] {
  const { leaveOut, diet } = answers, foods = batch.portions[ME] ?? [], dish = findDish(batch.dish, recipes, book)
  if (!leaveOut.length && diet === 'everything') return []
  // Nobody here knows what is in it.
  if (!dish || foods.some(([food]) => !book.foods[food])) return leaveOut.length ? leaveOut : [diet]
  // The label of a dish speaks of the bought chicken. With a plain one in the box it does not count.
  const plain = dishFor(dish, answers, book), isPlain = !foods.some(([food]) => plain.instead?.[food]), made = { ...(isPlain ? plain : dish), foods }
  const holds = [...made.contains, ...foods.flatMap(([food]) => book.foods[food].tags)], left = leaveOut.filter((each) => isLeftOut([each], holds))
  return left.length || mayEat(made, { diet, leaveOut: [] }, new Set(), book) ? left : [diet]
}

export type BoxAt = { batch: Batch; box: Box }
const PLACES: readonly Box['place'][] = ['fridge', 'freezer', 'pot']

/** The batches this person may eat from by now. */
export const allowed = (plan: MealPlan, book: Cookbook): Batch[] => (plan.batches ?? []).filter((batch) => !notFor(batch, plan, book).length)

/** The boxes of the person that they can still eat on this day. The one to take first comes first: the fridge before the freezer, and
 * the one with the fewest days left. */
const open = (batches: readonly Batch[], day: string, book: Boxes): (BoxAt & { left: number })[] => batches
  .flatMap((batch) => batch.boxes.filter((box) => box.of === ME && !box.gone).map((box) => ({ batch, box, left: daysLeft(box, batch, day, book) })))
  .filter(({ left }) => left >= 0)
  .sort((a, b) => PLACES.indexOf(a.box.place) - PLACES.indexOf(b.box.place) || a.left - b.left || inOrder(a.batch.day, b.batch.day))

/** The box to eat now. */
export const next = (plan: MealPlan, day: string, book: Cookbook, meal?: PrepMeal): BoxAt | undefined =>
  open(allowed(plan, book), day, book).find(({ batch, box }) => box.place !== 'pot' && (!meal || batch.meal === meal))

export type BoxMeal = BoxAt & { day: string; meal: PlanMeal }

/** A box was this meal, logged or only marked. */
const isEaten = (plan: MealPlan, day: string, meal: PlanMeal): boolean => !!plan.batches?.some((batch) =>
  batch.boxes.some(({ of, gone }) => of === ME && gone?.how === 'eaten' && gone.day === day && (gone.meal ?? batch.meal) === meal))

/** The coming meals these boxes are for. What the person chose for a meal goes first, and the box waits for the next day. On its last
 * day it goes to the next lunch or dinner instead, so that nobody has to throw it away. */
export function prepDays(plan: MealPlan, from: string, facts: PlanFacts, book: Cookbook): BoxMeal[] {
  const found: BoxMeal[] = []
  if (!plan.batches?.length) return found
  const mine = allowed(plan, book), taken = new Set<Box>()
  for (let at = 0; at < AHEAD; at++) {
    const day = addDays(from, at), boxes = open(mine, day, book).filter(({ batch, box }) => day >= firstDay(batch) && (box.place !== 'pot' || batch.day >= from))
    const isFree = ({ meal }: { meal: PlanMeal }) => {
      const planned = plan.days[day]?.[meal]
      return !planned?.mine && !planned?.hand?.length && (day !== from || (stillToCome(day, meal, facts) && !isEaten(plan, day, meal)))
    }
    const free = inTime(facts).filter(isFree), take = (meal: PlanMeal, { batch, box }: BoxAt) => { taken.add(box); found.push({ day, meal, batch, box }) }
    for (const { meal } of free) {
      const now = boxes.find(({ batch, box }) => batch.meal === meal && !taken.has(box))
      if (now) take(meal, now)
    }
    if (day !== from) continue
    for (const { meal } of free) {
      const last = (meal === 'lunch' || meal === 'dinner') && !found.some((each) => each.meal === meal)
        && boxes.find(({ batch, box, left }) => batch.meal !== 'breakfast' && !free.some((each) => each.meal === batch.meal) && !taken.has(box) && !left)
      if (last) take(meal, last)
    }
  }
  return found
}

/** A box as the meal it is. */
export const asMeal = ({ batch, box }: BoxAt, plan: MealPlan): PlannedDish => ({
  dish: batch.dish, foods: batch.portions[ME] ?? [], way: plan.answers.way, from: batch.day, ...(batch.instead && { instead: batch.instead }),
  box: { batch: batch.id, id: box.id },
})

/** The meals that come out of a box: those that were eaten, where nothing else stands, and the coming ones. */
export function boxDays(plan: MealPlan, from: string, facts: PlanFacts, book: Cookbook): MealPlan['days'] {
  const days: MealPlan['days'] = {}, put = (day: string, meal: PlanMeal, at: BoxAt) => { days[day] = { ...days[day], [meal]: asMeal(at, plan) } }
  for (const batch of plan.batches ?? []) for (const box of batch.boxes) {
    const { gone } = box, meal = gone?.meal ?? batch.meal
    if (box.of === ME && gone?.how === 'eaten' && !plan.days[gone.day]?.[meal]) put(gone.day, meal, { batch, box })
  }
  for (const each of prepDays(plan, from, facts, book)) put(each.day, each.meal, each)
  return days
}

/** The plan with these meals in it. */
export const laid = (plan: MealPlan, boxes: MealPlan['days']): MealPlan =>
  ({ ...plan, days: { ...plan.days, ...Object.fromEntries(Object.entries(boxes).map(([day, meals]) => [day, { ...plan.days[day], ...meals }])) } })

/** The plan with the boxes in their meals, for whoever shows, counts or logs it. Never to save. */
export const withBoxes = (plan: MealPlan, from: string, facts: PlanFacts, book: Cookbook): MealPlan =>
  plan.batches?.length ? laid(plan, boxDays(plan, from, facts, book)) : plan

const changed = (plan: MealPlan, change: (box: Box, batch: Batch) => Box): MealPlan =>
  ({ ...plan, batches: plan.batches?.map((batch) => ({ ...batch, boxes: batch.boxes.map((box) => change(box, batch)) })) })

/** "It's cooked": every box gets its place. */
export function cooked(plan: MealPlan, id: string, today: string, facts: PlanFacts, book: Cookbook): MealPlan {
  const now = { ...plan, batches: plan.batches?.map((batch) => batch.id === id ? { ...batch, day: today } : batch) }, batch = now.batches?.find((each) => each.id === id)
  if (!batch) return plan
  const keep = keepsOf(batch, book), days = new Map(prepDays(now, today, facts, book).filter((each) => each.batch === batch).map(({ box, day }) => [numberOf(box, batch), day]))
  // A box without a day waits in the freezer.
  const place = (box: Box) => { const day = days.get(numberOf(box, batch)); return day ? split([day], today, keep)[0] : keep.freezes ? 'freezer' : 'fridge' }
  return changed(now, (box, of) => of === batch && box.place === 'pot' ? { ...box, place: place(box) } : box)
}

const numberOf = (box: Box, batch: Batch): number => batch.boxes.filter(({ of }) => of === box.of).indexOf(box)
/** A box and those of the guests that go with it: the first with the first, and so on. */
export const along = ({ batch, box }: BoxAt): BoxAt[] => batch.boxes.filter((each) => numberOf(each, batch) === numberOf(box, batch)).map((each) => ({ batch, box: each }))

/** Where a box is found in the plan. */
export type BoxRef = NonNullable<PlannedDish['box']>
const withGuests = (plan: MealPlan, ref: BoxRef): Box[] => {
  const batch = plan.batches?.find(({ id }) => id === ref.batch), box = batch?.boxes.find(({ id }) => id === ref.id)
  return batch && box ? along({ batch, box }).map((each) => each.box) : []
}

/** What to do in the evening: tomorrow's boxes go from the freezer into the fridge, and a box nobody will eat in time goes into the
 * freezer. Rice must be frozen within the hour, and nothing is frozen twice. `again` is what to cook tomorrow, said once. */
export function evening(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): { thaw: BoxAt[]; freeze: BoxAt[]; again: RunsLow[] } {
  const coming = prepDays(plan, today, facts, book), isComing = (box: Box) => coming.some((each) => each.box === box)
  const late = open(allowed(plan, book), today, book).filter(({ batch, box }) => {
    const { days, freezes } = keepsOf(batch, book)
    return box.place === 'fridge' && !box.thawed && freezes && days === FRIDGE && !isComing(box)
  })
  return {
    thaw: coming.filter(({ day, box }) => day === addDays(today, 1) && box.place === 'freezer').flatMap(along).filter(({ box }) => box.place === 'freezer' && !box.gone),
    freeze: late.flatMap(along).filter(({ box }) => box.place === 'fridge' && !box.thawed && !box.gone),
    again: runsLow(plan, today, facts, book).filter(({ cook }) => cook === addDays(today, 1)),
  }
}

/** Puts boxes somewhere else. */
export const moved = (plan: MealPlan, boxes: readonly BoxAt[], to: 'fridge' | 'freezer', today: string): MealPlan => changed(plan, (box, batch) =>
  boxes.some((each) => each.batch.id === batch.id && each.box.id === box.id) ? { ...box, place: to, ...(to === 'fridge' && { thawed: today }) } : box)

/** Without a logged meal: thrown away, given away, or never there. */
export const putAway = (plan: MealPlan, boxes: readonly BoxAt[], today: string): MealPlan => changed(plan, (box, batch) =>
  !box.gone && boxes.some((each) => each.batch.id === batch.id && each.box.id === box.id) ? { ...box, gone: { day: today, how: 'away' } } : box)

export type RunsLow = { meal: PrepMeal; left: number; /** The day to cook again. */ cook: string; batch: Batch }

/** The meals whose boxes come to an end: three or fewer, and no more than half of the last pot. Cook on the same weekday as last time
 * when the boxes last until then or when that was the weekday the time before as well, otherwise on the last day that leaves no gap. */
export function runsLow(plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): RunsLow[] {
  const coming = prepDays(plan, today, facts, book)
  return PREP_MEALS.flatMap((meal): RunsLow[] => {
    const pots = (plan.batches ?? []).filter((batch) => batch.meal === meal).sort((a, b) => inOrder(a.day, b.day)), batch = pots.at(-1)
    if (!batch || !facts.meals.some((each) => each.meal === meal) || batch.boxes.some(({ place, gone }) => place === 'pot' && !gone)) return []
    const left = open(allowed(plan, book), today, book).filter((each) => each.batch.meal === meal).length, size = batch.boxes.filter(({ of }) => of === ME).length
    const over = batch.boxes.map(({ gone }) => gone?.day ?? '').sort(inOrder).at(-1)!
    if (left > 3 || left > size / 2 || (!left && daysBetween(over || batch.day, today) > FORGOTTEN)) return []
    const last = coming.filter((each) => each.meal === meal).at(-1)?.day ?? (isEaten(plan, today, meal) ? today : addDays(today, -1)), until = meal === 'dinner' ? addDays(last, 1) : last
    const before = pots.at(-2), isRhythm = !!before && daysBetween(before.day, batch.day) % 7 === 0
    let cook = addDays(batch.day, 7)
    while (cook < today) cook = addDays(cook, 7)
    return [{ meal, left, cook: isRhythm || cook <= until ? cook : until < today ? today : until, batch }]
  })
}

const SUNDAY = '2027-01-03'
/** The day a new pot is suggested for: when the boxes of this meal run out, else the coming Sunday. The person can take any other. */
export const cookDay = (plan: MealPlan, meal: PrepMeal, today: string, facts: PlanFacts, book: Cookbook): string =>
  runsLow(plan, today, facts, book).find((low) => low.meal === meal)?.cook ?? addDays(today, (daysBetween(today, SUNDAY) % 7 + 7) % 7)

/** "I ate one": the logged meal takes the box along, and at dinner those of the guests. */
export const ate = (plan: MealPlan, ref: BoxRef, { day, meal }: { day: string; meal: PlanMeal }): MealPlan => {
  const all = withGuests(plan, ref).filter(({ id }) => meal === 'dinner' || id === ref.id)
  return changed(plan, (box, batch) => all.includes(box) && !box.gone ? { ...box, gone: { day, how: 'eaten', ...(meal !== batch.meal && { meal }) } } : box)
}

/** Which meal of today a box is eaten as. A dinner box at the time of lunch is lunch, as long as nobody logged one. */
export function eatenAs({ batch, box }: BoxAt, plan: MealPlan, today: string, facts: PlanFacts, book: Cookbook): PlanMeal {
  const { now, meals, eaten } = facts, near = now && batch.meal !== 'breakfast' && meals.find(({ meal, time }) => (meal === 'lunch' || meal === 'dinner')
    && Math.abs(minuteOfDay(time) - minuteOfDay(now)) <= NEAR && !eaten?.some((each) => each.day === today && each.meal === meal))
  return near ? near.meal : prepDays(plan, today, facts, book).find((each) => each.day === today && each.batch.id === batch.id && each.box.id === box.id)?.meal ?? batch.meal
}

/** The day a box counts for when it is only marked as eaten. Long before today's mealtime it was yesterday's, and the meal of today
 * keeps its box. */
export function eatenOn({ meal, day }: Pick<Batch, 'meal' | 'day'>, today: string, { now, meals }: Pick<PlanFacts, 'now' | 'meals'>): string {
  const time = meals.find((each) => each.meal === meal)?.time
  return now && time && day < today && minuteOfDay(now) < minuteOfDay(time) - NEAR ? addDays(today, -1) : today
}

/** Undo, or a tap on a mark: the box is there again. */
export const putBack = (plan: MealPlan, ref: BoxRef): MealPlan => {
  const all = withGuests(plan, ref)
  return changed(plan, (box) => { const { gone, ...back } = box; return gone && all.includes(box) ? back : box })
}

/** Without a pot nobody cooked. */
export function tidied(plan: MealPlan, today: string): MealPlan {
  const isForgotten = ({ boxes, day }: Batch) => boxes.some(({ place }) => place === 'pot') && daysBetween(day, today) > FORGOTTEN
  return plan.batches?.some(isForgotten) ? { ...plan, batches: plan.batches.filter((batch) => !isForgotten(batch)) } : plan
}

/** Without the pots that still wait and hold something the person leaves out by now, so that nobody buys or cooks for them. The answer
 * may come from another device. Boxes that are cooked stay: somebody else can eat them. So does a pot whose dish only a newer app
 * knows, when its foods are known and hold nothing of it. */
export function withoutWrongPots(plan: MealPlan, book: Cookbook): MealPlan {
  const isNewer = ({ dish, portions }: Batch) => !dish.startsWith('own:') && !findDish(dish, plan.recipes, book)
    && (portions[ME] ?? []).every(([food]) => book.foods[food] && !isLeftOut(plan.answers.leaveOut, book.foods[food].tags))
  const isWrong = (batch: Batch) => batch.boxes.every(({ place }) => place === 'pot') && notFor(batch, plan, book).length > 0 && !isNewer(batch)
  return plan.batches?.some(isWrong) ? { ...plan, batches: plan.batches.filter((batch) => !isWrong(batch)) } : plan
}

/** What was eaten without the boxes. Five days from one pot are no habit. */
export const besideBoxes = (plan: MealPlan, eaten: readonly EatenMeal[]): readonly EatenMeal[] =>
  !plan.batches?.length ? eaten : eaten.filter((each) => !plan.batches!.some(({ boxes, meal }) =>
    boxes.some(({ gone }) => gone?.how === 'eaten' && gone.day === each.day && (gone.meal ?? meal) === each.meal)))

/** The cookbook with the dishes so many boxes can be made of, for `recommend`, `alternatives` and the lists: they suit a pot, keep
 * that long, make a whole meal without anything next to them, and hold no more red and processed meat than a week may. */
export function forBoxes(meal: PrepMeal, count: number, plan: MealPlan, facts: PlanFacts, book: Cookbook): Cookbook {
  const [{ goal }] = eaters(plan, meal, facts), isMeal = ({ meal: own }: CookbookDish) => (own === 'breakfast') === (meal === 'breakfast') && own !== 'snack'
  return {
    ...book, kitchens: book.kitchens.map((kitchen) => ({ ...kitchen, sides: [] })),
    dishes: book.dishes.filter((dish) => {
      const keep = keeps(dish, book)
      if (!isMeal(dish) || !suitsBoxes(dish, book) || mostBoxes(keep, meal) < count) return false
      const box = boxOf(dish, goal, plan, book)
      return box.protein >= LIMITS.mealProtein && !against(keep, box, meal, count)
    }),
  }
}
