import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import type { Offer } from '../../lib/cookbook/day'
import { minutesOf, swapped, type Spot } from '../../lib/cookbook/flow'
import { isMain } from '../../lib/cookbook/limits'
import type { MealPlan } from '../../lib/cookbook/types'
import { dishName, figures } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { PlanSheet } from './PlanSheet'
import { think } from './think'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

/** Other dishes for one meal, the best fit first. One tap takes one, one button chooses, and the rest of the plan stays. */
export function SwapSheet({ desk, plan, spot, onClose }: { desk: PlanDesk; plan: MealPlan; spot: Spot; onClose: () => void }) {
  const { kit, known, language } = desk, { book, names } = kit!, { facts } = known!, words = FLOW_WORDS[language], now = plan.days[spot.day]?.[spot.meal]
  const [offers, setOffers] = useState<Offer[] | null>(null)
  useEffect(() => {
    let active = true
    void think(book, 'alternatives', plan, spot.day, spot.meal, facts).then((found) => { if (active) setOffers(found) })
    return () => { active = false }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  const take = ({ planned }: Offer) => { desk.change((running) => swapped(running, spot, planned)); onClose() }
  return (
    <PlanSheet title={words.another} close={words.close} onClose={onClose} footer={offers?.[0] && <button type="button" className="main-button" onClick={() => take(offers[0])}>{words.forMe}</button>}>
      {now && <p className="hint">{words.insteadOf(dishName(now.dish, plan, names))}</p>}
      <div aria-live="polite" aria-busy={!offers}>
        {!offers && <p className="verdict">{words.looking}</p>}
        {offers && !offers.length && <p className="verdict">{words.noOther}</p>}
      </div>
      <ul className="rows">
        {offers?.map((each) => (
          <li key={each.planned.dish}><button type="button" onClick={() => take(each)}>
            <b>{dishName(each.planned.dish, plan, names)}</b>
            <span>{figures(minutesOf(each.planned, plan, book), each.totals, PLATE_WORDS[language])}</span>
            {each.hit === 2 && <span>{words.off}</span>}
          </button></li>
        ))}
      </ul>
      {!now?.from && isMain(spot.meal, facts.meals.map(({ meal }) => meal)) && <Link className="quiet-link" to={`/meal-plan/plate?day=${spot.day}&meal=${spot.meal}`}>{words.simpler}</Link>}
    </PlanSheet>
  )
}
