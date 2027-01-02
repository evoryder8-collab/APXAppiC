import { useEffect, useRef, useState, useSyncExternalStore, type ReactNode } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { aheadOf, daysAhead, forTheShop, listStart, mealsOn, minutesOf, nextMain, nextMeal, placed, remembered, startsAgain, takenOut, type Spot } from '../../lib/cookbook/flow'
import { isMain } from '../../lib/cookbook/limits'
import { inOrder } from '../../lib/cookbook/numbers'
import { totals } from '../../lib/cookbook/plate'
import { forTonight, guestFacts, servePlanned } from '../../lib/cookbook/serving'
import { openPacks } from '../../lib/cookbook/shopping'
import { setTable } from '../../lib/cookbook/table'
import type { MealPlan, PlanMeal } from '../../lib/cookbook/types'
import type { UsualMeal } from '../../lib/usualMeal'
import { ChevronRightIcon, SlidersIcon } from '../Icons'
import { count, dayName, dishName, figures, foodList, kitchenAmount, weekday } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { GuideCards } from './GuideCards'
import { IngredientsSheet } from './IngredientsSheet'
import { Library } from './Library'
import { Tick, useLogged } from './Logged'
import { isOver, MealCautions, mealFigures, MealPicture, MealReasons, mealsOfDay, PlanNotes, shownMeal, timeOf, useReason, usualSays } from './Meal'
import { planMark, savePlanMark } from './planMarks'
import { PlanSettings } from './PlanSettings'
import { isWaiting, mineOf, PREP_PAGE, prepMeals, prepPage } from './prepView'
import { PREP_WORDS } from './prepWords'
import { ReasonLine } from './ReasonLine'
import { Room } from './Room'
import { SwapSheet } from './SwapSheet'
import { BasketIcon, BooksIcon, PotIcon, ToolLine } from './Tools'
import { logMeal } from './useBoxes'
import { inTheDay, type PlanDesk } from './usePlan'
import { WhatToCook, wishPage, type Wish } from './WhatToCook'
import { PLATE_WORDS } from './words'

const DESK = '(min-width: 900px) and (min-height: 600px)'
const useDesk = () => useSyncExternalStore((tell) => {
  const query = matchMedia(DESK)
  query.addEventListener('change', tell)
  return () => query.removeEventListener('change', tell)
}, () => matchMedia(DESK).matches)

const isAt = (a: Spot | null, b: Spot | null) => a?.day === b?.day && a?.meal === b?.meal
type Sheet = { kind: 'foods' | 'swap'; spot: Spot } | { kind: 'settings' | 'cards' | 'library' } | null

/** The plan day by day. Today stands open with its next meal, and everything else is one tap away. On a desk the open meal has
 * its own side of the table. Without a week it holds only what the person chose, and asks what comes next. */
