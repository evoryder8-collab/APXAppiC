import { boxFacts } from '../../lib/cookbook/facts'
import { isUnknown, knowing, minutesOf, type Spot } from '../../lib/cookbook/flow'
import { loadCookbook, loadWords } from '../../lib/cookbook/load'
import { totals } from '../../lib/cookbook/plate'
import { withBoxes } from '../../lib/cookbook/prep'
import { foodRow, mealItems } from '../../lib/cookbook/serving'
import { cookedAt } from '../../lib/cookbook/tools'
import type { MealPlan, PlanMeal, PlannedDish, PlanReason } from '../../lib/cookbook/types'
import { mealTotals, type ComposerFoodItem, type FoodRecord, type LoggedMeal } from '../../lib/food'
import type { IntroLanguage } from '../../lib/introLanguage'
import { dishName } from './dayWords'
import { eveningSays } from './eveningSays'
import { FLOW_WORDS } from './flowWords'
import type { LoggedDish } from './IngredientsSheet'
import type { PlateKit } from './kit'
import { planMark } from './planMarks'
import { boxOf } from './prepView'
import { PREP_WORDS } from './prepWords'
import { takeBox } from './takeBox'

/** A meal of the plan as something to show and to log. Undefined when nothing is planned there, or a dish this version does not know. */
export function plannedMeal({ book, names, language, cooking }: Pick<PlateKit, 'book' | 'names' | 'language' | 'cooking'>, plan: MealPlan, day: string, meal: PlanMeal, rows: readonly FoodRecord[] = []) {
  const planned = plan.days[day]?.[meal]
  if (!planned || isUnknown(planned, plan, book)) return undefined
  const dish = cookedAt(planned.dish, plan, book), name = dishName(planned.dish, plan, names, FLOW_WORDS[language])
  const foods = planned.foods.filter(([key]) => book.foods[key])
  return {
    day, meal, planned, dish, name, totals: totals(foods, book), minutes: minutesOf(planned, plan, book, cooking),
    logged: { name, meal, foods: foods.map(([key, grams]) => ({ row: rows.find(({ id }) => id.toLowerCase() === key) ?? foodRow(key, book.foods[key], names.foods[key] ?? key), grams })) } satisfies LoggedDish,
  }
}
export type ShownMeal = NonNullable<ReturnType<typeof plannedMeal>>

export type MealToLog = {
  name: string; items: ComposerFoodItem[]; kcal: number
  /** "From the freezer", and what takes the box off the count once the meal is logged (takeBox.ts). */
  from?: string; takeBox?: () => ReturnType<typeof takeBox>
}
/** Who asks, and what they ate. */
export type Asking = { data: Parameters<typeof boxFacts>[0]; meals: readonly LoggedMeal[]; foods: readonly FoodRecord[] }

/** The same for the places outside the plan. Null also with a food only another device knows, because then the meal would be too small. */
export async function mealFromPlan(plan: MealPlan, { day, meal }: Spot, language: IntroLanguage, { data, meals, foods: rows }: Asking): Promise<MealToLog | null> {
  const [book, names] = await Promise.all([loadCookbook(), loadWords(language)]), kit = knowing({ book, names, language }, plan, rows)
  const { today, facts } = boxFacts(data, meals, new Date()), shown = plannedMeal(kit, withBoxes(plan, today, facts, kit.book), day, meal, rows)
  if (!shown || shown.logged.foods.length < shown.planned.foods.length) return null
  const { name, foods } = shown.logged, byId = new Map(foods.map(({ row }) => [row.id, row]))
  const items = mealItems(foods.map(({ row, grams }) => [row.id, grams]), (id) => byId.get(id)!)
  const { box } = shown.planned, at = boxOf(shown.planned, plan)
  return {
    name, items, kcal: mealTotals(items).kcal, ...(at && { from: PREP_WORDS[language].from[at.box.place] }),
    ...(box && { takeBox: () => takeBox(plan, box, { day, meal }, data.profile?.user_id, boxFacts(data, meals, new Date()), kit.book) }),
  }
}

/** What the reminder of the evening says about the boxes. Null when nothing is to be done. Without access to the plan nobody is asked for a new pot. */
export async function eveningFromPlan(plan: MealPlan, language: IntroLanguage, mayCook: boolean, { data, meals, foods: rows }: Asking): Promise<{ title: string; text: string } | null> {
  const [book, names] = await Promise.all([loadCookbook(), loadWords(language)]), { today, facts } = boxFacts(data, meals, new Date())
  return eveningSays(plan, today, facts, knowing({ book, names, language }, plan, rows), language, mayCook ? planMark('not-again', data.profile?.user_id)?.split(' ') : plan.batches?.map(({ id }) => id))
}

/** Why a meal stands in the plan. "Tomorrow is as before" says nothing where no tomorrow is planned. */
export const whyOf = ({ why = [] }: PlannedDish, { answers }: MealPlan): PlanReason[] => answers.week === false ? why.filter(({ kind }) => kind !== 'tonight_only') : why
