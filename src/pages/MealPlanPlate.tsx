import { useEffect, useMemo, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { FLOW_WORDS } from '../components/plan/flowWords'
import { Plate } from '../components/plan/Plate'
import { Waiting } from '../components/plan/Room'
import { usePlan } from '../components/plan/usePlan'
import { findDish } from '../lib/cookbook/dish'
import { draftPlan } from '../lib/cookbook/facts'
import { nextMain, placed, remembered } from '../lib/cookbook/flow'
import { forTonight } from '../lib/cookbook/serving'
import type { MealPlan, PlanAnswers, PlanMeal } from '../lib/cookbook/types'

/** The plate with this person's own target. `?day=2026-12-30&meal=dinner` opens it on one meal of the running plan, for that meal only. */
export function MealPlanPlate() {
  const desk = usePlan(), { language, kit, known, running, food } = desk, words = FLOW_WORDS[language]
  const [params] = useSearchParams()

  // Nobody has a plan before the setup. Until then the answers stay on this page and nothing is sent.
  const [draft, setDraft] = useState<MealPlan | null>(null)
  useEffect(() => { if (known && !draft) setDraft(draftPlan(known.facts.goal, language, Math.floor(Math.random() * 2 ** 30))) }, [known, draft, language])
  const day = params.get('day') ?? known?.today ?? '', asked = params.get('meal') as PlanMeal | null
  const planned = asked && running?.days[day]?.[asked]
  // Only for this meal, so what is chosen here must not change the plan's own answers.
  const [tonight, setTonight] = useState<PlanAnswers | null>(null)
  const plan = useMemo(() => planned ? { ...running!, answers: tonight ?? { ...running!.answers, stop: (kit && findDish(planned.dish, [], kit.book)?.stop) ?? running!.answers.stop } }
    : running ? { ...running, answers: { ...running.answers, ...desk.answering } } : draft, [planned, running, tonight, desk.answering, draft, kit])
  const onAnswers = (change: Partial<PlanAnswers>, isClosing?: boolean) => {
    if (planned) {
      setTonight((now) => ({ ...(now ?? plan!.answers), ...change }))
      if (change.appliances) void desk.answer({ appliances: change.appliances }, isClosing) // every meal is cooked in the same kitchen
    } else if (running) void desk.answer(change, isClosing)
    else setDraft((now) => now && { ...now, answers: { ...now.answers, ...change } })
  }

  // The meal stays the same while the page is open, also once it was logged.
  const [next, setNext] = useState<PlanMeal | null>(null)
  useEffect(() => { if (known && !next) setNext(nextMain(known.today, known.facts)) }, [known, next])
  const meal = planned ? asked : next

  if (!kit || !known || !plan || !meal) return <Waiting desk={desk} />
  return (
    <Plate key={`${day} ${meal} ${language}`} kit={kit} plan={plan} facts={known.facts} wants={known.wants} day={day} meal={meal} onAnswers={onAnswers}
      prep={!!running && desk.stored.allowed}
      diary={{ find: desk.find, onAdd: (dish, serving) => {
        if (planned?.dish === serving.dish.id) desk.change((now) => remembered(now, { day, meal }, forTonight(serving), known.facts, kit.book))
        return desk.log(dish, day)
      }, onTakeOut: (id) => food.deleteMeal(id), isLogged: (id) => food.meals.some((each) => each.id === id) }}
      planned={planned ? { dish: planned, isTonight: day === known.today && meal === 'dinner', onChange: (dish) => {
        setTonight(null)
        desk.change((now) => placed(remembered(now, { day, meal }, dish, known.facts, kit.book), { day, meal }, dish))
      } } : undefined}
      footer={running ? () => <div className="to-week">{!planned && <p>{words.follows}</p>}<Link to="/meal-plan" className="quiet-link">{words.toWeek}</Link></div> : undefined} />
  )
}