export function PlanWeek({ desk, plan: saved }: { desk: PlanDesk; plan: MealPlan }) {
  const { kit, known, language, stored, hasWeek, gaveWay, owner } = desk, plan = desk.shown!, { today, facts } = known!, { book, names } = kit!, words = FLOW_WORDS[language]
  const wide = useDesk(), next = nextMeal(plan, today, facts)
  // While the plan is closed for this account, its first day stays open to read.
  // Boxes may last longer than the days of a week that are planned so far.
  const last = daysAhead(saved, today).at(-1), ahead = daysAhead(plan, today).filter((day) => !hasWeek || !last || day <= last), days = stored.allowed ? ahead : ahead.slice(0, 1)
  /** The meal a dish was just taken for. It stands open and in sight, also when the plate for it was another page. */
  const [landing, setLanding] = useState(() => { const [day, meal] = planMark('taken', owner)?.split(' ') ?? []; return day ? { day, meal: meal as PlanMeal } : null }), list = useRef<HTMLOListElement>(null), title = useRef<HTMLHeadingElement>(null)
  // The days the person opened or closed by hand. By itself the page opens the first.
  const [turned, setTurned] = useState<ReadonlyMap<string, boolean>>(new Map()), [chosen, setChosen] = useState<Spot | null | undefined>(undefined)
  const isOpen = (day: string) => turned.get(day) ?? day === days[0], turn = (day: string, to: boolean) => setTurned((now) => new Map(now).set(day, to))
  useEffect(() => {
    if (!landing) return
    savePlanMark('taken', owner!, null)
    turn(landing.day, true)
    setChosen(landing)
  }, [landing, owner])
  useEffect(() => {
    const row = landing && chosen === landing && list.current?.querySelector<HTMLElement>('[data-picked]')
    if (!row) return
    // Either the page stays at its top, or the day comes up to the bar. A title half under the bar looks broken.
    const { top, bottom } = row.getBoundingClientRect()
    if (top < 100 || bottom > innerHeight - 300) { row.closest('.day-card')!.scrollIntoView(); row.scrollIntoView({ block: 'nearest' }) }
    row.focus({ preventScroll: true })
    setLanding(null)
  }, [landing, chosen, plan])
  const first = next && days.includes(next.day) ? next : null, open = chosen === undefined || (chosen && !plan.days[chosen.day]?.[chosen.meal]) ? first : chosen
  const [sheet, setSheet] = useState<Sheet>(null), [guide, onReason] = useReason()
  const [read, setRead] = useState(false), wentTo = !read && planMark('goes-on', owner) === last ? last : null
  const start = listStart(saved, today), [pack] = openPacks(forTheShop(saved, facts, book), today, book), back = startsAgain(plan, today, facts), tonight = aheadOf(plan, today, facts, book)
  const meal = open && shownMeal(desk, plan, open)
  // The other phone took a break, or put a dish there that this page cannot show.
  if (sheet && 'spot' in sheet && !shownMeal(desk, plan, sheet.spot)) setSheet(null)
  const isWaitingForPot = plan.batches?.some(isWaiting), [wish, setWish] = useState<Wish | null>(null), navigate = useNavigate()
  const question = !hasWeek && stored.allowed && (
    <section className="ask-again">
      <WhatToCook desk={desk} wish={wish} onWish={setWish} />
      <button type="button" className="main-button" disabled={!wish} onClick={() => void navigate(wishPage(wish!, known!))}>{wish?.what === 'week' ? words.next : words.ask.show}</button>
    </section>
  )

  const detail = meal && open && (
    <MealDetail key={`${open.day} ${open.meal}`} desk={desk} plan={plan} spot={open} wide={wide} onReason={onReason}
      onStay={() => setChosen(open)} onFoods={() => setSheet({ kind: 'foods', spot: open })} onSwap={() => setSheet({ kind: 'swap', spot: open })}
      onTakeOut={() => { title.current?.focus({ preventScroll: true }); desk.change((now) => takenOut(now, open)) }} />
  )
  return (
    <Room desk={desk} className={`week${desk.answering ? ' making' : ''}${days.length ? '' : ' empty'}`}>
      {wide && days.length > 0 && <section className="week-meal" aria-label={meal?.name}>{detail}</section>}
      <section className="week-days">
        <div className="week-top">
          <h1 ref={title} tabIndex={-1}>{hasWeek ? words.week : words.meals}</h1>
          <button type="button" className="round" aria-label={words.plan} aria-haspopup="dialog" onClick={() => setSheet({ kind: 'settings' })}><SlidersIcon className="round-icon" /></button>
        </div>
        <p className="lead made-again" role="status">{desk.answering && (hasWeek ? words.making : PLATE_WORDS[language].setting)}</p>
        <div className="notes">
          {back && (
            <div className="break">
              <p>{words.pause(dayName(back, today, language, words))}</p>
              <button type="button" className="main-button" onClick={() => void desk.takeBreak(0)}>{words.goOn}</button>
            </div>
          )}
          {hasWeek && wentTo && (
            <div className="went">
              <ReasonLine topic="whole_week" text={words.wentOn(weekday(wentTo, language))} onOpen={onReason} />
              <button type="button" className="shut" aria-label={words.close} onClick={() => { savePlanMark('goes-on', owner!, null); setRead(true) }}>×</button>
            </div>
          )}
          {tonight.map(({ dish, what, foods }) => <p key={dish} className="reason">{what === 'start' ? words.startTonight(dishName(dish, plan, names, words)) : words[what](foodList(foods, names, words))}</p>)}
          <PlanNotes desk={desk} gaveWay={gaveWay} onReason={onReason} />
        </div>
        {!days.length && question}
        {stored.allowed && (hasWeek || days.length > 0 || isWaitingForPot) && (
          <Link to="/meal-plan/shopping" className="shop-row">
            <BasketIcon />
            <span><b>{words.list}</b><span>{pack ? words.open(`${kitchenAmount(pack.food, pack.grams, book, names, language, PLATE_WORDS[language])} ${foodList([pack.food], names, words)}`)
              : start === today ? words.listHint : words.listFrom(weekday(start, language))}</span></span>
            <ChevronRightIcon className="link-arrow" />
          </Link>
        )}
        <PotRow desk={desk} plan={plan} />
        {stored.allowed && (
          <button type="button" className="shop-row" aria-haspopup="dialog" onClick={() => setSheet({ kind: 'library' })}>
            <BooksIcon />
            <span><b>{PLATE_WORDS[language].allDishes}</b><span>{words.everyKitchen}</span></span>
            <ChevronRightIcon className="link-arrow" />
          </button>
        )}
        <ol ref={list} className="days">
          {days.map((day) => (
            <DayCard key={day} desk={desk} plan={plan} day={day} isOpen={isOpen(day)} open={open} onTurn={() => turn(day, !isOpen(day))}
              onReason={onReason}
              onPick={(spot) => setChosen(isAt(open, spot) && !wide ? null : spot)} detail={wide ? null : detail} />
          ))}
        </ol>
        <p className="small">{!stored.allowed ? words.closed : hasWeek && last && words.until(weekday(last, language))}</p>
        {days.length > 0 && question}
      </section>
      {sheet?.kind === 'swap' && <SwapSheet desk={desk} plan={plan} spot={sheet.spot} onClose={() => setSheet(null)} />}
      {sheet?.kind === 'foods' && <PlannedFoods desk={desk} plan={plan} spot={sheet.spot} onReason={onReason} onClose={() => setSheet(null)} />}
      {sheet?.kind === 'library' && <Library kit={kit!} plan={plan} facts={facts} today={today} meal={nextMain(today, facts)} diary={desk.diary} onTools={(appliances) => void desk.answer({ appliances })}
        onTake={(dish, spot, kitchens) => { desk.take(dish, spot, { kitchens }); setSheet(null); setLanding(spot) }} onReason={onReason} onClose={() => setSheet(null)} />}
      {sheet?.kind === 'settings' && <PlanSettings desk={desk} plan={saved} onReason={onReason} onCards={() => setSheet({ kind: 'cards' })} onClose={() => setSheet(null)} />}
      {sheet?.kind === 'cards' && <GuideCards desk={desk} plan={plan} onClose={() => setSheet(null)} onOpen={() => setSheet(null)} />}
      {guide}
    </Room>
  )
}

