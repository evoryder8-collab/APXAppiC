import { lazy, Suspense } from 'react'
import { useLocation } from 'react-router-dom'
import { useStore } from '../../store/AppStore'
import { ErrorBoundary } from '../Recovery'
import { COOK_PAGE, readStove } from './cookStove'

const StoveAway = lazy(() => import('./StoveAway').then((module) => ({ default: module.StoveAway })))

/** Whoever cooks and looks at another page is called there. Until something is on, nothing of it is loaded. */
export function StoveCall() {
  const owner = useStore().data.profile?.user_id, { pathname } = useLocation()
  if (!owner || pathname === COOK_PAGE || !readStove(owner).cooking) return null
  return <ErrorBoundary fallback={null}><Suspense fallback={null}><StoveAway key={owner} owner={owner} /></Suspense></ErrorBoundary>
}
