import { useEffect, useMemo, useState } from 'react'
import { inBreak, nextTime, type Spot } from '../../lib/cookbook/flow'
import { inTime, type PlanFacts } from '../../lib/cookbook/goal'
import { addDays } from '../../lib/cookbook/numbers'
import { allFor, serve, servePlanned } from '../../lib/cookbook/serving'
import { setTable } from '../../lib/cookbook/table'
import type { Appliance, CookbookDish, Goal, MealPlan, PlannedDish, Stop } from '../../lib/cookbook/types'
import { dayName } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { IngredientsSheet, type LoggedDish, type OpenedServing } from './IngredientsSheet'
import { Kitchens } from './Kitchens'
import type { PlateKit } from './kit'
import { Tick } from './Logged'
import type { Finder } from './MissingFood'
import { PlanSheet } from './PlanSheet'
import { PREP_WORDS } from './prepWords'
import { dishTitle, facts as factsLine } from './say'
import { SmallPlate, ToolLine } from './Tools'
import { PLATE_WORDS } from './words'

/** The way into the day. */
export type Diary = { find: Finder; onAdd: (dish: LoggedDish, serving: OpenedServing, day: string) => Promise<string>; onTakeOut: (id: string, serving: OpenedServing) => Promise<void>; isLogged: (id: string) => boolean }

/** "All dishes": the whole cookbook for one meal of one day. The kitchens tapped here are for looking. Only
 * a plan without a week goes on with them once a dish was taken. Names, minutes and scores
 * stand there at once, and the plates are weighed a few at a time so that scrolling never waits for them. */
