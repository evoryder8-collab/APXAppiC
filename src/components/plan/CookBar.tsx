import { useEffect, type ReactNode } from 'react'
import { LATE, type OpenCall } from '../../lib/cookbook/cookRun'
import { sayCall } from '../../lib/cookbook/cookSay'
import { cookPhoto, timeLeft, type CookScreen } from './CookCards'
import { ReasonLine } from './ReasonLine'
import { stayAway } from './Tools'

/** What is cooking, the soonest first. When something needs the person, the whole bar is that call and nothing else. */
export function CookBar({ screen, calls, call, dish, idle, tapped, onAnswer, onGo, onUndo, onReason }: {
  screen: CookScreen; calls: OpenCall[]; call?: OpenCall
  /** The name of the dish, when it is not the one on this page. */
  dish?: string
  idle?: ReactNode
  /** The last tap, while it can go back. `isFresh` in its first minute. */
  tapped: { card: number; word: string; isFresh: boolean; undo: string } | null
  onAnswer: (call: OpenCall, isDone: boolean) => void; onGo: (card: number) => void; onUndo: () => void; onReason: (topic: string) => void
}) {
  const { page, photos, pot, book, names, now, plate, words } = screen, say = (each: OpenCall) => sayCall(each, page, photos, pot, book, names)
  const said = call && say(call), isLate = !!call && now - call.at >= LATE
  useCall(said && `${said.title}${said.food && `: ${said.food}`}`, call && `${call.card}.${call.call}.${call.at}.${isLate}`)
  // One line for each thing that is on, with what comes first there.
  const rows = calls.filter(({ card }, at) => calls.findIndex((each) => each.card === card) === at)
  // A call is alone in the bar, except right after a tap, because two may come at once.
  const back = tapped && (!call || tapped.isFresh) ? tapped : null
  if (!rows.length && !idle && !back) return null
  return (
    <section className="cook-bar" data-calls={!!call || undefined} aria-label={words.stove}>
      {call && said ? (
        <>
          <div className="call-top">
            {said.photo && <img key={said.photo} src={cookPhoto(said.photo)} alt="" draggable={false} onError={stayAway} />}
            <div role="alert" key={`${call.card}.${call.call}.${call.at}`}>
              <p className="kicker">{[dish, said.food].filter(Boolean).join(', ')}</p>
              <h2>{said.title}</h2>
              <p>{isLate ? said.late : said.look}</p>
            </div>
          </div>
          <div className="call-two">
            <button type="button" className="main-button" onClick={() => onAnswer(call, true)}>{said.yes}</button>
            {said.no && <button type="button" className="main-button quiet" onClick={() => onAnswer(call, false)}>{said.no}</button>}
          </div>
        </>
      ) : rows.length ? (
        <>
          {dish && <p className="kicker">{dish}</p>}
          {rows.map((each) => {
            const { food, title, photo } = say(each)
            return (
              <button key={each.card} type="button" className="cook-row" onClick={() => onGo(each.what.card ?? each.card)}>
                {photo ? <img src={cookPhoto(photo)} alt="" draggable={false} onError={stayAway} /> : <i />}
                <span><b>{food || title}</b>{food && <small>{title}</small>}</span>
                <time>{timeLeft(each.at - now, plate)}</time>
              </button>
            )
          })}
        </>
      ) : idle}
      <div className="cook-back">
        <div role="status">{back && (back.word.startsWith('no_') ? <ReasonLine topic="stove_learns" text={names.cook.again.replace('{n}', String(page.cards[back.card].start!.more))} onOpen={onReason} /> : names.cook[back.word])}</div>
        {back && <button type="button" onClick={onUndo}>{back.undo}</button>}
      </div>
    </section>
  )
}

/** A tab that is not in front can only say it with its title, and a phone that is lying on the counter by shaking. */
function useCall(title: string | undefined, id: string | undefined) {
  useEffect(() => {
    if (!title) return
    const before = document.title
    document.title = title
    return () => { document.title = before }
  }, [title])
  useEffect(() => { if (id) navigator.vibrate?.([220, 120, 220]) }, [id])
}
