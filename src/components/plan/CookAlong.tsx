import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { flushSync } from 'react-dom'
import { Link, Navigate, useLocation, useNavigate } from 'react-router-dom'
import { tapsOf } from '../../lib/cookbook/cook'
import { LATE, type CookRun, type OpenCall } from '../../lib/cookbook/cookRun'
import { remembered } from '../../lib/cookbook/flow'
import { loadCooking } from '../../lib/cookbook/load'
import { CookBar, land } from './CookBar'
import { CookMap, cookPhoto, CookStep, type CookScreen } from './CookCards'
import { COOK_PAGE, eatenOn, isSameMeal, saveTold, wasTold, type CookAsked, type CookingMeal, type CookMeal } from './cookStove'
import { cookView, goesOn, lastTap, placeOf, type CookView } from './cookView'
import { COOK_WORDS, silenced } from './cookWords'
import { FLOW_WORDS } from './flowWords'
import type { PlateKit } from './kit'
import { useReason } from './Meal'
import { PlanSheet } from './PlanSheet'
import { isWaiting, prepPage } from './prepView'
import { PREP_WORDS } from './prepWords'
import { ReasonLine } from './ReasonLine'
import { PageTop, Room, Waiting } from './Room'
import { stayAway } from './Tools'
import { staying, takeOff } from './useBoxes'
import { inTheDay, usePlan, type PlanDesk } from './usePlan'
import { useBell, useCalls, useStove } from './useStove'
import { PLATE_WORDS } from './words'
import './cook.css'

type Tables = Awaited<ReturnType<typeof loadCooking>>

/** Cook along: one page to scroll for someone who has never cooked. A tap is only needed where something goes on the stove, and the
 * page calls when it has to be turned or comes off. */
export function CookAlong() {
  const desk = usePlan(), { kit, owner } = desk, [tables, setTables] = useState<Tables | null>(null), [failed, setFailed] = useState(false), [tries, setTries] = useState(0)
  useEffect(() => {
    let active = true
    setFailed(false)
    loadCooking().then((read) => { if (active) setTables(read) }, () => { if (active) setFailed(true) })
    return () => { active = false }
  }, [tries])
  if (!kit || !tables || !owner) return <Waiting desk={{ ...desk, failed: desk.failed || failed, again: () => { desk.again(); setTries(tries + 1) } }} />
  return <Kitchen key={owner} desk={desk} kit={kit} tables={tables} owner={owner} />
}

