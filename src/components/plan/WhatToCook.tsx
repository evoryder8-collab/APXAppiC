import { useId, type ReactNode } from 'react'
import type { KnownFacts } from '../../lib/cookbook/facts'
import { nextMain, nextTime } from '../../lib/cookbook/flow'
import { inTime } from '../../lib/cookbook/goal'
import type { PrepMeal } from '../../lib/cookbook/prep'
import type { PlanMeal } from '../../lib/cookbook/types'
import { FLOW_WORDS } from './flowWords'
import { useReason } from './Meal'
import { prepMeals, prepPage } from './prepView'
import { PREP_WORDS } from './prepWords'
import { MealIcon, PotIcon, WeekIcon } from './Tools'
import type { PlanDesk } from './usePlan'

/** What somebody wants from the plan. Whoever cooks once is not handed a week. */
export type Wish = { what: 'one'; meal: PlanMeal } | { what: 'pot'; meal: PrepMeal } | { what: 'week' }

/** The plate before a whole week, for a plan that runs without one. */
export const WEEK_PAGE = '/meal-plan?week'
/** Where the answer leads. */
export const wishPage = (wish: Wish, { today, facts }: KnownFacts): string => wish.what === 'week' ? WEEK_PAGE
  : wish.what === 'pot' ? prepPage({ meal: wish.meal }) : `/meal-plan/plate?${new URLSearchParams(nextTime(wish.meal, today, facts))}`

/** "What would you like to cook?" The first two answers ask for which meal right there. */
export function WhatToCook({ desk, wish, onWish, heading: Heading = 'h2' }: { desk: PlanDesk; wish: Wish | null; onWish: (wish: Wish) => void; heading?: 'h1' | 'h2' }) {
  const { kit, known, language, stored } = desk, { today, facts } = known!, flow = FLOW_WORDS[language], words = flow.ask, prep = PREP_WORDS[language], id = useId(), [guide, onReason] = useReason()
  const next = wish && 'meal' in wish ? wish.meal : nextMain(today, facts), pots = stored.allowed ? prepMeals(facts) : []
  const wishFor = <Meal extends PlanMeal>(meals: Meal[]): Meal => meals.find((meal) => meal === next) ?? meals.at(-1)!
  const answer = (now: Wish, icon: ReactNode, title: string, hint: string, meals: PlanMeal[] = []) => {
    const isOn = wish?.what === now.what
    return (
      <div className="wish" data-on={isOn || undefined}>
        <label><input type="radio" name={id} checked={isOn} onChange={() => onWish(now)} />{icon}<span><b>{title}</b><span>{hint}</span></span></label>
        {isOn && meals.length > 1 && (
          <div role="group" aria-labelledby={`${id}meal`}>
            <p id={`${id}meal`}>{words.which}</p>
            <div className="picks">{meals.map((meal) => <button key={meal} type="button" aria-pressed={meal === next} onClick={() => onWish({ ...now, meal } as Wish)}>{flow.meal[meal]}</button>)}</div>
          </div>
        )}
      </div>
    )
  }
  const meals = inTime(facts).map(({ meal }) => meal)
  return (
    <>
      <Heading id={id} tabIndex={-1}>{words.title}</Heading>
      <div className="wishes" role="radiogroup" aria-labelledby={id}>
        {answer({ what: 'one', meal: wishFor(meals) }, <MealIcon />, words.one, words.oneHint, meals)}
        {pots.length > 0 && answer({ what: 'pot', meal: wishFor(pots) }, <PotIcon />, prep.way, prep.wayHint, pots)}
        {answer({ what: 'week' }, <WeekIcon />, words.week, words.weekHint)}
      </div>
      {kit!.guide.topics.what_to_cook && <button type="button" className="quiet-link wish-how" aria-haspopup="dialog" onClick={() => onReason('what_to_cook')}>{prep.how}</button>}
      {guide}
    </>
  )
}