/** The pot that waits to be cooked, or the way to one while no boxes are left. */
function PotRow({ desk: { kit, known, language, stored, hasWeek }, plan }: { desk: PlanDesk; plan: MealPlan }) {
  const words = PREP_WORDS[language], flow = FLOW_WORDS[language], { today, facts } = known!, batches = plan.batches ?? []
  const pot = batches.filter(isWaiting).sort((a, b) => inOrder(a.day, b.day))[0], isFull = batches.some((batch) => mineOf(batch).some(({ gone }) => !gone))
  if (!pot && (isFull || !hasWeek || !stored.allowed || !prepMeals(facts).length)) return null // without a week the question leads to one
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
  const { kit, known, language } = desk, { today, facts } = known!, { book, names, cooking } = kit!, words = FLOW_WORDS[language], plate = PLATE_WORDS[language]
  const meals = mealsOfDay(plan, day, desk), planned = mealsOn(plan, day, facts), left = meals.filter(({ meal }) => !isOver({ day, meal }, desk))
  // A dish this version does not know has no figures.
  const seen = left.flatMap((each) => each.kind === 'planned' ? [each.planned] : [])
  const time = plate.time(seen.reduce((sum, dish) => sum + (minutesOf(dish, plan, book, cooking) ?? 0), 0))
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
function MealDetail({ desk, plan, spot, wide, onReason, onStay, onFoods, onSwap, onTakeOut }: {
  desk: PlanDesk; plan: MealPlan; spot: Spot; wide: boolean; onReason: (topic: string) => void; onStay: () => void; onFoods: () => void; onSwap: () => void; onTakeOut: () => void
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
          log(...logMeal(desk, meal))
        }}>{words.log}</button>}
        {!isEaten && <button type="button" className="main-button quiet" aria-haspopup="dialog" onClick={onSwap}>{words.swap}</button>}
        {!desk.hasWeek && !isOver(spot, desk) && !meal.planned.box && <button type="button" className="main-button quiet" onClick={onTakeOut}>{PREP_WORDS[language].dropIt}</button>}
      </div>
      {line}
    </div>
  )
}

/** The ingredients of a planned meal. What a hand changes here is for this one meal. */
function PlannedFoods({ desk, plan, spot, onReason, onClose }: { desk: PlanDesk; plan: MealPlan; spot: Spot; onReason: (topic: string) => void; onClose: () => void }) {
  const { kit, known, language, food } = desk, { today, facts } = known!, table = setTable(plan, facts, kit!.book)
  const [meal] = useState(() => shownMeal(desk, plan, spot)!), { planned, logged } = meal, dish = table.dish(planned.dish), isBox = !!planned.box
  // Logged from the week a moment ago, it can be taken out here and not added twice.
  const [mine, setMine] = useState(() => inTheDay(food, spot.day, logged))
  // Opened once, it stays with what it was opened on.
  const start = useRef(dish && servePlanned(table, dish, planned, spot.day, spot.meal))
  useEffect(() => { if (!start.current) onClose() }, []) // eslint-disable-line react-hooks/exhaustive-deps
  if (!start.current) return null
  return (
    <IngredientsSheet kit={kit!} words={PLATE_WORDS[language]} table={table} start={start.current} day={spot.day} meal={spot.meal} eats="self" guest={plan.answers.guests[0] ? guestFacts(plan.answers.guests[0], facts) : facts}
      find={desk.find} isAdded={!!mine && food.meals.some(({ id }) => id === mine)} isTonight={spot.day === today && spot.meal === 'dinner'}
      onAdd={async (each, serving) => {
        if (!isBox) desk.change((now) => remembered(now, spot, forTonight(serving), facts, kit!.book))
        setMine(await logMeal(desk, meal, each)[0]())
      }} onTakeOut={() => food.deleteMeal(mine!, undefined, logMeal(desk, meal)[1])}
      onTake={isBox ? undefined : (next) => { desk.change((now) => placed(remembered(now, spot, next, facts, kit!.book), spot, next)); onClose() }}
      onReason={onReason} onClose={onClose} />
  )
}
