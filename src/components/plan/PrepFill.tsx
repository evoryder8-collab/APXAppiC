import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { Link, Navigate, useNavigate } from 'react-router-dom'
import { photoAddress } from '../../lib/cookbook/load'
import { fill, goodUntil, keeps, prepDays } from '../../lib/cookbook/prep'
import { findDish } from '../../lib/cookbook/dish'
import type { Batch, Box, MealPlan } from '../../lib/cookbook/types'
import { clockFace, saveClock } from './boxClock'
import { COOK_WORDS } from './cookWords'
import { count, dayName, dayOfMonth, dishName, foodList, weekday } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { leftOver } from './prepSay'
import { ME, mineOf, uncooked } from './prepView'
import { PREP_WORDS } from './prepWords'
import { BackToWeek, Room } from './Room'
import { stayAway } from './Tools'
import { useBoxClocks } from './useBoxClocks'
import { useReason } from './Meal'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

const NO_BREAK = '\u00a0'
/** Nobody has a heavier pot on the scale of a kitchen. */
const MOST_GRAMS = 30_000

/** The pot is cooked: how much goes into each box, which of them go into the fridge and which into the freezer, and until when. */
export function PrepFill({ desk, plan, batch }: { desk: PlanDesk; plan: MealPlan; batch: Batch }) {
  const { kit, known, language, owner } = desk, { book, names } = kit!, { today, facts } = known!, words = PREP_WORDS[language], flow = FLOW_WORDS[language], plate = PLATE_WORDS[language]
  const navigate = useNavigate(), heading = useRef<HTMLHeadingElement>(null), [guide, onReason] = useReason()
  useLayoutEffect(() => { window.scrollTo({ top: 0, behavior: 'instant' }); heading.current?.focus({ preventScroll: true }) }, [])
  const { clocks, now } = useBoxClocks(owner), clock = clocks[batch.id], left = clock ? clock.ends - now : 0
  const [weighed, setWeighed] = useState(clock?.weighed), parts = fill(batch, book, weighed), eaters = Object.keys(batch.portions)
  const mine = mineOf(batch), here = mine.filter(({ gone }) => !gone), all = batch.boxes.filter(({ gone }) => !gone).length
  // A pot that was put away on another day has nothing left to say here.
  useEffect(() => { if (clock && !here.length) saveClock(owner!, batch.id, null) }, [clock, here.length, owner, batch.id])
  if (!here.length) return <Navigate to="/meal-plan" replace />

  const { fresh } = keeps({ id: batch.dish, foods: batch.portions[ME] ?? [] }, book), photo = findDish(batch.dish, plan.recipes, book)?.photo
  const days = new Map(prepDays(plan, today, facts, book).filter((each) => each.batch.id === batch.id).map(({ box, day }) => [box.id, day]))
  const sorted = [...here].sort((a, b) => (days.get(a.id) ?? '9').localeCompare(days.get(b.id) ?? '9')), of = (place: Box['place']) => sorted.filter((box) => box.place === place)
  const over = leftOver(batch, days, today, plan, book, language)
  const whose = (id: string) => eaters.length < 2 ? words.inBox.one : id === ME ? words.inBox.mine : words.inBox.theirs(plan.answers.guests.find((guest) => guest.id === id)?.name.trim() ?? '')
  const weigh = (grams: number | undefined) => { setWeighed(grams); if (clock) saveClock(owner!, batch.id, { ...clock, weighed: grams }) }
  const grams = (value: number) => `${count(value, language)}${NO_BREAK}${plate.gram}`

  const boxes = (place: 'fridge' | 'freezer') => {
    const some = of(place), until = some.length ? some.map((box) => goodUntil(box, batch, book)).sort()[0] : null
    return until && (
      <section className="box-place" data-place={place}>
        <h2><span>{words[place]}</span><small>{place === 'fridge' ? words.eatBy(weekday(until, language)) : words.bestBy(dayOfMonth(until, language))}</small></h2>
        <ul className="boxes">
          {some.map((box) => {
            const day = days.get(box.id)
            return (
              <li key={box.id}>
                <span className="box">{photo && <img src={photoAddress(`${photo}.avif`)} alt="" loading="lazy" decoding="async" draggable={false} onError={stayAway} />}</span>
                {/* nothing waits in the fridge for later: a box without a meal says until when it is good */}
                <b>{day ? dayName(day, today, language, flow) : place === 'fridge' ? words.eatBy(weekday(goodUntil(box, batch, book), language)) : words.later}</b>
                {eaters.length > 1 && <span>{words.boxes(eaters.length)}</span>}
              </li>
            )
          })}
        </ul>
      </section>
    )
  }
  return (
    <Room desk={desk} kitchen={findDish(batch.dish, plan.recipes, book)?.kitchen} className="prep prep-fill" footer={clock || batch.day === today ? (
      <>
        <button type="button" className="main-button" onClick={() => { saveClock(owner!, batch.id, null); navigate('/') }}>{words.away(all)}</button>
        {clock && mine.length === here.length && <button type="button" className="quiet-link" onClick={() => { saveClock(owner!, batch.id, null); desk.change((old) => uncooked(old, batch.id, clock.day)) }}>{words.notYet}</button>}
      </>
    ) : <Link to="/" className="main-button">{flow.toMyDay}</Link>}>
      <div className="prep-top"><BackToWeek language={language} />
        {kit!.guide.topics.fridge_or_freezer && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => onReason('fridge_or_freezer')}>{words.how}</button>}
      </div>
      <div className="prep-name">
        <p className="kicker">{dishName(batch.dish, plan, names, flow)}</p>
        <h1 ref={heading} tabIndex={-1}>{weighed ? words.holds(grams(weighed)) : words.fill}</h1>
      </div>
      <div className="glassy">
        <div className="prep-numbers" data-count={eaters.length} aria-live="polite">
          {eaters.map((id) => {
            const { part, grams: mineOfPot } = parts[id]
            return <p key={id}><b>{mineOfPot ? grams(mineOfPot) : `1/${Math.max(1, Math.round(1 / Math.max(part, 1e-3)))}`}</b><span>{mineOfPot ? whose(id) : words.ofPot(whose(id))}</span></p>
          })}
        </div>
        <label className="pot-weight">
          <span><b>{words.weigh}</b><span>{words.weighHint}</span></span>
          <span className="pot-grams"><input type="number" inputMode="numeric" min={1} max={MOST_GRAMS} value={weighed ?? ''}
            onChange={(event) => weigh(Math.min(MOST_GRAMS, Math.max(0, Math.round(event.target.valueAsNumber || 0))) || undefined)} /> {plate.gram}</span>
        </label>
        {fresh.length > 0 && <p className="reason">{words.fresh(foodList(fresh, names, flow))}</p>}
      </div>
      {boxes('fridge')}
      {boxes('freezer')}
      {over && <div className="glassy"><p className="reason">{over}</p></div>}
      {clock && (
        <div className="glassy box-clock" data-due={left <= 0 || undefined}>
          {left > 0 && <time role="timer">{clockFace(left)}</time>}
          <p role={left <= 0 ? 'alert' : undefined}><b>{left > 0 ? words.steam : words.cold}</b> {left > 0 ? words.callYou : words.lids}</p>
          {left > 0 && <p className="small">{words.shallow} {COOK_WORDS[language].onlyOpen}</p>}
        </div>
      )}
      {guide}
    </Room>
  )
}
