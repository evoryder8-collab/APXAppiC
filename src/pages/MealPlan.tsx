import { useEffect, useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { FLOW_WORDS } from '../components/plan/flowWords'
import { PlanReady } from '../components/plan/PlanReady'
import { PlanSetup } from '../components/plan/PlanSetup'
import { PlanWeek } from '../components/plan/PlanWeek'
import { PlanStop, Unreadable, useWayBack, Waiting } from '../components/plan/Room'
import { think } from '../components/plan/think'
import { usePlan } from '../components/plan/usePlan'
import { WEEK_PAGE, wishPage, type Wish } from '../components/plan/WhatToCook'
import { PLATE_WORDS } from '../components/plan/words'
import { mergePlan } from '../lib/cookbook/mergePlan'
import type { MealPlan as Plan } from '../lib/cookbook/types'

/** The meal plan: the way into it, and once it runs, the week, or the meals somebody chose. */
export function MealPlan() {
  const desk = usePlan(), { language, kit, known, running, hasWeek, stored } = desk, words = FLOW_WORDS[language], navigate = useNavigate(), goBack = useWayBack()
  const [step, setStep] = useState<'making' | 'ready' | null>(null)
  // Where in the browser's history the person is, which they may change while the week is made. '' once they left.
  const { key, pathname, search } = useLocation(), place = useRef(key)
  useEffect(() => { place.current = key; return () => { place.current = '' } }, [key])
  /** The page of one meal or one pot. It opens over "Your meals", so first the way back out of the questions is gone. */
  const [opens, setOpens] = useState<{ from: string; page: string } | null>(null)
  useEffect(() => { if (opens && opens.from !== key) void navigate(opens.page) }, [opens, key, navigate])
  if (stored.needsNewerApp || stored.isBroken) return <Unreadable desk={desk} />
  if (!kit || !known) return <Waiting desk={desk} />
  if (step === 'making') return <PlanStop title={words.making} />
  if (opens) return <PlanStop title={PLATE_WORDS[language].setting} />
  if (!running && !stored.isKnown) return <PlanStop title={words.notYet} text={words.notYetText} />
  if (!running) {
    const begin = async (draft: Plan, wish: Wish, stepOf: (key: string) => number) => {
      const plan = { ...draft, answers: { ...draft.answers, week: false } }
      if (wish.what !== 'week') {
        setOpens({ from: key, page: wishPage(wish, known) })
        desk.begin(() => ({ ...plan, days: {} }))
        void navigate(-stepOf(key))
        return
      }
      setStep('making')
      const week = await think(kit.book, 'answered', plan, { week: true }, known.today, known.facts)
      desk.begin(() => week)
      setStep('ready')
      // The questions are answered, so the way back from here leads out of them.
      const steps = stepOf(place.current)
      if (steps) void navigate(-steps)
    }
    return <PlanSetup key="first" desk={desk} onMake={(...made) => void begin(...made)} />
  }
  if (!hasWeek && stored.allowed && pathname + search === WEEK_PAGE) {
    /** From now on every meal is planned, around what is there already. */
    const fill = async (draft: Plan) => {
      setStep('making')
      desk.change((plan) => mergePlan(running, draft, plan, kit.book))
      await desk.answer({ week: true })
      setStep('ready')
      if (place.current === key) goBack()
    }
    return <PlanSetup key="week" desk={desk} running={running} onMake={(draft) => void fill(draft)} />
  }
  return step === 'ready' ? <PlanReady desk={desk} plan={desk.shown!} onWeek={() => { setStep(null); window.scrollTo(0, 0) }} /> : <PlanWeek desk={desk} plan={running} />
}
