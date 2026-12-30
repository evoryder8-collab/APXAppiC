import { useState } from 'react'
import { daysAhead, nextMeal } from '../../lib/cookbook/flow'
import type { MealPlan } from '../../lib/cookbook/types'
import { dayName } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { GuideCards } from './GuideCards'
import { MealCautions, mealFigures, MealPicture, PlanNotes, shownMeal, useReason } from './Meal'
import { Room } from './Room'
import { ToolLine } from './Tools'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

/** "Your plan is ready", with the next meal first: at five in the afternoon that is dinner. */
export function PlanReady({ desk, plan, onWeek }: { desk: PlanDesk; plan: MealPlan; onWeek: () => void }) {
  const { language, known, gaveWay } = desk, words = FLOW_WORDS[language], { today, facts } = known!
  const spot = nextMeal(plan, today, facts), meal = spot && shownMeal(desk, plan, spot), [cards, setCards] = useState(false), [guide, onReason] = useReason()
  return (
    <Room desk={desk} footer={(
      <>
        <button type="button" className="main-button" aria-haspopup="dialog" onClick={() => setCards(true)}>{words.how}</button>
        <button type="button" className="quiet-link" onClick={onWeek}>{words.toWeek}</button>
      </>
    )}>
      <h1 tabIndex={-1} ref={(title) => title?.focus({ preventScroll: true })}>{words.ready}</h1>
      <p className="lead">{words.days(daysAhead(plan, today).length)}</p>
      {meal && (
        <section className="first-meal">
          <p className="kicker">{meal.day === today ? words.start[meal.meal] : `${dayName(meal.day, today, language, words)}, ${words.meal[meal.meal].toLocaleLowerCase(language)}`}</p>
          <MealPicture meal={meal} desk={desk} />
          <h2>{meal.name}</h2>
          <p className="figures">{mealFigures(meal, desk)}</p>
          <ToolLine dish={meal.dish} words={PLATE_WORDS[language]} onOpen={onReason} />
          <MealCautions meal={meal} plan={plan} desk={desk} />
        </section>
      )}
      <PlanNotes desk={desk} gaveWay={gaveWay} onReason={onReason} />
      {guide}
      {cards && <GuideCards desk={desk} plan={plan} onClose={() => setCards(false)} onOpen={onWeek} />}
    </Room>
  )
}
