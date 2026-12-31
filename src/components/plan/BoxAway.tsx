import { useEffect } from 'react'
import { Link, useLocation } from 'react-router-dom'
import type { MealPlan } from '../../lib/cookbook/types'
import { useLanguage } from '../../lib/i18n'
import { saveClock, type BoxClocks } from './boxClock'
import { openBell, ringBell } from './cookBell'
import { placesNow, PREP_PAGE, prepPage } from './prepView'
import { PREP_WORDS } from './prepWords'
import './plate.css'
import './prep.css'

const MINUTE = 60_000
/** It rings again after so long without an answer, and gives up after an hour. The words stay. */
const AGAIN = 5 * MINUTE, QUIET = 60 * MINUTE

/** "Into the cold with the boxes", over whatever page is open. */
export function BoxAway({ owner, plan, clocks, now }: { owner: string; plan: MealPlan; clocks: BoxClocks; now: number }) {
  const { language } = useLanguage(), { pathname, search } = useLocation(), words = PREP_WORDS[language]
  // After a reload any tap may be the one that allows this browser a sound.
  useEffect(() => {
    const open = () => { void openBell() }
    document.addEventListener('click', open, true)
    return () => document.removeEventListener('click', open, true)
  }, [])
  const batch = plan.batches?.find(({ id, boxes }) => clocks[id]?.ends <= now && boxes.some(({ gone }) => !gone)), late = batch ? now - clocks[batch.id].ends : 0
  const ring = batch && late < QUIET ? `${batch.id}.${Math.floor(late / AGAIN)}` : null
  useEffect(() => {
    if (!ring) return
    navigator.vibrate?.([200, 100, 200])
    return ringBell()
  }, [ring])
  if (!batch || (pathname === PREP_PAGE && new URLSearchParams(search).get('batch') === batch.id)) return null
  const { fridge, freezer } = placesNow(batch)
  return (
    <aside className="box-call" role="alert" data-no-translate lang={language}>
      <h2>{words.cold}</h2>
      <p>{words.lids} {words.places(fridge, freezer)}{language === 'th' ? '' : '.'}</p>
      <div>
        <button type="button" className="main-button" onClick={() => saveClock(owner, batch.id, null)}>{words.away(fridge + freezer)}</button>
        <Link to={prepPage({ batch: batch.id })} className="main-button quiet">{words.showMe}</Link>
      </div>
    </aside>
  )
}
