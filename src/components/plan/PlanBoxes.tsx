import { useMemo, useRef, useState, type CSSProperties } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { findDish } from '../../lib/cookbook/dish'
import { photoAddress } from '../../lib/cookbook/load'
import { addDays } from '../../lib/cookbook/numbers'
import { along, ate, eatenAs, eatenOn, evening, moved, notFor, putAway, putBack, runsLow, type BoxAt, type BoxRef, type RunsLow } from '../../lib/cookbook/prep'
import type { MealPlan } from '../../lib/cookbook/types'
import { ChevronRightIcon } from '../Icons'
import { dayName, dishName, listed, weekday } from './dayWords'
import { DOOR } from './doorWords'
import { FLOW_WORDS } from './flowWords'
import { Tick, useLogged } from './Logged'
import { useReason } from './Meal'
import { planMark, savePlanMark } from './planMarks'
import { PlanSheet } from './PlanSheet'
import { runsOut } from './prepSay'
import { boxCards, isWaiting, mineOf, prepPage, type BoxCard, type BoxMark } from './prepView'
import { PREP_WORDS } from './prepWords'
import { capital } from './say'
import { stayAway } from './Tools'
import { logMeal, sameAgain, shownBox, staying } from './useBoxes'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'
import './plate.css'
import './flow.css'
import './prep.css'
import './boxes.css'

const NO_BREAK = '\u00a0'
const refOf = ({ batch, box }: BoxAt): BoxRef => ({ batch: batch.id, id: box.id })

/** The boxes on the Simple page: how many are left, the one thing to do tonight, and when to cook again. It comes with the first pot
 * and goes with the last box. */
export function PlanBoxes({ desk, plan }: { desk: PlanDesk; plan: MealPlan }) {
  const { kit, known, language, owner, stored } = desk, { book, names } = kit!, { today, facts } = known!, words = PREP_WORDS[language], flow = FLOW_WORDS[language]
  const { cards, thaw, freeze, low } = useMemo(() => ({ cards: boxCards(plan, today, facts, book), ...evening(plan, today, facts, book), low: runsLow(plan, today, facts, book) }), [plan, today, facts, book])
  const [notAgain, setNotAgain] = useState(() => (planMark('not-again', owner) ?? '').split(' ')), place = useRef<HTMLDivElement>(null)
  const pot = plan.batches?.find((batch) => isWaiting(batch) && batch.day <= today), again = stored.allowed ? low.find(({ batch }) => !notAgain.includes(batch.id)) : undefined
  if (!cards.length && !again && !pot) return null
  const photoOf = (dish: string) => findDish(dish, plan.recipes, book)?.photo, [warm, deep] = book.kitchens.find(({ id }) => id === plan.answers.kitchens[0])?.light ?? DOOR[language].light
  // The button goes with its card, and a keyboard goes on from here.
  const done = (action: () => void) => { action(); place.current?.focus({ preventScroll: true }) }
  const tonight = (boxes: BoxAt[], to: 'fridge' | 'freezer', title: string, text: string) => boxes.length > 0 && (
    <section className="box-card box-tonight" data-place="freezer">
      <Box photo={photoOf(boxes[0].batch.dish)} />
      <div><h2>{title}</h2><p>{text}</p></div>
      <button type="button" className="main-button" onClick={() => done(() => desk.change((now) => moved(now, boxes, to, today)))}>{words.done}</button>
    </section>
  )
  return (
    <div ref={place} tabIndex={-1} className="box-cards" data-no-translate lang={language} style={{ '--a': warm, '--b': deep } as CSSProperties}>
      {pot && (
        <Link to={prepPage({ batch: pot.id })} className="box-card box-pot"><span><b>{words.cook.today}</b><span>{dishName(pot.dish, plan, names, flow)}</span></span><ChevronRightIcon className="door-more" /></Link>
      )}
      {tonight(thaw, 'fridge', words.thaw(weekday(addDays(today, 1), language), thaw.length), words.thawNow(thaw.length))}
      {tonight(freeze, 'freezer', words.late(freeze.length), words.freezeNow(freeze.length))}
      {cards.map((card) => <Boxes key={card.meal} desk={desk} plan={plan} card={card} photoOf={photoOf} />)}
      {again && <CookAgain key={again.batch.id} desk={desk} plan={plan} low={again} until={cards.find(({ meal }) => meal === again.meal)?.until} onAway={() => done(() => {
        const away = [...notAgain.filter((id) => plan.batches!.some((batch) => batch.id === id)), again.batch.id]
        savePlanMark('not-again', owner!, away.join(' '))
        setNotAgain(away)
      })} />}
    </div>
  )
}

