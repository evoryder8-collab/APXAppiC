import { useEffect, useRef, useState, useSyncExternalStore, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { aheadOf, daysAhead, forTheShop, listStart, mealsOn, minutesOf, nextMeal, placed, remembered, startsAgain, type Spot } from '../../lib/cookbook/flow'
import { isMain } from '../../lib/cookbook/limits'
import { inOrder } from '../../lib/cookbook/numbers'
import { totals } from '../../lib/cookbook/plate'
import { forTonight, guestFacts, servePlanned } from '../../lib/cookbook/serving'
import { openPacks } from '../../lib/cookbook/shopping'
import { setTable } from '../../lib/cookbook/table'
import type { MealPlan } from '../../lib/cookbook/types'
import type { UsualMeal } from '../../lib/usualMeal'
import { ChevronRightIcon, SlidersIcon } from '../Icons'
import { count, dayName, dishName, figures, foodList, kitchenAmount, weekday } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { GuideCards } from './GuideCards'
import { IngredientsSheet } from './IngredientsSheet'
import { isOver, MealCautions, mealFigures, MealPicture, MealReasons, mealsOfDay, PlanNotes, shownMeal, timeOf, useReason, usualSays } from './Meal'
import { planMark, savePlanMark } from './planMarks'
import { PlanSettings } from './PlanSettings'
import { isWaiting, mineOf, PREP_PAGE, prepMeals, prepPage } from './prepView'
import { PREP_WORDS } from './prepWords'
import { ReasonLine } from './ReasonLine'
import { Room } from './Room'
import { SwapSheet } from './SwapSheet'
import { BasketIcon, PotIcon, ToolLine } from './Tools'
import { inTheDay, type PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

const DESK = '(min-width: 900px) and (min-height: 600px)'
const useDesk = () => useSyncExternalStore((tell) => {
  const query = matchMedia(DESK)
  query.addEventListener('change', tell)
  return () => query.removeEventListener('change', tell)
}, () => matchMedia(DESK).matches)

const isAt = (a: Spot | null, b: Spot | null) => a?.day === b?.day && a?.meal === b?.meal
type Sheet = { kind: 'foods' | 'swap'; spot: Spot } | { kind: 'settings' | 'cards' } | null

/** The plan day by day. Today stands open with its next meal, and everything else is one tap away. On a desk the open meal has
 * its own side of the table. */
export function PlanWeek({ desk, plan }: { desk: PlanDesk; plan: MealPlan }) {
  const { kit, known, language, stored, gaveWay, owner } = desk, { today, facts } = known!, { book, names } = kit!, words = FLOW_WORDS[language]
  const wide = useDesk(), next = nextMeal(plan, today, facts)
  // While the plan is closed for this account, its first day stays open to read.
  const ahead = daysAhead(plan, today), days = stored.allowed ? ahead : ahead.slice(0, 1)
  // The days the person opened or closed by hand, against what the page does by itself.
  const [turned, setTurned] = useState<ReadonlySet<string>>(new Set()), [chosen, setChosen] = useState<Spot | null | undefined>(undefined)
  const first = next && days.includes(next.day) ? next : null, open = chosen === undefined || (chosen && !plan.days[chosen.day]?.[chosen.meal]) ? first : chosen
  const [sheet, setSheet] = useState<Sheet>(null), [guide, onReason] = useReason()
  const [read, setRead] = useState(false), last = ahead.at(-1), wentTo = !read && planMark('goes-on', owner) === last ? last : null
  const start = listStart(plan, today), [pack] = openPacks(forTheShop(plan, facts, book), today, book), back = startsAgain(plan, today, facts), tonight = aheadOf(plan, today, facts, book)
  const meal = open && shownMeal(desk, plan, open)
  // The other phone took a break, or put a dish there that this page cannot show.
  if (sheet && 'spot' in sheet && !shownMeal(desk, plan, sheet.spot)) setSheet(null)
  const turn = (day: string) => setTurned((now) => { const all = new Set(now); if (!all.delete(day)) all.add(day); return all })

  const detail = meal && open && (
    <MealDetail key={`${open.day} ${open.meal}`} desk={desk} plan={plan} spot={open} wide={wide} onReason={onReason}
      onStay={() => setChosen(open)} onFoods={() => setSheet({ kind: 'foods', spot: open })} onSwap={() => setSheet({ kind: 'swap', spot: open })} />
  )
  return (
    <Room desk={desk} className={desk.answering ? 'week making' : 'week'}>
      {wide && <section className="week-meal" aria-label={meal?.name}>{detail}</section>}
      <section className="week-days">
        <div className="week-top">
          <h1>{words.week}</h1>
          <button type="button" className="round" aria-label={words.plan} aria-haspopup="dialog" onClick={() => setSheet({ kind: 'settings' })}><SlidersIcon className="round-icon" /></button>
        </div>
        <p className="lead made-again" role="status">{desk.answering && words.making}</p>
        <div className="notes">
          {back && (
            <div className="break">
              <p>{words.pause(dayName(back, today, language, words))}</p>
              <button type="button" className="main-button" onClick={() => void desk.takeBreak(0)}>{words.goOn}</button>
            </div>
          )}
          {wentTo && (
            <div className="went">
              <ReasonLine topic="whole_week" text={words.wentOn(weekday(wentTo, language))} onOpen={onReason} />
              <button type="button" className="shut" aria-label={words.close} onClick={() => { savePlanMark('goes-on', owner!, null); setRead(true) }}>×</button>
            </div>
          )}
          {tonight.map(({ dish, what, foods }) => <p key={dish} className="reason">{what === 'start' ? words.startTonight(dishName(dish, plan, names, words)) : words[what](foodList(foods, names, words))}</p>)}
          <PlanNotes desk={desk} gaveWay={gaveWay} onReason={onReason} />
        </div>
        {stored.allowed && (
          <Link to="/meal-plan/shopping" className="shop-row">
            <BasketIcon />
            <span><b>{words.list}</b><span>{pack ? words.open(`${kitchenAmount(pack.food, pack.grams, book, names, language, PLATE_WORDS[language])} ${foodList([pack.food], names, words)}`)
              : start === today ? words.listHint : words.listFrom(weekday(start, language))}</span></span>
            <ChevronRightIcon className="link-arrow" />
          </Link>
        )}
        <PotRow desk={desk} plan={plan} />
        <ol className="days">
          {days.map((day) => (
            <DayCard key={day} desk={desk} plan={plan} day={day} isOpen={(day === days[0]) !== turned.has(day)} open={open} onTurn={() => turn(day)}
              onReason={onReason}
              onPick={(spot) => setChosen(isAt(open, spot) && !wide ? null : spot)} detail={wide ? null : detail} />
          ))}
        </ol>
        <p className="small">{stored.allowed ? last && words.until(weekday(last, language)) : words.closed}</p>
      </section>
      {sheet?.kind === 'swap' && <SwapSheet desk={desk} plan={plan} spot={sheet.spot} onClose={() => setSheet(null)} />}
      {sheet?.kind === 'foods' && <PlannedFoods desk={desk} plan={plan} spot={sheet.spot} onReason={onReason} onClose={() => setSheet(null)} />}
      {sheet?.kind === 'settings' && <PlanSettings desk={desk} plan={plan} onReason={onReason} onCards={() => setSheet({ kind: 'cards' })} onClose={() => setSheet(null)} />}
      {sheet?.kind === 'cards' && <GuideCards desk={desk} plan={plan} onClose={() => setSheet(null)} onOpen={() => setSheet(null)} />}
      {guide}
    </Room>
  )
}

/** The pot that waits to be cooked, or the way to one while no boxes are left. */
function PotRow({ desk: { kit, known, language, stored }, plan }: { desk: PlanDesk; plan: MealPlan }) {
  const words = PREP_WORDS[language], flow = FLOW_WORDS[language], { today, facts } = known!, batches = plan.batches ?? []
  const pot = batches.filter(isWaiting).sort((a, b) => inOrder(a.day, b.day))[0], isFull = batches.some((batch) => mineOf(batch).some(({ gone }) => !gone))
  if (!pot && (isFull || !stored.allowed || !prepMeals(facts).length)) return null
  return (
    <Link to={pot ? prepPage({ batch: pot.id }) : PREP_PAGE} className="shop-row">
      <PotIcon />
      <span><b>{pot ? dishName(pot.dish, plan, kit!.names, flow) : words.way}</b><span>{pot ? words.fromOne(words.meals[pot.meal](mineOf(pot).length), dayName(pot.day, today, language, flow)) : words.wayHint}</span></span>
      <ChevronRightIcon className="link-arrow" />
    </Link>
  )
}

/** One day: closed it says what is for dinner and how long the day takes, open it shows its meals. */
function DayCard({ desk, plan, day, isOpen, open, onTurn, onPick, onReason, detail }: {
  desk: PlanDesk; plan: MealPlan; day: string; isOpen: boolean; open: Spot | null; onTurn: () => void; onPick: (spot: Spot) => void; onReason: (topic: string) => void; detail: ReactNode
}) {
  const { kit, known, language } = desk, { today, facts } = known!, { book, names } = kit!, words = FLOW_WORDS[language], plate = PLATE_WORDS[language]
  const meals = mealsOfDay(plan, day, desk), planned = mealsOn(plan, day, facts), left = meals.filter(({ meal }) => !isOver({ day, meal }, desk))
  // A dish this version does not know has no figures.
  const seen = left.flatMap((each) => each.kind === 'planned' ? [each.planned] : [])
  const time = plate.time(seen.reduce((sum, dish) => sum + (minutesOf(dish, plan, book) ?? 0), 0))
  const kcal = count(seen.reduce((sum, { foods }) => sum + totals(foods, book).kcal, 0) + left.reduce((sum, each) => sum + (each.kind === 'usual' ? each.usual.kcal : 0), 0), language)
  const main = planned.filter((meal) => isMain(meal, planned)).at(-1) ?? planned.at(-1)
  const says = !left.length ? words.allDone : left.length < meals.length ? words.toCome(time, kcal) : words.cooking(time, kcal)
  return (
    <li className="day-card" data-open={isOpen || undefined}>
      <h2>
        <button type="button" aria-expanded={isOpen} onClick={onTurn}>
          <span className="day-name">{dayName(day, today, language, words)}</span>
          <span className="day-says">{isOpen ? says : main && dishName(plan.days[day][main]!.dish, plan, names, words)}</span>
          {!isOpen && <span className="day-time">{time}</span>}
          <ChevronRightIcon className="day-arrow" />
        </button>
      </h2>
      {isOpen && (
        <ul className="day-meals">
          {meals.map((here) => {
            const { meal } = here, spot = { day, meal }, isPicked = isAt(open, spot), isEaten = facts.eaten?.some((each) => each.day === day && each.meal === meal)
            if (here.kind === 'usual') return <li key={meal}><UsualRow desk={desk} usual={here.usual} spot={spot} isEaten={isEaten} onReason={onReason} /></li>
            const shown = shownMeal(desk, plan, spot)
            if (!shown) {
              return (
                <li key={meal}>
                  <div className="meal-row">
                    <span className="kicker">{timeOf(spot, desk)}</span>
                    <b>{dishName(here.planned.dish, plan, names, words)}</b>
                    {isEaten && <Tick label={words.eaten} />}
                  </div>
                  <p className="reason">{words.newerDishText}</p>
                </li>
              )
            }
            return (
              <li key={meal} data-over={(isOver(spot, desk) && !isPicked) || undefined}>
                <button type="button" className="meal-row" aria-expanded={isPicked} data-picked={isPicked || undefined} onClick={() => onPick(spot)}>
                  <span className="kicker">{timeOf(spot, desk)}</span>
                  <b>{shown.name}</b>
                  <span>{mealFigures(shown, desk)}</span>
                  <ToolLine dish={shown.dish} words={plate} sign />
                  {isEaten && <Tick label={words.eaten} />}
                </button>
                {isPicked && detail}
              </li>
            )
          })}
        </ul>
      )}
    </li>
  )
}

/** Logs something and takes it back, and says so. */
function useLogged({ language, food }: PlanDesk) {
  const words = FLOW_WORDS[language], [mine, setMine] = useState<string | null>(null), [busy, setBusy] = useState(false), [failed, setFailed] = useState(false)
  const isLogged = !!mine && food.meals.some(({ id }) => id === mine), button = useRef<HTMLButtonElement>(null), undo = useRef<HTMLButtonElement>(null), isMoving = useRef(false)
  // The button that was pressed makes room for the other one, which takes over the focus. Or the keyboard would start at the top.
  useEffect(() => {
    const next = isLogged ? undo.current : button.current
    if (!isMoving.current || busy || !next) return
    isMoving.current = false
    if (document.activeElement === document.body) next.focus()
  })
  const save = async (action: () => Promise<string | null>) => {
    isMoving.current = true
    setBusy(true)
    setFailed(false)
    try { setMine(await action()) } catch { setFailed(true) }
    setBusy(false)
  }
  return {
    isLogged, busy, button, log: (action: () => Promise<string>) => void save(action),
    line: (
      <>
        <p className="logged" role="status">{isLogged && <><Tick label="" />{words.saved}<button ref={undo} type="button" className="quiet-link" disabled={busy} onClick={() => void save(async () => { await food.deleteMeal(mine!); return null })}>{words.undo}</button></>}</p>
        {failed && <p className="failed" role="alert">{PLATE_WORDS[language].notSaved}</p>}
      </>
    ),
  }
}

/** What the person always has here. The plan leaves it alone, and says so. */
function UsualRow({ desk, usual, spot, isEaten, onReason }: { desk: PlanDesk; usual: UsualMeal; spot: Spot; isEaten?: boolean; onReason: (topic: string) => void }) {
  const { kit, known, language } = desk, words = FLOW_WORDS[language], { name, totals: sum } = usualSays(usual, desk), why = kit!.reason({ kind: 'your_habit' })
  const { isLogged, busy, button, log, line } = useLogged(desk)
  return (
    <>
      <div className="meal-row">
        <span className="kicker">{timeOf(spot, desk)}</span>
        <b>{name}</b>
        <span>{figures(undefined, sum, PLATE_WORDS[language])}</span>
        {(isEaten || isLogged) && <Tick label={words.eaten} />}
      </div>
      {why && <ReasonLine {...why} onOpen={onReason} />}
      {!isEaten && !isLogged && spot.day === known!.today && (
        <div className="meal-ends"><button ref={button} type="button" className="main-button quiet" disabled={busy} onClick={() => log(() => desk.logItems(spot.meal, usual.name, usual.items, spot.day))}>{words.log}</button></div>
      )}
      {line}
    </>
  )
}

/** One meal, open: its picture, why it stands there, and what can be done with it. */
function MealDetail({ desk, plan, spot, wide, onReason, onStay, onFoods, onSwap }: {
  desk: PlanDesk; plan: MealPlan; spot: Spot; wide: boolean; onReason: (topic: string) => void; onStay: () => void; onFoods: () => void; onSwap: () => void
}) {
  const { known, language } = desk, words = FLOW_WORDS[language], meal = shownMeal(desk, plan, spot)!, { today, facts } = known!, { isLogged, busy, button, log, line } = useLogged(desk)
  const isEaten = isLogged || facts.eaten?.some((each) => each.day === spot.day && each.meal === spot.meal)
  return (
    <div className="meal-detail">
      {(wide || meal.dish?.photo) && <MealPicture meal={meal} desk={desk} />}
      {wide && <div className="meal-title"><p className="kicker">{[dayName(spot.day, today, language, words), timeOf(spot, desk)].join(', ')}</p><h2>{meal.name}</h2><p className="figures">{mealFigures(meal, desk)}</p><ToolLine dish={meal.dish} words={PLATE_WORDS[language]} onOpen={onReason} /></div>}
      <MealCautions meal={meal} plan={plan} desk={desk} />
      <MealReasons meal={meal} plan={plan} desk={desk} onReason={onReason} />
      <div className="meal-ends">
        <button type="button" className="main-button" aria-haspopup="dialog" onClick={onFoods}>{PLATE_WORDS[language].ingredients}</button>
        {!isEaten && spot.day === today && <button ref={button} type="button" className="main-button quiet" disabled={busy} onClick={() => {
          onStay() // or the next meal opens here and takes the way back with it
          log(() => desk.log(meal.logged, spot.day))
        }}>{words.log}</button>}
        {!isEaten && <button type="button" className="main-button quiet" aria-haspopup="dialog" onClick={onSwap}>{words.swap}</button>}
      </div>
      {line}
    </div>
  )
}

/** The ingredients of a planned meal. What a hand changes here is for this one meal. */
function PlannedFoods({ desk, plan, spot, onReason, onClose }: { desk: PlanDesk; plan: MealPlan; spot: Spot; onReason: (topic: string) => void; onClose: () => void }) {
  const { kit, known, language, food } = desk, { today, facts } = known!, table = setTable(plan, facts, kit!.book)
  const { planned, logged } = shownMeal(desk, plan, spot)!, dish = table.dish(planned.dish)
  // Logged from the week a moment ago, it can be taken out here and not added twice.
  const [mine, setMine] = useState(() => inTheDay(food, spot.day, logged))
  // Opened once, it stays with what it was opened on.
  const start = useRef(dish && servePlanned(table, dish, planned, spot.day, spot.meal))
  useEffect(() => { if (!start.current) onClose() }, []) // eslint-disable-line react-hooks/exhaustive-deps
  if (!start.current) return null
  return (
    <IngredientsSheet kit={kit!} words={PLATE_WORDS[language]} table={table} start={start.current} day={spot.day} meal={spot.meal} eats="self" guest={plan.answers.guests[0] ? guestFacts(plan.answers.guests[0], facts) : facts}
      find={desk.find} isAdded={!!mine && food.meals.some(({ id }) => id === mine)} isTonight={spot.day === today && spot.meal === 'dinner'}
      onAdd={async (each, serving) => { desk.change((now) => remembered(now, spot, forTonight(serving), facts, kit!.book)); setMine(await desk.log(each, spot.day)) }} onTakeOut={() => food.deleteMeal(mine!)}
      onTake={(next) => { desk.change((now) => placed(remembered(now, spot, next, facts, kit!.book), spot, next)); onClose() }}
      onReason={onReason} onClose={onClose} />
  )
}

export const Tick = ({ label }: { label: string }) => (
  <svg className="tick" viewBox="0 0 20 20" role="img" aria-label={label || undefined} aria-hidden={!label || undefined}><circle cx="10" cy="10" r="10" fill="#38d39a" /><path d="m5.6 10.3 3 3 5.8-6.2" fill="none" stroke="#06281b" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" /></svg>
)
