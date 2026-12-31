import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import type { Offer } from '../../lib/cookbook/day'
import { minutesOf, swapped, type Spot } from '../../lib/cookbook/flow'
import { isMain } from '../../lib/cookbook/limits'
import { cookedAt } from '../../lib/cookbook/tools'
import { APPLIANCES, type MealPlan } from '../../lib/cookbook/types'
import { dishName, figures } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { PlanSheet } from './PlanSheet'
import { think } from './think'
import { NoTool, SmallPlate, SortedHint, ToolLine } from './Tools'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

/** Other dishes for one meal, the best fit first. One tap takes one, one button chooses, and the rest of the plan stays. */
export function SwapSheet({ desk, plan, spot, onClose }: { desk: PlanDesk; plan: MealPlan; spot: Spot; onClose: () => void }) {
  const { kit, known, language } = desk, { book, names } = kit!, { facts } = known!, words = FLOW_WORDS[language], plate = PLATE_WORDS[language], now = plan.days[spot.day]?.[spot.meal]
  const [offers, setOffers] = useState<Offer[] | null>(null), [asks, setAsks] = useState<Offer | null>(null)
  useEffect(() => {
    let active = true
    void think(book, 'alternatives', plan, spot.day, spot.meal, facts).then((found) => { if (active) setOffers(found) })
    return () => { active = false }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  const take = ({ planned }: Offer) => { desk.change((running) => swapped(running, spot, planned)); onClose() }
  const best = offers?.find(({ missing }) => !missing), dishes = offers?.map(({ planned }) => cookedAt(planned.dish, plan, book)) ?? []
  return (
    <PlanSheet title={words.another} close={words.close} onClose={onClose} footer={best && <button type="button" className="main-button" onClick={() => take(best)}>{words.forMe}</button>}>
      {now && <p className="hint">{words.insteadOf(dishName(now.dish, plan, names, words))}</p>}
      <div aria-live="polite" aria-busy={!offers}>
        {!offers && <p className="verdict">{words.looking}</p>}
        {offers && !offers.length && <p className="verdict">{words.noOther}</p>}
      </div>
      <SortedHint dishes={dishes.flatMap((dish) => dish ?? [])} words={plate} />
      <ul className="rows">
        {offers?.map((each, index) => (
          <li key={each.planned.dish}><button type="button" className="with-plate" aria-haspopup={each.missing && 'dialog'} onClick={() => each.missing ? setAsks(each) : take(each)}>
            <SmallPlate dish={dishes[index]} />
            <b>{dishName(each.planned.dish, plan, names, words)}</b>
            <span>{figures(minutesOf(each.planned, plan, book), each.totals, plate)}</span>
            <ToolLine dish={dishes[index]} words={plate} sign={!dishes[index]?.photo} />
            {each.hit === 2 && <span>{words.off}</span>}
          </button></li>
        ))}
      </ul>
      {!now?.from && isMain(spot.meal, facts.meals.map(({ meal }) => meal)) && <Link className="quiet-link" to={`/meal-plan/plate?day=${spot.day}&meal=${spot.meal}`}>{words.simpler}</Link>}
      {asks?.missing && (
        <PlanSheet title={dishName(asks.planned.dish, plan, names, words)} close={words.close} back={words.another} onClose={() => setAsks(null)}>
          <NoTool missing={asks.missing} words={plate} onAnyway={() => take(asks)} onHave={() => {
            take(asks)
            void desk.answer({ appliances: APPLIANCES.filter((each) => plan.answers.appliances.includes(each) || asks.missing!.includes(each)) })
          }} />
        </PlanSheet>
      )}
    </PlanSheet>
  )
}