function Kitchen({ desk, kit, tables, owner }: { desk: PlanDesk; kit: PlateKit; tables: Tables; owner: string }) {
  const { language, food, running, known } = desk, words = COOK_WORDS[language], plate = PLATE_WORDS[language], navigate = useNavigate()
  const state = useLocation().state as CookAsked | null, [kept, keep] = useState<CookMeal | null>(null), asked = state?.owner === owner ? state.meal : kept
  const stove = useStove(owner), { cooking, learned, now } = stove, isSilent = useBell()
  const shown = useMemo((): CookingMeal | null => cooking && (!asked || isSameMeal(cooking, asked)) ? cooking : asked && { ...asked, learned, run: {}, touched: 0 }, [cooking, asked, learned])
  const view = useView(shown, kit, tables), isOther = !!cooking && cooking !== shown, other = useView(isOther ? cooking : null, kit, tables), on = isOther ? other : view
  const { calls, call } = useCalls(stove, on), isOn = calls.length > 0
  // The call on the other pages has to be here before the connection is gone.
  useEffect(() => { void import('./StoveAway').catch(() => {}) }, [])

  const [here, follow] = useHere(view?.page.cards.length ?? 0), [guide, onReason] = useReason()
  const [asking, setAsking] = useState<number | null>(null), [isTold] = useState(() => wasTold(owner))
  const [eaten, setEaten] = useState<{ view: CookView; line: string; more: number } | null>(null), [busy, setBusy] = useState(false), [failed, setFailed] = useState(false)
  /** The card the hands were on when a call took them away from it. */
  const left = useRef<number | null>(null)

  // Whoever comes back to a stove that is on goes on where the hands are needed next.
  useLayoutEffect(() => {
    if (view && Object.keys(shown!.run).length) follow(placeOf(view.page, shown!.run), 'back')
    else window.scrollTo({ top: 0, behavior: 'instant' })
  }, [view?.dish.id, eaten]) // eslint-disable-line react-hooks/exhaustive-deps

  function reply(due: OpenCall, isDone: boolean) {
    const run = stove.answer(on!.page, due, isDone)
    if (!isOther && !eaten) goOn(run)
    else land()
  }
  function undo() {
    // After the very first tap nothing is on any more, and the page still shows this dish.
    keep(cooking)
    stove.undo()
    left.current = null
    follow(cooking!.before!.run[tapped!.card] ? null : tapped!.card, 'gently')
  }
  const toStove = () => { keep(null); setEaten(null); navigate(COOK_PAGE) }
  // Later the button would only be a danger to a clock that is right.
  const tapped = cooking?.before && view && !isOther && !eaten && now - cooking.touched < LATE ? lastTap(view.page, cooking.before.run, cooking.run) : null
  const screenOf = (of: CookView, { run, pot }: CookingMeal): CookScreen => ({ ...of, names: isSilent ? silenced(of.names, language) : of.names, run, pot, now, language, words, plate })
  const bar = (idle?: ReactNode) => cooking && on ? (
    <CookBar screen={screenOf(on, cooking)} calls={calls} call={call} dish={isOther || eaten ? cooking.name : undefined} idle={idle} note={stove.isKept ? undefined : words.notKept}
      undo={tapped && { ...tapped, onUndo: undo, onReason }} onAnswer={reply} onDish={toStove} />
  ) : idle ? <section className="cook-bar" aria-label={words.stove}>{idle}</section> : null

  // The same room as while it cooked, so the bar at its bottom keeps the call somebody opened before the dinner was saved.
  if (eaten) return <Room desk={desk} kitchen={eaten.view.dish.kitchen} className="cook cook-eaten" footer={isOn ? bar() : undefined}><Eaten desk={desk} eaten={eaten} onReason={onReason} />{guide}</Room>
  if (!shown || !view) return <Navigate to="/meal-plan" replace />
  const prep = PREP_WORDS[language], { page, dish, names } = view, { cook } = names, { cards } = page, screen = screenOf(view, shown), last = cards.length

  /** Goes on where the hands are needed next, and after an interruption back to what they were doing. */
  const goOn = (run: CookRun) => {
    const old = shown.run, isStart = Object.keys(run).length > Object.keys(old).length, next = goesOn(page, old, run, here)
    if (!isStart && next !== null && here < next && !run[here]) left.current = here
    follow(isStart ? left.current ?? next : next, 'gently')
    if (isStart) left.current = null
  }
  const start = (card: number) => {
    saveTold(owner)
    goOn(stove.start(shown, card))
  }
  const eat = async () => {
    const isHere = staying()
    setBusy(true)
    setFailed(false)
    const { logged, day, meal, pot } = shown, today = known ? eatenOn(day, known.today) : day, wasIn = !!logged && !!inTheDay(food, today, logged)
    try {
      if (logged && !wasIn) {
        if (known && running?.days[day]?.[meal]?.dish === pot.dish) desk.change((plan) => remembered(plan, { day, meal }, pot, known.facts, kit.book))
        await desk.log(logged, today)
      }
      const sum = (what: 'kcal_100' | 'protein_100') => Math.round((logged?.foods ?? []).reduce((all, { row, grams }) => all + (row[what] ?? 0) * grams / 100, 0))
      // What was learned on the way counts from the next time on, so the difference is what this evening taught.
      const more = isOther ? 0 : Object.entries(learned).reduce((all, [key, minutes]) => all + minutes - (shown.learned[key] ?? 0), 0)
      if (isHere()) setEaten({ view, line: wasIn ? words.wasIn : logged ? words.eaten(sum('kcal_100'), sum('protein_100')) : '', more })
      if (!isOther) stove.finish()
      if (isHere()) navigate(COOK_PAGE, { replace: true })
    } catch { setFailed(true) }
    setBusy(false)
  }

  /** Nobody eats out of the big pot. It goes into its boxes. */
  const toBoxes = () => {
    const batch = running?.batches?.find(({ id }) => id === shown.batch)
    if (batch && isWaiting(batch)) takeOff(desk, batch)
    if (!isOther) stove.finish()
    navigate(batch ? prepPage({ batch: batch.id }) : '/meal-plan', { replace: true })
  }

  const isHot = cards.some(({ start: heats }) => heats && heats.place !== 'stand'), firstClock = cards.findIndex((each) => each.start?.calls.length), firstHands = cards.findIndex((each) => !each.start && !each.ahead)
  const step = (card: number) => {
    const { start: clock } = cards[card]
    return (
      <CookStep key={card} screen={screen} card={card} here={here} isCalm={card === firstHands}
        onStart={() => isOther && isOn ? setAsking(card) : start(card)}
        extra={<>
          {card === firstClock && !isTold && !isSilent && <ReasonLine topic="stove_calls" text={words.onlyOpen} onOpen={onReason} />}
          {clock && shown.learned[clock.key] > 0 && <ReasonLine topic="stove_learns" text={cook.learned} onOpen={onReason} />}
        </>} />
    )
  }
  const ahead = cards.filter((each) => each.ahead).length, plateIsShown = !!dish.photo && screen.photos.at(-1)?.card.includes(`meal-photos/${dish.photo}`)
  return (
    <Room desk={desk} kitchen={dish.kitchen} className="cook" footer={bar(here < last && <div className="cook-idle"><b>{cook.scroll}</b>{tapsOf(page) > 0 && <span>{cook.scroll_why}</span>}</div>)}>
      <PageTop title={names.dishes[dish.id] ?? shown.name} language={language}>
        <p className="lead">{plate.ready(plate.time(page.minutes))}</p>
        {shown.plates > 1 && <p className="lead">{words.plates(shown.plates)}</p>}
        <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => onReason('cook_along')}>{words.how}</button>
      </PageTop>
      {page.uncooked.length > 0 && <p className="cook-warns">{cook.uncooked.replace('{foods}', page.uncooked.map((each) => names.foods[each] ?? each).join(', '))}</p>}
      {dish.raw && <p className="cook-warns">{plate.eatenRaw}</p>}
      <CookMap screen={screen} here={here} onGo={(card) => follow(card)} />
      <div className="cook-cards">
        {ahead > 0 && <section className="cook-ahead" aria-label={cook.ahead}><p className="kicker">{cook.ahead}</p>{cards.slice(0, ahead).map((_, card) => step(card))}</section>}
        {cards.slice(ahead).map((_, card) => step(ahead + card))}
        <article id={`cook-${last}`} className="cook-card cook-end" data-state={here === last ? 'now' : undefined}>
          {dish.photo && !plateIsShown && <div className="cook-photos" data-plate><img src={cookPhoto(`meal-photos/${dish.photo}`)} alt="" loading="lazy" draggable={false} onError={stayAway} /></div>}
          <h2 tabIndex={-1}>{shown.batch ? prep.fill : words.enjoy}</h2>
          {shown.batch ? <button type="button" className="main-button cook-go" disabled={!known} onClick={toBoxes}>{isHot ? prep.isOff : prep.isCooked}</button>
            : <button type="button" className="main-button cook-go" disabled={busy || !food.ready} onClick={() => void eat()}>{isHot ? cook.eat_off : cook.eat}</button>}
          {failed && <p className="failed" role="alert">{plate.notSaved}</p>}
        </article>
      </div>
      {asking !== null && cooking && (
        <PlanSheet title={words.busy} close={plate.close} onClose={() => setAsking(null)} footer={(
          <>
            <button type="button" className="main-button" onClick={() => { setAsking(null); toStove() }}>{words.backTo}</button>
            <button type="button" className="main-button quiet" onClick={() => { flushSync(() => setAsking(null)); start(asking) }}>{words.stopThem}</button>
          </>
        )}><p>{words.busyText(cooking.name)}</p></PlanSheet>
      )}
      {guide}
    </Room>
  )
}

