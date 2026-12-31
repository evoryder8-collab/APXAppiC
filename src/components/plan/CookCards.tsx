import { Fragment, useEffect, useRef, type CSSProperties, type ReactNode } from 'react'
import type { CookCard, CookPart } from '../../lib/cookbook/cook'
import { isOff, openCalls, type CookRun } from '../../lib/cookbook/cookRun'
import { sayCall, shortName } from '../../lib/cookbook/cookSay'
import { measure } from '../../lib/cookbook/plate'
import { midSentence } from '../../lib/cookbook/reasons'
import type { PlannedDish } from '../../lib/cookbook/types'
import type { IntroLanguage } from '../../lib/introLanguage'
import { isWaiting, tapWord, type CookView } from './cookView'
import type { CookPageWords } from './cookWords'
import { kitchenAmount } from './dayWords'
import { amount } from './say'
import { stayAway } from './Tools'
import type { PlateWords } from './words'

const NINE = [1, 2, 3, 4, 5, 6, 7, 8, 9]
export const cookPhoto = (photo: string) => `${import.meta.env.BASE_URL}${photo}.avif`
/** A dinner stands on the table as a whole plate, everything else is a picture of the kitchen. */
const isPlate = (photo: string) => photo.startsWith('meal-photos/') && !photo.includes('/tool-')

/** What every part of the page reads. */
export type CookScreen = CookView & { run: CookRun; now: number; pot: PlannedDish; language: IntroLanguage; words: CookPageWords; plate: PlateWords }

/** "12 min", and the seconds of the last minute. */
export const timeLeft = (left: number, plate: PlateWords): string =>
  left > 60_000 ? plate.time(Math.ceil(left / 60_000)) : `0:${String(Math.max(0, Math.ceil(left / 1000)) % 60).padStart(2, '0')}`

const titleOf = ({ action, minutes }: CookPart, { names }: Pick<CookView, 'names'>): string =>
  action === 'oven_on' && !minutes ? names.cook.oven_change : names.actions[action] ?? action

/** Done, or passed: what the hands do has no clock, so scrolling on is enough. */
const isDone = ({ page, run }: CookScreen, card: number, here: number): boolean =>
  page.cards[card].start?.calls.length ? isOff(page, run, card) : card < here && !isWaiting(page, run, card)