const Box = ({ photo }: { photo?: string }) => <span className="box">{photo && <img src={photoAddress(`${photo}.avif`)} alt="" loading="lazy" decoding="async" draggable={false} onError={stayAway} />}</span>

/** The boxes of one meal. */
function Boxes({ desk, plan, card, photoOf }: { desk: PlanDesk; plan: MealPlan; card: BoxCard; photoOf: (dish: string) => string | undefined }) {
  const { kit, known, language } = desk, { book, names, guide } = kit!, { today, facts } = known!, words = PREP_WORDS[language], flow = FLOW_WORDS[language], plate = PLATE_WORDS[language]
  const { meal, marks, fridge, freezer, until, next, old, notFor } = card, left = fridge + freezer, { busy, button, log, line } = useLogged(desk), [reason, onReason] = useReason()
  /** Which box is looked at, or null for the list of them. */
  const [sheet, setSheet] = useState<{ box: BoxRef | null } | null>(null), picked = sheet?.box && marks.find(({ batch, box }) => batch.id === sheet.box!.batch && box.id === sheet.box!.id)
  const as = next && eatenAs(next, plan, today, facts, book), shown = next && shownBox(desk, plan, next, today, as), figure = (says: string) => says.replaceAll(' ', NO_BREAK)
  const dayOf = ({ day }: BoxMark) => day ? dayName(day, today, language, flow) : words.later, isIn = ({ is }: BoxMark) => words.place[is]
  const hidden = notFor.filter((each): each is keyof typeof flow.hides => each in flow.hides)
  return (
    <section className="box-card" aria-label={words.yours[meal]}>
      <h2><span>{words.yours[meal]}</span>
        {guide.topics.boxes_left ? <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => onReason('boxes_left')}>{words.how}</button> : <small>{capital(weekday(today, language), language)}</small>}</h2>
      {left > 0 && <p className="box-count"><b>{left}</b><span>{words.left(fridge, freezer)}{until && <small>{until === today ? words.enoughToday : words.enough(weekday(until, language))}</small>}</span></p>}
      <ul className="box-marks">
        {marks.map((mark) => (
          <li key={`${mark.batch.id} ${mark.box.id}`}>
            <button type="button" data-is={mark.is} data-place={mark.is} aria-haspopup="dialog" aria-label={`${dayOf(mark)}, ${isIn(mark)}`} onClick={() => setSheet({ box: refOf(mark) })}>
              <Box photo={photoOf(mark.batch.dish)} />
              {mark.is === 'eaten' && <Tick label="" />}
              <span>{mark.day ? weekday(mark.day, language, 'short') : NO_BREAK}</span>
            </button>
          </li>
        ))}
      </ul>
      {notFor.length > 0 && <p className="box-note">{hidden.length ? words.notFor(listed(hidden.map((each) => flow.hides[each][0].toLocaleLowerCase(language)), flow)) : words.notForDiet}</p>}
      {old.length > 0 && (
        <div className="box-old"><p>{words.tooOld(old.length)}</p><button type="button" className="main-button quiet" onClick={() => desk.change((now) => putAway(now, old.flatMap(along), today))}>{words.throwIt(old.length)}</button></div>
      )}
      <div className="box-ends">
        {shown && <button ref={button} type="button" className="main-button" disabled={busy} onClick={() => log(...logMeal(desk, shown))}>{words.ateOne}</button>}
        <button type="button" className="main-button quiet" aria-haspopup="dialog" onClick={() => setSheet({ box: null })}>{words.change}</button>
      </div>
      {line}
      {shown && <p className="box-note">{words.logs(figure(plate.kcal(Math.round(shown.totals.kcal))), figure(plate.protein(Math.round(shown.totals.protein))), as === meal ? undefined : flow.meal[as!].toLocaleLowerCase(language))}</p>}
      {shown && !fridge && <p className="box-note">{words.frozen}</p>}
      {sheet && !picked && (
        <PlanSheet title={words.which} close={plate.close} onClose={() => setSheet(null)}>
          <ul className="rows">
            {marks.map((mark) => <li key={`${mark.batch.id} ${mark.box.id}`}><button type="button" onClick={() => setSheet({ box: refOf(mark) })}><b>{dayOf(mark)}</b><span>{dishName(mark.batch.dish, plan, names, flow)}, {isIn(mark)}</span></button></li>)}
          </ul>
        </PlanSheet>
      )}
      {picked && (
        <PlanSheet title={dayOf(picked)} kicker={`${dishName(picked.batch.dish, plan, names, flow)}, ${isIn(picked)}`} close={plate.close} onClose={() => setSheet(null)}>
          <Correct desk={desk} mark={picked} onDone={() => setSheet(null)} />
        </PlanSheet>
      )}
      {reason}
    </section>
  )
}

