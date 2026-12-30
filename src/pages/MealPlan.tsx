import { useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { FLOW_WORDS } from '../components/plan/flowWords'
import { PlanReady } from '../components/plan/PlanReady'
import { PlanSetup } from '../components/plan/PlanSetup'
import { PlanWeek } from '../components/plan/PlanWeek'
import { PlanStop, Waiting } from '../components/plan/Room'
import { think } from '../components/plan/think'
import { usePlan } from '../components/plan/usePlan'

/** The meal plan: the way into it, and once it runs, the week. */
export function MealPlan() {
  const desk = usePlan(), { language, kit, known, running, stored } = desk, words = FLOW_WORDS[language], navigate = useNavigate()
  const [step, setStep] = useState<'making' | 'ready' | null>(null)
  if (stored.needsNewerApp) return <PlanStop title={words.newerApp} text={words.newerAppText} />
  if (!kit || !known) return <Waiting desk={desk} />
  if (step === 'making') return <PlanStop title={words.making} />
  if (!running && !stored.isKnown) return <PlanStop title={words.notYet} text={words.notYetText} />
  if (!running) {
    return <PlanSetup desk={desk} onMake={(draft, steps) => {
      setStep('making')
      void think(kit.book, 'tended', draft, known.today, known.facts).then(({ plan }) => {
        desk.begin(() => plan)
        setStep('ready')
        // The questions are answered, so the way back from here leads out of them.
        void navigate(-steps)
      })
    }} />
  }
  return step === 'ready' ? <PlanReady desk={desk} plan={running} onWeek={() => { setStep(null); window.scrollTo(0, 0) }} /> : <PlanWeek desk={desk} plan={running} />
}
