import { useLayoutEffect, useMemo, useRef, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { onStove } from '../../lib/cookbook/prep'
import type { Batch, MealPlan } from '../../lib/cookbook/types'
import { ChevronRightIcon } from '../Icons'
import { COOK_PAGE, type CookAsked } from './cookStove'
import { cookView, type CookTables } from './cookView'
import { dayName, dishName } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { MealCautions, MealPicture } from './Meal'
import { PlanSheet } from './PlanSheet'
import { mineOf } from './prepView'
import { PREP_WORDS } from './prepWords'
import { BackToWeek, Room } from './Room'
import { BasketIcon } from './Tools'
import { shownBox, takeOff } from './useBoxes'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

const NO_BREAK = '\u00a0'

/** A pot that waits: what it needs until it is cooked. */
export function PrepPot({ desk, plan, batch, tables }: { desk: PlanDesk; plan: MealPlan; batch: Batch; tables: CookTables }) {
  const { kit, known, language, owner } = desk, { book, names } = kit!, { today } = known!, words = PREP_WORDS[language], flow = FLOW_WORDS[language], plate = PLATE_WORDS[language]
  const navigate = useNavigate(), [asks, setAsks] = useState(false)
  const heading = useRef<HTMLHeadingElement>(null)
  useLayoutEffect(() => { window.scrollTo({ top: 0, behavior: 'instant' }); heading.current?.focus({ preventScroll: true }) }, [])
  const { appliances, way } = plan.answers, name = dishName(batch.dish, plan, names, flow), { dish, foods = [] } = onStove(batch, plan, book, tables.cooking) ?? {}
  const whole = { dish: batch.dish, foods, way, ...(batch.instead && { instead: batch.instead }) }
  const isGuided = useMemo(() => !!cookView({ pot: whole, appliances, others: {}, learned: {}, batch: batch.id }, kit!, tables), [batch, plan.answers, kit, tables]) // eslint-disable-line react-hooks/exhaustive-deps
  const shown = shownBox(desk, plan, { batch, box: batch.boxes[0] })
  const time = (count: number) => plate.time(count).replaceAll(' ', NO_BREAK)

  const meal: CookAsked = { owner: owner!, meal: { day: batch.day, meal: batch.meal, name, pot: whole, appliances, others: {}, plates: batch.boxes.length, logged: null, batch: batch.id } }
  return (
    <Room desk={desk} kitchen={dish?.kitchen} className="prep" footer={(
      <>
        {isGuided && <Link to={COOK_PAGE} state={meal} className="main-button">{names.cook.now}</Link>}
        <button type="button" className={isGuided ? 'quiet-link' : 'main-button'} onClick={() => takeOff(desk, batch)}>{words.isCooked}</button>
      </>
    )}>
      <div className="prep-top"><BackToWeek language={language} /></div>
      <div className="prep-name">
        <h1 ref={heading} tabIndex={-1} data-size={name.length > 40 ? 'long' : undefined}>{name}</h1>
        <p className="lead">{words.fromOne(words.meals[batch.meal](mineOf(batch).length), dayName(batch.day, today, language, flow))}</p>
      </div>
      {shown && <><MealPicture meal={shown} desk={desk} /><MealCautions meal={shown} plan={plan} desk={desk} /></>}
      {dish && <div className="glassy"><div className="prep-numbers"><p><b>{time(dish.work)}</b><span>{words.ready(time(dish.wait))}</span></p></div></div>}
      <Link to="/meal-plan/shopping" className="shop-row"><BasketIcon /><span><b>{flow.list}</b><span>{words.onList}</span></span><ChevronRightIcon className="link-arrow" /></Link>
      <button type="button" className="quiet-link prep-drop" aria-haspopup="dialog" onClick={() => setAsks(true)}>{words.notNow}</button>
      {asks && (
        <PlanSheet title={words.drop} close={plate.close} onClose={() => setAsks(false)} footer={(
          <>
            <button type="button" className="main-button" onClick={() => { desk.change((now) => ({ ...now, batches: now.batches?.filter(({ id }) => id !== batch.id) })); navigate('/meal-plan', { replace: true }) }}>{words.dropIt}</button>
            <button type="button" className="main-button quiet" onClick={() => setAsks(false)}>{words.keepIt}</button>
          </>
        )}><p>{desk.hasWeek ? words.dropText : words.dropMine}</p></PlanSheet>
      )}
    </Room>
  )
}
