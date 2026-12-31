import { useEffect, useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { FLOW_WORDS } from '../components/plan/flowWords'
import { PlanReady } from '../components/plan/PlanReady'
import { PlanSetup } from '../components/plan/PlanSetup'
import { PlanWeek } from '../components/plan/PlanWeek'
import { PlanStop, Unreadable, Waiting } from '../components/plan/Room'
import { think } from '../components/plan/think'
import { usePlan } from '../components/plan/usePlan'

/** The meal plan: the way into it, and once it runs, the week. */
export function MealPlan() {
  const desk = usePlan(), { language, kit, known, running, stored } = desk, words = FLOW_WORDS[language], navigate = useNavigate()
  const [step, setStep] = useState<'making' | 'ready' | null>(null)
  // Where in the browser's history the person is, which they may change while the week is made. '' once they left.
  const { key } = useLocation(), place = useRef(key)
  useEffect(() => { place.current = key; return () => { place.current = '' } }, [key])
  if (stored.needsNewerApp || stored.isBroken) return <Unreadable desk={desk} />
  if (!kit || !known) return <Waiting desk={desk} />
  if (step === 'making') return <PlanStop title={words.making} />
  if (!running && !stored.isKnown) return <PlanStop title={words.notYet} text={words.notYetText} />
  if (!running) {
    return <PlanSetup desk={desk} onMake={(draft, stepOf) => {
      setStep('making')
      void think(kit.book, 'tended', draft, known.today, known.facts).then(({ plan }) => {
        desk.begin(() => plan)
        setStep('ready')
        // The questions are answered, so the way back from here leads out of them.
        const steps = stepOf(place.current)
        if (steps) void navigate(-steps)
      })
    }} />
  }
  return step === 'ready' ? <PlanReady desk={desk} plan={desk.shown!} onWeek={() => { setStep(null); window.scrollTo(0, 0) }} /> : <PlanWeek desk={desk} plan={running} />
}