export function Library({ kit, plan, facts, today, meal: asked, day: wanted = null, first, diary, onTake, onTools, onReason, onClose }: {
  kit: PlateKit; plan: MealPlan; facts: PlanFacts; today: string
  /** What it opens on. Without a day it is the next time this meal is eaten. */
  meal: Spot['meal']; day?: string | null
  /** The stop of the slider it was opened from. Its dishes come first. */
  first?: Stop
  diary?: Diary; onTake?: (dish: PlannedDish, spot: Spot, kitchens: string[]) => void; onTools: (has: Appliance[]) => void; onReason: (topic: string) => void; onClose: () => void
}) {
  const { book, names, language } = kit, words = PLATE_WORDS[language], flow = FLOW_WORDS[language]
  const [kitchens, setKitchens] = useState(plan.answers.kitchens), [meal, setMeal] = useState(asked), [chosen, setChosen] = useState(wanted)
  // A meal that is over today is looked for tomorrow, except for the one this was opened on.
  const coming = nextTime(meal, today, facts).day, start = wanted && meal === asked && wanted < coming ? wanted : coming, day = chosen && chosen > start ? chosen : start
  const days = [...new Set([...Array.from({ length: 7 }, (_, at) => addDays(today, at)).filter((each) => each >= start), day])]
  const table = useMemo(() => setTable({ ...plan, answers: { ...plan.answers, kitchens } }, facts, book), [plan, kitchens, facts, book])
  const dishes = useMemo(() => allFor(table, meal), [table, meal]), stops: Stop[] = first === undefined ? [0, 1, 2, 3] : [first, ...([0, 1, 2, 3] as Stop[]).filter((stop) => stop !== first)]
  const there = plan.days[day]?.[meal]
  /** The dish that stands there keeps the grams of the plan, or of its box. */
  const weigh = (dish: CookbookDish) => there?.dish === dish.id && (!there.from || there.box) ? servePlanned(table, dish, there, day, meal) : serve(table, dish, day, meal)

  const [weighed, setWeighed] = useState<ReadonlyMap<string, Goal>>(new Map())
  useEffect(() => {
    const order = stops.flatMap((stop) => dishes.filter((dish) => dish.stop === stop)), done = new Map<string, Goal>()
    let timer = 0
    const some = () => {
      const began = performance.now()
      while (done.size < order.length && performance.now() - began < 8) done.set(order[done.size].id, weigh(order[done.size]).totals)
      setWeighed(new Map(done))
      if (done.size < order.length) timer = window.setTimeout(some, 16)
    }
    timer = window.setTimeout(some, 0)
    return () => window.clearTimeout(timer)
  }, [dishes, table, day, meal, there]) // eslint-disable-line react-hooks/exhaustive-deps

  /** `at` tells one opening from the next, so a tap while the last sheet still goes away opens a new one. */
  const [open, setOpen] = useState<{ at: number; start: OpenedServing } | null>(null), [added, setAdded] = useState<Record<string, { id: string; serving: OpenedServing }>>({})
  const mark = (dish: string) => `${chosen} ${meal} ${dish}`, inDay = (dish: string) => { const now = added[mark(dish)]; return now && diary?.isLogged(now.id) ? now : undefined }
  const show = (dish: CookbookDish) => setOpen({ at: Date.now(), start: inDay(dish.id)?.serving ?? weigh(dish) })
  return (
    <>
      <PlanSheet title={words.allDishes} close={words.close} onClose={onClose}>
        <div className="library-top">
          <p className="hint" role="status">{dishes.length > 0 && words.chooseFrom(dishes.length)}</p>
          {kit.guide.topics.all_dishes && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => onReason('all_dishes')}>{PREP_WORDS[language].how}</button>}
        </div>
        <Kitchens kitchens={book.kitchens} chosen={kitchens} onChoose={setKitchens} names={names} words={words} />
        <div className="picks library-meals" role="group" aria-label={flow.ask.which}>
          {inTime(facts).map(({ meal: each }) => <button key={each} type="button" aria-pressed={each === meal} onClick={() => setMeal(each)}>{flow.meal[each]}</button>)}
        </div>
        <label className="library-day">{words.whichDay}
          <select value={day} onChange={({ target }) => setChosen(target.value)}>{days.map((each) => <option key={each} value={each}>{dayName(each, today, language, flow)}</option>)}</select>
        </label>
        <div role="status">{!dishes.length && <p className="library-none">{words.nothingHere}</p>}</div>
        {stops.map((stop) => {
          const rows = dishes.filter((dish) => dish.stop === stop)
          return rows.length > 0 && (
            <section key={stop}>
              <h3>{words.stops[stop]}</h3>
              <ul className="rows library">
                {rows.map((dish) => {
                  const plate = weighed.get(dish.id), isThere = there?.dish === dish.id
                  return (
                    <li key={dish.id}>
                      <button type="button" className="with-plate" aria-current={isThere || undefined} onClick={() => show(dish)}>
                        <SmallPlate dish={dish} />
                        <b>{dishTitle(dish, names)}</b>
                        <span>{plate ? factsLine(dish, plate, words) : words.work(words.time(dish.work), dish.serves)}</span>
                        <ToolLine dish={dish} words={words} sign={!dish.photo} />
                        <i>{dish.score}</i>
                        {isThere && <Tick label="" />}
                      </button>
                    </li>
                  )
                })}
              </ul>
            </section>
          )
        })}
      </PlanSheet>
      {open && <IngredientsSheet key={open.at} kit={kit} words={words} table={table} start={open.start} day={day} meal={meal} eats="self" guest={facts} back={words.allDishes}
        find={diary?.find} isAdded={!!inDay(open.start.dish.id)} isTonight={day === today && meal === 'dinner'}
        onAdd={diary && (async (each, serving) => { const id = await diary.onAdd(each, serving, day); setAdded((now) => ({ ...now, [mark(open.start.dish.id)]: { id, serving } })) })}
        onTakeOut={() => { const { id, serving } = added[mark(open.start.dish.id)]; return diary!.onTakeOut(id, serving) }} onTools={there?.dish === open.start.dish.id ? undefined : onTools}
        onTake={onTake && !open.start.planned.box && !inBreak(plan, day, today, facts) ? (dish) => onTake(dish, { day, meal }, kitchens) : undefined} onReason={onReason} onClose={() => setOpen((now) => now === open ? null : now)} />}
    </>
  )
}
