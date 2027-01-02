import { useMemo, useState } from 'react'
import { againOn, halfADay, there, type Spot, type There } from '../../lib/cookbook/flow'
import { inTime, stillToCome } from '../../lib/cookbook/goal'
import type { GaveWay } from '../../lib/cookbook/limits'
import { keeps } from '../../lib/cookbook/prep'
import { setTable } from '../../lib/cookbook/table'
import type { MealPlan, PlanMeal } from '../../lib/cookbook/types'
import { displayFoodName, mealTotals } from '../../lib/food'
import type { UsualMeal } from '../../lib/usualMeal'
import { dayName, figures, foodList, weekday } from './dayWords'
import { FLOW_WORDS, limitLine } from './flowWords'
import { GuideSheet } from './GuideSheet'
import { PlatePhoto } from './PlatePhoto'
import { Cautions, ReasonLine } from './ReasonLine'
import { amount } from './say'
import { plannedMeal, whyOf, type ShownMeal } from './plannedMeal'
import { boxOf } from './prepView'
import { PREP_WORDS } from './prepWords'
import type { PlanDesk } from './usePlan'
import { toolText } from './Tools'
import { PLATE_WORDS } from './words'

/** What the ready screen, the week and the cards show of one meal of the plan. */

export const timeOf = ({ meal }: Pick<Spot, 'meal'>, { known, language }: PlanDesk): string =>
  [FLOW_WORDS[language].meal[meal], known!.facts.meals.find((each) => each.meal === meal)?.time].filter(Boolean).join(', ')

export const shownMeal = ({ kit, food }: PlanDesk, plan: MealPlan, { day, meal }: Spot): ShownMeal | undefined => plannedMeal(kit!, plan, day, meal, food.foods)

/** The photo of the dish, or in large letters what is on it. */
export function MealPicture({ meal, desk: { kit, language } }: { meal: ShownMeal; desk: PlanDesk }) {
  const { book } = kit!, lines = meal.planned.foods.flatMap(([key, grams]) => {
    const row = meal.logged.foods.find((each) => each.row.id.toLowerCase() === key || each.row.provider_product_id === `fitr-kitchen:${key}`)?.row
    return !book.foods[key] || book.foods[key].kind === 'taste' ? [] : [{ key, name: kit!.names.foods[key] ?? (row ? displayFoodName(row, language) : key), amount: `${amount(grams, language)} ${PLATE_WORDS[language].gram}` }]
  }).slice(0, 7)
  return <PlatePhoto dish={meal.planned.dish} photo={meal.dish?.photo} title={meal.name} lacks={meal.dish?.missing && toolText(meal.dish, PLATE_WORDS[language])} lines={lines} near={[]} />
}

/** "From the freezer" in the place of the minutes. */
export function mealFigures(meal: ShownMeal, { language, running }: PlanDesk): string {
  const at = running && boxOf(meal.planned, running)
  return at ? `${PREP_WORDS[language].from[at.box.place].replaceAll(' ', '\u00a0')}, ${figures(undefined, meal.totals, PLATE_WORDS[language])}` : figures(meal.planned.box ? undefined : meal.minutes, meal.totals, PLATE_WORDS[language]) // the pot has its own page with its minutes
}

/** Why this meal stands there, each reason one line that opens its page of the guide. */
export function MealReasons({ meal, plan, desk: { kit, language }, onReason }: { meal: ShownMeal; plan: MealPlan; desk: PlanDesk; onReason: (topic: string) => void }) {
  const words = FLOW_WORDS[language], again = againOn(plan, meal), lines = whyOf(meal.planned, plan).flatMap((why) => kit!.reason(why) ?? [])
  if (again) lines.unshift({ topic: 'cook_twice', text: words.pot(weekday(again.day, language), words.meal[again.meal].toLocaleLowerCase(language)) })
  const at = boxOf(meal.planned, plan), prep = PREP_WORDS[language], { fresh } = keeps({ id: meal.planned.dish, foods: meal.planned.foods }, kit!.book)
  return (
    <>
      {lines.map((line) => <ReasonLine key={line.text} {...line} onOpen={onReason} />)}
      {at && !at.box.gone && <p className="reason">{prep.heat}{at.box.place === 'freezer' && ` ${prep.frozen}`}</p>}
      {at && fresh.length > 0 && <p className="reason">{prep.fresh(foodList(fresh, kit!.names, words))}</p>}
    </>
  )
}

export function MealCautions({ meal, plan, desk: { kit, known } }: { meal: ShownMeal; plan: MealPlan; desk: PlanDesk }) {
  const table = useMemo(() => setTable(plan, known!.facts, kit!.book), [plan, known, kit])
  return <Cautions keys={table.cautions(meal.planned.foods)} names={kit!.names} />
}

/** What the plan could not do, and what it leaves to the person: one sentence for each, never a list of failures. */
export function PlanNotes({ desk: { known, language }, gaveWay, onReason }: { desk: PlanDesk; gaveWay: readonly GaveWay[]; onReason: (topic: string) => void }) {
  const words = FLOW_WORDS[language], { today, facts } = known!, half = halfADay(facts)
  const limit = limitLine(gaveWay, today, (day) => dayName(day, today, language, words), words)
  return (
    <>
      {limit && <ReasonLine topic="limits" text={limit} onOpen={onReason} />}
      {half && <p className="reason">{words.half(words.meal[half])}</p>}
    </>
  )
}

/** A page of the guide over this screen, and the way to ask for one. */
export function useReason() {
  const [topic, setTopic] = useState<string | null>(null)
  return [topic && <GuideSheet key={topic} topic={topic} onClose={() => setTopic(null)} />, setTopic] as const
}

export const isOver = ({ day, meal }: Spot, { known }: PlanDesk): boolean => day === known!.today && !stillToCome(day, meal, known!.facts)

/** The meals of a day in the order they are eaten, and what stands in each. */
export const mealsOfDay = (plan: MealPlan, day: string, { kit, known, usual }: PlanDesk): ({ meal: PlanMeal } & There<UsualMeal>)[] =>
  inTime(known!.facts).flatMap(({ meal }) => {
    const here = there(plan, { day, meal }, usual, kit!.book)
    return here ? [{ meal, ...here }] : []
  })

/** What a habit is made of, and what it brings. */
export const usualSays = (usual: UsualMeal, { language }: PlanDesk) => {
  const { kcal, protein_g: protein, carbs_g: carbs, fat_g: fat } = mealTotals(usual.items)
  return { name: usual.items.map(({ food }) => displayFoodName(food, language)).join(', '), totals: { kcal, protein, carbs, fat } }
}
