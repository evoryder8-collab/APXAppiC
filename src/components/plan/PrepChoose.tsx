import { useCallback, useEffect, useId, useMemo, useRef, useState } from 'react'
import { Navigate, useNavigate, useSearchParams } from 'react-router-dom'
import { shortName } from '../../lib/cookbook/cookSay'
import type { Cooking } from '../../lib/cookbook/cookSteps'
import { eatAlong } from '../../lib/cookbook/guest'
import { addDays } from '../../lib/cookbook/numbers'
import { batchOf, cookDay, MOST_BOXES, pot, type PrepMeal } from '../../lib/cookbook/prep'
import { midSentence } from '../../lib/cookbook/reasons'
import { setTable } from '../../lib/cookbook/table'
import type { CookbookDish, MealPlan } from '../../lib/cookbook/types'
import { ChevronRightIcon } from '../Icons'
import { dayName, dishName, weekday } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { Kitchens } from './Kitchens'
import { MealCautions, MealPicture, useReason } from './Meal'
import { PlanSheet } from './PlanSheet'
import { plannedMeal } from './plannedMeal'
import { FEWEST, homeOf, mineOf, placesOf, prepMeals, reach, type potDishes, type Reach } from './prepView'
import { PREP_WORDS, type PrepWords } from './prepWords'
import { ReasonLine } from './ReasonLine'
import { BackToWeek, PlanStop, Room } from './Room'
import { capital, dishTitle } from './say'
import { Rail } from './SimpleSlider'
import { think } from './think'
import { SmallPlate, ToolLine } from './Tools'
import { startPot, staying } from './useBoxes'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

const NO_BREAK = '\u00a0'
const LONG_WEEK = 7

