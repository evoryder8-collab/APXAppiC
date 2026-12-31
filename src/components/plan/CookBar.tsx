import { useEffect, useState, type ReactNode } from 'react'
import { LATE, type OpenCall } from '../../lib/cookbook/cookRun'
import { sayCall } from '../../lib/cookbook/cookSay'
import { ChevronRightIcon } from '../Icons'
import { ringBell } from './cookBell'
import { cookPhoto, type CookScreen } from './CookCards'
import { timeLeft } from './cookView'
import { FLOW_WORDS } from './flowWords'
import { ReasonLine } from './ReasonLine'
import { stayAway } from './Tools'

const idOf = ({ card, call, at }: OpenCall) => `${card}.${call}.${at}`

/** After a tap that takes its own button away. A keyboard goes on from the bar, or from the title of the page once the bar is gone. */
export const land = () => requestAnimationFrame(() => {
  const place = document.querySelector<HTMLElement>('.cook-bar') ?? document.querySelector('h1')
  if (!place) return
  place.tabIndex = -1
  place.focus({ preventScroll: true })
})

/** What is cooking, the soonest first. When something needs the person, the whole bar is that call and nothing else. A tap on a clock
 * opens the same call before its time, for food that is ready earlier. */
export function CookBar({ screen, calls, call, dish, idle, note, undo, onAnswer, onDish }: {
  screen: CookScreen; calls: OpenCall[]; call?: OpenCall
  /** The name of the dish, when it is not the one on this page. */
  dish?: string
  idle?: ReactNode; note?: string
  /** The last tap, as long as it can go back. */
  undo?: { card: number; word: string; onUndo: () => void; onReason: (topic: string) => void } | null
  onAnswer: (call: OpenCall, isDone: boolean) => void; onDish: () => void
}) {
  const { page, photos, pot, book, names, now, language, plate, words } = screen, say = (each: OpenCall) => sayCall(each, page, photos, pot, book, names)
  const [early, setEarly] = useState<string | null>(null), shown = call ?? calls.find((each) => idOf(each) === early), said = shown && say(shown), late = call ? now - call.at : 0
  useCall(call && said && `${said.title}${said.food && `: ${said.food}`}`, call && `${idOf(call)}.${Math.floor(late / LATE)}`)
  // One line for each thing that is on, with what comes first there.
  const rows = calls.filter(({ card }, at) => calls.findIndex((each) => each.card === card) === at)
  if (!rows.length && !idle && !undo && !note) return null
  return (
    <section className="cook-bar" data-calls={call ? 'now' : shown && 'early'} aria-label={words.stove}>
      {dish && <button type="button" className="kicker cook-dish" onClick={onDish}>{dish}<ChevronRightIcon className="reason-more" /></button>}
      {shown && said ? (
        <>
          <div className="call-top">
            {said.photo && <img key={said.photo} src={cookPhoto(said.photo)} alt="" draggable={false} onError={stayAway} />}
            <div role={call && 'alert'} key={idOf(shown)}>
              {said.food && <p className="kicker">{said.food}</p>}
              <h2>{said.title}</h2>
              <p>{late >= LATE ? said.late : said.look}</p>
            </div>
          </div>
          <div className="call-two">
            <button type="button" className="main-button" onClick={() => onAnswer(shown, true)}>{said.yes}</button>
            {!call ? <button type="button" className="main-button quiet" onClick={() => { setEarly(null); land() }}>{FLOW_WORDS[language].back}</button>
              : said.no && <button type="button" className="main-button quiet" onClick={() => onAnswer(call, false)}>{said.no}</button>}
          </div>
        </>
      ) : rows.length ? rows.map((each) => {
        const { food, title, photo } = say(each)
        return (
          <button key={each.card} type="button" className="cook-row" onClick={() => { setEarly(idOf(each)); land() }}>
            {photo ? <img src={cookPhoto(photo)} alt="" draggable={false} onError={stayAway} /> : <i />}
            <span><b>{food || title}</b>{food && <small>{title}</small>}</span>
            <time>{timeLeft(each.at - now, plate)}</time>
          </button>
        )
      }) : idle}
      {note && <p className="cook-note" role="status">{note}</p>}
      <div className="cook-back">
        <div role="status">{undo && (undo.word.startsWith('no_') ? <ReasonLine topic="stove_learns" text={names.cook.again.replace('{n}', String(page.cards[undo.card].start!.more))} onOpen={undo.onReason} /> : names.cook[undo.word])}</div>
        {undo && <button type="button" onClick={undo.onUndo}>{FLOW_WORDS[language].undo}</button>}
      </div>
    </section>
  )
}

/** The bell, for someone in the next room. A tab that is not in front also says it with its title, and a phone on the counter by
 * shaking. `id` is another one after each minute without an answer, so it rings again. */
function useCall(title: string | undefined, id: string | undefined) {
  useEffect(() => {
    if (!title) return
    const before = document.title
    document.title = title
    return () => { document.title = before }
  }, [title])
  useEffect(() => {
    if (!id) return
    navigator.vibrate?.([220, 120, 220])
    return ringBell()
  }, [id])
}