/** Photos of all steps in one line, on a desk with their names beside the page. */
export function CookMap({ screen, here, onGo }: { screen: CookScreen; here: number; onGo: (card: number) => void }) {
  const { page: { cards }, page, photos, run, now, names, words, plate, dish } = screen, line = useRef<HTMLOListElement>(null)
  useEffect(() => {
    const list = line.current!, now = list.children[here] as HTMLElement | undefined
    if (now) list.scrollTo({ left: now.offsetLeft - (list.clientWidth - now.clientWidth) / 2, top: now.offsetTop - (list.clientHeight - now.clientHeight) / 2, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth' })
  }, [here])
  const step = (at: number, title: string, photo: string | undefined, mark: ReactNode, state: string | undefined, said = '', fill?: number) => (
    <li key={at}>
      <button type="button" aria-current={at === here ? 'step' : undefined} aria-label={`${at + 1}. ${title}${said && `, ${said}`}`} data-state={state} style={{ '--fill': fill ?? 0 } as CSSProperties} onClick={() => onGo(at)}>
        <span className="map-photo">{photo && <img src={cookPhoto(photo)} alt="" draggable={false} onError={stayAway} />}<b>{mark}</b></span>
        <span className="map-name">{title}</span>
      </button>
    </li>
  )
  return (
    <nav className="cook-map" aria-label={words.steps}>
      <ol ref={line}>
        {cards.map(({ parts }, card) => {
          const title = titleOf(parts[0], screen), photo = photos[card].card[0], open = run[card] && openCalls(page, run).find((each) => each.card === card)
          if (!open) return isDone(screen, card, here) ? step(card, title, photo, <Tick />, 'done', plate.done) : step(card, title, photo, card + 1, undefined)
          const left = open.at - now
          return step(card, title, photo, left > 0 ? `${left > 60_000 ? Math.ceil(left / 60_000) : '<1'}′` : '!', left > 0 ? 'hot' : 'calls', left > 0 ? timeLeft(left, plate) : names.cook[`call_${open.what.do}`], Math.min(1, (now - open.from) / (open.at - open.from)))
        })}
        {step(cards.length, names.cook.eat, dish.photo && `meal-photos/${dish.photo}`, dish.photo ? '' : cards.length + 1, undefined)}
      </ol>
    </nav>
  )
}

const Tick = () => <svg viewBox="0 0 16 16" aria-hidden><path d="m2.6 8.6 3.6 3.6 7.2-8" /></svg>

/** One step: how it looks, what to do, what goes in, how hot, and one button where a clock starts. */
export function CookStep({ screen, card, here, isCalm, extra, onStart }: {
  screen: CookScreen; card: number; here: number; isCalm: boolean; extra?: ReactNode; onStart: () => void
}) {
  const { page, photos, run, names } = screen, step = page.cards[card], { parts, start, waits, wash } = step, { cook } = names
  return (
    <article id={`cook-${card}`} className="cook-card" data-state={card === here ? 'now' : isDone(screen, card, here) ? 'done' : undefined}>
      {photos[card].card.length > 0 && (
        <div className="cook-photos" data-plate={isPlate(photos[card].card[0]) || undefined}>
          {photos[card].card.map((photo) => <img key={photo} src={cookPhoto(photo)} alt="" loading={card < 2 ? undefined : 'lazy'} draggable={false} onError={stayAway} />)}
        </div>
      )}
      {waits !== undefined && isWaiting(page, run, card) && <p className="kicker">{cook.waits}</p>}
      {parts.map((part, at) => (
        <Fragment key={at}>
          <h2 tabIndex={-1}>{at === 0 && <i>{card + 1}</i>}<span>{titleOf(part, screen)}</span></h2>
          <Foods part={part} screen={screen} />
        </Fragment>
      ))}
      {start?.heat && <p className="cook-heat">{cook.heat.replace('{n}', String(start.heat))}<span aria-hidden>{NINE.map((each) => <i key={each} data-on={each <= start.heat! || undefined} />)}</span></p>}
      <Lines start={start} cook={cook} isCalm={isCalm} />
      {start && start.calls.length > 0 && <Clock screen={screen} card={card} start={start} onStart={onStart} />}
      {extra}
      {start?.drains ? <p>{cook.drains}</p> : start?.over && <p>{start.place === 'oven' ? cook.over_oven : cook.over}</p>}
      {wash && <p className="cook-wash">{cook.wash}</p>}
    </article>
  )
}

function Foods({ part: { action, foods, water, minutes, degrees }, screen: { book, names, language, words, plate } }: { part: CookPart; screen: CookScreen }) {
  const weighed = foods.filter((each): each is [string, number] => each[1] !== undefined)
  const named = foods.filter(([, grams]) => grams === undefined).map(([food], at) => { const name = shortName(names.foods[food] ?? food); return at ? midSentence(name) : name }).join(', ')
  return (
    <>
      {(weighed.length > 0 || water) && (
        <ul className="cook-foods">
          {weighed.map(([food, grams]) => (
            <li key={food}><span>{names.foods[food] ?? food}{measure(book.foods[food], grams) && <small>{kitchenAmount(food, grams, book, names, language, plate)}</small>}</span><b>{amount(grams, language)} {plate.gram}</b></li>
          ))}
          {water && <li><span>{words.water}</span><b>{amount(water, language)} ml</b></li>}
        </ul>
      )}
      {named && <p className="cook-with">{action.endsWith('_on') ? words.forWhat(named) : named}</p>}
      {(minutes || degrees) && <p className="cook-facts">{minutes && <b>{plate.time(minutes)}</b>}{degrees && <b>{plate.degrees(degrees)}</b>}</p>}
    </>
  )
}

function Lines({ start, cook, isCalm }: { start: CookCard['start']; cook: Record<string, string>; isCalm: boolean }) {
  if (!start) return isCalm ? <p>{cook.calm}</p> : null
  const { bubbles, stay, calls, look } = start
  return (
    <>
      {bubbles && calls.length > 0 && <p>{cook.bubbles}</p>}
      {stay ? <p>{cook.stay}</p> : calls.length > 0 && <p>{cook.leave}</p>}
      {!calls.length && look && <p>{cook[`look_${look}`]}</p>}
    </>
  )
}

/** The only button of a step. Once it is on, the same place says what comes and when. */
function Clock({ screen, card, start, onStart }: { screen: CookScreen; card: number; start: NonNullable<CookCard['start']>; onStart: () => void }) {
  const { page, photos, run, now, names, pot, book, plate } = screen, { cook } = names, tap = cook[tapWord(start)]
  if (!run[card]) return <button type="button" className="main-button cook-go" onClick={onStart}>{tap}</button>
  const open = openCalls(page, run).find((each) => each.card === card), last = start.calls.filter((each) => each.do !== 'next').at(-1)
  return (
    <p className="cook-on"><Tick /><span>{open ? sayCall(open, page, photos, pot, book, names).title : last ? cook[`yes_${last.do}`] : tap}</span>
      {open && open.at > now && <time>{timeLeft(open.at - now, plate)}</time>}</p>
  )
}