/** "Cook once, eat all week": one meal, one dish, how many times, and the day of the pot. */
export function PrepChoose({ desk, plan: saved, cooking }: { desk: PlanDesk; plan: MealPlan; cooking: Cooking }) {
  const { kit, known, language, food } = desk, { book, names } = kit!, { today, facts } = known!, words = PREP_WORDS[language], flow = FLOW_WORDS[language], plate = PLATE_WORDS[language]
  const navigate = useNavigate(), [params] = useSearchParams(), on = prepMeals(facts), again = saved.batches?.find(({ id }) => id === params.get('again'))
  /** Without a dish until the app has one. The slider never changes it. */
  const [{ meal, dish: picked }, setAt] = useState<{ meal: PrepMeal; dish: string | null }>(() => ({
    meal: again?.meal ?? on.find((each) => each === params.get('meal')) ?? on.at(-1) ?? 'dinner', dish: again?.dish ?? params.get('dish'),
  }))
  // For this pot only. A week keeps the kitchens it has.
  const [kitchens, setKitchens] = useState(() => homeOf(saved, picked, facts, book)), plan = useMemo(() => ({ ...saved, answers: { ...saved.answers, kitchens } }), [saved, kitchens])
  const [wanted, setWanted] = useState(again ? mineOf(again).length : 6), [seen, setSeen] = useState<string[]>([])
  const [day, setDay] = useState<string | null>(null), cook = day ?? cookDay(plan, meal, today, facts, book)
  const [sheet, setSheet] = useState<'dishes' | 'day' | null>(null), [busy, setBusy] = useState(false), [guide, onReason] = useReason()

  const table = useMemo(() => setTable(plan, facts, book), [plan, facts, book])
  const reaches = useCallback((id: string | null, to: PrepMeal) => {
    const dish = id ? table.dish(id) : undefined, how = dish && reach(dish, to, table)
    return dish && how?.most ? { dish, reach: how } : null
  }, [table])
  const chosen = useMemo(() => reaches(picked, meal), [reaches, picked, meal])
  const [found, setFound] = useState<Awaited<ReturnType<typeof potDishes>> | null>(null)
  useEffect(() => {
    let active = true
    void think(book, 'potDishes', plan, cook, meal, wanted, seen, facts).then((next) => {
      if (!active) return
      if (!next.pick && seen.length) { setSeen([]); return } // that was the last one, so it starts again
      setFound(next)
      setAt((now) => reaches(now.dish, now.meal) ? now : { ...now, dish: next.pick })
    })
    return () => { active = false }
  }, [book, plan, cook, meal, wanted, seen, facts, reaches])

  const now = useMemo(() => {
    if (!chosen) return null
    const count = Math.min(wanted, chosen.reach.most), made = pot(chosen.dish, meal, count, { plan, facts, book }, cooking)
    return { count, made, meal, reach: chosen.reach, places: placesOf(batchOf('new', made, meal, cook, count), plan, today, facts, book) }
  }, [chosen, wanted, meal, cook, plan, today, facts, book, cooking])
  // The last dish stays until the next one is found.
  const last = useRef(now), view = now ?? (found && !found.pick ? null : last.current)
  useEffect(() => { if (now) last.current = now }, [now])

  const meals = on.length > 1 && (
    <div className="prep-meals" role="group" aria-label={words.way}>
      {on.map((each) => <button key={each} type="button" aria-pressed={each === meal} onClick={() => { setAt((at) => ({ meal: each, dish: reaches(at.dish, each) ? at.dish : null })); setSeen([]) }}>{flow.meal[each]}</button>)}
    </div>
  )
  const picker = <Kitchens kitchens={book.kitchens} chosen={kitchens} onChoose={(next) => { setKitchens(next); setAt({ meal, dish: null }); setSeen([]) }} names={names} words={plate} />
  const top = (
    <div className="prep-top"><BackToWeek language={language} />
      {kit!.guide.topics.meal_prep && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => onReason('meal_prep')}>{words.how}</button>}
    </div>
  )
  if (!desk.stored.allowed) return <Navigate to="/meal-plan" replace />
  if (!view) {
    return found ? (
      <Room desk={desk} className="prep">{top}<div className="prep-name" role="status"><h1>{words.none}</h1><p className="lead">{words.noneText}</p></div>{meals}{picker}{guide}</Room>
    ) : <PlanStop title={plate.setting} />
  }

  const { count, made, places, reach: ends } = view, { most } = ends, title = dishTitle(made.dish, names), id = made.dish.id
  const more = (found?.dishes ?? []).filter((each) => each !== id), says = (wanted > 3 ? words.freezeWell : words.keepToo)(more.length)
  const shown = plannedMeal(kit!, { ...plan, days: { [cook]: { [meal]: { dish: id, foods: made.portions.me, way: plan.answers.way } } } }, cook, meal, food.foods)
  const start = async () => {
    const isHere = staying()
    setBusy(true)
    try {
      const to = await startPot(desk, made, meal, cook, count, { kitchens })
      if (isHere()) navigate(to, { replace: true })
    } finally { setBusy(false) }
  }
  return (
    <Room desk={desk} kitchen={made.dish.kitchen} className="prep" footer={(
      <>
        <button type="button" className="main-button" disabled={busy || !now} onClick={() => void start()}>{cook === today ? words.cook.today : cook === addDays(today, 1) ? words.cook.tomorrow : words.cook.on(weekday(cook, language))}</button>
        <div className="prep-links">
          <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => setSheet('day')}>{words.otherDay}</button>
          {more.length > 0 && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => setSheet('dishes')}>{says}<ChevronRightIcon className="link-arrow" /></button>}
        </div>
      </>
    )}>
      {top}
      <div className="prep-name" aria-live="polite">
        <h1 data-size={title.length > 40 ? 'long' : undefined}>{title}</h1>
        <p className="lead">{words.once(count)}</p>
        <ToolLine dish={made.dish} words={plate} sign onOpen={onReason} />
      </div>
      {shown && <><MealPicture meal={shown} desk={desk} /><MealCautions meal={shown} plan={plan} desk={desk} /></>}
      {meals}
      <div className="glassy">
        <div className="prep-numbers">
          <p><b>{plate.time(Math.max(1, Math.round(made.dish.work / count))).replaceAll(' ', NO_BREAK)}</b><span>{words.ofWork[view.meal]}</span></p>
          <p><b>{plate.time(made.dish.work).replaceAll(' ', NO_BREAK)}</b><span>{words.ready(plate.time(made.dish.wait).replaceAll(' ', NO_BREAK))}</span></p>
        </div>
        <BoxSlider count={count} most={most} meal={view.meal} words={words} onCount={setWanted} />
        <p className="prep-places" aria-live="polite">{words.places(places.fridge, places.freezer)}</p>
        {ends.why && count === most && <p className="reason">{words.ends(most, whyEnds(ends, words, names.foods))}</p>}
        {meal === 'dinner' && eatAlong(plan.answers.guests).length > 0 && <ReasonLine topic="both_of_us" text={flow.shop.both} onOpen={onReason} />}
      </div>
      {picker}
      {sheet === 'day' && (
        <PlanSheet title={words.whichDay} close={plate.close} onClose={() => setSheet(null)}>
          <div className="picks">
            {Array.from({ length: LONG_WEEK }, (_, at) => addDays(today, at)).map((each) => (
              <button key={each} type="button" aria-pressed={each === cook} onClick={() => { setDay(each); setSheet(null) }}>{dayName(each, today, language, flow)}</button>
            ))}
          </div>
        </PlanSheet>
      )}
      {sheet === 'dishes' && (
        <PotDishes desk={desk} plan={plan} meal={meal} count={wanted} cooking={cooking} dishes={more.flatMap((each) => table.dish(each) ?? [])} title={says}
          onChoose={(each) => { setAt({ meal, dish: each }); setSheet(null) }} onForMe={() => { setAt({ meal, dish: null }); setSeen([...seen, id]); setSheet(null) }} onClose={() => setSheet(null)} />
      )}
      {guide}
    </Room>
  )
}