/** After "Let's eat": what is in the day now, and what the stove taught. */
function Eaten({ desk, eaten: { view: { dish }, line, more }, onReason }: {
  desk: PlanDesk; eaten: { view: CookView; line: string; more: number }; onReason: (topic: string) => void
}) {
  const words = COOK_WORDS[desk.language], flow = FLOW_WORDS[desk.language], heading = useRef<HTMLHeadingElement>(null)
  useLayoutEffect(() => {
    window.scrollTo({ top: 0, behavior: 'instant' })
    if (!document.activeElement?.closest('.cook-bar')) heading.current!.focus({ preventScroll: true })
  }, [])
  return (
    <>
      {dish.photo && <img className="cook-plate" src={cookPhoto(`meal-photos/${dish.photo}`)} alt="" draggable={false} onError={stayAway} />}
      <h1 ref={heading} tabIndex={-1}>{words.enjoy}</h1>
      {line && <p className="lead">{line}</p>}
      {more > 0 && <ReasonLine topic="stove_learns" text={words.taught(more)} onOpen={onReason} />}
      <Link to="/" className="main-button">{flow.toMyDay}</Link>
      <Link to="/meal-plan" className="quiet-link">{desk.hasWeek ? flow.toWeek : flow.meals}</Link>
    </>
  )
}

