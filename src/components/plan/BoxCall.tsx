import { lazy, Suspense } from 'react'
import { useStore } from '../../store/AppStore'
import { ErrorBoundary } from '../Recovery'
import { useBoxClocks } from './useBoxClocks'

const BoxAway = lazy(() => import('./BoxAway').then((module) => ({ default: module.BoxAway })))

/** Whoever filled the boxes and looks at another page is called there. Until a clock runs, nothing of it is loaded. */
export function BoxCall() {
  const { data, mealPlan: { plan } } = useStore(), { clocks, now } = useBoxClocks(data.profile?.user_id)
  if (!plan || !Object.keys(clocks).length) return null
  return <ErrorBoundary fallback={null}><Suspense fallback={null}><BoxAway owner={data.profile!.user_id} plan={plan} clocks={clocks} now={now} /></Suspense></ErrorBoundary>
}