/** Eaten, still there or thrown away. */
function Correct({ desk: { known, language, change }, mark, onDone }: { desk: PlanDesk; mark: BoxMark; onDone: () => void }) {
  const { today, facts } = known!, words = PREP_WORDS[language], { batch, is } = mark, ref = refOf(mark)
  const choice = (label: string, isNow: boolean, edit: (plan: MealPlan) => MealPlan) => (
    <button type="button" aria-pressed={isNow} onClick={() => { if (!isNow) change((plan) => edit(putBack(plan, ref))); onDone() }}>{label}</button>
  )
  return (
    <>
      <div className="picks tall">
        {choice(words.ate, is === 'eaten', (plan) => ate(plan, ref, { day: eatenOn(batch, today, facts), meal: batch.meal }))}
        {choice(words.there, is !== 'eaten' && is !== 'away', (plan) => plan)}
        {choice(words.thrown, is === 'away', (plan) => putAway(plan, along(mark), today))}
      </div>
      <p className="hint">{words.onlyCount}</p>
    </>
  )
}

/** "Cook again on Sunday?" */
function CookAgain({ desk, plan, low, until, onAway }: { desk: PlanDesk; plan: MealPlan; low: RunsLow; until?: string; onAway: () => void }) {
  const { kit, known, language } = desk, { today } = known!, words = PREP_WORDS[language], flow = FLOW_WORDS[language], navigate = useNavigate(), [busy, setBusy] = useState(false), [reason, onReason] = useReason()
  const fits = !notFor(low.batch, plan, kit!.book).length, out = runsOut(low, until, plan, kit!.book, language)
  const same = async () => {
    const isHere = staying()
    setBusy(true)
    try {
      const to = await sameAgain(desk, plan, low)
      if (isHere()) navigate(to)
    } finally { setBusy(false) }
  }
  return (
    <section className="box-card box-again">
      <h2>{low.cook === today ? words.again.today : low.cook === addDays(today, 1) ? words.again.tomorrow : words.again.on(weekday(low.cook, language))}</h2>
      {out && <p>{out}</p>}
      {fits && <p className="box-note">{capital(words.meals[low.meal](mineOf(low.batch).length), language)}, {dishName(low.batch.dish, plan, kit!.names, flow)}</p>}
      <div className="box-ends">
        {fits && <button type="button" className="main-button" disabled={busy} onClick={() => void same()}>{words.same}</button>}
        <Link to={prepPage({ meal: low.meal })} className={fits ? 'main-button quiet' : 'main-button'}>{words.other}</Link>
      </div>
      {kit!.guide.topics.cook_again && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => onReason('cook_again')}>{words.how}</button>}
      <button type="button" className="door-away" aria-label={DOOR[language].away} onClick={onAway}>×</button>
      {reason}
    </section>
  )
}
