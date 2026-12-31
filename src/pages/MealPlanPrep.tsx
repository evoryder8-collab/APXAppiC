import { useEffect, useState } from 'react'
import { Navigate, useSearchParams } from 'react-router-dom'
import type { CookTables } from '../components/plan/cookView'
import { PrepChoose } from '../components/plan/PrepChoose'
import { PrepFill } from '../components/plan/PrepFill'
import { PrepPot } from '../components/plan/PrepPot'
import { isWaiting } from '../components/plan/prepView'
import { RunningPlan, Waiting } from '../components/plan/Room'
import type { PlanDesk } from '../components/plan/usePlan'
import { loadCooking } from '../lib/cookbook/load'
import type { MealPlan } from '../lib/cookbook/types'
import '../components/plan/prep.css'

/** Cook once, eat for days: the choice, and with `?batch=` the pot and its boxes. */
export function MealPlanPrep() {
  return <RunningPlan>{(desk, plan) => <Prep desk={desk} plan={plan} />}</RunningPlan>
}

function Prep({ desk, plan }: { desk: PlanDesk; plan: MealPlan }) {
  const [tables, setTables] = useState<CookTables | null>(null), [failed, setFailed] = useState(false), [tries, setTries] = useState(0), [params] = useSearchParams()
  useEffect(() => {
    let active = true
    setFailed(false)
    loadCooking().then((read) => { if (active) setTables(read) }, () => { if (active) setFailed(true) })
    return () => { active = false }
  }, [tries])
  if (!tables) return <Waiting desk={{ ...desk, failed, again: () => setTries(tries + 1) }} />
  const asked = params.get('batch'), batch = plan.batches?.find(({ id }) => id === asked)
  // Its pot has left the plan: taken out, by a new answer, or on another device.
  if (asked && !batch) return <Navigate to="/meal-plan" replace />
  if (batch && !isWaiting(batch)) return <PrepFill key={batch.id} desk={desk} plan={plan} batch={batch} />
  return batch ? <PrepPot key={batch.id} desk={desk} plan={plan} batch={batch} tables={tables} />
    : <PrepChoose key={params.toString()} desk={desk} plan={plan} cooking={tables.cooking} />
}