/** Why the slider ends before 7, with the food that decides. */
export function whyEnds({ why, food }: Reach, words: PrepWords, foods: Record<string, string>): string {
  const says = why === 'red_meat' || why === 'processed_meat' ? words.meat : why && why in words.why ? words.why[why as keyof PrepWords['why']] : words.noFreezer
  return food ? `${says}: ${midSentence(shortName(foods[food] ?? food))}` : says
}

/** "How many dinners?" The knob carries the number. */
function BoxSlider({ count, most, meal, words, onCount }: { count: number; most: number; meal: PrepMeal; words: PrepWords; onCount: (count: number) => void }) {
  const id = useId()
  return (
    <div className="box-slider">
      <label htmlFor={id} className="ask">{words.many[meal]}</label>
      <Rail id={id} min={FEWEST} max={MOST_BOXES} most={most} value={count} says={words.meals[meal](count)} knob={count} onValue={onCount} />
      <div className="box-ticks" aria-hidden>
        {Array.from({ length: MOST_BOXES - FEWEST + 1 }, (_, at) => at + FEWEST).map((each) => <button key={each} type="button" tabIndex={-1} disabled={each > most} data-now={each === count || undefined} onClick={() => onCount(each)}>{each}</button>)}
      </div>
    </div>
  )
}

/** The other dishes for this pot, each with what it asks for. */
function PotDishes({ desk, plan, meal, count, cooking, dishes, title, onChoose, onForMe, onClose }: {
  desk: PlanDesk; plan: MealPlan; meal: PrepMeal; count: number; cooking: Cooking; dishes: CookbookDish[]; title: string; onChoose: (dish: string) => void; onForMe: () => void; onClose: () => void
}) {
  const { kit, known, language } = desk, { book, names } = kit!, words = PREP_WORDS[language], plate = PLATE_WORDS[language], flow = FLOW_WORDS[language]
  const rows = useMemo(() => dishes.map((dish) => ({ dish, made: pot(dish, meal, count, { plan, facts: known!.facts, book }, cooking) })), []) // eslint-disable-line react-hooks/exhaustive-deps
  const time = (minutes: number) => plate.time(minutes).replaceAll(' ', NO_BREAK)
  return (
    <PlanSheet title={capital(title, language)} close={plate.close} onClose={onClose} footer={<button type="button" className="main-button" onClick={onForMe}>{words.choose}</button>}>
      <ul className="rows library">
        {rows.map(({ dish, made }) => (
          <li key={dish.id}><button type="button" className="with-plate" onClick={() => onChoose(dish.id)}>
            <SmallPlate dish={dish} /><b>{dishName(dish.id, plan, names, flow)}</b><span>{time(made.dish.work)} {words.ready(time(made.dish.wait))}</span>
          </button></li>
        ))}
      </ul>
    </PlanSheet>
  )
}
