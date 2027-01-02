import { useEffect, useMemo, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { FLOW_WORDS } from '../components/plan/flowWords'
import { Plate } from '../components/plan/Plate'
import { savePlanMark } from '../components/plan/planMarks'
import { homeOf } from '../components/plan/prepView'
import { useWayBack, Waiting } from '../components/plan/Room'
import { usePlan } from '../components/plan/usePlan'
import { findDish } from '../lib/cookbook/dish'
import { draftPlan } from '../lib/cookbook/facts'
import { nextMain } from '../lib/cookbook/flow'
import type { MealPlan, PlanAnswers, PlanMeal } from '../lib/cookbook/types'

/** The plate with this person's own target. `?day=2026-12-30&meal=dinner` opens it for one meal only: one that is planned, or in a
 * plan without a week one that somebody wants to choose. */
export function MealPlanPlate() {
  const desk = usePlan(), { language, kit, known, running, hasWeek, owner } = desk, words = FLOW_WORDS[language], goBack = useWayBack()
  const [params] = useSearchParams()

  // Nobody has a plan before the setup. Until then the answers stay on this page and nothing is sent.
  const [draft, setDraft] = useState<MealPlan | null>(null)
  useEffect(() => { if (known && !draft) setDraft(draftPlan(known.facts.goal, language, Math.floor(Math.random() * 2 ** 30))) }, [known, draft, language])
  const day = params.get('day') ?? known?.today ?? '', asked = params.get('meal') as PlanMeal | null
  const planned = (asked && running?.days[day]?.[asked]) || undefined
  // A browser may bring this page back days later. Then it is no longer about that meal.
  const isFree = !!running && !hasWeek && /^\d{4}-\d\d-\d\d$/.test(day) && !!known && day >= known.today && known.facts.meals.some(({ meal }) => meal === asked), isSingle = !!planned || isFree
  const kitchens = useMemo(() => running && known && kit ? homeOf(running, planned?.dish, known.facts, kit.book) : [], [running, planned?.dish, known, kit])
  // Only for this meal, so what is chosen here must not change the plan's own answers.
  const [tonight, setTonight] = useState<PlanAnswers | null>(null)
  const plan = useMemo(() => isSingle ? { ...running!, answers: tonight ?? { ...running!.answers, kitchens, stop: (planned && kit && findDish(planned.dish, [], kit.book)?.stop) ?? running!.answers.stop } }
    : running ? { ...running, answers: { ...running.answers, ...desk.answering } } : draft, [isSingle, planned, running, tonight, kitchens, desk.answering, draft, kit])
  const onAnswers = (change: Partial<PlanAnswers>, isClosing?: boolean) => {
    if (isSingle) {
      setTonight((now) => ({ ...(now ?? plan!.answers), ...change }))
      if (change.appliances) void desk.answer({ appliances: change.appliances }, isClosing) // every meal is cooked in the same kitchen
    } else if (running) void desk.answer(change, isClosing)
    else setDraft((now) => now && { ...now, answers: { ...now.answers, ...change } })
  }

  // The meal stays the same while the page is open, also once it was logged.
  const [next, setNext] = useState<PlanMeal | null>(null)
  useEffect(() => { if (known && !next) setNext(nextMain(known.today, known.facts)) }, [known, next])
  const meal = isSingle ? asked : next

  if (!kit || !known || !plan || !meal) return <Waiting desk={desk} />
  return (
    <Plate key={`${day} ${meal} ${language}`} kit={kit} plan={plan} facts={known.facts} wants={known.wants} today={known.today} day={day} meal={meal} onAnswers={onAnswers}
      prep={!!running && desk.stored.allowed} diary={desk.diary} single={isSingle ? { dish: planned, kitchens } : undefined}
      onTake={running ? (dish, spot, found) => {
        desk.take(dish, spot, found)
        if (!isSingle) return
        savePlanMark('taken', owner!, `${spot.day} ${spot.meal}`) // the week opens there
        goBack()
      } : undefined}
      footer={running ? () => <div className="to-week">{!isSingle && hasWeek && <p>{words.follows}</p>}<Link to="/meal-plan" className="quiet-link">{hasWeek ? words.toWeek : words.meals}</Link></div> : undefined} />
  )
}