const useView = (meal: CookingMeal | null, kit: PlateKit, tables: Tables): CookView | null => {
  const { pot, appliances, others, learned, batch } = meal ?? {}
  return useMemo(() => pot ? cookView({ pot, appliances: appliances!, others: others!, learned: learned!, batch }, kit, tables) : null, [pot, appliances, others, learned, batch, kit, tables])
}

/** The card in front of the eyes, and the way to another one. */
function useHere(count: number): [here: number, follow: (card: number | null, how?: 'gently' | 'back') => void] {
  const [here, setHere] = useState(0), now = useRef(0), moved = useRef(0), byHand = useRef(0)
  useEffect(() => {
    const look = () => {
      // A finger or a wheel moved a moment ago, or the page still rolls from it. A tap that trembles does not scroll.
      if (Date.now() - Math.max(moved.current, byHand.current) < 150) byHand.current = Date.now()
      const cards = Array.from({ length: count + 1 }, (_, card) => document.getElementById(`cook-${card}`)).filter((card) => card !== null), tops = cards.map((card) => card.getBoundingClientRect().top)
      // The first card whose title is still in sight counts, also when it is short and the next one follows close behind. `follow` puts a card at its
      // scroll margin, and 44 points further up its title is gone.
      const line = cards.length ? parseFloat(getComputedStyle(cards[0]).scrollMarginTop) - 44 : 0
      now.current = Math.max(0, Math.min(tops.filter((top) => top < line).length, tops.filter((top) => top <= window.innerHeight * 0.45).length - 1))
      setHere(now.current)
    }
    const move = () => { moved.current = Date.now() }
    look()
    window.addEventListener('scroll', look, { passive: true })
    window.addEventListener('resize', look)
    window.addEventListener('wheel', move, { passive: true })
    window.addEventListener('touchmove', move, { passive: true })
    return () => {
      window.removeEventListener('scroll', look)
      window.removeEventListener('resize', look)
      window.removeEventListener('wheel', move)
      window.removeEventListener('touchmove', move)
    }
  }, [count])
  /** `gently` is after a tap: it never pulls the page out of someone's hand, and without a card it stays. `back` is without the way there. */
  const follow = useCallback((card: number | null, how?: 'gently' | 'back') => {
    const step = document.getElementById(`cook-${card ?? now.current}`)
    // The button that was tapped is gone, and a keyboard goes on from the step.
    step?.querySelector('h2')?.focus({ preventScroll: true })
    if (card === null || how === 'gently' && Date.now() - byHand.current < 250) return
    step?.scrollIntoView({ behavior: how === 'back' || matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth' })
  }, [])
  return [here, follow]
}
